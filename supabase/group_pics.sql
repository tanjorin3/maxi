-- Group pictures (Dec 29 2026, owner: "Should be able to add a pfp for the groupchat too").
-- A ≤150 KB JPEG data URL made on the device (square crop, 320px), like profile pictures, so nothing goes to Storage.
-- Any member can set or remove it (same as renaming). Members and people invited can see it.
create table if not exists public.group_pics(
  gid uuid primary key references public.groups(id) on delete cascade,
  avatar text not null check (length(avatar)<=200000 and avatar ~ '^data:image/(jpeg|png|webp);base64,[A-Za-z0-9+/=]+$'),
  set_by uuid references auth.users(id) on delete set null,
  set_at timestamptz not null default now());
alter table public.group_pics enable row level security;
revoke all on public.group_pics from anon, authenticated;

create or replace function public.group_pic_set(g uuid, a text)
returns void language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid();
begin
  if me is null or not public.has_feature(me,'circles') then raise exception 'circles off'; end if;
  if not exists(select 1 from public.group_members where gid=g and user_id=me) then raise exception 'not a member'; end if;
  if a is null or a='' then delete from public.group_pics where gid=g;
  else
    if length(a)>200000 or a !~ '^data:image/(jpeg|png|webp);base64,[A-Za-z0-9+/=]+$' then raise exception 'bad picture'; end if;
    insert into public.group_pics(gid,avatar,set_by) values(g,a,me)
      on conflict (gid) do update set avatar=excluded.avatar, set_by=excluded.set_by, set_at=now();
  end if;
  perform public.group_ping(g,'group',jsonb_build_object('g',g));
end $$;

create or replace function public.group_pics()
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_object_agg(p.gid::text,p.avatar),'{}'::jsonb) from public.group_pics p
  where public.has_feature(auth.uid(),'circles') and (
    exists(select 1 from public.group_members m where m.gid=p.gid and m.user_id=auth.uid())
    or exists(select 1 from public.group_invites i where i.gid=p.gid and i.user_id=auth.uid()));
$$;

revoke all on function public.group_pic_set(uuid,text) from public, anon;
revoke all on function public.group_pics() from public, anon;
grant execute on function public.group_pic_set(uuid,text) to authenticated;
grant execute on function public.group_pics() to authenticated;
