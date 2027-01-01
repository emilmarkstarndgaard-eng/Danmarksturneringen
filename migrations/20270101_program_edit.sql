-- Private usage metadata, exclusively returned by the authenticated manager RPC.
create function pistol_events.discipline_in_use(eid uuid,did uuid) returns boolean language sql stable set search_path=pg_catalog,pistol_events,pg_temp as $$
 select exists(select from program_starts where event=eid and discipline=did)
 or exists(select from program_teams where event=eid and discipline=did)
 or exists(select from startlist_heats where event=eid and discipline=did)
 or exists(select from startlist_heat_disciplines where event=eid and discipline=did)
 or exists(select from program_slot_disciplines l join startlist_heats h on h.event=l.event and h.slot=l.slot where l.event=eid and l.discipline=did)
$$;
create function pistol_events.slot_in_use(eid uuid,sid uuid) returns boolean language sql stable set search_path=pg_catalog,pistol_events,pg_temp as $$
 select exists(select from program_starts where event=eid and slot=sid) or exists(select from startlist_heats where event=eid and slot=sid)
$$;
create function pistol_events.program_editor_snapshot(eid uuid,locked boolean) returns jsonb language sql stable set search_path=pg_catalog,pistol_events,pg_temp as $$
 select pistol_events.program_snapshot(eid)||jsonb_build_object('append_only',locked,
 'protected_disciplines',coalesce((select jsonb_agg(id) from program_disciplines where event=eid and pistol_events.discipline_in_use(eid,id)),'[]'),
 'protected_slots',coalesce((select jsonb_agg(id) from program_slots where event=eid and pistol_events.slot_in_use(eid,id)),'[]'),
 'used_classes',coalesce((select jsonb_agg(distinct jsonb_build_object('discipline',discipline,'category',category)) from program_starts where event=eid),'[]'))
