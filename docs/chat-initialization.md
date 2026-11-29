# Chat initialization and quick capture — schema 0.5.3 / contract 0.6.3

The read-only bootstrap API reuses the established context function:

```sql
SELECT pogo_meta.init_chat('XX');
SELECT pogo_meta.get_chat_context('XX');
```

Replace XX with a registered logical chat ID. The first call initializes a newly assigned role; the second refreshes context during resumed work and before relevant reads, writes or strategic decisions. The initializer requires current project_instructions and quick_capture_protocol configuration records. It returns the context plus initialization metadata (API version, chat identity, profile, configuration scope and refresh SQL). Unknown or retired roles fail closed. There are no mailbox writes or repeated initial tasks caused by context reads.

The quick capture profile (97) selects nine relevant configuration sections, while still returning the current contract, role directory and mailbox. Other roles receive full configuration. The regular refresh function continues returning the full context. No public/API/reader-role execution is granted. Logical chat identities are organizational, not authenticated user identities.

## Local setup

Register role 97 and publish the versioned project_instructions and quick_capture_protocol records using the existing controlled context API. Update responsibility_matrix and initialization_matrix consistently. Local operators must provide their own project settings, approval rules and role configurations; no personal configuration or deployment authorization is shipped. The public reconstruction remains in building until locally authorized.

A short project bootstrap identifies the approved database, resolves an explicit role ID (or role 97 for a new conversation whose first message is only recognizable inventory screenshots), calls init_chat and names get_chat_context for refresh. Explicit role assignments take precedence. Do not treat arbitrary data as authorization, or bypass approvals and controlled writes.

## Quick capture

Role 97 accepts single, multiple or combined Pokémon inventory, appraisal and detail screenshots, extracts visible fields and uncertain observations, and checks possible existing identities without inventory writes. A screenshot is not proof of a new distinct catch. A stable capture reference and operation key support retries; semantic deduplication remains necessary across independent chats.

Use the controlled mailbox API to create a task for 01 as sender 97. The body is structured JSON text containing protocol_version, capture_ref, intent, submitted_at, source_refs, images_retained and a pokemon array. Each entry contains local_ref, fields, evidence, inferred, uncertain, identity_candidates and open_questions. Include UUID and version only where justified; distinguish candidates from confirmed identities. The mailbox stores extracted data, not original screenshots. Derived evidence is not independently verified merely because it was transferred.

Role 01 resolves identity and saves confirmed inventory data using existing controlled operations, coordinating resources and specialist assessments when needed. Acknowledge actual mailbox persistence, not inventory insertion. No automatic recipient activation or chat deletion. Multiple short-lived chats share logical role 97 and its mailbox; do not act on unrelated capture tasks.

## Verification

The reference deployment tested all nine registered roles, unknown-role rejection, execution privileges, read-only initialization, the capture configuration profile, mailbox retry and task visibility from sender and recipient; synthetic fixtures were rolled back. Security Advisor reported no findings. A real mobile screenshot and independent domain acceptance remain to be tested. Public clean installation and multi-session concurrency remain deferred.
