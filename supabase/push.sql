-- Circles notifications (applied to Supabase Dec 24 2026 as migrations circles_push_notifications*). Database triggers write a short text to
-- push_queue and post its random id to api/push.js, which sends it through Apple. Triggers never block or fail the change that set them off.
create extension if not exists pg_net with schema extensions;
create extension if not exists pg_cron with schema pg_catalog;

-- One row per phone or iPad that wants Circles notifications, with the kinds switched on in Settings > Notifications.
create table if not exists public.push_devices(
  token text primary key check (token ~ '^[0-9a-f]{64,200}$'),
  user_id uuid not null references auth.users(id) on delete cascade,
  cats text[] not null default '{}',
  updated_at timestamptz not null default now());
create index if not exists push_devices_user on public.push_devices(user_id);
-- Waiting notifications. The text is blanked as soon as it's handed to the sender.
create table if not exists public.push_queue(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  actor uuid, cat text not null, ckey text, title text, body text, data jsonb, chg jsonb,
  created_at timestamptz not null default now(), send_after timestamptz, posted_at timestamptz, claimed_at timestamptz);
create index if not exists push_queue_user on public.push_queue(user_id, created_at);
create index if not exists push_queue_ckey on public.push_queue(ckey) where ckey is not null;
create index if not exists push_queue_wait on public.push_queue(send_after) where posted_at is null;
alter table public.push_devices enable row level security;
alter table public.push_queue enable row level security;
revoke all on public.push_devices, public.push_queue from anon, authenticated;

create or replace function public.push_set(t text, c text[]) returns void language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid();
begin
  if me is null then raise exception 'not signed in'; end if;
  t := lower(t);
  if t is null or t !~ '^[0-9a-f]{64,200}$' then raise exception 'bad token'; end if;
  c := array(select distinct x from unnest(coalesce(c,'{}')) x where x in ('friends','shared','planners','groups','reactions','badge')); -- badge: this build clears the number on its icon, so it may be sent one
  if not exists(select 1 from public.push_devices where token=t) and (select count(*) from public.push_devices where user_id=me) >= 20 then
    delete from public.push_devices where token = (select token from public.push_devices where user_id=me order by updated_at limit 1);
  end if;
  insert into public.push_devices(token,user_id,cats) values(t,me,c)
    on conflict (token) do update set user_id=me, cats=excluded.cats, updated_at=now();
end $$;
create or replace function public.push_off(t text) returns void language sql security definer set search_path to '' as $$
  delete from public.push_devices where token=lower(t) and user_id=auth.uid() $$;

-- internal from here
create or replace function public.push_wants(uid uuid, act uuid, c text) returns boolean language sql stable security definer set search_path to '' as $$
  select uid is not null and uid is distinct from act
    and exists(select 1 from public.push_devices d where d.user_id=uid and c = any(d.cats))
    and public.has_feature(uid,'circles') and not public.blocked_either(uid,act) $$;
create or replace function public.push_name(uid uuid) returns text language sql stable security definer set search_path to '' as $$
  select coalesce((select coalesce(nullif(trim(first_name),''),'@'||handle) from public.profiles where id=uid),'Someone') $$;
create or replace function public.push_post(qid uuid) returns void language plpgsql security definer set search_path to '' as $$
begin
  update public.push_queue set posted_at=now() where id=qid and posted_at is null;
  if found then
    perform net.http_post(url := 'https://www.maxicalendar.com/api/push', body := jsonb_build_object('id', qid),
      headers := '{"Content-Type":"application/json"}'::jsonb, timeout_milliseconds := 15000);
  end if;
