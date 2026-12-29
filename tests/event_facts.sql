begin;
do $$
declare e uuid; a uuid:=gen_random_uuid(); settings jsonb; public_event jsonb; manager_id uuid; outsider uuid; result jsonb;
begin
 select account into manager_id from pistol_events.managers limit 1;
 select id into outsider from auth.users where id<>manager_id and email_confirmed_at is not null and not is_anonymous limit 1;
 assert manager_id is not null and outsider is not null;
 insert into pistol_events.events as t(title,day,venue,deadline,individual_fee,team_fee,lanes,active,published,opened)
 values('Test facts',current_date+2,'Test',current_date+1,100,100,3,2,true,true) returning id,to_jsonb(t) into e,settings;
 insert into pistol_events.managers values(e,manager_id);
 assert settings->>'mixed_description'='Hold kan kombineres på tværs af foreninger og aldersklasser.';
 perform set_config('request.jwt.claim.sub',outsider::text,true);
 begin perform public.pistol_portal('settings',e,jsonb_build_object('previous',settings,'next',jsonb_build_object('payment','Uautoriseret','event_responsible','Uautoriseret','event_judges','Uautoriseret')));
 raise exception 'unauthorized write'; exception when others then assert sqlerrm='Tilmelding lukket'; end;
 perform set_config('request.jwt.claim.sub',manager_id::text,true);
 perform public.pistol_portal('settings',e,jsonb_build_object('previous',settings,'next',jsonb_build_object('payment','MobilePay på dagen','marking','Elektronisk','mixed_shots',0,'mixed_description','Fælles holdklasse','event_responsible',' Testansvarlig ','event_judges',' Testdommer ')));
 assert (select payment='MobilePay på dagen' and marking='Elektronisk' and mixed_shots=0 and mixed_description='Fælles holdklasse' and event_responsible='Testansvarlig' and event_judges='Testdommer' from pistol_events.events where id=e);
 begin perform public.pistol_portal('settings',e,jsonb_build_object('previous',settings,'next',jsonb_build_object('payment','Forældet')));
 raise exception 'stale accepted'; exception when others then assert sqlerrm='Genindlæs opsætningen'; end;
 select to_jsonb(t) into settings from pistol_events.events t where id=e;
 begin perform public.pistol_portal('settings',e,jsonb_build_object('previous',settings,'next',jsonb_build_object('mixed_shots',-1)));
 raise exception 'negative accepted'; exception when others then assert sqlerrm='Kontrollér felter og mulige dubletter'; end;
 perform set_config('request.jwt.claim.sub','',true);
 select x into public_event from jsonb_array_elements(public.pistol_portal('list')->'events') x where x->>'id'=e::text;
 assert public_event->>'payment'='MobilePay på dagen' and public_event->>'marking'='Elektronisk';
 assert public_event->>'mixed_description'='Fælles holdklasse';
 assert public_event->>'event_responsible'='Testansvarlig' and public_event->>'event_judges'='Testdommer';
 assert not has_table_privilege('anon','pistol_events.events','update');
 assert not (public_event?'active') and not (public_event?'lanes');
 result:=public.pistol_register(e,jsonb_build_object('event',public_event-'manager'-'accepting','email','facts-test@example.invalid','rows',jsonb_build_array(
 jsonb_build_object('id',a,'person','Fiktiv skytte','club','Test','category',6,'individual',true,'mixed',false))));
 assert jsonb_array_length(result)=1;
 assert (select snapshot->>'payment'='MobilePay på dagen' from pistol_events.receipt_outbox where event=e);
end $$;
select 'OK' as checks;
rollback;
