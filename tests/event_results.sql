begin;
do $$
declare e uuid; a uuid; d uuid:=gen_random_uuid(); m uuid:=gen_random_uuid(); sl uuid:=gen_random_uuid();
 p1 uuid:=gen_random_uuid(); p2 uuid:=gen_random_uuid(); p3 uuid:=gen_random_uuid();
 r1 uuid:=gen_random_uuid(); r2 uuid:=gen_random_uuid(); r3 uuid:=gen_random_uuid(); r4 uuid:=gen_random_uuid(); r5 uuid:=gen_random_uuid();
 t uuid:=gen_random_uuid(); h uuid; mh uuid; ph uuid; day date:=current_date+10; result jsonb;
begin
 select account into a from pistol_events.managers limit 1;
 assert a is not null;
 assert not has_function_privilege('anon','public.pistol_startlists(text,uuid,jsonb)','execute');
 assert not has_table_privilege('authenticated','pistol_events.startlist_assignments','select');
 insert into pistol_events.events(title,day,venue,deadline,individual_fee,team_fee,lanes,active,program_mode)
 values('Test startliste',day,'Test',day-1,100,100,5,4,true) returning id into e;
 insert into pistol_events.managers values(e,a);
 insert into pistol_events.programs(event,end_day) values(e,day);
 insert into pistol_events.program_disciplines(event,id,label,individual_fee,slot_required) values(e,d,'Individuel',100,false);
 insert into pistol_events.program_disciplines(event,id,label,individual_fee,slot_required,team_only,team_label,team_size,team_fee)
 values(e,m,'Mix',0,false,true,'Mixed',2,100);
 insert into pistol_events.program_classes(event,discipline,category) values(e,d,6),(e,m,103);
 insert into pistol_events.program_shooters(event,id,contact,person,club) values
 (e,p1,'fixture@example.com','Fiktiv A','A'),(e,p2,'fixture@example.com','Fiktiv B','B'),(e,p3,'fixture@example.com','Fiktiv C','C');
 insert into pistol_events.program_starts(event,id,shooter,discipline,category,individual) values
 (e,r1,p1,d,6,true),(e,r2,p2,d,6,true),(e,r3,p3,d,6,true),(e,r4,p1,m,103,false),(e,r5,p2,m,103,false);
 insert into pistol_events.program_teams(event,id,discipline,label,contact) values(e,t,m,'Fiktivt hold','fixture@example.com');
 insert into pistol_events.program_team_members(event,team,discipline,start_id) values(e,t,m,r4),(e,t,m,r5);
 assert not has_table_privilege('authenticated','pistol_events.event_results','select');
 assert not has_function_privilege('anon','public.pistol_event_results(text,uuid,jsonb)','execute');
 perform set_config('request.jwt.claim.sub','',true);
 begin perform public.pistol_event_results('list',e); raise exception 'anonymous accepted'; exception when others then assert sqlerrm='Ingen adgang'; end;
 perform set_config('request.jwt.claim.sub',a::text,true);
 result:=public.pistol_event_results('list',e);
 assert jsonb_array_length(result->'starts')=5;
 assert not (result::text like '%fixture@example.com%');
 result:=public.pistol_event_results('save',e,jsonb_build_object('start_id',r1,'revision',null,'status','ok','score_mode','integer','shots',60,'series',jsonb_build_array(90,91,92,93,94,95),'total',555,'inner_tens',30));
 assert (select total=555 and inner_tens=30 from pistol_events.event_results where event=e and start_id=r1);
 begin perform public.pistol_event_results('save',e,jsonb_build_object('start_id',r1,'revision',null,'status','dns')); raise exception 'stale accepted';
 exception when others then assert sqlerrm like 'Resultatet er ændret%'; end;
 begin perform public.pistol_event_results('save',e,jsonb_build_object('start_id',r2,'revision',null,'status','ok','score_mode','integer','shots',60,'series','[]'::jsonb,'total',601)); raise exception 'invalid accepted';
 exception when others then assert sqlerrm like 'Totalen passer%'; end;
 begin perform public.pistol_event_results('save',e,jsonb_build_object('start_id',r2,'revision',null,'status','ok','score_mode','decimal','shots',60,'series','[]'::jsonb,'total',600)); raise exception 'mixed formats accepted';
 exception when others then assert sqlerrm like 'Brug samme pointformat%'; end;
 perform public.pistol_event_results('save',e,jsonb_build_object('start_id',r2,'revision',null,'status','dns'));
 assert (select status='dns' and total is null from pistol_events.event_results where event=e and start_id=r2);
 perform public.pistol_event_results('save',e,jsonb_build_object('start_id',r4,'revision',null,'status','ok','score_mode','decimal','shots',30,'series',jsonb_build_array(98.1,101.2,99.3),'total',298.6,'inner_tens',0));
 assert (select total=298.6 and inner_tens=0 from pistol_events.event_results where event=e and start_id=r4);
 begin
  delete from pistol_events.program_starts where event=e and id=r1;
  raise exception 'scored start removed';
 exception when others then assert sqlerrm like 'Starten har et registreret resultat%'; end;
 perform public.pistol_event_results('save',e,jsonb_build_object('start_id',r1,'revision',(select revision from pistol_events.event_results where event=e and start_id=r1),'status','pending'));
 assert (select status='pending' and total is null and cardinality(series)=0 from pistol_events.event_results where event=e and start_id=r1);
end $$;
rollback;