end $$;
-- k: the same thing (a request, a reaction) isn't announced twice within an hour
create or replace function public.push_add(uid uuid, act uuid, c text, k text, tt text, bb text, d jsonb) returns void language plpgsql security definer set search_path to '' as $$
declare q uuid;
begin
  if not public.push_wants(uid,act,c) then return; end if;
  if k is not null and exists(select 1 from public.push_queue where ckey=k and user_id=uid and created_at>now()-interval '1 hour') then return; end if;
  if (select count(*) from public.push_queue where user_id=uid and coalesce(ckey,'') not like 'sp:%' and created_at>now()-interval '1 hour') >= 60 then return; end if;
  insert into public.push_queue(user_id,actor,cat,ckey,title,body,data) values(uid,act,c,k,left(tt,120),left(bb,240),d) returning id into q;
  perform public.push_post(q);
end $$;

create or replace function public.push_clock(t timestamp) returns text language sql immutable set search_path to '' as $$
  select to_char(t,'FMHH12') || case when extract(minute from t)>0 then to_char(t,':MI') else '' end || case when extract(hour from t)<12 then 'a' else 'p' end $$;
-- "Sat 12p-4p", or "Sat, Jan 9 12p-4p" when it's more than a week off. Event times are the person's own clock, with no time zone.
create or replace function public.push_when(e jsonb) returns text language plpgsql stable set search_path to '' as $$
declare s timestamp; f timestamp; d text;
begin
  s := left(e->>'start',16)::timestamp; f := left(coalesce(e->>'end',e->>'start'),16)::timestamp;
  d := to_char(s, case when s < now()::timestamp - interval '1 day' or s > now()::timestamp + interval '6 days' then 'Dy, Mon FMDD' else 'Dy' end);
  if coalesce((e->>'allday')::boolean,false) then return d; end if;
  if coalesce((e->>'due')::boolean,false) then return 'due ' || d || ' ' || public.push_clock(s); end if;
  return d || ' ' || public.push_clock(s) || '-' || public.push_clock(f);
exception when others then return null;
end $$;
create or replace function public.push_ev(e jsonb) returns text language sql stable set search_path to '' as $$
  select left(coalesce(nullif(trim(e->>'title'),''),'Event'),120) || coalesce(' — ' || public.push_when(e),'') $$;
create or replace function public.push_thing(k text, p jsonb) returns text language sql immutable set search_path to '' as $$
  select case k when 'event' then 'event' when 'planner' then 'planner' else case when p->>'mode' in ('day','week','month') then p->>'mode' else 'plans' end end $$;

create or replace function public.push_t_friends() returns trigger language plpgsql security definer set search_path to '' as $$
declare o uuid := case when new.asker=new.lo then new.hi else new.lo end; h text;
begin
  if tg_op='INSERT' and new.status='pending' then
    select handle into h from public.profiles where id=new.asker;
    perform public.push_add(o,new.asker,'friends','ask:'||new.asker,'New friend request',public.push_name(new.asker)||coalesce(' (@'||h||')','')||' wants to be friends','{"go":"circles"}');
  elsif tg_op='UPDATE' and new.status='friends' and old.status='pending' then
    perform public.push_add(new.asker,o,'friends','yes:'||o,'You''re friends now! 🎉',public.push_name(o)||' accepted your friend request',jsonb_build_object('go','thread','id',o));
  end if;
  return null;
exception when others then return null;
end $$;
create or replace function public.push_react_icon(r text) returns text language sql immutable set search_path to '' as $$
  select case r when 'heart' then '❤️' when 'up' then '👍' when 'down' then '👎' when 'bang' then '‼️' when 'check' then '✅' when 'no' then '🚫' end $$;
-- "the Week of Dec 20th", "Friday, Dec 25th" or "December 2026"
create or replace function public.push_days(t text, p jsonb) returns text language plpgsql stable set search_path to '' as $$
declare d date;
begin
  d := left(p->>'from',10)::date;
  if d is null then return t; end if;
  if t like 'Week of %' then return 'the Week of ' || to_char(d,'Mon FMDDth'); end if;
  if p->>'from' = p->>'to' then return to_char(d,'FMDay, Mon FMDDth'); end if;
  return t;
