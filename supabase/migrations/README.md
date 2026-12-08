# Public migration history

The historical files preserve the original migration identifiers and ordering. The structural SQL is retained except for the instance-bound project reference constraint, which is generalized. Private metadata seeds, pilot records, and instance-specific release decisions are omitted or replaced by generic contract stubs. These files are **not byte-identical** to the applied production history and must not be used to repair or replay that history. A fresh installation stays in `building` until its owner validates and authorizes it. Project context tables are installed without private role/configuration seeds. Initialize locally as described in docs/project-context.md. The original SQL remains in the deployed Supabase migration ledger. `../schema.sql` is a psql reconstruction entry point, not a standalone pg_dump. Requires PostgreSQL 17 and the standard Supabase roles; use a disposable database, never the existing deployment. The role migration requires CREATEROLE and must run as the schema owner (postgres). No password is supplied.

Planning V1 migrations through contract 0.8.0 are included. The final contract migration is sanitized for the public 0.7.0 research-contract baseline; local planning configuration, domain pilot and explicit approval are required. No private pilot assignments or player records are shipped.

Role-continuity migrations through contract 0.8.4 add the private checkpoint structure and initialization integration. No personal checkpoint rows are included. They do not authorize a fresh installation or grant reader access to private continuity notes.

The context API 2.0 migrations add two read functions and a conservative readback refinement. The final contract migration is sanitized for the public predecessor 0.8.4 (private metadata-only 0.8.5 is intentionally omitted). Local `context_profiles` and private runtime contracts must be configured separately. No production profiles, messages or handovers are included; no automatic readiness promotion. Independent reconstruction testing remains outstanding.

Final context API migrations update the read function and the sanitized reference contract to 0.8.7. The reference deployment additionally publishes local versioned profile and operational rules (not included in public migrations). The local context_profiles document must include on_demand and metadata arrays with explicit coverage. Independent reconstruction testing remains outstanding.

Resource reconciliation V2 migrations preserve the original structural SQL and identifiers. The final pilot-contract migration retains the audit constraint and publishes a generic reference contract only; local release markers, profiles, private rules, project binding and player data are excluded. The public installation remains building.

The reference deployment's subsequent local operational acceptance (contract 0.8.9) is metadata-only and intentionally not a public migration. Its schema remains 0.7.6; public reference contract 0.8.8 is unchanged.

Retention V1 structural migrations `20261204190213_pogo_retention_v1_assertion_pilot.sql` and `20261204190417_pogo_retention_v1_iv_observation_clock_guard.sql` are copied from the deployed structural ledger. The public reconstruction entry point adds a separate generic metadata transition from public reference 0.8.8/0.7.6 to 0.8.13/0.7.7, omitting private approvals, role configuration and pilot rule data. Fresh installs remain building; neither preview nor IV-range writes are available until locally configured and authorized. No live inventory, test fixtures or private rule bundle shipped. Public reconstruction and independent concurrency testing still require acceptance.

The three subsequent retention pilot refinements (conflict and plan guards, slot consistency, SQL alias fix) are also copied exactly from the ledger. Reconstruction terminates the clock-guard file's unterminated statement explicitly and sets the generic reference baseline to 0.8.14/0.7.7, retaining building readiness and no local pack. No authorization from the public reconstruction.

The four collection increment migrations dated 2026-12-07 are copied exactly from the structural ledger. The public reconstruction entry point adds the generic reference metadata transition from 0.7.7/0.8.14 to 0.7.8/0.8.16 in building state. No private collection bundle, user decisions, individual evidence or operational release is included.

The three combat increment migrations dated 2026-12-07 are copied exactly from the deployed ledger. The public reconstruction entry point advances reference metadata from 0.7.8/0.8.16 to 0.7.9/0.8.18 only in building state. No private demand bundle, individual identifiers, approval or operative release is shipped.

Two allocation migrations are copied exactly from the deployed ledger; public reference transition to 0.7.10/0.8.19 remains building.
