
CREATE FUNCTION pogo.retention_verified_field(p_id uuid,p_field text,p_value jsonb,p_as_of timestamptz,p_evidence_id uuid DEFAULT NULL)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO '' AS $f$
 SELECT p_value IS NOT NULL AND p_value<>'null'::jsonb AND EXISTS(
 SELECT 1 FROM pogo.pokemon_field_evidence e WHERE e.pokemon_id=p_id AND e.field_name=p_field AND e.observed_value=p_value AND e.is_current AND e.verification_status='verified' AND e.verified_at<=p_as_of AND e.recorded_at<=p_as_of AND (e.observed_at IS NULL OR e.observed_at<=p_as_of) AND (p_evidence_id IS NULL OR e.id=p_evidence_id))
$f$;

CREATE FUNCTION pogo.retention_collection_fingerprint(p_id uuid)
RETURNS text LANGUAGE sql STABLE SET search_path TO '' AS $f$
 SELECT md5(coalesce(jsonb_agg(jsonb_build_array(e.id,e.field_name,e.observed_value,e.verification_status,e.is_current,e.verified_at,e.recorded_at) ORDER BY e.id),'[]'::jsonb)::text)
 FROM pogo.pokemon_field_evidence e WHERE e.pokemon_id=p_id AND (e.is_current OR e.field_name='iv_range' OR e.verification_status='conflicting')
$f$;

CREATE FUNCTION pogo.retention_iv_comparison(p_left jsonb,p_right jsonb)
RETURNS text LANGUAGE plpgsql IMMUTABLE SET search_path TO '' AS $f$
DECLARE lmin integer;lmax integer;rmin integer;rmax integer;
BEGIN
 IF jsonb_typeof(p_left) IS DISTINCT FROM 'object' OR jsonb_typeof(p_right) IS DISTINCT FROM 'object' OR p_left->>'conflict' IS DISTINCT FROM 'false' OR p_right->>'conflict' IS DISTINCT FROM 'false' THEN RETURN 'unknown';END IF;
 lmin:=(p_left->>'min_total')::integer;lmax:=(p_left->>'max_total')::integer;rmin:=(p_right->>'min_total')::integer;rmax:=(p_right->>'max_total')::integer;
 IF lmin IS NULL OR lmax IS NULL OR rmin IS NULL OR rmax IS NULL OR lmin NOT BETWEEN 0 AND 45 OR lmax NOT BETWEEN lmin AND 45 OR rmin NOT BETWEEN 0 AND 45 OR rmax NOT BETWEEN rmin AND 45 THEN RETURN 'unknown';END IF;
 RETURN CASE WHEN lmin>rmax THEN 'strictly_higher_total' WHEN rmin>lmax THEN 'strictly_lower_total' WHEN lmin=lmax AND rmin=rmax AND lmin=rmin THEN 'equal_total' ELSE 'overlap' END;
END $f$;

CREATE FUNCTION pogo.retention_iv_verified(p_id uuid,p_as_of timestamptz)
RETURNS boolean LANGUAGE plpgsql STABLE SET search_path TO '' AS $f$
DECLARE r jsonb;k text;iv jsonb;
BEGIN
 SELECT to_jsonb(p) INTO r FROM pogo.pokemon p WHERE p.id=p_id AND p.status='owned' AND p.updated_at<=p_as_of;
 IF r IS NULL THEN RETURN false;END IF;
 iv:=pogo.retention_iv_state(p_id,p_as_of);
 IF (iv->>'conflict')::boolean THEN RETURN false;END IF;
 FOR k IN SELECT unnest(ARRAY['iv_attack','iv_defense','iv_stamina','appraisal_stars']) LOOP
 IF r->>k IS NOT NULL AND NOT pogo.retention_verified_field(p_id,k,r->k,p_as_of) THEN RETURN false;END IF;
 END LOOP;
 RETURN (iv->>'combinations')::integer>0 AND ((r->>'iv_attack' IS NOT NULL OR r->>'iv_defense' IS NOT NULL OR r->>'iv_stamina' IS NOT NULL OR r->>'appraisal_stars' IS NOT NULL) OR jsonb_array_length(iv->'range_evidence_ids')>0);
