begin;
do $$
declare e uuid; a uuid:=gen_random_uuid(); settings jsonb; public_event jsonb; manager_id uuid; result jsonb;
begin
 select account into manager_id from pistol_events.managers limit 1;
 insert into pistol_events.events as t(title,day,venue,deadline,individual_fee,team_fee,lanes,active,published,opened,description)
 values('Test info',current_date+2,'Test',current_date+1,100,100,3,2,true,true,'Praktisk information') returning id,to_jsonb(t) into e,settings;
 insert into pistol_events.managers values(e,manager_id);
 result:=public.pistol_portal('list');
 select x into public_event from jsonb_array_elements(result->'events') x where x->>'id'=e::text;
 assert public_event->>'description'='Praktisk information';
 assert not (public_event ? 'lanes') and not (public_event ? 'active');
 assert not ((result->'classes'->0) ? 'shots');
 assert not ((result->'classes'->0) ? 'minutes');
 public_event:=public_event-'manager'-'accepting';
 result:=public.pistol_register(e,jsonb_build_object('event',public_event,'email','info-test@example.invalid','rows',jsonb_build_array(
 jsonb_build_object('id',a,'person','Test skytte','club','Test','category',6,'individual',true,'mixed',false))));
 assert jsonb_array_length(result)=1;
 perform set_config('request.jwt.claim.sub',manager_id::text,true);
 select x into public_event from jsonb_array_elements(public.pistol_portal('list')->'events') x where x->>'id'=e::text;
 assert public_event->>'lanes'='3' and public_event->>'active'='2';
 perform public.pistol_portal('settings',e,jsonb_build_object('previous',settings,'next',jsonb_build_object('description','Ny arrangørtekst')));
 assert (select description from pistol_events.events where id=e)='Ny arrangørtekst';
end $$;
select 'OK' as checks;
rollback;
