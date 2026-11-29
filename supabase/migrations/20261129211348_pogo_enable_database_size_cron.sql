-- Optional Supabase deployment step. Do not execute on a local server without pg_cron support.
create extension if not exists pg_cron with schema pg_catalog;
grant usage on schema cron to postgres;
grant all privileges on all tables in schema cron to postgres;
