# Resource reconciliation V2

Schema 0.7.6, reference contract 0.8.8. A separate local operational authorization is required; the public reconstruction remains in building. The reference deployment has completed a four-pool pilot. No production data or local configuration is included.

## Invariants

Retain the four existing resource tables. Original observations, times, verification and dispositions remain immutable. A reconciliation is an audit decision, not a snapshot or a movement; the balance basis still references an original snapshot. A discrepancy is not a game event. No global replay, guessed event times, free target quantity, automatic correction or assumed zero basis. Selected balance versions and plan references remain auditable.

Verified bounded movements can apply automatically when their lower bound is strictly after a clean current effective upper bound. Older covered movements do not apply twice. Overlapping or unknown timing requires evidence. The time of verification is not the time of observation.

## Read and controlled write APIs

```sql
pogo.get_resource_reconciliation_cases(p_code text default null)
pogo.preview_resource_reconciliation(p_entries jsonb)
pogo.reconcile_resource_batch(p_key text,p_actor text,p_entries jsonb)
pogo.resource_effective_disposition(p_history uuid)
```

The cases API exposes balance/version, clean checkpoint, active original evidence, prior decisions, effective dispositions/verification, applied state movement IDs and last reconciliation reference. The resource overview adds balance_quality, active_pending_count, clarified_duplicate_count, last_reconciliation_ref, basis_attestation and effective_basis_verification_status.

Each batch contains 1–20 distinct balance IDs, positive expected versions, mode and evidence. Evidence contains source_type, source_ref, verifier, verified_at (explicit offset) and reason. Use actual independently grounded evidence. Main verifier equals actor; test evidence is reserved for technical synthetic fixtures. Preview and apply share validation; preview cannot write or authorize. Apply locks the resource transaction, checks version and evidence again, writes atomically, and supports exact idempotent retry. Different payload under the same key is rejected.

- select_snapshot: selected original snapshot ID, complete coverage, optional ordered movement IDs. For overlap with the current state, provide state_coverage with original basis ID, all applied state movement IDs, order after_or_at and evidence. Hard temporal contradictions are rejected.
- apply_ordered_movements: start from known existing basis; apply only unresolved movements in proven order.
- clarify_evidence: attest original snapshots and/or document proven duplicate evidence without changing quantity, selected basis, time bounds or pending flags. The version and audit history advance; no clean checkpoint is created.

For both full modes, cover each active original exactly once, including previously clarified duplicates. Coverage contains evidence, history_id, resolution and order: selected/selected, superseded_snapshot/before_or_at, invalid_snapshot/invalid, covered_movement/before_or_at, apply_movement/after, duplicate/same_event. A duplicate requires duplicate_reference and identity_ref proving the same event, not merely the same amount. Corrections of prior duplicate decisions require supersedes and new evidence. apply_movement_ids lists exactly the apply_movement entries in order. Attestations reference the original snapshot and exact amount; derived_bounds require justified genuine non-point time bounds and cannot contradict known bounds. An unresolved, negative, overflowed or inconsistent result is blocked.

Audit rows in resource_history have kind reconciliation, amount equal to the selected balance (NULL only for partial clarification without a basis), before/after state and a reference to the operation payload. The effective disposition is separate from original disposition; ledger execution links require an actual movement, not an audit or duplicate. No automatic planning changes.

## Authorization and acceptance

Only the designated resource lead may reconcile production evidence; other specialists record normal verified evidence. The technical administrator uses synthetic test fixtures only. The existing function checks local resource_conventions release markers (pilot whitelist or regular operation) and system readiness; local role configuration and approval are not shipped. All new functions are invoker-only with empty search path and no public, API or reader execute privilege.

The reference deployment reported rollback tests for zero balance, snapshots covering movements, partial clarification, temporal bounds, duplicate detection, retries, stale versions, cross-pool/period references, overflow, atomicity, plan links and guards. Four pilot pools passed; independent readback verified original movements remained covered rather than double-applied and audit rows were distinct from movements. A fresh public reconstruction and independent concurrent-session/restore tests remain outstanding; do not treat this documentation as proof of deployment or blanket permission for bulk corrections.

## Reference-deployment operational release (local contract 0.8.9)

On 2026-12-04, following successful four-pool pilot readback and owner approval, the reference deployment enabled the regular-operation gate in its versioned resource rules. The contract, resource conventions and roadmap were revised atomically. No DDL, database privilege changes or production resource writes were required. Only the resource lead may apply evidence-backed individual reconciliations; no blanket bulk correction is authorized. The public installation remains at the generic reference contract 0.8.8 and does not inherit local authorization.
