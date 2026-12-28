-- Run once, after push.sql (applied to Supabase Dec 28 2026 as notification_time_zones). It edits functions from push.sql in place, so running push.sql again undoes it: run this after.
-- Time zones (Dec 28 2026): event times are written in the event's own zone (e.tz); notifications say them in the receiver's.
alter table public.push_devices add column if not exists tz text;
create or replace function public.push_set(t text, c text[], z text) returns void language plpgsql security definer set search_path to '' as $$
begin
  perform public.push_set(t,c);
  if z is null or length(z)>60 or not exists(select 1 from pg_catalog.pg_timezone_names n where n.name=z) then z := null; end if;
  update public.push_devices set tz=z where token=lower(t) and user_id=auth.uid();
end $$;
-- An event with its times on this person's clock. Left as it is when either zone isn't known, or for all-day events.
create or replace function public.push_loc(e jsonb, uid uuid) returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare z text; f text := e->>'tz'; s timestamp; n timestamp;
begin
  select d.tz into z from public.push_devices d where d.user_id=uid and d.tz is not null order by d.updated_at desc limit 1;
  if z is null or e is null then return e; end if;
  e := e || jsonb_build_object('_z',z);
  if f is null or f=z or coalesce((e->>'allday')::boolean,false) then return e; end if;
  s := left(e->>'start',16)::timestamp at time zone f at time zone z; n := left(coalesce(e->>'end',e->>'start'),16)::timestamp at time zone f at time zone z;
  return e || jsonb_build_object('start',to_char(s,'YYYY-MM-DD"T"HH24:MI'),'end',to_char(n,'YYYY-MM-DD"T"HH24:MI'),'tz',z);
exception when others then return e;
end $$;
revoke all on function public.push_set(text,text[],text), public.push_loc(jsonb,uuid) from public, anon, authenticated;
grant execute on function public.push_set(text,text[],text) to authenticated;
-- Patch the functions in place, so changes made to them elsewhere are kept.
do $do$
declare d text; o text; x record;
begin
  for x in select * from (values
    ('push_when(jsonb)','declare s timestamp;','declare t timestamp := now() at time zone coalesce(e->>''_z'',''UTC''); s timestamp;'),
    ('push_when(jsonb)','s < now()::timestamp','s < t'),
    ('push_when(jsonb)','s > now()::timestamp','s > t'),
    ('push_t_shares()','public.push_ev(new.payload->''ev'')','public.push_ev(public.push_loc(new.payload->''ev'',new.receiver))'),
    ('push_t_gshares()','public.push_ev(new.payload->''ev'')','public.push_ev(public.push_loc(new.payload->''ev'',m.user_id))'),
    ('push_t_splans()','e - ''by'' e','e - ''by'' - ''tz'' e, e->''tz'' z'),
    ('push_t_splans()','coalesce(b.e,a.e) e','coalesce(b.e,a.e) e, coalesce(b.z,a.z) z'),
    ('push_t_splans()','''allday'',e->''allday''','''allday'',e->''allday'',''tz'',z.z'),
    ('push_t_splans()','b := nm || case o->>''o''','if o ? ''e'' then o := o || jsonb_build_object(''e'',public.push_loc(o->''e'',m.user_id)); end if;' || chr(10) || '      b := nm || case o->>''o''')
  ) v(f,a,b) loop
    d := pg_get_functiondef(('public.'||x.f)::regprocedure); o := replace(d,x.a,x.b);
    if o=d then raise exception 'not found: % %', x.f, x.a; end if;
    execute o;
  end loop;
end $do$;