END $f$;

-- A manifest is a curator's explicit positive coverage attestation, not a
-- database-derived proof of the game inventory. Exact membership and all
-- evidence fingerprints are independently checked against the current DB.
CREATE FUNCTION pogo.retention_collection_cohort(p_manifest jsonb,p_as_of timestamptz)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO '' AS $f$
DECLARE m jsonb;r pogo.pokemon%rowtype;fields text[];k text;actual jsonb;declared jsonb;reasons jsonb:='[]';n integer;species text;obs timestamptz;ver timestamptz;until_at timestamptz;
BEGIN
 IF jsonb_typeof(p_manifest) IS DISTINCT FROM 'object' OR p_as_of IS NULL OR NOT isfinite(p_as_of) OR p_as_of>clock_timestamp() THEN RAISE EXCEPTION 'invalid collection cohort request';END IF;
 species:=p_manifest->>'species';
 IF coalesce(btrim(species),'')='' OR coalesce(btrim(p_manifest->>'id'),'')='' OR p_manifest->>'scope' IS DISTINCT FROM 'species_all_recorded_forms' OR p_manifest->>'purpose' IS DISTINCT FROM 'interchangeable_collection_quality' OR p_manifest->>'source_type' NOT IN ('user','screenshot','test') OR coalesce(btrim(p_manifest->>'source_ref'),'')='' OR p_manifest->>'verifier' NOT IN ('01','00','99') OR p_manifest->>'complete_game_scope' IS DISTINCT FROM 'true' OR p_manifest->>'interchangeability_attested' IS DISTINCT FROM 'true' OR jsonb_typeof(p_manifest->'members') IS DISTINCT FROM 'array' OR jsonb_typeof(p_manifest->'checked_fields') IS DISTINCT FROM 'array' THEN RETURN jsonb_build_object('valid',false,'reasons',jsonb_build_array('missing_or_invalid_attestation'));END IF;
 IF p_manifest->>'source_type' IS NULL OR p_manifest->>'verifier' IS NULL OR ((p_manifest->>'source_type'='test') IS DISTINCT FROM (species LIKE 'test_retention_%')) THEN RETURN jsonb_build_object('valid',false,'reasons',jsonb_build_array('source_scope_mismatch'));END IF;
 obs:=pogo.planning_time(p_manifest->'observed_at');ver:=pogo.planning_time(p_manifest->'verified_at');until_at:=pogo.planning_time(p_manifest->'valid_until');
 IF obs IS NULL OR ver IS NULL OR until_at IS NULL OR obs>ver OR ver>p_as_of OR until_at<=p_as_of THEN RETURN jsonb_build_object('valid',false,'reasons',jsonb_build_array('stale_or_unbounded_attestation'));END IF;
 SELECT array_agg(value ORDER BY value) INTO fields FROM jsonb_array_elements_text(p_manifest->'checked_fields');
 IF fields IS NULL OR NOT fields @> ARRAY['species_name','form','is_shiny','gender','size_class','costume_code','background_code','is_shadow','is_purified','is_lucky','collection_protected'] OR EXISTS(SELECT 1 FROM unnest(fields) f WHERE f NOT IN ('species_name','form','is_shiny','gender','size_class','costume_code','background_code','is_shadow','is_purified','is_lucky','collection_protected')) OR cardinality(fields)<>11 THEN RETURN jsonb_build_object('valid',false,'reasons',jsonb_build_array('incomplete_checked_fields'));END IF;
 n:=jsonb_array_length(p_manifest->'members');
 IF n NOT BETWEEN 1 AND 30 OR n<>(SELECT count(DISTINCT x->>'id') FROM jsonb_array_elements(p_manifest->'members') x) THEN RETURN jsonb_build_object('valid',false,'reasons',jsonb_build_array('invalid_member_set'));END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,'version',p.version,'fingerprint',pogo.retention_collection_fingerprint(p.id)) ORDER BY p.id),'[]') INTO actual FROM pogo.pokemon p WHERE p.status='owned' AND p.species_name=species;
 SELECT jsonb_agg(x ORDER BY x->>'id') INTO declared FROM jsonb_array_elements(p_manifest->'members') x;
 IF actual IS DISTINCT FROM declared THEN RETURN jsonb_build_object('valid',false,'reasons',jsonb_build_array('membership_version_or_evidence_changed'),'actual',actual);END IF;
 FOR m IN SELECT value FROM jsonb_array_elements(declared) LOOP
 SELECT * INTO r FROM pogo.pokemon WHERE id=(m->>'id')::uuid;
 IF NOT FOUND OR r.updated_at>obs THEN reasons:=reasons||jsonb_build_array('member_newer_than_observation');CONTINUE;END IF;
 FOR k IN SELECT unnest(fields) LOOP
 IF NOT pogo.retention_verified_field(r.id,k,to_jsonb(r)->k,p_as_of) THEN reasons:=reasons||jsonb_build_array(jsonb_build_object('code','field_not_verified','id',r.id,'field',k));END IF;
 END LOOP;
 END LOOP;
 -- Even a positive attestation cannot make differing stored variants equivalent.
 IF EXISTS(SELECT 1 FROM pogo.pokemon a JOIN pogo.pokemon b ON a.id<b.id WHERE a.status='owned' AND b.status='owned' AND a.species_name=species AND b.species_name=species AND EXISTS(SELECT 1 FROM unnest(fields) f WHERE to_jsonb(a)->f IS DISTINCT FROM to_jsonb(b)->f)) THEN reasons:=reasons||jsonb_build_array('noninterchangeable_recorded_properties');END IF;
 RETURN jsonb_build_object('valid',jsonb_array_length(reasons)=0,'reasons',reasons,'members',actual,'scope','collection_quality_only','transfer_recommendations_enabled',false);
