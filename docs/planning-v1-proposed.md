# Planning and assessment V1 (implementation plan)

Status: proposed migration, not deployed.

The next version introduces three tables: planning_objects, planning_revisions and planning_operations. Five typed objects (goal, assessment, decision, action, execution) share stable UUIDs and immutable revision history. Controlled writes validate per-kind payloads, actor, references, lifecycle and optimistic version, with exact request retries. Existing resource, research and inventory facts remain independent. Costs are estimates or observed previews, not reservations. Executions require verified evidence and may link existing resource movements and research observations; planning never writes those domains. Multiple goals or research benefits do not multiply execution counts. Assessment freshness is derived from relevant input changes, validity and explicit method review, not a global score. Alternative actions and dependency cycles are checked. Roles are organizational, not authentication. RLS and explicit reader grants follow existing patterns. No external API or automated game actions.

Deployment requires migration, rollback tests, security check, documented API, and a domain pilot before general release. This design does not assert an existing schema or installed function.
