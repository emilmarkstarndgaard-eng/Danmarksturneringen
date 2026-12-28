-- Multi-discipline programme drafts. Existing event registrations are unchanged.
create table pistol_events.programs(
 event uuid primary key references pistol_events.events(id),
 end_day date not null, opens_at timestamptz,
 revision uuid not null default gen_random_uuid()
);
create table pistol_events.program_disciplines(
 event uuid not null references pistol_events.programs(event),
 id uuid not null, label text not null check(length(trim(label)) between 1 and 100),
 individual_fee int not null check(individual_fee between 0 and 100000),
 slot_required boolean not null default true,
 team_label text, team_size int, team_fee int,
 primary key(event,id), unique(event,label),
 check((team_size is null and team_label is null and team_fee is null) or
 (team_size between 2 and 20 and team_label is not null and length(trim(team_label)) between 1 and 100 and team_fee between 0 and 100000
 and team_size is not null and team_fee is not null))
);
create table pistol_events.program_classes(
 event uuid not null, discipline uuid not null, category int not null references pistol_events.classes(id),
 fee int check(fee between 0 and 100000),
 primary key(event,discipline,category),
 foreign key(event,discipline) references pistol_events.program_disciplines(event,id)
);
create table pistol_events.program_slots(
 event uuid not null references pistol_events.programs(event), id uuid not null,
 label text not null default '' check(length(label)<=100), starts_at timestamptz not null, ends_at timestamptz not null,
 capacity int not null check(capacity between 1 and 1000), primary key(event,id), check(ends_at>starts_at)
);
create table pistol_events.program_slot_disciplines(
 event uuid not null, slot uuid not null, discipline uuid not null,
 primary key(event,slot,discipline),
 foreign key(event,slot) references pistol_events.program_slots(event,id),
 foreign key(event,discipline) references pistol_events.program_disciplines(event,id)
);
-- One identity per shooter, one start per discipline. This model is not yet exposed to public clients.
create table pistol_events.program_shooters(
 event uuid not null references pistol_events.programs(event), id uuid not null,
 contact text not null check(length(contact)<=254 and contact=lower(trim(contact)) and contact ~ '^[^@[:space:]<>,;]+@[^@[:space:]<>,;]+[.][^@[:space:]<>,;]+$'),
 person text not null check(length(trim(person)) between 2 and 100),
 club text not null check(length(trim(club)) between 1 and 120),
 primary key(event,id)
);
create unique index program_unique_shooter on pistol_events.program_shooters(event,lower(regexp_replace(person,'[[:space:]]+','','g')),lower(regexp_replace(club,'[[:space:]]+','','g')));
create table pistol_events.program_starts(
 event uuid not null, id uuid not null, shooter uuid not null, discipline uuid not null,
 category int not null, slot uuid, individual boolean not null default true,
 primary key(event,id), unique(event,shooter,discipline), unique(event,id,discipline),
 foreign key(event,shooter) references pistol_events.program_shooters(event,id),
 foreign key(event,discipline,category) references pistol_events.program_classes(event,discipline,category),
 foreign key(event,slot,discipline) references pistol_events.program_slot_disciplines(event,slot,discipline)
);
create index program_start_slot on pistol_events.program_starts(event,slot);
create table pistol_events.program_teams(
 event uuid not null, id uuid not null, discipline uuid not null,
 label text not null check(length(trim(label)) between 1 and 120),
 contact text not null check(length(contact)<=254 and contact=lower(trim(contact)) and contact ~ '^[^@[:space:]<>,;]+@[^@[:space:]<>,;]+[.][^@[:space:]<>,;]+$'),
 primary key(event,id), unique(event,id,discipline),
 foreign key(event,discipline) references pistol_events.program_disciplines(event,id)
);
create table pistol_events.program_team_members(
 event uuid not null, team uuid not null, discipline uuid not null, start_id uuid not null,
 primary key(event,team,start_id), unique(event,start_id),
 foreign key(event,team,discipline) references pistol_events.program_teams(event,id,discipline),
 foreign key(event,start_id,discipline) references pistol_events.program_starts(event,id,discipline)
);
alter table pistol_events.programs enable row level security;
alter table pistol_events.program_disciplines enable row level security;
alter table pistol_events.program_classes enable row level security;
alter table pistol_events.program_slots enable row level security;
alter table pistol_events.program_slot_disciplines enable row level security;
alter table pistol_events.program_shooters enable row level security;
alter table pistol_events.program_starts enable row level security;
alter table pistol_events.program_teams enable row level security;
alter table pistol_events.program_team_members enable row level security;
revoke all on pistol_events.programs,pistol_events.program_disciplines,pistol_events.program_classes,pistol_events.program_slots,pistol_events.program_slot_disciplines,pistol_events.program_shooters,pistol_events.program_starts,pistol_events.program_teams,pistol_events.program_team_members from public,anon,authenticated;

