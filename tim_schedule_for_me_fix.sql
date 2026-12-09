-- =====================================================================
-- TRUST IN MED — Fix 2 companion: tim_get_schedule_for_me (code path)
-- File: tim_schedule_for_me_fix.sql — RUN ONCE, AFTER tim_accounts_fix2.sql
-- (deploy.sql #14). Safe to re-run.
--
-- WHY THIS FILE EXISTS (new live bug found by the Fix 2 harness,
-- 2026-12-09 — NOT in the audit findings): tim_students.prac_group
-- is TEXT ('17', '05', ... — tim_students_cloud.sql). The scoped
-- file's tim_get_schedule_for_me did
--     v_row.prac_group between 1 and 19
-- on that typed text value, which is a hard Postgres error 42883
-- ("operator does not exist: text >= integer"). It raised for EVERY
-- known student, so the access-code schedule path (client
-- timFetchMySchedule, index.html L2475) returned no schedule at all
-- — the client treats the RPC error as "no schedule". The JWT reader
-- in tim_accounts_fix2.sql copied the same line; it was fixed there
-- before that file ran. This file fixes the code-path reader the
-- same way. It redefines ONE function only; nothing else changes.
-- tim_roster_theo_letter is now fed the parsed integer (its prac
-- fallback 1-9 -> A / 10-19 -> B keeps working; a non-numeric prac
-- value now yields '' instead of an error).
--
-- PHASE2-D (B5) AMENDMENT 2026-12-09 (permissions audit X4): the code
-- path is SA/ADMIN-ONLY now. Any valid code — including a Student
-- code — plus any p_reg_id used to return that student's scoped
-- schedule, so the scoped-publishing intent was defeated for a
-- determined direct caller. Students read their own schedule through
-- the JWT reader (tim_get_schedule_for_me_jwt, #13) or the code-proven
-- tim_get_my_schedule (tim_my_schedule_lecture_files.sql, Phase 2
-- Fix B); the client was changed in the same release to never call
-- this function with a Student code. The SA/Admin panel use (read any
-- student's scope) is unchanged.
-- =====================================================================

create or replace function public.tim_get_schedule_for_me(
  p_code   text,
  p_reg_id text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row record;
  v_prac int;
  v_theo text;
  v_prac_payload jsonb := '[]'::jsonb;
  v_theo_payload jsonb := '{}'::jsonb;
  v_at timestamptz := null;
  v_norm text;
  v_norm_nozero text;
  v_role text;
begin
  v_role := public.tim_code_role94(p_code);
  if v_role is null then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  -- PHASE2-D (B5): the code path serves SA/Admin callers only (panel
  -- use). A Student/Doctor code asking for any reg_id is refused —
  -- students read their own schedule via the JWT reader or the
  -- code-proven tim_get_my_schedule.
  if v_role not in ('superadmin', 'admin') then
    return jsonb_build_object('ok', false, 'error', 'admin code required', 'prac', '[]'::jsonb, 'theo', '{}'::jsonb);
  end if;
  if p_reg_id is null or length(trim(p_reg_id)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'a registration number is required', 'prac', '[]'::jsonb, 'theo', '{}'::jsonb);
  end if;
  v_norm := trim(p_reg_id);
  v_norm_nozero := ltrim(v_norm, '0');
  if v_norm_nozero = '' then v_norm_nozero := '0'; end if;
  -- Cloud roster lookup (exact, then leading-zero tolerant).
  select reg_id, prac_group, theo_group, gender into v_row
    from public.tim_students
   where reg_id = v_norm
   limit 1;
  if not found then
    select reg_id, prac_group, theo_group, gender into v_row
      from public.tim_students
     where reg_id = v_norm_nozero
     limit 1;
  end if;
  if not found then
    -- FAIL CLOSED: unknown student gets an explicit refusal and no
    -- schedule — never group 1, never group A, never any group.
    return jsonb_build_object('ok', false, 'error', 'unknown student', 'prac', '[]'::jsonb, 'theo', '{}'::jsonb);
  end if;
  -- FIX (2026-12-09): prac_group is TEXT. A bare
  -- `prac_group between 1 and 19` is error 42883 for every known
  -- student. Parse the digits first, then range-check the number.
  v_prac := null;
  if v_row.prac_group is not null
     and length(btrim(v_row.prac_group)) between 1 and 2
     and btrim(v_row.prac_group) ~ '^[0-9]+$'
     and btrim(v_row.prac_group)::int between 1 and 19 then
    v_prac := btrim(v_row.prac_group)::int;
  end if;
  v_theo := public.tim_roster_theo_letter(v_row.theo_group, v_prac, v_row.gender);
  -- Fetch ONLY the student's own scope rows.
  if v_prac is not null then
    select payload, updated_at into v_prac_payload, v_at
      from public.tim_published_schedule
     where id = 'sched-prac-' || v_prac;
    if not found then
      v_prac_payload := '[]'::jsonb;
    else
      v_prac_payload := coalesce(v_prac_payload -> 'prac', '[]'::jsonb);
    end if;
  end if;
  if v_theo = 'A' or v_theo = 'B' then
    declare
      v_t jsonb;
      v_t_at timestamptz;
    begin
      select payload, updated_at into v_t, v_t_at
        from public.tim_published_schedule
       where id = 'sched-theo-' || v_theo;
      if found then
        v_theo_payload := jsonb_build_object(v_theo, coalesce(v_t -> 'theo' -> v_theo, '{}'::jsonb));
        if v_t_at is not null and (v_at is null or v_t_at > v_at) then v_at := v_t_at; end if;
      end if;
    end;
  end if;
  return jsonb_build_object(
    'ok', true,
    'reg_id', v_row.reg_id,
    'prac', v_prac_payload,
    'theo', v_theo_payload,
    'publishedAt', v_at
  );
end;
$$;

grant execute on function public.tim_get_schedule_for_me(text, text) to anon, authenticated;
