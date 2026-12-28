-- Separate programme-only competition categories. Keep legacy classes untouched.
create table pistol_events.program_class_catalog(
 id int primary key, label text not null unique, team_only boolean not null default false
);
insert into pistol_events.program_class_catalog(id,label) select id,label from pistol_events.classes;
insert into pistol_events.program_class_catalog values
 (101,'Junior',true),(102,'Senior',true),(103,'Junior og senior',true);
alter table pistol_events.program_class_catalog enable row level security;
revoke all on pistol_events.program_class_catalog from public,anon,authenticated;
alter table pistol_events.program_classes drop constraint program_classes_category_fkey,
 add constraint program_classes_category_fkey foreign key(category) references pistol_events.program_class_catalog(id);
alter table pistol_events.program_disciplines add column team_only boolean not null default false,
 add constraint program_team_only_config check(not team_only or (team_size is not null and team_size=2 and individual_fee=0 and team_label is not null));

create function pistol_events.check_program_class_kind() returns trigger
language plpgsql set search_path=pg_catalog,pistol_events,pg_temp as $$
begin
 if exists(select from program_disciplines d join program_class_catalog c on c.id=new.category
 where d.event=new.event and d.id=new.discipline and (d.team_only<>c.team_only or (d.team_only and new.fee is not null)))
 then raise exception 'Klassen passer ikke til konkurrencetypen'; end if;
 return new;
end $$;
create trigger check_program_class_kind before insert or update on pistol_events.program_classes
 for each row execute function pistol_events.check_program_class_kind();

create function pistol_events.check_team_only_start() returns trigger
language plpgsql set search_path=pg_catalog,pistol_events,pg_temp as $$
begin
 if exists(select from program_disciplines d where d.event=new.event and d.id=new.discipline and d.team_only) then
  if new.individual then raise exception 'Mixed team er kun en holdkonkurrence'; end if;
  if exists(select from program_team_members m join program_team_members n on n.event=m.event and n.team=m.team
   join program_starts r on r.event=n.event and r.id=n.start_id
   where m.event=new.event and m.start_id=new.id and n.start_id<>new.id and r.category<>new.category)
  then raise exception 'Mixed team skal have én fælles holdklasse'; end if;
 end if;
 return new;
end $$;
create trigger check_team_only_start before insert or update on pistol_events.program_starts
 for each row execute function pistol_events.check_team_only_start();

create function pistol_events.check_team_only_member() returns trigger
language plpgsql set search_path=pg_catalog,pistol_events,pg_temp as $$
begin
 if exists(select from program_disciplines d where d.event=new.event and d.id=new.discipline and d.team_only)
 and exists(select from program_team_members m join program_starts a on a.event=m.event and a.id=m.start_id
 join program_starts b on b.event=new.event and b.id=new.start_id
 where m.event=new.event and m.team=new.team and a.category<>b.category)
 then raise exception 'Mixed team skal have én fælles holdklasse'; end if;
 return new;
end $$;
create trigger check_team_only_member before insert or update on pistol_events.program_team_members
 for each row execute function pistol_events.check_team_only_member();
revoke all on function pistol_events.check_program_class_kind(),pistol_events.check_team_only_start(),pistol_events.check_team_only_member() from public,anon,authenticated;

create or replace function pistol_events.program_snapshot(eid uuid) returns jsonb
language sql stable set search_path=pg_catalog,pistol_events,pg_temp as $$
 select jsonb_build_object(
 'class_catalog',(select jsonb_agg(jsonb_build_object('id',id,'label',label,'team_only',team_only) order by id) from program_class_catalog),
 'program',(select to_jsonb(p)-'event' from programs p where event=eid),
 'disciplines',coalesce((select jsonb_agg(to_jsonb(d)-'event'||jsonb_build_object('classes',
 (select coalesce(jsonb_agg(jsonb_build_object('category',c.category,'fee',c.fee) order by c.category),'[]') from program_classes c where c.event=d.event and c.discipline=d.id))
 order by d.label,d.id) from program_disciplines d where event=eid),'[]'),
 'slots',coalesce((select jsonb_agg(to_jsonb(s)-'event'||jsonb_build_object('disciplines',
 (select coalesce(jsonb_agg(l.discipline order by l.discipline),'[]') from program_slot_disciplines l where l.event=s.event and l.slot=s.id),
 'booked',(select count(*) from program_starts r where r.event=s.event and r.slot=s.id))
 order by s.starts_at,s.id) from program_slots s where event=eid),'[]'),
 'has_bookings',exists(select from program_shooters where event=eid) or exists(select from program_teams where event=eid)
 )
