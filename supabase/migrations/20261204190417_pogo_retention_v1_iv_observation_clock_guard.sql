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
 IF EXISTS(SELECT 1 FROM pogo.pokemon_field_evidence f WHERE f.pokemon_id=p_id AND NOT f.is_current AND f.field_name IN ('iv_attack','iv_defense','iv_stamina','appraisal_stars') AND f.verification_status='conflicting' AND f.recorded_at<=p_as_of AND (f.observed_at IS NULL OR f.observed_at>=r.updated_at)) THEN
 out:=out||jsonb_build_object('conflict',true,'hundo','unknown','nundo','unknown','reason','unresolved_conflicting_observation');
 END IF;
 RETURN out||jsonb_build_object('pokemon_id',p_id,'pokemon_version',r.version,'min',mins,'max',maxs,'stars',r.appraisal_stars,'range_evidence_ids',included,'excluded_range_evidence_ids',excluded,'scalar_evidence',scalar_refs);
END $function$
