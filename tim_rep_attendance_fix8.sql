-- =====================================================================
-- TRUST IN MED — Phase 2 Fix 8: Rep attendance editing + theory A/B
-- letter fix. RUN ONCE in Supabase Dashboard > SQL Editor, AFTER
--   tim_rep_attendance.sql (Fix 1), tim_privacy94.sql (§94),
--   tim_published_schedule_scoped.sql, tim_accounts_fix2.sql (#13),
--   tim_admin_tools_fix6.sql (#17).
-- Append as #18 in deploy.sql. Idempotent. Do NOT run live from
-- Muse — the owner runs this in the dashboard.
--
-- WHAT THIS FILE DOES
--  1) tim_rep_get_roster94() — the Rep's roster read (JWT-only, no
--     p_code). A Google-only Representative holds no access code, so
--     the code-gated tim_get_roster94 could never serve him and his
--     attendance sheets, per-student counts and print report were
--     all EMPTY. Same tuple shape as tim_get_roster94
--     ([group_no, full_name, university_id, gender] F/M), from
--     tim_roster94; if that table was never created it falls back
--     to tim_students with the same F/M mapping.
--  2) tim_rep_get_roster_overrides() — the Rep's roster-override
--     read (JWT-only). Without it every roster change (added /
--     deleted student) stayed invisible to the Rep.
--  3) FLIPS the §66 starting state: rep_can_mark = true (owner
--     decision 2026-12-10 — Rep attendance editing is ON). ONLY
--     rep_can_mark is touched; doctor_can_mark is preserved exactly
--     as it is. The in-app toggle in «التحكم بالتحضير» stays the
--     owner's kill-switch: turning it OFF still refuses every Rep
--     save server-side (tim_rep_save_attendance,
--     'rep_marking_revoked') — this file does not touch that RPC.
--  4) THEORY LETTER BUG — the root cause, fixed server-side:
--     the cloud roster (tim_students, every roster SQL file) stores
--     a girl's gender as 'انثى' (bare alif, NO hamza), while every
--     gender test compared strictly against 'أنثى' (with hamza). A
--     girl therefore failed every 'أنثى' test: in the link flow /
--     AI scope she was put in Group B (the boys' group), and in the
--     SQL readers she fell into the `else v_theo := 'A'` default —
--     so a BOY whose gender was ever null/unknown was assigned to
--     group A (the girls' group). Fixed everywhere the server
--     derives the letter:
--       * tim_roster_theo_letter — accepts 'انثى' spellings + 'F'.
--       * tim_get_my_attendance(p_reg_id, p_code) — the Fix 2
--         caller-bound body VERBATIM except the theory block:
--         normalised gender first, then explicit theo_group, then
--         the practical-group number (girls 1-9 -> A, boys 10-19
--         -> B); unknown -> '' (never guessed) and the label is ''
--         too. The auth gate, entries, held totals and today
--         subjects are unchanged — a bare reg_id still returns
--         {ok:false, error:"auth_required"}.
--       * tim_get_schedule_for_me_jwt() — the Fix 2 body VERBATIM
--         except the same theory block.
--     (tim_announcements_my.sql's inlined derivation already has
--     the prac-group fallback, so girls were already right there;
--     it is left untouched.)
--
-- WARNING — NEVER re-run tim_my_attendance.sql (the ORIGINAL file
-- defines the UN-GATED one-argument tim_get_my_attendance(p_reg_id)
-- overload). This file redefines ONLY the two-argument,
-- caller-bound form. NEVER re-run an earlier file afterwards or
-- the Fix 8 gates silently drop — put later changes in a NEW file.
-- =====================================================================

-- (No extension is needed: nothing in this file uses pgcrypto.)

-- ---- shared Rep-JWT helper (identical in the Fix 1 Rep files) -------
create or replace function public.tim_rep_jwt_email()
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_role text;
begin
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then return null; end if;
  select g.role into v_role from public.tim_google_users g
   where g.active and lower(g.email) = lower(v_email)
   limit 1;
  if v_role = 'Representative' then return lower(v_email); end if;
  return null;
end;
$$;

-- ---- 1) Rep roster read (JWT; same shape as tim_get_roster94) -------
create or replace function public.tim_rep_get_roster94()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_items jsonb;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required');
  end if;
  begin
    select coalesce(
             jsonb_agg(jsonb_build_array(r.group_no, r.full_name, r.university_id, r.gender)
                       order by r.group_no, r.full_name),
             '[]'::jsonb)
      into v_items
      from public.tim_roster94 r;
    return v_items;
  exception when undefined_table then
    -- tim_privacy94.sql never ran: fall back to tim_students with
    -- the same F/M mapping tim_roster94 was built from.
    select coalesce(
             jsonb_agg(jsonb_build_array(
               s.prac_group::int, s.name, s.reg_id,
               (case when s.gender in ('أنثى', 'انثى', 'أنثي', 'انثي', 'F', 'female') then 'F'
                     when s.gender in ('ذكر', 'M', 'male') then 'M'
                     when s.prac_group::int between 1 and 9 then 'F'
                     when s.prac_group::int between 10 and 19 then 'M'
                     else 'M' end))
               order by s.prac_group::int, s.name),
             '[]'::jsonb)
      into v_items
      from public.tim_students s
     where s.prac_group ~ '^[0-9]+$';
    return v_items;
  end;
end;
$$;

-- ---- 2) Rep roster-overrides read (JWT; same shape as the code reader)
create or replace function public.tim_rep_get_roster_overrides()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_items jsonb;
begin
  v_email := public.tim_rep_jwt_email();
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required');
  end if;
  select coalesce(jsonb_agg(row_json order by created_at, id), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'action',     o.action,
               'data',       o.data,
               'created_at', o.created_at
             ) as row_json,
             o.created_at as created_at,
             o.id as id
        from public.tim_roster_overrides o
       order by o.created_at, o.id
       limit 5000
    ) q;
  return v_items;