END $f$;

CREATE FUNCTION pogo.retention_collection_state(p_id uuid,p_rule_revision integer,p_as_of timestamptz)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO '' AS $f$
DECLARE pack jsonb;cfg jsonb;r pogo.pokemon%rowtype;j jsonb;peer pogo.pokemon%rowtype;iv jsonb;peeriv jsonb;rel text;refs jsonb:='[]';matches jsonb:='[]';hints jsonb:='[]';evolutions jsonb:='[]';cohorts jsonb:='[]';rr jsonb;slot jsonb;sel jsonb;k text;ok boolean;rare_state text:='unknown';reserve_state text:='unknown';variant_state text:='unknown';size_state text:='unknown';quality_state text:='unknown';own_verified boolean;peer_verified boolean;cv jsonb;valid_cohort jsonb;quantity integer;quota jsonb;matched_count integer;f record;ref_time timestamptz;ref_end timestamptz;plan_review jsonb;pack_time timestamptz;species_count integer;
BEGIN
 IF p_as_of IS NULL OR NOT isfinite(p_as_of) OR p_as_of>clock_timestamp() THEN RAISE EXCEPTION 'invalid collection time';END IF;
 SELECT content::jsonb,changed_at INTO pack,pack_time FROM pogo_meta.project_config WHERE config_key='retention_v1_pilot' AND is_current AND version=p_rule_revision;
 cfg:=pack->'collection_increment';
 IF pack IS NULL OR pack->>'mode' IS DISTINCT FROM 'pilot' OR pack_time>p_as_of OR cfg->>'format' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'collection pilot pack unavailable';END IF;
 FOR k IN SELECT unnest(ARRAY['reserve','rare_rules','evolution_rules','slots','cohorts']) LOOP
 IF jsonb_typeof(cfg->k) IS DISTINCT FROM 'array' OR jsonb_array_length(cfg->k)>60 THEN RAISE EXCEPTION 'invalid collection pack section: %',k;END IF;
 END LOOP;
 SELECT * INTO r FROM pogo.pokemon WHERE id=p_id AND status='owned' AND updated_at<=p_as_of;
 IF NOT FOUND THEN RAISE EXCEPTION 'collection pokemon unavailable';END IF;
 j:=to_jsonb(r);iv:=pogo.retention_iv_state(p_id,p_as_of);own_verified:=pogo.retention_iv_verified(p_id,p_as_of);
 -- Explicit individual reserve references, never a free-text classifier.
 FOR rr IN SELECT value FROM jsonb_array_elements(cfg->'reserve') WHERE value->>'pokemon_id'=p_id::text LOOP
 IF rr->>'version'=r.version::text AND r.collection_protected IS TRUE AND (r.protection_until IS NULL OR r.protection_until>p_as_of) AND pogo.retention_verified_field(p_id,'collection_protected','true',p_as_of,(rr->>'evidence_id')::uuid) AND EXISTS(SELECT 1 FROM pogo.pokemon_field_evidence e WHERE e.id=(rr->>'evidence_id')::uuid AND e.source_type='user') THEN
 reserve_state:='true';refs:=refs||jsonb_build_array(jsonb_build_object('criterion','TRADE.OLD','evidence_id',rr->>'evidence_id','meaning','intended_reserve_not_trade_guarantee'));
 END IF;
 END LOOP;
 SELECT coalesce(jsonb_agg(jsonb_build_object('code',c.code,'balance_id',b.id,'version',b.version,'quantity',b.quantity,'basis_history_id',b.basis_history_id,'effective_to',b.effective_to,'needs_reconcile',b.needs_reconcile) ORDER BY c.code),'[]') INTO quota FROM pogo.resource_catalog c JOIN pogo.resource_balances b ON b.resource_id=c.id WHERE c.code IN ('guaranteed_lucky_trades_used','guaranteed_lucky_trades_limit') AND b.updated_at<=p_as_of;
 -- Rules are positive and source-pinned, with an explicit review horizon.
 FOR rr IN SELECT value FROM jsonb_array_elements(cfg->'rare_rules') WHERE value->>'species'=r.species_name LOOP
 ref_time:=pogo.planning_time(rr->'verified_at');ref_end:=pogo.planning_time(rr->'valid_until');
 ok:=coalesce(rr->>'scope'='species_all_forms' AND rr->>'classification'='limited_research_encounter' AND coalesce(btrim(rr->>'id'),'')<>'' AND coalesce(btrim(rr->>'source_ref'),'')<>'' AND ref_time<=p_as_of AND ref_end>p_as_of,false);
 IF ok THEN
 IF pogo.retention_verified_field(p_id,'species_name',j->'species_name',p_as_of) THEN rare_state:='true';END IF;
 refs:=refs||jsonb_build_array(jsonb_build_object('criterion','COL.RARE','reference_id',rr->>'id','source_ref',rr->>'source_ref','identity_verified',pogo.retention_verified_field(p_id,'species_name',j->'species_name',p_as_of)));
 END IF;
 END LOOP;
 FOR rr IN SELECT value FROM jsonb_array_elements(cfg->'evolution_rules') WHERE value->>'species'=r.species_name LOOP
 ref_time:=pogo.planning_time(rr->'verified_at');ref_end:=pogo.planning_time(rr->'valid_until');
 IF rr->>'required_gender' IN ('female','male') AND coalesce(btrim(rr->>'target'),'')<>'' AND coalesce(btrim(rr->>'source_ref'),'')<>'' AND ref_time<=p_as_of AND ref_end>p_as_of THEN
 evolutions:=evolutions||jsonb_build_array(jsonb_build_object('reference_id',rr->>'id','target',rr->>'target','required_gender',rr->>'required_gender','candy_required',rr->'candy_required','gender_path',CASE WHEN pogo.retention_verified_field(p_id,'species_name',j->'species_name',p_as_of) AND pogo.retention_verified_field(p_id,'gender',j->'gender',p_as_of) THEN CASE WHEN r.gender=rr->>'required_gender' THEN 'eligible_gender' ELSE 'ineligible_gender' END ELSE 'unknown' END,'desired_slot','unknown','actual_evolution_ready','unknown','source_ref',rr->>'source_ref'));
 END IF;
 END LOOP;
 FOR rr IN SELECT value FROM jsonb_array_elements(cfg->'cohorts') WHERE value->>'species'=r.species_name LOOP
 cv:=pogo.retention_collection_cohort(rr,p_as_of);
 cohorts:=cohorts||jsonb_build_array(jsonb_build_object('id',rr->>'id','validation',cv));
 END LOOP;
 -- Positive slots require a curated, explicit user-demand reference, exact
 -- selected member version, verified matching properties, and one copy.
 FOR slot IN SELECT value FROM jsonb_array_elements(cfg->'slots') WHERE value->>'pokemon_id'=p_id::text LOOP
 ref_time:=pogo.planning_time(slot->'verified_at');ref_end:=pogo.planning_time(slot->'valid_until');
 IF slot->>'kind' NOT IN ('variant','size','quality') OR slot->>'version' IS DISTINCT FROM r.version::text OR slot->>'species' IS DISTINCT FROM r.species_name OR slot->>'quantity' IS DISTINCT FROM '1' OR slot->>'demand_source' NOT IN ('user','test') OR coalesce(btrim(slot->>'source_ref'),'')='' OR coalesce(btrim(slot->>'id'),'')='' OR ref_time IS NULL OR ref_time>p_as_of OR ref_end IS NULL OR ref_end<=p_as_of OR jsonb_typeof(slot->'selector') IS DISTINCT FROM 'object' OR slot->>'demand_source' IS NULL OR ((slot->>'demand_source'='test') IS DISTINCT FROM (r.species_name LIKE 'test_retention_%')) THEN CONTINUE;END IF;
 IF (SELECT count(*) FROM jsonb_array_elements(cfg->'slots') x WHERE x->>'id'=slot->>'id')<>1 THEN CONTINUE;END IF;
 sel:=slot->'selector';ok:=pogo.retention_verified_field(p_id,'species_name',j->'species_name',p_as_of);
 IF NOT ok AND slot->>'identity_proof' IS NOT NULL THEN
 ok:=r.collection_protected IS TRUE AND (r.protection_until IS NULL OR r.protection_until>p_as_of) AND pogo.retention_verified_field(p_id,'collection_protected','true',p_as_of,(slot->>'identity_proof')::uuid) AND EXISTS(SELECT 1 FROM pogo.pokemon_field_evidence e WHERE e.id=(slot->>'identity_proof')::uuid AND e.source_type='user');
 END IF;
 IF NOT ok THEN CONTINUE;END IF;
 IF slot->>'kind'='size' AND (sel->>'size_class' IS NULL OR sel->>'size_class' NOT IN ('xxs','xxl') OR (SELECT count(*) FROM jsonb_object_keys(sel))<>1) THEN CONTINUE;END IF;
 IF slot->>'kind'='variant' AND (sel='{}'::jsonb OR NOT (sel ?| ARRAY['is_shiny','form','costume_code','background_code','gender'])) THEN CONTINUE;END IF;
 FOR f IN SELECT key,value FROM jsonb_each(sel) LOOP
 IF f.key NOT IN ('is_shiny','form','costume_code','background_code','gender','size_class') OR j->f.key IS DISTINCT FROM f.value OR NOT pogo.retention_verified_field(p_id,f.key,f.value,p_as_of) THEN ok:=false;END IF;
 END LOOP;
 IF NOT ok THEN CONTINUE;END IF;
 IF slot->>'kind'='quality' THEN
 SELECT x->'validation' INTO valid_cohort FROM jsonb_array_elements(cohorts) x WHERE x->>'id'=slot->>'cohort_id';
 IF valid_cohort->>'valid' IS DISTINCT FROM 'true' OR NOT own_verified OR jsonb_array_length(valid_cohort->'members')<2 THEN CONTINUE;END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(valid_cohort->'members') m WHERE m->>'id'<>p_id::text AND (NOT pogo.retention_iv_verified((m->>'id')::uuid,p_as_of) OR pogo.retention_iv_comparison(iv,pogo.retention_iv_state((m->>'id')::uuid,p_as_of))<>'strictly_higher_total')) THEN CONTINUE;END IF;
 quality_state:='true';
 ELSIF slot->>'kind'='variant' THEN variant_state:='true';
 ELSE size_state:='true';END IF;
 matches:=matches||jsonb_build_array(jsonb_build_object('slot_id',slot->>'id','kind',slot->>'kind','pokemon_id',p_id,'pokemon_version',r.version,'quantity',1,'source_ref',slot->>'source_ref','selector',sel));
 END LOOP;
 SELECT count(*) INTO species_count FROM pogo.pokemon p WHERE p.status='owned' AND p.species_name=r.species_name;
 IF species_count<=30 THEN
 FOR peer IN SELECT * FROM pogo.pokemon p WHERE p.status='owned' AND p.species_name=r.species_name AND p.id<>p_id ORDER BY p.id LOOP
 IF peer.updated_at>p_as_of THEN CONTINUE;END IF;
 peeriv:=pogo.retention_iv_state(peer.id,p_as_of);peer_verified:=pogo.retention_iv_verified(peer.id,p_as_of);rel:=pogo.retention_iv_comparison(iv,peeriv);
 hints:=hints||jsonb_build_array(jsonb_build_object('peer_id',peer.id,'peer_version',peer.version,'peer_cp',peer.cp,'peer_min_total',peeriv->'min_total','peer_max_total',peeriv->'max_total','stored_numeric_relation',rel,'verified_numeric_relation',CASE WHEN own_verified AND peer_verified THEN rel ELSE 'unknown' END,'same_recorded_form',r.form IS NOT DISTINCT FROM peer.form,'variant_difference_or_unknown',CASE WHEN r.is_shiny IS NULL OR peer.is_shiny IS NULL OR r.form IS NULL OR peer.form IS NULL THEN 'unknown' WHEN r.is_shiny IS DISTINCT FROM peer.is_shiny OR r.form IS DISTINCT FROM peer.form OR r.gender IS DISTINCT FROM peer.gender OR r.size_class IS DISTINCT FROM peer.size_class OR r.costume_code IS DISTINCT FROM peer.costume_code OR r.background_code IS DISTINCT FROM peer.background_code THEN 'different' ELSE 'not_proven' END,'interchangeability_proven',false,'replacement_authorized',false));
 END LOOP;
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',x->>'object_id','version',x->'version','status',x->'document'->>'status','derived',x->'derived','quantity',x->'document'->'quantity','due_at',x->'document'->'due_at','research_refs',x->'document'->'research','pokemon_refs',x->'document'->'pokemon') ORDER BY x->>'object_id'),'[]') INTO plan_review FROM jsonb_array_elements(pogo.get_planning_overview('action',NULL)) x WHERE EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(x->'document'->'pokemon','[]')) y WHERE y->>'id'=p_id::text) AND (x->>'recorded_at')::timestamptz<=p_as_of AND x->'document'->>'status' NOT IN ('rejected','cancelled','superseded') AND x->'derived'->>'execution_status'<>'executed';
 RETURN jsonb_build_object('criteria',jsonb_build_object('COL.RARE',rare_state,'TRADE.OLD',reserve_state,'COL.VARIANT',variant_state,'COL.SIZE',size_state,'COL.QUALITY',quality_state),'references',refs,'selected_collection_slots',matches,'evolution_options',evolutions,'cohorts',cohorts,'relative_iv_hints',hints,'own_iv_verified',own_verified,'species_group_count',species_count,'comparison_hints_truncated',species_count>30,'quota_refs',CASE WHEN reserve_state='true' THEN quota ELSE '[]'::jsonb END,'trade_guarantee','unknown','plan_review_refs',plan_review,'transfer_recommendations_enabled',false);
END $f$;
REVOKE ALL ON FUNCTION pogo.retention_verified_field(uuid,text,jsonb,timestamptz,uuid),pogo.retention_collection_fingerprint(uuid),pogo.retention_iv_comparison(jsonb,jsonb),pogo.retention_iv_verified(uuid,timestamptz),pogo.retention_collection_cohort(jsonb,timestamptz),pogo.retention_collection_state(uuid,integer,timestamptz) FROM PUBLIC,anon,authenticated,service_role,pogo_reader;
GRANT EXECUTE ON FUNCTION pogo.retention_verified_field(uuid,text,jsonb,timestamptz,uuid),pogo.retention_collection_fingerprint(uuid),pogo.retention_iv_comparison(jsonb,jsonb),pogo.retention_iv_verified(uuid,timestamptz),pogo.retention_collection_cohort(jsonb,timestamptz),pogo.retention_collection_state(uuid,integer,timestamptz) TO postgres;
