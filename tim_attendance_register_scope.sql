-- =====================================================================
-- Trust in Med — AUDIT2 2026-12-07 (A-1): the full attendance register
-- must not go to a Student code
-- =====================================================================
-- WHY: tim_get_attendance(p_code, p_subject) (§70) returns ALL sheets
-- (up to 5000) with full present/absent payloads to ANYONE holding ANY
-- valid code — including the shared Student code every student has.
-- The personal-page "name proof" gate is UI-only: the data is already
-- on the device via this RPC, so any student can call it directly
-- (anon key + Student code) and read every student's marks.
--
-- WHAT: redefines the RPC (same signature, same return contract) with
-- role scoping. Only Super Admin / Admin / Doctor codes — or a doctor
-- account code (§67) — receive the register. Student and
-- Representative codes now receive an empty set, exactly like an
-- invalid code (indistinguishable, no oracle).
-- The roster-override reader tim_get_roster_overrides is NOT changed
-- here (it is already code-gated and returns only override actions).
--
-- RUN: paste into the Supabase SQL Editor and Run. Idempotent.
-- IMPORTANT — do NOT re-run tim_security70.sql itself afterwards: it
-- would restore the unscoped version (and older writers). Put future
-- changes in a NEW file like this one.
-- =====================================================================

create or replace function public.tim_get_attendance(
  p_code    text,
  p_subject text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_items jsonb;
  v_role  text;
  v_ok    boolean := false;
begin
  -- AUDIT2: the caller must prove a STAFF role — Super Admin, Admin or
  -- Doctor — or a doctor account code (§67). The shared Student code
  -- (and Representative) no longer opens the full register.
  if p_code is not null and length(trim(p_code)) > 0 then
    v_role := public.tim_validate_code(trim(p_code));
    if v_role in ('Super Admin', 'Admin', 'Doctor') then
      v_ok := true;
    elsif v_role is null then
      begin
        select true into v_ok
          from public.tim_doctor_accounts a
         where a.active
           and a.code_hash is not null
           and a.code_hash = public.tim_hash_code(trim(p_code));
        if v_ok is null then v_ok := false; end if;
      exception when others then
        v_ok := false;
      end;
    end if;
  end if;
  if not v_ok then
    return '[]'::jsonb;
  end if;
  select coalesce(jsonb_agg(row_json order by session_date, subject, kind, grp, lecture_key), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'subject',      s.subject,
               'kind',         s.kind,
               'grp',          s.grp,
               'lecture_key',  s.lecture_key,
               'session_date', to_char(s.session_date, 'YYYY-MM-DD'),
               'payload',      s.payload
             ) as row_json,
             s.session_date as session_date,
             s.subject as subject, s.kind as kind, s.grp as grp, s.lecture_key as lecture_key
        from public.tim_attendance_sheets s
       where p_subject is null or s.subject = p_subject
       order by s.session_date, s.subject, s.kind, s.grp, s.lecture_key
       limit 5000
    ) q;
  return v_items;
end;
$$;
grant execute on function public.tim_get_attendance(text, text) to anon, authenticated;
