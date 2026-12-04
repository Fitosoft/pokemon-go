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
