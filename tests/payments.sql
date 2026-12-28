begin;
do $$
declare e uuid; a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid(); manager_id uuid; outsider uuid;
 result jsonb; k text; pid uuid;
begin
 select account into manager_id from pistol_events.managers limit 1;
 select id into outsider from auth.users where id<>manager_id and email_confirmed_at is not null and not is_anonymous limit 1;
 assert manager_id is not null and outsider is not null;
 assert not has_table_privilege('authenticated','pistol_events.payments','select');
 assert not has_table_privilege('authenticated','pistol_events.payments','insert');
 assert not has_function_privilege('anon','public.pistol_payments(text,uuid,jsonb)','execute');
 insert into pistol_events.events(title,day,venue,deadline,individual_fee,team_fee,lanes,active)
 values('Test betaling',current_date,'Test',current_date,100,100,2,2) returning id into e;
 insert into pistol_events.managers values(e,manager_id);
 insert into pistol_events.entries(event,id,contact,person,club,category,individual,mixed,partner)
 values(e,a,'a@example.invalid','A test','A',6,true,true,b),(e,b,'b@example.invalid','B test','B',7,false,true,a);
 perform set_config('request.jwt.claim.sub',outsider::text,true);
 begin perform public.pistol_payments('list',e); raise exception 'unexpected access';
 exception when others then assert sqlerrm='Ingen adgang'; end;
 perform set_config('request.jwt.claim.sub',manager_id::text,true);
 result:=public.pistol_payments('list',e);
 assert jsonb_array_length(result)=2;
 select x->>'item_key' into k from jsonb_array_elements(result) x where x->>'item_key' like 'm:%';
 begin perform public.pistol_payments('record',e,jsonb_build_object('item_key',k,'amount',90,'method','cash')); raise exception 'wrong fee';
 exception when others then assert sqlerrm like 'Gebyr eller tilmelding er ændret%'; end;
 result:=public.pistol_payments('record',e,jsonb_build_object('item_key',k,'amount',100,'method','mobilepay'));
 select (x->>'payment_id')::uuid into pid from jsonb_array_elements(result) x where x->>'item_key'=k and x->>'paid'='100';
 assert pid is not null;
 begin perform public.pistol_payments('record',e,jsonb_build_object('item_key',k,'amount',100,'method','cash')); raise exception 'duplicate';
 exception when others then assert sqlerrm like 'Betaling er allerede registreret%'; end;
 update pistol_events.events set team_fee=120 where id=e;
 assert exists(select from jsonb_array_elements(public.pistol_payments('list',e)) x where x->>'item_key'=k and x->>'due'='120' and x->>'paid'='100');
 update pistol_events.entries set partner=null where event=e;
 assert exists(select from jsonb_array_elements(public.pistol_payments('list',e)) x where x->>'item_key'=k and x->'due'='null'::jsonb and x->>'paid'='100');
 result:=public.pistol_payments('void',e,jsonb_build_object('id',pid));
 assert jsonb_array_length(result)=1;
 assert exists(select from pistol_events.payments where id=pid and voided_at is not null and voided_by=manager_id);
 assert not exists(select from pistol_events.receipt_outbox where event=e);
end $$;
select 'OK' as checks;
rollback;
