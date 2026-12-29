-- startlist_lane_config
create table pistol_events.startlist_lane_configs(
 event uuid primary key references pistol_events.events(id),
 defective int[] not null default '{}', reserve int[] not null default '{}'
);
alter table pistol_events.startlist_lane_configs enable row level security;
revoke all on pistol_events.startlist_lane_configs from public,anon,authenticated;
create function pistol_events.startlist_lane_settings(eid uuid) returns jsonb
language sql stable set search_path=pg_catalog,pistol_events,pg_temp as $$
 select jsonb_build_object('defective',coalesce(c.defective,'{}'::int[]),
 'reserve',coalesce(c.reserve,array(select n from generate_series(e.active+1,e.lanes) n)))
 from events e left join startlist_lane_configs c on c.event=e.id where e.id=eid;
$$;
revoke all on function pistol_events.startlist_lane_settings(uuid) from public,anon,authenticated;
create function pistol_events.startlist_lane_available(eid uuid,ln int) returns boolean
language sql stable set search_path=pg_catalog,pistol_events,pg_temp as $$
 select exists(select from events e left join startlist_lane_configs c on c.event=e.id
 where e.id=eid and ln between 1 and e.lanes and not ln=any(coalesce(c.defective,'{}'::int[]))
 and not ln=any(coalesce(c.reserve,array(select n from generate_series(e.active+1,e.lanes) n))));
$$;
revoke all on function pistol_events.startlist_lane_available(uuid,int) from public,anon,authenticated;

-- startlist_lane_validation
create or replace function pistol_events.startlist_rule_can_assign(eid uuid,sid uuid,hid uuid,ln int) returns boolean
language sql stable set search_path=pg_catalog,pistol_events,pg_temp as $$
 select exists(
 select from startlist_heats h join program_starts r on r.event=h.event and r.id=sid
 join events e on e.id=h.event
 join program_disciplines d on d.event=r.event and d.id=r.discipline
 where h.event=eid and h.id=hid and ln between h.first_lane and least(h.last_lane,e.lanes)
 and pistol_events.startlist_lane_available(eid,ln)
 and (h.slot is null or (select count(*) from startlist_assignments a where a.event=eid and a.heat=hid and a.start_id<>sid)<(select capacity from program_slots where event=eid and id=h.slot))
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
 where m.event=eid and m.start_id=sid and n.start_id<>sid and (a.heat<>hid or abs(a.lane-ln)<>1)))
 );
$$;
revoke all on function pistol_events.startlist_rule_can_assign(uuid,uuid,uuid,int) from public,anon,authenticated;



