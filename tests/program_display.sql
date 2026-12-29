begin;
do $$
declare e uuid; a uuid; d uuid:=gen_random_uuid(); day date:=current_date+10; result jsonb; conf jsonb; ev jsonb;
begin
 select account into a from pistol_events.managers limit 1;
 assert a is not null;
 insert into pistol_events.events(title,day,venue,deadline,individual_fee,team_fee,lanes,active)
 values('Test program display',day,'Test',day-1,100,100,4,4) returning id into e;
 insert into pistol_events.managers values(e,a);
 perform set_config('request.jwt.claim.sub',a::text,true);
 conf:=jsonb_build_object('end_day',day,'revision',null,'slots','[]'::jsonb,
 'disciplines',jsonb_build_array(jsonb_build_object('id',d,'label','10 m luftpistol – Mixed team','team_only',true,
 'individual_fee',0,'slot_required',false,'team_label','Mixed team','team_size',2,'team_fee',140,
 'shots',35,'description','Fælles klasse','classes',jsonb_build_array(jsonb_build_object('category',103,'fee',null)))));
 result:=public.pistol_event_program('save',e,conf);
 assert result->'disciplines'->0->>'description'='Fælles klasse';
 assert (result->'disciplines'->0->>'shots')::int=35;
 select x into ev from jsonb_array_elements(public.pistol_portal('list')->'events') x where x->>'id'=e::text;
 assert (ev->>'program_mode')::boolean;
 assert ev->'program_disciplines'=result->'disciplines';
 assert not (ev?'slots');
 perform public.pistol_portal('settings',e,jsonb_build_object('previous',ev-'manager'-'accepting'-'program_disciplines','next',jsonb_build_object('marking','Papirskiver','event_responsible','Ansvarlig','event_judges','Dommer')));
 assert (select marking='Papirskiver' and event_responsible='Ansvarlig' and event_judges='Dommer' from pistol_events.events where id=e);
 begin
  update pistol_events.events set published=true,opened=true where id=e;
  raise exception 'program mode incorrectly published';
 exception when check_violation then null; end;
 perform set_config('request.jwt.claim.sub','',true);
 assert not exists(select from jsonb_array_elements(public.pistol_portal('list')->'events') x where x->>'id'=e::text);
 assert not exists(select from pistol_events.receipt_outbox where event=e);
end $$;
select 'OK' as checks;
rollback;
