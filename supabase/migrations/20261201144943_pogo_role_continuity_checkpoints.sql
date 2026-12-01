create table pogo_meta.chat_handovers (
 chat_id text not null check(chat_id ~ '^[0-9]{2}$' and chat_id<>'97'),
 version bigint not null check(version>0),
 instance_id uuid not null,
 mode text not null check(mode in ('bootstrap','daily','milestone','handover','takeover')),
 operation_key text not null unique check(btrim(operation_key)<>'' and length(operation_key)<=250),
 reason text not null check(btrim(reason)<>'' and length(reason)<=2000),
 document jsonb not null check(jsonb_typeof(document)='object' and octet_length(document::text)<=24000),
 role_version integer not null,
 contract_version text not null references pogo_meta.technical_contracts(version),
 created_at timestamptz not null,
 checkpoint_day date not null check(checkpoint_day=(created_at at time zone 'Europe/Vienna')::date),
 primary key(chat_id,version),
 foreign key(chat_id,role_version) references pogo_meta.project_chats(chat_id,version)
);
comment on table pogo_meta.chat_handovers is 'Append-only role continuity checkpoints; supplementary context, not authoritative facts or authorization.';
create unique index chat_handovers_daily_once on pogo_meta.chat_handovers(chat_id,instance_id,checkpoint_day) where mode='daily';
alter table pogo_meta.chat_handovers enable row level security;
revoke all on pogo_meta.chat_handovers from public,anon,authenticated,service_role,pogo_reader;

create function pogo_meta.guard_chat_handover() returns trigger
language plpgsql set search_path='' as $f$
declare ctx text;
begin
 get diagnostics ctx=PG_CONTEXT;
 if TG_OP<>'INSERT' or not exists(select 1 from regexp_split_to_table(ctx,chr(10)) line where line ~ '^PL/pgSQL function (pogo_meta\.)?write_chat_handover\(text,text,uuid,bigint,text,text,jsonb\) line [0-9]+ at SQL statement$') then
 raise exception using errcode='P0301',message='direct handover write blocked';
 end if;
 return null;
end $f$;
create trigger chat_handover_guard before insert or update or delete or truncate on pogo_meta.chat_handovers for each statement execute function pogo_meta.guard_chat_handover();

create function pogo_meta.write_chat_handover(p_key text,p_actor text,p_instance_id uuid,p_expected bigint,p_mode text,p_reason text,p_document jsonb) returns jsonb
language plpgsql set search_path='' as $f$
declare prior pogo_meta.chat_handovers%rowtype; saved pogo_meta.chat_handovers%rowtype; rv integer; cv text; ts timestamptz;
begin
 if nullif(btrim(p_key),'') is null or length(p_key)>250 or p_actor is null or p_actor='97' or p_instance_id is null or p_expected is null or p_expected<0 or p_expected=9223372036854775807 or p_mode is null or p_mode not in ('bootstrap','daily','milestone','handover','takeover') or nullif(btrim(p_reason),'') is null or length(p_reason)>2000 or jsonb_typeof(p_document) is distinct from 'object' or octet_length(p_document::text)>24000 then
 raise exception 'invalid handover request';
 end if;
 if not(p_document ?& array['working_context','open_threads','lessons','next_steps','coverage_limits']) or (select count(*) from jsonb_object_keys(p_document))<>5 or exists(select 1 from jsonb_each(p_document) e where jsonb_typeof(e.value)<>'string' or nullif(btrim(e.value#>>'{}'),'') is null) then
 raise exception 'invalid handover document';
 end if;
 perform pg_advisory_xact_lock(730030,6);
 select * into saved from pogo_meta.chat_handovers where operation_key=p_key;
 if found then
 if saved.chat_id is distinct from p_actor or saved.version<>p_expected+1 or saved.instance_id is distinct from p_instance_id or saved.mode is distinct from p_mode or saved.reason is distinct from p_reason or saved.document is distinct from p_document then raise exception 'handover idempotency conflict';end if;
 return to_jsonb(saved)-'document';
 end if;
 select c.version,s.contract_version into rv,cv from pogo_meta.project_chats c cross join pogo_meta.system_state s where c.chat_id=p_actor and c.is_current and c.status<>'retired' and s.singleton and s.readiness in ('pilot','released');
 if not found then raise exception 'handover role or writes not released';end if;
 select * into prior from pogo_meta.chat_handovers where chat_id=p_actor order by version desc limit 1;
 if coalesce(prior.version,0)<>p_expected then raise exception 'handover version conflict';end if;
 if p_expected=0 then
 if p_mode<>'bootstrap' then raise exception 'first handover must bootstrap';end if;
 elsif prior.instance_id=p_instance_id then
 if p_mode not in ('daily','milestone','handover') then raise exception 'current instance requires daily, milestone or handover';end if;
 else
 if p_mode<>'takeover' then raise exception 'different instance requires explicit takeover';end if;
 if exists(select 1 from pogo_meta.chat_handovers where chat_id=p_actor and instance_id=p_instance_id) then raise exception 'previous instance cannot reclaim role';end if;
 end if;
 ts:=clock_timestamp();
 if p_mode='daily' and exists(select 1 from pogo_meta.chat_handovers where chat_id=p_actor and instance_id=p_instance_id and checkpoint_day=(ts at time zone 'Europe/Vienna')::date and mode='daily') then raise exception 'daily handover already recorded';end if;
 insert into pogo_meta.chat_handovers(chat_id,version,instance_id,mode,operation_key,reason,document,role_version,contract_version,created_at,checkpoint_day)
 values(p_actor,p_expected+1,p_instance_id,p_mode,p_key,p_reason,p_document,rv,cv,ts,(ts at time zone 'Europe/Vienna')::date) returning * into saved;
 return to_jsonb(saved)-'document';
end $f$;

create function pogo_meta.get_chat_handover(p_chat_id text,p_include_document boolean default true) returns jsonb
language plpgsql stable set search_path='' as $f$
declare r pogo_meta.chat_handovers%rowtype;
begin
 if not exists(select 1 from pogo_meta.project_chats where chat_id=p_chat_id and is_current and status<>'retired') then raise exception 'unknown or retired chat identity';end if;
 if p_chat_id='97' then return jsonb_build_object('status','not_applicable','chat_id',p_chat_id);end if;
 select * into r from pogo_meta.chat_handovers where chat_id=p_chat_id order by version desc limit 1;
 if not found then return jsonb_build_object('status','none','chat_id',p_chat_id,'version',0);end if;
 return jsonb_build_object('status','available','checkpoint',case when p_include_document is true then to_jsonb(r) else to_jsonb(r)-'document' end);
end $f$;

revoke all on function pogo_meta.guard_chat_handover(),pogo_meta.write_chat_handover(text,text,uuid,bigint,text,text,jsonb),pogo_meta.get_chat_handover(text,boolean) from public,anon,authenticated,service_role,pogo_reader;
