-- Keep the existing primary discipline FK for compatibility; the relation defines all eligible disciplines.
create table pistol_events.startlist_heat_disciplines(
 event uuid not null, heat uuid not null, discipline uuid not null,
 primary key(event,heat,discipline),
 foreign key(event,heat) references pistol_events.startlist_heats(event,id) on delete cascade,
 foreign key(event,discipline) references pistol_events.program_disciplines(event,id)
);
alter table pistol_events.startlist_heat_disciplines enable row level security;
revoke all on pistol_events.startlist_heat_disciplines from public,anon,authenticated;
insert into pistol_events.startlist_heat_disciplines(event,heat,discipline)
 select event,id,discipline from pistol_events.startlist_heats where slot is null;
create or replace function pistol_events.startlist_can_assign(eid uuid,sid uuid,hid uuid,ln int) returns boolean
language sql stable set search_path=pg_catalog,pistol_events,pg_temp as $$
 select exists(
 select from startlist_heats h join program_starts r on r.event=h.event and r.id=sid
 join events e on e.id=h.event
 join program_disciplines d on d.event=r.event and d.id=r.discipline
 where h.event=eid and h.id=hid and ln between h.first_lane and least(h.last_lane,e.lanes)
 and ((h.slot is not null and r.slot=h.slot) or (h.slot is null and r.slot is null and exists(select from startlist_heat_disciplines hd where hd.event=h.event and hd.heat=h.id and hd.discipline=r.discipline)))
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

create or replace function public.pistol_startlists(action text,eid uuid,payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
declare ev events; h startlist_heats; r record; s record; ln int; lo int; hi int; sid uuid; hid uuid; members uuid[]; free_lanes int[]; i int; selected uuid[];
begin
 select * into ev from events where id=eid for update;
 if not found or not ev.program_mode or not exists(
 select from managers m join auth.users u on u.id=m.account where m.event=eid and m.account=auth.uid()
 and u.email_confirmed_at is not null and not u.is_anonymous) then raise exception 'Ingen adgang'; end if;
 if action='import_slots' then
 insert into startlist_heats(event,label,starts_at,ends_at,slot,first_lane,last_lane)
 select eid,coalesce(nullif(trim(label),''),'Skydetid'),starts_at,ends_at,id,1,least(capacity,ev.active)
 from program_slots where event=eid on conflict(event,slot) do nothing;
 elsif action in ('create','set_disciplines') then
 -- Accept the old single-discipline payload during deployment, but store the complete selection.
 if payload?'disciplines' then
 if jsonb_typeof(payload->'disciplines') is distinct from 'array' then raise exception 'Vælg discipliner'; end if;
 select array_agg(distinct value::uuid order by value::uuid) into selected from jsonb_array_elements_text(payload->'disciplines');
 else selected:=array[(payload->>'discipline')::uuid]; end if;
 if coalesce(cardinality(selected),0)=0 or exists(select from unnest(selected) x where x is null or not exists(
 select from program_disciplines d where d.event=eid and d.id=x and not d.slot_required))
 then raise exception 'Vælg mindst én disciplin uden forhåndsvalgt skydetid'; end if;
 if action='create' then
 lo:=(payload->>'first_lane')::int; hi:=(payload->>'last_lane')::int;
 if lo is null or hi is null or lo<1 or hi<lo or hi>ev.lanes then raise exception 'Kontrollér banenumrene'; end if;
 insert into startlist_heats(event,label,starts_at,ends_at,discipline,first_lane,last_lane)
 values(eid,trim(payload->>'label'),(payload->>'starts_at')::timestamp at time zone 'Europe/Copenhagen',
 (payload->>'ends_at')::timestamp at time zone 'Europe/Copenhagen',selected[1],lo,hi) returning id into hid;
 else
 hid:=(payload->>'heat')::uuid;
 if not exists(select from startlist_heats where event=eid and id=hid and slot is null)
 then raise exception 'Vælg et arrangøroprettet skydehold'; end if;
 if exists(select from startlist_assignments a join program_starts r on r.event=a.event and r.id=a.start_id
 where a.event=eid and a.heat=hid and not r.discipline=any(selected))
 then raise exception 'En disciplin med fordelte starter kan ikke fjernes'; end if;
 update startlist_heats set discipline=selected[1] where event=eid and id=hid;
 delete from startlist_heat_disciplines where event=eid and heat=hid;
 end if;
 insert into startlist_heat_disciplines(event,heat,discipline) select eid,hid,x from unnest(selected) x;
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
 ((slot is not null and slot=r.slot) or (slot is null and r.slot is null and exists(select from startlist_heat_disciplines hd where hd.event=eid and hd.heat=startlist_heats.id and hd.discipline=r.discipline)))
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
 'heats',coalesce((select jsonb_agg((to_jsonb(hh)-'event')||jsonb_build_object('disciplines',case when hh.slot is null then (select coalesce(jsonb_agg(d.discipline order by d.discipline),'[]') from startlist_heat_disciplines d where d.event=hh.event and d.heat=hh.id) else (select coalesce(jsonb_agg(d.discipline order by d.discipline),'[]') from program_slot_disciplines d where d.event=hh.event and d.slot=hh.slot) end) order by starts_at,id) from startlist_heats hh where event=eid),'[]'),
 'starts',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'person',p.person,'club',p.club,'category',c.label,'discipline',d.label,'discipline_id',d.id,'slot',a.slot,'team',t.label,'team_only',d.team_only,'heat',b.heat,'lane',b.lane) order by p.club,p.person,d.label)
 from program_starts a join program_shooters p on p.event=a.event and p.id=a.shooter join program_disciplines d on d.event=a.event and d.id=a.discipline
 join program_class_catalog c on c.id=a.category left join startlist_assignments b on b.event=a.event and b.start_id=a.id
 left join program_team_members m on m.event=a.event and m.start_id=a.id left join program_teams t on t.event=m.event and t.id=m.team where a.event=eid),'[]'));
end $$;
revoke all on function public.pistol_startlists(text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.pistol_startlists(text,uuid,jsonb) to authenticated;
