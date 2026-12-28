create schema pistol_events;
revoke all on schema pistol_events from public,anon,authenticated;
set local search_path=pistol_events,pg_catalog;
create table events(
 id uuid primary key default gen_random_uuid(), title text not null check(length(trim(title)) between 1 and 150),
 day date not null, venue text not null check(length(trim(venue)) between 1 and 150),
 deadline date not null check(deadline<=day), individual_fee int not null check(individual_fee between 0 and 100000),
 team_fee int not null check(team_fee between 0 and 100000), lanes int not null check(lanes>0),
 active int not null check(active between 1 and lanes), published boolean not null default false,
 opened boolean not null default false, discipline text not null default '10 m luftpistol',
 marking text not null default 'SIUS', payment text not null default 'Kontant eller MobilePay på stævnedagen',
 mixed_shots int not null default 30);
insert into events(title,day,venue,deadline,individual_fee,team_fee,lanes,active)
values('Team Pistol Open Air 2027','2027-02-07','Skytternes Hus, Aarhus','2027-02-05',100,100,53,50);
create table managers(event uuid references events, account uuid references auth.users on delete cascade,primary key(event,account));
insert into managers select e.id,u.id from events e cross join auth.users u where lower(u.email)='emstrander@gmail.com' and u.email_confirmed_at is not null;
create table classes(id int primary key,label text unique not null,shots int not null check(shots>0),minutes text not null,stance text not null);
insert into classes select i,n,case when i=1 then 30 when i between 6 and 9 then 60 else 40 end,
case when i between 6 and 9 then '75/90' else '50/60' end,
case when i in (1,3) then 'Fri fatning med pude' when i=2 then 'Enhåndsfatning med pude'
when i in (5,13) then 'Stående, fri fatning' else 'Stående, enhåndsfatning' end
from unnest(array['U9','U13-1','U13-2','U15-1','U15-2','Herrejunior','Damejunior','Herre','Dame','Senior 1','Senior 2','Senior 3','Åben']) with ordinality t(n,i);
create table entries(
 event uuid references events, id uuid, primary key(event,id),
 contact text not null check(length(contact)<=254 and contact ~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$'),
 person text not null check(length(trim(person)) between 2 and 100), club text not null check(length(trim(club)) between 1 and 120),
 category int not null references classes, individual boolean not null, mixed boolean not null,
 partner uuid, version uuid not null default gen_random_uuid(),
 check(individual or mixed),check(partner is null or (mixed and partner<>id)),
 unique(event,partner) deferrable initially deferred,
 foreign key(event,partner) references entries(event,id) deferrable initially deferred);
create unique index unique_shooter on entries(event,lower(regexp_replace(person,'[[:space:]]+','','g')),lower(regexp_replace(club,'[[:space:]]+','','g')));
alter table events enable row level security;
alter table managers enable row level security;
alter table classes enable row level security;
alter table entries enable row level security;
revoke all on all tables in schema pistol_events from public,anon,authenticated;

create function public.pistol_portal(action text default 'list', eid uuid default null, payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
declare
 mail text; admin_ok boolean; manageable uuid[]; ev events; item jsonb; oldrow entries; target uuid;
 visible_rows jsonb; today date;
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
 return (select jsonb_agg(r order by id) from entries r where event=eid and (admin_ok or contact=mail));
exception when unique_violation or foreign_key_violation or check_violation or not_null_violation then
 raise exception 'Kontrollér felter og mulige dubletter';
end $$;
revoke all on function public.pistol_portal(text,uuid,jsonb) from public;
grant execute on function public.pistol_portal(text,uuid,jsonb) to anon,authenticated;
