CREATE FUNCTION pogo.retention_preview_allocation(p_ids uuid[],p_revision integer,p_as_of timestamptz,p_replacements jsonb DEFAULT '[]'::jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO '' AS $f$
DECLARE v jsonb;r jsonb;s jsonb;slots jsonb:='[]';assignments jsonb:='[]';proofs jsonb:='[]';checks jsonb;w jsonb;removed jsonb;replacement jsonb;reasons jsonb;reviews jsonb:='[]';
BEGIN
 IF jsonb_typeof(p_replacements) IS DISTINCT FROM 'array' OR jsonb_array_length(p_replacements)>60 THEN RAISE EXCEPTION 'invalid replacement scope';END IF;
 v:=pogo.preview_retention(p_ids,p_revision,p_as_of);
 FOR r IN SELECT value FROM jsonb_array_elements(v->'results') LOOP
 FOR s IN SELECT value FROM jsonb_array_elements(r->'selected_slots') LOOP
 IF s->>'pokemon_id' IS DISTINCT FROM r->>'pokemon_id' OR s->>'pokemon_version' IS DISTINCT FROM r->>'pokemon_version' OR s->>'quantity' IS DISTINCT FROM '1' OR coalesce(btrim(s->>'source_ref'),'')='' THEN RAISE EXCEPTION 'invalid selected slot proof';END IF;
 slots:=slots||jsonb_build_array(jsonb_build_object('slot_id',s->>'slot_id','quantity',1,'simultaneous_group',s->>'slot_id'));
 assignments:=assignments||jsonb_build_array(jsonb_build_object('slot_id',s->>'slot_id','pokemon_id',r->>'pokemon_id','build_key','current:'||(r->>'pokemon_id')||':'||(r->>'pokemon_version')));
 proofs:=proofs||jsonb_build_array(s||jsonb_build_object('evidence_fingerprint',pogo.retention_collection_fingerprint((r->>'pokemon_id')::uuid),'scope','positive_collection_only'));
 END LOOP;END LOOP;
 IF jsonb_array_length(slots)>30 THEN RAISE EXCEPTION 'too many selected slots';END IF;
 IF jsonb_array_length(slots)>0 THEN checks:=pogo.retention_check_slots(slots,assignments,p_replacements);
 ELSE checks:=jsonb_build_object('structurally_valid',jsonb_array_length(p_replacements)=0,'reasons',CASE WHEN jsonb_array_length(p_replacements)>0 THEN '["no_verified_slots"]'::jsonb ELSE '[]'::jsonb END);END IF;
 FOR w IN SELECT value FROM jsonb_array_elements(p_replacements) LOOP
 SELECT value INTO removed FROM jsonb_array_elements(v->'results') WHERE value->>'pokemon_id'=w->>'removed_uuid';
 SELECT value INTO replacement FROM jsonb_array_elements(v->'results') WHERE value->>'pokemon_id'=w->>'replacement_uuid';
 reasons:='["pilot_no_negative_release","complete_relevant_coverage_not_proven"]';
 IF removed IS NULL OR replacement IS NULL THEN reasons:=reasons||'["candidate_outside_scope"]'::jsonb;END IF;
 IF removed->>'status' IN ('BEHALTEN','BEFRISTET_BEHALTEN') THEN reasons:=reasons||'["protected_candidate"]'::jsonb;END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(removed->'criteria') c WHERE c->>'state'='unknown') THEN reasons:=reasons||'["unresolved_criteria"]'::jsonb;END IF;
 IF NOT coalesce((checks->>'structurally_valid')::boolean,false) THEN reasons:=reasons||'["invalid_assignment"]'::jsonb;END IF;
 reviews:=reviews||jsonb_build_array(jsonb_build_object('witness',w,'status','PRÜFEN','reasons',reasons,'unknown_criteria',(SELECT coalesce(jsonb_agg(c->>'criterion_id' ORDER BY c->>'criterion_id'),'[]') FROM jsonb_array_elements(removed->'criteria') c WHERE c->>'state'='unknown'),'removed_version',removed->'pokemon_version','replacement_version',replacement->'pokemon_version'));
 END LOOP;
 RETURN jsonb_build_object('mode','pilot_allocation','rule_revision',p_revision,'as_of',p_as_of,'positive_slots',proofs,'assignments',assignments,'structural_check',checks,'replacement_reviews',reviews,'global_assignment_verified',false,'comparison_coverage_verified',false,'transfer_recommendations_enabled',false,'preview',v);
END $f$;
REVOKE ALL ON FUNCTION pogo.retention_preview_allocation(uuid[],integer,timestamptz,jsonb) FROM PUBLIC,anon,authenticated,service_role,pogo_reader;
GRANT EXECUTE ON FUNCTION pogo.retention_preview_allocation(uuid[],integer,timestamptz,jsonb) TO postgres;