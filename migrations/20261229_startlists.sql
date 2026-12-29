-- Private organizer start-list drafts; never change the participant's chosen slot.
create table pistol_events.startlist_heats(
 event uuid not null references pistol_events.programs(event), id uuid not null default gen_random_uuid(),
 label text not null check(length(trim(label)) between 1 and 100),
 starts_at timestamptz not null, ends_at timestamptz not null check(ends_at>starts_at),
 slot uuid, discipline uuid, first_lane int not null check(first_lane>0), last_lane int not null check(last_lane>=first_lane),
 primary key(event,id), unique(event,slot),
 foreign key(event,slot) references pistol_events.program_slots(event,id),
 foreign key(event,discipline) references pistol_events.program_disciplines(event,id),
 check((slot is null)<>(discipline is null))
);
create table pistol_events.startlist_assignments(
 event uuid not null, start_id uuid not null, heat uuid not null, lane int not null check(lane>0),
 primary key(event,start_id), unique(event,heat,lane),
 foreign key(event,start_id) references pistol_events.program_starts(event,id),
 foreign key(event,heat) references pistol_events.startlist_heats(event,id)
);
alter table pistol_events.startlist_heats enable row level security;
alter table pistol_events.startlist_assignments enable row level security;
revoke all on pistol_events.startlist_heats,pistol_events.startlist_assignments from public,anon,authenticated;

create function pistol_events.startlist_can_assign(eid uuid,sid uuid,hid uuid,ln int) returns boolean
language sql stable set search_path=pg_catalog,pistol_events,pg_temp as $$
 select exists(
 select from startlist_heats h join program_starts r on r.event=h.event and r.id=sid
 join events e on e.id=h.event
 join program_disciplines d on d.event=r.event and d.id=r.discipline
 where h.event=eid and h.id=hid and ln between h.first_lane and least(h.last_lane,e.lanes)
 and ((h.slot is not null and r.slot=h.slot) or (h.slot is null and r.slot is null and r.discipline=h.discipline))
 and not exists(select from startlist_assignments a join startlist_heats q on q.event=a.event and q.id=a.heat
 join program_starts z on z.event=a.event and z.id=a.start_id
 where a.event=eid and a.start_id<>sid and q.starts_at<h.ends_at and q.ends_at>h.starts_at
 and (a.lane=ln or z.shooter=r.shooter))
 and (not d.team_only or exists(
 select from program_team_members m join program_team_members n on n.event=m.event and n.team=m.team
 where m.event=eid and m.start_id=sid group by m.team having count(*)=d.team_size))
 and (not d.team_only or not exists(
 select from program_team_members m join program_team_members n on n.event=m.event and n.team=m.team
 join startlist_assignments a on a.event=n.event and a.start_id=n.start_id
 where m.event=eid and m.start_id=sid and n.start_id<>sid and a.heat<>hid))
 );
$$;
revoke all on function pistol_events.startlist_can_assign(uuid,uuid,uuid,int) from public,anon,authenticated;

create function pistol_events.startlist_protect_start() returns trigger
language plpgsql set search_path=pg_catalog,pistol_events,pg_temp as $$
begin
 if exists(select from startlist_assignments where event=old.event and start_id=old.id)
 then raise exception 'Starter er fordelt på startlisten. Arrangøren skal fjerne banefordelingen før tilmeldingen ændres'; end if;
 if tg_op='DELETE' then return old; else return new; end if;
end $$;
create trigger startlist_protect_start before delete or update on pistol_events.program_starts
 for each row execute function pistol_events.startlist_protect_start();
revoke all on function pistol_events.startlist_protect_start() from public,anon,authenticated;

