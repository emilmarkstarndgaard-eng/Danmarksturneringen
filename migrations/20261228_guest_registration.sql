-- Initial registration without a login; editing still requires verified contact login.
create table pistol_events.guest_registrations(
 event uuid not null references pistol_events.events(id),
 contact_hash bytea not null check(octet_length(contact_hash)=32),
 created_at timestamptz not null default clock_timestamp(),
 primary key(event,contact_hash)
);
create index guest_registration_rate on pistol_events.guest_registrations(event,created_at);
alter table pistol_events.guest_registrations enable row level security;
revoke all on pistol_events.guest_registrations from public,anon,authenticated;

create function public.pistol_register(eid uuid, payload jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
declare ev events; mail text; hashed bytea; item jsonb; before_rows jsonb; incoming jsonb; now_at timestamptz:=clock_timestamp();
begin
 select * into ev from events where id=eid for update;
 if not found or not ev.published or not ev.opened or ev.deadline<(now_at at time zone 'Europe/Copenhagen')::date then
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
