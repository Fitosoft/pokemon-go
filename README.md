# Pokémon GO – Shared AI-assisted database

An unofficial, independent project exploring how multiple AI-assisted specialist chats can share a consistent Pokémon GO inventory and coordinate game-related decisions through PostgreSQL and Supabase.

## Project goals

- Maintain a single reliable inventory with stable individual Pokémon identities.
- Preserve field-level provenance, verification and historical observations.
- Prevent accidental duplicate operations and stale updates.
- Keep facts, recommendations, plans and completed game actions separate.
- Extend the shared database only where multiple workflows benefit.

## Current baseline

Schema **0.7.10**, public technical reference **0.8.19**, architecture milestone **R2.1**. The original deployment passed a small inventory pilot. Resource reconciliation V2 was operationally accepted on 2026-12-04; its local runtime contract advanced to 0.8.9 without structural changes. Retention V1 adds a conservative read-only technical pilot and bounded positive collection-evidence and typed combat-demand increments. Actual eligibility, collection coverage, demand and final comparison remain separate. The local rule pack and approval are not shipped; neither production IV-range writes nor transfer recommendations are released. The public reconstruction intentionally starts in `building`, with no player inventory and no automatic release.

## Documentation

- [Architecture](docs/architecture.md)
- [Project context](docs/project-context.md)
- [Shared mailbox](docs/mailbox.md)
- [Resource ledger](docs/resources.md)
- [Resource reconciliation V2](docs/resource-reconciliation.md)
- [Retention V1 pilot](docs/retention.md)
- [Inventory extensions](docs/inventory-extensions.md)
- [Chat initialization and quick capture](docs/chat-initialization.md)
- [Data model](docs/data-model.md)
- [Technical contract](docs/technical-contract.md)
- [Development workflow](docs/development-workflow.md)
- [Architecture decisions](docs/decisions/README.md)
- [Changelog](CHANGELOG.md)
- [Public migration history](supabase/migrations/README.md)
- [Schema reconstruction](supabase/schema.sql)

## Scope and safety

This is a reference implementation, not a hosted service or a production-ready multi-user application. It uses a dedicated Supabase project, controlled SQL functions, backups and manual deployment. Do not connect a privileged AI integration to sensitive or unrelated production databases. Never commit credentials, player records or database dumps. Public migrations are sanitized historical editions, not the original deployment ledger.

Pokémon GO and Pokémon are trademarks of their respective owners. This project is not affiliated with Niantic, Scopely, Nintendo, Game Freak or The Pokémon Company.

See [Database size monitoring](docs/database-size-monitoring.md) for optional native scheduling and backup/restore notes.

See [Research V1](docs/research.md) for versioned research definitions, progress and reward tracking.

See [Planning and assessments V1](docs/planning.md) for controlled goals, assessments, decisions, action plans and execution evidence.

See [Appraisal categories](docs/appraisal-stars.md) for observed and derived star ratings without invented individual IVs.

See [Role continuity](docs/role-continuity.md) for private versioned handover checkpoints, loaded at chat initialization rather than routine refresh.

See [Context maintenance](docs/project-context.md#current-state-and-context-maintenance-085) for the editorial consolidation and single-source-of-truth policy. Runtime contract 0.8.5 changes metadata only; the public structural reconstruction remains unchanged.

See [Context synchronization API 2.0](docs/context-sync.md) for role-based mandatory context, task packs, stateless revision manifests and compact mailbox readback. The legacy APIs and private handovers remain unchanged.

Context API 2.0 final supports explicit full/readback/delta modes and conservative classification warnings; see [Context synchronization](docs/context-sync.md).
