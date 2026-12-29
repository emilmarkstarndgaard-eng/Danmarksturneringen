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
 values('Test startliste',day,'Test',day-1,100,100,6,5,true) returning id into e;
 insert into pistol_events.managers values(e,a);
 insert into pistol_events.programs(event,end_day) values(e,day);
 insert into pistol_events.program_disciplines(event,id,label,individual_fee,slot_required) values(e,d,'Individuel',100,false);
 insert into pistol_events.program_disciplines(event,id,label,individual_fee,slot_required,team_only,team_label,team_size,team_fee)
 values(e,m,'Mix',0,false,true,'Mixed',2,100);
 insert into pistol_events.program_classes(event,discipline,category) values(e,d,6),(e,m,103);
 insert into pistol_events.program_shooters(event,id,contact,person,club) values
 (e,p1,'fixture@example.com','Fiktiv A','A'),(e,p2,'fixture@example.com','Fiktiv B','A'),(e,p3,'fixture@example.com','Fiktiv C','C');
 insert into pistol_events.program_starts(event,id,shooter,discipline,category,individual) values
 (e,r1,p1,d,6,true),(e,r2,p2,d,6,true),(e,r3,p3,d,6,true),(e,r4,p1,m,103,false),(e,r5,p2,m,103,false);
 insert into pistol_events.program_teams(event,id,discipline,label,contact) values(e,t,m,'Fiktivt hold','fixture@example.com');
 insert into pistol_events.program_team_members(event,team,discipline,start_id) values(e,t,m,r4),(e,t,m,r5);
 perform set_config('request.jwt.claim.sub','',true);
 begin perform public.pistol_startlists('list',e); raise exception 'anonymous accepted'; exception when others then assert sqlerrm='Ingen adgang'; end;
 perform set_config('request.jwt.claim.sub',a::text,true);
 result:=public.pistol_startlists('create',e,jsonb_build_object('label','Individuel','discipline',d,'starts_at',day||'T09:00','ends_at',day||'T10:00','first_lane',1,'last_lane',6));
 h:=(result->'heats'->0->>'id')::uuid;
 result:=public.pistol_startlists('create',e,jsonb_build_object('label','Mix','discipline',m,'starts_at',day||'T10:00','ends_at',day||'T11:00','first_lane',1,'last_lane',6));
 mh:=(result->'heats'->1->>'id')::uuid;
 assert result->'lane_settings'->'reserve'='[6]'::jsonb;
 assert not has_table_privilege('authenticated','pistol_events.startlist_lane_configs','select');
 assert not has_function_privilege('authenticated','pistol_events.startlist_allocate(uuid)','execute');
 assert not has_function_privilege('authenticated','pistol_events.pistol_startlists(text,uuid,jsonb)','execute');
 perform public.pistol_startlists('set_lane_blocks',e,'{"defective":[4],"reserve":[5,6]}');
 result:=public.pistol_startlists('allocate',e);
 assert (select count(*)=5 from pistol_events.startlist_assignments where event=e);
 assert (select lane=2 from pistol_events.startlist_assignments where event=e and start_id=r3);
 assert (select abs(max(lane)-min(lane))=1 from pistol_events.startlist_assignments where event=e and heat=mh);
 assert not exists(select from pistol_events.startlist_assignments where event=e and lane>=4);
 begin perform public.pistol_startlists('assign',e,jsonb_build_object('start_id',r1,'heat',h,'lane',4)); raise exception 'blocked accepted';
 exception when others then assert sqlerrm like 'Banen er optaget%'; end;
 begin perform public.pistol_startlists('set_lane_blocks',e,'{"defective":[1,4],"reserve":[5,6]}'); raise exception 'release accepted';
 exception when others then assert sqlerrm like 'Der er starter%'; end;
 assert (select count(*)=5 from pistol_events.startlist_assignments where event=e);
 perform public.pistol_startlists('set_lane_blocks',e,'{"defective":[1,4],"reserve":[5,6],"release":true}');
 assert (select count(*)=0 from pistol_events.startlist_assignments where event=e and heat=mh);
 assert (select count(*)=2 from pistol_events.startlist_assignments where event=e and heat=h);
 perform public.pistol_startlists('set_lane_blocks',e,'{"defective":[4],"reserve":[5,6]}');
 perform public.pistol_startlists('assign',e,jsonb_build_object('start_id',r4,'heat',mh,'lane',2));
 assert (select abs(max(lane)-min(lane))=1 from pistol_events.startlist_assignments where event=e and heat=mh);
 perform public.pistol_startlists('reallocate',e,'{"confirm":true}');
 assert (select count(*)=5 from pistol_events.startlist_assignments where event=e);
 assert (select lane=2 from pistol_events.startlist_assignments where event=e and start_id=r3);
 perform public.pistol_startlists('unassign',e,jsonb_build_object('start_id',r4));
 assert (select count(*)=0 from pistol_events.startlist_assignments where event=e and heat=mh);
 assert not (result::text like '%fixture@example.com%');
end $$;
rollback;
