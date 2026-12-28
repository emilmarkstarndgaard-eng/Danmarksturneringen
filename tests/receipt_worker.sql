begin;
do $$
declare e uuid; a uuid; b uuid; job jsonb; token text:=repeat('a',64);
begin
 assert not has_table_privilege('anon','pistol_events.receipt_worker','select');
 assert not has_table_privilege('anon','pistol_events.receipt_outbox','select');
 begin perform public.pistol_receipt_worker(token,'claim'); raise exception 'unexpected access';
 exception when insufficient_privilege then null; end;
 insert into pistol_events.receipt_worker(token_hash,enabled) values(sha256(convert_to(token,'UTF8')),true);
 begin perform public.pistol_receipt_worker(repeat('b',64),'claim'); raise exception 'unexpected access';
 exception when insufficient_privilege then null; end;
 insert into pistol_events.events(title,day,venue,deadline,individual_fee,team_fee,lanes,active)
 values('Test worker',current_date,'Test',current_date,100,100,1,1) returning id into e;
 insert into pistol_events.receipt_outbox(event,recipient,kind,snapshot) values(e,'worker@example.invalid','registration','{}') returning id into a;
 insert into pistol_events.receipt_outbox(event,recipient,kind,snapshot,created_at) values(e,'worker@example.invalid','change','{}',clock_timestamp()+interval '1 second') returning id into b;
 job:=public.pistol_receipt_worker(token,'claim');
 assert (job->>'id')::uuid=a;
 assert public.pistol_receipt_worker(token,'claim') is null;
 assert public.pistol_receipt_worker(token,'sent',a,gen_random_uuid())='false'::jsonb;
 assert public.pistol_receipt_worker(token,'retry',a,(job->>'lease')::uuid)='true'::jsonb;
 assert public.pistol_receipt_worker(token,'claim') is null;
 update pistol_events.receipt_outbox set available_at=clock_timestamp()-interval '1 second' where id=a;
 job:=public.pistol_receipt_worker(token,'claim');
 assert (job->>'id')::uuid=a;
 assert public.pistol_receipt_worker(token,'sent',a,(job->>'lease')::uuid)='true'::jsonb;
 job:=public.pistol_receipt_worker(token,'claim');
 assert (job->>'id')::uuid=b;
 assert public.pistol_receipt_worker(token,'failed',b,(job->>'lease')::uuid)='true'::jsonb;
 assert public.pistol_receipt_worker(token,'claim') is null;
end $$;
select 'OK' as checks;
rollback;
