begin;
do $$
declare e uuid; a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); settings jsonb; batch jsonb; saved jsonb; edit_user uuid; edit_mail text;
begin
 insert into pistol_events.events as t(title,day,venue,deadline,individual_fee,team_fee,lanes,active,published,opened)
 values('Test guest',current_date+2,'Test',current_date+1,100,100,2,2,true,true) returning id,to_jsonb(t) into e,settings;
 assert not has_table_privilege('anon','pistol_events.entries','select');
 assert not has_table_privilege('anon','pistol_events.guest_registrations','select');
 select id,lower(email) into edit_user,edit_mail from auth.users where email_confirmed_at is not null and not is_anonymous limit 1;
 assert edit_user is not null;
 batch:=jsonb_build_object('event',settings,'email',edit_mail,'rows',
 jsonb_build_array(jsonb_build_object('id',a,'person','Test A','club','Test','category',6,'individual',true,'mixed',true,'partner',b),
 jsonb_build_object('id',b,'person','Test B','club','Test','category',7,'individual',false,'mixed',true,'partner',a)));
 begin perform public.pistol_register(e,jsonb_set(batch,'{rows,0,partner}',to_jsonb(gen_random_uuid()))); raise exception 'invalid partner';
 exception when others then assert sqlerrm='Kontrollér skytter og makkere'; end;
 saved:=public.pistol_register(e,batch);
 assert jsonb_array_length(saved)=2;
 assert (select count(*)=1 and bool_and(kind='registration') from pistol_events.receipt_outbox where event=e);
 assert (select count(*)=1 from pistol_events.guest_registrations where event=e);
 begin perform public.pistol_register(e,batch); raise exception 'repeat';
 exception when others then assert sqlerrm like 'Tilmelding kunne ikke gemmes%'; end;
 begin perform public.pistol_portal('read',e); raise exception 'read';
 exception when others then assert sqlerrm='Bekræft din mailadresse'; end;
 perform set_config('request.jwt.claim.sub',edit_user::text,true);
 assert public.pistol_portal('read',e)=saved;
 saved:=public.pistol_portal('save',e,jsonb_build_object('event',settings,'previous',saved,'rows',jsonb_set(saved,'{0,person}','"Verified change"')));
 assert saved->0->>'person'='Verified change' or saved->1->>'person'='Verified change';
 assert (select count(*)=2 from pistol_events.receipt_outbox where event=e);
 update pistol_events.events set opened=false where id=e;
 begin perform public.pistol_register(e,batch); raise exception 'closed';
 exception when others then assert sqlerrm='Tilmelding lukket'; end;
 assert (select count(*)=2 from pistol_events.entries where event=e);
 assert (select count(*)=2 from pistol_events.receipt_outbox where event=e);
end $$;
select 'OK' as checks;
rollback;
