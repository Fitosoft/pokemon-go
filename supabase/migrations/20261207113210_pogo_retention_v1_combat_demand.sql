
CREATE FUNCTION pogo.retention_combat_state(p_id uuid,p_rule_revision integer,p_as_of timestamptz)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO '' AS $f$
DECLARE pack jsonb; cfg jsonb; r pogo.pokemon%rowtype; j jsonb; d jsonb; g jsonb; ass jsonb; ex jsonb; mr jsonb; m jsonb; q jsonb; rr jsonb; slot_results jsonb:='[]'; resource_refs jsonb; reasons jsonb; refs jsonb; k text; role_key text; scenario text; typ text; demand text; selection text; capability text; eligibility text; performance text; mega_state text:='unknown'; max_state text:='unknown'; identity_verified boolean; historical_activation boolean; valid boolean; verified_role boolean; damage numeric; reference_damage numeric; obs timestamptz; until_at timestamptz; pack_time timestamptz; review_at timestamptz; field_refs jsonb; iv jsonb; form_ok boolean; current_assessment boolean; target_type_ok boolean; source_ok boolean; has_goal boolean;
BEGIN
 IF p_as_of IS NULL OR NOT isfinite(p_as_of) OR p_as_of>clock_timestamp() THEN RAISE EXCEPTION 'invalid combat time'; END IF;
 SELECT content::jsonb,changed_at INTO pack,pack_time FROM pogo_meta.project_config WHERE config_key='retention_v1_pilot' AND is_current AND version=p_rule_revision;
 IF pack IS NULL OR pack->>'mode' IS DISTINCT FROM 'pilot' OR pack_time>p_as_of THEN RAISE EXCEPTION 'combat pilot pack unavailable'; END IF;
 cfg:=pack->'combat_increment';
 -- Preserve the previous pilot revision during deployment; it has no C data.
 IF cfg IS NULL AND p_rule_revision=4 THEN RETURN jsonb_build_object('criteria',jsonb_build_object('MEGA.BONUS','unknown','MAX.ATTACK','unknown'),'demands','[]'::jsonb,'assignment_verified',false,'transfer_recommendations_enabled',false);END IF;
 IF cfg->>'format' IS DISTINCT FROM '1' OR jsonb_typeof(cfg->'demands') IS DISTINCT FROM 'array' OR jsonb_typeof(cfg->'mega_forms') IS DISTINCT FROM 'array' OR jsonb_array_length(cfg->'demands')>60 OR jsonb_array_length(cfg->'mega_forms')>30 THEN RAISE EXCEPTION 'invalid combat pack'; END IF;
 IF (SELECT count(DISTINCT x->>'id') FROM jsonb_array_elements(cfg->'demands') x)<>jsonb_array_length(cfg->'demands') OR (SELECT count(DISTINCT x->>'slot_key') FROM jsonb_array_elements(cfg->'demands') x)<>jsonb_array_length(cfg->'demands') OR (SELECT count(DISTINCT x->>'id') FROM jsonb_array_elements(cfg->'mega_forms') x)<>jsonb_array_length(cfg->'mega_forms') THEN RAISE EXCEPTION 'duplicate or missing combat reference identity'; END IF;
 SELECT * INTO r FROM pogo.pokemon WHERE id=p_id AND status='owned' AND updated_at<=p_as_of;
 IF NOT FOUND THEN RAISE EXCEPTION 'combat pokemon unavailable'; END IF;
 j:=to_jsonb(r);iv:=pogo.retention_iv_state(p_id,p_as_of);
 identity_verified:=pogo.retention_verified_field(p_id,'species_name',j->'species_name',p_as_of);
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',e.id,'field',e.field_name,'value',e.observed_value,'quality',e.verification_status) ORDER BY e.field_name,e.id),'[]') INTO field_refs FROM pogo.pokemon_field_evidence e WHERE e.pokemon_id=p_id AND e.is_current AND e.recorded_at<=p_as_of AND e.field_name IN ('species_name','form','max_type','max_battle_eligible','max_move_type','max_attack_level','fast_move','charged_move_1','cp');
 FOR d IN SELECT value FROM jsonb_array_elements(cfg->'demands') WHERE value->>'pokemon_id'=p_id::text ORDER BY value->>'id' LOOP
  role_key:=d->>'role'; scenario:=d->>'scenario_key';typ:=d->>'attack_type';
  reasons:='[]';refs:='[]';resource_refs:='[]'; demand:='unknown';selection:='unknown';capability:='unknown';eligibility:='unknown';performance:='unknown';historical_activation:=false;current_assessment:=false;review_at:=NULL;damage:=NULL;reference_damage:=NULL;g:=NULL;ass:=NULL;ex:=NULL;mr:=NULL;
  obs:=pogo.planning_time(d->'verified_at');until_at:=pogo.planning_time(d->'valid_until');
  valid:=coalesce(d->>'version'=r.version::text AND d->>'species'=r.species_name AND d->>'quantity'='1' AND d->>'demand_status' IN ('provisional','confirmed') AND d->>'source_type' IN ('owner_review','user','test') AND ((d->>'source_type'='test')=(r.species_name LIKE 'test_retention_%')) AND coalesce(btrim(d->>'source_ref'),'')<>'' AND coalesce(btrim(d->>'id'),'')<>'' AND coalesce(btrim(d->>'slot_key'),'')<>'' AND coalesce(btrim(scenario),'')<>'' AND obs<=p_as_of AND until_at>p_as_of AND role_key IN ('mega_bonus','max_attacker','gl_entry'),false);
  IF NOT valid THEN reasons:=reasons||'["stale_or_invalid_demand_reference"]'::jsonb; END IF;
  IF d ? 'goal' THEN
   SELECT x INTO g FROM jsonb_array_elements(pogo.get_planning_overview('goal',NULL)) x WHERE x->>'object_id'=d->'goal'->>'id' AND x->>'version'=d->'goal'->>'version' AND (x->>'recorded_at')::timestamptz<=p_as_of;
   IF g IS NOT NULL THEN refs:=refs||jsonb_build_array(jsonb_build_object('kind','goal','id',g->>'object_id','version',g->'version','status',g->'document'->>'status'));END IF;
  END IF;
  has_goal:=coalesce(g->'document'->>'status'='active' AND g->'evidence'->>'verification_status'='verified',false);
  IF d ? 'assessment' THEN
   SELECT x INTO ass FROM jsonb_array_elements(pogo.get_pokemon_assessments(p_id,NULL)) x WHERE x->>'object_id'=d->'assessment'->>'id' AND x->>'version'=d->'assessment'->>'version' AND (x->>'recorded_at')::timestamptz<=p_as_of;
   current_assessment:=coalesce(ass->'document'->>'status'='current' AND (ass->'derived'->>'needs_review')::boolean IS FALSE AND ass->'document'->>'pokemon_version'=r.version::text AND NOT (iv->>'conflict')::boolean,false);
   IF ass IS NOT NULL THEN refs:=refs||jsonb_build_array(jsonb_build_object('kind','assessment','id',ass->>'object_id','version',ass->'version','domain',ass->'document'->>'domain','context_key',ass->'document'->>'context_key','current_basis',current_assessment,'quality',ass->'evidence'->>'verification_status'));END IF;
   IF NOT current_assessment THEN reasons:=reasons||'["assessment_missing_or_stale"]'::jsonb;END IF;
  END IF;
  IF role_key IN ('mega_bonus','max_attacker') AND NOT has_goal THEN valid:=false;reasons:=reasons||'["goal_missing_stale_or_unverified"]'::jsonb;END IF;
  IF role_key='gl_entry' AND NOT current_assessment THEN valid:=false;END IF;
  IF valid THEN
   demand:=d->>'demand_status';review_at:=until_at;
   IF demand='confirmed' AND d->>'selection_status'='explicit_candidate' AND coalesce(btrim(d->>'selection_source_ref'),'')<>'' THEN selection:='explicit_candidate';END IF;
   IF demand<>'confirmed' THEN reasons:=reasons||'["demand_provisional"]'::jsonb;END IF;
   IF selection='unknown' THEN reasons:=reasons||'["selection_not_confirmed"]'::jsonb;END IF;
   IF NOT identity_verified THEN reasons:=reasons||'["individual_identity_not_verified"]'::jsonb;END IF;
   IF role_key='mega_bonus' THEN
    SELECT x INTO mr FROM jsonb_array_elements(cfg->'mega_forms') x WHERE x->>'id'=d->>'mega_form_ref';
    form_ok:=coalesce(mr->>'species'=r.species_name AND mr->>'form'=r.form AND identity_verified AND pogo.retention_verified_field(p_id,'form',j->'form',p_as_of),false);
    target_type_ok:=coalesce(jsonb_typeof(mr->'catch_types')='array' AND jsonb_typeof(d->'catch_types')='array' AND jsonb_array_length(d->'catch_types') BETWEEN 1 AND 2 AND mr->'catch_types' @> d->'catch_types' AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements_text(d->'catch_types') t WHERE t NOT IN ('normal','fire','water','electric','grass','ice','fighting','poison','ground','flying','psychic','bug','rock','ghost','dragon','dark','steel','fairy')) AND coalesce(btrim(mr->>'source_ref'),'')<>'' AND pogo.planning_time(mr->'verified_at')<=p_as_of AND pogo.planning_time(mr->'valid_until')>p_as_of,false);
    IF d ? 'execution' THEN
     SELECT x INTO ex FROM jsonb_array_elements(pogo.get_planning_overview('execution',NULL)) x WHERE x->>'object_id'=d->'execution'->>'id' AND x->>'version'=d->'execution'->>'version' AND (x->>'recorded_at')::timestamptz<=p_as_of;
     historical_activation:=coalesce(ex->'document'->>'status'='confirmed' AND ex->'document'->>'unit'='activation' AND ex->'document'->>'action_type'='other' AND ex->'evidence'->>'verification_status'='verified' AND (SELECT count(*) FROM jsonb_array_elements(coalesce(ex->'document'->'pokemon','[]')) x WHERE x->>'id'=p_id::text AND x->>'role'='target')=1 AND EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(ex->'document'->'costs','[]')) x WHERE x->>'code'=mr->>'energy_code' AND x->>'quality'='confirmed' AND x->>'direction'='consume' AND (x->>'quantity')::numeric>0 AND x->>'history_id' IS NOT NULL),false);
     IF ex IS NOT NULL THEN refs:=refs||jsonb_build_array(jsonb_build_object('kind','execution','id',ex->>'object_id','version',ex->'version','historical_activation',historical_activation,'observed_from',ex->'evidence'->'observed_from','observed_to',ex->'evidence'->'observed_to'));END IF;
    END IF;
    SELECT coalesce(jsonb_agg(jsonb_build_object('code',c.code,'balance_id',b.id,'version',b.version,'quantity',b.quantity,'basis_history_id',b.basis_history_id,'effective_to',b.effective_to,'needs_reconcile',b.needs_reconcile) ORDER BY b.id),'[]') INTO resource_refs FROM pogo.resource_catalog c JOIN pogo.resource_balances b ON b.resource_id=c.id WHERE c.code=mr->>'energy_code' AND b.updated_at<=p_as_of;
    IF NOT form_ok THEN reasons:=reasons||'["mega_identity_or_form_unverified"]'::jsonb;END IF;
    IF NOT target_type_ok THEN reasons:=reasons||'["mega_type_reference_missing_or_stale"]'::jsonb;END IF;
    IF NOT historical_activation THEN reasons:=reasons||'["mega_activation_unproven"]'::jsonb;END IF;
    IF form_ok AND target_type_ok AND historical_activation THEN capability:='true';eligibility:='true';END IF;
    IF capability='true' AND demand='confirmed' AND selection='explicit_candidate' THEN mega_state:='true';END IF;
    reasons:=reasons||'["current_mega_level_cooldown_and_cost_unknown"]'::jsonb;
   ELSIF role_key='max_attacker' THEN
    verified_role:=coalesce(r.max_battle_eligible IS TRUE AND r.max_type IN ('dynamax','gigantamax') AND r.max_move_type=typ AND r.max_attack_level>=1 AND pogo.retention_verified_field(p_id,'max_battle_eligible',j->'max_battle_eligible',p_as_of) AND pogo.retention_verified_field(p_id,'max_type',j->'max_type',p_as_of) AND pogo.retention_verified_field(p_id,'max_move_type',j->'max_move_type',p_as_of) AND pogo.retention_verified_field(p_id,'max_attack_level',j->'max_attack_level',p_as_of),false);
    IF verified_role THEN capability:='true';eligibility:='true';ELSE reasons:=reasons||'["max_role_fields_unverified"]'::jsonb;END IF;
    IF current_assessment AND ass->'document'->>'domain'='dyna' AND ass->'document'->>'context_key'=scenario AND ass->'document'->'context'->>'scenario'=scenario AND ass->'document'->'context'->>'role'='Angreifer' AND d->>'scenario_kind'='boss' AND ass->'evidence'->>'verification_status'='verified' AND pogo.planning_time(ass->'document'->'valid_until')>p_as_of AND coalesce(btrim(d->>'performance_source_ref'),'')<>'' THEN
     FOR m IN SELECT value FROM jsonb_array_elements(coalesce(ass->'document'->'metrics','[]')) LOOP
      IF m->>'unit'='damage' AND m->>'source_ref'=d->>'performance_source_ref' AND jsonb_typeof(m->'value')='number' THEN
       IF m->>'key'='max_damage' THEN damage:=(m->>'value')::numeric;ELSIF m->>'key'='reference_damage' THEN reference_damage:=(m->>'value')::numeric;END IF;
      END IF;
     END LOOP;
     IF verified_role AND identity_verified AND damage>0 AND reference_damage>0 AND NOT (iv->>'conflict')::boolean THEN
      performance:=CASE WHEN damage/reference_damage>=0.9 THEN 'true' ELSE 'false' END;
      IF performance='true' AND demand='confirmed' THEN max_state:='true';END IF;
     END IF;
    ELSE reasons:=reasons||'["max_performance_scenario_not_verified"]'::jsonb;END IF;
    IF performance='unknown' THEN reasons:=reasons||'["relative_max_damage_unknown"]'::jsonb;END IF;
   ELSIF role_key='gl_entry' THEN
    IF current_assessment AND ass->'document'->>'domain'='pvp' AND ass->'document'->>'context_key'=scenario AND ass->'document'->'context'->>'target_species'=r.species_name AND EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(ass->'document'->'metrics','[]')) m WHERE m->>'key'='cp_cap' AND m->>'unit'='WP' AND m->'value'='1500'::jsonb) THEN
     eligibility:=CASE ass->'document'->'context'->>'eligibility' WHEN 'eligible' THEN 'true' WHEN 'ineligible' THEN 'false' ELSE 'unknown' END;
    ELSE reasons:=reasons||'["gl_context_not_current_or_matching"]'::jsonb;END IF;
    reasons:=reasons||'["current_meta_move_access_and_slot_assignment_unknown"]'::jsonb;
   END IF;
  END IF;
  slot_results:=slot_results||jsonb_build_array(jsonb_build_object('id',d->>'id','slot_key',d->>'slot_key','role',role_key,'scenario_key',scenario,'scenario_kind',d->>'scenario_kind','quantity',d->'quantity','pokemon_version',r.version,'demand_state',demand,'selection_state',selection,'identity_verified',identity_verified,'role_capability',capability,'eligibility',eligibility,'eligibility_quality',CASE WHEN role_key='gl_entry' THEN ass->'evidence'->>'verification_status' WHEN capability='true' THEN 'verified' ELSE 'unknown' END,'performance',performance,'damage',damage,'reference_damage',reference_damage,'historical_activation',historical_activation,'mega_level','unknown','free_activation','unknown','current_cost','unknown','current_meta','unknown','assignment_verified',false,'review_at',review_at,'source_ref',d->>'source_ref','refs',refs,'resource_refs',resource_refs,'blocking_reasons',reasons));
 END LOOP;
 RETURN jsonb_build_object('criteria',jsonb_build_object('MEGA.BONUS',mega_state,'MAX.ATTACK',max_state),'demands',slot_results,'field_refs',field_refs,'assignment_verified',false,'transfer_recommendations_enabled',false);
