# Public technical contract reference — 0.8.19

This is a generalized reference, not the runtime contract of any particular installation. Configure and publish the local contract in Supabase before enabling writes.

```sql
SELECT s.project_ref, s.schema_version, s.contract_version,
       s.readiness, c.body
FROM pogo_meta.system_state s
JOIN pogo_meta.technical_contracts c ON c.version = s.contract_version;
```

Verify the intended project and actual schema. Stop writes if the contract or connection is unavailable. Runtime readiness is building, pilot, released or maintenance. Only pilot and released permit controlled writes; local approval is still required.

## Inventory API

```sql
pogo.write_pokemon(p_key text, p_id uuid, p_expected bigint,
                   p_fields jsonb, p_evidence jsonb, p_batch jsonb default null)
pogo.record_observation(p_key text, p_id uuid, p_expected bigint,
                        p_field text, p_value jsonb, p_evidence jsonb)
```

Create with NULL id and expected version; update with the individual UUID and current row version. Supply only intended fields and matching evidence keys. Evidence includes source_type (user, screenshot, scanner, legacy_chat, derived, other, test), source_ref, verification_status (unverified, verified, inferred; conflicting for alternatives), and optional observed_at and verified_at timestamps. Verified requires verified_at. Never fabricate timestamps or values. Do not overwrite a stronger observation without deliberate review.

The optional import object contains batch_key, source_type, source_ref and source_item_key. Do not deduplicate individuals by species, CP or IVs. Stable operation keys must survive retries. The same key and JSONB payload return the stored result while writes are enabled; changed payloads are rejected. If execution is uncertain, read operations first. Reload records after version conflicts.

Do not directly write, delete or truncate application inventory tables. The guards use PG_CONTEXT and are not an authorization boundary against administrators. Metadata and structural changes are reserved for technical administration. Only implemented modules may be used. Keep facts separate from assessments and plans. Preserve UUID across permanent evolution; clear unknown newly changed attributes; do not overwrite regular stats with temporary transformation stats.

## Mobile access

Grant the dedicated reader SELECT only, with appropriate RLS policies for every new table, and no write-function execution. Verify privileges. Set credentials privately. Global roles must be recreated before restoring schema ACLs and policies.

## Backup and release

Take an independent native backup before structural or bulk changes. Verify migration results and runtime contract consistency before release. Never expose credentials or player data in Git. Expensive true multi-session tests were deferred in the reference project; this is not a concurrency certification.

## Project context

Use `SELECT pogo_meta.get_chat_context('01');` with the actual chat identifier. See [Project context](project-context.md) for controlled revision publication and initialization requirements.

## Shared mailbox

See [Shared mailbox](mailbox.md) for controlled transitions and context retrieval.

## Resources

See [Resource ledger](resources.md) for controlled catalog and balance operations, evidence requirements and delegation boundaries.

## Inventory extensions

See [Inventory extensions](inventory-extensions.md) for field evidence, protection and explicit invalidation rules.

## Initialization

See [Chat initialization and quick capture](chat-initialization.md) for initializer and capture boundaries (contract 0.6.3).

## Database size monitoring (0.6.5)

See [Database size monitoring](database-size-monitoring.md) for controlled measurements, permissions and optional scheduling.

## Research V1 (0.7.0)

See [Research V1](research.md) for controlled APIs, versioned state and observation selection.

## Planning and assessments V1 (0.8.0)

See [Planning and assessments](planning.md) for the pilot API, evidence, status and role boundaries.

## Appraisal categories (0.8.1)

See [Appraisal categories](appraisal-stars.md). Existing controlled inventory write signatures are unchanged.

## Derived appraisal categories (0.8.2)

See [Appraisal categories](appraisal-stars.md). Existing fields and write signatures remain unchanged.

## Planning operational acceptance (0.8.3)

The reference deployment's seven domain pilots have been accepted. The operational pilot restriction is superseded, subject to the existing role and evidence safeguards. No schema or API changes; see [planning](planning.md).

## Role continuity (0.8.4)

See [Role continuity](role-continuity.md) for the private checkpoint API and initialization behavior. A checkpoint is supplementary context, not authoritative evidence or authorization.

## Current-state consolidation (0.8.5)

The local runtime contract has been editorially consolidated into current technical invariants and explicit references to the authoritative domain conventions. Prior revisions remain available; old pilot restrictions are not current operational restrictions. All existing APIs, authorization boundaries, evidence checks, guarded writes, backup requirements and the role-continuity mechanism remain unchanged. The public reference and structural seed are not substitutes for the local runtime contract. No production configuration text, role-specific working notes, mailbox content or private handovers is published here. The reconstruction SQL is unchanged; this is a metadata-only release.

## Context synchronization (0.8.6)

See [Context API 2.0](context-sync.md). The new functions are read-only and use the existing privileged integration. They do not authenticate conversation identities or grant domain permissions. Current mandatory rules must be retrieved for new tasks; readback and warm modes are same-interaction optimizations, not memory verification. The local profile map is versioned configuration, not part of public seed data. No changes to legacy initialization, handovers, or existing write functions.

