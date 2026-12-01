# Context synchronization API 2.0

Schema 0.7.4 / contract 0.8.6. Two read-only functions; no new tables, no server-side per-chat seen state, no cron jobs or artificial content revisions. The original `get_chat_context(text)`, `init_chat(text)` and handover API are unchanged.

## Safe default

```sql
SELECT pogo_meta.sync_chat_context('03');
SELECT pogo_meta.sync_chat_context('03',NULL,ARRAY['research_linked_plan']);
```

The default `sync` mode always returns current full mandatory core and role context, own role, current technical contract, and the union of explicitly requested task packs or config keys. A new substantive task must use this default without known state. The response includes a descriptive manifest, compact role directory, live readiness and module metadata, complete current mailbox, required keys, and a `known` object containing the exact version basis and loaded config revisions. The local profile and task-pack mapping is not an authorization boundary; callers must request additional relevant packages and use the legacy full context when uncertain. Actual domain data must be read separately.

## Same-interaction readback and warm mode

```sql
SELECT pogo_meta.sync_chat_context('03', :known::jsonb, NULL, 'readback');
SELECT pogo_meta.sync_chat_context('03', :known::jsonb, ARRAY['resource_write'], 'warm');
```

Here `:known` denotes a bound copy of the exact known object returned by a successful sync in the same ongoing interaction, not literal SQL syntax for a tool without bind parameters. Readback returns current header, version basis, calculated local date and mailbox only, with `requires_sync`. It never supplies a complete work context or new known object. A missing or changed basis, incomplete required loaded versions, unknown profile keys or a day change requires sync. Check new tasks and process actionable mail and results, then repeat readback. Do not acknowledge merely to empty the inbox.

Warm mode is allowed only within the same ongoing interaction when actual full texts remain available. It returns missing required items and additional requested packs; a changed basis triggers the full current mandatory package. Neither exact versions nor a returned known object prove language-model memory. Never reuse them from a manifest, handover, or prior interaction. Cross-turn reuse is not released. The refresh day is calculated using Europe/Vienna and does not cause writes.

## Explicit revision lookup

```sql
SELECT pogo_meta.read_context_items('03',
  '[{"kind":"config","key":"resource_conventions"},
    {"kind":"contract"},
    {"kind":"role","key":"06"}]'::jsonb);
```

Requests contain 1–40 items. Config/role versions are positive integers; contract versions are version strings. Omit a version for the current one. Results include requested item and current revision and mark historic items as noncurrent. Missing, invalid and duplicate references fail. Explicit historic retrieval is not permission to use historic rules as current instructions.

## Local profile configuration

Publish a versioned `context_profiles` config via the existing controlled context revision API in a locally authorized deployment. Its content is a JSON object with `core` (project_instructions, collaboration_rules, communication_rules, responsibility_matrix in that order), `profiles` (role ID to config-key array), `task_packs` (task key to config-key array), and `descriptions` (every current config key to a short topic description, including context_profiles). Do not ship player-specific content or use this configuration to authorize writes. Missing profile/core or invalid mandatory references cause an error; an unclassified current key or obsolete description key causes conservative full configuration inclusion. Use the existing full context as fallback. When adding a config, revise mappings and descriptions together.

## Security and verification

Functions use STABLE SECURITY INVOKER, empty search_path, no DML, and explicit revocation of EXECUTE from public, anon, authenticated, service_role and pogo_reader. The logical role label is not an authenticated user. Existing write guards, version checks, evidence, approval and mailbox state transitions are unchanged. Existing initialization includes the handover only for durable roles. The capture-only cold start remains on its original path in the first pilot.

Reference deployment SQL tests covered all eleven profiles, mailbox equivalence, exact revision and missing/incorrect known values, stale/future day, historic references, additional task packs, invalid input and rollback-only rule changes and unknown keys. Real specialist pilot feedback, concurrent-session tests and independent clean reconstruction/restore are separate outstanding checks. Character savings are measured on serialized JSON, not actual tokenization or latency.
