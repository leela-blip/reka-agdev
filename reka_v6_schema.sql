-- REKA Planner v6 migration. Run after the existing v5 schema in Supabase SQL Editor.
-- Members may UPDATE assigned trials, but only admins may INSERT or DELETE trials.

create or replace function public.reka_can_update(k text, tid text) returns boolean
language sql stable security definer set search_path=public as $$
 select exists(select 1 from public.reka_access a where a.user_id=auth.uid() and (
   a.role='admin' or (a.role='member' and k in ('tasks','observations','trials')
   and (tid is null or a.trials is null or tid=any(a.trials))))) $$;
create or replace function public.reka_can_insert(k text, tid text) returns boolean
language sql stable security definer set search_path=public as $$
 select exists(select 1 from public.reka_access a where a.user_id=auth.uid() and (
   a.role='admin' or (a.role='member' and k in ('tasks','observations')
   and (tid is null or a.trials is null or tid=any(a.trials))))) $$;
create or replace function public.reka_can_delete(k text, tid text) returns boolean
language sql stable security definer set search_path=public as $$
 select public.reka_role()='admin' and public.reka_can_see(tid) $$;

drop policy if exists "records insert" on public.reka_records;
drop policy if exists "records update" on public.reka_records;
drop policy if exists "records delete" on public.reka_records;
create policy "records insert v6" on public.reka_records for insert to authenticated
 with check(public.reka_can_insert(kind,trial_id));
create policy "records update v6" on public.reka_records for update to authenticated
 using(public.reka_can_update(kind,trial_id)) with check(public.reka_can_update(kind,trial_id));
create policy "records delete v6" on public.reka_records for delete to authenticated
 using(public.reka_can_delete(kind,trial_id));

-- Immutable audit trail for record creation, edits and deletion.
create table if not exists public.reka_audit(
 id bigint generated always as identity primary key,
 record_id text not null, kind text not null, trial_id text,
 action text not null check(action in ('INSERT','UPDATE','DELETE')),
 actor_id uuid, actor_email text, actor_name text,
 before_data jsonb, after_data jsonb, changed_at timestamptz not null default now()
);
create index if not exists reka_audit_time_idx on public.reka_audit(changed_at desc);
create index if not exists reka_audit_trial_idx on public.reka_audit(trial_id,changed_at desc);
create or replace function public.reka_audit_record() returns trigger language plpgsql security definer set search_path=public as $$
declare u record; begin
 select email into u from auth.users where id=auth.uid();
 insert into public.reka_audit(record_id,kind,trial_id,action,actor_id,actor_email,actor_name,before_data,after_data)
 values(coalesce(new.id,old.id),coalesce(new.kind,old.kind),coalesce(new.trial_id,old.trial_id),tg_op,auth.uid(),u.email,
 coalesce(new.by_name,old.by_name),case when tg_op='INSERT' then null else old.data end,case when tg_op='DELETE' then null else new.data end);
 if tg_op='DELETE' then return old; else return new; end if;
end $$;
drop trigger if exists reka_audit_records on public.reka_records;
create trigger reka_audit_records after insert or update or delete on public.reka_records
 for each row execute function public.reka_audit_record();

-- Login/logout/activity and last-seen presence.
create table if not exists public.reka_activity(
 id bigint generated always as identity primary key, user_id uuid not null,
 email text, event_type text not null, details jsonb not null default '{}', created_at timestamptz not null default now());
create index if not exists reka_activity_time_idx on public.reka_activity(created_at desc);
create table if not exists public.reka_presence(
 user_id uuid primary key, email text, last_seen timestamptz not null default now());
create or replace function public.reka_log_activity(p_event text,p_details jsonb default '{}') returns void
language plpgsql security definer set search_path=public as $$ declare em text; begin
 select email into em from auth.users where id=auth.uid();
 insert into public.reka_activity(user_id,email,event_type,details) values(auth.uid(),em,left(p_event,80),coalesce(p_details,'{}'));
end $$;
create or replace function public.reka_presence_ping() returns void
language plpgsql security definer set search_path=public as $$ declare em text; begin
 select email into em from auth.users where id=auth.uid();
 insert into public.reka_presence(user_id,email,last_seen) values(auth.uid(),em,now())
 on conflict(user_id) do update set email=excluded.email,last_seen=excluded.last_seen;
end $$;

-- Web Push subscriptions. Store each endpoint as one row; service-role Edge Function sends pushes.
create table if not exists public.reka_push_subscriptions(
 id bigint generated always as identity primary key, user_id uuid not null references auth.users(id) on delete cascade,
 endpoint text generated always as (subscription->>'endpoint') stored,
 subscription jsonb not null, updated_at timestamptz not null default now(), unique(user_id,endpoint));
create table if not exists public.reka_push_config(public_key text primary key, created_at timestamptz default now());

alter table public.reka_audit enable row level security;
alter table public.reka_activity enable row level security;
alter table public.reka_presence enable row level security;
alter table public.reka_push_subscriptions enable row level security;
alter table public.reka_push_config enable row level security;
drop policy if exists "audit admin read" on public.reka_audit;
create policy "audit admin read" on public.reka_audit for select to authenticated using(public.reka_role()='admin');
drop policy if exists "activity admin read" on public.reka_activity;
create policy "activity admin read" on public.reka_activity for select to authenticated using(public.reka_role()='admin');
drop policy if exists "presence admin read" on public.reka_presence;
create policy "presence admin read" on public.reka_presence for select to authenticated using(public.reka_role()='admin');
drop policy if exists "push own read" on public.reka_push_subscriptions;
create policy "push own read" on public.reka_push_subscriptions for select to authenticated using(user_id=auth.uid());
drop policy if exists "push own write" on public.reka_push_subscriptions;
create policy "push own write" on public.reka_push_subscriptions for all to authenticated using(user_id=auth.uid()) with check(user_id=auth.uid());
drop policy if exists "push config read" on public.reka_push_config;
create policy "push config read" on public.reka_push_config for select to authenticated using(public.reka_role() in ('admin','member','viewer'));
revoke all on public.reka_audit,public.reka_activity,public.reka_presence from anon;
grant select on public.reka_audit,public.reka_activity,public.reka_presence to authenticated;
grant execute on function public.reka_log_activity(text,jsonb),public.reka_presence_ping() to authenticated;

-- Required table grants (RLS still controls row-level access).
grant select on public.reka_push_config to authenticated;
grant select,insert,update,delete on public.reka_push_subscriptions to authenticated;
-- After generating VAPID keys, insert the PUBLIC key only:
-- insert into public.reka_push_config(public_key) values ('YOUR_VAPID_PUBLIC_KEY');
