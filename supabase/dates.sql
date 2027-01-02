-- Suggest a date (Circles groups, Dec 28 2026). A suggestion is a group_shares row of kind 'date':
--   payload = {ev:{title,start,end,tz,loc?}, ans:{<uid>:'yes'|'maybe'|'no'|'wait'}, alts:[{id,by,start,end,tz,ok:[uid…]}], v:<changes to the date>}
-- The sender is the host. Only the date_* functions write these rows; start/end are clock times in tz. Only invited people see one.
alter table public.group_shares drop constraint if exists group_shares_kind_check;
alter table public.group_shares add constraint group_shares_kind_check check (kind in ('event','days','planner','date'));

-- group_send can't make one: date_make() sets this flag for its own transaction only
create or replace function public.date_guard() returns trigger language plpgsql set search_path to '' as $$
begin
  if new.kind='date' and coalesce(current_setting('maxi.date',true),'')<>'1' then raise exception 'bad kind'; end if;
  return new;
end $$;
create or replace trigger date_guard before insert on public.group_shares for each row execute function public.date_guard();
-- date_* send their own notifications
create or replace trigger push_gshares after insert or update of reacts on public.group_shares for each row when (new.kind <> 'date') execute function public.push_t_gshares();

-- checked start, end and time zone
create or replace function public.date_time(e jsonb) returns jsonb language plpgsql stable set search_path to '' as $$
declare s text := e->>'start'; f text := e->>'end'; z text := e->>'tz'; a timestamp; b timestamp;
begin
  if s is null or f is null or s !~ '^\d{4}-\d\d-\d\dT\d\d:\d\d$' or f !~ '^\d{4}-\d\d-\d\dT\d\d:\d\d$' then raise exception 'bad date'; end if;
  a := s::timestamp; b := f::timestamp;
  if b<=a or b>a+interval '14 days' or a<now()::timestamp-interval '2 days' or a>now()::timestamp+interval '3 years' then raise exception 'bad date'; end if;
  if z is not null and (length(z)>=60 or not exists(select 1 from pg_catalog.pg_timezone_names n where n.name=z)) then z := null; end if;
  return jsonb_strip_nulls(jsonb_build_object('start',s,'end',f,'tz',z));
end $$;
-- the row, locked, if this person was invited and is still in the group
create or replace function public.date_row(sid uuid) returns public.group_shares language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid(); r public.group_shares;
begin
  if me is null or not public.has_feature(me,'circles') then raise exception 'circles off'; end if;
  select s.* into r from public.group_shares s join public.group_members m on m.gid=s.gid and m.user_id=me where s.id=sid and s.kind='date' for update of s;
  if not found or not (r.payload->'ans' ? me::text) then raise exception 'not found'; end if;
  return r;
end $$;
-- "Pharm study night — Sat 1p-3p" on the receiver's clock
create or replace function public.date_text(e jsonb, uid uuid) returns text language plpgsql stable security definer set search_path to '' as $$
begin
  return public.push_ev(public.push_loc(e,uid));
exception when others then return public.push_ev(e);
end $$;
create or replace function public.date_push(r public.group_shares, act uuid, uid uuid, k text, a text, e jsonb, z text) returns void language plpgsql security definer set search_path to '' as $$
begin
  if uid is null or uid=act or not exists(select 1 from public.group_members where gid=r.gid and user_id=uid) then return; end if;
  perform public.push_add(uid,act,'groups',k,(select name from public.groups where id=r.gid),
    public.push_name(act)||a||case when e is null then left(r.title,80) else public.date_text(e,uid) end||z,jsonb_build_object('go','thread','id','g:'||r.gid));
exception when others then null;
end $$;

create or replace function public.date_make(g uuid, ev jsonb, who uuid[]) returns uuid language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid(); nid uuid; t text := left(trim(coalesce(ev->>'title','')),80); l text := left(trim(coalesce(ev->>'loc','')),200); e jsonb; a jsonb; r public.group_shares; u uuid;
begin
  if me is null or not public.has_feature(me,'circles') then raise exception 'circles off'; end if;
  if not exists(select 1 from public.group_members where gid=g and user_id=me) then raise exception 'not a member'; end if;
  if t='' then raise exception 'name needed'; end if;
  if public.bad_text(l) then raise exception 'bad_text' using errcode='22023'; end if;
  if (select count(*) from public.group_shares where sender=me and created_at>now()-interval '1 day')>=200 then raise exception 'too many'; end if;
  e := public.date_time(ev) || jsonb_build_object('title',t) || case when l='' then '{}'::jsonb else jsonb_build_object('loc',l) end;
  select jsonb_object_agg(user_id::text,'wait') into a from public.group_members where gid=g and user_id<>me and user_id = any(who);
  if a is null then raise exception 'nobody invited'; end if;
  perform set_config('maxi.date','1',true);
  insert into public.group_shares(gid,sender,kind,title,payload) values(g,me,'date',t,
    jsonb_build_object('ev',e,'ans',a||jsonb_build_object(me::text,'yes'),'alts','[]'::jsonb,'v',1)) returning * into r;
  perform set_config('maxi.date','',true);
  update public.group_members set seen_at=now() where gid=g and user_id=me;
  for u in select k::uuid from jsonb_object_keys(a) k loop perform public.date_push(r,me,u,null,' suggested a date: ',e,''); end loop;
  return r.id;