exception when others then return t;
end $$;
-- Owner's format for one-on-one: "tilla (@tilla) sent you a message", then what it is. Planner invites keep their own line.
create or replace function public.push_t_shares() returns trigger language plpgsql security definer set search_path to '' as $$
declare w text := public.push_thing(new.kind,new.payload); n text; h text; who uuid; r text;
begin
  if tg_op='INSERT' then
    n := public.push_name(new.sender); select handle into h from public.profiles where id=new.sender;
    perform public.push_add(new.receiver,new.sender,case when new.payload ? 'live' then 'planners' else 'shared' end,null,
      n || case when new.payload ? 'live' then ' invited you to a planner' else coalesce(' (@'||h||')','')||' sent you a message' end,
      case when w='event' then public.push_ev(new.payload->'ev') when new.kind='days' then public.push_days(new.title,new.payload) else new.title end, jsonb_build_object('go','thread','id',new.sender));
  elsif new.reacts is distinct from old.reacts then
    who := new.receiver; r := new.reacts->>who::text;
    if r is not null and r is distinct from old.reacts->>who::text then
      perform public.push_add(new.sender,who,'reactions','re:'||new.id||who,public.push_name(who)||' reacted '||public.push_react_icon(r),'to your '||w,jsonb_build_object('go','thread','id',who));
    end if;
  end if;
  return null;
exception when others then return null;
end $$;
create or replace function public.push_t_gshares() returns trigger language plpgsql security definer set search_path to '' as $$
declare w text := public.push_thing(new.kind,new.payload); n text; g text; m record; x record; d jsonb := jsonb_build_object('go','thread','id','g:'||new.gid);
begin
  if tg_op='INSERT' then
    n := public.push_name(new.sender); select name into g from public.groups where id=new.gid;
    for m in select user_id from public.group_members where gid=new.gid and user_id<>new.sender loop
      perform public.push_add(m.user_id,new.sender,'groups',null,g,
        n || case when new.payload ? 'live' then ' invited everyone to '||new.title when w='event' then ' shared '||public.push_ev(new.payload->'ev') when w='planner' then ' shared a planner: '||new.title else ' shared their '||w end, d);
    end loop;
  elsif new.reacts is distinct from old.reacts then
    for x in select key, value from jsonb_each_text(new.reacts) loop
      if x.value is distinct from old.reacts->>x.key then
        perform public.push_add(new.sender,x.key::uuid,'reactions','re:'||new.id||x.key,public.push_name(x.key::uuid)||' reacted '||public.push_react_icon(x.value),'to your '||w,d);
      end if;
    end loop;
  end if;
  return null;
exception when others then return null;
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
create or replace function public.push_t_gmembers() returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if new.added_by is not null and new.added_by<>new.user_id then
    perform public.push_add(new.user_id,new.added_by,'groups','gm:'||new.gid,'You''re in a new group',public.push_name(new.added_by)||' added you to '||(select name from public.groups where id=new.gid),jsonb_build_object('go','thread','id','g:'||new.gid));
  end if;
  return null;
exception when others then return null;
end $$;
create or replace function public.push_t_smembers() returns trigger language plpgsql security definer set search_path to '' as $$
declare s record;
begin
  if new.status='joined' and (tg_op='INSERT' or old.status is distinct from 'joined') then
    select owner, name into s from public.splans where id=new.splan;
    if s.owner is distinct from new.user_id then
      perform public.push_add(s.owner,new.user_id,'planners','sj:'||new.splan||new.user_id,public.push_name(new.user_id)||' joined your planner',s.name,jsonb_build_object('go','planner','id',new.splan));
    end if;
  end if;
  return null;
