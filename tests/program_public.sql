begin;
do $$
declare e uuid; a uuid; b uuid; mail text; d uuid:=gen_random_uuid(); sh uuid:=gen_random_uuid(); st uuid:=gen_random_uuid(); day date:=current_date+10;
 conf jsonb; result jsonb; reg jsonb; blank jsonb:='{"shooters":[],"starts":[],"teams":[]}'; body jsonb; rev text; current_event jsonb;
begin
 select account into a from pistol_events.managers limit 1;
 select id,lower(email) into b,mail from auth.users where id<>a and email_confirmed_at is not null and not is_anonymous and email like '%@%.%' limit 1;
 assert a is not null and b is not null;
 insert into pistol_events.events(title,day,venue,deadline,individual_fee,team_fee,lanes,active)
 values('Test program public',day,'Test',day-1,100,100,4,4) returning id into e;
 insert into pistol_events.managers values(e,a);
 perform set_config('request.jwt.claim.sub',a::text,true);
 conf:=jsonb_build_object('end_day',day,'revision',null,'slots','[]'::jsonb,
 'disciplines',jsonb_build_array(jsonb_build_object('id',d,'label','10 m','team_only',false,'individual_fee',100,'slot_required',false,
 'classes',jsonb_build_array(jsonb_build_object('category',6,'fee',50)))));
 result:=public.pistol_event_program('save',e,conf);
 rev:=result->'program'->>'revision';
 begin perform public.pistol_program_registration('catalog',e); raise exception 'draft exposed';
 exception when others then assert sqlerrm='Ingen adgang'; end;
 -- Explicit activation is restricted to this rollback fixture; actual events remain locked.
 update pistol_events.events set program_live=true where id=e;
 select to_jsonb(t) into current_event from pistol_events.events t where id=e;
 perform public.pistol_portal('settings',e,jsonb_build_object('previous',current_event,'next',jsonb_build_object('published',true,'opened',true)));
 perform set_config('request.jwt.claim.sub','',true);
 result:=public.pistol_program_registration('catalog',e);
 assert (result->>'accepting')::boolean and not (result?'contacts');
 assert (select (x->>'accepting')::boolean from jsonb_array_elements(public.pistol_portal('list')->'events') x where x->>'id'=e::text);
 begin perform public.pistol_program_registration('read',e); raise exception 'anonymous read accepted';
 exception when others then assert sqlerrm='Bekræft din mailadresse'; end;
 begin perform public.pistol_program_registration('manager_read',e,jsonb_build_object('email',mail)); raise exception 'manager action exposed';
 exception when others then assert sqlerrm='Ukendt handling'; end;
 begin perform public.pistol_register(e,'{}'); raise exception 'legacy registration accepted';
 exception when others then assert sqlerrm='Tilmelding lukket'; end;
 reg:=jsonb_build_object('shooters',jsonb_build_array(jsonb_build_object('id',sh,'person','Fiktiv skytte','club','Test')),
 'starts',jsonb_build_array(jsonb_build_object('id',st,'shooter',sh,'discipline',d,'category',6,'slot',null,'individual',true)),'teams','[]'::jsonb);
 body:=jsonb_build_object('email',mail,'revision',rev,'previous',blank,'registration',reg);
 result:=public.pistol_program_registration('register',e,body);
 assert result->'registration'=reg and (result->'fees'->>'total')::int=50;
 assert (select count(*)=1 from pistol_events.receipt_outbox where event=e and kind='registration' and snapshot->>'version'='2');
 begin perform public.pistol_program_registration('register',e,body); raise exception 'duplicate accepted';
 exception when others then assert sqlerrm like 'Tilmelding kunne ikke gemmes%'; end;
 perform set_config('request.jwt.claim.sub',a::text,true);
 assert (public.pistol_program_registration('read',e)->'registration')=blank;
 assert jsonb_array_length(public.pistol_program_admin('list',e)->'contacts')=1;
 perform set_config('request.jwt.claim.sub',b::text,true);
 assert public.pistol_program_registration('read',e)->'registration'=reg;
 begin perform public.pistol_portal('read',e); raise exception 'legacy read accepted';
 exception when others then assert sqlerrm='Anvend den nye stævnetilmelding'; end;
 body:=body||jsonb_build_object('previous',reg);
 perform public.pistol_program_registration('save',e,body);
 assert (select count(*)=1 from pistol_events.receipt_outbox where event=e);
 body:=body||jsonb_build_object('registration',jsonb_set(reg,'{shooters,0,person}','"Fiktiv rettelse"'));
 result:=public.pistol_program_registration('save',e,body);
 assert (select count(*)=1 from pistol_events.receipt_outbox where event=e and kind='change');
 body:=body||jsonb_build_object('previous',result->'registration','registration',blank);
 result:=public.pistol_program_registration('save',e,body);
 assert result->'registration'=blank;
 assert (select count(*)=1 from pistol_events.receipt_outbox where event=e and kind='cancellation');
 update pistol_events.events set opened=false where id=e;
 assert not (public.pistol_program_registration('catalog',e)->>'accepting')::boolean;
 begin perform public.pistol_program_registration('save',e,body); raise exception 'closed save accepted';
 exception when others then assert sqlerrm='Tilmelding lukket'; end;
 assert not has_function_privilege('authenticated','pistol_events.program_booking(text,uuid,jsonb)','execute');
end $$;
select 'OK' as checks;
rollback;
