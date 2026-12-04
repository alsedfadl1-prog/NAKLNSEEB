-- ============================================================================
-- الهيئة العامة للمنافذ والجمارك - منفذ نصيب - قسم الآليات (النقل الداخلي)
-- Supabase PostgreSQL Schema with Strict Driver RLS + Cross-Device Supervisor RPCs
-- ============================================================================

create extension if not exists "pgcrypto";

-- 1. Drivers & Supervisors Profiles
create table if not exists public.drivers (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null,
  phone text,
  vehicle_code text,
  vehicle_type text,
  role text not null default 'driver' check (role in ('driver', 'supervisor')),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

-- 2. App Settings (Stores hashed supervisor passcode across devices)
create table if not exists public.app_settings (
  key text primary key,
  value text not null,
  updated_at timestamptz not null default now()
);
insert into public.app_settings (key, value)
values ('sup_pass_hash', 'f986a75c53fa739d0c8d4cf919293f6d83ca8460ae541f4e6b49fee0dc4f6cbb')
on conflict (key) do nothing;

-- 3. Helper function to check supervisor role
create or replace function public.is_supervisor()
returns boolean
language sql
security definer
stable
as $$
  select exists (
    select 1 from public.drivers
    where id = auth.uid() and role = 'supervisor' and is_active = true
  );
$$;

-- 4. 12-Hour Shifts & Optional Odometer Readings
create table if not exists public.shifts (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null references public.drivers(id) on delete cascade,
  driver_name text,
  driver_phone text,
  shift_date date not null default current_date,
  shift_period text not null check (shift_period in ('AM', 'PM')),
  start_odo integer check (start_odo is null or start_odo >= 0),
  end_odo integer check (end_odo is null or end_odo >= 0),
  commander_name text,
  inspected boolean not null default false,
  inspection_status text,
  inspection_note text,
  archived boolean not null default false,
  created_at timestamptz not null default now(),
  unique (driver_id, shift_date, shift_period)
);
alter table public.shifts add column if not exists driver_name text;
alter table public.shifts add column if not exists driver_phone text;

-- 5. Trips / Movements (Internal & External)
create table if not exists public.trips (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null references public.drivers(id) on delete cascade,
  driver_name text,
  driver_phone text,
  shift_id uuid references public.shifts(id) on delete set null,
  trip_date date not null default current_date,
  trip_type text not null check (trip_type in ('internal', 'external')),
  vehicle_code text not null,
  vehicle_type text not null,
  from_point text not null,
  to_point text not null,
  order_by text not null,
  start_odo integer,
  end_odo integer,
  start_time timestamptz not null default now(),
  end_time timestamptz,
  archived boolean not null default false,
  archived_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.trips add column if not exists driver_name text;
alter table public.trips add column if not exists driver_phone text;
alter table public.trips add column if not exists start_odo integer;
alter table public.trips add column if not exists end_odo integer;

-- 6. Vehicle Inspections & Fault Alerts
create table if not exists public.inspections (
  id uuid primary key default gen_random_uuid(),
  driver_id uuid not null references public.drivers(id) on delete cascade,
  driver_name text,
  driver_phone text,
  vehicle_code text not null,
  status text not null check (status in ('healthy', 'fault')),
  details text,
  severity text,
  acknowledged boolean not null default false,
  created_at timestamptz not null default now()
);
alter table public.inspections add column if not exists driver_name text;
alter table public.inspections add column if not exists driver_phone text;

-- 7. Last Known Driver Location
create table if not exists public.driver_locations (
  driver_id uuid primary key references public.drivers(id) on delete cascade,
  driver_name text,
  vehicle_code text,
  zone text,
  lat double precision,
  lng double precision,
  updated_at timestamptz not null default now()
);
alter table public.driver_locations add column if not exists driver_name text;

-- 8. Supervisor Alerts
create table if not exists public.alerts (
  id uuid primary key default gen_random_uuid(),
  target_driver_id uuid references public.drivers(id) on delete cascade,
  target_driver_name text,
  target_all boolean not null default false,
  message text not null,
  created_at timestamptz not null default now()
);
alter table public.alerts add column if not exists target_driver_name text;

-- ============================================================================
-- ENABLE ROW LEVEL SECURITY (STRICT DRIVER ISOLATION)
-- ============================================================================
alter table public.drivers enable row level security;
alter table public.app_settings enable row level security;
alter table public.shifts enable row level security;
alter table public.trips enable row level security;
alter table public.inspections enable row level security;
alter table public.driver_locations enable row level security;
alter table public.alerts enable row level security;

drop policy if exists "drivers_select_own_or_sup" on public.drivers;
drop policy if exists "drivers_insert_own" on public.drivers;
drop policy if exists "drivers_update_own" on public.drivers;
create policy "drivers_select_own_or_sup" on public.drivers for select using (auth.uid() = id or public.is_supervisor());
create policy "drivers_insert_own" on public.drivers for insert with check (auth.uid() = id);
create policy "drivers_update_own" on public.drivers for update using (auth.uid() = id);

drop policy if exists "shifts_select_own_or_sup" on public.shifts;
drop policy if exists "shifts_insert_own" on public.shifts;
drop policy if exists "shifts_update_own" on public.shifts;
create policy "shifts_select_own_or_sup" on public.shifts for select using (auth.uid() = driver_id or public.is_supervisor());
create policy "shifts_insert_own" on public.shifts for insert with check (auth.uid() = driver_id);
create policy "shifts_update_own" on public.shifts for update using (auth.uid() = driver_id);

drop policy if exists "trips_select_own_or_sup" on public.trips;
drop policy if exists "trips_insert_own" on public.trips;
drop policy if exists "trips_update_own" on public.trips;
create policy "trips_select_own_or_sup" on public.trips for select using (auth.uid() = driver_id or public.is_supervisor());
create policy "trips_insert_own" on public.trips for insert with check (auth.uid() = driver_id);
create policy "trips_update_own" on public.trips for update using (auth.uid() = driver_id);

drop policy if exists "inspections_select_own_or_sup" on public.inspections;
drop policy if exists "inspections_insert_own" on public.inspections;
drop policy if exists "inspections_update_sup" on public.inspections;
create policy "inspections_select_own_or_sup" on public.inspections for select using (auth.uid() = driver_id or public.is_supervisor());
create policy "inspections_insert_own" on public.inspections for insert with check (auth.uid() = driver_id);
create policy "inspections_update_sup" on public.inspections for update using (public.is_supervisor());

drop policy if exists "locations_select_own_or_sup" on public.driver_locations;
drop policy if exists "locations_upsert_own" on public.driver_locations;
drop policy if exists "locations_update_own" on public.driver_locations;
create policy "locations_select_own_or_sup" on public.driver_locations for select using (auth.uid() = driver_id or public.is_supervisor());
create policy "locations_upsert_own" on public.driver_locations for insert with check (auth.uid() = driver_id);
create policy "locations_update_own" on public.driver_locations for update using (auth.uid() = driver_id);

drop policy if exists "alerts_select_target_or_sup" on public.alerts;
drop policy if exists "alerts_insert_sup" on public.alerts;
create policy "alerts_select_target_or_sup" on public.alerts for select using (true);
create policy "alerts_insert_sup" on public.alerts for insert with check (public.is_supervisor());

-- ============================================================================
-- SECURE SUPERVISOR CROSS-DEVICE RPC FUNCTIONS (Passcode Hash Verified)
-- ============================================================================
create or replace function public.verify_sup_pass(p_pass_hash text)
returns boolean
language sql
security definer
stable
as $$
  select coalesce(
    (select value = p_pass_hash from public.app_settings where key = 'sup_pass_hash'),
    p_pass_hash = 'f986a75c53fa739d0c8d4cf919293f6d83ca8460ae541f4e6b49fee0dc4f6cbb'
  );
$$;

create or replace function public.sup_fetch_all(p_pass_hash text)
returns jsonb
language plpgsql
security definer
as $$
begin
  if not public.verify_sup_pass(p_pass_hash) then
    raise exception 'unauthorized_supervisor';
  end if;
  return jsonb_build_object(
    'trips', coalesce((select jsonb_agg(t order by t.created_at desc) from (select * from public.trips order by created_at desc limit 500) t), '[]'::jsonb),
    'inspections', coalesce((select jsonb_agg(i order by i.created_at desc) from (select * from public.inspections order by created_at desc limit 200) i), '[]'::jsonb),
    'locations', coalesce((select jsonb_agg(l order by l.updated_at desc) from public.driver_locations l), '[]'::jsonb),
    'alerts', coalesce((select jsonb_agg(a order by a.created_at desc) from (select * from public.alerts order by created_at desc limit 100) a), '[]'::jsonb)
  );
end;
$$;

create or replace function public.sup_ack_fault(p_pass_hash text, p_id uuid)
returns void
language plpgsql
security definer
as $$
begin
  if not public.verify_sup_pass(p_pass_hash) then
    raise exception 'unauthorized_supervisor';
  end if;
  update public.inspections set acknowledged = true where id = p_id;
end;
$$;

create or replace function public.sup_send_alert(p_pass_hash text, p_target_all boolean, p_target_driver_name text, p_message text)
returns uuid
language plpgsql
security definer
as $$
declare
  v_id uuid;
begin
  if not public.verify_sup_pass(p_pass_hash) then
    raise exception 'unauthorized_supervisor';
  end if;
  insert into public.alerts (target_all, target_driver_name, message)
  values (p_target_all, nullif(p_target_driver_name, ''), p_message)
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.sup_update_passcode(p_old_hash text, p_new_hash text)
returns boolean
language plpgsql
security definer
as $$
begin
  if not public.verify_sup_pass(p_old_hash) then
    return false;
  end if;
  insert into public.app_settings (key, value, updated_at)
  values ('sup_pass_hash', p_new_hash, now())
  on conflict (key) do update set value = excluded.value, updated_at = now();
  return true;
end;
$$;

-- Daily archival function
create or replace function public.archive_previous_days()
returns void
language plpgsql
security definer
as $$
begin
  update public.trips set archived = true, archived_at = now()
  where trip_date < (now() at time zone 'Asia/Damascus')::date and archived = false;
  update public.shifts set archived = true
  where shift_date < (now() at time zone 'Asia/Damascus')::date and archived = false;
end;
$$;

create or replace function public.sup_ping_db(p_pass_hash text)
returns jsonb
language plpgsql
security definer
as $$
begin
  if not public.verify_sup_pass(p_pass_hash) then
    return jsonb_build_object('ok', false, 'reason', 'invalid_pass');
  end if;
  return jsonb_build_object(
    'ok', true,
    'trips_count', (select count(*) from public.trips),
    'drivers_count', (select count(*) from public.drivers),
    'server_time', now()
  );
end;
$$;

create or replace function public.sup_wipe_all_data(p_pass_hash text)
returns uuid
language plpgsql
security definer
as $$
declare
  v_wipe_id uuid;
begin
  if not public.verify_sup_pass(p_pass_hash) then
    raise exception 'unauthorized_supervisor';
  end if;
  delete from public.trips where true;
  delete from public.inspections where true;
  delete from public.shifts where true;
  delete from public.driver_locations where true;
  delete from public.alerts where true;
  insert into public.alerts (target_all, message)
  values (true, '__WIPE_ALL__')
  returning id into v_wipe_id;
  return v_wipe_id;
end;
$$;

-- Employee code column + global name-change lock setting
alter table public.drivers add column if not exists employee_code text;

insert into public.app_settings (key, value)
values ('allow_name_change', 'false')
on conflict (key) do nothing;

drop policy if exists "app_settings_public_flags" on public.app_settings;
create policy "app_settings_public_flags" on public.app_settings
  for select using (key in ('allow_name_change'));

create or replace function public.sup_set_name_change(p_pass_hash text, p_allow boolean)
returns boolean
language plpgsql
security definer
as $$
begin
  if not public.verify_sup_pass(p_pass_hash) then
    raise exception 'unauthorized_supervisor';
  end if;
  insert into public.app_settings (key, value, updated_at)
  values ('allow_name_change', case when p_allow then 'true' else 'false' end, now())
  on conflict (key) do update set value = excluded.value, updated_at = now();
  return p_allow;
end;
$$;

-- Ensure driver inserts never fail on FK race conditions while preserving strict auth.uid() RLS isolation
alter table public.trips drop constraint if exists trips_driver_id_fkey;
alter table public.inspections drop constraint if exists inspections_driver_id_fkey;
alter table public.shifts drop constraint if exists shifts_driver_id_fkey;
alter table public.driver_locations drop constraint if exists driver_locations_driver_id_fkey;

-- Grant explicit RPC execute permissions to anon & authenticated roles
grant usage on schema public to anon, authenticated;
grant execute on function public.sup_ping_db(text) to anon, authenticated;
grant execute on function public.sup_fetch_all(text) to anon, authenticated;
grant execute on function public.sup_send_alert(text, boolean, text, text) to anon, authenticated;
grant execute on function public.sup_ack_fault(text, uuid) to anon, authenticated;
grant execute on function public.sup_wipe_all_data(text) to anon, authenticated;
grant execute on function public.sup_set_name_change(text, boolean) to anon, authenticated;
grant execute on function public.sup_update_passcode(text, text) to anon, authenticated;

-- ============================================================================
-- SEQUENTIAL EMPLOYEE CODE (1, 2, 3...) + PRECISE LOCATION LOOKUP
-- ============================================================================
create sequence if not exists public.driver_emp_seq start 1;

alter table public.drivers add column if not exists emp_number integer unique;
alter table public.driver_locations add column if not exists emp_number integer;
alter table public.trips add column if not exists emp_number integer;

create or replace function public.register_or_get_driver(
  p_full_name text,
  p_vehicle_code text,
  p_vehicle_type text
)
returns integer
language plpgsql
security definer
as $$
declare
  v_uid uuid := auth.uid();
  v_num integer;
begin
  if v_uid is null then
    return null;
  end if;
  select emp_number into v_num from public.drivers where id = v_uid;
  if v_num is null then
    v_num := nextval('public.driver_emp_seq');
    insert into public.drivers (id, full_name, employee_code, emp_number, vehicle_code, vehicle_type, role, is_active)
    values (v_uid, coalesce(nullif(trim(p_full_name), ''), 'سائق ' || v_num), v_num::text, v_num, p_vehicle_code, p_vehicle_type, 'driver', true)
    on conflict (id) do update set
      full_name = coalesce(nullif(trim(excluded.full_name), ''), public.drivers.full_name),
      emp_number = coalesce(public.drivers.emp_number, v_num),
      employee_code = coalesce(public.drivers.emp_number, v_num)::text,
      vehicle_code = coalesce(excluded.vehicle_code, public.drivers.vehicle_code),
      vehicle_type = coalesce(excluded.vehicle_type, public.drivers.vehicle_type)
    returning emp_number into v_num;
  else
    update public.drivers set
      full_name = coalesce(nullif(trim(p_full_name), ''), full_name),
      employee_code = v_num::text,
      vehicle_code = coalesce(p_vehicle_code, vehicle_code),
      vehicle_type = coalesce(p_vehicle_type, vehicle_type)
    where id = v_uid;
  end if;
  return v_num;
end;
$$;

create or replace function public.sup_fetch_all(p_pass_hash text)
returns jsonb
language plpgsql
security definer
as $$
begin
  if not public.verify_sup_pass(p_pass_hash) then
    raise exception 'unauthorized_supervisor';
  end if;
  return jsonb_build_object(
    'trips', coalesce((select jsonb_agg(t order by t.created_at desc) from (select * from public.trips order by created_at desc limit 500) t), '[]'::jsonb),
    'inspections', coalesce((select jsonb_agg(i order by i.created_at desc) from (select * from public.inspections order by created_at desc limit 200) i), '[]'::jsonb),
    'locations', coalesce((select jsonb_agg(l order by l.updated_at desc) from public.driver_locations l), '[]'::jsonb),
    'alerts', coalesce((select jsonb_agg(a order by a.created_at desc) from (select * from public.alerts order by created_at desc limit 100) a), '[]'::jsonb),
    'drivers', coalesce((select jsonb_agg(d order by d.emp_number asc) from public.drivers d), '[]'::jsonb),
    'total_users', (select count(*) from public.drivers)
  );
end;
$$;

grant execute on function public.register_or_get_driver(text, text, text) to anon, authenticated;
grant execute on function public.sup_fetch_all(text) to anon, authenticated;

create or replace function public.cleanup_old_pings()
returns void language plpgsql security definer as $$
begin
  delete from public.alerts
  where message = '__LOC_PING__' and created_at < now() - interval '1 hour';
end;
$$;

insert into public.app_settings (key, value)
values ('wipe_epoch', '0')
on conflict (key) do nothing;

drop policy if exists "app_settings_public_flags" on public.app_settings;
create policy "app_settings_public_flags" on public.app_settings
  for select using (key in ('allow_name_change', 'wipe_epoch'));

create or replace function public.sup_wipe_all_data(p_pass_hash text)
returns text language plpgsql security definer as $$
declare
  v_epoch text := floor(extract(epoch from now()) * 1000)::bigint::text;
begin
  if not public.verify_sup_pass(p_pass_hash) then raise exception 'unauthorized_supervisor'; end if;
  delete from public.trips where true;
  delete from public.inspections where true;
  delete from public.shifts where true;
  delete from public.driver_locations where true;
  delete from public.alerts where true;
  delete from public.drivers where true;
  alter sequence if exists public.driver_emp_seq restart with 1;
  insert into public.app_settings (key, value, updated_at)
  values ('wipe_epoch', v_epoch, now())
  on conflict (key) do update set value = excluded.value, updated_at = now();
  insert into public.alerts (target_all, message) values (true, '__WIPE_ALL__');
  return v_epoch;
end;
$$;

create or replace function public.sup_fetch_all(p_pass_hash text)
returns jsonb language plpgsql security definer as $$
begin
  if not public.verify_sup_pass(p_pass_hash) then raise exception 'unauthorized_supervisor'; end if;
  delete from public.alerts where message = '__LOC_PING__' and created_at < now() - interval '1 hour';
  return jsonb_build_object(
    'trips', coalesce((select jsonb_agg(t order by t.created_at desc) from (select * from public.trips order by created_at desc limit 500) t), '[]'::jsonb),
    'inspections', coalesce((select jsonb_agg(i order by i.created_at desc) from (select * from public.inspections order by created_at desc limit 200) i), '[]'::jsonb),
    'locations', coalesce((select jsonb_agg(l order by l.updated_at desc) from public.driver_locations l), '[]'::jsonb),
    'alerts', coalesce((select jsonb_agg(a order by a.created_at desc) from (select * from public.alerts order by created_at desc limit 100) a), '[]'::jsonb),
    'drivers', coalesce((select jsonb_agg(d order by d.emp_number asc) from public.drivers d), '[]'::jsonb),
    'total_users', (select count(*) from public.drivers),
    'wipe_epoch', coalesce((select value from public.app_settings where key = 'wipe_epoch'), '0')
  );
end;
$$;

grant execute on function public.sup_wipe_all_data(text) to anon, authenticated;
grant execute on function public.sup_fetch_all(text) to anon, authenticated;


-- ============================================================================
-- NON-DESTRUCTIVE UPDATES:
-- 1. Allow drivers to UPDATE their own water log rows (fixes missing water points!)
-- 2. Supervisor Edit Trip, Delete Trip, Delete Driver Record (syncs to drivers)
-- 3. Increase sup_fetch_all trip limit so supervisor never misses trips
-- ============================================================================
drop policy if exists "inspections_update_own" on public.inspections;
create policy "inspections_update_own" on public.inspections
  for update using (auth.uid() = driver_id);

create or replace function public.sup_update_trip(
  p_pass_hash text,
  p_id uuid,
  p_from text,
  p_to text,
  p_vehicle_code text,
  p_vehicle_type text,
  p_order_by text,
  p_date date
)
returns boolean language plpgsql security definer as $$
begin
  if not public.verify_sup_pass(p_pass_hash) then raise exception 'unauthorized_supervisor'; end if;
  update public.trips set
    from_point = coalesce(nullif(trim(p_from), ''), from_point),
    to_point = coalesce(nullif(trim(p_to), ''), to_point),
    vehicle_code = coalesce(nullif(trim(p_vehicle_code), ''), vehicle_code),
    vehicle_type = coalesce(nullif(trim(p_vehicle_type), ''), vehicle_type),
    order_by = coalesce(nullif(trim(p_order_by), ''), order_by),
    trip_date = coalesce(p_date, trip_date)
  where id = p_id;
  return true;
end;
$$;

create or replace function public.sup_delete_trip(p_pass_hash text, p_id uuid)
returns boolean language plpgsql security definer as $$
begin
  if not public.verify_sup_pass(p_pass_hash) then raise exception 'unauthorized_supervisor'; end if;
  delete from public.trips where id = p_id;
  return true;
end;
$$;

create or replace function public.sup_delete_driver_records(p_pass_hash text, p_driver_name text)
returns boolean language plpgsql security definer as $$
declare
  v_name text := trim(coalesce(p_driver_name, ''));
begin
  if not public.verify_sup_pass(p_pass_hash) then raise exception 'unauthorized_supervisor'; end if;
  if v_name = '' then return false; end if;
  delete from public.trips where trim(driver_name) = v_name;
  delete from public.inspections where trim(driver_name) = v_name;
  delete from public.shifts where trim(driver_name) = v_name;
  delete from public.driver_locations where trim(driver_name) = v_name;
  insert into public.alerts (target_all, target_driver_name, message)
  values (false, v_name, '__DRIVER_DELETED__');
  return true;
end;
$$;

drop function if exists public.sup_fetch_all(text);
create or replace function public.sup_fetch_all(p_pass_hash text)
returns jsonb language plpgsql security definer as $$
begin
  if not public.verify_sup_pass(p_pass_hash) then raise exception 'unauthorized_supervisor'; end if;
  delete from public.alerts where message = '__LOC_PING__' and created_at < now() - interval '1 hour';
  return jsonb_build_object(
    'trips', coalesce((select jsonb_agg(t order by t.created_at desc) from (select * from public.trips order by created_at desc limit 2000) t), '[]'::jsonb),
    'inspections', coalesce((select jsonb_agg(i order by i.created_at desc) from (select * from public.inspections order by created_at desc limit 500) i), '[]'::jsonb),
    'locations', coalesce((select jsonb_agg(l order by l.updated_at desc) from public.driver_locations l), '[]'::jsonb),
    'alerts', coalesce((select jsonb_agg(a order by a.created_at desc) from (select * from public.alerts order by created_at desc limit 100) a), '[]'::jsonb),
    'drivers', coalesce((select jsonb_agg(d order by d.emp_number asc) from public.drivers d), '[]'::jsonb),
    'total_users', (select count(*) from public.drivers),
    'wipe_epoch', coalesce((select value from public.app_settings where key = 'wipe_epoch'), '0')
  );
end;
$$;

grant execute on function public.sup_update_trip(text, uuid, text, text, text, text, text, date) to anon, authenticated;
grant execute on function public.sup_delete_trip(text, uuid) to anon, authenticated;
grant execute on function public.sup_delete_driver_records(text, text) to anon, authenticated;
grant execute on function public.sup_fetch_all(text) to anon, authenticated;
