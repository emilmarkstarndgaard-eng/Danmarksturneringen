begin;
do $$
declare
 e uuid; a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); c uuid:=gen_random_uuid();
 manager_id uuid; users uuid[]; settings jsonb; rows1 jsonb; batch jsonb; result jsonb;
begin
 select account into manager_id from pistol_events.managers limit 1;
 select array_agg(id) into users from auth.users where email_confirmed_at is not null and id<>manager_id and not is_anonymous;
 assert cardinality(users)>=2;
 assert not has_table_privilege('anon','pistol_events.entries','select');
 assert not has_table_privilege('authenticated','pistol_events.entries','update');
 assert (select bool_and(relrowsecurity) from pg_class where relnamespace='pistol_events'::regnamespace and relkind='r');
 insert into pistol_events.events as t(title,day,venue,deadline,individual_fee,team_fee,lanes,active,published,opened)
 values('Test',current_date+4,'Test',current_date+1,100,100,53,50,true,true) returning id,to_jsonb(t) into e,settings;
 insert into pistol_events.managers values(e,manager_id);
 begin perform public.pistol_portal('read',e); raise exception 'anonymous'; exception when others then assert sqlerrm='Bekræft din mailadresse'; end;
 perform set_config('request.jwt.claim.sub',users[1]::text,true);
 rows1:=jsonb_build_array(jsonb_build_object('id',a,'partner',b,'person','Test A'),jsonb_build_object('id',b,'partner',a,'person','Test B'),jsonb_build_object('id',c,'person','Test C'));
 select jsonb_agg(x||'{"club":"Test","category":6,"individual":true,"mixed":true}'::jsonb) into rows1 from jsonb_array_elements(rows1) x;
 batch:=jsonb_build_object('event',settings,'rows',rows1,'previous','[]'::jsonb);
 result:=public.pistol_portal('save',e,batch);
 assert jsonb_array_length(result)=3;
 assert (select count(*)=1 and bool_and(kind='registration') from pistol_events.receipt_outbox where event=e);
 assert public.pistol_portal('save',e,jsonb_set(batch,'{previous}',result))=result;
 assert (select count(*)=1 from pistol_events.receipt_outbox where event=e);
 assert not has_table_privilege('anon','pistol_events.receipt_outbox','select');
 assert not has_table_privilege('authenticated','pistol_events.receipt_outbox','insert');
 set constraints all immediate;
 set constraints all deferred;
 batch:=jsonb_set(batch,'{previous}',result);
 begin perform public.pistol_portal('save',e,jsonb_set(batch,'{rows,2,person}','"test  A"')); raise exception 'duplicate'; exception when others then assert sqlerrm like '%dubletter%'; end;
 perform set_config('request.jwt.claim.sub',users[2]::text,true);
 assert public.pistol_portal('read',e)='[]'::jsonb;
 begin perform public.pistol_portal('save',e,jsonb_set(batch,'{previous}','[]')); raise exception 'stolen'; exception when others then assert sqlerrm='Ingen adgang'; end;
 begin perform public.pistol_portal('settings',e); raise exception 'settings'; exception when others then assert sqlerrm='Tilmelding lukket'; end;
 perform set_config('request.jwt.claim.sub',users[1]::text,true);
 update pistol_events.events set deadline=current_date-1 where id=e;
 begin perform public.pistol_portal('save',e,batch); raise exception 'expired'; exception when others then assert sqlerrm='Tilmelding lukket'; end;
 perform set_config('request.jwt.claim.sub',manager_id::text,true);
 assert public.pistol_portal('read',e)=result;
 select to_jsonb(t) into settings from pistol_events.events t where id=e;
 perform public.pistol_portal('settings',e,jsonb_build_object('previous',settings,'next','{"opened":false}'::jsonb));
 select to_jsonb(t) into settings from pistol_events.events t where id=e;
 -- Administrator adds a fourth participant, paired across contacts.
 rows1:=result||jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'person','Test D','club','Test',
 'category',9,'mixed',true,'individual',false,'contact',(select lower(email) from auth.users u where u.id=users[2]),'partner',c));
 select jsonb_agg(case when x->>'id'=c::text then x||jsonb_build_object('partner',rows1->3->>'id') else x end)
 into rows1 from jsonb_array_elements(rows1) x;
 result:=public.pistol_portal('save',e,jsonb_build_object('event',settings,'previous',result,'rows',rows1));
 assert jsonb_array_length(result)=4;
 update pistol_events.events set opened=true,deadline=current_date+1 where id=e;
 select to_jsonb(t) into settings from pistol_events.events t where id=e;
 perform set_config('request.jwt.claim.sub',users[2]::text,true);
 result:=public.pistol_portal('read',e);
 assert jsonb_array_length(result)=1;
 rows1:=jsonb_set(result,'{0,person}','"Test D2"');
 result:=public.pistol_portal('save',e,jsonb_build_object('event',settings,'previous',result,'rows',rows1));
 assert result->0->>'person'='Test D2';
 assert (select count(*)=2 from pistol_events.receipt_outbox where event=e and kind='registration');
 -- A partner's name change notifies both contacts without exposing their email.
 assert (select count(*)=5 from pistol_events.receipt_outbox where event=e);
 assert not exists(select from pistol_events.receipt_outbox where event=e and snapshot::text like '%@%');
 assert public.pistol_portal('save',e,jsonb_build_object('event',settings,'previous',result,'rows','[]'::jsonb)) is null;
 assert (select count(*)=7 and count(*) filter(where kind='cancellation')=1 from pistol_events.receipt_outbox where event=e);
 -- Unpublished draft saves never queue messages.
 update pistol_events.events set published=false where id=e;
 select to_jsonb(t) into settings from pistol_events.events t where id=e;
 perform set_config('request.jwt.claim.sub',manager_id::text,true);
 result:=public.pistol_portal('read',e);
 perform public.pistol_portal('save',e,jsonb_build_object('event',settings,'previous',result,'rows',jsonb_set(result,'{0,person}','"Draft edit"')));
 assert (select count(*)=7 from pistol_events.receipt_outbox where event=e);
 assert (select partner is null and mixed from pistol_events.entries where event=e and id=c);
 set constraints all immediate;
end $$;
select 'OK' as checks;
rollback;
