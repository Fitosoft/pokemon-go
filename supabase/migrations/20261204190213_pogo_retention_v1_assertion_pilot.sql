
-- Retention V1: strictly scoped pilot. No new table, no automatic transfer.
CREATE OR REPLACE FUNCTION pogo.guard_write()
RETURNS trigger LANGUAGE plpgsql SET search_path TO '' AS $function$
DECLARE ctx text;
BEGIN
 GET DIAGNOSTICS ctx = PG_CONTEXT;
 IF TG_OP IN ('DELETE','TRUNCATE') OR NOT EXISTS (
   SELECT 1 FROM regexp_split_to_table(ctx,chr(10)) AS line
   WHERE line ~ '^PL/pgSQL function (pogo\.)?(write_pokemon\(text,uuid,bigint,jsonb,jsonb,jsonb\)|record_observation\(text,uuid,bigint,text,jsonb,jsonb\)) line [0-9]+ at (SQL statement|EXECUTE)$'
   OR (TG_TABLE_SCHEMA='pogo' AND TG_TABLE_NAME IN ('operations','pokemon_field_evidence','change_log')
       AND line ~ '^PL/pgSQL function (pogo\.)?record_iv_range\(text,text,uuid,bigint,text,integer,jsonb\) line [0-9]+ at SQL statement$')
 ) THEN RAISE EXCEPTION USING errcode='P0301',message='direct write blocked; use controlled pogo function'; END IF;
 RETURN NULL;
END $function$;

