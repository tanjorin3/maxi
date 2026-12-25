-- Maxi: safe saving and automatic backups (Dec 25 2026). Keep this file the same as the database.
--
-- Why: an old Maxi page, open since before Maxi learned to merge, woke up and saved its weeks-old planner over the
-- whole account. Now the account itself refuses that, whatever version of Maxi is asking, and keeps earlier copies.
--
--  * planner_docs.rev      goes up by one on every change. New versions of Maxi save through state_save(), which only
--                          accepts a copy built on the newest rev. Two devices can never overwrite each other.
--  * planner_history       earlier copies, 30 days. Written by the trigger, so no version of Maxi can skip it.
--  * doc_guard()           refuses a planner from an older Maxi (a direct write) if it would drop three or more
--                          things, or a whole section. That Maxi keeps its own copy and tries again after it updates.

alter table public.planner_docs add column if not exists rev bigint not null default 1;

create table if not exists public.planner_history(
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  key text not null,
  v text not null,
  why text not null default 'save',   -- save: routine · drop: things were removed · device: a device's own copy before it was replaced
  at timestamptz not null default now()
);
create index if not exists planner_history_who on public.planner_history(user_id, key, at desc);
alter table public.planner_history enable row level security;
revoke all on public.planner_history from public, anon, authenticated;

-- Text to JSON that copes with half an emoji or a stray null character (JSON.stringify can write both, jsonb refuses them).
create or replace function public.to_j(t text) returns jsonb
language plpgsql immutable set search_path to '' as $$
begin
  return t::jsonb;
exception when others then
  begin return regexp_replace(t, '\\u(0000|d[89a-f][0-9a-f]{2})', '', 'gi')::jsonb; exception when others then return null; end;
end $$;

-- Every thing in a planner that a person would miss, as a list of ids.
create or replace function public.state_ids(j jsonb) returns text[]
language sql immutable set search_path to '' as $$
  select coalesce(array_agg(distinct x), '{}') from (
    select k || ':' || (e->>'id') x
      from unnest(array['events','habits','projects','goals','subs','labels','sets','cals']) k,
           jsonb_array_elements(case when jsonb_typeof(j->k)='array' then j->k else '[]' end) e
      where jsonb_typeof(e)='object'
    union all
    select 'td:' || coalesce(t->>'i', t->>'t')
      from jsonb_each(case when jsonb_typeof(j->'days')='object' then j->'days' else '{}' end) d,
           jsonb_array_elements(case when jsonb_typeof(d.value->'todo')='array' then d.value->'todo' else '[]' end) t
      where coalesce(t->>'t','') <> ''
  ) q where x is not null
$$;

create or replace function public.history_prune(u uuid, k text) returns void
language plpgsql security definer set search_path to '' as $$
begin
  delete from public.planner_history where user_id=u and key=k and at < now()-interval '30 days';
  -- routine copies: all of the last 2 days, then the last one of each day
  delete from public.planner_history h where h.user_id=u and h.key=k and h.why='save' and h.at < now()-interval '2 days'
    and exists(select 1 from public.planner_history n where n.user_id=u and n.key=k and n.at>h.at and n.at::date=h.at::date);
  delete from public.planner_history where id in (
    select id from public.planner_history where user_id=u and key=k order by at desc offset (case when k='state' then 300 else 10 end));
end $$;

create or replace function public.doc_guard() returns trigger
language plpgsql security definer set search_path to '' as $$
declare o jsonb; n jsonb; lost int := 0; last timestamptz; rpc boolean; a int; b int;
begin
  if tg_op='INSERT' then
    new.rev := 1;
    if new.key='state' and jsonb_typeof(public.to_j(new.v)->'events') is distinct from 'array' then raise exception 'not a planner'; end if;
    return new;
  end if;
  new.rev := old.rev + 1;
  if new.v = old.v then return new; end if;
  select max(at) into last from public.planner_history where user_id=old.user_id and key=old.key and why<>'device';
  if new.key='state' then
    n := public.to_j(new.v);
    if jsonb_typeof(n->'events') is distinct from 'array' then raise exception 'not a planner'; end if;
    begin o := public.to_j(old.v); exception when others then o := '{}'; end;
    if o->>'sample' = 'true' then return new; end if;
    select count(*) into lost from unnest(public.state_ids(o)) x where not (x = any(public.state_ids(n)));
    rpc := coalesce(current_setting('maxi.save', true),'') = 'rpc';
    if not rpc and coalesce(auth.role(),'')='authenticated' and (lost >= 3
        or exists(select 1 from jsonb_object_keys(o) k where k<>'sample' and not n ? k)) then
      raise exception 'stale_copy' using hint='This copy of Maxi is out of date. Reload to update.';
    end if;
    if lost >= 3 or last is null or last < now()-interval '10 minutes' or (lost > 0 and last < now()-interval '1 minute') then
      insert into public.planner_history(user_id,key,v,why) values(old.user_id,old.key,old.v,case when lost>0 then 'drop' else 'save' end);
      perform public.history_prune(old.user_id,old.key);
    end if;
  elsif new.key like 'ink\_%' then
    -- handwriting: keep the page as it was when strokes go away
    begin
      o := public.to_j(old.v); n := public.to_j(new.v);
      a := jsonb_array_length(case when jsonb_typeof(o)='array' then o else coalesce(o->'s','[]') end);
      b := jsonb_array_length(case when jsonb_typeof(n)='array' then n else coalesce(n->'s','[]') end);
    exception when others then a := 1; b := 0; end;
    if b < a and (last is null or last < now()-interval '10 minutes' or a-b >= 10) then
      insert into public.planner_history(user_id,key,v,why) values(old.user_id,old.key,old.v,'drop');
      perform public.history_prune(old.user_id,old.key);
    end if;
  end if;
  return new;