## Final context API (0.8.7)

See [Context synchronization](context-sync.md). Full is the safe default; explicit delta is same-interaction only. Every current configuration item must be explicitly classified and described; missing assignments and stale catalog references produce conservative full fallback and warnings. No change to legacy initialization, handovers or domain writes. Local runtime configurations and pilot evidence are private.

## Resource reconciliation V2 (0.8.8)

See [Resource reconciliation V2](resource-reconciliation.md) for the controlled preview/apply contract, local authorization gate, separate audit and immutable evidence. No automatic release on reconstruction.

The reference deployment subsequently published a local-only operational contract 0.8.9 to authorize regular controlled reconciliation after pilot acceptance. This is not a new structural migration or a public release marker. The generic reconstruction remains at 0.8.8 until its owner configures and approves local operation.

## Local contract 0.8.10 (schema unchanged)

The reference deployment strengthened checkpoint verification and explicitly authorized its coordination role's own scoped mailbox operations. No DDL, role grants or domain write authority changed. See [Role continuity](role-continuity.md) and [Shared mailbox](mailbox.md). The public reference contract and building status remain unchanged.

## Local contract 0.8.11 (schema unchanged)

Routine read-only database-size and cron monitoring is assigned to the locally designated coordination role; repair, configuration and measurement writes remain with technical administration. See [Database size monitoring](database-size-monitoring.md). The reference deployment also strengthened local recommendation-quality and work-completion rules. These private operational policies are not public seed data. No structural migration, database grants or new domain write authority. Public reference baseline remains unchanged.

## Local contract 0.8.12 (schema unchanged)

The development-ideas register is administrative metadata, maintained by the designated technical administrator. The local contract explicitly permits targeted individual inserts or updates with stable idea identity, current-row checks, transactional conflict detection and readback. This is not permission for direct domain-data writes, bulk changes, deletion or expanded database grants. Detailed design drafts remain versioned private configuration. A planned idea is not implementation approval. Public reference baseline remains unchanged.

## Retention V1 (technical pilot, schema 0.7.7)

See [Retention V1](retention.md). The five new routines are invoker-only with empty search paths and privileged execution. A private, versioned `retention_v1_pilot` configuration gates scoped previews and synthetic-only writes. Public installation does not include that pack and stays in building. This is not a production evaluator; unknown criteria and unproven coverage prohibit transfer recommendations. Existing inventory and assessment APIs retain their signatures.

Pilot refinement: `pogo.retention_check_slots(jsonb,jsonb,jsonb)` is a pure bounded structural validator. It verifies declared quantities, simultaneous groups, consistent build keys and remaining replacement witnesses, not evidence, eligibility, dominance or actual coverage. A current, source-verified ready/approved time-bounded action with one directly pinned target may establish temporary protection; unresolved scalar IV conflicts are retained conservatively and suppress dependent PvP assertions. See retention.md. No operational authorization.

## Collection increment (schema 0.7.8)

The private current pilot pack includes a typed collection_increment format 1 object. The interpreter 1.1 reads only its current approved revision. Six new invoker-only functions validate exact current field evidence, evidence fingerprints, total-IV intervals, scoped collection cohorts and typed positive collection reasons. The public installation contains no private pack. Preview can return positive collection slots and evidence references, but never a transfer candidate. See [retention.md](retention.md) for precise shapes and limitations.

## Combat increment (schema 0.7.9)

`pogo.retention_combat_state(uuid,integer,timestamptz)` reads the private current pilot bundle, with bounded typed demand records and form references. Current goal/assessment/execution versions, evidence quality and scenario are separate from selected candidate intent and actual slot assignment. The new Mega and Max primary paths are intentionally narrow. Current Mega readiness, PvP meta and unproven performance remain unknown. The existing preview API stays read-only and cannot authorize transfers. See [retention.md](retention.md).

## Allocation pilot (schema 0.7.10)

`pogo.retention_preview_allocation(uuid[],integer,timestamptz,jsonb default '[]')` reuses current preview and structural slot validation. Positive collection slots use exact current versions, source references and evidence fingerprints, quantity one and current-build keys. Separate collection purposes are treated as non-simultaneous; no combat assignment inferred. Replacement input is a bounded array of canonical removed_uuid/replacement_uuid/slot_id witnesses, not caller-provided criterion states. Every proposal remains review: unresolved criteria, positive reasons, missing retained slot, protected candidates and out-of-scope witnesses are reported. Structural validation does not establish interchangeable eligibility or full coverage. No real negative recommendation, no global assignment, no transfer or production IV-range release. Six live assertions and ten synthetic structural/interval assertions passed; stale real cohort and full compatibility/coverage remain unresolved. No new tables. Invoker-only, empty search path, postgres-only. Public reconstruction remains building, private pack unchanged.
