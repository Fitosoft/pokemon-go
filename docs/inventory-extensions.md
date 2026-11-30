# Inventory extensions — schema 0.5.2 / contract 0.6.2

Eight nullable fields extend the existing Pokémon table without changing stable identities or the controlled write API.

| Field | Meaning |
|---|---|
| postcard_origin | Observed postcard origin; distinct from catch location. |
| collection_protected | Confirmed individual collection protection, independent of in-game favorite. |
| protection_reason | Required nonempty reason for active protection. |
| protection_until | Optional finite timestamp. |
| current_hp | Observed integer HP, including zero; bounded by max_hp when known. |
| max_battle_eligible | Eligibility independent of max_type. |
| max_move_name | Observed Max Move name, distinct from charged move or adventure effect. |
| max_move_type | English lowercase elemental type key. |

Unknown is NULL, not false or zero. Existing rows initially retain NULL for all additions. Use write_pokemon with stable UUID, expected version, operation key and evidence per field. Additional observations use record_observation. Protection decisions require verified user evidence (test sources only for synthetic fixtures). False/NULL protection requires reason and expiry NULL. Expiry is not automatic release for transfer; confirmed actual transfers must still be recorded truthfully. A non-NULL current_hp requires an actual finite observation timestamp; older HP observations are not selected over newer observations. Health is time-sensitive.

When species, form, level or maximum HP changes, explicitly refresh or clear previously known current_hp. Species/form/max classification/fast move changes require refreshing or clearing existing Max Move fields; species/form/max classification changes likewise require refreshing or clearing known Max eligibility. Provide evidence for each explicit change, including clearing unknown values. Postcard origin and protection remain attached to the same UUID across evolution. Max eligibility false cannot coexist with Max Move data. A Pokémon may be Max Battle eligible even if max_type is unknown; do not infer classification from eligibility.

Historical audit JSON retains its original shape. New nullable keys do not retroactively alter historical snapshots or constitute field observations. Compare snapshots in their schema context. Existing controlled guards and access model are preserved.

Reference deployment sequential tests covered creation, retry, HP bounds/time/staleness, protection evidence, move type validation, invalidation on relevant changes, identity and origin/protection preservation across evolution, version conflict, conflicting observation, evidence consistency, direct-write rejection and legacy inserts. Fixtures were rolled back. True multi-session and public reconstruction tests remain deferred. Individual Mega history and adventure effects remain future work.

## Appraisal category

See [Appraisal categories](appraisal-stars.md) for the observed field, effective read view and consistency checks.
