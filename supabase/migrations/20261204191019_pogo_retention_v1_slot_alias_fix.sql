CREATE OR REPLACE FUNCTION pogo.retention_check_slots(p_slots jsonb, p_assignments jsonb, p_replacements jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
DECLARE x jsonb; reasons jsonb:='[]'; ident text; q integer;
BEGIN
 IF jsonb_typeof(p_slots) IS DISTINCT FROM 'array' OR jsonb_typeof(p_assignments) IS DISTINCT FROM 'array' OR jsonb_typeof(p_replacements) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'invalid slot input shape';END IF;
 IF jsonb_array_length(p_slots) NOT BETWEEN 1 AND 30 OR jsonb_array_length(p_assignments)>60 OR jsonb_array_length(p_replacements)>60 THEN RAISE EXCEPTION 'slot scope too large or empty';END IF;
 FOR x IN SELECT value FROM jsonb_array_elements(p_slots) LOOP
  IF jsonb_typeof(x) IS DISTINCT FROM 'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(x) k WHERE k NOT IN ('slot_id','quantity','simultaneous_group')) OR coalesce(btrim(x->>'slot_id'),'')='' OR coalesce(btrim(x->>'simultaneous_group'),'')='' OR jsonb_typeof(x->'quantity') IS DISTINCT FROM 'number' THEN RAISE EXCEPTION 'invalid slot';END IF;
  IF (x->>'quantity')::numeric<>trunc((x->>'quantity')::numeric) OR (x->>'quantity')::numeric NOT BETWEEN 1 AND 6 THEN RAISE EXCEPTION 'invalid slot quantity';END IF;
 END LOOP;
 IF (SELECT count(DISTINCT sl->>'slot_id') FROM jsonb_array_elements(p_slots) sl)<>jsonb_array_length(p_slots) THEN RAISE EXCEPTION 'duplicate slot';END IF;
 FOR x IN SELECT value FROM jsonb_array_elements(p_assignments) LOOP
  IF jsonb_typeof(x) IS DISTINCT FROM 'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(x) k WHERE k NOT IN ('slot_id','pokemon_id','build_key')) OR coalesce(btrim(x->>'slot_id'),'')='' OR coalesce(btrim(x->>'build_key'),'')='' OR coalesce(btrim(x->>'pokemon_id'),'')='' THEN RAISE EXCEPTION 'invalid assignment';END IF;
  IF (x->>'pokemon_id')::uuid::text IS DISTINCT FROM x->>'pokemon_id' THEN RAISE EXCEPTION 'noncanonical pokemon identity';END IF;
  IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(p_slots) s WHERE s->>'slot_id'=x->>'slot_id') THEN RAISE EXCEPTION 'unknown assignment slot';END IF;
 END LOOP;
 FOR x IN SELECT value FROM jsonb_array_elements(p_replacements) LOOP
  IF jsonb_typeof(x) IS DISTINCT FROM 'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(x) k WHERE k NOT IN ('removed_uuid','replacement_uuid','slot_id')) OR coalesce(btrim(x->>'removed_uuid'),'')='' OR coalesce(btrim(x->>'replacement_uuid'),'')='' OR coalesce(btrim(x->>'slot_id'),'')='' THEN RAISE EXCEPTION 'invalid replacement witness';END IF;
  IF (x->>'removed_uuid')::uuid::text IS DISTINCT FROM x->>'removed_uuid' OR (x->>'replacement_uuid')::uuid::text IS DISTINCT FROM x->>'replacement_uuid' THEN RAISE EXCEPTION 'noncanonical replacement identity';END IF;
  IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(p_slots) s WHERE s->>'slot_id'=x->>'slot_id') THEN RAISE EXCEPTION 'unknown replacement slot';END IF;
 END LOOP;
 -- All declared demand slots must be filled, with no duplicate counting.
 FOR x IN SELECT value FROM jsonb_array_elements(p_slots) ORDER BY value->>'slot_id' LOOP
  ident:=x->>'slot_id';q:=(x->>'quantity')::integer;
  IF (SELECT count(*) FROM jsonb_array_elements(p_assignments) a WHERE a->>'slot_id'=ident)<>q OR (SELECT count(DISTINCT a->>'pokemon_id') FROM jsonb_array_elements(p_assignments) a WHERE a->>'slot_id'=ident)<>q THEN
   reasons:=reasons||jsonb_build_array(jsonb_build_object('code','slot_quantity_or_duplicate','slot_id',ident));
  END IF;
 END LOOP;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_assignments) a GROUP BY a->>'pokemon_id' HAVING count(DISTINCT a->>'build_key')>1) THEN reasons:=reasons||'["incompatible_builds"]'::jsonb;END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_assignments) a JOIN jsonb_array_elements(p_slots) s ON s->>'slot_id'=a->>'slot_id' GROUP BY a->>'pokemon_id',s->>'simultaneous_group' HAVING count(*)>1) THEN reasons:=reasons||'["simultaneous_double_count"]'::jsonb;END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_replacements) w WHERE w->>'removed_uuid'=w->>'replacement_uuid' OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_assignments) a WHERE a->>'pokemon_id'=w->>'removed_uuid') OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(p_assignments) a WHERE a->>'slot_id'=w->>'slot_id' AND a->>'pokemon_id'=w->>'replacement_uuid') OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_replacements) z WHERE z->>'removed_uuid'=w->>'replacement_uuid')) THEN reasons:=reasons||'["replacement_not_remaining_or_circular"]'::jsonb;END IF;
 RETURN jsonb_build_object('structurally_valid',jsonb_array_length(reasons)=0,'reasons',reasons,'verified_eligibility',false,'comparison_coverage_verified',false,'transfer_recommendations_enabled',false,'scope','assignment_shape_only');
END $function$;