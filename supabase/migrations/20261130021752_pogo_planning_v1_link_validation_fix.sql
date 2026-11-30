create or replace function pogo.planning_links(j jsonb,k text) returns void language plpgsql stable set search_path='' as $f$
declare item jsonb;
begin
 for item in select value from jsonb_array_elements(pogo.planning_array(j)) loop perform pogo.planning_ref(item,k);end loop;
 if exists(select 1 from jsonb_array_elements(pogo.planning_array(j)) as q(v) group by (q.v->>'id')::uuid having count(*)>1) then raise exception 'duplicate planning reference';end if;
end $f$;
