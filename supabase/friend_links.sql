-- Friend invite links (Jan 2 2027, owner): a personal link (/?friend=<token>). Whoever uses it is friends with its owner right away, no request.
-- One link per person; asking for a new one turns the old one off.
create table if not exists public.friend_links(
  user_id uuid primary key references auth.users(id) on delete cascade,
  token text not null unique,
  created_at timestamptz not null default now());
alter table public.friend_links enable row level security;
revoke all on public.friend_links from anon, authenticated;

-- Pairs where one of the two removed the other. The link still works for them, but only sends a normal request, so nobody removed can let themselves back in.
create table if not exists public.friend_ex(
  lo uuid not null references auth.users(id) on delete cascade,
  hi uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key(lo,hi));
create index if not exists friend_ex_hi on public.friend_ex(hi);
alter table public.friend_ex enable row level security;
revoke all on public.friend_ex from anon, authenticated;

create or replace function public.friend_ex_note() returns trigger language plpgsql security definer set search_path to '' as $$
begin
  -- only when a person removes or blocks someone (auth.uid() is empty when an account is deleted from the dashboard)
  if old.status='friends' and auth.uid() in (old.lo,old.hi) then
    insert into public.friend_ex(lo,hi) values(old.lo,old.hi) on conflict do nothing;
  end if;
  return null;
end $$;
revoke all on function public.friend_ex_note() from public, anon, authenticated;
drop trigger if exists friend_ex_note on public.friendships;
create trigger friend_ex_note after delete on public.friendships for each row execute function public.friend_ex_note();

-- Your own link (made the first time). fresh = make a new one.
create or replace function public.friend_link_make(fresh boolean default false) returns text language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid(); t text;
begin
  if me is null or not public.has_feature(me,'circles') then raise exception 'circles off'; end if;
  if not exists(select 1 from public.profiles where id=me) then raise exception 'no profile'; end if;
  t := replace(gen_random_uuid()::text,'-','') || substr(replace(gen_random_uuid()::text,'-',''),1,8);
  if fresh then
    insert into public.friend_links(user_id,token) values(me,t) on conflict(user_id) do update set token=excluded.token, created_at=now();
  else
    insert into public.friend_links(user_id,token) values(me,t) on conflict(user_id) do nothing;
  end if;
  select token into t from public.friend_links where user_id=me;
  return t;
end $$;

-- Who a link belongs to (nothing when it's off, or either of you blocked the other).
create or replace function public.friend_link_peek(t text) returns table(id uuid, first_name text, last_name text, handle text, bio text, avatar text, rel text)
language plpgsql stable security definer set search_path to '' as $$
declare me uuid := auth.uid();
begin
  if me is null or not public.has_feature(me,'circles') then raise exception 'circles off'; end if;
  return query select p.id,p.first_name,p.last_name,p.handle,p.bio,p.avatar,
    case when p.id=me then 'self'
         when f.status='friends' then 'friends'
         when f.status='pending' and f.asker=me then 'sent'
         when f.status='pending' then 'received' else 'none' end
  from public.friend_links l join public.profiles p on p.id=l.user_id
  left join public.friendships f on f.lo=least(me,p.id) and f.hi=greatest(me,p.id)
  where l.token=t and public.has_feature(p.id,'circles') and not public.blocked_either(me,p.id);
end $$;

-- Use a link: 'friends' (now or already), or 'sent' when one of you removed the other before.
create or replace function public.friend_link_use(t text) returns text language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid(); o uuid; f public.friendships; h text;
begin
  if me is null or not public.has_feature(me,'circles') then raise exception 'circles off'; end if;
  select handle into h from public.profiles where id=me;
  if h is null then raise exception 'no profile'; end if;
  select user_id into o from public.friend_links where token=t;
  if o is null or o=me or not public.has_feature(o,'circles') or not exists(select 1 from public.profiles where id=o) or public.blocked_either(me,o) then raise exception 'bad link'; end if;
  select * into f from public.friendships where lo=least(me,o) and hi=greatest(me,o) for update;
  if f.status='friends' then return 'friends'; end if;
  if exists(select 1 from public.friend_ex where lo=least(me,o) and hi=greatest(me,o)) then return public.circle_add(o); end if;
  -- a link that got out can't fill someone's list: 50 people a day
  if (select count(*) from public.friendships where asker=o and status='friends' and created_at>now()-interval '1 day') >= 50 then raise exception 'too many'; end if;
  delete from public.friendships where lo=least(me,o) and hi=greatest(me,o);
  insert into public.friendships(lo,hi,asker,status,since) values(least(me,o),greatest(me,o),o,'friends',now()) on conflict(lo,hi) do update set status='friends', since=now();
  begin
    perform public.push_add(o,me,'friends','yes:'||me,'You''re friends now! 🎉',public.push_name(me)||' (@'||h||') used your invite link',jsonb_build_object('go','thread','id',me));
  exception when others then null; end;
  return 'friends';
end $$;

revoke all on function public.friend_link_make(boolean), public.friend_link_peek(text), public.friend_link_use(text) from public, anon;
grant execute on function public.friend_link_make(boolean), public.friend_link_peek(text), public.friend_link_use(text) to authenticated;

-- A banned account has no Circles. This check was in the Dec 23 version and got lost when Rearrange opened to everyone (Dec 28).
create or replace function public.has_feature(uid uuid, f text) returns boolean language sql stable security definer set search_path to '' as $$
  select uid is not null
    and not (f='circles' and exists(select 1 from public.circle_bans b where b.user_id=uid))
    and (f in ('circles','planners','focus','arrange') or exists(select 1 from public.feature_access fa join auth.users u on lower(u.email)=fa.email where u.id=uid and fa.feature=f)) $$;
