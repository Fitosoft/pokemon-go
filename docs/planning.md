# Planning and assessments V1

Schema 0.7.0 / contract 0.8.0. Technically implemented and tested in the reference deployment; domain pilot is pending. This is a public architecture and API reference, not a local authorization. Installations remain in building until configured and approved. No player data or local pilot assignments are included.

## Data model

- planning_objects: stable UUID, kind, object_key, semantic identity, owner role and current_version.
- planning_revisions: immutable document and evidence, actor, revision and operation reference. Composite current-revision foreign key; no physical deletion.
- planning_operations: unique operation key, exact request, result and timestamps.

Five document kinds are separately validated. References are pinned as {"id":"UUID","version":1}, not floating current pointers. Pokémon snapshots come from a current or proven historical inventory revision. JSONB permits variable domain fields while controlled functions validate allowed shapes. Cross-module reference checks are performed by controlled APIs; they are not all foreign keys.

## Controlled API

```sql
pogo.write_planning_object(p_key text,p_actor text,p_kind text,
  p_object_key text,p_expected bigint,p_document jsonb,p_evidence jsonb)
pogo.get_planning_overview(p_kind text default null,p_status text default null)
pogo.get_pokemon_assessments(p_pokemon_id uuid,p_domain text default null)
pogo.get_action_requirements(p_action_id uuid default null)
pogo.get_planning_resource_summary(p_action_ids uuid[])
```

Create with expected 0; update with current revision. An exact operation-key retry returns the original result. Changed request or stale revision fails. The result contains object_id, kind, version and operation_id. Use stable lowercase object keys (letters, digits, underscore, colon, period, hyphen). Assessment identity is individual UUID, domain and context key; execution identity is the event key. For assessment updates omit the generated basis. Local context configuration planning_conventions and authorized pilot/released readiness are required for domain writes. Logical actor IDs are organizational conventions, not separate database authentication. Role 00 owns goals; roles 01–06 own their respective subject areas; role 99 only technical test evidence. Ownership is immutable. No intake or reporting role writes. No direct table DML.

### Evidence

source_type (user/screenshot/scanner/legacy_chat/derived/external/other; test only technical role), source_ref, verification_status (verified/unverified/inferred), precision (instant/day/month/year/interval/unknown); optional observed_from, observed_to, verified_at, timezone, note. Verified evidence requires verified_at; known observation intervals need both bounds and explicit offsets; calendar precision requires timezone. Unknown precision has no observation bounds. Conflicting evidence must be resolved separately. Optional arrays can be omitted or empty; do not invent unknown values.

### Goal

Required title, purpose, horizon (short/medium/long/ongoing), priority (low/normal/high/urgent), success_criterion, status (proposed/active/paused/achieved/abandoned). Optional target_value/target_unit, due_at/due_precision, blockers, parent goal ref, notes, achievement_ref. Achievement requires verified evidence. No automatic progress.

### Assessment

Required pokemon_id, pokemon_version, domain, context_key, context, method, source_ref, verdict, reason, uncertainty (low/medium/high/unknown), status (draft/current/superseded/withdrawn). Domains collection/trade, pvp, pve/dyna/mega/rocket, research, event, resources. Context permits format, target_species, target_form, build, scenario, opponent, role, eligibility (eligible/ineligible/conditional/unknown for PvP), rule_version, meta_version, moves (strings), notes, team_ref, machbarkeit. Optional valid_until, metrics (key/value and optional unit/method/source_ref/note), costs, notes. Separate theoretical ranking and actual eligibility; no global score. Generated basis and validity drive derived review flags; source or meta changes still need specialist review. No automatic external refresh.

### Decision

Required title, status (proposed/recommended/confirmed/rejected/superseded/revoked), choice, reason. Optional alternatives (strings), goals/actions/assessments (revision refs), selected_action, confirmation_ref, valid_until, notes. Confirmed requires verified user evidence and confirmation_ref. Only confirmed decision with choice approve, current revision and materially matching selected action permits approval. A decision is not a game action.

### Action

Required title, action_type (evolve/power_up/max_upgrade/max_unlock/change_move/trade/transfer/purify/buddy_change/convert_candy/catch/raid/collect/research_step/other), quantity positive integer, unit, priority, status (proposed/reviewed/ready/blocked/deferred/approved/rejected/cancelled/superseded). Optional pokemon [{id,version,role}], goals/assessments/requires (refs), research, costs, alternative_group, blockers, approval decision ref, earliest_at/due_at/due_precision, event_ref, target_state object, reason, notes. Acyclic dependencies, protection and alternative approvals checked. Derived readiness is separate from stored lifecycle; a plan or approval is never an instruction to perform a game action. Material changes require renewed approval. Terminal states do not reopen.

### Cost position

code existing catalog code, direction consume/gain, quantity nonnegative integer or null for unknown, unit from catalog, quality unknown/estimated/observed_preview (confirmed for execution only), source_ref. Optional checked_at, period_start/period_end (required for periodic resources), balance_id and balance_version together, note. Execution may link history_id and operation_id to an existing verified movement of the same event, resource, period, amount and direction. No automatic booking. Read API reports current balance quality and shortfall only with reliable reviewed input. Explicit compatible action sets aggregate per pool, period and direction; one per alternative group, no reservation or assumed future gains. A partially executed plan's full planned cost is not its remaining cost.

### Research link

instance_id, instance_version, definition_id, definition_version, basis_observation_id, stage_key, task_key, status expected/confirmed/not_counted/stale; optional expected_delta, condition, confidence, actual_observation_id, note. Selected basis must match pinned revision. Actual attribution requires a later observation and specialist evidence; the API does not advance progress or book rewards.

### Execution

Required event_key, action_type, quantity positive integer, unit, status confirmed, reconcile_status (unknown/open/reconciled/needs_review). Optional action revision ref, pokemon [{id,before_version,after_version,role}], research, costs, deviation_reason, correction_reason, notes. Verified actual evidence required. Actual events can exist without prior plan. Plan quantities count executions, not research links. Duplicate event keys fail. Corrections retain history and require reason; exceeding planned quantity requires explanation. Reconciled requires explicit costs, verified linked movements and no unresolved balance reconciliation; empty costs only when proven cost-free. No automatic resource, inventory or research writes.

## Verification and limitations

Rollback tests in the reference deployment exercised identity and version conflicts, exact retry, changed retry, dependency cycles, protection, approval versus deferral, multiple assessment variants, partial execution totals, duplicate events, ledger linkage, shared pools and alternative exclusion. Direct DML guard and read APIs tested; original data unchanged. Security advisor reported no lints. Genuine concurrent transaction tests and clean public restore were not performed. Domain pilot and independent acceptance remain required before routine imports. No external metadata synchronization, global score, reservations, automatic optimizer or game execution.

Schema 0.7.1 adds an observed star category to the relevant assessment basis only when IVs are incomplete and the category is nonnull. See [Appraisal categories](appraisal-stars.md).

## Operational acceptance (contract 0.8.3)

All seven domain pilots have been accepted in the reference deployment. This supersedes earlier pilot-only descriptions in this document. Regular controlled individual writes are now authorized for the existing specialist roles, including selective adoption of attributable prior assessments and action plans. Stable identity, evidence, optimistic revision checks, role boundaries and separate execution records remain mandatory. No blanket reassessment, automatic game actions, automatic ledger writes or unrestricted bulk import. The public reconstruction does not itself authorize a new installation. A clean independent restore and genuine concurrent-session tests remain outstanding.
