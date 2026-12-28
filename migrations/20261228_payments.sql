-- Event-day payment registration, separate from registration and receipt emails.
create table pistol_events.payments(
 id uuid primary key default gen_random_uuid(),
 event uuid not null references pistol_events.events(id),
 item_key text not null,
 label text not null,
 club text not null,
 amount int not null check(amount between 0 and 100000),
 method text not null check(method in ('cash','mobilepay')),
 recorded_at timestamptz not null default clock_timestamp(),
 recorded_by uuid not null references auth.users(id),
 voided_at timestamptz,
 voided_by uuid references auth.users(id),
 check((voided_at is null)=(voided_by is null))
);
create unique index payment_active_item on pistol_events.payments(event,item_key) where voided_at is null;
create index payment_event on pistol_events.payments(event);
alter table pistol_events.payments enable row level security;
revoke all on pistol_events.payments from public,anon,authenticated;

-- A canonical pair key means one mixed fee even across contacts/foreninger.
create function pistol_events.payment_items(eid uuid)
returns table(item_key text,label text,club text,amount int)
language sql stable set search_path=pg_catalog,pistol_events,pg_temp as $$
 select 'i:'||r.id::text,r.person,r.club,e.individual_fee
 from entries r join events e on e.id=r.event
 where r.event=eid and r.individual
 union all
 select 'm:'||r.id::text||':'||p.id::text,r.person||' / '||p.person,
 case when r.club=p.club then r.club else r.club||' / '||p.club end,e.team_fee
 from entries r join entries p on p.event=r.event and p.id=r.partner and p.partner=r.id
 join events e on e.id=r.event
 where r.event=eid and r.id<p.id and r.mixed and p.mixed
$$;
revoke all on function pistol_events.payment_items(uuid) from public,anon,authenticated;

create function public.pistol_payments(action text, eid uuid, payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
declare item record; account_id uuid:=auth.uid();
begin
 if not exists(select from auth.users u join managers m on m.account=u.id
 where u.id=account_id and u.email_confirmed_at is not null and not u.is_anonymous and m.event=eid)
 then raise exception 'Ingen adgang'; end if;
 perform 1 from events where id=eid for update;
 if not found then raise exception 'Ingen adgang'; end if;
 if action='record' then
 select * into item from pistol_events.payment_items(eid) i where i.item_key=payload->>'item_key';
 if not found or item.amount is distinct from (payload->>'amount')::int then
 raise exception 'Gebyr eller tilmelding er ændret. Genindlæs betalingsoversigten'; end if;
 if payload->>'method' is null or payload->>'method' not in ('cash','mobilepay') then
 raise exception 'Vælg betalingsmetode'; end if;
 insert into payments(event,item_key,label,club,amount,method,recorded_by)
 values(eid,item.item_key,item.label,item.club,item.amount,payload->>'method',account_id)
 on conflict (event,item_key) where voided_at is null do nothing;
 if not found then raise exception 'Betaling er allerede registreret. Genindlæs betalingsoversigten'; end if;
 elsif action='void' then
 update payments set voided_at=clock_timestamp(),voided_by=account_id
 where event=eid and id=(payload->>'id')::uuid and voided_at is null;
 if not found then raise exception 'Betalingen er allerede ændret. Genindlæs betalingsoversigten'; end if;
 elsif action is distinct from 'list' then raise exception 'Ukendt handling';
 end if;
 return (
 select coalesce(jsonb_agg(jsonb_build_object(
 'item_key',coalesce(i.item_key,p.item_key),'label',coalesce(i.label,p.label),
 'club',coalesce(i.club,p.club),'due',i.amount,'payment_id',p.id,
 'paid',p.amount,'method',p.method,'recorded_at',p.recorded_at
 ) order by coalesce(i.label,p.label),coalesce(i.item_key,p.item_key)),'[]')
 from pistol_events.payment_items(eid) i
 full join (select * from payments where event=eid and voided_at is null) p on p.item_key=i.item_key);
end $$;
revoke all on function public.pistol_payments(text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.pistol_payments(text,uuid,jsonb) to authenticated;