$$;
revoke all on function pistol_events.discipline_in_use(uuid,uuid),pistol_events.slot_in_use(uuid,uuid),pistol_events.program_editor_snapshot(uuid,boolean) from public,anon,authenticated;
-- In-place programme edits with dependency protection and explicit fee confirmation.
create or replace function public.pistol_event_program(action text,eid uuid,payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
declare before_fees jsonb; old_d program_disciplines; old_s program_slots; protected boolean; ev events; d jsonb; s jsonb; c jsonb; x jsonb; old_revision uuid; end_date date; opening timestamptz; locked boolean; old_end date; old_opening timestamptz; discipline_count int:=0; slot_count int:=0;
begin
 if not exists(select from auth.users u join managers m on m.account=u.id
 where u.id=auth.uid() and u.email_confirmed_at is not null and not u.is_anonymous and m.event=eid)
 then raise exception 'Ingen adgang'; end if;
 select * into ev from events where id=eid for update;
 if not found then raise exception 'Ingen adgang'; end if;
 locked:=exists(select from program_shooters where event=eid) or exists(select from program_teams where event=eid)
 or exists(select from startlist_heats where event=eid);
 if action='list' then return pistol_events.program_editor_snapshot(eid,locked); end if;
 if action is null or action not in ('save','extend','edit') then raise exception 'Ukendt handling'; end if;
 select revision,end_day,opens_at into old_revision,old_end,old_opening from programs where event=eid;
 if old_revision is distinct from (payload->>'revision')::uuid then raise exception 'Programmet er ændret. Genindlæs siden'; end if;
 if action='save' and locked then raise exception 'Programmet er låst, når der er tilmeldinger'; end if;
 if action in ('extend','edit') and old_revision is null then raise exception 'Opret først et program'; end if;
 if jsonb_typeof(payload->'disciplines') is distinct from 'array' or jsonb_typeof(payload->'slots') is distinct from 'array'
 then raise exception 'Kontrollér discipliner og skydetider'; end if;
 if action='extend' then
 select count(*) into discipline_count from program_disciplines where event=eid;
 select count(*) into slot_count from program_slots where event=eid;
 end if;
 if (action in ('save','edit') and jsonb_array_length(payload->'disciplines')=0)
 or jsonb_array_length(payload->'disciplines')+discipline_count>50
 or jsonb_array_length(payload->'slots')+slot_count>500
 then raise exception 'Kontrollér antal discipliner og skydetider'; end if;
 end_date:=(payload->>'end_day')::date;
 opening:=case when action='extend' then old_opening else (payload->>'opens_at')::timestamptz end;
 if end_date is null or end_date<ev.day or (opening at time zone 'Europe/Copenhagen')::date>ev.deadline
 then raise exception 'Kontrollér datoer og tilmeldingsåbning'; end if;
 if action in ('extend','edit') and locked and end_date<old_end
 then raise exception 'Stævneperioden må kun forlænges'; end if;
 if action='edit' then
  if (select count(distinct value->>'id') from jsonb_array_elements(payload->'disciplines'))<>jsonb_array_length(payload->'disciplines')
    or (select count(distinct value->>'id') from jsonb_array_elements(payload->'slots'))<>jsonb_array_length(payload->'slots')
  then raise exception 'Dublerede discipliner eller skydetider'; end if;
  select coalesce(jsonb_object_agg(item_key,amount),'{}') into before_fees from pistol_events.program_fee_items(eid);
  -- Never remove concerted programme objects indirectly through a new payload.
  if exists(select from program_disciplines p where p.event=eid and pistol_events.discipline_in_use(eid,p.id)
    and not exists(select from jsonb_array_elements(payload->'disciplines') j where (j->>'id')::uuid=p.id))
  then raise exception 'En disciplin i brug kan ikke fjernes'; end if;
  if exists(select from program_slots p where p.event=eid and pistol_events.slot_in_use(eid,p.id)
    and not exists(select from jsonb_array_elements(payload->'slots') j where (j->>'id')::uuid=p.id))
  then raise exception 'En skydetid i brug kan ikke fjernes'; end if;
  -- Check mapped slots before removing obsolete links.
  for s in select value from jsonb_array_elements(payload->'slots') loop
   if pistol_events.slot_in_use(eid,(s->>'id')::uuid) and
      (select coalesce(array_agg(discipline order by discipline),'{}') from program_slot_disciplines where event=eid and slot=(s->>'id')::uuid)
      is distinct from (select coalesce(array_agg((value#>>'{}')::uuid order by (value#>>'{}')::uuid),'{}') from jsonb_array_elements(s->'disciplines'))
   then raise exception 'Discipliner på en skydetid i brug kan ikke ændres'; end if;
  end loop;
  delete from program_slot_disciplines p where p.event=eid and not exists(
   select from jsonb_array_elements(payload->'slots') j cross join lateral jsonb_array_elements(j->'disciplines') v
   where (j->>'id')::uuid=p.slot and (v#>>'{}')::uuid=p.discipline);
  delete from program_slots p where p.event=eid and not exists(select from jsonb_array_elements(payload->'slots') j where (j->>'id')::uuid=p.id);
  if exists(select from program_starts r where r.event=eid and not exists(
   select from jsonb_array_elements(payload->'disciplines') j cross join lateral jsonb_array_elements(j->'classes') v
   where (j->>'id')::uuid=r.discipline and (v->>'category')::int=r.category))
  then raise exception 'En klasse med tilmeldte starter kan ikke fjernes'; end if;
  delete from program_classes p where p.event=eid and not exists(
   select from jsonb_array_elements(payload->'disciplines') j cross join lateral jsonb_array_elements(j->'classes') v
   where (j->>'id')::uuid=p.discipline and (v->>'category')::int=p.category);
  delete from program_disciplines p where p.event=eid and not exists(select from jsonb_array_elements(payload->'disciplines') j where (j->>'id')::uuid=p.id);
 end if;
 insert into programs(event,end_day,opens_at) values(eid,end_date,opening)
 on conflict(event) do update set end_day=excluded.end_day,opens_at=excluded.opens_at,revision=gen_random_uuid();
 if action='save' then
 delete from program_slot_disciplines where event=eid;
 delete from program_slots where event=eid;
 delete from program_classes where event=eid;
 delete from program_disciplines where event=eid;
 end if;
 for d in select value from jsonb_array_elements(payload->'disciplines') loop
 select * into old_d from program_disciplines where event=eid and id=(d->>'id')::uuid;
 if action='edit' and found then
  protected:=pistol_events.discipline_in_use(eid,old_d.id);
  if protected and (old_d.label,old_d.slot_required,old_d.team_only,old_d.team_size,old_d.team_label,old_d.shots)
   is distinct from (trim(d->>'label'),(d->>'slot_required')::boolean,coalesce((d->>'team_only')::boolean,false),(d->>'team_size')::int,nullif(trim(d->>'team_label'),''),nullif(d->>'shots','')::int)
  then raise exception 'Konkurrenceformen for en disciplin i brug er beskyttet'; end if;
  update program_disciplines set label=trim(d->>'label'),individual_fee=(d->>'individual_fee')::int,
   slot_required=(d->>'slot_required')::boolean,team_label=nullif(trim(d->>'team_label'),''),team_size=(d->>'team_size')::int,
   team_fee=(d->>'team_fee')::int,team_only=coalesce((d->>'team_only')::boolean,false),shots=nullif(d->>'shots','')::int,description=coalesce(trim(d->>'description'),'')
   where event=eid and id=old_d.id;
 else
 insert into program_disciplines(event,id,label,individual_fee,slot_required,team_label,team_size,team_fee,team_only,shots,description)
 values(eid,(d->>'id')::uuid,trim(d->>'label'),(d->>'individual_fee')::int,(d->>'slot_required')::boolean,
 nullif(trim(d->>'team_label'),''),(d->>'team_size')::int,(d->>'team_fee')::int,coalesce((d->>'team_only')::boolean,false),nullif(d->>'shots','')::int,coalesce(trim(d->>'description'),''));
 end if;
 if jsonb_typeof(d->'classes') is distinct from 'array' or jsonb_array_length(d->'classes')=0 then
 raise exception 'Vælg mindst én klasse pr. disciplin'; end if;
 if coalesce((d->>'team_only')::boolean,false) and not (
  (select array_agg((item.value->>'category')::int order by (item.value->>'category')::int) from jsonb_array_elements(d->'classes') item(value))=array[103]
  or (select array_agg((item.value->>'category')::int order by (item.value->>'category')::int) from jsonb_array_elements(d->'classes') item(value))=array[101,102])
 then raise exception 'Vælg fælles Mixed team-klasse eller separate junior- og seniorklasser'; end if;
 if (select count(distinct (value->>'category')::int) from jsonb_array_elements(d->'classes'))<>jsonb_array_length(d->'classes')
 then raise exception 'Dublerede klasser'; end if;
 for c in select value from jsonb_array_elements(d->'classes') loop
 if action='edit' then
  insert into program_classes values(eid,(d->>'id')::uuid,(c->>'category')::int,(c->>'fee')::int)
  on conflict(event,discipline,category) do update set fee=excluded.fee;
 else
  insert into program_classes values(eid,(d->>'id')::uuid,(c->>'category')::int,(c->>'fee')::int);
 end if;
 end loop;
 end loop;
 for s in select value from jsonb_array_elements(payload->'slots') loop
 if ((s->>'starts_at')::timestamptz at time zone 'Europe/Copenhagen')::date<ev.day
 or ((s->>'ends_at')::timestamptz at time zone 'Europe/Copenhagen')::date>end_date
 then raise exception 'Skydetiden ligger uden for stævneperioden'; end if;
 select * into old_s from program_slots where event=eid and id=(s->>'id')::uuid;
 if action='edit' and found then
  if pistol_events.slot_in_use(eid,old_s.id) and (old_s.label,old_s.starts_at,old_s.ends_at)
    is distinct from (coalesce(s->>'label',''),(s->>'starts_at')::timestamptz,(s->>'ends_at')::timestamptz)
  then raise exception 'Tidspunkt og navn på en skydetid i brug er beskyttet'; end if;
  if (s->>'capacity')::int<(select count(*) from program_starts where event=eid and slot=old_s.id)
  then raise exception 'Kapaciteten er mindre end antal bookede starter'; end if;
  update program_slots set label=coalesce(s->>'label',''),starts_at=(s->>'starts_at')::timestamptz,
   ends_at=(s->>'ends_at')::timestamptz,capacity=(s->>'capacity')::int where event=eid and id=old_s.id;
 else
 insert into program_slots(event,id,label,starts_at,ends_at,capacity)
 values(eid,(s->>'id')::uuid,coalesce(s->>'label',''),(s->>'starts_at')::timestamptz,(s->>'ends_at')::timestamptz,(s->>'capacity')::int);
 end if;
 if jsonb_typeof(s->'disciplines') is distinct from 'array' or jsonb_array_length(s->'disciplines')=0 then
 raise exception 'Vælg mindst én disciplin pr. skydetid'; end if;
 if (select count(distinct (value#>>'{}')::uuid) from jsonb_array_elements(s->'disciplines'))<>jsonb_array_length(s->'disciplines')
 then raise exception 'Dublerede discipliner på skydetid'; end if;
 for x in select value from jsonb_array_elements(s->'disciplines') loop
 if action='edit' then
  insert into program_slot_disciplines values(eid,(s->>'id')::uuid,(x#>>'{}')::uuid) on conflict do nothing;
 else
  insert into program_slot_disciplines values(eid,(s->>'id')::uuid,(x#>>'{}')::uuid);
 end if;
 end loop;
 end loop;
 if exists(select from program_disciplines d where d.event=eid and d.slot_required and
 not exists(select from program_slot_disciplines l where l.event=d.event and l.discipline=d.id))
 then raise exception 'Tilføj en skydetid for hver disciplin med tidsvalg'; end if;
 if action='edit' and before_fees is distinct from (select coalesce(jsonb_object_agg(item_key,amount),'{}') from pistol_events.program_fee_items(eid))
  and coalesce((payload->>'confirm_fee_change')::boolean,false) is not true
 then raise exception 'Bekræft ændring af gebyrer for eksisterende tilmeldinger'; end if;
 if not ev.published and not ev.opened and not exists(select from entries where event=eid) then
  update events set program_mode=true where id=eid;
 end if;
 return pistol_events.program_editor_snapshot(eid,locked);
exception when unique_violation or foreign_key_violation or check_violation or not_null_violation or invalid_text_representation then
 raise exception 'Kontrollér programfelter og mulige dubletter';
end $$;
revoke all on function public.pistol_event_program(text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.pistol_event_program(text,uuid,jsonb) to authenticated;

