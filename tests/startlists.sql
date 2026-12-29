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
 perform set_config('request.jwt.claim.sub','',true);
 begin perform public.pistol_startlists('list',e); raise exception 'anonymous accepted'; exception when others then assert sqlerrm='Ingen adgang'; end;
 perform set_config('request.jwt.claim.sub',a::text,true);
 result:=public.pistol_startlists('create',e,jsonb_build_object('label','Individuel','discipline',d,'starts_at',day||'T09:00','ends_at',day||'T10:00','first_lane',1,'last_lane',4));
 h:=(result->'heats'->0->>'id')::uuid;
 result:=public.pistol_startlists('create',e,jsonb_build_object('label','Mix','discipline',m,'starts_at',day||'T10:00','ends_at',day||'T11:00','first_lane',1,'last_lane',4));
 mh:=(result->'heats'->1->>'id')::uuid;
 perform public.pistol_startlists('assign',e,jsonb_build_object('start_id',r1,'heat',h,'lane',3));
 begin perform public.pistol_startlists('assign',e,jsonb_build_object('start_id',r2,'heat',h,'lane',3)); raise exception 'collision accepted';
 exception when others then assert sqlerrm like 'Banen er optaget%'; end;
 result:=public.pistol_startlists('allocate',e);
 assert (select count(*)=5 from pistol_events.startlist_assignments where event=e);
 assert (select lane=3 from pistol_events.startlist_assignments where event=e and start_id=r1);
 assert (select count(*)=2 from pistol_events.startlist_assignments where event=e and heat=mh);
 begin delete from pistol_events.program_starts where event=e and id=r1; raise exception 'assigned start deleted';
 exception when others then assert sqlerrm like 'Starter er fordelt%'; end;
 perform public.pistol_startlists('unassign',e,jsonb_build_object('start_id',r1));
 perform public.pistol_startlists('assign',e,jsonb_build_object('start_id',r1,'heat',h,'lane',4));
 assert (select lane=4 from pistol_events.startlist_assignments where event=e and start_id=r1);
 assert not (result::text like '%fixture@example.com%');
end $$;
rollback;