create function public.pistol_startlists(action text,eid uuid,payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
declare ev events; h startlist_heats; r record; s record; ln int; lo int; hi int; sid uuid; hid uuid; members uuid[]; free_lanes int[]; i int;
begin
 select * into ev from events where id=eid for update;
 if not found or not ev.program_mode or not exists(
 select from managers m join auth.users u on u.id=m.account where m.event=eid and m.account=auth.uid()
 and u.email_confirmed_at is not null and not u.is_anonymous) then raise exception 'Ingen adgang'; end if;
 if action='import_slots' then
 insert into startlist_heats(event,label,starts_at,ends_at,slot,first_lane,last_lane)
 select eid,coalesce(nullif(trim(label),''),'Skydetid'),starts_at,ends_at,id,1,least(capacity,ev.active)
 from program_slots where event=eid on conflict(event,slot) do nothing;
 elsif action='create' then
 lo:=(payload->>'first_lane')::int; hi:=(payload->>'last_lane')::int;
 if lo is null or hi is null or lo<1 or hi<lo or hi>ev.lanes then raise exception 'Kontrollér banenumrene'; end if;
 if not exists(select from program_disciplines where event=eid and id=(payload->>'discipline')::uuid and not slot_required)
 then raise exception 'Vælg en disciplin uden forhåndsvalgt skydetid'; end if;
 insert into startlist_heats(event,label,starts_at,ends_at,discipline,first_lane,last_lane)
 values(eid,trim(payload->>'label'),(payload->>'starts_at')::timestamp at time zone 'Europe/Copenhagen',
 (payload->>'ends_at')::timestamp at time zone 'Europe/Copenhagen',(payload->>'discipline')::uuid,lo,hi);
 elsif action='delete' then
 hid:=(payload->>'heat')::uuid;
 if exists(select from startlist_assignments where event=eid and heat=hid) then raise exception 'Fjern først banefordelingen på skydeholdet'; end if;
 delete from startlist_heats where event=eid and id=hid;
 elsif action='assign' then
 sid:=(payload->>'start_id')::uuid; hid:=(payload->>'heat')::uuid; ln:=(payload->>'lane')::int;
 if not pistol_events.startlist_can_assign(eid,sid,hid,ln) then raise exception 'Banen er optaget, skydetiden passer ikke, eller holdet er ufuldstændigt'; end if;
 insert into startlist_assignments values(eid,sid,hid,ln) on conflict(event,start_id) do update set heat=excluded.heat,lane=excluded.lane;
 elsif action='unassign' then
 delete from startlist_assignments where event=eid and start_id=(payload->>'start_id')::uuid;
 elsif action='allocate' then
 -- Existing allocations remain untouched. Complete separate team competitions are allocated together.
 for r in select a.id,a.discipline,a.slot,d.team_only,d.team_size,m.team
 from program_starts a join program_shooters p on p.event=a.event and p.id=a.shooter
 join program_disciplines d on d.event=a.event and d.id=a.discipline
 left join program_team_members m on m.event=a.event and m.start_id=a.id
 where a.event=eid order by a.category,p.club,p.person,a.id loop
 if exists(select from startlist_assignments where event=eid and start_id=r.id) then continue; end if;
 members:=array[r.id];
 if r.team_only then
 select array_agg(start_id order by start_id) into members from program_team_members where event=eid and team=r.team;
 if coalesce(cardinality(members),0)<>r.team_size then continue; end if;
 if exists(select from startlist_assignments where event=eid and start_id=any(members)) then continue; end if;
 end if;
 for h in select * from startlist_heats where event=eid and
 ((slot is not null and slot=r.slot) or (slot is null and r.slot is null and discipline=r.discipline))
 order by starts_at,id loop
 -- Team members must all be eligible. Select distinct vacant lanes, then commit as a group.
 select array_agg(n order by n) into free_lanes from generate_series(h.first_lane,least(h.last_lane,ev.lanes)) n
 where not exists(select from unnest(members) member where not pistol_events.startlist_can_assign(eid,member,h.id,n));
 if coalesce(cardinality(free_lanes),0)<cardinality(members) then continue; end if;
 for i in 1..cardinality(members) loop
 insert into startlist_assignments values(eid,members[i],h.id,free_lanes[i]);
 end loop;
 exit;
 end loop;
 end loop;
 elsif action<>'list' then raise exception 'Ukendt handling'; end if;
 return jsonb_build_object(
 'active',ev.active,'lanes',ev.lanes,'day',ev.day,
 'disciplines',coalesce((select jsonb_agg(jsonb_build_object('id',id,'label',label,'slot_required',slot_required) order by label) from program_disciplines where event=eid),'[]'),
 'heats',coalesce((select jsonb_agg(to_jsonb(hh)-'event' order by starts_at,id) from startlist_heats hh where event=eid),'[]'),
 'starts',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'person',p.person,'club',p.club,'category',c.label,'discipline',d.label,'discipline_id',d.id,'slot',a.slot,'team',t.label,'team_only',d.team_only,'heat',b.heat,'lane',b.lane) order by p.club,p.person,d.label)
 from program_starts a join program_shooters p on p.event=a.event and p.id=a.shooter join program_disciplines d on d.event=a.event and d.id=a.discipline
 join program_class_catalog c on c.id=a.category left join startlist_assignments b on b.event=a.event and b.start_id=a.id
 left join program_team_members m on m.event=a.event and m.start_id=a.id left join program_teams t on t.event=m.event and t.id=m.team where a.event=eid),'[]'));
end $$;
revoke all on function public.pistol_startlists(text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.pistol_startlists(text,uuid,jsonb) to authenticated;
