# Retention V1 — technical pilot

The pilot is intentionally conservative. It reuses existing inventory, field evidence, operation history, assessments and planning references, rather than adding a second inventory or a full battle simulation engine.

## IV-range observation

```sql
pogo.record_iv_range(p_key text, p_actor text, p_id uuid,
  p_expected bigint, p_axis text, p_filter_code integer, p_evidence jsonb)
pogo.retention_iv_summary(p_min integer[], p_max integer[], p_stars integer default null)
pogo.retention_iv_state(p_id uuid, p_as_of timestamptz)
```

Codes 0–4 map to inclusive intervals 0, 1–5, 6–10, 11–14, 15. The pilot accepts only an exact positive single-axis filter in the verified source evidence (German client syntax); combined or negative filters are not accepted. The evidence object contains source_type, source_ref, verification_status=verified, observed_at, verified_at, filter, and optionally paired supersedes and correction_reason. Timestamp strings require explicit offsets. Observation must not predate the current revision; reverify if it does. Bounds are computed internally, not supplied by callers.

Store an append-only logical iv_range observation as JSONB in the existing evidence ledger. The scalar inventory IV and its version remain unchanged. Exact retry and version checks, correction provenance and the existing write guard protect the operation. Current constraints intersect exact known values, observed stars and eligible range evidence. Old ranges survive ordinary evolution if the audit chain is complete; trade, purification, ownership/acquisition, lucky-state or known-IV changes invalidate prior evidence conservatively. Unresolved conflict is unknown, never a negative proof. A current-snapshot read does not reconstruct past states.

## Preview

```sql
pogo.preview_retention(p_pokemon_ids uuid[],p_rule_revision integer,p_as_of timestamptz)
```

Accept 1–30 unique owned IDs and the current locally approved pilot pack revision. The private config key is retention_v1_pilot; no pack is shipped publicly. Pin an evaluation time and use current facts, evidence and assessment/plan revisions. The result carries criterion states, per-context typed PvP assertions, IV/evidence references, current plan references, same-species/form comparison references and explicit blockers. The first interpreter supports personal protection, Hundo/Nundo, Crypto review and current typed PvP eligibility/bulk checks. Other predicates, demand and full comparison coverage remain unknown; a candidate plan is not a proven slot. No arbitrary SQL or free-text verdict parser. The actual result is BEHALTEN or BEFRISTET_BEHALTEN only for selected protection or perfect/zero IV; otherwise PRÜFEN. No transfer candidate can be emitted in this pilot. No production range writes; synthetic technical tests only with a validated test-created individual and role gate. The future released-mode writer path requires a separately approved local pack; the pilot preview is not a production evaluator.

All routines are SECURITY INVOKER, fixed empty search path and privileged execution only. The inventory write guard has a narrow exception for the new observation writer on operations, evidence and change log, not the Pokémon table. No new table, public grants or deletion. The actor is an organizational identifier, not a separately authenticated account.

## Validation and release boundary

Local validation exercised six pure IV constraint cases; twelve rollback-based assertions (idempotency, exact-state preservation, bad inputs, unauthorized actor, direct-write rejection, conflict/correction, evolution and purification), three additional denial cases, eighteen read-only real fixtures and equal repeated output at the same snapshot and time. No synthetic rows or range observations remained. The public repository contains no real fixture IDs or private rule pack. These checks do not prove complete eligibility or optimal allocation. Independent concurrency, public reconstruction and full restore remain to be tested. The technical pilot must be accepted before operational use; full coverage, actual demand, valid source snapshots and comparison/assignment logic are later release requirements.

## Pilot refinements (contract 0.8.14)

A single current, source-verified ready/approved non-transfer action with a directly pinned target and future due date can establish temporary protection. Unselected candidates and ambiguous plans remain unresolved. Historical conflicting scalar observations remain unresolved until reviewed; unrelated inventory revisions do not erase them, and dependent PvP assertions become unknown.

`pogo.retention_check_slots(p_slots jsonb,p_assignments jsonb,p_replacements jsonb)` validates a proposed bounded assignment structurally. Slots have slot_id, quantity (1–6), simultaneous_group; assignments have slot_id, pokemon_id (canonical UUID), build_key; replacements have removed_uuid, replacement_uuid, slot_id. At most 30 slots, 60 assignments and 60 witnesses. All declared quantities must be met, no incompatible build keys for one individual, no simultaneous double counting, and a replacement must remain assigned in the specified slot, not itself be removed. This is not a solver and does not prove eligibility, factual demand, dominance or coverage. It explicitly returns transfer_recommendations_enabled=false.