end $$;
create or replace trigger doc_guard before insert or update on public.planner_docs for each row execute function public.doc_guard();

-- The planner with its rev.
create or replace function public.state_get() returns jsonb
language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('v',v,'rev',rev) from public.planner_docs where user_id=(select auth.uid()) and key='state'
$$;

-- Saves only if nobody else saved since `base`. Otherwise answers with the newer copy so Maxi can merge and try again.
create or replace function public.state_save(p_v text, p_base bigint) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare u uuid := auth.uid(); d public.planner_docs; r bigint;
begin
  if u is null then raise exception 'not signed in'; end if;
  if length(p_v) > 5000000 then raise exception 'too big'; end if;
  select * into d from public.planner_docs where user_id=u and key='state' for update;
  if not found then
    insert into public.planner_docs(user_id,key,v,updated_at) values(u,'state',p_v,now()) on conflict do nothing returning rev into r;
    if r is not null then return jsonb_build_object('ok',true,'rev',r); end if;
    select * into d from public.planner_docs where user_id=u and key='state' for update;
  end if;
  if d.v = p_v then return jsonb_build_object('ok',true,'rev',d.rev); end if;
  if d.rev is distinct from p_base then return jsonb_build_object('ok',false,'v',d.v,'rev',d.rev); end if;
  perform set_config('maxi.save','rpc',true);
  update public.planner_docs set v=p_v, updated_at=now() where user_id=u and key='state' returning rev into r;
  perform set_config('maxi.save','',true);
  return jsonb_build_object('ok',true,'rev',r);
end $$;

-- A device's own copy, kept before Maxi replaces it with an account copy that's missing things.
create or replace function public.state_keep(p_v text) returns void
language plpgsql security definer set search_path to '' as $$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'not signed in'; end if;
  if length(p_v) > 5000000 or jsonb_typeof(public.to_j(p_v)->'events') is distinct from 'array' then raise exception 'not a planner'; end if;
  if (select count(*) from public.planner_history where user_id=u and why='device' and at>now()-interval '1 day') >= 20 then return; end if;
  if exists(select 1 from public.planner_history where user_id=u and key='state' and v=p_v) then return; end if;
  insert into public.planner_history(user_id,key,v,why) values(u,'state',p_v,'device');
  perform public.history_prune(u,'state');
end $$;

create or replace function public.backup_list() returns jsonb
language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',id,'at',at,'why',why,
      'events',jsonb_array_length(coalesce(public.to_j(v)->'events','[]')),
      'habits',jsonb_array_length(coalesce(public.to_j(v)->'habits','[]')),
      'gone',(select count(*) from unnest(public.state_ids(public.to_j(v))) x where not (x = any(cur.ids)))) order by at desc),'[]')
  from (select * from public.planner_history where user_id=(select auth.uid()) and key='state' order by at desc limit 100) h,
       (select public.state_ids(coalesce((select public.to_j(v) from public.planner_docs where user_id=(select auth.uid()) and key='state'),'{}')) ids) cur
$$;

create or replace function public.backup_get(p_id bigint) returns text
language sql stable security definer set search_path to '' as $$
  select v from public.planner_history where id=p_id and user_id=(select auth.uid()) and key='state'
$$;

-- "Erase everything" means everything, backups included.
create or replace function public.backup_clear() returns void
language sql security definer set search_path to '' as $$
  delete from public.planner_history where user_id=(select auth.uid())
$$;

revoke execute on function public.to_j(text), public.state_ids(jsonb), public.history_prune(uuid,text), public.doc_guard(),
  public.state_get(), public.state_save(text,bigint), public.state_keep(text), public.backup_list(), public.backup_get(bigint), public.backup_clear()
  from public, anon, authenticated;
grant execute on function public.state_get(), public.state_save(text,bigint), public.state_keep(text), public.backup_list(), public.backup_get(bigint), public.backup_clear() to authenticated;

-- Handwriting pages: same rule as state_save, one page at a time. The page adds both sides' strokes together on a mismatch.
create or replace function public.ink_save(p_key text, p_v text, p_base bigint) returns jsonb
language plpgsql security definer set search_path to '' as $$
declare u uuid := auth.uid(); d public.planner_docs; r bigint;
begin
  if u is null then raise exception 'not signed in'; end if;
  if p_key not like 'ink\_%' or length(p_key) > 80 or length(p_v) > 5000000 then raise exception 'bad page'; end if;
  select * into d from public.planner_docs where user_id=u and key=p_key for update;
  if not found then
    insert into public.planner_docs(user_id,key,v,updated_at) values(u,p_key,p_v,now()) on conflict do nothing returning rev into r;
    if r is not null then return jsonb_build_object('ok',true,'rev',r); end if;
    select * into d from public.planner_docs where user_id=u and key=p_key for update;
  end if;
  if d.v = p_v then return jsonb_build_object('ok',true,'rev',d.rev); end if;
  if d.rev is distinct from p_base then return jsonb_build_object('ok',false,'v',d.v,'rev',d.rev); end if;
  update public.planner_docs set v=p_v, updated_at=now() where user_id=u and key=p_key returning rev into r;
  return jsonb_build_object('ok',true,'rev',r);
end $$;
revoke execute on function public.ink_save(text,text,bigint) from public, anon, authenticated;
grant execute on function public.ink_save(text,text,bigint) to authenticated;
