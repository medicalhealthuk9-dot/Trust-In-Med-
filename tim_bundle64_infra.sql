-- =====================================================================
-- TRUST IN MED — Bundle 64 international infra (SQL #57).
-- Parent runs AFTER #56. Worker did NOT run it. Idempotent.
-- 1) Error monitoring trends (SA only) over tim_c5_error_log (#50):
--    24h / prev 24h / 7d, by_day, top messages, by_build.
-- 2) Scheduled backup metadata: schedule row + snapshot metadata
--    (counts + checksum ONLY, no data/secrets/file bytes) +
--    restore-drill log. pg_cron: scheduled ONLY if the extension
--    already exists; otherwise due-tracking + in-app alert
--    (honest: no server cron, cron=false in status).
-- NULL-gate rule: coalesce(v_role,'') checks only.
-- =====================================================================

create table if not exists public.tim_backup_schedule64 (
  id int primary key check (id = 1),
  cadence text not null default 'daily' check (cadence in ('daily','weekly')),
  enabled boolean not null default false,
  updated_at timestamptz not null default now(),
  updated_by text
);
alter table public.tim_backup_schedule64 enable row level security;

create table if not exists public.tim_backup_snapshots64 (
  id bigserial primary key,
  kind text not null check (kind in ('scheduled','manual','drill')),
  counts jsonb not null default '{}'::jsonb,
  checksum text,
  note text,
  created_at timestamptz not null default now()
);
alter table public.tim_backup_snapshots64 enable row level security;

create or replace function public.tim64_sa64(p_code text)
returns boolean language plpgsql security definer set search_path = public as $$
declare v_role text := public.tim_validate_code(btrim(coalesce(p_code,'')));
begin
  return coalesce(v_role,'') = 'Super Admin'
      or coalesce(public.tim_fix23_actor23(p_code) ->> 'kind','') = 'super';
end;
$$;
revoke execute on function public.tim64_sa64(text) from public, anon, authenticated;