end $$;
create or replace function public.date_answer(sid uuid, a text) returns void language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid(); r public.group_shares := public.date_row(sid);
begin
  if a is null or a not in ('yes','maybe','no') then raise exception 'bad answer'; end if;
  if r.payload->'ans'->>me::text = a then return; end if;
  update public.group_shares s set payload=jsonb_set(s.payload,array['ans',me::text],to_jsonb(a)) where s.id=sid;
  perform public.group_ping(r.gid,'gshare',jsonb_build_object('g',r.gid));
  perform public.date_push(r,me,r.sender,'da:'||sid||me||a,case a when 'yes' then ' accepted ' when 'maybe' then ' said maybe to ' else ' can''t make ' end,null,'');
end $$;
-- another date: counts as "can't make the first one" unless they had already accepted it or said maybe
create or replace function public.date_alt(sid uuid, ev jsonb) returns void language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid(); r public.group_shares := public.date_row(sid); e jsonb := public.date_time(ev); al jsonb := r.payload->'alts'; u uuid; p jsonb;
begin
  if r.sender=me then raise exception 'host'; end if;
  if e->>'start'=r.payload->'ev'->>'start' and e->>'end'=r.payload->'ev'->>'end' then raise exception 'same date'; end if;
  if jsonb_array_length(al)>=12 or (select count(*) from jsonb_array_elements(al) x where x->>'by'=me::text)>=3 then raise exception 'too many'; end if;
  p := jsonb_set(r.payload,'{alts}',al||jsonb_build_array(e||jsonb_build_object('id',left(gen_random_uuid()::text,8),'by',me,'ok',jsonb_build_array(me))));
  if p->'ans'->>me::text='wait' then p := jsonb_set(p,array['ans',me::text],'"no"'); end if;
  update public.group_shares s set payload=p where s.id=sid;
  perform public.group_ping(r.gid,'gshare',jsonb_build_object('g',r.gid));
  for u in select k::uuid from jsonb_object_keys(p->'ans') k loop
    perform public.date_push(r,me,u,null,' suggested another date: ',e||jsonb_build_object('title',r.title),''); end loop;
end $$;
-- "Works for me" on another date, on or off. Taking back your own suggestion's last yes removes it.
create or replace function public.date_ok(sid uuid, alt text, works boolean) returns void language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid(); r public.group_shares := public.date_row(sid); al jsonb;
begin
  select coalesce(jsonb_agg(x order by i) filter (where jsonb_array_length(x->'ok')>0),'[]') into al from (
    select i, case when x->>'id'=alt then jsonb_set(x,'{ok}',((x->'ok') - me::text) || case when works then jsonb_build_array(me) else '[]'::jsonb end) else x end x
    from jsonb_array_elements(r.payload->'alts') with ordinality t(x,i)) q;
  update public.group_shares s set payload=jsonb_set(s.payload,'{alts}',al) where s.id=sid;
  perform public.group_ping(r.gid,'gshare',jsonb_build_object('g',r.gid));
end $$;
-- Host only: switch to a suggested date (alt), or to one they typed (ev). People it works for are in; everyone else is asked again.
create or replace function public.date_set(sid uuid, alt text, ev jsonb) returns void language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid(); r public.group_shares := public.date_row(sid); x jsonb; e jsonb; a jsonb; u uuid; p jsonb;
begin
  if r.sender<>me then raise exception 'not the host'; end if;
  if alt is not null then select y into x from jsonb_array_elements(r.payload->'alts') y where y->>'id'=alt; if x is null then raise exception 'not found'; end if; end if;
  e := public.date_time(coalesce(x,ev));
  if e->>'start'=r.payload->'ev'->>'start' and e->>'end'=r.payload->'ev'->>'end' and e->>'tz' is not distinct from r.payload->'ev'->>'tz' then return; end if;
  select jsonb_object_agg(k, case when k=me::text or coalesce(x->'ok' ? k,false) then 'yes' else 'wait' end) into a from jsonb_object_keys(r.payload->'ans') k;
  p := r.payload || jsonb_build_object('ev',((r.payload->'ev') - 'tz')||e,'ans',a,'v',(r.payload->>'v')::int+1,
    'alts',(select coalesce(jsonb_agg(y),'[]') from jsonb_array_elements(r.payload->'alts') y where y->>'id' is distinct from alt));
  update public.group_shares s set payload=p where s.id=sid;
  perform public.group_ping(r.gid,'gshare',jsonb_build_object('g',r.gid));
  for u in select k::uuid from jsonb_object_keys(a) k loop
    perform public.date_push(r,me,u,null,' moved it: ',p->'ev',case when a->>u::text='wait' then '. Does it work for you?' else '' end); end loop;
