# Project context — schema 0.3.0, contract 0.4.0

A stable chat identifier plus shared bootstrap instructions replaces duplicated role prompts. Runtime configuration is stored in the database, not in this repository. Private role descriptions and player strategy are intentionally excluded.

## Tables

- `pogo_meta.project_chats`: versioned chat identity, purpose, responsibilities, boundaries, initial tasks and status (planned, active, temporary, retired).
- `pogo_meta.project_config`: versioned titled text keyed by configuration name.

Both retain historical revisions, record actor/reason/operation key, and enforce one current revision per key. RLS and reader SELECT policies apply. Statement-level guards reject ordinary direct writes, not privileged administrative bypass.

## API

```sql
SELECT pogo_meta.get_chat_context('01');
```

The result contains system_state, technical_contract, own_chat, project_chats, project_config, loaded_at, available_modules and unavailable_modules. Unknown or retired identities and incomplete configuration fail closed. Planned identities can initialize. Reload before relevant work, not only on first use; do not repeat completed initial tasks.

Required configuration keys: collaboration_rules, responsibility_matrix, initialization_matrix, playing_strategy, player_preferences, strategic_guidelines, decision_rules, research_rules, communication_rules. The two matrices distinguish ongoing ownership from initial definition and population.

```sql
pogo_meta.publish_context_revision(
  p_kind text, p_key text, p_expected integer,
  p_operation_key text, p_actor text, p_reason text, p_data jsonb
)
```

Kind chat or config; expected 0 for creation, otherwise current revision. Actor 00 or 99 is an organizational label, not authentication. Supply complete string-valued payload: chat requires display_name, status, purpose, responsibilities, boundaries, initial_tasks; config requires title, content. Identical retries return the original result reference; changed payloads and stale revisions fail. A transaction advisory lock serializes revisions. Never bypass guards. Major role changes require owner approval.

## Fresh installation

Public reconstruction stays building and contains no private configuration. Populate local roles and all nine keys only after reviewing the schema and explicitly authorizing pilot writes; publish the local full contract before release. The reader can inspect tables but cannot execute the context or publication functions. The original deployment passed sequential revision, retry, stale/conflicting request, direct update rejection, unknown identity and refreshed context checks; true concurrent tests remain deferred.

## Shared mailbox

The context now includes pending messages, tasks and results. See [Shared mailbox](mailbox.md). No automatic chat activation.

## Resources

The context advertises the resources module. Retrieve balances separately with `pogo.get_resource_overview()`. See [Resource ledger](resources.md).

## Bootstrap

The read-only initializer reuses this API and requires the versioned project instructions and quick capture protocol. See [Chat initialization](chat-initialization.md). The regular context refresh remains backward compatible.

## Role continuity checkpoints (initialization API 1.1)

`init_chat(role)` includes the latest checkpoint for durable roles. `get_chat_context(role)` never returns checkpoint content. See [Role continuity](role-continuity.md) for initial publication, explicit replacement and daily maintenance.

## Current state and context maintenance (0.8.5)

Use a single primary configuration entry for each normative rule. Keep technical invariants in the technical contract; exact domain payload specifications in explicitly referenced domain conventions; role responsibilities in the role directory and responsibility matrix; cooperation, initialization, communication and operational policy in their designated entries. Role descriptions should reference shared policies rather than duplicate them. Publish a complete replacement current revision through the controlled context API, not an appended historical correction chain. Keep historical designs and acceptance evidence in immutable earlier revisions or audit records, with concise explicit retrieval references where necessary. A draft is not a write authorization.

Before publication compare the exact source revisions, review changed semantics with the responsible roles, verify guardrails and all initialization profiles, measure the serialized context before and after with the same mailbox state, and confirm historical reference integrity. Character counts are not measured tokenizer output or latency. Keep the existing function signatures and handover behavior unchanged unless separately approved. The local role status may be updated only with appropriate authorization. No automatic delta or role-specific filtering changes are part of this editorial release.

## Context API 2.0 (0.8.6)

A separate compatible read API supports mandatory role and task packages, a descriptive revision manifest, and compact mailbox readback. See [Context API 2.0](context-sync.md). The existing full context and initialization APIs are unchanged. The local `context_profiles` configuration is the single source for retrieval mappings and descriptions; do not duplicate normative rules inside descriptions.

## Final context API 2.0 (0.8.7)

Use the default full mode for each new substantive task. Explicit readback and delta may reuse only a known object from the same ongoing interaction and actually available rule texts. All configuration entries must be explicitly assigned; descriptions alone are insufficient. Preserve old APIs as compatibility and error recovery paths. The original capture-only initialization is unchanged. See [Context API](context-sync.md) for mode semantics and warning fields.
