begin;
do $$
declare e uuid; manager_id uuid; d uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid();
 r1 uuid:=gen_random_uuid(); r2 uuid:=gen_random_uuid(); t uuid:=gen_random_uuid(); day date:=current_date+10;
 conf jsonb; result jsonb; revision uuid;
begin
 select account into manager_id from pistol_events.managers limit 1;
 assert manager_id is not null;
 assert not has_table_privilege('anon','pistol_events.program_class_catalog','select');
 assert not exists(select from pistol_events.classes where id in (101,102,103));
 insert into pistol_events.events(title,day,venue,deadline,individual_fee,team_fee,lanes,active)
 values('Test Mixed team',day,'Test',day-1,100,100,4,4) returning id into e;
 insert into pistol_events.managers values(e,manager_id);
 perform set_config('request.jwt.claim.sub',manager_id::text,true);
 conf:=jsonb_build_object('end_day',day,'opens_at',null,'revision',null,'slots','[]'::jsonb,
 'disciplines',jsonb_build_array(jsonb_build_object('id',d,'label','10 m luftpistol – Mixed team',
 'team_only',true,'individual_fee',0,'slot_required',false,'team_label','Mixed team','team_size',2,'team_fee',100,
 'classes',jsonb_build_array(jsonb_build_object('category',103,'fee',null)))));
 result:=public.pistol_event_program('save',e,conf);
 assert (result->'disciplines'->0->>'team_only')::boolean;
 assert (result->'disciplines'->0->'classes'->0->>'category')::int=103;
 assert exists(select from jsonb_array_elements(result->'class_catalog') c where (c->>'id')::int=103 and c->>'label'='Junior og senior');
 assert exists(select from jsonb_array_elements(pistol_events.program_booking('catalog',e)->'classes') c where (c->>'id')::int=103);
 revision:=(result->'program'->>'revision')::uuid;
 conf:=conf||jsonb_build_object('revision',revision);
 begin perform public.pistol_event_program('save',e,jsonb_set(conf,'{disciplines,0,classes}',jsonb_build_array(jsonb_build_object('category',8,'fee',null))));
 raise exception 'ordinary class accepted'; exception when others then assert sqlerrm like 'Vælg fælles Mixed team%'; end;
 begin perform public.pistol_event_program('save',e,jsonb_set(conf,'{disciplines,0,individual_fee}','100'));
 raise exception 'individual fee accepted'; exception when others then assert sqlerrm='Kontrollér programfelter og mulige dubletter'; end;
 -- Separate junior/senior categories can coexist in the same discipline.
 conf:=jsonb_set(conf,'{disciplines,0,classes}',jsonb_build_array(jsonb_build_object('category',101,'fee',null),jsonb_build_object('category',102,'fee',null)));
 result:=public.pistol_event_program('save',e,conf);
 assert jsonb_array_length(result->'disciplines'->0->'classes')=2;
 insert into pistol_events.program_shooters values(e,a,'a@example.invalid','Fiktiv A','A'),(e,b,'a@example.invalid','Fiktiv B','B');
 begin insert into pistol_events.program_starts values(e,r1,a,d,101,null,true);
 raise exception 'individual start accepted'; exception when others then assert sqlerrm='Mixed team er kun en holdkonkurrence'; end;
 insert into pistol_events.program_starts values(e,r1,a,d,101,null,false),(e,r2,b,d,102,null,false);
 insert into pistol_events.program_teams values(e,t,d,'Fiktivt hold','a@example.invalid');
 insert into pistol_events.program_team_members values(e,t,d,r1);
 begin insert into pistol_events.program_team_members values(e,t,d,r2); raise exception 'different categories accepted';
 exception when others then assert sqlerrm='Mixed team skal have én fælles holdklasse'; end;
 update pistol_events.program_starts set category=101 where event=e and id=r2;
 insert into pistol_events.program_team_members values(e,t,d,r2);
 assert (select count(*)=1 and sum(amount)=100 from pistol_events.program_fee_items(e));
 assert jsonb_array_length(public.pistol_payments('list',e))=1;
 assert public.pistol_payments('list',e)->0->>'item_key'='pt:'||t::text;
 assert (public.pistol_payments('list',e)->0->>'due')::int=100;
 assert (pistol_events.program_receipt_snapshot(e,'a@example.invalid')->'fees'->>'total')::int=100;
 assert jsonb_array_length(pistol_events.program_receipt_snapshot(e,'a@example.invalid')->'teams')=1;
 begin update pistol_events.program_starts set category=102 where event=e and id=r2; raise exception 'different categories accepted';
 exception when others then assert sqlerrm='Mixed team skal have én fælles holdklasse'; end;
 assert not exists(select from pistol_events.receipt_outbox where event=e);
end $$;
select 'OK' as checks;
rollback;
