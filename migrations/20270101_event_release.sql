-- A manager may explicitly publish their own programme event and control registration.
-- The same readiness guard also protects status changes through the older settings RPC.
create function pistol_events.check_event_release() returns trigger
language plpgsql set search_path=pg_catalog,pistol_events,pg_temp as $$
declare pr programs;
begin
 if not new.program_mode then return new; end if;
 if (new.published and not old.published) or (new.opened and not old.opened) then
  select * into pr from programs where event=new.id;
  if not found or pr.end_day<new.day or (pr.opens_at at time zone 'Europe/Copenhagen')::date>new.deadline then
   raise exception 'Kontrollér stævneperioden og tilmeldingsåbningen i programmet'; end if;
  if not exists(select from program_disciplines where event=new.id) or exists(
   select from program_disciplines d where d.event=new.id and not exists(
    select from program_classes c where c.event=d.event and c.discipline=d.id))
  then raise exception 'Tilføj mindst én disciplin og vælg klasser i stævneprogrammet'; end if;
  if exists(select from program_disciplines d where d.event=new.id and d.slot_required and not exists(
   select from program_slot_disciplines l where l.event=d.event and l.discipline=d.id))
  then raise exception 'Opret skydetider for alle discipliner med tidsvalg'; end if;
  if exists(select from program_slots s where s.event=new.id and (
   (s.starts_at at time zone 'Europe/Copenhagen')::date<new.day or
   (s.ends_at at time zone 'Europe/Copenhagen')::date>pr.end_day))
  then raise exception 'En skydetid ligger uden for stævneperioden'; end if;
  if exists(select from entries where event=new.id) or exists(select from payments p where p.event=new.id and p.voided_at is null
    and not (p.item_key like 'pi:%' or p.item_key like 'pt:%')) then
   raise exception 'Gamle tilmeldinger og betalinger skal afklares før offentliggørelse'; end if;
  if new.opened and new.deadline<(clock_timestamp() at time zone 'Europe/Copenhagen')::date then
   raise exception 'Tilmeldingsfristen er overskredet'; end if;
 end if;
 return new;
end $$;
revoke all on function pistol_events.check_event_release() from public,anon,authenticated;
create trigger check_event_release before update of published,opened on pistol_events.events
 for each row execute function pistol_events.check_event_release();

create function public.pistol_event_release(action text,eid uuid,payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
declare ev events;
begin
 select * into ev from events where id=eid for update;
 if not found or not ev.program_mode or not exists(
 select from managers m join auth.users u on u.id=m.account where m.event=eid and m.account=auth.uid()
 and u.email_confirmed_at is not null and not u.is_anonymous) then raise exception 'Ingen adgang'; end if;
 if payload->'previous' is distinct from to_jsonb(ev) then raise exception 'Stævnet er ændret. Genindlæs siden'; end if;
 if action='publish' then
  if ev.published then raise exception 'Stævnet er allerede offentliggjort'; end if;
  update events set program_live=true,published=true,opened=false where id=eid;
 elsif action='open' then
  if not ev.published or not ev.program_live then raise exception 'Offentliggør stævnet først'; end if;
  if ev.deadline<(clock_timestamp() at time zone 'Europe/Copenhagen')::date then raise exception 'Tilmeldingsfristen er overskredet'; end if;
  update events set opened=true where id=eid;
 elsif action='close' then
  update events set opened=false where id=eid;
 elsif action='hide' then
  update events set opened=false,published=false where id=eid;
 else raise exception 'Ukendt handling'; end if;
 return (select jsonb_build_object('published',published,'opened',opened,'program_live',program_live) from events where id=eid);
end $$;
revoke all on function public.pistol_event_release(text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.pistol_event_release(text,uuid,jsonb) to authenticated;
