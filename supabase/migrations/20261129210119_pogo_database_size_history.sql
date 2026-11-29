-- Public edition: omit deployment-specific baseline measurements.
create table pogo_meta.database_size_history (
 measurement_key text primary key check(btrim(measurement_key)<>''),
 observed_on date not null,
 measured_at timestamptz,
 database_bytes bigint not null check(database_bytes>0),
 project_bytes bigint check(project_bytes>=0),
 project_index_bytes bigint check(project_index_bytes>=0),
 schema_bytes jsonb check(schema_bytes is null or jsonb_typeof(schema_bytes)='object'),
 backup_folder_bytes bigint check(backup_folder_bytes>=0),
 source_ref text not null check(btrim(source_ref)<>''),
 recorded_at timestamptz not null default clock_timestamp(),
 check(measured_at is null or (measured_at at time zone 'UTC')::date=observed_on),
 check(project_index_bytes is null or (project_bytes is not null and project_index_bytes<=project_bytes))
);
alter table pogo_meta.database_size_history enable row level security;
revoke all on pogo_meta.database_size_history from public,anon,authenticated,service_role,pogo_reader;
grant select on pogo_meta.database_size_history to pogo_reader;
create policy mobile_reader_select on pogo_meta.database_size_history for select to pogo_reader using (true);
create function pogo_meta.measure_database_size(p_key text default null) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare t timestamptz:=clock_timestamp(); k text; d bigint; own bigint; idx bigint; schemas jsonb; r pogo_meta.database_size_history%rowtype;
begin
 k:=coalesce(p_key,'daily:'||(t at time zone 'UTC')::date::text);
 if btrim(k)='' then raise exception 'missing measurement key';end if;
 perform pg_advisory_xact_lock(730030,3);
 select * into r from pogo_meta.database_size_history where measurement_key=k;
 if found then return to_jsonb(r);end if;
 d:=pg_database_size(current_database());
 select coalesce(sum(b) filter(where n in ('pogo','pogo_meta')),0)::bigint,coalesce(sum(i) filter(where n in ('pogo','pogo_meta')),0)::bigint,coalesce(jsonb_object_agg(n,jsonb_build_object('total_bytes',b,'table_bytes',a,'index_bytes',i)),'{}'::jsonb) into own,idx,schemas
 from (select n.nspname n,sum(pg_total_relation_size(c.oid))::bigint b,sum(pg_table_size(c.oid))::bigint a,sum(pg_indexes_size(c.oid))::bigint i from pg_class c join pg_namespace n on n.oid=c.relnamespace where c.relkind in ('r','m','p') group by n.nspname) q;
 insert into pogo_meta.database_size_history(measurement_key,observed_on,measured_at,database_bytes,project_bytes,project_index_bytes,schema_bytes,source_ref)
 values(k,(t at time zone 'UTC')::date,t,d,own,idx,schemas,'pg_database_size(current_database()); pg_total_relation_size / pg_table_size / pg_indexes_size grouped by schema (ordinary, materialized and partitioned tables)') returning * into r;
 return to_jsonb(r);
end $$;
revoke all on function pogo_meta.measure_database_size(text) from public,anon,authenticated,service_role,pogo_reader;
create function pogo_meta.guard_size_history() returns trigger
language plpgsql security invoker set search_path='' as $$
declare ctx text;
begin
 get diagnostics ctx=pg_context;
 if tg_op in ('UPDATE','DELETE','TRUNCATE') or ctx not like '%pogo_meta.measure_database_size(%' then raise exception using errcode='P0301',message='size history is append-only through measure_database_size';end if;
 return null;
end $$;
revoke all on function pogo_meta.guard_size_history() from public,anon,authenticated,service_role,pogo_reader;
create trigger size_history_guard before insert or update or delete or truncate on pogo_meta.database_size_history for each statement execute function pogo_meta.guard_size_history();