Final local technical checks: 6 IV calculation cases, 19 rollback-based assertions (including conflict propagation and actual temporary-plan path), 3 denial checks and 9 assignment cases. Eighteen real fixtures exercised the read-only preview; five historical PvP assessments were stale, rather than accepted as current. No synthetic data or production IV-range observations remain. No current external reference dataset or full comparison/selection engine has been implemented. Independent multi-session testing, full restore and public reconstruction remain outstanding.

## Collection increment (interpreter 1.1, schema 0.7.8)

The private versioned `retention_v1_pilot` bundle contains `collection_increment` with format 1 and bounded arrays reserve, rare_rules, evolution_rules, slots, cohorts (up to 60 entries each). The reference identities must be unique. Publish only verified references and actual user demand through the existing controlled configuration API. Source timestamps require explicit offsets, with review deadlines. Do not copy private references into public seed data.

- Reserve: explicit pokemon_id, current version, verified user protection evidence_id. A positive reason is intended membership, not actual guaranteed trade eligibility. Current resource balance references are returned separately.
- Rare rule: stable id, exact species, scope species_all_forms, classification limited_research_encounter, source_ref, verified_at, valid_until. Verified individual species evidence is required for a positive result; absence of a rule never establishes commonness.
- Evolution rule: stable id, species, target, required_gender, candy_required, source_ref, verified_at, valid_until. Gender-path eligibility is distinct from actual desired target and evolution readiness.
- Selected slot: stable id, kind variant/size/quality, exact pokemon_id/version/species, quantity 1, demand_source user (test for synthetic fixtures), source_ref, verified_at, valid_until, typed selector. Variant selectors match verified form, shiny, costume, background or gender properties; size is exactly XXS or XXL. A current explicitly user-confirmed individual protection evidence reference may establish identity for a selected personal collection slot. Quality slots also reference a valid cohort and require strictly higher verified minimum total IV than every other member's maximum. Missing or unselected demand stays unknown.
- Cohort: stable id, exact species, scope species_all_recorded_forms, purpose interchangeable_collection_quality, explicit complete_game_scope and interchangeability_attested, verified source/time/review horizon, and 1–30 exact members with id, version, fingerprint. Required checked_fields: species_name, form, is_shiny, gender, size_class, costume_code, background_code, is_shadow, is_purified, is_lucky, collection_protected. Each must have exact current verified evidence; an explicit curated absence attestation per member (absent_fields) may describe only actually observed absence of form/costume/background when the stored value is null. It is not a field update or implicit negative. Membership, version, evidence changes, contradictory properties and expiry invalidate coverage. The database checks the attestation against its current known inventory; it cannot independently prove the game search was complete. No real cohort is created just because database membership is known.

```sql
pogo.retention_verified_field(uuid,text,jsonb,timestamptz,uuid default null)
pogo.retention_collection_fingerprint(uuid)
pogo.retention_iv_comparison(jsonb,jsonb)
pogo.retention_iv_verified(uuid,timestamptz)
pogo.retention_collection_cohort(jsonb,timestamptz)
pogo.retention_collection_state(uuid,integer,timestamptz)
```

All six are SECURITY INVOKER, fixed empty search path and privileged execution only. The existing preview signature is unchanged; mode is pilot_collection_increment, interpreter 1.1. Positive selected reasons are integrated, comparison scope remains incomplete globally, and no replacement or transfer is authorized. Pairwise numeric hints disclose stored and verified relations separately; exact verified IV quality is not evidence of overall equivalence or need. Relative comparison is bounded to at most 30 recorded members of a species; larger groups are explicitly truncated. Current nonnull contributing IV/star scalars require verified evidence. A valid interval relation is higher, lower, equal, overlap or unknown, not a combat rating. The previous explicit temporary-plan test remains in force; additional action/research references expose unresolved candidate plans.

Validation: 13 rollback assertions covering explicit coverage, duplicates, absence, expiry, verified comparison, positive rare/variant/size/quality paths, unselected demand, conflicting evidence, changed membership and stale selected slots. A 26-individual read-only regression/collection preview and a separate 16-individual reserve readback passed; repeat output was equal on the same snapshot. No synthetic Pokemon, production range evidence or player data changes from the tests. No real complete comparison cohort or unconfirmed desired size/evolution slot is manufactured. The next steps are targeted actual evidence/demand and compatible allocation; independent concurrency and public reconstruction/restore remain untested. No automatic transfer or production IV-range write authorization.

