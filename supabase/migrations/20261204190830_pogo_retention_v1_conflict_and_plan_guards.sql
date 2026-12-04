CREATE OR REPLACE FUNCTION pogo.retention_iv_state(p_id uuid, p_as_of timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE r pogo.pokemon%rowtype; e record; mins integer[]; maxs integer[]; i integer; v bigint; valid boolean; included jsonb:='[]'; excluded jsonb:='[]'; scalar_refs jsonb; out jsonb;
BEGIN
 IF p_as_of IS NULL OR NOT isfinite(p_as_of) OR p_as_of>clock_timestamp() THEN RAISE EXCEPTION 'invalid as_of'; END IF;
 SELECT * INTO r FROM pogo.pokemon WHERE id=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'unknown pokemon'; END IF;
 IF r.updated_at>p_as_of THEN RAISE EXCEPTION 'current pokemon revision newer than as_of'; END IF;
 mins:=ARRAY[coalesce(r.iv_attack,0),coalesce(r.iv_defense,0),coalesce(r.iv_stamina,0)]; maxs:=ARRAY[coalesce(r.iv_attack,15),coalesce(r.iv_defense,15),coalesce(r.iv_stamina,15)];
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'field',field_name,'quality',verification_status) ORDER BY field_name,id),'[]') INTO scalar_refs FROM pogo.pokemon_field_evidence WHERE pokemon_id=p_id AND is_current AND field_name IN ('iv_attack','iv_defense','iv_stamina','appraisal_stars');
 FOR e IN SELECT f.*,o.payload,o.operation_type FROM pogo.pokemon_field_evidence f JOIN pogo.operations o ON o.id=f.operation_id WHERE f.pokemon_id=p_id AND f.field_name='iv_range' ORDER BY f.recorded_at,f.id LOOP
  valid:=e.verification_status='verified' AND e.operation_type='record_iv_range' AND e.observed_at<=p_as_of AND e.verified_at<=p_as_of AND e.recorded_at<=p_as_of;
  IF valid THEN
   v:=(e.observed_value->>'pokemon_version')::bigint;
   valid:=v BETWEEN 1 AND r.version AND (e.payload->>'expected')::bigint=v AND (e.payload->>'id')::uuid=p_id;
   -- Each intervening version must be represented by an update; an IV-changing or
   -- ambiguous trade/purification/ownership boundary invalidates the old range.
   IF valid AND v<r.version THEN
    valid:=(SELECT count(DISTINCT (l.after_data->>'version')::bigint)=r.version-v FROM pogo.change_log l WHERE l.pokemon_id=p_id AND l.action='update' AND (l.after_data->>'version')::bigint>v AND (l.after_data->>'version')::bigint<=r.version)
    AND NOT EXISTS(SELECT 1 FROM pogo.change_log l WHERE l.pokemon_id=p_id AND l.action='update' AND (l.after_data->>'version')::bigint>v AND (l.after_data->>'version')::bigint<=r.version AND
     (EXISTS(SELECT 1 FROM unnest(ARRAY['traded_on','is_purified','is_lucky','acquired_on','status']) k WHERE l.before_data->k IS DISTINCT FROM l.after_data->k)
      OR EXISTS(SELECT 1 FROM unnest(ARRAY['iv_attack','iv_defense','iv_stamina']) k WHERE l.before_data->>k IS NOT NULL AND l.before_data->k IS DISTINCT FROM l.after_data->k)));
   END IF;
   IF EXISTS(SELECT 1 FROM pogo.pokemon_field_evidence f JOIN pogo.operations o ON o.id=f.operation_id WHERE f.pokemon_id=p_id AND f.field_name='iv_range' AND f.observed_value->>'supersedes'=e.id::text AND f.verification_status='verified' AND o.operation_type='record_iv_range' AND f.recorded_at<=p_as_of AND f.verified_at<=p_as_of) THEN valid:=false; END IF;
  END IF;
  IF valid THEN
   i:=CASE e.observed_value->>'axis' WHEN 'attack' THEN 1 WHEN 'defense' THEN 2 WHEN 'stamina' THEN 3 END;
   IF i IS NULL THEN RAISE EXCEPTION 'invalid stored IV range axis'; END IF;
   mins[i]:=greatest(mins[i],(e.observed_value->>'min')::integer);maxs[i]:=least(maxs[i],(e.observed_value->>'max')::integer);
   included:=included||jsonb_build_array(e.id);
  ELSE excluded:=excluded||jsonb_build_array(e.id); END IF;
 END LOOP;
 out:=pogo.retention_iv_summary(mins,maxs,r.appraisal_stars::integer);
 -- An unresolved alternative explicitly marked conflicting cannot be interpreted as a negative.
 IF EXISTS(SELECT 1 FROM pogo.pokemon_field_evidence f WHERE f.pokemon_id=p_id AND NOT f.is_current AND f.field_name IN ('iv_attack','iv_defense','iv_stamina','appraisal_stars') AND f.verification_status='conflicting' AND f.recorded_at<=p_as_of) THEN
 out:=out||jsonb_build_object('conflict',true,'hundo','unknown','nundo','unknown','reason','unresolved_conflicting_observation');
 END IF;
 RETURN out||jsonb_build_object('pokemon_id',p_id,'pokemon_version',r.version,'min',mins,'max',maxs,'stars',r.appraisal_stars,'range_evidence_ids',included,'excluded_range_evidence_ids',excluded,'scalar_evidence',scalar_refs);
