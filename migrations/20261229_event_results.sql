-- Private draft qualification results; no public read or publication in this stage.
create table pistol_events.event_results(
 event uuid not null, start_id uuid not null,
 status text not null check(status in ('pending','ok','dns','dnf','dsq')),
 score_mode text check(score_mode in ('integer','decimal')),
 shots int check(shots between 1 and 10000),
 total numeric(8,1) check(total>=0), series numeric(8,1)[] not null default '{}',
 inner_tens int check(inner_tens>=0),
 revision uuid not null default gen_random_uuid(),
 updated_at timestamptz not null default clock_timestamp(), updated_by uuid not null,
 primary key(event,start_id),
 foreign key(event,start_id) references pistol_events.program_starts(event,id) on delete cascade,
 check((status='ok' and total is not null and shots is not null and score_mode is not null
  and total<=shots*(case when score_mode='integer' then 10 else 10.9 end)
  and (inner_tens is null or inner_tens<=shots))
  or (status<>'ok' and total is null and shots is null and score_mode is null and inner_tens is null and cardinality(series)=0))
);
alter table pistol_events.event_results enable row level security;
revoke all on pistol_events.event_results from public,anon,authenticated;

create function pistol_events.protect_scored_start() returns trigger
language plpgsql set search_path=pg_catalog,pistol_events,pg_temp as $$
begin
 if exists(select from event_results where event=old.event and start_id=old.id and status<>'pending') then
 raise exception 'Starten har et registreret resultat. Nulstil resultatet før tilmeldingen ændres'; end if;
 return old;
end $$;
revoke all on function pistol_events.protect_scored_start() from public,anon,authenticated;
create trigger protect_scored_start before delete on pistol_events.program_starts
 for each row execute function pistol_events.protect_scored_start();

create function public.pistol_event_results(action text,eid uuid,payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path=pg_catalog,pistol_events,pg_temp as $$
declare ev events; cur event_results; st program_starts; sid uuid; result_status text; mode text; shot_count int; points numeric; subs numeric[]:='{}'; inner_count int; val text; subtotal numeric;
begin
 select * into ev from events where id=eid for update;
 if not found or not ev.program_mode or not exists(
 select from managers m join auth.users u on u.id=m.account where m.event=eid and m.account=auth.uid()
 and u.email_confirmed_at is not null and not u.is_anonymous) then raise exception 'Ingen adgang'; end if;
 if action='save' then
 sid:=(payload->>'start_id')::uuid;
 select * into st from program_starts where event=eid and id=sid;
 if not found then raise exception 'Starten findes ikke'; end if;
 select * into cur from event_results where event=eid and start_id=sid;
 if not (payload?'revision') or payload->>'revision' is distinct from cur.revision::text then
 raise exception 'Resultatet er ændret. Opdatér før du gemmer igen'; end if;
 result_status:=payload->>'status';
 if result_status is null or result_status not in ('pending','ok','dns','dnf','dsq') then raise exception 'Vælg en gyldig resultatstatus'; end if;
 if result_status='ok' then
 mode:=payload->>'score_mode';
 if mode is null or mode not in ('integer','decimal') then raise exception 'Vælg heltal eller decimal'; end if;
 if coalesce(payload->>'shots','') !~ '^[0-9]{1,5}$' then raise exception 'Angiv antal skud'; end if;
 shot_count:=(payload->>'shots')::int;
 if shot_count not between 1 and 10000 then raise exception 'Kontrollér antal skud'; end if;
 if exists(select from event_results r join program_starts s on s.event=r.event and s.id=r.start_id
 where r.event=eid and s.discipline=st.discipline and r.start_id<>sid and r.status='ok' and r.score_mode<>mode) then
 raise exception 'Brug samme pointformat for hele disciplinen'; end if;
 if jsonb_typeof(payload->'series') is distinct from 'array' or jsonb_array_length(payload->'series')>100 then raise exception 'Kontrollér serierne'; end if;
 for val in select value from jsonb_array_elements_text(payload->'series') loop
 if val is null or val !~ '^[0-9]{1,6}(\.[0-9])?$' or (mode='integer' and val::numeric<>trunc(val::numeric)) then raise exception 'Kontrollér seriepoint'; end if;
 subs:=array_append(subs,val::numeric);
 end loop;
 if cardinality(subs)>0 then
 select sum(n) into subtotal from unnest(subs) n;
 points:=subtotal;
 if payload->>'total' is not null and (payload->>'total')::numeric<>points then raise exception 'Totalen stemmer ikke med serierne'; end if;
 else
 if coalesce(payload->>'total','') !~ '^[0-9]{1,6}(\.[0-9])?$' then raise exception 'Angiv en gyldig total'; end if;
 points:=(payload->>'total')::numeric;
 end if;
 if points>shot_count*(case when mode='integer' then 10 else 10.9 end) or (mode='integer' and points<>trunc(points)) then raise exception 'Totalen passer ikke til antal skud og pointformat'; end if;
 if payload->>'inner_tens' is not null then
 if (payload->>'inner_tens') !~ '^[0-9]{1,5}$' then raise exception 'Kontrollér indre tiere'; end if;
 inner_count:=(payload->>'inner_tens')::int;
 if inner_count>shot_count then raise exception 'For mange indre tiere'; end if;
 end if;
 end if;
 insert into event_results(event,start_id,status,score_mode,shots,total,series,inner_tens,updated_by)
 values(eid,sid,result_status,mode,shot_count,points,subs,inner_count,auth.uid())
 on conflict(event,start_id) do update set status=excluded.status,score_mode=excluded.score_mode,shots=excluded.shots,
 total=excluded.total,series=excluded.series,inner_tens=excluded.inner_tens,revision=gen_random_uuid(),updated_at=clock_timestamp(),updated_by=excluded.updated_by;
 elsif action<>'list' then raise exception 'Ukendt handling'; end if;
 return jsonb_build_object('starts',coalesce((
 select jsonb_agg(jsonb_build_object('id',s.id,'person',p.person,'club',p.club,'discipline_id',d.id,'discipline',d.label,
 'category_id',c.id,'category',c.label,'team_only',d.team_only,'individual',s.individual,'team_id',t.id,'team',t.label,'team_size',d.team_size,
 'heat_id',h.id,'heat',h.label,'starts_at',h.starts_at,'lane',a.lane,'default_shots',coalesce(nullif(d.shots,0),x.shots),
 'status',coalesce(r.status,'pending'),'score_mode',r.score_mode,'shots',r.shots,'total',r.total,
 'series',coalesce(to_jsonb(r.series),'[]'),'inner_tens',r.inner_tens,'revision',r.revision)
 order by h.starts_at,a.lane,d.label,c.id,p.person,s.id)
 from program_starts s join program_shooters p on p.event=s.event and p.id=s.shooter
 join program_disciplines d on d.event=s.event and d.id=s.discipline join program_class_catalog c on c.id=s.category
 left join classes x on x.id=c.id left join startlist_assignments a on a.event=s.event and a.start_id=s.id
 left join startlist_heats h on h.event=a.event and h.id=a.heat
 left join program_team_members m on m.event=s.event and m.start_id=s.id left join program_teams t on t.event=m.event and t.id=m.team
 left join event_results r on r.event=s.event and r.start_id=s.id where s.event=eid),'[]'));
end $$;
revoke all on function public.pistol_event_results(text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.pistol_event_results(text,uuid,jsonb) to authenticated;
