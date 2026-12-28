-- Durable transactional receipts; no sender enabled by this migration.
create table pistol_events.receipt_outbox (
 id uuid primary key default gen_random_uuid(),
 event uuid not null references pistol_events.events(id),
 recipient text not null,
 kind text not null check(kind in ('registration','change','cancellation')),
 snapshot jsonb not null,
 created_at timestamptz not null default clock_timestamp(),
 available_at timestamptz not null default clock_timestamp(),
 attempts int not null default 0 check(attempts>=0),
 lease_until timestamptz,
 lease_token uuid,
 sent_at timestamptz,
 failed_at timestamptz,
 check((lease_until is null)=(lease_token is null)),
 check(sent_at is null or failed_at is null)
);
create index receipt_pending on pistol_events.receipt_outbox(available_at,created_at)
 where sent_at is null and failed_at is null;
create index receipt_event on pistol_events.receipt_outbox(event);
alter table pistol_events.receipt_outbox enable row level security;
revoke all on pistol_events.receipt_outbox from public,anon,authenticated;

-- Snapshot each contact's own registration, with a partner's name/club only.
-- Exclude row versions and contact details of other participants.
create function pistol_events.receipt_snapshot(eid uuid)
returns jsonb language sql stable set search_path=pg_catalog,pistol_events,pg_temp as $$
 select coalesce(jsonb_object_agg(contact,rows),'{}'::jsonb)
 from (
 select r.contact, jsonb_agg(jsonb_build_object(
 'id',r.id,'person',r.person,'club',r.club,'category',c.label,
 'individual',r.individual,'mixed',r.mixed,'partner',r.partner,
 'partner_name',p.person,'partner_club',p.club,
 'external_partner',p.id is not null and p.contact<>r.contact
 ) order by r.id) rows
 from entries r join classes c on c.id=r.category
 left join entries p on p.event=r.event and p.id=r.partner
 where r.event=eid group by r.contact
 ) s
$$;
revoke all on function pistol_events.receipt_snapshot(uuid) from public,anon,authenticated;

create function pistol_events.enqueue_receipts(eid uuid, before_rows jsonb)
returns void language sql set search_path=pg_catalog,pistol_events,pg_temp as $$
 with after_snapshot as (select pistol_events.receipt_snapshot(eid) as val),
 changed as (
 select coalesce(b.key,a.key) recipient,b.value old_rows,a.value new_rows
 from jsonb_each(before_rows) b
 full join jsonb_each((select val from after_snapshot)) a on a.key=b.key
 where a.value is distinct from b.value
 )
 insert into receipt_outbox(event,recipient,kind,snapshot)
 select e.id,ch.recipient,
 case when ch.old_rows is null then 'registration'
 when ch.new_rows is null then 'cancellation' else 'change' end,
 jsonb_build_object('title',e.title,'day',e.day,'venue',e.venue,
 'individual_fee',e.individual_fee,'team_fee',e.team_fee,'payment',e.payment,
 'rows',coalesce(ch.new_rows,'[]'::jsonb))
 from changed ch cross join events e
 where e.id=eid and e.published
$$;
revoke all on function pistol_events.enqueue_receipts(uuid,jsonb) from public,anon,authenticated;