$$;
create or replace function public.pistol_event_program(action text,eid uuid,payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
declare ev events; d jsonb; s jsonb; c jsonb; x jsonb; old_revision uuid; end_date date; opening timestamptz;
begin
 if not exists(select from auth.users u join managers m on m.account=u.id
 where u.id=auth.uid() and u.email_confirmed_at is not null and not u.is_anonymous and m.event=eid)
 then raise exception 'Ingen adgang'; end if;
 select * into ev from events where id=eid for update;
 if not found then raise exception 'Ingen adgang'; end if;
 if action='list' then return pistol_events.program_snapshot(eid); end if;
 if action is distinct from 'save' then raise exception 'Ukendt handling'; end if;
 select revision into old_revision from programs where event=eid;
 if old_revision is distinct from (payload->>'revision')::uuid then raise exception 'Programmet er ændret. Genindlæs siden'; end if;
 if exists(select from program_shooters where event=eid) or exists(select from program_teams where event=eid)
 then raise exception 'Programmet er låst, når der er tilmeldinger'; end if;
 if jsonb_typeof(payload->'disciplines') is distinct from 'array' or jsonb_typeof(payload->'slots') is distinct from 'array'
 then raise exception 'Kontrollér discipliner og skydetider'; end if;
 if jsonb_array_length(payload->'disciplines') not between 1 and 50 or jsonb_array_length(payload->'slots')>500
 then raise exception 'Kontrollér antal discipliner og skydetider'; end if;
 end_date:=(payload->>'end_day')::date;
 opening:=(payload->>'opens_at')::timestamptz;
 if end_date is null or end_date<ev.day or (opening at time zone 'Europe/Copenhagen')::date>ev.deadline
 then raise exception 'Kontrollér datoer og tilmeldingsåbning'; end if;
 insert into programs(event,end_day,opens_at) values(eid,end_date,opening)
 on conflict(event) do update set end_day=excluded.end_day,opens_at=excluded.opens_at,revision=gen_random_uuid();
 delete from program_slot_disciplines where event=eid;
 delete from program_slots where event=eid;
 delete from program_classes where event=eid;
 delete from program_disciplines where event=eid;
 for d in select value from jsonb_array_elements(payload->'disciplines') loop
 insert into program_disciplines(event,id,label,individual_fee,slot_required,team_label,team_size,team_fee,team_only)
 values(eid,(d->>'id')::uuid,trim(d->>'label'),(d->>'individual_fee')::int,(d->>'slot_required')::boolean,
 nullif(trim(d->>'team_label'),''),(d->>'team_size')::int,(d->>'team_fee')::int,coalesce((d->>'team_only')::boolean,false));
 if jsonb_typeof(d->'classes') is distinct from 'array' or jsonb_array_length(d->'classes')=0 then
 raise exception 'Vælg mindst én klasse pr. disciplin'; end if;
 if coalesce((d->>'team_only')::boolean,false) and not (
  (select array_agg((item.value->>'category')::int order by (item.value->>'category')::int) from jsonb_array_elements(d->'classes') item(value))=array[103]
  or (select array_agg((item.value->>'category')::int order by (item.value->>'category')::int) from jsonb_array_elements(d->'classes') item(value))=array[101,102])
 then raise exception 'Vælg fælles Mixed team-klasse eller separate junior- og seniorklasser'; end if;
 for c in select value from jsonb_array_elements(d->'classes') loop
 insert into program_classes values(eid,(d->>'id')::uuid,(c->>'category')::int,(c->>'fee')::int);
 end loop;
 end loop;
 for s in select value from jsonb_array_elements(payload->'slots') loop
 if ((s->>'starts_at')::timestamptz at time zone 'Europe/Copenhagen')::date<ev.day
 or ((s->>'ends_at')::timestamptz at time zone 'Europe/Copenhagen')::date>end_date
 then raise exception 'Skydetiden ligger uden for stævneperioden'; end if;
 insert into program_slots(event,id,label,starts_at,ends_at,capacity)
 values(eid,(s->>'id')::uuid,coalesce(s->>'label',''),(s->>'starts_at')::timestamptz,(s->>'ends_at')::timestamptz,(s->>'capacity')::int);
 if jsonb_typeof(s->'disciplines') is distinct from 'array' or jsonb_array_length(s->'disciplines')=0 then
 raise exception 'Vælg mindst én disciplin pr. skydetid'; end if;
 for x in select value from jsonb_array_elements(s->'disciplines') loop
 insert into program_slot_disciplines values(eid,(s->>'id')::uuid,(x#>>'{}')::uuid);
 end loop;
 end loop;
 if exists(select from program_disciplines d where d.event=eid and d.slot_required and
 not exists(select from program_slot_disciplines l where l.event=d.event and l.discipline=d.id))
 then raise exception 'Tilføj en skydetid for hver disciplin med tidsvalg'; end if;
 return pistol_events.program_snapshot(eid);
exception when unique_violation or foreign_key_violation or check_violation or not_null_violation or invalid_text_representation then
 raise exception 'Kontrollér programfelter og mulige dubletter';
end $$;
revoke all on function public.pistol_event_program(text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.pistol_event_program(text,uuid,jsonb) to authenticated;

create or replace function pistol_events.program_booking(action text,eid uuid,payload jsonb default '{}') returns jsonb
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
