# Architecture

## Design goals

Keep the system small, inexpensive and auditable. A dedicated PostgreSQL database in Supabase is the shared source of operational facts; AI chats are specialist interfaces, not independent databases.

```mermaid
flowchart TD
  U[Player] --> S[Strategy and coordination chat]
  U --> F[Specialist chats]
  S --> D[(Supabase application schemas)]
  F --> D
  T[Technical administration chat] --> D
  T --> G[GitHub: schema and documentation]
  D --> B[Independent encrypted or protected backups]
```

The strategic chat coordinates goals and priorities. Specialist chats own their subject-area workflows. A technical administration chat controls schema, contracts and permissions. Chat identities are conventions, not database-enforced roles under the current administrative connector.

## Authority

| Information | Authority |
|---|---|
| Current inventory, operational facts, runtime contract | Supabase |
| Versioned technical source and architecture decisions | Git |
| Recoverable player data | Independent native backups |
| Temporary single-chat analysis | Chat context |

Use the live contract before database work. Do not treat Git documentation as proof that a migration has been applied. No direct GitHub–Supabase integration, automatic deployment, extra hosted environment or CI/CD is required.

## Integrity

Stable UUIDs represent individual Pokémon across permanent evolution. Unknown values remain NULL. Field observations retain source, verification and timestamps; selected observations are marked current. An operation key protects retries; a complete JSONB payload is compared on reuse. Row versions protect against stale updates. Database locks coordinate concurrent transactions. Inventory, evidence, operation results and audit entries are written atomically.

Statement-level guards reject ordinary direct writes to the six inventory tables, relying on the PL/pgSQL call context. This is a mistake-prevention mechanism, not a security boundary against a privileged administrator. Revalidate it after PostgreSQL upgrades.

## Security and operations

Application schemas are private with RLS and explicit grants. The mobile reader has SELECT policies and no application DML or write-function access. Its role is not included in schema-scoped backups. The AI connector may operate with administrative privileges; application conventions cannot fully constrain that role. Keep the project isolated and review changes before execution.

## Expansion

Prioritize data that is shared across chats, frequently changes, or is expensive to reconstruct. Planned modules include strategic goals, actions and decisions, resources and movements, assessments, research, events, teams, preferences and temporary transformations. These are not implemented in the R2 baseline.

## Project organization (R2.1)

Versioned chat roles and shared configuration are now implemented. See [Project context](project-context.md). The [shared mailbox](mailbox.md) now supports asynchronous coordination during active chat turns.

## Resource ledger

Shared resource observations and confirmed movements are implemented without modifying the inventory tables. Planned spending remains separate. See [Resource ledger](resources.md).

## Inventory extensions

Extend the existing versioned inventory and evidence model instead of adding independent stores for simple individual attributes. See [Inventory extensions](inventory-extensions.md).

## Chat initialization

Keep project bootstrap short and move mutable project instructions into the versioned configuration store. Use the existing mailbox for capture intake rather than a new inventory write path. See [Chat initialization](chat-initialization.md).

## Operational size monitoring

Use append-only physical-size measurements and optional database-native scheduling. Keep deployment-specific baseline data and job configuration separate from the portable application schema.

## Research

Pin personal progress to immutable definition revisions. Use structured documents with stable nested keys for variable tasks and rewards, backed by controlled writes, version checks and full observation history. No automatic cross-domain side effects.

## Planning and assessments

Keep goals, assessments, decisions, planned actions and confirmed executions logically distinct within a small typed revision architecture. Planned costs never modify the ledger; execution records refer to existing evidence and resource events. Derive review flags from pinned input revisions and current state. Do not equate approval with execution.

## Resource reconciliation V2

Resolve ambiguous resource observations through evidence-linked, versioned preview/apply within the existing ledger, not through global replay or direct balance writes. See [Resource reconciliation V2](resource-reconciliation.md).

## Retention V1 pilot

Reuse versioned configuration, inventory field evidence, existing assessments and planning objects. A typed, scoped read-only evaluator distinguishes observed facts, eligibility, proven protection and unresolved demand. Missing source data stays unknown; there is no complete comparison/assignment engine or automatic transfer in the pilot. See [retention.md](retention.md).

The pilot also includes a pure structural assignment validator, separate from factual eligibility, demand and eventual selection. It cannot certify coverage or authorize a transfer.

The collection increment uses a private typed reference/demand bundle with explicit positive source evidence and bounded cohort attestations. It does not duplicate inventory or build a full Pokedex. Numerical comparison and confirmed interchangeable demand remain distinct.

The combat increment separates typed demand and candidate intent from capability, current scenario evidence, and final compatible allocation. It reuses planning objects, individual evidence and historical resource-linked executions; it does not simulate battles or store a second Mega state model.

Allocation pilot uses existing collection selection and structural checks; actual global allocation and negative release remain disabled.
