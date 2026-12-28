-- A single dedicated worker credential, initially disabled.
create table pistol_events.receipt_worker (
 singleton boolean primary key default true check(singleton),
 token_hash bytea not null check(octet_length(token_hash)=32),
 enabled boolean not null default false
);
alter table pistol_events.receipt_worker enable row level security;
revoke all on pistol_events.receipt_worker from public,anon,authenticated;

create function public.pistol_receipt_worker(token text, action text, receipt_id uuid default null, lease uuid default null)
returns jsonb language plpgsql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
declare job receipt_outbox; now_at timestamptz:=clock_timestamp();
begin
 if token is null or length(token)<>64 or token !~ '^[0-9a-f]{64}$' or not exists(
 select from receipt_worker where enabled and token_hash=sha256(convert_to(token,'UTF8'))
 ) then raise exception 'Worker access denied' using errcode='42501'; end if;
 if action='claim' then
 -- An expired lease can be retried, but cap the total number of attempts.
 update receipt_outbox set failed_at=now_at,lease_until=null,lease_token=null
 where sent_at is null and failed_at is null and attempts>=5 and lease_until<=now_at;
 select q.* into job from receipt_outbox q
 where q.sent_at is null and q.failed_at is null and q.available_at<=now_at
 and q.attempts<5 and (q.lease_until is null or q.lease_until<=now_at)
 and not exists(select from receipt_outbox older where older.event=q.event and older.recipient=q.recipient
 and (older.created_at,older.id)<(q.created_at,q.id) and older.sent_at is null and older.failed_at is null)
 order by q.created_at,q.id limit 1 for update of q skip locked;
 if not found then return null; end if;
 update receipt_outbox set attempts=attempts+1,lease_token=gen_random_uuid(),lease_until=now_at+interval '5 minutes'
 where id=job.id returning * into job;
 return jsonb_build_object('id',job.id,'recipient',job.recipient,'kind',job.kind,'snapshot',job.snapshot,'lease',job.lease_token);
 elsif action in ('sent','retry','failed') then
 update receipt_outbox set
 sent_at=case when action='sent' then now_at else null end,
 failed_at=case when action='failed' or (action='retry' and attempts>=5) then now_at else null end,
 available_at=case when action='retry' then now_at+make_interval(mins=>attempts*5) else available_at end,
 lease_until=null,lease_token=null
 where id=receipt_id and lease_token=lease and lease_until>now_at and sent_at is null and failed_at is null;
 return to_jsonb(found);
 else raise exception 'Unknown worker action';
 end if;
end $$;
revoke all on function public.pistol_receipt_worker(text,text,uuid,uuid) from public,anon,authenticated;
grant execute on function public.pistol_receipt_worker(text,text,uuid,uuid) to anon;
