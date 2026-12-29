-- A published start list is an explicit, immutable copy of an approved draft.
create table pistol_events.startlist_publications(
 event uuid primary key references pistol_events.events(id),
 version uuid not null default gen_random_uuid(),
 published_at timestamptz not null default clock_timestamp(),
 published_by uuid not null,
 snapshot jsonb not null
);
alter table pistol_events.startlist_publications enable row level security;
revoke all on pistol_events.startlist_publications from public,anon,authenticated;

create function pistol_events.startlist_public_snapshot(eid uuid) returns jsonb
language sql stable set search_path=pg_catalog,pistol_events,pg_temp as $$
 select jsonb_build_object('title',e.title,'day',e.day,'venue',e.venue,
 'heats',coalesce((select jsonb_agg(jsonb_build_object(
 'label',h.label,'starts_at',h.starts_at,'ends_at',h.ends_at,
 'rows',(select jsonb_agg(jsonb_build_object('lane',a.lane,'person',s.person,'club',s.club,
 'discipline',d.label,'category',c.label,'team',t.label) order by a.lane)
 from startlist_assignments a join program_starts r on r.event=a.event and r.id=a.start_id
 join program_shooters s on s.event=r.event and s.id=r.shooter
 join program_disciplines d on d.event=r.event and d.id=r.discipline
 join program_class_catalog c on c.id=r.category
 left join program_team_members m on m.event=r.event and m.start_id=r.id
 left join program_teams t on t.event=m.event and t.id=m.team
 where a.event=eid and a.heat=h.id))
 order by h.starts_at,h.id) from startlist_heats h where h.event=eid and
 exists(select from startlist_assignments a where a.event=h.event and a.heat=h.id)),'[]'))
 from events e where e.id=eid;
$$;
revoke all on function pistol_events.startlist_public_snapshot(uuid) from public,anon,authenticated;

create function public.pistol_startlist_publication(action text,eid uuid,payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
declare ev events; cur startlist_publications; draft jsonb; fingerprint text; missing int; invalid int; total int; available boolean;
begin
 -- Public read is the only anonymous action. No drafting data or private metadata.
 if action='read' then
 return (select jsonb_build_object('version',p.version,'published_at',p.published_at,'snapshot',p.snapshot)
 from startlist_publications p join events e on e.id=p.event
 where p.event=eid and e.program_mode and e.program_live and e.published);
 end if;
 select * into ev from events where id=eid for update;
 if not found or not ev.program_mode or not exists(
 select from managers m join auth.users u on u.id=m.account where m.event=eid and m.account=auth.uid()
 and u.email_confirmed_at is not null and not u.is_anonymous) then raise exception 'Ingen adgang'; end if;
 select * into cur from startlist_publications where event=eid;
 draft:=pistol_events.startlist_public_snapshot(eid);
 fingerprint:=encode(sha256(convert_to(draft::text,'UTF8')),'hex');
 select count(*),count(*) filter(where a.start_id is null) into total,missing
 from program_starts r left join startlist_assignments a on a.event=r.event and a.start_id=r.id where r.event=eid;
 select count(*) into invalid from startlist_assignments a where a.event=eid
 and not pistol_events.startlist_can_assign(eid,a.start_id,a.heat,a.lane);
 available:=ev.published and ev.program_live;
 if action='publish' then
 if not available then raise exception 'Stævnet skal være offentliggjort først'; end if;
 if total=0 or missing>0 or invalid>0 then raise exception 'Alle starter skal have en gyldig banefordeling før offentliggørelse'; end if;
 if payload->>'fingerprint' is distinct from fingerprint or not (payload?'previous_version')
 or payload->>'previous_version' is distinct from cur.version::text then
 raise exception 'Startlisten er ændret. Hent en ny forhåndsvisning'; end if;
 insert into startlist_publications(event,published_by,snapshot) values(eid,auth.uid(),draft)
 on conflict(event) do update set version=gen_random_uuid(),published_at=clock_timestamp(),published_by=excluded.published_by,snapshot=excluded.snapshot;
 select * into cur from startlist_publications where event=eid;
 elsif action='withdraw' then
 if cur.version is null or payload->>'previous_version' is distinct from cur.version::text then
 raise exception 'Startlisten er ændret. Opdatér siden'; end if;
 delete from startlist_publications where event=eid;
 cur:=null;
 elsif action<>'preview' then raise exception 'Ukendt handling'; end if;
 return jsonb_build_object('draft',draft,'fingerprint',fingerprint,'total',total,'missing',missing,'invalid',invalid,
 'event_public',available,'can_publish',available and total>0 and missing=0 and invalid=0,
 'publication',case when cur.version is null then null else jsonb_build_object('version',cur.version,'published_at',cur.published_at,'snapshot',cur.snapshot) end);
end $$;
revoke all on function public.pistol_startlist_publication(text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.pistol_startlist_publication(text,uuid,jsonb) to anon,authenticated;
