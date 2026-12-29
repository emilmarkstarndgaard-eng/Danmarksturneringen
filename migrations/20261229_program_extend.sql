-- Additive program edits with existing bookings or organizer heats. Existing rows are never rewritten.
create or replace function public.pistol_event_program(action text,eid uuid,payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
declare ev events; d jsonb; s jsonb; c jsonb; x jsonb; old_revision uuid; end_date date; opening timestamptz; locked boolean; old_end date; old_opening timestamptz; discipline_count int:=0; slot_count int:=0;
begin
 if not exists(select from auth.users u join managers m on m.account=u.id
 where u.id=auth.uid() and u.email_confirmed_at is not null and not u.is_anonymous and m.event=eid)
 then raise exception 'Ingen adgang'; end if;
 select * into ev from events where id=eid for update;
 if not found then raise exception 'Ingen adgang'; end if;
 locked:=exists(select from program_shooters where event=eid) or exists(select from program_teams where event=eid)
 or exists(select from startlist_heats where event=eid);
 if action='list' then return pistol_events.program_snapshot(eid)||jsonb_build_object('append_only',locked); end if;
 if action is null or action not in ('save','extend') then raise exception 'Ukendt handling'; end if;
 select revision,end_day,opens_at into old_revision,old_end,old_opening from programs where event=eid;
 if old_revision is distinct from (payload->>'revision')::uuid then raise exception 'Programmet er ændret. Genindlæs siden'; end if;
 if action='save' and locked then raise exception 'Programmet er låst, når der er tilmeldinger'; end if;
 if action='extend' and old_revision is null then raise exception 'Opret først et program'; end if;
 if jsonb_typeof(payload->'disciplines') is distinct from 'array' or jsonb_typeof(payload->'slots') is distinct from 'array'
 then raise exception 'Kontrollér discipliner og skydetider'; end if;
 if action='extend' then
 select count(*) into discipline_count from program_disciplines where event=eid;
 select count(*) into slot_count from program_slots where event=eid;
 end if;
 if (action='save' and jsonb_array_length(payload->'disciplines')=0)
 or jsonb_array_length(payload->'disciplines')+discipline_count>50
 or jsonb_array_length(payload->'slots')+slot_count>500
 then raise exception 'Kontrollér antal discipliner og skydetider'; end if;
 end_date:=(payload->>'end_day')::date;
 opening:=case when action='extend' then old_opening else (payload->>'opens_at')::timestamptz end;
 if end_date is null or end_date<ev.day or (opening at time zone 'Europe/Copenhagen')::date>ev.deadline
 then raise exception 'Kontrollér datoer og tilmeldingsåbning'; end if;
 if action='extend' and end_date<old_end
 then raise exception 'Stævneperioden må kun forlænges'; end if;
 insert into programs(event,end_day,opens_at) values(eid,end_date,opening)
 on conflict(event) do update set end_day=excluded.end_day,opens_at=excluded.opens_at,revision=gen_random_uuid();
 if action='save' then
 delete from program_slot_disciplines where event=eid;
 delete from program_slots where event=eid;
 delete from program_classes where event=eid;
 delete from program_disciplines where event=eid;
 end if;
 for d in select value from jsonb_array_elements(payload->'disciplines') loop
 insert into program_disciplines(event,id,label,individual_fee,slot_required,team_label,team_size,team_fee,team_only,shots,description)
 values(eid,(d->>'id')::uuid,trim(d->>'label'),(d->>'individual_fee')::int,(d->>'slot_required')::boolean,
 nullif(trim(d->>'team_label'),''),(d->>'team_size')::int,(d->>'team_fee')::int,coalesce((d->>'team_only')::boolean,false),nullif(d->>'shots','')::int,coalesce(trim(d->>'description'),''));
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
 if not ev.published and not ev.opened and not exists(select from entries where event=eid) then
  update events set program_mode=true where id=eid;
 end if;
 return pistol_events.program_snapshot(eid)||jsonb_build_object('append_only',locked);
exception when unique_violation or foreign_key_violation or check_violation or not_null_violation or invalid_text_representation then
 raise exception 'Kontrollér programfelter og mulige dubletter';
end $$;
revoke all on function public.pistol_event_program(text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.pistol_event_program(text,uuid,jsonb) to authenticated;