CREATE FUNCTION pogo.retention_iv_summary(p_min integer[],p_max integer[],p_stars integer DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path TO '' AS $function$
DECLARE n integer; lo integer; hi integer; zero_n integer; perfect_n integer; i integer;
BEGIN
 IF p_min IS NULL OR p_max IS NULL OR array_ndims(p_min)<>1 OR array_ndims(p_max)<>1 OR cardinality(p_min)<>3 OR cardinality(p_max)<>3 OR array_lower(p_min,1)<>1 OR array_lower(p_max,1)<>1 OR array_position(p_min,NULL) IS NOT NULL OR array_position(p_max,NULL) IS NOT NULL OR (p_stars IS NOT NULL AND p_stars NOT BETWEEN 0 AND 4) THEN RAISE EXCEPTION 'invalid IV constraint shape'; END IF;
 FOR i IN 1..3 LOOP
 IF p_min[i] NOT BETWEEN 0 AND 15 OR p_max[i] NOT BETWEEN 0 AND 15 THEN RAISE EXCEPTION 'invalid IV bound'; END IF;
 END LOOP;
 SELECT count(*)::integer,min(a+d+s),max(a+d+s),count(*) FILTER(WHERE a+d+s=0)::integer,count(*) FILTER(WHERE a+d+s=45)::integer INTO n,lo,hi,zero_n,perfect_n
 FROM generate_series(p_min[1],p_max[1]) a CROSS JOIN generate_series(p_min[2],p_max[2]) d CROSS JOIN generate_series(p_min[3],p_max[3]) s
 WHERE p_stars IS NULL OR pogo.appraisal_stars_from_total(a+d+s)=p_stars;
 RETURN jsonb_build_object('combinations',n,'min_total',lo,'max_total',hi,'hundo',CASE WHEN n=0 THEN 'unknown' WHEN perfect_n=n THEN 'true' WHEN perfect_n=0 THEN 'false' ELSE 'unknown' END,'nundo',CASE WHEN n=0 THEN 'unknown' WHEN zero_n=n THEN 'true' WHEN zero_n=0 THEN 'false' ELSE 'unknown' END,'conflict',n=0);
END $function$;

CREATE FUNCTION pogo.record_iv_range(p_key text,p_actor text,p_id uuid,p_expected bigint,p_axis text,p_filter_code integer,p_evidence jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path TO '' AS $function$
DECLARE op pogo.operations%rowtype; r pogo.pokemon%rowtype; payload jsonb; val jsonb; answer jsonb; eid uuid; prior uuid; old_e pogo.pokemon_field_evidence%rowtype; obs timestamptz; ver timestamptz; expected_filter text; mode text; low integer; high integer;
BEGIN
 IF p_key IS NULL OR btrim(p_key)='' OR p_actor IS NULL OR p_id IS NULL OR p_expected IS NULL OR p_expected<1 OR p_axis IS NULL OR p_axis NOT IN ('attack','defense','stamina') OR p_filter_code IS NULL OR p_filter_code NOT BETWEEN 0 AND 4 OR jsonb_typeof(p_evidence) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'invalid IV range request'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_object_keys(p_evidence) k WHERE k NOT IN ('source_type','source_ref','verification_status','observed_at','verified_at','filter','supersedes','correction_reason')) OR p_evidence->>'verification_status' IS DISTINCT FROM 'verified' OR coalesce(btrim(p_evidence->>'source_ref'),'')='' THEN RAISE EXCEPTION 'invalid IV range evidence'; END IF;
 expected_filter:=p_filter_code::text||CASE p_axis WHEN 'attack' THEN 'angriffs-wert' WHEN 'defense' THEN 'verteidigungs-wert' ELSE 'kp' END;
 IF p_evidence->>'filter' IS DISTINCT FROM expected_filter THEN RAISE EXCEPTION 'unsupported or mismatched positive filter'; END IF;
 obs:=pogo.planning_time(p_evidence->'observed_at'); ver:=pogo.planning_time(p_evidence->'verified_at');
 IF obs IS NULL OR ver IS NULL OR obs>ver OR ver>clock_timestamp() THEN RAISE EXCEPTION 'invalid IV evidence time'; END IF;
 IF (p_evidence ? 'supersedes') IS DISTINCT FROM (p_evidence ? 'correction_reason') OR (p_evidence ? 'supersedes' AND (coalesce(btrim(p_evidence->>'correction_reason'),'')='' OR p_evidence->>'supersedes' IS NULL)) THEN RAISE EXCEPTION 'invalid correction'; END IF;
 SELECT content::jsonb->>'mode' INTO mode FROM pogo_meta.project_config WHERE config_key='retention_v1_pilot' AND is_current;
 IF NOT EXISTS(SELECT 1 FROM pogo_meta.system_state WHERE singleton AND readiness IN ('pilot','released')) OR NOT coalesce(((mode='pilot' AND p_actor='99' AND p_evidence->>'source_type'='test') OR (mode='released' AND p_actor='01' AND p_evidence->>'source_type' IN ('screenshot','user'))),false) THEN RAISE EXCEPTION 'IV range writes not released for actor'; END IF;
 -- NULL must fail closed even if metadata is absent.
 IF mode IS NULL OR p_evidence->>'source_type' IS NULL THEN RAISE EXCEPTION 'IV range gate missing'; END IF;
 payload:=jsonb_build_object('actor',p_actor,'id',p_id,'expected',p_expected,'axis',p_axis,'code',p_filter_code,'evidence',p_evidence);
 INSERT INTO pogo.operations(idempotency_key,operation_type,payload) VALUES(p_key,'record_iv_range',payload) ON CONFLICT(idempotency_key) DO NOTHING;
 SELECT * INTO op FROM pogo.operations WHERE idempotency_key=p_key FOR UPDATE;
 IF op.operation_type<>'record_iv_range' OR op.payload IS DISTINCT FROM payload THEN RAISE EXCEPTION 'idempotency conflict'; END IF;
 IF op.result IS NOT NULL THEN RETURN op.result; END IF;
 SELECT * INTO r FROM pogo.pokemon WHERE id=p_id FOR UPDATE;
 IF NOT FOUND OR r.version<>p_expected OR r.status IS DISTINCT FROM 'owned' THEN RAISE EXCEPTION 'version conflict or not owned'; END IF;
 IF mode='pilot' AND NOT EXISTS(SELECT 1 FROM pogo.change_log l JOIN pogo.operations o ON o.id=l.operation_id WHERE l.pokemon_id=p_id AND l.action='insert' AND o.operation_type='write_pokemon' AND o.payload->'evidence'->'species_name'->>'source_type'='test' AND r.species_name LIKE 'test_retention_%') THEN RAISE EXCEPTION 'pilot writes require synthetic test pokemon'; END IF;
 IF obs<r.updated_at THEN RAISE EXCEPTION 'observation predates current pokemon revision; reverify'; END IF;
 IF p_evidence ? 'supersedes' THEN
  prior:=(p_evidence->>'supersedes')::uuid;
  SELECT * INTO old_e FROM pogo.pokemon_field_evidence WHERE id=prior AND pokemon_id=p_id AND field_name='iv_range' AND observed_value->>'axis'=p_axis;
  IF NOT FOUND OR old_e.observed_at>obs OR EXISTS(SELECT 1 FROM pogo.pokemon_field_evidence e WHERE e.pokemon_id=p_id AND e.field_name='iv_range' AND e.observed_value->>'supersedes'=prior::text) THEN RAISE EXCEPTION 'invalid or superseded IV evidence'; END IF;
 END IF;
 low:=(ARRAY[0,1,6,11,15])[p_filter_code+1]; high:=(ARRAY[0,5,10,14,15])[p_filter_code+1];
 val:=jsonb_build_object('axis',p_axis,'min',low,'max',high,'filter',expected_filter,'pokemon_version',p_expected,'supersedes',prior,'correction_reason',p_evidence->>'correction_reason');
 INSERT INTO pogo.pokemon_field_evidence(pokemon_id,field_name,observed_value,source_type,source_ref,verification_status,observed_at,verified_at,is_current,operation_id)
 VALUES(p_id,'iv_range',val,p_evidence->>'source_type',p_evidence->>'source_ref','verified',obs,ver,false,op.id) RETURNING id INTO eid;
 INSERT INTO pogo.change_log(pokemon_id,operation_id,action,before_data,after_data) VALUES(p_id,op.id,'evidence',to_jsonb(r),jsonb_build_object('evidence_id',eid,'field','iv_range','value',val));
 answer:=jsonb_build_object('pokemon_id',p_id,'version',r.version,'evidence_id',eid,'operation_id',op.id,'value',val);
 UPDATE pogo.operations SET result=answer,completed_at=now() WHERE id=op.id;
 RETURN answer;
END $function$;

CREATE FUNCTION pogo.retention_iv_state(p_id uuid,p_as_of timestamptz)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO '' AS $function$
DECLARE r pogo.pokemon%rowtype; e record; mins integer[]; maxs integer[]; i integer; v bigint; valid boolean; included jsonb:='[]'; excluded jsonb:='[]'; scalar_refs jsonb; out jsonb;
BEGIN
 IF p_as_of IS NULL OR NOT isfinite(p_as_of) OR p_as_of>statement_timestamp() THEN RAISE EXCEPTION 'invalid as_of'; END IF;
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
 IF EXISTS(SELECT 1 FROM pogo.pokemon_field_evidence f WHERE f.pokemon_id=p_id AND NOT f.is_current AND f.field_name IN ('iv_attack','iv_defense','iv_stamina','appraisal_stars') AND f.verification_status='conflicting' AND f.recorded_at<=p_as_of AND (f.observed_at IS NULL OR f.observed_at>=r.updated_at)) THEN
 out:=out||jsonb_build_object('conflict',true,'hundo','unknown','nundo','unknown','reason','unresolved_conflicting_observation');
 END IF;
 RETURN out||jsonb_build_object('pokemon_id',p_id,'pokemon_version',r.version,'min',mins,'max',maxs,'stars',r.appraisal_stars,'range_evidence_ids',included,'excluded_range_evidence_ids',excluded,'scalar_evidence',scalar_refs);
END $function$;

CREATE FUNCTION pogo.preview_retention(p_pokemon_ids uuid[],p_rule_revision integer,p_as_of timestamptz)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO '' AS $function$
DECLARE pack jsonb; r pogo.pokemon%rowtype; pid uuid; iv jsonb; criteria jsonb; results jsonb:='[]'; blockers jsonb; refs jsonb; actions jsonb; ass jsonb; a jsonb; doc jsonb; c jsonb; code text; st text; personal text; shadow text; hundo text; nundo text; plan text; eligible text; bulk text; metrics jsonb; rank_v numeric; stat_v numeric; pop_v numeric; cap_v numeric; context_key text; context_results jsonb; evidence_refs jsonb; protected_until timestamptz; group_refs jsonb; pvp_count integer; stale boolean; selected boolean; params jsonb; active_ref jsonb; config_time timestamptz;
BEGIN
 IF p_pokemon_ids IS NULL OR cardinality(p_pokemon_ids) NOT BETWEEN 1 AND 30 OR array_position(p_pokemon_ids,NULL) IS NOT NULL OR cardinality(p_pokemon_ids)<>(SELECT count(DISTINCT x) FROM unnest(p_pokemon_ids) x) OR p_rule_revision IS NULL OR p_as_of IS NULL OR NOT isfinite(p_as_of) OR p_as_of>statement_timestamp() THEN RAISE EXCEPTION 'invalid preview scope'; END IF;
 SELECT content::jsonb,changed_at INTO pack,config_time FROM pogo_meta.project_config WHERE config_key='retention_v1_pilot' AND is_current AND version=p_rule_revision;
 IF pack IS NULL OR pack->>'mode' IS DISTINCT FROM 'pilot' OR config_time>p_as_of OR jsonb_typeof(pack->'criteria') IS DISTINCT FROM 'array' OR jsonb_array_length(pack->'criteria')<>31 OR (SELECT count(DISTINCT x->>'criterion_id') FROM jsonb_array_elements(pack->'criteria') x)<>31 THEN RAISE EXCEPTION 'pilot rule pack unavailable or invalid'; END IF;
 SELECT x->'predicate'->'params' INTO params FROM jsonb_array_elements(pack->'criteria') x WHERE x->>'criterion_id'='PVP.IV_BULK';
 IF params->>'stat_product_pct_min' IS DISTINCT FROM '97' OR params->>'iv_rank_max' IS DISTINCT FROM '410' OR params->>'population' IS DISTINCT FROM '4096' THEN RAISE EXCEPTION 'unsupported pilot parameters'; END IF;
 FOR pid IN SELECT x FROM unnest(p_pokemon_ids) x ORDER BY x LOOP
  SELECT * INTO r FROM pogo.pokemon WHERE id=pid;
  IF NOT FOUND OR r.status IS DISTINCT FROM 'owned' OR r.updated_at>p_as_of THEN RAISE EXCEPTION 'missing, not owned or newer pokemon: %',pid; END IF;
  iv:=pogo.retention_iv_state(pid,p_as_of);
  hundo:=iv->>'hundo'; nundo:=iv->>'nundo'; personal:='unknown'; shadow:='unknown'; plan:='unknown'; protected_until:=NULL; criteria:='[]'; context_results:='[]'; blockers:='["comparison_and_protection_coverage_not_proven","pilot_no_transfer_release"]'; refs:='[]'; selected:=false;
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
  -- A current planned candidate is not yet a proven selected slot.
  IF jsonb_array_length(actions)>0 THEN blockers:=blockers||'["active_plan_candidate_review"]'::jsonb; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,'version',p.version) ORDER BY p.id),'[]') INTO group_refs FROM pogo.pokemon p WHERE p.status='owned' AND p.species_name IS NOT DISTINCT FROM r.species_name AND p.form IS NOT DISTINCT FROM r.form;
  FOR c IN SELECT x FROM jsonb_array_elements(pack->'criteria') x ORDER BY x->>'criterion_id' LOOP
   code:=c->>'criterion_id';st:=CASE code WHEN 'COL.PERSONAL' THEN personal WHEN 'COL.HUNDO' THEN hundo WHEN 'COL.NUNDO' THEN nundo WHEN 'SAFE.SHADOW' THEN shadow ELSE 'unknown' END;
   criteria:=criteria||jsonb_build_array(jsonb_build_object('criterion_id',code,'criterion_version',c->'version','kind',c->>'kind','state',st,'reason_code',CASE WHEN code IN ('COL.PERSONAL','COL.HUNDO','COL.NUNDO','SAFE.SHADOW') THEN 'selected_facts_and_evidence' WHEN code IN ('PVP.ELIGIBLE','PVP.IV_BULK') THEN 'see_context_results_no_global_aggregation' ELSE 'pilot_input_or_predicate_not_available' END));
  END LOOP;
  st:=CASE WHEN personal='true' AND protected_until IS NULL THEN 'BEHALTEN' WHEN hundo='true' OR nundo='true' THEN 'BEHALTEN' WHEN personal='true' THEN 'BEFRISTET_BEHALTEN' ELSE 'PRÜFEN' END;
  results:=results||jsonb_build_array(jsonb_build_object('pokemon_id',pid,'pokemon_version',r.version,'species',r.species_name,'cp',r.cp,'status',st,'criteria',criteria,'iv',iv,'evidence_refs',evidence_refs,'assessment_refs',refs,'pvp_contexts',context_results,'planning_refs',actions,'same_species_form_group',group_refs,'comparison_scope_complete',false,'selected_slots','[]'::jsonb,'replacement_uuids','[]'::jsonb,'blocking_reasons',blockers,'review_at',protected_until));
 END LOOP;
 RETURN jsonb_build_object('mode','pilot_assertion_only','interpreter_version','1.0','rule_revision',p_rule_revision,'as_of',p_as_of,'transfer_recommendations_enabled',false,'results',results);
END $function$;

REVOKE ALL ON FUNCTION pogo.retention_iv_summary(integer[],integer[],integer),pogo.record_iv_range(text,text,uuid,bigint,text,integer,jsonb),pogo.retention_iv_state(uuid,timestamptz),pogo.preview_retention(uuid[],integer,timestamptz) FROM PUBLIC,anon,authenticated,service_role,pogo_reader;
GRANT EXECUTE ON FUNCTION pogo.retention_iv_summary(integer[],integer[],integer),pogo.record_iv_range(text,text,uuid,bigint,text,integer,jsonb),pogo.retention_iv_state(uuid,timestamptz),pogo.preview_retention(uuid[],integer,timestamptz) TO postgres;
