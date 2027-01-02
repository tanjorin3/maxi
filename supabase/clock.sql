-- Run once, after push.sql and timezones.sql (running either of those again undoes it: run this after).
-- 24-hour clock and day-first dates (Jan 2 2027): each device says how it writes them, and Circles notifications follow the receiver.
alter table public.push_devices add column if not exists h24 boolean, add column if not exists dm boolean;
create or replace function public.push_set(t text, c text[], z text, h boolean, m boolean) returns void language plpgsql security definer set search_path to '' as $$
begin
  perform public.push_set(t,c,z);
  update public.push_devices set h24=h, dm=m where token=lower(t) and user_id=auth.uid();
end $$;
-- How this person writes times and dates, as {_h: 24-hour, _m: day first}, from the device used last. Goes along with an event (push_loc) or shared days.
create or replace function public.push_fmt(uid uuid) returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce((select jsonb_build_object('_h',coalesce(d.h24,false),'_m',coalesce(d.dm,false)) from public.push_devices d
    where d.user_id=uid and d.h24 is not null order by d.updated_at desc limit 1),'{}') $$;
create or replace function public.push_clock(t timestamp, h boolean) returns text language sql immutable set search_path to '' as $$
  select case when h then to_char(t,'HH24:MI') else public.push_clock(t) end $$;
revoke all on function public.push_set(text,text[],text,boolean,boolean), public.push_fmt(uuid), public.push_clock(timestamp,boolean) from public, anon, authenticated;
grant execute on function public.push_set(text,text[],text,boolean,boolean) to authenticated;
-- Patch the functions in place, so changes made to them elsewhere are kept.
do $do$
declare d text; o text; x record;
begin
  for x in select * from (values
    ('push_loc(jsonb,uuid)','  select d.tz into z','  e := e || public.push_fmt(uid);' || chr(10) || '  select d.tz into z'),
    ('push_when(jsonb)','d text;','d text; h boolean := coalesce((e->>''_h'')::boolean,false); m boolean := coalesce((e->>''_m'')::boolean,false);'),
    ('push_when(jsonb)','then ''Dy, Mon FMDD''','then case when m then ''Dy, FMDD Mon'' else ''Dy, Mon FMDD'' end'),
    ('push_when(jsonb)','public.push_clock(s)','public.push_clock(s,h)'),
    ('push_when(jsonb)','public.push_clock(f)','public.push_clock(f,h)'),
    ('push_days(text,jsonb)','declare d date;','declare d date; f text := case when (p->>''_m'')::boolean then ''FMDDth Mon'' else ''Mon FMDDth'' end;'),
    ('push_days(text,jsonb)','to_char(d,''Mon FMDDth'')','to_char(d,f)'),
    ('push_days(text,jsonb)','''FMDay, Mon FMDDth''','''FMDay, ''||f'),
    ('push_t_shares()','public.push_days(new.title,new.payload)','public.push_days(new.title,new.payload||public.push_fmt(new.receiver))')
  ) v(f,a,b) loop
    d := pg_get_functiondef(('public.'||x.f)::regprocedure); o := replace(d,x.a,x.b);
    if o=d then raise exception 'not found: % %', x.f, x.a; end if;
    execute o;
  end loop;
end $do$;
