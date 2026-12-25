-- =====================================================================
-- Speed test database  |  PostgreSQL 15+
-- Run the whole file once in an empty database.
-- Everything runs in one transaction: if anything fails, nothing is created.
-- =====================================================================
begin;


-- ---------------------------------------------------------------------
-- 1) Reference tables
-- ---------------------------------------------------------------------
create table servers (
  server_id   integer generated always as identity primary key,
  server_name text not null,
  hostname    text not null unique
);

create table networks (
  network_id        integer generated always as identity primary key,
  network_type      text not null
    check (network_type in ('mobile', 'wifi', 'ethernet', 'unknown')),
  connection_detail text,           -- e.g. 3G or 4G
  unique nulls not distinct (network_type, connection_detail)
);

create table devices (
  device_id    integer generated always as identity primary key,
  platform     text not null,
  os_name      text,
  os_version   text,
  app_version  text,
  device_class text,
  unique nulls not distinct (platform, os_name, os_version, app_version, device_class)
);

-- ---------------------------------------------------------------------
-- 2) Tests and their results
-- ---------------------------------------------------------------------
create table tests (
  test_id        uuid primary key default gen_random_uuid(),
  started_at     timestamptz not null,
  finished_at    timestamptz,
  status         text not null,
  server_id      integer references servers(server_id),
  network_id     integer references networks(network_id),
  device_id      integer references devices(device_id),
  engine         text not null,
  engine_version text,
  created_at     timestamptz not null default now(),

  constraint tests_status_check
    check (status in ('running', 'completed', 'failed', 'interrupted')),
  constraint tests_finished_after_started_check
    check (finished_at is null or finished_at >= started_at),
  constraint tests_final_status_finished_at_check
    check ((status = 'running') = (finished_at is null))
);

create table measurements (
  measurement_id integer generated always as identity primary key,
  test_id        uuid not null references tests(test_id),
  metric         text not null,
  value          real not null check (value >= 0),
  unit           text not null,
  measured_at    timestamptz not null,
  unique (test_id, metric),
  constraint measurements_metric_unit_check check (
    (metric in ('download', 'upload') and unit = 'Mbps')
    or (metric in ('ping', 'jitter') and unit = 'ms')
  )
);

create table test_events (
  event_id    integer generated always as identity primary key,
  test_id     uuid not null references tests(test_id),
  event_type  text not null,
  description text,
  event_time  timestamptz not null
);
create index test_events_test_id_idx on test_events (test_id);

create table raw_payloads (
  payload_id   integer generated always as identity primary key,
  test_id      uuid not null references tests(test_id),
  payload_json jsonb not null,      -- clients must remove IP addresses before sending
  received_at  timestamptz not null default now()
);
create index raw_payloads_test_id_idx on raw_payloads (test_id);

-- ---------------------------------------------------------------------
-- 3) The status of a finished test cannot change
-- ---------------------------------------------------------------------
create function prevent_terminal_status_change()
returns trigger
language plpgsql
as $$
begin
  if old.status in ('completed', 'failed', 'interrupted')
     and new.status is distinct from old.status then
    raise exception 'The status of a finished test cannot be changed.';
  end if;
  return new;
end;
$$;

create trigger tests_prevent_terminal_status_change
before update of status on tests
for each row
execute function prevent_terminal_status_change();

-- ---------------------------------------------------------------------
-- 4) Save a complete test in one call
--    All or nothing is saved, and resending does not duplicate data.
-- ---------------------------------------------------------------------
create function submit_test(payload jsonb)
returns uuid
language plpgsql
as $$
declare
  v_test_id    uuid := (payload->>'test_id')::uuid;
  v_status     text := payload->>'status';
  v_network_id integer;
  v_device_id  integer;
begin
  if v_test_id is null then
    raise exception 'test_id is required';
  end if;

  if v_status is null or v_status not in ('completed', 'failed', 'interrupted') then
    raise exception 'status must be completed, failed or interrupted';
  end if;

  if pg_column_size(payload) > 200000 then
    raise exception 'payload is too large';
  end if;

  -- A stored test that is still running is rejected, not silently ignored
  if exists (select 1 from tests t
             where t.test_id = v_test_id and t.status = 'running') then
    raise exception 'test is still running';
  end if;

  -- Already saved: return the same id
  if exists (select 1 from tests t where t.test_id = v_test_id) then
    return v_test_id;
  end if;

  insert into networks (network_type, connection_detail)
  values (coalesce(payload#>>'{network,type}', 'unknown'),
          payload#>>'{network,detail}')
  on conflict (network_type, connection_detail)
  do update set network_type = excluded.network_type
  returning network_id into v_network_id;

  insert into devices
    (platform, os_name, os_version, app_version, device_class)
  values (payload#>>'{device,platform}',
          payload#>>'{device,os_name}',
          payload#>>'{device,os_version}',
          payload#>>'{device,app_version}',
          payload#>>'{device,device_class}')
  on conflict (platform, os_name, os_version, app_version, device_class)
  do update set platform = excluded.platform
  returning device_id into v_device_id;

  insert into tests (
    test_id, started_at, finished_at, status, server_id,
    network_id, device_id, engine, engine_version)
  values (
    v_test_id,
    (payload->>'started_at')::timestamptz,
    (payload->>'finished_at')::timestamptz,
    v_status,
    (payload->>'server_id')::integer,
    v_network_id,
    v_device_id,
    payload->>'engine',
    payload->>'engine_version')
  on conflict (test_id) do nothing;

  if not found then
    return v_test_id;
  end if;

  insert into measurements (test_id, metric, value, unit, measured_at)
  select v_test_id,
         m.metric,
         m.value,
         case when m.metric in ('download', 'upload') then 'Mbps' else 'ms' end,
         m.measured_at
  from jsonb_to_recordset(coalesce(payload->'measurements', '[]'::jsonb))
       as m(metric text, value real, measured_at timestamptz);

  insert into test_events (test_id, event_type, description, event_time)
  select v_test_id, e.event_type, e.description, e.event_time
  from jsonb_to_recordset(coalesce(payload->'events', '[]'::jsonb))
       as e(event_type text, description text, event_time timestamptz);

  if jsonb_typeof(payload->'raw') = 'object' then
    insert into raw_payloads (test_id, payload_json)
    values (v_test_id, payload->'raw');
  end if;

  return v_test_id;
end;
$$;

commit;