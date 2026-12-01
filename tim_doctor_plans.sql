-- =====================================================================
-- TRUST IN MED — Doctor tomorrow-plans cloud channel (assemble §65, FIX 4)
-- Run this ONCE in the Supabase SQL editor (after tim_access_codes.sql,
-- which defines public.tim_validate_code).
--
-- Problem it solves: a doctor's «خطط محاضرات الغد» used to live only in
-- the doctor's own browser (extState.doctorTomorrowPlans). Students on
-- other devices never saw them in «📅 محاضرات غداً» — only an attached
-- FILE crossed devices (via tim_lecture_files). This channel mirrors each
-- doctor's whole plan list to the cloud so every device can merge it.
--
-- Pattern (same as tim_lecture_files.sql / tim_published_schedule.sql):
--   * table with RLS enabled and NO policies — PostgREST cannot touch it
--     directly at all;
--   * all access goes through SECURITY DEFINER functions;
--   * publishing validates the caller's access code with
--     public.tim_validate_code (Doctor / Admin / Super Admin only);
--   * reading needs no code (read-only, like tim_get_published_schedule)
--     so a fresh student device can fetch plans before/without a session.
-- =====================================================================

create table if not exists public.tim_doctor_plans (
  doctor_name text primary key,
  plans       jsonb not null default '[]'::jsonb,
  updated_at  timestamptz not null default now()
);

alter table public.tim_doctor_plans enable row level security;
-- Intentionally NO policies: direct table access is denied to everyone;
-- only the SECURITY DEFINER functions below can read or write.

-- ---------------------------------------------------------------------
-- Publish (replace) one doctor's whole plan set.
-- p_plans must be a JSON array of plan objects in the existing
-- doctorTomorrowPlans item shape; an empty array clears the doctor's set.
-- ---------------------------------------------------------------------
create or replace function public.tim_publish_doctor_plans(
  p_code   text,
  p_doctor text,
  p_plans  jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_now  timestamptz := now();
begin
  v_role := public.tim_validate_code(p_code);
  if v_role is null or v_role not in ('Doctor', 'Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;

  if p_doctor is null or length(btrim(p_doctor)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'doctor_required');
  end if;

  if p_plans is null or jsonb_typeof(p_plans) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'plans_must_be_array');
  end if;

  insert into public.tim_doctor_plans (doctor_name, plans, updated_at)
  values (btrim(p_doctor), p_plans, v_now)
  on conflict (doctor_name) do update
    set plans = excluded.plans, updated_at = excluded.updated_at;

  return jsonb_build_object(
    'ok', true,
    'doctor', btrim(p_doctor),
    'count', jsonb_array_length(p_plans),
    'updated_at', v_now
  );
end;
$$;

-- ---------------------------------------------------------------------
-- Read every doctor's plans as ONE jsonb object:
--   { "<doctor name>": [ <plan>, ... ], ... }
-- No code required (read-only), exactly like tim_get_published_schedule.
-- ---------------------------------------------------------------------
create or replace function public.tim_get_doctor_plans()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v jsonb;
begin
  select coalesce(jsonb_object_agg(doctor_name, plans), '{}'::jsonb)
    into v
    from public.tim_doctor_plans;
  return v;
end;
$$;

grant execute on function public.tim_publish_doctor_plans(text, text, jsonb) to anon, authenticated;
grant execute on function public.tim_get_doctor_plans() to anon, authenticated;