end $$;
create or replace function public.date_cancel(sid uuid) returns void language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid(); r public.group_shares := public.date_row(sid); u uuid;
begin
  if r.sender<>me then raise exception 'not the host'; end if;
  delete from public.group_shares s where s.id=sid;
  for u in select key::uuid from jsonb_each_text(r.payload->'ans') where value<>'no' loop perform public.date_push(r,me,u,null,' cancelled ',null,''); end loop;
end $$;
-- What the calendar should hold: everything I've accepted from 60 days back on, plus how the ones already on my calendar (have) stand.
-- p is the whole suggestion, so an event on the calendar can show who's coming.
-- st: yes / maybe / no / wait, 'gone' = cancelled, 'left' = I'm no longer in that group (the event stays mine)
create or replace function public.date_mine(have uuid[]) returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare me uuid := auth.uid();
begin
  if me is null or not public.has_feature(me,'circles') then raise exception 'circles off'; end if;
  return (select coalesce(jsonb_agg(x),'[]') from (
    select jsonb_build_object('id',s.id,'g',s.gid,'st',s.payload->'ans'->>me::text,'ev',s.payload->'ev','color',g.color,'host',s.sender=me,'sender',s.sender,'p',s.payload,'at',s.created_at) x
      from public.group_members m join public.groups g on g.id=m.gid join public.group_shares s on s.gid=m.gid
      where m.user_id=me and s.kind='date' and s.payload->'ans' ? me::text
        and ((s.payload->'ans'->>me::text='yes' and s.payload->'ev'->>'start' > to_char(now()-interval '60 days','YYYY-MM-DD')) or s.id = any(have))
    union all
    select jsonb_build_object('id',h,'st',case when exists(select 1 from public.group_shares s where s.id=h) then 'left' else 'gone' end)
      from unnest((coalesce(have,'{}'))[1:500]) h
      where not exists(select 1 from public.group_shares s join public.group_members m on m.gid=s.gid and m.user_id=me where s.id=h and s.payload->'ans' ? me::text)) q);
end $$;

-- People who weren't invited don't see it, and it doesn't count as new for them (patches the live versions in place)
do $$ declare d text; n text; begin
  d := pg_get_functiondef('public.group_thread(uuid)'::regprocedure);
  if d not like '%s.kind<>''date''%' then
    n := replace(d,'where s.gid=g and not exists(','where s.gid=g and (s.kind<>''date'' or s.payload->''ans'' ? me::text) and not exists(');
    if n=d then raise exception 'group_thread not patched'; end if; execute n; end if;
  d := pg_get_functiondef('public.group_list()'::regprocedure);
  if d not like '%s.kind<>''date''%' then
    n := replace(d,'s.created_at>m.seen_at and not exists(','s.created_at>m.seen_at and (s.kind<>''date'' or s.payload->''ans'' ? me::text) and not exists(');
    if n=d then raise exception 'group_list not patched'; end if; execute n; end if;
  d := pg_get_functiondef('public.push_badge(uuid)'::regprocedure);
  if d not like '%s.kind<>''date''%' then
    n := replace(d,'s.created_at>m.seen_at and not exists(','s.created_at>m.seen_at and (s.kind<>''date'' or s.payload->''ans'' ? uid::text) and not exists(');
    if n=d then raise exception 'push_badge not patched'; end if; execute n; end if;
end $$;

do $$ declare f text; begin
  for f in select p.oid::regprocedure::text from pg_proc p where p.pronamespace='public'::regnamespace and p.proname like 'date\_%' loop
    execute 'revoke all on function '||f||' from public, anon, authenticated'; end loop; end $$;
grant execute on function public.date_make(uuid,jsonb,uuid[]), public.date_answer(uuid,text), public.date_alt(uuid,jsonb), public.date_ok(uuid,text,boolean),
  public.date_set(uuid,text,jsonb), public.date_cancel(uuid), public.date_mine(uuid[]) to authenticated;
