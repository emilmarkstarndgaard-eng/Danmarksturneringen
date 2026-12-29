-- Program display uses the new discipline model. Keep v1 events on their existing flow.
alter table pistol_events.events add column program_mode boolean not null default false,
 add constraint program_mode_draft_only check(not program_mode or (not published and not opened));
alter table pistol_events.program_disciplines add column shots integer check(shots between 0 and 10000),
 add column description text not null default '' check(length(description)<=1000);

-- Convert the existing hidden Open Air test event without changing fees or deleting old entries.
do $$
declare target uuid;
begin
 select e.id into target from pistol_events.events e
 where e.title='Team Pistol Open Air 2027' and e.day=date '2027-02-07'
 and not e.published and not e.opened
 and exists(select from pistol_events.programs p where p.event=e.id)
 and not exists(select from pistol_events.program_shooters s where s.event=e.id)
 and not exists(select from pistol_events.program_teams t where t.event=e.id);
 if target is null then return; end if;
 update pistol_events.program_disciplines d set shots=nullif(e.mixed_shots,0),description=e.mixed_description
 from pistol_events.events e where e.id=target and d.event=e.id and d.team_only;
 update pistol_events.programs set revision=gen_random_uuid() where event=target;
 update pistol_events.events set program_mode=true where id=target;
end $$;

create or replace function public.pistol_portal(action text default 'list', eid uuid default null, payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
declare
 mail text; admin_ok boolean; manageable uuid[]; ev events; item jsonb; oldrow entries; target uuid;
 visible_rows jsonb; today date; before_receipts jsonb;
begin
 select lower(email) into mail from auth.users where id=auth.uid() and email_confirmed_at is not null and not is_anonymous;
 select coalesce(array_agg(event),'{}') into manageable from managers where account=auth.uid() and mail is not null;
 admin_ok:=coalesce(eid=any(manageable),false);
 if action='list' then
 return jsonb_build_object('mail',mail,'classes',(select jsonb_agg(jsonb_build_object('id',id,'label',label) order by id) from classes),
 'clubs',(select jsonb_agg(distinct navn order by navn) from public.foreninger where navn is not null),
 'events',(select coalesce(jsonb_agg((case when id=any(manageable) then to_jsonb(e) else to_jsonb(e)-'lanes'-'active' end)||(case when e.program_mode then jsonb_build_object('program_disciplines',pistol_events.program_snapshot(e.id)->'disciplines') else '{}'::jsonb end)||jsonb_build_object('manager',id=any(manageable),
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
 team_fee=ev.team_fee,lanes=ev.lanes,active=ev.active,opened=ev.opened,published=ev.published,description=ev.description,
 payment=trim(ev.payment),marking=trim(ev.marking),mixed_shots=ev.mixed_shots,mixed_description=trim(ev.mixed_description) where id=eid;
 return 'true'::jsonb;
 end if;
 select coalesce(jsonb_agg(r order by id),'[]') into visible_rows from entries r where event=eid and (admin_ok or contact=mail);
 if action='read' then return visible_rows; end if;
 today:=(clock_timestamp() at time zone 'Europe/Copenhagen')::date;
 if action is distinct from 'save' or not (admin_ok or (ev.opened and today<=ev.deadline)) then raise exception 'Tilmelding lukket'; end if;
 if payload->'previous' is distinct from visible_rows or (payload->'event' is distinct from to_jsonb(ev) and (admin_ok or payload->'event' is distinct from (to_jsonb(ev)-'lanes'-'active')))
 or jsonb_typeof(payload->'rows') is distinct from 'array' then raise exception 'Data er ændret. Genindlæs siden'; end if;
 if exists(select 1 from jsonb_array_elements(payload->'rows') t group by (t->>'id')::uuid having count(*)>1) then raise exception 'Gentaget skytte'; end if;
 if ev.published then before_receipts:=pistol_events.receipt_snapshot(eid); end if;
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
 if ev.published then
 perform pistol_events.enqueue_receipts(eid,before_receipts);
 end if;
 return (select jsonb_agg(r order by id) from entries r where event=eid and (admin_ok or contact=mail));
exception when unique_violation or foreign_key_violation or check_violation or not_null_violation then
 raise exception 'Kontrollér felter og mulige dubletter';
end $$;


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
 return pistol_events.program_snapshot(eid);
exception when unique_violation or foreign_key_violation or check_violation or not_null_violation or invalid_text_representation then
 raise exception 'Kontrollér programfelter og mulige dubletter';
end $$;
revoke all on function public.pistol_event_program(text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.pistol_event_program(text,uuid,jsonb) to authenticated;