exception when others then return null;
end $$;
-- A change in a shared planner goes out as soon as it's saved (owner, Dec 28 2026: they used to wait 2 minutes and felt late). Changes by the
-- same person within 5 minutes of each other share data.c, so on the phone the newest replaces the last ("Maya made 3 changes") instead of
-- piling up; data.q = no sound, when the last one was under a minute ago.
create or replace function public.push_t_splans() returns trigger language plpgsql security definer set search_path to '' as $$
declare act uuid := new.updated_by; c jsonb; m record; q record; k text; v jsonb; cur jsonb; n int; o jsonb; nm text; b text; dy text; nid uuid;
begin
  if act is null or new.doc is not distinct from old.doc then return null; end if;
  if not exists(select 1 from public.splan_members sm where sm.splan=new.id and sm.status='joined' and public.push_wants(sm.user_id,act,'planners')) then return null; end if;
  with a as (select e->>'id' i, e - 'by' e from jsonb_array_elements(coalesce(old.doc->'events','[]')) e where e ? 'id'),
       b as (select e->>'id' i, e - 'by' e from jsonb_array_elements(coalesce(new.doc->'events','[]')) e where e ? 'id'),
       z as (select coalesce(a.i,b.i) i, case when a.i is null then 'add' when b.i is null then 'del' else 'edit' end o, coalesce(b.e,a.e) e
             from a full join b on a.i=b.i where a.e is distinct from b.e limit 200)
  select jsonb_object_agg(i, jsonb_build_object('o',z.o,'e',jsonb_build_object('title',left(e->>'title',120),'start',e->'start','end',e->'end','due',e->'due','allday',e->'allday'))) into c from z;
  if (new.doc->'todos') is distinct from (old.doc->'todos') then c := coalesce(c,'{}') || '{"~todo":{"o":"todo"}}'; end if;
  if c is null then return null; end if;
  nm := public.push_name(act);
  for m in select user_id from public.splan_members where splan=new.id and status='joined' loop
    if not public.push_wants(m.user_id,act,'planners') then continue; end if;
    if (select count(*) from public.push_queue where user_id=m.user_id and ckey like 'sp:%' and created_at>now()-interval '1 hour') >= 60 then continue; end if;
    select id, chg, data, created_at into q from public.push_queue where ckey='sp:'||new.id||act and user_id=m.user_id and chg is not null
      and created_at>now()-interval '5 minutes' order by created_at desc limit 1 for update;
    cur := c;
    if found then
      cur := q.chg;
      for k, v in select * from jsonb_each(c) loop
        if cur->k->>'o'='add' and v->>'o'='del' then cur := cur - k;
        elsif cur->k->>'o'='add' then cur := cur || jsonb_build_object(k, v || '{"o":"add"}');
        else cur := cur || jsonb_build_object(k, v); end if;
      end loop;
      update public.push_queue set chg=null where id=q.id;
    end if;
    select count(*) into n from jsonb_object_keys(cur);
    if n<2 then
      select value into o from jsonb_each(case when n=0 then c else cur end) limit 1; -- n=0: added, then removed again
      b := nm || case o->>'o' when 'add' then ' added '||public.push_ev(o->'e') when 'edit' then ' changed '||public.push_ev(o->'e') when 'del' then ' removed '||coalesce(o->'e'->>'title','an event') else ' updated the to-dos' end;
    else b := nm||' made '||n||' changes'; end if;
    -- a single change also carries its day, so a tap opens the planner right there
    dy := case when n<2 and o->>'o' in ('add','edit') then substring(o->'e'->>'start' from '^\d{4}-\d{2}-\d{2}') end;
    nid := gen_random_uuid();
    insert into public.push_queue(id,user_id,actor,cat,ckey,title,body,chg,data)
      values(nid,m.user_id,act,'planners','sp:'||new.id||act,left(new.name,120),left(b,240),cur,
        jsonb_build_object('go','planner','id',new.id,'day',dy,'c',coalesce(q.data->>'c',nid::text),'q',coalesce(q.created_at>now()-interval '1 minute',false)));
    perform public.push_post(nid);
  end loop;
  return null;
