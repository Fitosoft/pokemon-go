# Database size monitoring — schema 0.5.4 / contract 0.6.5

The append-only `pogo_meta.database_size_history` table tracks database size in bytes, the total physical relation size of the productive application schemas (`pogo` and `pogo_meta`), index bytes and a per-schema breakdown. Historical baselines may lack a precise timestamp or schema breakdown. Optional backup folder size is a separately observed quantity, not necessarily a simultaneous measurement.

```sql
select pg_database_size(current_database()) as bytes;
select pogo_meta.measure_database_size();
select * from pogo_meta.database_size_history order by recorded_at desc;
```

The controlled measurement function defaults to a daily UTC key, uses a transaction-scoped lock and returns the original measurement on repeated calls. Explicit unique keys allow additional measurements. The append-only guard, RLS and reader-only access remain in force. Total database size is not a measure of WAL, external storage or platform billing; a compressed logical backup excludes physical indexes, dead tuples and platform schemas. Per-schema totals include ordinary, materialized and partitioned tables and their associated indexes and TOAST, not every possible storage object. Measurements include the monitoring table itself.

## Optional Supabase Cron

Apply the optional platform extension migration on a supported deployment, then execute `supabase/optional/database_size_cron_schedule.sql` once. The named job runs at 03:00 UTC when the cron timezone is GMT/UTC. The job does not require network access or an AI agent.

```sql
select jobid,jobname,schedule,active from cron.job
where jobname='pogo-database-size-daily';
select status,return_message,start_time,end_time
from cron.job_run_details
where jobid=(select jobid from cron.job where jobname='pogo-database-size-daily')
order by runid desc limit 10;
```

The reference deployment verified an actual automatic test execution, then changed the same job to the daily interval. Repeated measurement, the mutation guard, permissions and Security Advisor checks passed. Check the first daily run and subsequent failures; manual measurement is the fallback when the operator is active. The monitoring table is included in application-schema backups. Cron configuration and extension state are not included in the existing schema-scoped dump; recreate the job separately on a supported restored instance. Avoid enabling a duplicate job on a local test restore. Cron run logs have their own storage cost. Public clean reconstruction remains untested.

## Resource catalog

Bulk catalog imports use the existing controlled catalog publisher. Validate source family mappings, current availability and localized names, preserve existing definitions, test exact retry and paired candy/XL coverage, and compare personal balance/history checksums in the transaction. Uncertain future or special families are not automatically imported. Catalog definitions do not create personal balances; unknown is not zero. Private deployment-specific catalog imports and backup sizes are not shipped.

## Operational responsibility (local contract 0.8.11)

The designated coordination role performs routine read-only checks of the named job, execution history, due daily measurement and database/application size trends during its status reviews. Assess the expected 03:00 UTC run only after it is due. Report missing, failed or unexpected results to the technical administrator with evidence. The technical administrator remains responsible for job configuration, repair and the controlled measurement fallback; the coordinator does not execute the measurement function or modify cron. No ACL, schema or scheduling change is implied. Other comparable read-only checks can be explicitly delegated within the coordinator's authorized scope. Neither role runs autonomously in the background.
