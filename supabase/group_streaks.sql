-- Group streaks (Jan 1 2027, owner: "at least two people for it to keep going. it starts automatically, not something you join").
-- A day counts for a group when two or more of its members focused that day, each on their own calendar day wherever they are.
-- focus_marks: per person, their time zone and which of the last few days they had 10+ minutes on the focus timer (only dates, nothing else).
-- group_days: the days that counted for a group, without who. Kept so the streak survives someone leaving.
create table if not exists public.focus_marks(
  user_id uuid primary key references auth.users(id) on delete cascade,
  tz text not null, days date[] not null default '{}');
create table if not exists public.group_days(
  gid uuid not null references public.groups(id) on delete cascade,
  day date not null, primary key(gid,day));
alter table public.focus_marks enable row level security;
alter table public.group_days enable row level security;
revoke all on public.focus_marks, public.group_days from anon, authenticated;

-- The streak, given `m`: the earliest date it still is for anyone in the group. Days before m are over everywhere, so a gap there ends it;
-- a gap on m or later can still be filled by someone further west, so it's only skipped.
create or replace function public.group_streak_n(g uuid, m date)
returns int language plpgsql stable security definer set search_path to '' as $$
declare d date; n int := 0;
begin
  select max(day) into d from public.group_days where gid=g;
  if d is null or d < m-1 then return 0; end if;
  loop
    if exists(select 1 from public.group_days where gid=g and day=d) then n := n+1;
    elsif d < m then return n; end if;
    d := d-1;
  end loop;
end $$;
revoke all on function public.group_streak_n(uuid,date) from public, anon, authenticated;

-- Sends my focused days (z = my time zone) and answers every group I'm in: {gid:{n streak, t today counted, c people so far today, me}}.
create or replace function public.group_streaks(z text, ds date[])
returns jsonb language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid(); t date; od date[]; nd date[]; r record; d date; m date; c int; out jsonb := '{}';
begin
  if me is null or not public.has_feature(me,'circles') then raise exception 'circles off'; end if;
  if not exists(select 1 from public.group_members where user_id=me) then return out; end if;
  begin
    if z !~ '^[A-Za-z][A-Za-z0-9_+/-]{1,50}$' or abs(extract(epoch from (now() at time zone z)-(now() at time zone 'UTC')))>14*3600 then z := 'UTC'; end if;
  exception when others then z := 'UTC'; end;
  z := coalesce(z,'UTC'); t := (now() at time zone z)::date;
  select days into od from public.focus_marks where user_id=me for update;
  select coalesce(array_agg(distinct x order by x),'{}') into nd
    from unnest(coalesce(od,'{}')||coalesce(ds[1:10],'{}')) x where x between t-3 and t;
  insert into public.focus_marks(user_id,tz,days) values(me,z,nd)
    on conflict (user_id) do update set tz=excluded.tz, days=excluded.days
    where (focus_marks.tz,focus_marks.days) is distinct from (excluded.tz,excluded.days);
  for r in select gid from public.group_members where user_id=me loop
    foreach d in array nd loop
      select count(*) into c from public.group_members x join public.focus_marks f on f.user_id=x.user_id
        where x.gid=r.gid and d=any(f.days) and (x.joined_at at time zone f.tz)::date<=d;
      if c>=2 then insert into public.group_days(gid,day) values(r.gid,d) on conflict do nothing; end if;
    end loop;
    select min((now() at time zone f.tz)::date) into m from public.group_members x join public.focus_marks f on f.user_id=x.user_id where x.gid=r.gid;
    select count(*) into c from public.group_members x join public.focus_marks f on f.user_id=x.user_id
      where x.gid=r.gid and t=any(f.days) and (x.joined_at at time zone f.tz)::date<=t;
    out := out||jsonb_build_object(r.gid::text,jsonb_build_object('n',public.group_streak_n(r.gid,m),
      't',exists(select 1 from public.group_days where gid=r.gid and day=t),'c',c,'me',t=any(nd)));
    if exists(select 1 from unnest(nd) x where x<>all(coalesce(od,'{}'))) then perform public.group_ping(r.gid,'group',jsonb_build_object('g',r.gid)); end if;
  end loop;
  return out;
end $$;
revoke all on function public.group_streaks(text,date[]) from public, anon;
grant execute on function public.group_streaks(text,date[]) to authenticated;

-- In no group anymore: nothing to keep.
create or replace function public.focus_marks_tidy() returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if not exists(select 1 from public.group_members where user_id=old.user_id) then delete from public.focus_marks where user_id=old.user_id; end if;
  return null;
end $$;
revoke all on function public.focus_marks_tidy() from public, anon, authenticated;
drop trigger if exists focus_marks_tidy on public.group_members;
create trigger focus_marks_tidy after delete on public.group_members for each row execute function public.focus_marks_tidy();