END $function$;
CREATE OR REPLACE FUNCTION pogo.preview_retention(p_pokemon_ids uuid[], p_rule_revision integer, p_as_of timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE pack jsonb; r pogo.pokemon%rowtype; pid uuid; iv jsonb; criteria jsonb; results jsonb:='[]'; blockers jsonb; refs jsonb; actions jsonb; ass jsonb; a jsonb; doc jsonb; c jsonb; code text; st text; personal text; shadow text; hundo text; nundo text; plan text; eligible text; bulk text; metrics jsonb; rank_v numeric; stat_v numeric; pop_v numeric; cap_v numeric; context_key text; context_results jsonb; evidence_refs jsonb; protected_until timestamptz; group_refs jsonb; pvp_count integer; stale boolean; selected boolean; params jsonb; active_ref jsonb; config_time timestamptz; plan_due timestamptz; plan_hits integer; plan_refs jsonb;
BEGIN
 IF p_pokemon_ids IS NULL OR cardinality(p_pokemon_ids) NOT BETWEEN 1 AND 30 OR array_position(p_pokemon_ids,NULL) IS NOT NULL OR cardinality(p_pokemon_ids)<>(SELECT count(DISTINCT x) FROM unnest(p_pokemon_ids) x) OR p_rule_revision IS NULL OR p_as_of IS NULL OR NOT isfinite(p_as_of) OR p_as_of>clock_timestamp() THEN RAISE EXCEPTION 'invalid preview scope'; END IF;
 SELECT content::jsonb,changed_at INTO pack,config_time FROM pogo_meta.project_config WHERE config_key='retention_v1_pilot' AND is_current AND version=p_rule_revision;
 IF pack IS NULL OR pack->>'mode' IS DISTINCT FROM 'pilot' OR config_time>p_as_of OR jsonb_typeof(pack->'criteria') IS DISTINCT FROM 'array' OR jsonb_array_length(pack->'criteria')<>31 OR (SELECT count(DISTINCT x->>'criterion_id') FROM jsonb_array_elements(pack->'criteria') x)<>31 THEN RAISE EXCEPTION 'pilot rule pack unavailable or invalid'; END IF;
 SELECT x->'predicate'->'params' INTO params FROM jsonb_array_elements(pack->'criteria') x WHERE x->>'criterion_id'='PVP.IV_BULK';
 IF params->>'stat_product_pct_min' IS DISTINCT FROM '97' OR params->>'iv_rank_max' IS DISTINCT FROM '410' OR params->>'population' IS DISTINCT FROM '4096' THEN RAISE EXCEPTION 'unsupported pilot parameters'; END IF;
 FOR pid IN SELECT x FROM unnest(p_pokemon_ids) x ORDER BY x LOOP
  SELECT * INTO r FROM pogo.pokemon WHERE id=pid;
  IF NOT FOUND OR r.status IS DISTINCT FROM 'owned' OR r.updated_at>p_as_of THEN RAISE EXCEPTION 'missing, not owned or newer pokemon: %',pid; END IF;
  iv:=pogo.retention_iv_state(pid,p_as_of);
  hundo:=iv->>'hundo'; nundo:=iv->>'nundo'; personal:='unknown'; shadow:='unknown'; plan:='unknown'; plan_due:=NULL; plan_refs:='[]'; plan_hits:=0; protected_until:=NULL; criteria:='[]'; context_results:='[]'; blockers:='["comparison_and_protection_coverage_not_proven","pilot_no_transfer_release"]'; refs:='[]'; selected:=false;
  IF r.collection_protected IS TRUE THEN
   IF r.protection_until IS NULL OR r.protection_until>p_as_of THEN personal:='true';protected_until:=r.protection_until; ELSE blockers:=blockers||'["expired_personal_protection_review"]'::jsonb; END IF;
  ELSIF r.collection_protected IS FALSE THEN personal:='false'; END IF;
  IF r.is_shadow IS TRUE THEN shadow:='true';blockers:=blockers||'["crypto_expert_review"]'::jsonb;
  ELSIF r.is_shadow IS FALSE AND EXISTS(SELECT 1 FROM pogo.pokemon_field_evidence f WHERE f.pokemon_id=pid AND f.field_name='is_shadow' AND f.is_current AND f.verification_status='verified' AND f.observed_value='false'::jsonb AND f.recorded_at<=p_as_of) THEN shadow:='false';
  ELSE blockers:=blockers||'["shadow_evidence_needs_review"]'::jsonb; END IF;
  IF (iv->>'conflict')::boolean THEN blockers:=blockers||'["iv_conflict"]'::jsonb; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',f.id,'field',f.field_name,'value',f.observed_value,'quality',f.verification_status) ORDER BY f.field_name,f.id),'[]') INTO evidence_refs FROM pogo.pokemon_field_evidence f WHERE f.pokemon_id=pid AND f.is_current AND f.field_name IN ('collection_protected','protection_until','protection_reason','is_shadow','is_shiny','size_class','gender','form','costume_code','background_code');
  ass:=pogo.get_pokemon_assessments(pid,NULL);
  FOR a IN SELECT x FROM jsonb_array_elements(ass) x ORDER BY x->>'object_id' LOOP
   doc:=a->'document'; context_key:=doc->>'context_key';
   stale:=coalesce((a->'derived'->>'needs_review')::boolean,true) OR (a->>'recorded_at')::timestamptz>p_as_of;
   refs:=refs||jsonb_build_array(jsonb_build_object('id',a->>'object_id','version',a->'version','domain',doc->>'domain','context_key',context_key,'needs_review',stale,'reasons',a->'derived'->'reasons'));
   IF doc->>'domain'='pvp' THEN
    eligible:='unknown';bulk:='unknown';rank_v:=NULL;stat_v:=NULL;pop_v:=NULL;cap_v:=NULL;
    IF NOT stale THEN
     IF doc->'context'->>'eligibility'='eligible' THEN eligible:='true'; ELSIF doc->'context'->>'eligibility'='ineligible' THEN eligible:='false'; END IF;
     metrics:=coalesce(doc->'metrics','[]'::jsonb);
     IF (SELECT count(*) FROM jsonb_array_elements(metrics) m WHERE m->>'key'='iv_rank')=1 THEN SELECT (m->>'value')::numeric INTO rank_v FROM jsonb_array_elements(metrics) m WHERE m->>'key'='iv_rank' AND m->>'unit'='rank' AND jsonb_typeof(m->'value')='number'; END IF;
     IF (SELECT count(*) FROM jsonb_array_elements(metrics) m WHERE m->>'key'='stat_product_pct')=1 THEN SELECT (m->>'value')::numeric INTO stat_v FROM jsonb_array_elements(metrics) m WHERE m->>'key'='stat_product_pct' AND m->>'unit'='percent' AND jsonb_typeof(m->'value')='number'; END IF;
     IF (SELECT count(*) FROM jsonb_array_elements(metrics) m WHERE m->>'key'='iv_rank_population')=1 THEN SELECT (m->>'value')::numeric INTO pop_v FROM jsonb_array_elements(metrics) m WHERE m->>'key'='iv_rank_population' AND m->>'unit'='count' AND jsonb_typeof(m->'value')='number'; END IF;
     IF (SELECT count(*) FROM jsonb_array_elements(metrics) m WHERE m->>'key'='cp_cap')=1 THEN SELECT (m->>'value')::numeric INTO cap_v FROM jsonb_array_elements(metrics) m WHERE m->>'key'='cp_cap' AND m->>'unit'='WP' AND jsonb_typeof(m->'value')='number'; END IF;
     IF eligible='false' THEN bulk:='not_applicable';
     ELSIF eligible='true' AND cap_v IN (500,1500,2500) AND pop_v=4096 AND rank_v BETWEEN 1 AND 4096 AND rank_v=trunc(rank_v) AND stat_v BETWEEN 0 AND 100 THEN bulk:=CASE WHEN rank_v<=410 AND stat_v>=97 THEN 'true' ELSE 'false' END; END IF;
    END IF;
    context_results:=context_results||jsonb_build_array(jsonb_build_object('assessment_id',a->>'object_id','assessment_version',a->'version','context_key',context_key,'eligibility',eligible,'bulk_iv',bulk,'needs_review',stale,'rank',rank_v,'stat_product_pct',stat_v,'population',pop_v,'cp_cap',cap_v,'meta_current','unknown','actual_slot','unknown'));
   END IF;
  END LOOP;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',x->>'object_id','version',x->'version','status',x->'document'->>'status','derived',x->'derived','due_at',x->'document'->'due_at') ORDER BY x->>'object_id'),'[]') INTO actions
  FROM jsonb_array_elements(pogo.get_planning_overview('action',NULL)) x WHERE EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(x->'document'->'pokemon','[]')) y WHERE y->>'id'=pid::text) AND x->'document'->>'status' NOT IN ('rejected','cancelled','superseded') AND x->'derived'->>'execution_status'<>'executed';
  -- A candidate plan is not a selected slot. Only a current, directly pinned
  -- target of a ready/approved, time-bounded, source-verified plan is positive.
  SELECT count(*)::integer,min(pogo.planning_time(x->'document'->'due_at')),
         coalesce(jsonb_agg(jsonb_build_object('id',x->>'object_id','version',x->'version','due_at',x->'document'->'due_at') ORDER BY x->>'object_id'),'[]')
    INTO plan_hits,plan_due,plan_refs
  FROM jsonb_array_elements(pogo.get_planning_overview('action',NULL)) x
  WHERE x->'document'->>'status' IN ('ready','approved')
    AND x->'document'->>'action_type' NOT IN ('transfer','catch','raid','collect','other')
    AND x->'evidence'->>'verification_status'='verified'
    AND x->'derived'->>'readiness' IN ('ready','approved')
    AND x->'derived'->>'execution_status'<>'executed'
    AND (x->'derived'->>'needs_review')::boolean IS FALSE
    AND (x->>'recorded_at')::timestamptz<=p_as_of
    AND pogo.planning_time(x->'document'->'due_at')>p_as_of
    AND (SELECT count(*) FROM jsonb_array_elements(coalesce(x->'document'->'pokemon','[]')) y WHERE y->>'id'=pid::text AND (y->>'version')::bigint=r.version AND y->>'role'='target')=1;
  IF plan_hits=1 THEN plan:='true';
  ELSIF jsonb_array_length(actions)>0 THEN blockers:=blockers||'["active_plan_candidate_review"]'::jsonb; END IF;
  IF plan_hits>1 THEN blockers:=blockers||'["multiple_potentially_incompatible_plans"]'::jsonb; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,'version',p.version) ORDER BY p.id),'[]') INTO group_refs FROM pogo.pokemon p WHERE p.status='owned' AND p.species_name IS NOT DISTINCT FROM r.species_name AND p.form IS NOT DISTINCT FROM r.form;
  FOR c IN SELECT x FROM jsonb_array_elements(pack->'criteria') x ORDER BY x->>'criterion_id' LOOP
   code:=c->>'criterion_id';st:=CASE code WHEN 'COL.PERSONAL' THEN personal WHEN 'COL.HUNDO' THEN hundo WHEN 'COL.NUNDO' THEN nundo WHEN 'SAFE.SHADOW' THEN shadow WHEN 'USE.PLAN' THEN plan ELSE 'unknown' END;
   criteria:=criteria||jsonb_build_array(jsonb_build_object('criterion_id',code,'criterion_version',c->'version','kind',c->>'kind','state',st,'reason_code',CASE WHEN code IN ('COL.PERSONAL','COL.HUNDO','COL.NUNDO','SAFE.SHADOW') THEN 'selected_facts_and_evidence' WHEN code='USE.PLAN' AND plan='true' THEN 'current_explicit_time_bounded_target' WHEN code IN ('PVP.ELIGIBLE','PVP.IV_BULK') THEN 'see_context_results_no_global_aggregation' ELSE 'pilot_input_or_predicate_not_available' END));
  END LOOP;
  st:=CASE WHEN personal='true' AND protected_until IS NULL THEN 'BEHALTEN' WHEN hundo='true' OR nundo='true' THEN 'BEHALTEN' WHEN personal='true' OR plan='true' THEN 'BEFRISTET_BEHALTEN' ELSE 'PRÜFEN' END;
  results:=results||jsonb_build_array(jsonb_build_object('pokemon_id',pid,'pokemon_version',r.version,'species',r.species_name,'cp',r.cp,'status',st,'criteria',criteria,'iv',iv,'evidence_refs',evidence_refs,'assessment_refs',refs,'pvp_contexts',context_results,'planning_refs',actions,'proven_temporary_plan_refs',CASE WHEN plan='true' THEN plan_refs ELSE '[]'::jsonb END,'same_species_form_group',group_refs,'comparison_scope_complete',false,'selected_slots','[]'::jsonb,'replacement_uuids','[]'::jsonb,'blocking_reasons',blockers,'review_at',CASE WHEN plan='true' THEN least(protected_until,plan_due) ELSE protected_until END));
 END LOOP;
 RETURN jsonb_build_object('mode','pilot_assertion_only','interpreter_version','1.0','rule_revision',p_rule_revision,'as_of',p_as_of,'transfer_recommendations_enabled',false,'results',results);
END $function$;