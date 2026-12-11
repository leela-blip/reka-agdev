-- REKA Planner v5 · shared team database WITH per-person access control
-- Run once in: Supabase Dashboard > SQL Editor > New query > paste > Run.  Safe to re-run (also upgrades the v4 script).
--
-- Roles (table reka_access):
--   admin   – everything: register/edit/delete trials, manage team and access
--   member  – add/edit/delete tasks and observations (only for trials they are allowed to open)
--   viewer  – read only (only trials they are allowed to open)
--   pending – signed up but not approved yet: sees nothing
-- reka_access.trials: NULL = all trials, otherwise a list of trial ids the person may open.

-- 1) shared records ---------------------------------------------------------------------------
create table if not exists public.reka_records (
  id          text primary key,
  kind        text not null check (kind in ('trials','tasks','observations','members')),
  data        jsonb not null,
  trial_id    text,                                   -- which trial this record belongs to (NULL = general)
  updated_by  uuid references auth.users(id) on delete set null,
  by_name     text,
  updated_at  timestamptz not null default now()
);
alter table public.reka_records add column if not exists trial_id text;
update public.reka_records set trial_id = case when kind='trials' then id else nullif(data->>'trialId','') end where trial_id is null;
create index if not exists reka_records_kind_idx  on public.reka_records(kind);
create index if not exists reka_records_trial_idx on public.reka_records(trial_id);

-- 2) who may do what --------------------------------------------------------------------------
create table if not exists public.reka_access (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  email      text,
  name       text,
  role       text not null default 'pending' check (role in ('admin','member','viewer','pending')),
  trials     text[],
  created_at timestamptz not null default now()
);

-- every new Supabase user automatically gets a 'pending' row, waiting for an admin to approve
create or replace function public.reka_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.reka_access(user_id, email, name)
  values (new.id, new.email, split_part(coalesce(new.email,''), '@', 1))
  on conflict (user_id) do nothing;
  return new;
end $$;
drop trigger if exists reka_on_auth_user on auth.users;
create trigger reka_on_auth_user after insert on auth.users for each row execute function public.reka_new_user();

-- existing users (created before this script) become 'pending' too
insert into public.reka_access(user_id, email, name)
select id, email, split_part(coalesce(email,''), '@', 1) from auth.users
on conflict (user_id) do nothing;

create or replace function public.reka_role() returns text
language sql stable security definer set search_path = public as
$$ select role from public.reka_access where user_id = auth.uid() $$;

create or replace function public.reka_can_see(tid text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.reka_access a
    where a.user_id = auth.uid() and a.role in ('admin','member','viewer')
      and (a.role = 'admin' or tid is null or a.trials is null or tid = any(a.trials))) $$;

create or replace function public.reka_can_write(k text, tid text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.reka_access a
    where a.user_id = auth.uid()
      and (a.role = 'admin'
           or (a.role = 'member' and k in ('tasks','observations')
               and (tid is null or a.trials is null or tid = any(a.trials))))) $$;

-- 3) row-level security -----------------------------------------------------------------------
alter table public.reka_records enable row level security;
alter table public.reka_access  enable row level security;

drop policy if exists "team read"   on public.reka_records;
drop policy if exists "team insert" on public.reka_records;
drop policy if exists "team update" on public.reka_records;
drop policy if exists "team delete" on public.reka_records;
drop policy if exists "records read"   on public.reka_records;
drop policy if exists "records insert" on public.reka_records;
drop policy if exists "records update" on public.reka_records;
drop policy if exists "records delete" on public.reka_records;
create policy "records read"   on public.reka_records for select to authenticated using (public.reka_can_see(trial_id));
create policy "records insert" on public.reka_records for insert to authenticated with check (public.reka_can_write(kind, trial_id));
create policy "records update" on public.reka_records for update to authenticated using (public.reka_can_write(kind, trial_id)) with check (public.reka_can_write(kind, trial_id));
create policy "records delete" on public.reka_records for delete to authenticated using (public.reka_can_write(kind, trial_id));

drop policy if exists "access read"   on public.reka_access;
drop policy if exists "access update" on public.reka_access;
drop policy if exists "access delete" on public.reka_access;
create policy "access read"   on public.reka_access for select to authenticated using (user_id = auth.uid() or public.reka_role() = 'admin');
create policy "access update" on public.reka_access for update to authenticated using (public.reka_role() = 'admin') with check (public.reka_role() = 'admin');
create policy "access delete" on public.reka_access for delete to authenticated using (public.reka_role() = 'admin');

-- 4) live updates ------------------------------------------------------------------------------
do $$ begin alter publication supabase_realtime add table public.reka_records; exception when duplicate_object then null; end $$;
do $$ begin alter publication supabase_realtime add table public.reka_access;  exception when duplicate_object then null; end $$;

-- 5) FIRST ADMIN: create your own user in Authentication > Users, then run this (edit the email):
-- update public.reka_access set role = 'admin' where email = 'you@yourcompany.com';