create or replace function public.pistol_portal(action text default 'list', eid uuid default null, payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
declare
 mail text; admin_ok boolean; manageable uuid[]; ev events; item jsonb; oldrow entries; target uuid;
 visible_rows jsonb; today date; before_receipts jsonb;
begin
 select lower(email) into mail from auth.users where id=auth.uid() and email_confirmed_at is not null and not is_anonymous;
 select coalesce(array_agg(event),'{}') into manageable from managers where account=auth.uid() and mail is not null;
 admin_ok:=coalesce(eid=any(manageable),false);
 if action='list' then
 return jsonb_build_object('mail',mail,'classes',(select jsonb_agg(c order by id) from classes c),
 'clubs',(select jsonb_agg(distinct navn order by navn) from public.foreninger where navn is not null),
 'events',(select coalesce(jsonb_agg(to_jsonb(e)||jsonb_build_object('manager',id=any(manageable),
 'accepting',published and opened and deadline >= (clock_timestamp() at time zone 'Europe/Copenhagen')::date) order by day),'[]')
 from events e where published or id=any(manageable)));
 end if;
 if mail is null then raise exception 'Bekræft din mailadresse'; end if;
 select * into ev from events where id=eid for update;
 if not found or not (admin_ok or ev.published) then raise exception 'Ingen adgang'; end if;
 if action='settings' and admin_ok then
 if payload->'previous' is distinct from to_jsonb(ev) then raise exception 'Genindlæs opsætningen'; end if;
 ev:=jsonb_populate_record(ev,payload->'next');
 update events set title=ev.title,day=ev.day,venue=ev.venue,deadline=ev.deadline,individual_fee=ev.individual_fee,
 team_fee=ev.team_fee,lanes=ev.lanes,active=ev.active,opened=ev.opened,published=ev.published where id=eid;
 return 'true'::jsonb;
 end if;
 select coalesce(jsonb_agg(r order by id),'[]') into visible_rows from entries r where event=eid and (admin_ok or contact=mail);
 if action='read' then return visible_rows; end if;
 today:=(clock_timestamp() at time zone 'Europe/Copenhagen')::date;
 if action is distinct from 'save' or not (admin_ok or (ev.opened and today<=ev.deadline)) then raise exception 'Tilmelding lukket'; end if;
 if payload->'previous' is distinct from visible_rows or payload->'event' is distinct from to_jsonb(ev)
 or jsonb_typeof(payload->'rows') is distinct from 'array' then raise exception 'Data er ændret. Genindlæs siden'; end if;
 if exists(select 1 from jsonb_array_elements(payload->'rows') t group by (t->>'id')::uuid having count(*)>1) then raise exception 'Gentaget skytte'; end if;
 if ev.published then before_receipts:=pistol_events.receipt_snapshot(eid); end if;
 -- Release both sides on cancellation. A partner owned by someone else stays on the waiting list.
 for oldrow in select * from entries where event=eid and (admin_ok or contact=mail) loop
 select value into item from jsonb_array_elements(payload->'rows') where (value->>'id')::uuid=oldrow.id;
 if oldrow.partner is not null and oldrow.partner is distinct from (item->>'partner')::uuid then
 update entries set partner=null,version=gen_random_uuid() where event=eid and id=oldrow.partner;
 end if;
 if item is null then delete from entries where event=eid and id=oldrow.id; end if;
 end loop;
 for item in select value from jsonb_array_elements(payload->'rows') loop
 target:=(item->>'id')::uuid;
 select * into oldrow from entries where event=eid and id=target;
 if not admin_ok and (oldrow.contact is distinct from mail and oldrow.id is not null or
 (item->>'partner' is not null and oldrow.partner is distinct from (item->>'partner')::uuid and
 not exists(select from jsonb_array_elements(payload->'rows') x where (x->>'id')::uuid=(item->>'partner')::uuid)))
 then raise exception 'Ingen adgang'; end if;
 insert into entries as r(event,id,contact,person,club,category,individual,mixed,partner)
 values(eid,target,case when admin_ok then lower(trim(item->>'contact')) else mail end,trim(item->>'person'),trim(item->>'club'),
 (item->>'category')::int,(item->>'individual')::boolean,(item->>'mixed')::boolean,(item->>'partner')::uuid)
 on conflict(event,id) do update set contact=excluded.contact,person=excluded.person,club=excluded.club,category=excluded.category,
 individual=excluded.individual,mixed=excluded.mixed,partner=excluded.partner,version=gen_random_uuid()
 where (r.contact,r.person,r.club,r.category,r.individual,r.mixed,r.partner) is distinct from
 (excluded.contact,excluded.person,excluded.club,excluded.category,excluded.individual,excluded.mixed,excluded.partner);
 end loop;
 if exists(select from entries a left join entries b on b.event=a.event and b.id=a.partner where a.event=eid and a.partner is not null and b.partner is distinct from a.id)
 then raise exception 'Vælg to forskellige ledige makkere'; end if;
 if ev.published then
 perform pistol_events.enqueue_receipts(eid,before_receipts);
 end if;
 return (select jsonb_agg(r order by id) from entries r where event=eid and (admin_ok or contact=mail));
exception when unique_violation or foreign_key_violation or check_violation or not_null_violation then
 raise exception 'Kontrollér felter og mulige dubletter';
end $$;
