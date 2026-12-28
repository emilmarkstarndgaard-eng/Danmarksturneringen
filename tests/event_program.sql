begin;
do $$
declare e uuid; manager_id uuid; outsider uuid; d1 uuid:=gen_random_uuid(); d2 uuid:=gen_random_uuid();
 s1 uuid:=gen_random_uuid(); s2 uuid:=gen_random_uuid(); s3 uuid:=gen_random_uuid();
 a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); c uuid:=gen_random_uuid();
 r1 uuid:=gen_random_uuid(); r2 uuid:=gen_random_uuid(); r3 uuid:=gen_random_uuid(); r4 uuid:=gen_random_uuid();
 t uuid:=gen_random_uuid(); config jsonb; result jsonb; day date:=current_date+10;
begin
 select account into manager_id from pistol_events.managers limit 1;
 select id into outsider from auth.users where id<>manager_id and email_confirmed_at is not null and not is_anonymous limit 1;
 assert manager_id is not null and outsider is not null;
 assert not has_table_privilege('anon','pistol_events.program_starts','select');
 assert not has_table_privilege('authenticated','pistol_events.program_starts','insert');
 assert not has_function_privilege('anon','public.pistol_event_program(text,uuid,jsonb)','execute');
 insert into pistol_events.events(title,day,venue,deadline,individual_fee,team_fee,lanes,active)
 values('Test program',day,'Test',day-1,100,100,4,4) returning id into e;
 insert into pistol_events.managers values(e,manager_id);
 perform set_config('request.jwt.claim.sub',outsider::text,true);
 begin perform public.pistol_event_program('list',e); raise exception 'unexpected access';
 exception when others then assert sqlerrm='Ingen adgang'; end;
 perform set_config('request.jwt.claim.sub',manager_id::text,true);
 assert public.pistol_event_program('list',e)->'program'='null'::jsonb;
 config:=jsonb_build_object('end_day',day+1,'opens_at',null,'revision',null,'disciplines',jsonb_build_array(
 jsonb_build_object('id',d1,'label','Disciplin A','individual_fee',150,'slot_required',true,'team_label','Hold','team_size',2,'team_fee',200,
 'classes',jsonb_build_array(jsonb_build_object('category',6,'fee',100),jsonb_build_object('category',8,'fee',null))),
 jsonb_build_object('id',d2,'label','Disciplin B','individual_fee',180,'slot_required',true,
 'classes',jsonb_build_array(jsonb_build_object('category',8,'fee',null)))),
 'slots',jsonb_build_array(
 jsonb_build_object('id',s1,'label','Fælles','starts_at',(day+time '09:00') at time zone 'Europe/Copenhagen','ends_at',(day+time '11:00') at time zone 'Europe/Copenhagen','capacity',2,'disciplines',jsonb_build_array(d1,d2)),
 jsonb_build_object('id',s2,'label','Senere','starts_at',(day+time '11:00') at time zone 'Europe/Copenhagen','ends_at',(day+time '13:00') at time zone 'Europe/Copenhagen','capacity',3,'disciplines',jsonb_build_array(d1,d2)),
 jsonb_build_object('id',s3,'label','Kun A','starts_at',(day+time '10:00') at time zone 'Europe/Copenhagen','ends_at',(day+time '12:00') at time zone 'Europe/Copenhagen','capacity',3,'disciplines',jsonb_build_array(d1))));
 result:=public.pistol_event_program('save',e,config);
 assert jsonb_array_length(result->'disciplines')=2 and jsonb_array_length(result->'slots')=3;
 begin perform public.pistol_event_program('save',e,config); raise exception 'stale revision';
 exception when others then assert sqlerrm like 'Programmet er ændret%'; end;
 insert into pistol_events.program_shooters values(e,a,'a@example.invalid','A test','A'),(e,b,'b@example.invalid','B test','B'),(e,c,'c@example.invalid','C test','C');
 insert into pistol_events.program_starts values(e,r1,a,d1,6,s1,true),(e,r2,b,d2,8,s1,true);
 begin insert into pistol_events.program_starts values(e,r3,c,d1,8,s1,true); raise exception 'overbooked';
 exception when others then assert sqlerrm='Skydetiden er fuldt booket'; end;
 begin insert into pistol_events.program_starts values(e,r3,a,d2,8,s3,true); raise exception 'invalid discipline';
 exception when others then assert sqlerrm='Skydetiden er ikke tilgængelig for denne disciplin'; end;
 begin insert into pistol_events.program_starts values(e,r3,b,d1,8,s3,true); raise exception 'overlap';
 exception when others then assert sqlerrm='Skydetiderne overlapper for denne skytte'; end;
 insert into pistol_events.program_starts values(e,r3,a,d2,8,s2,true),(e,r4,c,d1,8,s2,true);
 assert (select count(*)=2 from pistol_events.program_starts where event=e and shooter=a);
 insert into pistol_events.program_teams values(e,t,d1,'Testhold','a@example.invalid');
 insert into pistol_events.program_team_members values(e,t,d1,r1);
 assert (select sum(amount)=610 from pistol_events.program_fee_items(e));
 insert into pistol_events.program_team_members values(e,t,d1,r4);
 assert (select sum(amount)=810 from pistol_events.program_fee_items(e));
 assert (select count(*)=1 from pistol_events.program_fee_items(e) where item_key like 'pt:%');
 begin insert into pistol_events.program_team_members values(e,t,d1,r3); raise exception 'team overfull';
 exception when others then assert sqlerrm='Holdet er fuldt eller ikke tilladt'; end;
 begin perform public.pistol_event_program('save',e,config||jsonb_build_object('revision',result->'program'->>'revision')); raise exception 'locked';
 exception when others then assert sqlerrm='Programmet er låst, når der er tilmeldinger'; end;
 assert (select count(*)=2 from pistol_events.program_starts where event=e and slot=s1);
 assert (select count(*)=0 from pistol_events.receipt_outbox where event=e);
end $$;
select 'OK' as checks;
rollback;