## Combat increment (interpreter 1.2, schema 0.7.9)

```sql
pogo.retention_combat_state(p_id uuid,p_rule_revision integer,p_as_of timestamptz)
```

The existing read-only preview embeds the combat state. The private current pilot bundle has a combat_increment object with format 1, demands (at most 60) and mega_forms (at most 30). Stable demand IDs and slot keys and reference IDs must be unique. Records use exact owned pokemon_id/version/species, quantity 1, role (mega_bonus, max_attacker, gl_entry), scenario_key, scenario_kind, demand_status (provisional or confirmed), source_type (owner_review/user/test; synthetic tests only for synthetic species), source_ref, verified_at and valid_until. An explicit_candidate selection requires confirmed demand plus a selection_source_ref. It is not a validated global assignment. Goal, assessment and execution references are {id,version}; active verified goal for Mega/Max, current assessment for GL. No arbitrary free-text predicates. Changed versions, invalid/missing references and elapsed validity fail closed.

- Mega catch-bonus demand: a curated mega_form_ref identifies exact species/form, catch_types, energy_code and dated source. A positive MEGA.BONUS path requires verified individual species/form, requested type coverage, verified confirmed historical activation for the individual with linked energy consumption, confirmed demand and explicit candidate intent. Historical activation and balance evidence do not certify current Mega level, cooldown, free activation, or costs. Those outputs remain unknown.
- Max attacker: verified max-battle eligibility, Max type, attack type and attack level establish role capability only. MAX.ATTACK primary path requires confirmed demand, verified individual identity and Max fields, a current verified dyna assessment for the exact boss scenario with the attacker role, validity and typed max_damage/reference_damage numeric damage metrics with matching pinned source. A ratio of at least 0.9 establishes the narrow performance assertion. No extrapolation from Rocket, other bosses, stale assessments, or raw capability. Reserve performance and tank/support/solo calculations are not implemented. Positive performance does not establish a selected or compatible assignment.
- Great League entry: reuse the existing current-basis PvP assessment with matching context, target and typed 1500 WP cap. Show eligibility together with its actual evidence quality, not current meta or a confirmed team assignment.

The result includes separate demand_state, selection_state, identity_verified, role_capability, eligibility and eligibility_quality, performance, historical_activation, reference records, review horizon, explicit blockers and resource references. In the Max role context eligibility denotes verified basic role capability, not actual boss survival or victory. Current resource references are dated observations, not live game availability. No automatic selection, replacement, current Mega state model, external battle simulator or transfer. The prior collection and IV protections are unchanged. New positive criterion paths are limited, with Max performance contextual; no full 31-criterion evaluator.

Local validation: 10 rollback assertions exercised a synthetic positive Mega activation/confirmed demand and Max damage path, historical versus current status, wrong scenario, stale individual, absent demand, provisional demand, duplicate key and no assignment or transfer. Synthetic resource movement, planning and inventory records were rolled back. Three additional rollback reference checks for stale goal, stale assessment and expired demand passed. Twenty-four current owned fixtures repeated deterministically; two former fixtures are now transferred and correctly rejected. All 16 reserve references remained positive. No synthetic Pokemon, resource pools, or production range observations remained. Real role candidates remain provisional, no real positive C slot or boss-performance assertion manufactured. Independent concurrency, public reconstruction and restore remain outstanding. Public installation stays building and contains no private rule pack or operational authorization.

## Allocation pilot (schema 0.7.10)

`pogo.retention_preview_allocation(uuid[],integer,timestamptz,jsonb default '[]')` reuses current preview and structural slot validation. Positive collection slots use exact current versions, source references and evidence fingerprints, quantity one and current-build keys. Separate collection purposes are treated as non-simultaneous; no combat assignment inferred. Replacement input is a bounded array of canonical removed_uuid/replacement_uuid/slot_id witnesses, not caller-provided criterion states. Every proposal remains review: unresolved criteria, positive reasons, missing retained slot, protected candidates and out-of-scope witnesses are reported. Structural validation does not establish interchangeable eligibility or full coverage. No real negative recommendation, no global assignment, no transfer or production IV-range release. Six live assertions and ten synthetic structural/interval assertions passed; stale real cohort and full compatibility/coverage remain unresolved. No new tables. Invoker-only, empty search path, postgres-only. Public reconstruction remains building, private pack unchanged.
