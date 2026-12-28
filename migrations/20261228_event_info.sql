alter table pistol_events.events add column description text not null default '' check(length(description)<=6000);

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
 return jsonb_build_object('mail',mail,'classes',(select jsonb_agg(jsonb_build_object('id',id,'label',label) order by id) from classes),
 'clubs',(select jsonb_agg(distinct navn order by navn) from public.foreninger where navn is not null),
 'events',(select coalesce(jsonb_agg((case when id=any(manageable) then to_jsonb(e) else to_jsonb(e)-'lanes'-'active' end)||jsonb_build_object('manager',id=any(manageable),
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
 team_fee=ev.team_fee,lanes=ev.lanes,active=ev.active,opened=ev.opened,published=ev.published,description=ev.description where id=eid;
 return 'true'::jsonb;
 end if;
 select coalesce(jsonb_agg(r order by id),'[]') into visible_rows from entries r where event=eid and (admin_ok or contact=mail);
 if action='read' then return visible_rows; end if;
 today:=(clock_timestamp() at time zone 'Europe/Copenhagen')::date;
 if action is distinct from 'save' or not (admin_ok or (ev.opened and today<=ev.deadline)) then raise exception 'Tilmelding lukket'; end if;
 if payload->'previous' is distinct from visible_rows or (payload->'event' is distinct from to_jsonb(ev) and (admin_ok or payload->'event' is distinct from (to_jsonb(ev)-'lanes'-'active')))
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

create or replace function public.pistol_register(eid uuid, payload jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
declare ev events; mail text; hashed bytea; item jsonb; before_rows jsonb; incoming jsonb; now_at timestamptz:=clock_timestamp();
begin
 select * into ev from events where id=eid for update;
 if not found or not ev.published or not ev.opened or ev.deadline<(now_at at time zone 'Europe/Copenhagen')::date then
 raise exception 'Tilmelding lukket'; end if;
 if payload->'event' is distinct from to_jsonb(ev) and payload->'event' is distinct from (to_jsonb(ev)-'lanes'-'active') then raise exception 'Stævneopsætningen er ændret. Genindlæs siden'; end if;
 mail:=lower(trim(payload->>'email'));
 if mail is null or length(mail)>254 or mail !~ '^[^@[:space:]<>,;]+@[^@[:space:]<>,;]+[.][^@[:space:]<>,;]+$' then
 raise exception 'Angiv en gyldig kontaktmail'; end if;
 incoming:=payload->'rows';
 if jsonb_typeof(incoming) is distinct from 'array' or jsonb_array_length(incoming) not between 1 and 100 or
 octet_length(incoming::text)>65536 then raise exception 'Kontrollér antal skytter og felter'; end if;
 if coalesce(payload->>'website','')<>'' then raise exception 'Tilmelding kunne ikke gemmes'; end if;
 hashed:=sha256(convert_to(mail,'UTF8'));
 -- Prevent repeated unauthenticated submissions to the same contact. No email existence lookup.
 if exists(select from guest_registrations where event=eid and contact_hash=hashed)
 or exists(select from entries where event=eid and contact=mail) then
 raise exception 'Tilmelding kunne ikke gemmes. Hvis du allerede er tilmeldt, vælg Ændr tilmelding'; end if;
 -- Serialized per event by the event row lock. Caps mail abuse, not overall event capacity.
 if (select count(*) from guest_registrations where event=eid and created_at>now_at-interval '1 minute')>=20
 or (select count(*) from guest_registrations where event=eid and created_at>now_at-interval '1 hour')>=120 then
 raise exception 'Mange tilmeldinger lige nu. Prøv igen om lidt'; end if;
 if exists(select from jsonb_array_elements(incoming) x group by (x->>'id')::uuid having count(*)>1)
 or exists(select from jsonb_array_elements(incoming) x where x->>'id' is null or
 (x->>'partner' is not null and not exists(select from jsonb_array_elements(incoming) y
 where y->>'id'=x->>'partner' and y->>'partner'=x->>'id'))) then
 raise exception 'Kontrollér skytter og makkere'; end if;
 before_rows:=pistol_events.receipt_snapshot(eid);
 for item in select value from jsonb_array_elements(incoming) loop
 insert into entries(event,id,contact,person,club,category,individual,mixed,partner)
 values(eid,(item->>'id')::uuid,mail,trim(item->>'person'),trim(item->>'club'),(item->>'category')::int,
 (item->>'individual')::boolean,(item->>'mixed')::boolean,(item->>'partner')::uuid);
 end loop;
 insert into guest_registrations(event,contact_hash) values(eid,hashed);
 perform pistol_events.enqueue_receipts(eid,before_rows);
 return (select jsonb_agg(r order by id) from entries r where event=eid and contact=mail);
exception when unique_violation or foreign_key_violation or check_violation or not_null_violation or invalid_text_representation then
 raise exception 'Kontrollér felter og mulige dubletter';
end $$;
