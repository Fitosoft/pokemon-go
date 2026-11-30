create or replace view pogo.pokemon_appraisal_overview with (security_invoker=true) as  SELECT p.id AS pokemon_id,
    p.version,
    p.status,
    p.species_name,
    p.cp,
    p.iv_attack,
    p.iv_defense,
    p.iv_stamina,
    p.appraisal_stars AS observed_stars,
    COALESCE(pogo.appraisal_stars_from_total((p.iv_attack + p.iv_defense + p.iv_stamina)::integer), p.appraisal_stars) AS effective_stars,
        CASE
            WHEN p.iv_attack IS NOT NULL AND p.iv_defense IS NOT NULL AND p.iv_stamina IS NOT NULL THEN 'complete_iv'::text
            WHEN p.appraisal_stars IS NOT NULL THEN 'observed'::text
            ELSE 'unknown'::text
        END AS basis,
    e.source_type,
    e.source_ref,
    e.verification_status,
    e.observed_at,
    e.verified_at, (p.iv_attack+p.iv_defense+p.iv_stamina)::integer as iv_total,
 case
 when p.iv_attack=0 and p.iv_defense=0 and p.iv_stamina=0 then 'nundo'
 else case coalesce(pogo.appraisal_stars_from_total((p.iv_attack+p.iv_defense+p.iv_stamina)::integer),p.appraisal_stars)
 when 0 then 'zero_star' when 1 then 'one_star' when 2 then 'two_star' when 3 then 'three_star' when 4 then 'hundo' else null end
 end as appraisal_category
   FROM pogo.pokemon p
     LEFT JOIN pogo.pokemon_field_evidence e ON e.pokemon_id = p.id AND e.field_name = 'appraisal_stars'::text AND e.is_current;
comment on column pogo.pokemon_appraisal_overview.iv_total is 'Sum of all three IVs; NULL if any IV is unknown.';
comment on column pogo.pokemon_appraisal_overview.appraisal_category is 'Derived nundo, zero_star, one_star, two_star, three_star, hundo, or NULL. zero_star with incomplete IVs does not exclude an unconfirmed Nundo.';
