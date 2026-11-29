-- Run only after enabling pg_cron on an authorized deployment.
-- Cron timezone must be GMT/UTC for this schedule.
select cron.schedule('pogo-database-size-daily','0 3 * * *','select pogo_meta.measure_database_size()');
