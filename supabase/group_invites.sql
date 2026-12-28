-- Group invites (Dec 28 2026, owner): being added to a group is an invite you accept or ignore.
create table if not exists public.group_invites(
  gid uuid not null references public.groups(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  invited_by uuid references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key(gid,user_id));
create index if not exists group_invites_user on public.group_invites(user_id);
alter table public.group_invites enable row level security;
revoke all on public.group_invites from anon, authenticated;

create or replace function public.group_make(n text, members uuid[]) returns uuid language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid(); g uuid; o uuid;
begin
  if me is null or not public.has_feature(me,'circles') then raise exception 'circles off'; end if;
  n := left(trim(coalesce(n,'')),40); if n='' then raise exception 'name needed'; end if;
  if coalesce(array_length(members,1),0) < 1 or array_length(members,1) > 29 then raise exception 'bad size'; end if;
  if (select count(*) from public.groups where owner=me and created_at>now()-interval '1 day') >= 20 then raise exception 'too many'; end if;
  foreach o in array members loop if o=me or not public.is_friend(me,o) then raise exception 'not friends'; end if; end loop;
  insert into public.groups(name,color,owner) values(n, (array['#7c4dff','#ff5a3c','#2443c9','#12a37a','#e0a100','#e64980'])[1+floor(random()*6)::int], me) returning id into g;
  insert into public.group_members(gid,user_id,added_by) values(g,me,me);
  insert into public.group_invites(gid,user_id,invited_by) select g, x, me from unnest(members) x on conflict do nothing;
  foreach o in array members loop perform public.rt_ping(o,'ginvite',jsonb_build_object('g',g)); end loop;
  perform public.rt_ping(me,'group',jsonb_build_object('g',g));
  return g;
end $$;

create or replace function public.group_add(g uuid, members uuid[]) returns void language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid(); o uuid;
begin
  if me is null or not public.has_feature(me,'circles') then raise exception 'circles off'; end if;
  if not exists(select 1 from public.group_members where gid=g and user_id=me) then raise exception 'not a member'; end if;
  foreach o in array coalesce(members,'{}') loop if not public.is_friend(me,o) then raise exception 'not friends'; end if; end loop;
  if (select count(*) from public.group_members where gid=g) + (select count(*) from public.group_invites where gid=g) + coalesce(array_length(members,1),0) > 30 then raise exception 'too many'; end if;
  insert into public.group_invites(gid,user_id,invited_by)
    select g, x, me from unnest(members) x where not exists(select 1 from public.group_members m where m.gid=g and m.user_id=x) on conflict do nothing;
  foreach o in array coalesce(members,'{}') loop perform public.rt_ping(o,'ginvite',jsonb_build_object('g',g)); end loop;
  perform public.group_ping(g,'group',jsonb_build_object('g',g));
end $$;

-- invites waiting for me (not from people I blocked)
create or replace function public.group_invites_mine() returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare me uuid := auth.uid();
begin
  if me is null or not public.has_feature(me,'circles') then raise exception 'circles off'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id',g.id,'name',g.name,'color',g.color,'at',i.created_at,
      'by',(select jsonb_build_object('id',p.id,'first_name',p.first_name,'last_name',p.last_name,'handle',p.handle,'avatar',p.avatar) from public.profiles p where p.id=i.invited_by),
      'members',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'first_name',p.first_name,'handle',p.handle,'avatar',p.avatar) order by m.joined_at),'[]') from public.group_members m join public.profiles p on p.id=m.user_id where m.gid=g.id))
    order by i.created_at desc),'[]')
    from public.group_invites i join public.groups g on g.id=i.gid
    where i.user_id=me and not exists(select 1 from public.blocks b where b.blocker=me and b.blocked=i.invited_by));
end $$;

create or replace function public.group_accept(g uuid) returns void language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid();
begin
  if me is null or not public.has_feature(me,'circles') then raise exception 'circles off'; end if;
  delete from public.group_invites where gid=g and user_id=me;
  if not found then raise exception 'no invite'; end if;
  -- added_by is the person themselves, so no "added you" notification goes out
  insert into public.group_members(gid,user_id,added_by) values(g,me,me) on conflict do nothing;
  perform public.group_ping(g,'group',jsonb_build_object('g',g));
end $$;

create or replace function public.group_ignore(g uuid) returns void language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid();
begin
  if me is null then raise exception 'not signed in'; end if;
  delete from public.group_invites where gid=g and user_id=me;
  perform public.rt_ping(me,'group',jsonb_build_object('g',g));
end $$;

-- a member takes back an invite that hasn't been answered
create or replace function public.group_uninvite(g uuid, other uuid) returns void language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid();
begin
  if me is null or not exists(select 1 from public.group_members where gid=g and user_id=me) then raise exception 'not a member'; end if;
  delete from public.group_invites where gid=g and user_id=other;
  perform public.rt_ping(other,'group',jsonb_build_object('g',g));
  perform public.group_ping(g,'group',jsonb_build_object('g',g));
end $$;