-- startlist_lane_allocator
create function pistol_events.startlist_allocate(eid uuid) returns void
language plpgsql set search_path=pg_catalog,pistol_events,pg_temp as $$
declare g record; h startlist_heats; pick record; r record; members uuid[]; second_id uuid; first_lane int; second_lane int; old_partner record; remaining int; capacity_left int;
begin
 for g in select distinct a.discipline,a.category,d.team_only from program_starts a
 join program_disciplines d on d.event=a.event and d.id=a.discipline where a.event=eid
 order by d.team_only,a.category,a.discipline loop
  for h in select hh.* from startlist_heats hh where hh.event=eid and
   ((hh.slot is not null and exists(select from program_slot_disciplines x where x.event=eid and x.slot=hh.slot and x.discipline=g.discipline))
   or (hh.slot is null and exists(select from startlist_heat_disciplines x where x.event=eid and x.heat=hh.id and x.discipline=g.discipline)))
   order by hh.starts_at,hh.id loop
   if g.team_only then
    for r in select t.id from program_teams t where t.event=eid and t.discipline=g.discipline
     and exists(select from program_team_members m join program_starts a on a.event=m.event and a.id=m.start_id where m.event=eid and m.team=t.id and a.category=g.category)
     order by t.label,t.id loop
     select array_agg(m.start_id order by m.start_id) into members from program_team_members m where m.event=eid and m.team=r.id;
     if coalesce(cardinality(members),0)<>2 then continue; end if;
     if (select count(*) from startlist_assignments a where a.event=eid and a.start_id=any(members))=2 then continue; end if;
     select a.start_id,a.heat,a.lane into old_partner from startlist_assignments a where a.event=eid and a.start_id=any(members) limit 1;
     if found then
      if old_partner.heat<>h.id then continue; end if;
      second_id:=case when old_partner.start_id=members[1] then members[2] else members[1] end;
      select n into second_lane from unnest(array[old_partner.lane-1,old_partner.lane+1]) n
       where pistol_events.startlist_rule_can_assign(eid,second_id,h.id,n) order by n limit 1;
      if found then insert into startlist_assignments values(eid,second_id,h.id,second_lane); end if;
     else
      if h.slot is not null and (select count(*) from startlist_assignments a where a.event=eid and a.heat=h.id)+2>
       (select capacity from program_slots where event=eid and id=h.slot) then continue; end if;
      select n into first_lane from generate_series(h.first_lane,h.last_lane-1) n
       where pistol_events.startlist_rule_can_assign(eid,members[1],h.id,n) and pistol_events.startlist_rule_can_assign(eid,members[2],h.id,n+1)
       order by n limit 1;
      if found then insert into startlist_assignments values(eid,members[1],h.id,first_lane),(eid,members[2],h.id,first_lane+1); end if;
     end if;
    end loop;
   else
    loop
     select count(*) into remaining from program_starts a where a.event=eid and a.slot is not distinct from h.slot
      and (h.slot is not null or exists(select from startlist_heat_disciplines hd where hd.event=eid and hd.heat=h.id and hd.discipline=a.discipline))
      and not exists(select from startlist_assignments aa where aa.event=eid and aa.start_id=a.id);
     select count(*) into capacity_left from generate_series(h.first_lane,h.last_lane) n
      where pistol_events.startlist_lane_available(eid,n)
      and not exists(select from startlist_assignments a join startlist_heats q on q.event=a.event and q.id=a.heat
      where a.event=eid and a.lane=n and q.starts_at<h.ends_at and q.ends_at>h.starts_at);
     if h.slot is not null then
      capacity_left:=least(capacity_left,(select capacity from program_slots where event=eid and id=h.slot)-(select count(*) from startlist_assignments a where a.event=eid and a.heat=h.id));
     end if;
     select candidate.id,n lane into pick
     from generate_series(h.first_lane,h.last_lane) n
     cross join lateral (
      select a.id,
      (select count(*) from startlist_assignments aa join program_starts ss on ss.event=aa.event and ss.id=aa.start_id
        join program_shooters pp on pp.event=ss.event and pp.id=ss.shooter
        where aa.event=eid and aa.heat=h.id and abs(aa.lane-n)=1 and ss.category=a.category and ss.discipline=a.discipline and lower(trim(pp.club))=lower(trim(p.club))) conflicts,
      count(*) over(partition by lower(trim(p.club))) club_remaining,
      p.club,p.person
      from program_starts a join program_shooters p on p.event=a.event and p.id=a.shooter
      where a.event=eid and a.discipline=g.discipline and a.category=g.category and a.slot is not distinct from h.slot
      and not exists(select from startlist_assignments aa where aa.event=eid and aa.start_id=a.id)
      and pistol_events.startlist_rule_can_assign(eid,a.id,h.id,n)
      order by conflicts,club_remaining desc,p.club,p.person,a.id limit 1
     ) candidate
     order by case when capacity_left>remaining then candidate.conflicts else 0 end,
      n,candidate.conflicts limit 1;
     if not found then exit; end if;
     insert into startlist_assignments values(eid,pick.id,h.id,pick.lane);
    end loop;
   end if;
  end loop;
 end loop;
end $$;
revoke all on function pistol_events.startlist_allocate(uuid) from public,anon,authenticated;