end;
$$;

-- ---- 3) Flip the §66 starting state: Rep editing ON ------------------
-- ONLY rep_can_mark is written; doctor_can_mark is preserved exactly.
-- If the singleton was never created, it is created with both
-- permissions ON (the pre-§66 behaviour for doctors).
do $$
begin
  create table if not exists public.tim_attendance_control (
    id              int primary key default 1 check (id = 1),
    doctor_can_mark boolean not null default true,
    rep_can_mark    boolean not null default true,
    updated_at      timestamptz,
    updated_by      text
  );
  alter table public.tim_attendance_control enable row level security;
  if exists (select 1 from public.tim_attendance_control where id = 1) then
    update public.tim_attendance_control
       set rep_can_mark = true,
           updated_at = now(),
           updated_by = 'Fix 8 (owner decision 2026-12-10) — Rep attendance editing enabled; the in-app toggle stays the kill-switch'
     where id = 1;
  else
    insert into public.tim_attendance_control (id, doctor_can_mark, rep_can_mark, updated_at, updated_by)
    values (1, true, true, now(), 'Fix 8 (owner decision 2026-12-10) — Rep attendance editing enabled; the in-app toggle stays the kill-switch');
  end if;
end $$;

-- ---- 4a) Theory letter: accept the cloud's 'انثى' spelling ----------
-- Same rule as before (explicit group, then gender, then the roster
-- convention girls 1-9 -> A / boys 10-19 -> B, else ''), except the
-- gender test now accepts every spelling the cloud actually stores.
create or replace function public.tim_roster_theo_letter(
  p_theo_group text, p_prac_group int, p_gender text
)
returns text
language sql immutable
as $$
  select case
    when coalesce(p_theo_group, '') ilike '%Group B%' or coalesce(p_theo_group, '') = 'B'
         or coalesce(p_theo_group, '') ilike '%العيال%' then 'B'
    when coalesce(p_theo_group, '') ilike '%Group A%' or coalesce(p_theo_group, '') = 'A'
         or coalesce(p_theo_group, '') ilike '%البنات%' then 'A'
    when p_gender in ('ذكر', 'M', 'male') then 'B'
    when p_gender in ('أنثى', 'انثى', 'أنثي', 'انثي', 'F', 'female') then 'A'
    when p_prac_group between 1 and 9 then 'A'
    when p_prac_group between 10 and 19 then 'B'
    else ''
  end;
$$;