-- group_list plus who's still invited
create or replace function public.group_list2() returns table(id uuid, name text, color text, owner uuid, members jsonb, unread bigint, last_at timestamptz, invited jsonb)
language plpgsql stable security definer set search_path to '' as $$
declare me uuid := auth.uid();
begin
  if me is null or not public.has_feature(me,'circles') then raise exception 'circles off'; end if;
  return query select l.id, l.name, l.color, l.owner, l.members, l.unread, l.last_at,
    (select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'first_name',p.first_name,'last_name',p.last_name,'handle',p.handle,'avatar',p.avatar) order by i.created_at),'[]')
       from public.group_invites i join public.profiles p on p.id=i.user_id where i.gid=l.id)
  from public.group_list() l;
end $$;

create or replace function public.circle_block(other uuid) returns void language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid();
begin
  if me is null then raise exception 'not signed in'; end if;
  if other is null or other=me then raise exception 'bad'; end if;
  if (select count(*) from public.blocks where blocker=me) >= 500 then raise exception 'too many'; end if;
  insert into public.blocks(blocker,blocked) values(me,other) on conflict do nothing;
  delete from public.friendships where lo=least(me,other) and hi=greatest(me,other);
  delete from public.shares where (sender=me and receiver=other) or (sender=other and receiver=me);
  delete from public.splan_members m using public.splans s where m.splan=s.id and
    ((s.owner=me and m.user_id=other) or (s.owner=other and m.user_id=me));
  delete from public.group_invites where (user_id=me and invited_by=other) or (user_id=other and invited_by=me);
  perform public.rt_ping(me,'friend','{}'::jsonb);
end $$;

create or replace function public.report_act(rid bigint, act text) returns text language plpgsql security definer set search_path to '' as $$
declare r public.reports;
begin
  if not public.is_admin() then raise exception 'not_admin' using errcode='42501'; end if;
  select * into r from public.reports where id=rid; if not found then raise exception 'not found'; end if;
  if act='dismiss' then update public.reports set status='dismissed', action_at=now() where id=rid;
  elsif act='remove' then
    delete from public.shares where id=r.share_id; delete from public.group_shares where id=r.gshare_id;
    update public.reports set status='removed', action_at=now() where id=rid;
  elsif act='ban' then
    if r.target is null then raise exception 'no target'; end if;
    insert into public.circle_bans(user_id,report_id) values(r.target,rid) on conflict do nothing;
    delete from public.shares where sender=r.target or receiver=r.target;
    delete from public.group_shares where sender=r.target;
    delete from public.group_members where user_id=r.target;
    delete from public.group_invites where user_id=r.target or invited_by=r.target;
    delete from public.friendships where r.target in (lo,hi);
    delete from public.splan_members m using public.splans s where m.splan=s.id and m.user_id=r.target and s.owner<>r.target;
    update public.reports set status='banned', action_at=now() where target=r.target and status='open';
    update public.reports set status='banned', action_at=now() where id=rid;
  elsif act='unban' then
    delete from public.circle_bans where user_id=r.target;
  else raise exception 'bad act'; end if;
  return act;
end $$;

-- notification for a new invite (same switch as other group notifications)
create or replace function public.push_t_ginvites() returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if new.invited_by is not null and new.invited_by<>new.user_id then
    perform public.push_add(new.user_id,new.invited_by,'groups','gi:'||new.gid,'You''re invited to a group',public.push_name(new.invited_by)||' invited you to '||(select name from public.groups where id=new.gid),jsonb_build_object('go','circles'));
  end if;
  return null;
exception when others then return null;
end $$;
revoke all on function public.push_t_ginvites() from public, anon, authenticated;
create or replace trigger push_ginvites after insert on public.group_invites for each row execute function public.push_t_ginvites();

do $$ declare f text; begin
  foreach f in array array['group_make(text,uuid[])','group_add(uuid,uuid[])','group_invites_mine()','group_accept(uuid)','group_ignore(uuid)','group_uninvite(uuid,uuid)','group_list2()','circle_block(uuid)','report_act(bigint,text)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;

create or replace function public.push_badge(uid uuid) returns int language sql stable security definer set search_path to '' as $$
  with c as (select array(select distinct x from public.push_devices d, unnest(d.cats) x where d.user_id=uid) a)
  select ((case when 'friends' = any(c.a) then (select count(*) from public.friendships f where uid in (f.lo,f.hi) and f.status='pending' and f.asker<>uid) else 0 end)
    + (case when c.a && array['shared','planners'] then (select count(*) from public.shares s where s.receiver=uid and s.seen_at is null) else 0 end)
    + (case when 'groups' = any(c.a) then (select count(*) from public.group_members m join public.group_shares s on s.gid=m.gid
        where m.user_id=uid and s.sender<>uid and s.created_at>m.seen_at and not exists(select 1 from public.blocks b where b.blocker=uid and b.blocked=s.sender))
      + (select count(*) from public.group_invites i where i.user_id=uid and not exists(select 1 from public.blocks b where b.blocker=uid and b.blocked=i.invited_by)) else 0 end))::int from c $$;
revoke all on function public.push_badge(uuid) from public, anon, authenticated;
