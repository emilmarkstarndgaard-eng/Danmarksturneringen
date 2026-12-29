-- A separate deployment gate: existing program drafts remain locked until explicitly enabled.
alter table pistol_events.events add column program_live boolean not null default false;
alter table pistol_events.events drop constraint program_mode_draft_only;
alter table pistol_events.events add constraint program_mode_draft_only
 check(not program_mode or program_live or (not published and not opened)),
 add constraint program_live_requires_mode check(not program_live or program_mode),
 add constraint program_open_requires_publication check(not program_mode or not opened or published);

-- Public endpoint exposes only catalogue, guest registration and the verified contact's own data.
create function public.pistol_program_registration(action text,eid uuid,payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
declare ev events;
begin
 select * into ev from events where id=eid for update;
 if not found or not ev.program_mode or not ev.program_live or not ev.published then raise exception 'Ingen adgang'; end if;
 if action not in ('catalog','register','read','save') or action is null then raise exception 'Ukendt handling'; end if;
 return pistol_events.program_booking(action,eid,payload);
end $$;
revoke all on function public.pistol_program_registration(text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.pistol_program_registration(text,uuid,jsonb) to anon,authenticated;

create or replace function pistol_events.program_booking(action text,eid uuid,payload jsonb default '{}') returns jsonb
language plpgsql set search_path=pg_catalog,pistol_events,pg_temp as $$
declare ev events; pr programs; mail text; manager_ok boolean; now_at timestamptz;
 before_rows jsonb; before_receipt jsonb; incoming jsonb; x jsonb; member jsonb; hashed bytea; snap jsonb; accepting boolean;
begin
 -- Serialize config and all booking mutations before inspecting capacity or snapshots.
 select * into ev from events where id=eid for update;
 if not found then raise exception 'Ingen adgang'; end if;
 select * into pr from programs where event=eid;
 if not found then raise exception 'Ingen adgang'; end if;
 select lower(email) into mail from auth.users where id=auth.uid() and email_confirmed_at is not null and not is_anonymous;
 manager_ok:=mail is not null and exists(select from managers where event=eid and account=auth.uid());
 if not ev.published and not manager_ok then raise exception 'Ingen adgang'; end if;
 now_at:=clock_timestamp();
 accepting:=ev.published and ev.opened and ev.deadline >= (now_at at time zone 'Europe/Copenhagen')::date and (pr.opens_at is null or pr.opens_at<=now_at);
 if action='catalog' then
  snap:=pistol_events.program_snapshot(eid);
  -- Only catalogue data and aggregate availability, never names, contacts or internal lane counts.
  return (snap-'has_bookings')||jsonb_build_object('accepting',accepting,'classes',
  (select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',label) order by id),'[]') from program_class_catalog where id in (select category from program_classes where event=eid)),
  'event',jsonb_build_object('id',ev.id,'title',ev.title,'day',ev.day,'deadline',ev.deadline,'venue',ev.venue,'description',ev.description,'payment',ev.payment));
 end if;
 if action='register' then
  if not accepting then raise exception 'Tilmelding lukket'; end if;
  mail:=lower(trim(payload->>'email'));
  if mail is null or length(mail)>254 or mail !~ '^[^@[:space:]<>,;]+@[^@[:space:]<>,;]+[.][^@[:space:]<>,;]+$' then raise exception 'Angiv en gyldig kontaktmail'; end if;
  if coalesce(payload->>'website','')<>'' then raise exception 'Tilmelding kunne ikke gemmes'; end if;
  hashed:=sha256(convert_to(mail,'UTF8'));
  if exists(select from guest_registrations where event=eid and contact_hash=hashed)
   or exists(select from program_shooters where event=eid and contact=mail)
  then raise exception 'Tilmelding kunne ikke gemmes. Hvis du allerede er tilmeldt, vælg Ændr tilmelding'; end if;
  if (select count(*) from guest_registrations where event=eid and created_at>now_at-interval '1 minute')>=20
   or (select count(*) from guest_registrations where event=eid and created_at>now_at-interval '1 hour')>=120
  then raise exception 'Mange tilmeldinger lige nu. Prøv igen om lidt'; end if;
 elsif action in ('manager_read','manager_save') then
  -- Arrangørens kladdearbejde: ingen offentlig booking eller mail.
  if not manager_ok or not ev.program_mode or (ev.published and not ev.program_live) then raise exception 'Ingen adgang'; end if;
  mail:=lower(trim(payload->>'email'));
  if mail is null or length(mail)>254 or mail !~ '^[^@[:space:]<>,;]+@[^@[:space:]<>,;]+[.][^@[:space:]<>,;]+$' then raise exception 'Angiv en gyldig kontaktmail'; end if;
  if action='manager_read' then return jsonb_build_object('registration',pistol_events.program_contact_snapshot(eid,mail),'fees',pistol_events.program_contact_fees(eid,mail)); end if;
 elsif action in ('read','save') then
  if mail is null then raise exception 'Bekræft din mailadresse'; end if;
  if action='read' then return jsonb_build_object('registration',pistol_events.program_contact_snapshot(eid,mail),'fees',pistol_events.program_contact_fees(eid,mail)); end if;
  if not accepting then raise exception 'Tilmelding lukket'; end if;
 else raise exception 'Ukendt handling';
 end if;
 -- Never mingle v1 and v2 registration models.
 if exists(select from entries where event=eid) then raise exception 'Stævnet anvender den eksisterende tilmelding'; end if;
 if (payload->>'revision')::uuid is distinct from pr.revision then raise exception 'Programmet er ændret. Genindlæs siden'; end if;
 before_rows:=pistol_events.program_contact_snapshot(eid,mail);
 -- Paid starts retain their identity and roster until the manager voids payment.
 if exists(select from payments p where p.event=eid and p.voided_at is null and (
  exists(select from program_starts r join program_shooters s on s.event=r.event and s.id=r.shooter where r.event=eid and s.contact=mail and p.item_key='pi:'||r.id::text)
  or exists(select from program_teams t where t.event=eid and t.contact=mail and p.item_key='pt:'||t.id::text)
 )) then raise exception 'Tilmeldingen har registreret betaling. Afklar betalingen med arrangøren først'; end if;
 if ev.program_mode and ev.published then before_receipt:=pistol_events.program_receipt_snapshot(eid,mail); end if;
 if action in ('save','manager_save') and payload->'previous' is distinct from before_rows then raise exception 'Tilmeldingen er ændret. Genindlæs siden'; end if;
 incoming:=payload->'registration';
 if jsonb_typeof(incoming->'shooters') is distinct from 'array' or jsonb_typeof(incoming->'starts') is distinct from 'array'
 or jsonb_typeof(incoming->'teams') is distinct from 'array' then raise exception 'Kontrollér tilmeldingen'; end if;
 if octet_length(incoming::text)>262144 or jsonb_array_length(incoming->'shooters')>100 or jsonb_array_length(incoming->'starts')>500
 or jsonb_array_length(incoming->'teams')>100 or (action='register' and jsonb_array_length(incoming->'shooters')=0)
 then raise exception 'Kontrollér antal skytter, starter og hold'; end if;
 if exists(select from payments p where p.event=eid and p.voided_at is null and (
 exists(select from jsonb_array_elements(incoming->'starts') j(value) where p.item_key='pi:'||(j.value->>'id'))
 or exists(select from jsonb_array_elements(incoming->'teams') j(value) where p.item_key='pt:'||(j.value->>'id'))
 )) then raise exception 'Tilmeldingen har registreret betaling. Afklar betalingen med arrangøren først'; end if;
 -- Reject cross-contact relationships; this phase supports teams within one registration only.
 if exists(select from program_team_members m join program_teams t on t.event=m.event and t.id=m.team
 join program_starts r on r.event=m.event and r.id=m.start_id join program_shooters s on s.event=r.event and s.id=r.shooter
 where m.event=eid and t.contact<>s.contact and (t.contact=mail or s.contact=mail))
 then raise exception 'Holdet skal håndteres af arrangøren'; end if;
 delete from program_team_members m using program_teams t where m.event=eid and t.event=m.event and t.id=m.team and t.contact=mail;
 delete from program_teams where event=eid and contact=mail;
 delete from program_starts r using program_shooters s where r.event=eid and s.event=r.event and s.id=r.shooter and s.contact=mail;
 delete from program_shooters where event=eid and contact=mail;
 for x in select value from jsonb_array_elements(incoming->'shooters') loop
  insert into program_shooters(event,id,contact,person,club) values(eid,(x->>'id')::uuid,mail,trim(x->>'person'),trim(x->>'club'));
 end loop;
 for x in select value from jsonb_array_elements(incoming->'starts') loop
  if not exists(select from program_shooters s where s.event=eid and s.id=(x->>'shooter')::uuid and s.contact=mail) then raise exception 'Kontrollér skytter og starter'; end if;
  insert into program_starts(event,id,shooter,discipline,category,slot,individual)
  values(eid,(x->>'id')::uuid,(x->>'shooter')::uuid,(x->>'discipline')::uuid,(x->>'category')::int,(x->>'slot')::uuid,(x->>'individual')::boolean);
 end loop;
 for x in select value from jsonb_array_elements(incoming->'teams') loop
  if jsonb_typeof(x->'members') is distinct from 'array' or jsonb_array_length(x->'members') not between 1 and 20 then raise exception 'Vælg holdmedlemmer'; end if;
  insert into program_teams(event,id,discipline,label,contact) values(eid,(x->>'id')::uuid,(x->>'discipline')::uuid,trim(x->>'label'),mail);
  for member in select value from jsonb_array_elements(x->'members') loop
   if not exists(select from program_starts r join program_shooters s on s.event=r.event and s.id=r.shooter
    where r.event=eid and r.id=(member#>>'{}')::uuid and s.contact=mail) then raise exception 'Kontrollér holdmedlemmer'; end if;
   insert into program_team_members(event,team,discipline,start_id) values(eid,(x->>'id')::uuid,(x->>'discipline')::uuid,(member#>>'{}')::uuid);
  end loop;
 end loop;
 if exists(select from program_shooters s where s.event=eid and s.contact=mail and not exists(select from program_starts r where r.event=s.event and r.shooter=s.id))
 or exists(select from program_starts r join program_shooters s on s.event=r.event and s.id=r.shooter
 where r.event=eid and s.contact=mail and not r.individual and not exists(select from program_team_members m where m.event=r.event and m.start_id=r.id))
 then raise exception 'Alle skytter skal have mindst én start, og alle starter skal være individuelle eller på et hold'; end if;
 if action='register' then insert into guest_registrations(event,contact_hash) values(eid,hashed); end if;
 if ev.program_mode and ev.published then perform pistol_events.enqueue_program_receipt(eid,mail,before_receipt); end if;
 return jsonb_build_object('registration',pistol_events.program_contact_snapshot(eid,mail),'fees',pistol_events.program_contact_fees(eid,mail));
exception when unique_violation or foreign_key_violation or check_violation or not_null_violation or invalid_text_representation or numeric_value_out_of_range then
 raise exception 'Kontrollér tilmeldingen og mulige dubletter';
end $$;


-- Only authenticated event managers can read or mutate draft registrations.
create or replace function public.pistol_program_admin(action text,eid uuid,payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
declare ev events;
begin
 select * into ev from events where id=eid for update;
 if not found or not ev.program_mode or (ev.published and not ev.program_live) or not exists(
  select from managers m join auth.users u on u.id=m.account
  where m.event=eid and m.account=auth.uid() and u.email_confirmed_at is not null and not u.is_anonymous
 ) then raise exception 'Ingen adgang'; end if;
 if action='list' then
  return jsonb_build_object('catalog',pistol_events.program_booking('catalog',eid),
   'contacts',coalesce((select jsonb_agg(jsonb_build_object('email',c.contact,
      'registration',pistol_events.program_contact_snapshot(eid,c.contact),
      'fees',pistol_events.program_contact_fees(eid,c.contact)) order by c.contact)
    from (select distinct contact from program_shooters where event=eid) c),'[]'));
 elsif action='read' then return pistol_events.program_booking('manager_read',eid,payload);
 elsif action='save' then return pistol_events.program_booking('manager_save',eid,payload);
 else raise exception 'Ukendt handling'; end if;
end $$;
revoke all on function public.pistol_program_admin(text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.pistol_program_admin(text,uuid,jsonb) to authenticated;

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
 'events',(select coalesce(jsonb_agg((case when id=any(manageable) then to_jsonb(e) else to_jsonb(e)-'lanes'-'active' end)||(case when e.program_mode then jsonb_build_object('program_disciplines',pistol_events.program_snapshot(e.id)->'disciplines') else '{}'::jsonb end)||jsonb_build_object('manager',id=any(manageable),
 'accepting',published and opened and deadline >= (clock_timestamp() at time zone 'Europe/Copenhagen')::date and (not program_mode or (program_live and exists(select from programs p where p.event=e.id and (p.opens_at is null or p.opens_at<=clock_timestamp()))))) order by day),'[]')
 from events e where published or id=any(manageable)));
 end if;
 if mail is null then raise exception 'Bekræft din mailadresse'; end if;
 select * into ev from events where id=eid for update;
 if not found or not (admin_ok or ev.published) then raise exception 'Ingen adgang'; end if;
 if ev.program_mode and not admin_ok then raise exception 'Anvend den nye stævnetilmelding'; end if;
 if action='settings' and admin_ok then
 if payload->'previous' is distinct from to_jsonb(ev) then raise exception 'Genindlæs opsætningen'; end if;
 ev:=jsonb_populate_record(ev,payload->'next');
 if ev.program_mode and (ev.published or ev.opened) and (
  not ev.published or not exists(select from programs p where p.event=eid)
  or exists(select from entries where event=eid)
  or exists(select from payments p where p.event=eid and p.voided_at is null and not (p.item_key like 'pi:%' or p.item_key like 'pt:%'))
 ) then raise exception 'Programmet skal være klar, og gamle tilmeldinger fjernet før åbning'; end if;
 update events set title=ev.title,day=ev.day,venue=ev.venue,deadline=ev.deadline,individual_fee=ev.individual_fee,
 team_fee=ev.team_fee,lanes=ev.lanes,active=ev.active,opened=ev.opened,published=ev.published,description=ev.description,
 payment=trim(ev.payment),marking=trim(ev.marking),mixed_shots=ev.mixed_shots,mixed_description=trim(ev.mixed_description),
 event_responsible=trim(ev.event_responsible),event_judges=trim(ev.event_judges) where id=eid;
 return 'true'::jsonb;
 end if;
 select coalesce(jsonb_agg(r order by id),'[]') into visible_rows from entries r where event=eid and (admin_ok or contact=mail);
 if action='read' then return visible_rows; end if;
 if ev.program_mode and ev.published then raise exception 'Anvend den nye stævnetilmelding'; end if;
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
 if not found or ev.program_mode or not ev.published or not ev.opened or ev.deadline<(now_at at time zone 'Europe/Copenhagen')::date then
 raise exception 'Tilmelding lukket'; end if;
 if payload->'event' is distinct from to_jsonb(ev) then raise exception 'Stævneopsætningen er ændret. Genindlæs siden'; end if;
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
revoke all on function public.pistol_register(uuid,jsonb) from public,anon,authenticated;
grant execute on function public.pistol_register(uuid,jsonb) to anon,authenticated;
