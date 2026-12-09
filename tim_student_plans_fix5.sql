-- =====================================================================
-- TRUST IN MED — Phase 2 Fix 5 (student portal), file 1 of 1:
-- tim_student_plans_fix5.sql
--
-- RUN ORDER (owner runs in Supabase Dashboard > SQL Editor):
--   AFTER tim_announcements_my.sql (Fix 3 — defines tim_ann_my_proof
--   and tim_ann_my_scopes, which this file reuses) AND AFTER
--   tim_fx1_target_multi.sql (Fix 2 — defines tim_fx1_target_keys).
--   Idempotent; safe to re-run. Do NOT run from any agent session.
--   Do NOT run tim_security_audit_stage2.sql; do NOT re-run
--   tim_admin_write_rpc.sql or tim_my_attendance.sql alone.
--
-- WHY (student audit #20 — BROKEN, #2 — PARTIAL): Fix 3 gave
-- code-only / Google-only students a plans reader
-- (tim_list_my_doctor_plans), but it returns EVERY doctor's plans
-- with NO group filtering — "Plans carry no group field, so no group
-- filtering is applied here". Plans DO carry a target group
-- (targetGroup: "Practical Group 17" / "Group A – البنات" / "All",
-- one single-group plan per selected group since Fix 2). A student
-- therefore received other groups' plans on his device, and the
-- client alone decided what to show. The read itself must be
-- own-groups-only, like the lecture-file readers.
--
-- WHAT THIS FILE DOES (no role-gate change, no code change):
--   * Redefines ONLY tim_list_my_doctor_plans(p_reg_id, p_code)
--     with the SAME proof (tim_ann_my_proof: Google JWT whose linked
--     id equals p_reg_id, or the personal code of the linked email,
--     or a Super Admin / Admin access code) and the SAME return
--     shape ({ "<doctor>": [plans...] }), but each doctor's plan
--     array is now filtered server-side to the caller's own groups
--     (resolved from the CLOUD roster via tim_ann_my_scopes — never
--     from the caller's claim):
--       - keep: targetGroup null / '' / 'All' (everyone), legacy
--         plans with no target key at all, or ANY key of the
--         (possibly multi-group encoded) target matching the
--         student's own prac key or theo letter
--         (tim_fx1_target_keys ANY-match, same rule as the
--         Fix-2 lecture readers);
--       - drop: everything else. A student never receives bytes
--         for another group's plan.
--   * Doctors with no surviving plans disappear from the object
--     (no empty arrays leak the doctor's plan count for other
--     groups). The batch is NOT filtered server-side (the roster
--     helper returns no batch); the client still applies its own
--     batch filter, as before.
--   * Grants re-issued for anon / authenticated.
--
-- CLIENT (index.html, Fix 5): no call change — timDpFetchCloudPlans
-- already calls tim_list_my_doctor_plans for code-only / Google-only
-- students. timDpRefresh additionally filters the merged cloud plans
-- to the student's own groups client-side (defence in depth, for
-- devices still on the pre-Fix-5 RPC until this file runs).
--
-- UNTIL THIS FILE RUNS: the old RPC keeps answering (all plans),
-- and the client-side filter is the only protection — the student
-- portal shows a note that plans are not yet group-filtered on the
-- server. After it runs, the note disappears on next refresh.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---- student-scoped tomorrow-plans read, group-filtered -------------
-- Same signature, same proof, same return shape as the Fix-3 version;
-- only the plan arrays are filtered to the caller's own groups.
create or replace function public.tim_list_my_doctor_plans(
  p_reg_id text,
  p_code text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_proof text;
  v_scopes jsonb;
  v_prac int;
  v_theo text;
  v_out jsonb := '{}'::jsonb;
  r record;
  v_plan jsonb;
begin
  v_proof := public.tim_ann_my_proof(p_reg_id, p_code);
  if v_proof is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  v_scopes := public.tim_ann_my_scopes(p_reg_id);
  if not coalesce((v_scopes ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'unknown student');
  end if;
  v_prac := (v_scopes ->> 'prac')::int;
  v_theo := v_scopes ->> 'theo';

  -- One row per doctor; filter that doctor's jsonb plan array in place.
  -- A plan is the student's when its target is everyone ('All' /
  -- empty / missing key) or ANY of its target keys is his own prac
  -- number or his own theo letter. Anything else is dropped here,
  -- before the row leaves the server.
  for r in select doctor_name, plans from public.tim_doctor_plans loop
    select coalesce(jsonb_agg(p), '[]'::jsonb) into v_plan
      from (
        select elem as p
          from jsonb_array_elements(coalesce(r.plans, '[]'::jsonb)) as elem
         where
           -- no target key at all: legacy plan, visible to everyone
           not (elem ? 'targetGroup' or elem ? 'target_group')
           -- empty / 'All' target: everyone
           or coalesce(btrim(elem ->> 'targetGroup'), btrim(elem ->> 'target_group'), '') = ''
           or lower(coalesce(btrim(elem ->> 'targetGroup'), btrim(elem ->> 'target_group'), '')) = 'all'
           -- ANY-key match against the student's own groups
           or (v_prac is not null and v_prac::text = any (
                  public.tim_fx1_target_keys(coalesce(elem ->> 'targetGroup', elem ->> 'target_group', ''))))
           or (v_theo in ('A', 'B') and v_theo = any (
                  public.tim_fx1_target_keys(coalesce(elem ->> 'targetGroup', elem ->> 'target_group', ''))))
      ) s;
    -- Only doctors with at least one surviving plan appear.
    if v_plan is not null and jsonb_array_length(v_plan) > 0 then
      v_out := v_out || jsonb_build_object(r.doctor_name, v_plan);
    end if;
  end loop;
  return v_out;
end;
$$;

grant execute on function public.tim_list_my_doctor_plans(text, text) to anon, authenticated;

-- =====================================================================
-- VERIFICATION (read-only; runs last, safe in the SQL Editor).
-- Expect the function below. Live probe (code-only student):
--   select public.tim_list_my_doctor_plans('<reg_id>', '<personal code>');
-- must return only that student's own groups' plans (or '{}' when
-- none), never another group's plan; a bare reg_id with a wrong code
-- must return {"ok": false, "error": "auth_required"}.
-- =====================================================================
select proname from pg_proc
 where proname = 'tim_list_my_doctor_plans'
 order by proname;
