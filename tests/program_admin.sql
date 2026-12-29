begin;
do $$
declare e uuid; a uuid; outsider uuid; d uuid:=gen_random_uuid(); sh uuid:=gen_random_uuid(); st uuid:=gen_random_uuid(); day date:=current_date+10;
 conf jsonb; result jsonb; reg jsonb; blank jsonb:='{"shooters":[],"starts":[],"teams":[]}'; body jsonb; rev text;
begin
 select account into a from pistol_events.managers limit 1;
 select id into outsider from auth.users where id<>a and email_confirmed_at is not null and not is_anonymous limit 1;
 assert a is not null and outsider is not null;
 insert into pistol_events.events(title,day,venue,deadline,individual_fee,team_fee,lanes,active)
 values('Test program admin',day,'Test',day-1,100,100,4,4) returning id into e;
 insert into pistol_events.managers values(e,a);
 perform set_config('request.jwt.claim.sub',a::text,true);
 conf:=jsonb_build_object('end_day',day,'revision',null,'slots','[]'::jsonb,
 'disciplines',jsonb_build_array(jsonb_build_object('id',d,'label','10 m','team_only',false,'individual_fee',100,'slot_required',false,
 'classes',jsonb_build_array(jsonb_build_object('category',6,'fee',50)))));
 result:=public.pistol_event_program('save',e,conf);
 rev:=result->'program'->>'revision';
 assert jsonb_array_length(public.pistol_program_admin('list',e)->'contacts')=0;
 reg:=jsonb_build_object('shooters',jsonb_build_array(jsonb_build_object('id',sh,'person','Fiktiv skytte','club','Test')),
 'starts',jsonb_build_array(jsonb_build_object('id',st,'shooter',sh,'discipline',d,'category',6,'slot',null,'individual',true)),'teams','[]'::jsonb);
 body:=jsonb_build_object('email','admin-test@example.invalid','revision',rev,'previous',blank,'registration',reg);
 result:=public.pistol_program_admin('save',e,body);
 assert result->'registration'=reg and (result->'fees'->>'total')::int=50;
 assert jsonb_array_length(public.pistol_program_admin('list',e)->'contacts')=1;
 begin perform public.pistol_program_admin('save',e,body); raise exception 'stale save accepted';
 exception when others then assert sqlerrm='Tilmeldingen er ændret. Genindlæs siden'; end;
 perform set_config('request.jwt.claim.sub',outsider::text,true);
 begin perform public.pistol_program_admin('list',e); raise exception 'outsider read accepted';
 exception when others then assert sqlerrm='Ingen adgang'; end;
 begin perform public.pistol_program_admin('save',e,body); raise exception 'outsider write accepted';
 exception when others then assert sqlerrm='Ingen adgang'; end;
 perform set_config('request.jwt.claim.sub',a::text,true);
 body:=body||jsonb_build_object('previous',reg,'registration',jsonb_set(reg,'{shooters,0,person}','"Fiktiv anden skytte"'));
 result:=public.pistol_program_admin('save',e,body);
 assert result->'registration'->'shooters'->0->>'person'='Fiktiv anden skytte';
 result:=public.pistol_program_admin('save',e,body||jsonb_build_object('previous',result->'registration','registration',blank));
 assert result->'registration'=blank;
 assert jsonb_array_length(public.pistol_program_admin('list',e)->'contacts')=0;
 assert not exists(select from pistol_events.receipt_outbox where event=e);
 assert not has_function_privilege('anon','public.pistol_program_admin(text,uuid,jsonb)','execute');
 assert not has_function_privilege('authenticated','pistol_events.program_booking(text,uuid,jsonb)','execute');
end $$;
select 'OK' as checks;
rollback;