-- startlist_lane_dispatch
create function pistol_events.startlist_dispatch(action text,eid uuid,payload jsonb) returns jsonb
language plpgsql set search_path=pg_catalog,pistol_events,pg_temp as $$
declare ev events; ln int; lo int; hi int; sid uuid; hid uuid; bad int[]; reserves int[]; affected uuid[]; before_count int; partner uuid; adj int; item uuid; reply jsonb;
begin
 select * into ev from events where id=eid for update;
 if not found or not ev.program_mode or not exists(
 select from managers m join auth.users u on u.id=m.account where m.event=eid and m.account=auth.uid()
 and u.email_confirmed_at is not null and not u.is_anonymous) then raise exception 'Ingen adgang'; end if;
 if action='set_lane_blocks' then
 if jsonb_typeof(payload->'defective') is distinct from 'array' or jsonb_typeof(payload->'reserve') is distinct from 'array' then raise exception 'Angiv gyldige banenumre'; end if;
 select coalesce(array_agg(distinct value::int order by value::int),'{}') into bad from jsonb_array_elements_text(payload->'defective');
 select coalesce(array_agg(distinct value::int order by value::int),'{}') into reserves from jsonb_array_elements_text(payload->'reserve');
 if bad&&reserves or exists(select from unnest(bad||reserves) n where n is null or n<1 or n>ev.lanes) then raise exception 'Banenumrene skal være forskellige og inden for anlægget'; end if;
 select coalesce(array_agg(a.start_id),'{}') into affected from startlist_assignments a where a.event=eid and (a.lane=any(bad||reserves) or exists(
 select from program_team_members m join program_team_members n on n.event=m.event and n.team=m.team
 join program_disciplines d on d.event=m.event and d.id=m.discipline join startlist_assignments z on z.event=n.event and z.start_id=n.start_id
 where m.event=eid and m.start_id=a.start_id and z.lane=any(bad||reserves) and d.team_only));
 if cardinality(affected)>0 and not coalesce((payload->>'release')::boolean,false) then raise exception 'Der er starter på de valgte baner. Bekræft at frigive deres placeringer'; end if;
 foreach item in array affected loop perform pistol_events.pistol_startlists('unassign',eid,jsonb_build_object('start_id',item)); end loop;
 insert into startlist_lane_configs(event,defective,reserve) values(eid,bad,reserves) on conflict(event) do update set defective=excluded.defective,reserve=excluded.reserve;
 elsif action='set_heat_lanes' then
 hid:=(payload->>'heat')::uuid;lo:=(payload->>'first_lane')::int;hi:=(payload->>'last_lane')::int;
 if lo is null or hi is null or lo<1 or hi<lo or hi>ev.lanes then raise exception 'Kontrollér banenumrene'; end if;
 if exists(select from startlist_assignments a where a.event=eid and a.heat=hid and a.lane not between lo and hi) then raise exception 'Fjern først placeringer uden for det nye baneinterval'; end if;
 update startlist_heats set first_lane=lo,last_lane=hi where event=eid and id=hid;
 elsif action='import_slots' then
 insert into startlist_heats(event,label,starts_at,ends_at,slot,first_lane,last_lane)
 select eid,coalesce(nullif(trim(label),''),'Skydetid'),starts_at,ends_at,id,1,ev.lanes
 from program_slots where event=eid on conflict(event,slot) do nothing;
 elsif action in ('assign','unassign') then
 sid:=(payload->>'start_id')::uuid; hid:=(payload->>'heat')::uuid; ln:=(payload->>'lane')::int;
 select n.start_id into partner from program_team_members m join program_team_members n on n.event=m.event and n.team=m.team
 join program_disciplines d on d.event=m.event and d.id=m.discipline where m.event=eid and m.start_id=sid and n.start_id<>sid and d.team_only;
 if partner is not null then
  perform pistol_events.pistol_startlists('unassign',eid,jsonb_build_object('start_id',sid));
  perform pistol_events.pistol_startlists('unassign',eid,jsonb_build_object('start_id',partner));
 end if;
 if action='assign' then
  if not pistol_events.startlist_rule_can_assign(eid,sid,hid,ln) then raise exception 'Banen er optaget, reserveret, defekt eller skydetiden passer ikke'; end if;
  perform pistol_events.pistol_startlists('assign',eid,payload);
  if partner is not null then
   select n into adj from unnest(array[ln+1,ln-1]) with ordinality q(n,ord)
    where pistol_events.startlist_rule_can_assign(eid,partner,hid,n) order by ord limit 1;
   if not found then raise exception 'Mixed team skal have to ledige nabobaner'; end if;
   perform pistol_events.pistol_startlists('assign',eid,jsonb_build_object('start_id',partner,'heat',hid,'lane',adj));
  end if;
 else perform pistol_events.pistol_startlists('unassign',eid,payload); end if;
 elsif action in ('allocate','reallocate') then
 select count(*) into before_count from startlist_assignments where event=eid;
 if action='reallocate' then
  if not coalesce((payload->>'confirm')::boolean,false) then raise exception 'Bekræft ny banefordeling'; end if;
  for item in select a.start_id from startlist_assignments a where a.event=eid loop
   perform pistol_events.pistol_startlists('unassign',eid,jsonb_build_object('start_id',item));
  end loop;
 end if;
 perform pistol_events.startlist_allocate(eid);
 if action='reallocate' and (select count(*) from startlist_assignments where event=eid)<before_count
 then raise exception 'Ny fordeling gav færre placeringer. Tidligere fordeling er bevaret'; end if;
 else reply:=pistol_events.pistol_startlists(action,eid,payload); end if;
 return coalesce(reply,pistol_events.pistol_startlists('list',eid,'{}'))||jsonb_build_object('lane_settings',pistol_events.startlist_lane_settings(eid));
end $$;
revoke all on function pistol_events.startlist_dispatch(text,uuid,jsonb) from public,anon,authenticated;

-- startlist_lane_activate
alter function public.pistol_startlists(text,uuid,jsonb) set schema pistol_events;
revoke all on function pistol_events.pistol_startlists(text,uuid,jsonb) from public,anon,authenticated;
create function public.pistol_startlists(action text,eid uuid,payload jsonb default '{}') returns jsonb
language sql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
 select pistol_events.startlist_dispatch(action,eid,payload);
$$;
revoke all on function public.pistol_startlists(text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.pistol_startlists(text,uuid,jsonb) to authenticated;
create or replace function pistol_events.startlist_can_assign(eid uuid,sid uuid,hid uuid,ln int) returns boolean
language sql stable set search_path=pg_catalog,pistol_events,pg_temp as $$
 select pistol_events.startlist_rule_can_assign(eid,sid,hid,ln);
$$;
revoke all on function pistol_events.startlist_can_assign(uuid,uuid,uuid,int) from public,anon,authenticated;