create or replace function public.tim64_errors_trends(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.tim64_sa64(p_code) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  return jsonb_build_object('ok', true,
    'last_24h', (select count(*) from public.tim_c5_error_log
                  where created_at > now() - interval '24 hours'),
    'prev_24h', (select count(*) from public.tim_c5_error_log
                  where created_at > now() - interval '48 hours'
                    and created_at <= now() - interval '24 hours'),
    'last_7d', (select count(*) from public.tim_c5_error_log
                 where created_at > now() - interval '7 days'),
    'by_day', coalesce((select jsonb_agg(jsonb_build_object(
        'day', to_char(d.day, 'YYYY-MM-DD'), 'n', coalesce(c.n,0))
        order by d.day)
      from generate_series((now() at time zone 'Asia/Aden')::date - 6,
                           (now() at time zone 'Asia/Aden')::date,
                           interval '1 day') as d(day)
      left join (select (created_at at time zone 'Asia/Aden')::date as day,
                        count(*) as n
                   from public.tim_c5_error_log
                  where created_at > now() - interval '7 days'
                  group by 1) c on c.day = d.day::date), '[]'::jsonb),
    'top', coalesce((select jsonb_agg(jsonb_build_object(
        'message', message, 'n', n) order by n desc)
      from (select message, count(*) as n from public.tim_c5_error_log
             where created_at > now() - interval '7 days'
             group by message order by n desc limit 10) t), '[]'::jsonb),
    'by_build', coalesce((select jsonb_agg(jsonb_build_object(
        'build', build, 'n', n) order by n desc)
      from (select coalesce(nullif(build,''),'unknown') as build,
                   count(*) as n from public.tim_c5_error_log
             where created_at > now() - interval '7 days'
             group by 1 order by n desc limit 10) b), '[]'::jsonb),
    'server_time', now());
end;
$$;
grant execute on function public.tim64_errors_trends(text) to anon, authenticated;

create or replace function public.tim64_backup_schedule_set(
  p_code text, p_cadence text, p_enabled boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_cad text := lower(btrim(coalesce(p_cadence,'daily')));
begin
  if not public.tim64_sa64(p_code) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_cad not in ('daily','weekly') then
    return jsonb_build_object('ok', false, 'error', 'bad_cadence');
  end if;
  insert into public.tim_backup_schedule64 (id, cadence, enabled, updated_at, updated_by)
  values (1, v_cad, coalesce(p_enabled,false), now(), 'Super Admin')
  on conflict (id) do update
    set cadence = excluded.cadence, enabled = excluded.enabled,
        updated_at = now(), updated_by = 'Super Admin';
  return jsonb_build_object('ok', true, 'verified', exists (
    select 1 from public.tim_backup_schedule64
     where id = 1 and cadence = v_cad
       and enabled = coalesce(p_enabled,false)));
end;
$$;
grant execute on function public.tim64_backup_schedule_set(text, text, boolean)
  to anon, authenticated;

-- Snapshot metadata writer (also callable by pg_cron job: no code,
-- counts+checksum only, writes ONLY the snapshots table).
create or replace function public.tim64_snapshot64(p_kind text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_counts jsonb := public.tim_b4_counts(); v_id bigint;
begin
  insert into public.tim_backup_snapshots64 (kind, counts, checksum)
  values (case when p_kind in ('scheduled','manual') then p_kind else 'manual' end,
          v_counts, md5(v_counts::text))
  returning id into v_id;
  -- retention: keep newest 60 snapshots/drills
  delete from public.tim_backup_snapshots64
   where id not in (select id from public.tim_backup_snapshots64
                     order by created_at desc limit 60);
  return jsonb_build_object('ok', true, 'id', v_id,
    'checksum', md5(v_counts::text), 'counts', v_counts);
end;
$$;
revoke execute on function public.tim64_snapshot64(text)
  from public, anon, authenticated;

create or replace function public.tim64_backup_snapshot(
  p_code text, p_kind text default 'manual')
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.tim64_sa64(p_code) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  return public.tim64_snapshot64('manual');
end;
$$;
grant execute on function public.tim64_backup_snapshot(text, text)
  to anon, authenticated;

create or replace function public.tim64_restore_drill_log(
  p_code text, p_note text default '')
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_counts jsonb := public.tim_b4_counts(); v_id bigint;
begin
  if not public.tim64_sa64(p_code) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  insert into public.tim_backup_snapshots64 (kind, counts, checksum, note)
  values ('drill', v_counts, md5(v_counts::text),
          left(coalesce(p_note,''), 200))
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'writes_app_tables', 0);
end;
$$;
grant execute on function public.tim64_restore_drill_log(text, text)
  to anon, authenticated;

create or replace function public.tim64_backup_status64(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_sched jsonb; v_cron boolean := false;
begin
  if not public.tim64_sa64(p_code) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select jsonb_build_object('cadence', cadence, 'enabled', enabled,
           'updated_at', updated_at)
    into v_sched from public.tim_backup_schedule64 where id = 1;
  begin
    select exists (select 1 from cron.job
                    where jobname = 'tim64-backup-snapshot') into v_cron;
  exception when others then v_cron := false;
  end;
  return jsonb_build_object('ok', true,
    'schedule', coalesce(v_sched, jsonb_build_object(
      'cadence','daily','enabled',false)) || jsonb_build_object('cron', v_cron),
    'last_snapshot_at', (select max(created_at)
      from public.tim_backup_snapshots64 where kind in ('scheduled','manual')),
    'last_drill_at', (select max(created_at)
      from public.tim_backup_snapshots64 where kind = 'drill'),
    'snapshots', coalesce((select jsonb_agg(jsonb_build_object(
        'at', created_at, 'kind', kind, 'checksum', checksum)
        order by created_at desc)
      from (select * from public.tim_backup_snapshots64
             order by created_at desc limit 10) s), '[]'::jsonb));
end;
$$;
grant execute on function public.tim64_backup_status64(text)
  to anon, authenticated;

-- pg_cron: only when extension already present (never force-install).
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job
     where jobname = 'tim64-backup-snapshot';
    perform cron.schedule('tim64-backup-snapshot', '15 3 * * *',
      $job$select public.tim64_snapshot64('scheduled')
             where exists (select 1 from public.tim_backup_schedule64
                            where id = 1 and enabled)$job$);
  end if;
exception when others then null;
end;
$$;

-- Verification (dummy credentials): every bogus/null must refuse.
select 'trends bogus refused' as check_name,
  public.tim64_errors_trends('bogus-dummy-code') ->> 'error' as result
union all select 'trends null refused',
  public.tim64_errors_trends(null) ->> 'error'
union all select 'sched bogus refused',
  public.tim64_backup_schedule_set('bogus-dummy-code','daily',true) ->> 'error'
union all select 'snap bogus refused',
  public.tim64_backup_snapshot('bogus-dummy-code','manual') ->> 'error'
union all select 'drill bogus refused',
  public.tim64_restore_drill_log('bogus-dummy-code','x') ->> 'error'
union all select 'status null refused',
  public.tim64_backup_status64(null) ->> 'error'
union all select 'schedule table',
  (select count(*)::text from information_schema.tables
    where table_schema='public' and table_name='tim_backup_schedule64');
