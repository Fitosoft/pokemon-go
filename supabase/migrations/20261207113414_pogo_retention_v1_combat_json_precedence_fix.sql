CREATE OR REPLACE FUNCTION pogo.retention_combat_state(p_id uuid, p_rule_revision integer, p_as_of timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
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
    target_type_ok:=coalesce(jsonb_typeof(mr->'catch_types')='array' AND jsonb_typeof(d->'catch_types')='array' AND jsonb_array_length(d->'catch_types') BETWEEN 1 AND 2 AND (mr->'catch_types') @> (d->'catch_types') AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements_text(d->'catch_types') t WHERE t NOT IN ('normal','fire','water','electric','grass','ice','fighting','poison','ground','flying','psychic','bug','rock','ghost','dragon','dark','steel','fairy')) AND coalesce(btrim(mr->>'source_ref'),'')<>'' AND pogo.planning_time(mr->'verified_at')<=p_as_of AND pogo.planning_time(mr->'valid_until')>p_as_of,false);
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
    IF current_assessment AND ass->'document'->>'domain'='pvp' AND ass->'document'->>'context_key'=scenario AND ass->'document'->'context'->>'target_species'=r.species_name AND EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(ass->'document'->'metrics','[]')) AS mt(metric) WHERE mt.metric->>'key'='cp_cap' AND mt.metric->>'unit'='WP' AND mt.metric->'value'='1500'::jsonb) THEN
     eligibility:=CASE ass->'document'->'context'->>'eligibility' WHEN 'eligible' THEN 'true' WHEN 'ineligible' THEN 'false' ELSE 'unknown' END;
    ELSE reasons:=reasons||'["gl_context_not_current_or_matching"]'::jsonb;END IF;
    reasons:=reasons||'["current_meta_move_access_and_slot_assignment_unknown"]'::jsonb;
   END IF;
  END IF;
  slot_results:=slot_results||jsonb_build_array(jsonb_build_object('id',d->>'id','slot_key',d->>'slot_key','role',role_key,'scenario_key',scenario,'scenario_kind',d->>'scenario_kind','quantity',d->'quantity','pokemon_version',r.version,'demand_state',demand,'selection_state',selection,'identity_verified',identity_verified,'role_capability',capability,'eligibility',eligibility,'eligibility_quality',CASE WHEN role_key='gl_entry' THEN ass->'evidence'->>'verification_status' WHEN capability='true' THEN 'verified' ELSE 'unknown' END,'performance',performance,'damage',damage,'reference_damage',reference_damage,'historical_activation',historical_activation,'mega_level','unknown','free_activation','unknown','current_cost','unknown','current_meta','unknown','assignment_verified',false,'review_at',review_at,'source_ref',d->>'source_ref','refs',refs,'resource_refs',resource_refs,'blocking_reasons',reasons));
 END LOOP;
 RETURN jsonb_build_object('criteria',jsonb_build_object('MEGA.BONUS',mega_state,'MAX.ATTACK',max_state),'demands',slot_results,'field_refs',field_refs,'assignment_verified',false,'transfer_recommendations_enabled',false);
END $function$;