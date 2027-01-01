begin;
do $$
declare a uuid; outsider uuid; eid uuid; result jsonb; form jsonb; d date:=current_date+30;
begin
 select account into a from pistol_events.event_creators limit 1;
 assert a is not null;
 assert not has_table_privilege('authenticated','pistol_events.event_creators','select');
 assert not has_function_privilege('anon','public.pistol_event_admin(text,jsonb)','execute');
 form:=jsonb_build_object('title','Fiktivt oprettelsestest','venue','Test','day',d,'end_day',d+1,'deadline',d-1,'lanes',53,'active',50,'published',true,'opened',true,'program_live',true);
 perform set_config('request.jwt.claim.sub','',true);
 assert (public.pistol_event_admin('capabilities')->>'can_create')::boolean=false;
 begin perform public.pistol_event_admin('create',form);raise exception 'unauthorized creation';exception when others then assert sqlerrm='Ingen adgang';end;
 select u.id into outsider from auth.users u where u.email_confirmed_at is not null and not u.is_anonymous and not exists(select from pistol_events.event_creators c where c.account=u.id) limit 1;
 if outsider is not null then
  perform set_config('request.jwt.claim.sub',outsider::text,true);
  assert (public.pistol_event_admin('capabilities')->>'can_create')::boolean=false;
  begin perform public.pistol_event_admin('create',form);raise exception 'unauthorized creation';exception when others then assert sqlerrm='Ingen adgang';end;
 end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 assert (public.pistol_event_admin('capabilities')->>'can_create')::boolean;
 begin perform public.pistol_event_admin('create',form||jsonb_build_object('active',54));raise exception 'bad capacity accepted';exception when others then assert sqlerrm='Kontrollér fysiske og aktive baner';end;
 result:=public.pistol_event_admin('create',form);eid:=(result->>'id')::uuid;
 assert (select not published and not opened and not program_live and program_mode from pistol_events.events where id=eid);
 assert (select count(*)=1 from pistol_events.managers where event=eid and account=a);
 assert (select end_day=d+1 from pistol_events.programs where event=eid);
 assert jsonb_array_length(public.pistol_event_program('list',eid)->'disciplines')=0;
 assert exists(select from jsonb_array_elements(public.pistol_portal('list')->'events') x where x->>'id'=eid::text and (x->>'manager')::boolean);
 assert jsonb_array_length(public.pistol_event_results('list',eid)->'starts')=0;
 assert jsonb_array_length(public.pistol_startlists('list',eid)->'starts')=0;
 perform public.pistol_payments('list',eid);
 perform set_config('request.jwt.claim.sub','',true);
 assert not exists(select from jsonb_array_elements(public.pistol_portal('list')->'events') x where x->>'id'=eid::text);
end $$;
rollback;