-- Future booking RPC must also lock the event before edits. The trigger enforces
-- shared capacity and rejects overlapping starts even if a future caller forgets.
create function pistol_events.check_program_start() returns trigger
language plpgsql set search_path=pg_catalog,pistol_events,pg_temp as $$
declare s program_slots; required_slot boolean; previous_id uuid;
begin
 if tg_op='DELETE' then perform 1 from events where id=old.event for update; return old; end if;
 if tg_op='UPDATE' then
 if new.event<>old.event or new.id<>old.id then raise exception 'Startens identitet må ikke ændres'; end if;
 previous_id:=old.id;
 end if;
 perform 1 from events where id=new.event for update;
 select slot_required into required_slot from program_disciplines where event=new.event and id=new.discipline;
 if new.slot is null then
 if required_slot then raise exception 'Vælg en skydetid'; end if;
 return new;
 end if;
 select * into s from program_slots where event=new.event and id=new.slot;
 if not found or not exists(select from program_slot_disciplines where event=new.event and slot=new.slot and discipline=new.discipline)
 then raise exception 'Skydetiden er ikke tilgængelig for denne disciplin'; end if;
 if (select count(*) from program_starts r where r.event=new.event and r.slot=new.slot and r.id is distinct from previous_id)>=s.capacity
 then raise exception 'Skydetiden er fuldt booket'; end if;
 if exists(select from program_starts r join program_slots t on t.event=r.event and t.id=r.slot
 where r.event=new.event and r.shooter=new.shooter and r.id is distinct from previous_id
 and tstzrange(t.starts_at,t.ends_at,'[)') && tstzrange(s.starts_at,s.ends_at,'[)'))
 then raise exception 'Skydetiderne overlapper for denne skytte'; end if;
 return new;
end $$;
create trigger check_program_start before insert or update or delete on pistol_events.program_starts
 for each row execute function pistol_events.check_program_start();

create function pistol_events.check_program_team() returns trigger
language plpgsql set search_path=pg_catalog,pistol_events,pg_temp as $$
begin
 perform 1 from events where id=new.event for update;
 if not exists(select from program_disciplines where event=new.event and id=new.discipline and team_size is not null)
 then raise exception 'Disciplinen tillader ikke hold'; end if;
 return new;
end $$;
create trigger check_program_team before insert or update on pistol_events.program_teams
 for each row execute function pistol_events.check_program_team();

create function pistol_events.check_program_member() returns trigger
language plpgsql set search_path=pg_catalog,pistol_events,pg_temp as $$
declare max_members int;
begin
 if tg_op='DELETE' then perform 1 from events where id=old.event for update; return old; end if;
 if tg_op='UPDATE' then raise exception 'Fjern og tilføj holdmedlem i stedet'; end if;
 perform 1 from events where id=new.event for update;
 select team_size into max_members from program_disciplines where event=new.event and id=new.discipline;
 if max_members is null or (select count(*) from program_team_members where event=new.event and team=new.team)>=max_members
 then raise exception 'Holdet er fuldt eller ikke tilladt'; end if;
 return new;
end $$;
create trigger check_program_member before insert or update or delete on pistol_events.program_team_members
 for each row execute function pistol_events.check_program_member();

-- Price projection for future receipts and payment records. Only complete teams
-- incur a fee; an incomplete roster remains visible without a team charge.
create function pistol_events.program_fee_items(eid uuid)
returns table(item_key text,label text,club text,amount int)
language sql stable set search_path=pg_catalog,pistol_events,pg_temp as $$
 select 'pi:'||r.id::text,sh.person||' · '||d.label,sh.club,coalesce(c.fee,d.individual_fee)
 from program_starts r join program_shooters sh on sh.event=r.event and sh.id=r.shooter
 join program_disciplines d on d.event=r.event and d.id=r.discipline
 join program_classes c on c.event=r.event and c.discipline=r.discipline and c.category=r.category
 where r.event=eid and r.individual
 union all
 select 'pt:'||t.id::text,t.label||' · '||d.label, string_agg(distinct sh.club,' / ' order by sh.club),d.team_fee
 from program_teams t join program_disciplines d on d.event=t.event and d.id=t.discipline
 join program_team_members m on m.event=t.event and m.team=t.id
 join program_starts r on r.event=m.event and r.id=m.start_id
 join program_shooters sh on sh.event=r.event and sh.id=r.shooter
 where t.event=eid group by t.id,t.label,d.label,d.team_fee,d.team_size
 having count(*)=d.team_size
$$;

-- Private snapshot used by the manager-only configuration API.
create function pistol_events.program_snapshot(eid uuid) returns jsonb
language sql stable set search_path=pg_catalog,pistol_events,pg_temp as $$
 select jsonb_build_object(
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
revoke all on function pistol_events.check_program_start(),pistol_events.check_program_team(),pistol_events.check_program_member(),pistol_events.program_fee_items(uuid),pistol_events.program_snapshot(uuid) from public,anon,authenticated;

create function public.pistol_event_program(action text,eid uuid,payload jsonb default '{}')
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
 insert into program_disciplines(event,id,label,individual_fee,slot_required,team_label,team_size,team_fee)
 values(eid,(d->>'id')::uuid,trim(d->>'label'),(d->>'individual_fee')::int,(d->>'slot_required')::boolean,
 nullif(trim(d->>'team_label'),''),(d->>'team_size')::int,(d->>'team_fee')::int);
 if jsonb_typeof(d->'classes') is distinct from 'array' or jsonb_array_length(d->'classes')=0 then
 raise exception 'Vælg mindst én klasse pr. disciplin'; end if;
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
