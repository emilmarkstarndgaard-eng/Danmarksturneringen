begin;
do $$
declare e uuid; owner_id uuid; other_id uuid; owner_mail text; other_mail text;
 day date:=(clock_timestamp() at time zone 'Europe/Copenhagen')::date+5;
 d1 uuid:=gen_random_uuid();d2 uuid:=gen_random_uuid();s1 uuid:=gen_random_uuid();s2 uuid:=gen_random_uuid();
 a uuid:=gen_random_uuid();b uuid:=gen_random_uuid();r1 uuid:=gen_random_uuid();r2 uuid:=gen_random_uuid();r3 uuid:=gen_random_uuid();t uuid:=gen_random_uuid();
 c uuid:=gen_random_uuid(); r4 uuid:=gen_random_uuid(); rev uuid; reg jsonb; body jsonb; result jsonb; prev jsonb; conf jsonb;
begin
 select id,lower(email) into owner_id,owner_mail from auth.users where email_confirmed_at is not null and not is_anonymous and email like '%@%.%' limit 1;
 select id,lower(email) into other_id,other_mail from auth.users where id<>owner_id and email_confirmed_at is not null and not is_anonymous and email like '%@%.%' limit 1;
 assert owner_id is not null and other_id is not null;
 assert not has_function_privilege('anon','pistol_events.program_booking(text,uuid,jsonb)','execute');
 assert not has_function_privilege('authenticated','pistol_events.program_booking(text,uuid,jsonb)','execute');
 insert into pistol_events.events(title,day,venue,deadline,individual_fee,team_fee,lanes,active,published,opened)
 values('Test – booking',day,'Test',day-1,100,100,5,5,true,true) returning id into e;
 insert into pistol_events.managers values(e,owner_id);
 perform set_config('request.jwt.claim.sub',owner_id::text,true);
 conf:=jsonb_build_object('end_day',day,'opens_at',null,'revision',null,'disciplines',jsonb_build_array(
 jsonb_build_object('id',d1,'label','A','individual_fee',150,'slot_required',true,'team_label','Hold','team_size',2,'team_fee',200,
 'classes',jsonb_build_array(jsonb_build_object('category',6,'fee',100))),
 jsonb_build_object('id',d2,'label','B','individual_fee',180,'slot_required',true,'classes',jsonb_build_array(jsonb_build_object('category',8,'fee',null)))),
 'slots',jsonb_build_array(
 jsonb_build_object('id',s1,'label','Fælles','starts_at',(day+time '09:00') at time zone 'Europe/Copenhagen','ends_at',(day+time '11:00') at time zone 'Europe/Copenhagen','capacity',2,'disciplines',jsonb_build_array(d1,d2)),
 jsonb_build_object('id',s2,'label','Senere','starts_at',(day+time '11:00') at time zone 'Europe/Copenhagen','ends_at',(day+time '13:00') at time zone 'Europe/Copenhagen','capacity',2,'disciplines',jsonb_build_array(d1,d2))));
 rev:=(public.pistol_event_program('save',e,conf)->'program'->>'revision')::uuid;
 reg:=jsonb_build_object('shooters',jsonb_build_array(jsonb_build_object('id',a,'person','Fiktiv A','club','A'),jsonb_build_object('id',b,'person','Fiktiv B','club','B')),
 'starts',jsonb_build_array(jsonb_build_object('id',r1,'shooter',a,'discipline',d1,'category',6,'slot',s1,'individual',true),
 jsonb_build_object('id',r2,'shooter',a,'discipline',d2,'category',8,'slot',s2,'individual',true),
 jsonb_build_object('id',r3,'shooter',b,'discipline',d1,'category',6,'slot',s1,'individual',true)),
 'teams',jsonb_build_array(jsonb_build_object('id',t,'discipline',d1,'label','Testhold','members',jsonb_build_array(r1,r3))));
 body:=jsonb_build_object('email',owner_mail,'revision',rev,'registration',reg);
 perform set_config('request.jwt.claim.sub','',true);
 result:=pistol_events.program_booking('register',e,body);
 assert (result->'fees'->>'total')::int=580;
 assert jsonb_array_length(result->'registration'->'starts')=3;
 prev:=result->'registration';
 assert not (pistol_events.program_booking('catalog',e)::text like '%Fiktiv%');
 begin perform pistol_events.program_booking('register',e,body); raise exception 'duplicate accepted';
 exception when others then assert sqlerrm like 'Tilmelding kunne ikke gemmes%'; end;
 begin perform pistol_events.program_booking('read',e); raise exception 'anonymous read';
 exception when others then assert sqlerrm='Bekræft din mailadresse'; end;
 perform set_config('request.jwt.claim.sub',other_id::text,true);
 assert jsonb_array_length(pistol_events.program_booking('read',e)->'registration'->'shooters')=0;
 begin perform pistol_events.program_booking('save',e,body||jsonb_build_object('previous',prev)); raise exception 'foreign save';
 exception when others then assert sqlerrm like 'Tilmeldingen er ændret%'; end;
 begin perform pistol_events.program_booking('register',e,body||jsonb_build_object('email',other_mail,'registration',jsonb_build_object(
 'shooters',jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'person','Fiktiv C','club','C')),
 'starts',jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'shooter',a,'discipline',d2,'category',8,'slot',s1,'individual',true)), 'teams','[]'::jsonb)));
 raise exception 'foreign shooter accepted';
 exception when others then assert sqlerrm='Kontrollér skytter og starter'; end;
 -- A valid separate contact cannot reserve a full shared slot.
 begin perform pistol_events.program_booking('register',e,jsonb_build_object('email',other_mail,'revision',rev,'registration',jsonb_build_object(
 'shooters',jsonb_build_array(jsonb_build_object('id',c,'person','Fiktiv C','club','C')),
 'starts',jsonb_build_array(jsonb_build_object('id',r4,'shooter',c,'discipline',d2,'category',8,'slot',s1,'individual',true)),
 'teams','[]'::jsonb)));
 raise exception 'full slot accepted';
 exception when others then assert sqlerrm='Skydetiden er fuldt booket'; end;
 perform set_config('request.jwt.claim.sub',owner_id::text,true);
 assert pistol_events.program_booking('read',e)->'registration'=prev;
 -- Moving A's second start into the already overlapping/full time must roll back all changes.
 begin perform pistol_events.program_booking('save',e,body||jsonb_build_object('previous',prev,'registration',jsonb_set(reg,'{starts,1,slot}',to_jsonb(s1))));
 raise exception 'overlap accepted';
 exception when others then assert sqlerrm in ('Skydetiderne overlapper for denne skytte','Skydetiden er fuldt booket'); end;
 assert pistol_events.program_booking('read',e)->'registration'=prev;
 -- A legitimate move preserves stable identifiers and fees and frees one seat.
 reg:=jsonb_set(reg,'{starts,2,slot}',to_jsonb(s2));
 result:=pistol_events.program_booking('save',e,body||jsonb_build_object('previous',prev,'registration',reg));
 assert (result->'fees'->>'total')::int=580;
 assert (select count(*)=1 from pistol_events.program_starts where event=e and slot=s1);
 begin perform pistol_events.program_booking('save',e,body||jsonb_build_object('previous',prev)); raise exception 'stale edit accepted';
 exception when others then assert sqlerrm like 'Tilmeldingen er ændret%'; end;
 prev:=result->'registration';
 -- Full cancellation frees capacity and removes fees, but the original guest guard stays.
 result:=pistol_events.program_booking('save',e,body||jsonb_build_object('previous',prev,'registration',jsonb_build_object('shooters','[]'::jsonb,'starts','[]'::jsonb,'teams','[]'::jsonb)));
 assert (result->'fees'->>'total')::int=0;
 assert not exists(select from pistol_events.program_starts where event=e);
 assert not exists(select from pistol_events.receipt_outbox where event=e);
 assert exists(select from pistol_events.guest_registrations where event=e);
 update pistol_events.events set opened=false where id=e;
 begin perform pistol_events.program_booking('save',e,body||jsonb_build_object('previous',result->'registration')); raise exception 'closed accepted';
 exception when others then assert sqlerrm='Tilmelding lukket'; end;
end $$;
select 'OK' as checks;
rollback;
