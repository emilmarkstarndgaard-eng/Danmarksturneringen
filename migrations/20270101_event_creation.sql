-- Creation is a separate privilege from administration of a single event.
create table pistol_events.event_creators(
 account uuid primary key references auth.users(id) on delete cascade
);
alter table pistol_events.event_creators enable row level security;
revoke all on pistol_events.event_creators from public,anon,authenticated;
insert into pistol_events.event_creators(account)
select distinct m.account from pistol_events.managers m join auth.users u on u.id=m.account
where lower(u.email)='emstrander@gmail.com' and u.email_confirmed_at is not null and not u.is_anonymous;

create function public.pistol_event_admin(action text,payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
declare permitted boolean; eid uuid; title_text text; venue_text text; first_day date; last_day date; cutoff date; physical int; usable int;
begin
 permitted:=exists(select from event_creators c join auth.users u on u.id=c.account
 where c.account=auth.uid() and u.email_confirmed_at is not null and not u.is_anonymous);
 if action='capabilities' then return jsonb_build_object('can_create',permitted); end if;
 if not permitted then raise exception 'Ingen adgang'; end if;
 if action is distinct from 'create' then raise exception 'Ukendt handling'; end if;
 title_text:=trim(payload->>'title'); venue_text:=trim(payload->>'venue');
 if title_text is null or length(title_text) not between 1 and 150 or venue_text is null or length(venue_text) not between 1 and 150
 then raise exception 'Angiv stævnenavn og sted'; end if;
 if coalesce(payload->>'day','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or coalesce(payload->>'end_day','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or coalesce(payload->>'deadline','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Kontrollér datoer og banetal'; end if;
 first_day:=(payload->>'day')::date; last_day:=(payload->>'end_day')::date; cutoff:=(payload->>'deadline')::date;
 if first_day is null or last_day is null or cutoff is null or last_day<first_day or cutoff>first_day
 then raise exception 'Kontrollér stævneperiode og tilmeldingsfrist'; end if;
 physical:=(payload->>'lanes')::int; usable:=(payload->>'active')::int;
 if physical is null or usable is null or physical not between 1 and 1000 or usable not between 1 and physical
 then raise exception 'Kontrollér fysiske og aktive baner'; end if;
 insert into events(title,day,venue,deadline,individual_fee,team_fee,lanes,active,published,opened,program_mode,program_live,marking,mixed_description)
 values(title_text,first_day,venue_text,cutoff,0,0,physical,usable,false,false,true,false,'','') returning id into eid;
 insert into managers(event,account) values(eid,auth.uid());
 insert into programs(event,end_day) values(eid,last_day);
 return jsonb_build_object('id',eid);
exception when invalid_text_representation or invalid_datetime_format or datetime_field_overflow or numeric_value_out_of_range then
 raise exception 'Kontrollér datoer og banetal';
end $$;
revoke all on function public.pistol_event_admin(text,jsonb) from public,anon,authenticated;
grant execute on function public.pistol_event_admin(text,jsonb) to authenticated;