exception when others then return null;
end $$;
-- Tidying only (nothing waits here any more): forgets what changed after 5 minutes and old rows after 2 days.
create or replace function public.push_flush() returns void language sql security definer set search_path to '' as $$
  update public.push_queue set chg=null where chg is not null and created_at < now()-interval '5 minutes';
  delete from public.push_queue where created_at < now()-interval '2 days' $$;

-- The number on the app icon: requests and unseen shares, for the kinds this person has on. icSync() in index.html counts the same way.
create or replace function public.push_badge(uid uuid) returns int language sql stable security definer set search_path to '' as $$
  with c as (select array(select distinct x from public.push_devices d, unnest(d.cats) x where d.user_id=uid) a)
  select ((case when 'friends' = any(c.a) then (select count(*) from public.friendships f where uid in (f.lo,f.hi) and f.status='pending' and f.asker<>uid) else 0 end)
    + (case when c.a && array['shared','planners'] then (select count(*) from public.shares s where s.receiver=uid and s.seen_at is null) else 0 end)
    + (case when 'groups' = any(c.a) then (select count(*) from public.group_members m join public.group_shares s on s.gid=m.gid
        where m.user_id=uid and s.sender<>uid and s.created_at>m.seen_at and not exists(select 1 from public.blocks b where b.blocker=uid and b.blocked=s.sender))
      + (select count(*) from public.group_invites i where i.user_id=uid and not exists(select 1 from public.blocks b where b.blocker=uid and b.blocked=i.invited_by)) else 0 end))::int from c $$;
-- Called by api/push.js. The id is random and only the database and that function ever see it; each one can be picked up once.
create or replace function public.push_claim(qid uuid) returns jsonb language plpgsql security definer set search_path to '' as $$
declare q public.push_queue; t jsonb;
begin
  select * into q from public.push_queue where id=qid and posted_at is not null and claimed_at is null and created_at>now()-interval '1 hour' for update;
  if not found then return null; end if;
  select jsonb_agg(token) into t from public.push_devices where user_id=q.user_id and q.cat = any(cats);
  update public.push_queue set claimed_at=now(), title=null, body=null where id=qid;
  if t is null then return null; end if;
  return jsonb_build_object('tokens',t,'title',q.title,'body',q.body,'data',q.data,'badge',public.push_badge(q.user_id),
    'btokens',(select coalesce(jsonb_agg(token),'[]') from public.push_devices where user_id=q.user_id and 'badge' = any(cats)));
end $$;
-- Apple says these devices are gone (app deleted, or notifications off for good).
create or replace function public.push_gone(qid uuid, t text[]) returns void language sql security definer set search_path to '' as $$
  delete from public.push_devices d using public.push_queue q where q.id=qid and q.claimed_at>now()-interval '10 minutes' and d.user_id=q.user_id and d.token = any(t) $$;

do $$ declare f text; begin
  for f in select p.oid::regprocedure::text from pg_proc p where p.pronamespace='public'::regnamespace and p.proname like 'push\_%' loop
    execute 'revoke all on function '||f||' from public, anon, authenticated'; end loop; end $$;
grant execute on function public.push_set(text,text[]), public.push_off(text) to authenticated;
grant execute on function public.push_claim(uuid), public.push_gone(uuid,text[]) to anon;

create or replace trigger push_friends after insert or update on public.friendships for each row execute function public.push_t_friends();
create or replace trigger push_shares after insert or update of reacts on public.shares for each row execute function public.push_t_shares();
create or replace trigger push_gshares after insert or update of reacts on public.group_shares for each row execute function public.push_t_gshares();
create or replace trigger push_ginvites after insert on public.group_invites for each row execute function public.push_t_ginvites();
create or replace trigger push_gmembers after insert on public.group_members for each row execute function public.push_t_gmembers();
create or replace trigger push_smembers after insert or update of status on public.splan_members for each row execute function public.push_t_smembers();
create or replace trigger push_splans after update of doc on public.splans for each row execute function public.push_t_splans();
select cron.schedule('push-flush','* * * * *','select public.push_flush()');
