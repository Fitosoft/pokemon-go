# Appraisal categories (schema 0.7.1 / contract 0.8.1)

A single nullable field `pogo.pokemon.appraisal_stars` records an observed appraisal category, not an inferred individual IV or a subjective battle assessment. 0 is an actual category; NULL means no stored observation. The special perfect appraisal corresponds to search category 4.

| Category | Total IV points (out of 45) |
|---|---|
| 0 | 0–22 |
| 1 | 23–29 |
| 2 | 30–36 |
| 3 | 37–44 |
| 4 | 45 |

References: https://www.serebii.net/pokemongo/appraisal.shtml and https://pokemongohub.net/post/guide/pokemon-go-iv-guide-explained/

Use the existing `pogo.write_pokemon` API with a per-field evidence object for appraisal_stars. An example partial field payload is `{"appraisal_stars":3}`; the evidence object must identify a real appraisal display, unambiguous in-game star filter, or explicit user confirmation. Do not write a nonnull observation with source_type derived; complete IVs already determine the effective category. A historical or conflicting category may be preserved through `pogo.record_observation` as noncurrent evidence. Do not set unknown values to zero, infer individual IVs from a category, or confuse a zero-star Pokémon with a Nundo.

Current observations must be compatible with the minimum and maximum possible IV sum given all known individual IVs. JSON values must be integers 0–4 or null. Refresh or explicitly clear an existing observed category if known IVs change, a new purification or lucky state is indicated, or the trade date changes to a known value. A compatible completion of previously unknown IVs does not require clearing. Actual IV-changing actions must also update or invalidate affected individual IV evidence using existing inventory rules. Old evidence remains in history.

```sql
SELECT pokemon_id, version, species_name, cp,
       observed_stars, effective_stars, basis, verification_status
FROM pogo.pokemon_appraisal_overview
WHERE status = 'owned';
```

The security-invoker view returns complete-IV-derived category when all three IVs are known, otherwise the observed category or NULL. Basis distinguishes complete_iv, observed and unknown; evidence metadata refers to the observed field. The reader role can read the view and execute the pure total-to-category helper, not write data. No grants to public API roles. Existing historical assessment basis stays unchanged when the observation is absent or IVs are complete; newly observed category with incomplete IVs triggers a review where relevant.

No automatic backfill or new table. Import only individually attributable evidence using authorized controlled writes. No bulk import without approval. Tests exercised category boundaries, zero versus null, incomplete and complete IV consistency, fractional rejection, exact retry, old observation invalidation, history, readback and direct-DML rejection. Test records were rolled back; existing rows were not rewritten. Independent clean installation and true concurrent tests remain open.

## Separate Nundo and Hundo categories (0.7.2 / 0.8.2)

The existing read view additionally exposes `iv_total` (NULL when any IV is unknown) and `appraisal_category`: `nundo`, `zero_star`, `one_star`, `two_star`, `three_star`, `hundo`, or SQL NULL. Nundo requires all three individual IVs to be exactly zero. A zero-star observation with incomplete IVs does not establish or exclude a Nundo. Hundo corresponds to effective stars 4. Original observed/effective stars remain unchanged; no redundant stored category.

```sql
SELECT appraisal_category, count(*)
FROM pogo.pokemon_appraisal_overview
WHERE status = 'owned'
GROUP BY appraisal_category;
```

Eight rollback tests covered exact zero, nonzero zero-star, observed zero with missing IVs, partial unknown, all unknown, exact perfect, observed perfect and observed three stars. All passed; reader grants and security-invoker settings retained.
