# Role continuity V1

Schema 0.7.3 / contract 0.8.4. One append-only table, no automatic transcript collection. The authoritative sources are live domain data, current rules, technical contract, mailbox and applicable code/documentation. Checkpoints retain only useful additional working knowledge, reasoning context, unresolved issues and operational lessons. They never grant authorization or prove a game action.

## Initialization and routine refresh

```sql
SELECT pogo_meta.init_chat('99');
SELECT pogo_meta.get_chat_context('99');
SELECT pogo_meta.get_chat_handover('99', false);
```

The first call includes the latest handover for a durable role (status available/none). The second never includes the checkpoint document. The third is a metadata-only lookup. Use the default true second argument to explicitly read the full latest checkpoint. The short-lived shared capture role 97 is exempt; its existing quick-capture workflow remains unchanged. Temporary migration role 98 can save a checkpoint while working; this is not a reason to reactivate it.

## Controlled publication

```sql
SELECT pogo_meta.write_chat_handover(
  'unique-operation-key', '99', '<instance UUID>'::uuid, 0,
  'bootstrap', 'First checkpoint for the designated role instance',
  jsonb_build_object(
    'working_context', 'Additional current working context',
    'open_threads', 'Unresolved issues and dependencies',
    'lessons', 'Durable operational lessons and rejected approaches',
    'next_steps', 'Specific next steps and required approvals',
    'coverage_limits', 'What is missing, uncertain or not independently verified'
  )
);
```

All five sections are nonblank strings. Total JSON text is limited to 24,000 bytes; keep it much shorter in normal use. No full transcript, passwords, API keys or personal data unrelated to the project. A role instance obtains one fresh UUID and retains it across its own turns; this is not an authenticated platform conversation ID. Do not copy the predecessor UUID into a successor. After initial role designation, bootstrap only when no checkpoint exists (expected 0); otherwise an explicit user-designated replacement reads the predecessor checkpoint, reconciles current sources, then uses takeover with a new UUID and the latest expected version. An existing writer uses daily, milestone or handover. Previous UUIDs cannot take the role back; a branch must not silently overwrite the incumbent.

At the end of the first substantive task of an active local day (Europe/Vienna), check the current instance's checkpoint metadata before the final response. If no current-instance checkpoint exists that day, save a compact consolidated checkpoint and verify it by actual metadata readback. Save and verify again after substantial milestones or before planned rotation, even when a daily checkpoint exists. Disclose a required but unsuccessful or missing save/readback and its reason; never backdate or activate an idle role merely to create a checkpoint. A new revision replaces the logical current summary, not previous rows. Daily mode is unique per role, instance and local date. Use a fresh operation key for a new revision; retry exactly the same payload and key only for an uncertain previous result. Changed retries and stale expected versions fail. After a conflict, inspect metadata and do not silently take over. Role/instance checks are application-level safeguards on the shared privileged integration, not authentication or a security boundary between chats.

A new chat must prioritize current authoritative sources over old notes, carry forward still relevant open issues, state coverage limits, and not replay prior operations merely because they appear in the summary. Missing or truncated past conversations cannot be reconstructed automatically. No unattended checkpoint writer or background schedule.

## Security and verification

RLS is enabled with no permissive policy; public API roles and the mobile reader have no table or function privileges. Controlled functions are invoker functions with an empty search_path, guarded append-only writes and an advisory transaction lock. No update, delete or truncate. Historical versions retained. Private checkpoint contents must never be copied into public GitHub, migrations, public exports or sample files. Existing schema-scoped backups include the table.

Rollback tests covered bootstrap, document shape, metadata-only reads, routine-sync exclusion, exact retry, changed retry, stale expected version, duplicate daily, branch rejection, takeover and old-instance rejection, capture-role exclusion and direct-update guard. True independent concurrent-session and clean restore tests are still outstanding. RLS with no policy is deliberate default-deny, not a public-access grant.

## Operational monitoring

The reference deployment's local contract 0.8.10 makes continuity checks an explicit work-completion condition. A designated coordination role may monitor checkpoint metadata and evidence of activity, report the proportion of evidenced active roles with required checkpoints, and identify repeated omissions. Missing activity evidence does not establish inactivity; account for ongoing work on the current local day. Monitor metadata, not private checkpoint documents. No new database permissions, scheduled writer or structural migration are implied.
