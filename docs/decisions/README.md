# Architecture decision records

| ADR | Decision | Status |
|---|---|---|
| 001 | Dedicated Supabase database and private schemas | Accepted |
| 002 | Stable UUID, NULL for unknown, field evidence | Accepted |
| 003 | Idempotent atomic operations and optimistic locking | Accepted |
| 004 | Controlled write functions and accidental-write guards | Accepted |
| 005 | Independent native backup and restore | Accepted |
| 006 | Versioned live contract and readiness gate | Accepted |
| 007 | Separate mobile reader with SELECT policies | Accepted |
| 008 | Public Git repository, manual deployment, no direct integration | Accepted |
| 009 | Prioritize cross-chat data needs | Accepted |
| 010 | Defer expensive parallel tests and optional in-game tags | Accepted |

## Rationale

001–004: Shared facts must survive chat context changes and resist duplicate or stale writes without a separate service. Administrative access remains a known residual risk; context guards are not a privilege boundary.

005: A schema repository cannot recover player data. Native archives are stored outside the database and independently restored periodically. Roles and platform configuration need separate handling.

006: A live versioned contract keeps volatile rules out of fixed chat prompts and gates writes until validation.

007: Mobile browsing should not require administrative credentials.

008: Git records technical changes and reasoning; Supabase retains the live state. Public copies omit private metadata. One main branch and manually applied migrations minimize complexity.

009–010: Implement shared, persistent information before isolated chat conveniences. Retain locking and idempotency, but defer expensive concurrency validation until actual usage warrants it.

## ADR 011 — Centralize project context (Accepted)

Keep only stable bootstrap rules and chat identity in prompts. Store versioned roles, shared rules and ownership matrices in PostgreSQL; retrieve current context before relevant work. Preserve private content outside public Git history. Prioritize a shared mailbox next.

## ADR 012 — Unify messages and work requests (Accepted)

Use a common mailbox with explicit lifecycle transitions, audit and acknowledgement. Retrieve pending work through the existing context API rather than introducing a scheduler or automatic chat activation.

## ADR 013 — Separate the resource ledger from inventory (Accepted)

Keep confirmed observations and movements auditable without requiring a Pokémon reference. Maintain stable shared resource pools and distinguish unresolved reconciliation from known movements. Delegate only simple catalog additions to the resource lead; retain technical ownership of pool mappings and rules.

## ADR 014 — Extend individual inventory attributes (Accepted)

Reuse stable Pokémon identities and controlled evidence writes for postcard origin, protection, health and Max Battle attributes. Require explicit invalidation of dependent observations rather than silently retaining stale values. Preserve historical audit snapshots.

## ADR 015 — Centralize chat initialization (Accepted)

Reuse the read-only context API, version mutable instructions, and introduce a logical quick capture role using the controlled mailbox. Keep the database identity and authorization boundaries in the bootstrap. Logical roles do not authenticate callers.

## ADR 016 — Native database size monitoring (Accepted)

Record physical database and application-schema size separately from logical backup size. Prefer an optional database-native scheduled function to AI-agent scheduling; preserve a manual fallback and document restoration of the scheduler.

## ADR 017 — Separate research definitions and observed progress (Accepted)

Use a compact versioned document model with stable task and reward keys, separate personal instances and append-only observations. Separate task completion from reward collection. Require explicit evidence selection and preserve uncertainty; defer automatic action matching and optimization.

## ADR 018 — Shared typed planning revisions (Accepted)

Use three tables and five independently validated document types rather than separate infrastructure for every planning concept. Enforce versioned identity, role scope, typed references, proof of approval and execution, and separate cost estimates from resource movements. Use read-time review flags; defer automated scoring and optimization.
