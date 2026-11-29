# Research V1 — schema 0.6.0 / contract 0.7.0

## Data model

Four tables separate stable identities and versioned definitions from personal observations:
- research_definitions: stable definition UUID/key, immutable numbered revisions, JSON document and evidence.
- research_instances: stable instance UUID/key, optimistic version, pinned definition revision, selected state and basis observation.
- research_observations: append-only candidate state, evidence, instance version, disposition and correction reason.
- research_operations: unique operation key, exact request payload and persisted result.

Stage, task and reward keys are stable within a definition. Definition revisions can add newly known content without removing existing keys. Multiple personal instances are possible for repeatable research; explicitly nonrepeatable definitions reject duplicate instances. Unknown repeatability is not false. Stable variant keys distinguish different research variants. The compact JSON documents avoid premature normalization of variable game requirements and rewards.

## API

```sql
select pogo.publish_research_definition(
  p_key, p_actor, p_definition_key, p_expected, p_document, p_evidence);
select pogo.write_research_instance(
  p_key, p_actor, p_instance_key, p_definition_id, p_definition_version,
  p_expected, p_state, p_evidence, p_mode, p_reason);
select pogo.get_research_overview();
select pogo.get_research_overview('active');
select pogo.get_active_research_requirements();
```

Arguments: operation key, logical actor ('04' or '99'), stable definition/instance key (lowercase ASCII letters, digits, underscore, colon or hyphen), expected version (0 for creation), full JSON document/state, and evidence. Instance writes also require definition UUID and revision. Mode defaults to apply; reason defaults to null. The exact same operation key and payload return the original result. Changed payload or stale versions fail. The logical actor is not authenticated identity. Actual access is limited to the authorized database operator. Locally publish the versioned research_conventions configuration before domain release; retain building readiness until approved. Writes use a transaction-scoped lock. Direct table writes are guarded; RLS and reader-only SELECT are configured; functions are not available to public/API/reader roles.

### Definition document example (synthetic)

```json
{"title":"Example","type":"special","repeatable":false,"stage_count":2,"stages":{"s1":{"number":1,"tasks":{"t1":{"text":"Power up a Pokémon","target":20,"unit":"count","requirement":{"action":"power_up"}}},"rewards":{"r1":{"kind":"resource","resource_code":"stardust","amount":100},"r2":{"kind":"encounter"}}}}}
```

Optional top-level category, variant, valid_from, valid_to, notes; stage title, tasks_complete, rewards_complete, notes; task notes, optional target/unit and structured requirement object (action, target filters, qualifiers, alternatives). Reward kind resource, encounter, choice, other or unknown; optional task_key, amount, resource_code (must exist), species_name, form, alternatives array, condition, notes. Unknown future stages, quantities, encounter species and completeness may remain unspecified. Validity is informational; no automatic expiry. Requirement semantics are domain conventions, not a fully validated query language.

### Personal state example (synthetic)

```json
{"status":"active","current_stage":"s1","stages":{"s1":{"tasks":{"t1":{"status":"open","progress":0}},"rewards":{"r1":{"status":"locked"},"r2":{"status":"unknown"}},"completed_tasks_count":0}}}
```

Independent axes: instance active/completed/expired/unknown; task open/completed/unknown; reward locked/claimable/claimed/expired/unknown. Stage status open/completed/unknown. Optional favorite, notes, event_ref, deadline object (from, to, precision, timezone). Optional task progress, pokemon_id, notes. Optional reward encounter_state (unknown/triggered/caught/not_caught), pokemon_id only for a caught encounter, resource_event_key only for a claimed reward, selected_alternative, notes. An encounter that has been triggered or resolved requires claimed reward status. A completed instance with no known historical stage detail is valid. Do not invent missing tasks, dates or claim status. A visible aggregate completion count does not establish which individual tasks were completed.

### Evidence and observation selection

```json
{"source_type":"screenshot","source_ref":"example image reference","verification_status":"unverified","precision":"unknown"}
```

Evidence includes source_type (user/screenshot/scanner/legacy_chat/derived/external/other/test; external only for definitions), source_ref, verification_status (verified/unverified/inferred/conflicting), precision (instant/day/month/year/interval/unknown), observed_from/to, verified_at, timezone, optional note. Verified evidence requires a verification timestamp. Timestamps require explicit offsets; calendar precision requires timezone; unknown precision has no bounds. Never invent timestamps. Evidence applies to the submitted full observation; preserve earlier provenance in history and notes when carrying forward known values. Historical sources and external definitions are distinct.

Apply selects the initial state, or an observation with a clearly later interval than the selected basis. Existing stage/task/reward observations must be carried forward. Previously known task progress, completed status, claimed rewards, caught encounters and terminal instance status cannot regress through ordinary apply. Observe records older/ambiguous/conflicting candidates without replacing the selected state; instance version still increments. Correct requires verified evidence and a reason; it can explicitly replace incorrect state, not move to an older definition revision. Definition revision and personal progress are separate. No inferred completion from a stage change. A later source with uncertain order can be retained as an observation until a justified correction is possible.

## Integration and limits

The active requirements read API returns known tasks in selected active stages excluding explicitly completed tasks. Unknown observation/status must not be interpreted as confirmed open. Reward expectations are readable in the overview; no automatic reward collection, resource movement, Pokémon creation, or action-based progress. Confirmed reward receipts can be coordinated through the existing resource ledger with a shared event key. The referenced resource event key is not proof of a ledger booking. Multiple writes can be grouped in one SQL transaction; no separate batch API. Independent repeatable instances require distinct stable keys; semantic deduplication remains a domain responsibility.

## Verification and release

Reference deployment rollback tests passed definition and instance retry, changed-payload rejection, stale versions, nonrepeatable duplicate rejection, progress bounds, historical observations, separate completion/claim states, regression guards, justified-correction requirement, stage change and stable identity, direct-write rejection, read APIs, foreign keys, domain side-effect checks, permitted domain actor and disallowed actor/API/reader permissions. Security Advisor reported no findings. Synthetic fixtures were rolled back. Real domain pilot, independent acceptance, multi-session testing and public reconstruction/restore remain to be verified. No personal research records are included.