END $f$;
REVOKE ALL ON FUNCTION pogo.retention_combat_state(uuid,integer,timestamptz) FROM PUBLIC,anon,authenticated,service_role,pogo_reader;
GRANT EXECUTE ON FUNCTION pogo.retention_combat_state(uuid,integer,timestamptz) TO postgres;

CREATE OR REPLACE FUNCTION pogo.preview_retention(p_pokemon_ids uuid[], p_rule_revision integer, p_as_of timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE pack jsonb; r pogo.pokemon%rowtype; pid uuid; iv jsonb; criteria jsonb; results jsonb:='[]'; blockers jsonb; refs jsonb; actions jsonb; ass jsonb; a jsonb; doc jsonb; c jsonb; code text; st text; personal text; shadow text; hundo text; nundo text; plan text; eligible text; bulk text; metrics jsonb; rank_v numeric; stat_v numeric; pop_v numeric; cap_v numeric; context_key text; context_results jsonb; evidence_refs jsonb; protected_until timestamptz; group_refs jsonb; pvp_count integer; stale boolean; selected boolean; params jsonb; active_ref jsonb; config_time timestamptz; plan_due timestamptz; plan_hits integer; plan_refs jsonb; coll jsonb; combat jsonb;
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
  coll:=pogo.retention_collection_state(pid,p_rule_revision,p_as_of);
  combat:=pogo.retention_combat_state(pid,p_rule_revision,p_as_of);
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
   stale:=coalesce((a->'derived'->>'needs_review')::boolean,true) OR (a->>'recorded_at')::timestamptz>p_as_of OR (iv->>'conflict')::boolean;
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
   code:=c->>'criterion_id';st:=CASE code WHEN 'COL.PERSONAL' THEN personal WHEN 'COL.HUNDO' THEN hundo WHEN 'COL.NUNDO' THEN nundo WHEN 'SAFE.SHADOW' THEN shadow WHEN 'USE.PLAN' THEN plan ELSE coalesce(coll->'criteria'->>code,combat->'criteria'->>code,'unknown') END;
   criteria:=criteria||jsonb_build_array(jsonb_build_object('criterion_id',code,'criterion_version',c->'version','kind',c->>'kind','state',st,'reason_code',CASE WHEN code IN ('COL.PERSONAL','COL.HUNDO','COL.NUNDO','SAFE.SHADOW') THEN 'selected_facts_and_evidence' WHEN coll->'criteria' ? code THEN CASE WHEN st='true' THEN 'typed_positive_collection_evidence' ELSE 'collection_evidence_or_demand_incomplete' END WHEN combat->'criteria' ? code THEN CASE WHEN st='true' THEN 'typed_positive_combat_evidence' ELSE 'combat_demand_or_evidence_incomplete' END WHEN code='USE.PLAN' AND plan='true' THEN 'current_explicit_time_bounded_target' WHEN code IN ('PVP.ELIGIBLE','PVP.IV_BULK') THEN 'see_context_results_no_global_aggregation' ELSE 'pilot_input_or_predicate_not_available' END));
  END LOOP;
  st:=CASE WHEN personal='true' AND protected_until IS NULL THEN 'BEHALTEN' WHEN hundo='true' OR nundo='true' OR EXISTS(SELECT 1 FROM jsonb_each_text(coll->'criteria') z WHERE z.value='true') OR combat->'criteria'->>'MEGA.BONUS'='true' THEN 'BEHALTEN' WHEN personal='true' OR plan='true' THEN 'BEFRISTET_BEHALTEN' ELSE 'PRÜFEN' END;
  results:=results||jsonb_build_array(jsonb_build_object('pokemon_id',pid,'pokemon_version',r.version,'species',r.species_name,'cp',r.cp,'status',st,'criteria',criteria,'iv',iv,'evidence_refs',evidence_refs,'assessment_refs',refs,'pvp_contexts',context_results,'planning_refs',actions,'proven_temporary_plan_refs',CASE WHEN plan='true' THEN plan_refs ELSE '[]'::jsonb END,'same_species_form_group',group_refs,'collection',coll,'combat',combat,'comparison_scope_complete',false,'selected_slots',coll->'selected_collection_slots','replacement_uuids','[]'::jsonb,'blocking_reasons',blockers,'review_at',CASE WHEN plan='true' THEN least(protected_until,plan_due) ELSE protected_until END));
 END LOOP;
 RETURN jsonb_build_object('mode','pilot_combat_increment','interpreter_version','1.2','rule_revision',p_rule_revision,'as_of',p_as_of,'transfer_recommendations_enabled',false,'results',results);
END $function$;