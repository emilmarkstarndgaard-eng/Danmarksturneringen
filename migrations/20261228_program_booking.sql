-- Private booking engine. No public RPC/grants until mail, payment and UI are integrated.
create function pistol_events.program_contact_snapshot(eid uuid, mail text) returns jsonb
language sql stable set search_path=pg_catalog,pistol_events,pg_temp as $$
 select jsonb_build_object(
 'shooters',coalesce((select jsonb_agg(to_jsonb(s)-'event'-'contact' order by s.id) from program_shooters s where s.event=eid and s.contact=mail),'[]'),
 'starts',coalesce((select jsonb_agg(to_jsonb(r)-'event' order by r.id) from program_starts r join program_shooters s on s.event=r.event and s.id=r.shooter where r.event=eid and s.contact=mail),'[]'),
 'teams',coalesce((select jsonb_agg(to_jsonb(t)-'event'-'contact'||jsonb_build_object('members',
 (select coalesce(jsonb_agg(m.start_id order by m.start_id),'[]') from program_team_members m where m.event=t.event and m.team=t.id)) order by t.id)
 from program_teams t where t.event=eid and t.contact=mail),'[]'))
$$;
create function pistol_events.program_contact_fees(eid uuid, mail text) returns jsonb
language sql stable set search_path=pg_catalog,pistol_events,pg_temp as $$
 select jsonb_build_object('items',coalesce(jsonb_agg(to_jsonb(f) order by f.item_key),'[]'),'total',coalesce(sum(f.amount),0))
 from pistol_events.program_fee_items(eid) f
 where exists(select from program_starts r join program_shooters s on s.event=r.event and s.id=r.shooter
 where r.event=eid and s.contact=mail and f.item_key='pi:'||r.id::text)
 or exists(select from program_teams t where t.event=eid and t.contact=mail and f.item_key='pt:'||t.id::text)
$$;

create function pistol_events.program_booking(action text,eid uuid,payload jsonb default '{}') returns jsonb
language plpgsql set search_path=pg_catalog,pistol_events,pg_temp as $$
declare ev events; pr programs; mail text; manager_ok boolean; now_at timestamptz;
 before_rows jsonb; incoming jsonb; x jsonb; member jsonb; hashed bytea; snap jsonb; accepting boolean;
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
  (select coalesce(jsonb_agg(jsonb_build_object('id',id,'label',label) order by id),'[]') from classes where id in (select category from program_classes where event=eid)),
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
 if action='save' and payload->'previous' is distinct from before_rows then raise exception 'Tilmeldingen er ændret. Genindlæs siden'; end if;
 incoming:=payload->'registration';
 if jsonb_typeof(incoming->'shooters') is distinct from 'array' or jsonb_typeof(incoming->'starts') is distinct from 'array'
 or jsonb_typeof(incoming->'teams') is distinct from 'array' then raise exception 'Kontrollér tilmeldingen'; end if;
 if octet_length(incoming::text)>262144 or jsonb_array_length(incoming->'shooters')>100 or jsonb_array_length(incoming->'starts')>500
 or jsonb_array_length(incoming->'teams')>100 or (action='register' and jsonb_array_length(incoming->'shooters')=0)
 then raise exception 'Kontrollér antal skytter, starter og hold'; end if;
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
 return jsonb_build_object('registration',pistol_events.program_contact_snapshot(eid,mail),'fees',pistol_events.program_contact_fees(eid,mail));
exception when unique_violation or foreign_key_violation or check_violation or not_null_violation or invalid_text_representation or numeric_value_out_of_range then
 raise exception 'Kontrollér tilmeldingen og mulige dubletter';
end $$;
revoke all on function pistol_events.program_contact_snapshot(uuid,text),pistol_events.program_contact_fees(uuid,text),pistol_events.program_booking(text,uuid,jsonb) from public,anon,authenticated;
