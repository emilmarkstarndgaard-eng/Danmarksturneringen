begin;
do $$
declare e uuid; a uuid; d uuid:=gen_random_uuid(); m uuid:=gen_random_uuid(); sl uuid:=gen_random_uuid();
 p1 uuid:=gen_random_uuid(); p2 uuid:=gen_random_uuid(); p3 uuid:=gen_random_uuid();
 r1 uuid:=gen_random_uuid(); r2 uuid:=gen_random_uuid(); r3 uuid:=gen_random_uuid(); r4 uuid:=gen_random_uuid(); r5 uuid:=gen_random_uuid();
 t uuid:=gen_random_uuid(); h uuid; mh uuid; ph uuid; day date:=current_date+10; result jsonb; d2 uuid:=gen_random_uuid(); r6 uuid:=gen_random_uuid(); newslot uuid:=gen_random_uuid(); rev uuid; before_starts jsonb; before_alloc jsonb; payload jsonb;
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
 -- Extend a booked programme in place; old registrations/assignments remain byte-identical.
 select jsonb_agg(to_jsonb(s) order by id) into before_starts from pistol_events.program_starts s where event=e;
 select jsonb_agg(to_jsonb(s) order by start_id) into before_alloc from pistol_events.startlist_assignments s where event=e;
 result:=public.pistol_event_program('list',e);
 assert (result->>'append_only')::boolean;
 rev:=(result->'program'->>'revision')::uuid;
 payload:=jsonb_build_object('revision',rev,'end_day',day,'disciplines',jsonb_build_array(
 jsonb_build_object('id',d2,'label','Ny disciplin','individual_fee',175,'slot_required',false,'classes',jsonb_build_array(jsonb_build_object('category',6,'fee',null)))),
 'slots',jsonb_build_array(jsonb_build_object('id',newslot,'label','Ekstra skydetid','starts_at',(day+time '12:00') at time zone 'Europe/Copenhagen','ends_at',(day+time '13:00') at time zone 'Europe/Copenhagen','capacity',4,'disciplines',jsonb_build_array(d,d2))));
 result:=public.pistol_event_program('extend',e,payload);
 assert jsonb_array_length(result->'disciplines')=3 and jsonb_array_length(result->'slots')=1;
 assert (select jsonb_agg(to_jsonb(s) order by id)=before_starts from pistol_events.program_starts s where event=e);
 assert (select jsonb_agg(to_jsonb(s) order by start_id)=before_alloc from pistol_events.startlist_assignments s where event=e);
 begin perform public.pistol_event_program('extend',e,payload); raise exception 'stale revision accepted';
 exception when others then assert sqlerrm='Programmet er ændret. Genindlæs siden'; end;
 begin perform public.pistol_event_program('extend',e,payload||jsonb_build_object('revision',result->'program'->>'revision')); raise exception 'existing IDs accepted';
 exception when others then assert sqlerrm='Kontrollér programfelter og mulige dubletter'; end;
 -- Edit existing occupied heat mapping, without removing an allocated discipline.
 result:=public.pistol_startlists('set_disciplines',e,jsonb_build_object('heat',mh,'disciplines',jsonb_build_array(m,d2)));
 assert (select count(*)=2 from pistol_events.startlist_heat_disciplines where event=e and heat=mh);
 begin perform public.pistol_startlists('set_disciplines',e,jsonb_build_object('heat',mh,'disciplines',jsonb_build_array(d2))); raise exception 'allocated discipline removed';
 exception when others then assert sqlerrm='En disciplin med fordelte starter kan ikke fjernes'; end;
 assert (select jsonb_agg(to_jsonb(s) order by start_id)=before_alloc from pistol_events.startlist_assignments s where event=e);
 insert into pistol_events.program_starts(event,id,shooter,discipline,category,individual) values(e,r6,p3,d2,6,true);
 perform public.pistol_startlists('allocate',e);
 assert (select heat=mh from pistol_events.startlist_assignments where event=e and start_id=r6);
 result:=public.pistol_startlists('create',e,jsonb_build_object('label','Fælles ekstra','disciplines',jsonb_build_array(d,d2),'starts_at',day||'T12:00','ends_at',day||'T13:00','first_lane',1,'last_lane',4));
 assert exists(select from jsonb_array_elements(result->'heats') j where j->>'label'='Fælles ekstra' and jsonb_array_length(j->'disciplines')=2);
end $$;
rollback;