-- ---- 4b) tim_get_my_attendance — Fix 2 body verbatim, theory block fixed
-- Auth gate (Stage 1 + Fix 2 C11) unchanged: SA/Admin code may read
-- any student's summary; anyone else must prove the reg_id is theirs
-- (linked Google JWT or personal code). A bare reg_id still returns
-- auth_required. The ONLY changes are the theory derivation and the
-- label for an unknown letter ('' instead of a guessed "Group A").
create or replace function public.tim_get_my_attendance(p_reg_id text, p_code text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_student record;
  v_prac text;
  v_theo text;
  v_key text;
  v_today date;
  v_entries jsonb;
  v_held jsonb;
  v_today_subjects jsonb;
  v_email text;
  v_linked text;
  v_gu_email text;
  v_allowed boolean := false;
begin
  if p_reg_id is null or length(trim(p_reg_id)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'reg_id is required');
  end if;

  if p_code is not null and length(btrim(p_code)) > 0 then
    if public.tim_validate_code(btrim(p_code)) in ('Super Admin', 'Admin') then
      v_allowed := true;
    end if;
  end if;

  if not v_allowed then
    v_email := nullif(auth.jwt() ->> 'email', '');
    if v_email is not null then
      select g.linked_student_id into v_linked
        from public.tim_google_users g
       where lower(g.email) = lower(v_email) limit 1;
      if v_linked is not null and btrim(v_linked) = btrim(p_reg_id) then
        v_allowed := true;
      end if;
    end if;
  end if;
  if not v_allowed and p_code is not null and length(btrim(p_code)) > 0 then
    select g.email into v_gu_email
      from public.tim_google_users g
     where g.linked_student_id = btrim(p_reg_id) limit 1;
    if v_gu_email is not null and public.tim_validate_student_code(v_gu_email, p_code) then
      v_allowed := true;
    end if;
  end if;
  if not v_allowed then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;

  select s.reg_id, s.name, s.group_name, s.theo_group, s.prac_group, s.batch, s.gender
    into v_student
    from public.tim_students s
   where s.reg_id = trim(p_reg_id)
   limit 1;

  if v_student is null then
    return jsonb_build_object('ok', false, 'error', 'student_not_found');
  end if;

  v_prac := coalesce(nullif(trim(v_student.prac_group), ''), nullif(trim(v_student.group_name), ''));

  -- FIX 8 — THEORY LETTER: the cloud stores a girl as 'انثى' (bare
  -- alif), so the old `gender = 'أنثى'` test never matched a girl.
  -- Normalised gender first, then the explicit theo_group, then the
  -- practical-group number; unknown -> '' (never guessed — the old
  -- `else 'A'` assigned boys with a null/unknown gender to the
  -- girls' group A).
  if v_student.gender in ('أنثى', 'انثى', 'أنثي', 'انثي', 'F', 'female') then v_theo := 'A';
  elsif v_student.gender in ('ذكر', 'M', 'male') then v_theo := 'B';
  elsif v_student.theo_group ilike '%Group B%' or trim(coalesce(v_student.theo_group, '')) = 'B' then v_theo := 'B';
  elsif v_student.theo_group ilike '%Group A%' or trim(coalesce(v_student.theo_group, '')) = 'A' then v_theo := 'A';
  elsif v_prac is not null and v_prac ~ '^[0-9]+$' and v_prac::int between 1 and 9 then v_theo := 'A';
  elsif v_prac is not null and v_prac ~ '^[0-9]+$' and v_prac::int between 10 and 19 then v_theo := 'B';
  else v_theo := ''; end if;

  v_key := 'g' || coalesce(v_prac, '') || '|' || regexp_replace(btrim(v_student.name), '\s+', ' ', 'g');
  v_today := (now() at time zone 'Asia/Aden')::date;

  select coalesce(jsonb_agg(e order by e.session_date desc, e.subject, e.lecture_key), '[]'::jsonb)
    into v_entries
    from (
      select sh.subject as subject, sh.kind as kind, sh.grp as grp,
             sh.lecture_key as lecture_key,
             coalesce(sh.payload ->> 'lectureTitle', '') as lecture_title,
             to_char(sh.session_date, 'YYYY-MM-DD') as session_date,
             case when exists (select 1
                                 from jsonb_array_elements_text(coalesce(sh.payload -> 'present', '[]'::jsonb)) as t(k)
                                where regexp_replace(btrim(t.k), '\s+', ' ', 'g') = v_key)
                  then 'P' else 'A' end as status
        from public.tim_attendance_sheets sh
       where exists (select 1
                       from jsonb_array_elements_text(coalesce(sh.payload -> 'present', '[]'::jsonb)) as t(k)
                      where regexp_replace(btrim(t.k), '\s+', ' ', 'g') = v_key)
          or exists (select 1
                       from jsonb_array_elements_text(coalesce(sh.payload -> 'absent', '[]'::jsonb)) as t(k)
                      where regexp_replace(btrim(t.k), '\s+', ' ', 'g') = v_key)
    ) e;

  select coalesce(jsonb_object_agg(h.subject, h.n), '{}'::jsonb)
    into v_held
    from (
      select sh.subject as subject, count(*)::int as n
        from public.tim_attendance_sheets sh
       where (sh.kind = 'prac' and sh.grp = v_prac)
          or (sh.kind = 'theo' and sh.grp = v_theo)
       group by sh.subject
    ) h;

  select coalesce(jsonb_agg(distinct sh.subject order by sh.subject), '[]'::jsonb)
    into v_today_subjects
    from public.tim_attendance_sheets sh
   where sh.session_date = v_today
     and ((sh.kind = 'prac' and sh.grp = v_prac)
       or (sh.kind = 'theo' and sh.grp = v_theo));

  return jsonb_build_object(
    'ok', true,
    'student', jsonb_build_object(
      'name', v_student.name,
      'reg_id', v_student.reg_id,
      'prac_group', coalesce(v_prac, ''),
      'theo_group', v_theo,
      'theo_label', case when v_theo = 'B' then 'Group B – العيال' when v_theo = 'A' then 'Group A – البنات' else '' end,
      'batch', coalesce(v_student.batch, ''),
      'gender', coalesce(v_student.gender, '')
    ),
    'today_date', to_char(v_today, 'YYYY-MM-DD'),
    'entries', v_entries,
    'held', v_held,
    'today_subjects', v_today_subjects
  );
end;
$$;
grant execute on function public.tim_get_my_attendance(text, text) to anon, authenticated;

-- ---- 4c) tim_get_schedule_for_me_jwt — Fix 2 body verbatim, theory block fixed
create or replace function public.tim_get_schedule_for_me_jwt()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_reg text;
  v_row record;
  v_prac int;
  v_theo text;
  v_prac_payload jsonb := '[]'::jsonb;
  v_theo_payload jsonb := '{}'::jsonb;
  v_at timestamptz := null;
begin
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select g.linked_student_id into v_reg
    from public.tim_google_users g
   where lower(g.email) = lower(v_email) limit 1;
  if v_reg is null or btrim(v_reg) = '' then
    return jsonb_build_object('ok', false, 'error', 'unknown student', 'prac', '[]'::jsonb, 'theo', '{}'::jsonb);
  end if;
  select reg_id, prac_group, theo_group, gender into v_row
    from public.tim_students
   where reg_id = btrim(v_reg) limit 1;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'unknown student', 'prac', '[]'::jsonb, 'theo', '{}'::jsonb);
  end if;
  v_prac := null;
  if v_row.prac_group is not null
     and length(btrim(v_row.prac_group)) between 1 and 2
     and btrim(v_row.prac_group) ~ '^[0-9]+$'
     and btrim(v_row.prac_group)::int between 1 and 19 then
    v_prac := btrim(v_row.prac_group)::int;
  end if;
  -- FIX 8 — THEORY LETTER: same normalised-gender + prac fallback
  -- as 4b; unknown -> '' (the theo payload stays empty, never the
  -- wrong group's schedule).
  if v_row.gender in ('أنثى', 'انثى', 'أنثي', 'انثي', 'F', 'female') then v_theo := 'A';
  elsif v_row.gender in ('ذكر', 'M', 'male') then v_theo := 'B';
  elsif v_row.theo_group ilike '%Group B%' or trim(coalesce(v_row.theo_group, '')) = 'B' then v_theo := 'B';
  elsif v_row.theo_group ilike '%Group A%' or trim(coalesce(v_row.theo_group, '')) = 'A' then v_theo := 'A';
  elsif v_prac between 1 and 9 then v_theo := 'A';
  elsif v_prac between 10 and 19 then v_theo := 'B';
  else v_theo := ''; end if;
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
grant execute on function public.tim_get_schedule_for_me_jwt() to anon, authenticated;

grant execute on function public.tim_rep_jwt_email() to anon, authenticated;
grant execute on function public.tim_rep_get_roster94() to anon, authenticated;
grant execute on function public.tim_rep_get_roster_overrides() to anon, authenticated;
grant execute on function public.tim_roster_theo_letter(text, int, text) to anon, authenticated;

-- =====================================================================
-- VERIFY (owner, in Supabase SQL Editor, after running this file):
--   select rep_can_mark, doctor_can_mark from tim_attendance_control;
--     -> rep_can_mark must be true; doctor_can_mark unchanged.
--   select public.tim_roster_theo_letter('A', 17, 'انثى');
--     -> 'A' (explicit letter still wins).
--   select public.tim_roster_theo_letter('', 3, 'انثى');
--     -> 'A' (a girl stored as 'انثى' is a girl now).
--   select public.tim_roster_theo_letter('', 17, 'ذكر');
--     -> 'B'.
--   select public.tim_roster_theo_letter('', 17, null);
--     -> 'B' (prac-group fallback, no gender needed).
--   As a Representative (signed in to the app): open
--   «كشوف الحضور والغياب» — the student list must be full, the
--   theo A sheet must list girls only, theo B boys only, and a
--   corrected mark must show "تم حفظ الكشف في السحابة وتم التحقق
--   منه". Turn rep_can_mark OFF in «التحكم بالتحضير» and the same
--   save must be refused (print-only again).
-- =====================================================================
