-- =====================================================================
-- TRUST IN MED — "ملخص حضوري": one student's OWN attendance (2026-12-07)
-- Run ONCE in Supabase Dashboard > SQL Editor (project jezkxfmrwfebevwrfnal),
-- AFTER tim_attendance.sql (or tim_security70.sql) AND tim_students_cloud.sql.
-- Safe to re-run (CREATE OR REPLACE FUNCTION).
--
-- Why a new RPC: tim_get_attendance(p_code, p_subject) (§70) needs a
-- proven role code AND returns the WHOLE batch register. A Google-only
-- student has no session code, so it returns [] for him — and handing
-- him the full register would expose every student's marks. This RPC
-- takes ONLY his own رقم القيد and returns ONLY his own marks, plus
-- the held-sheet totals in his scope — nothing about any other student.
--
-- What it returns (jsonb):
--   { ok: true,
--     student: { name, reg_id, prac_group, theo_group, theo_label, batch, gender },
--     today_date: "YYYY-MM-DD" (Asia/Aden),
--     entries: [ { subject, kind, grp, lecture_key, lecture_title,
--                  session_date, status: "P"|"A" } ... ]  (newest first),
--     held: { "<subject>": <saved sheets in his scope> },
--     today_subjects: [ "<subject with a sheet today in his scope>" ] }
--   { ok: false, error: "student_not_found" } when the رقم القيد is unknown.
--
-- Matching: the student key is 'g<pracGroup>|<name>' — the same key the
-- app's attendance sheets use. Names are compared whitespace-normalised
-- (trim + collapse), because the roster PDF stores names without spaces
-- in places. The theoretical group comes from gender (أنثى → A,
-- ذكر → B), falling back to the stored theo_group text.
--
-- Security: SECURITY DEFINER, search_path pinned. The tables keep RLS
-- with NO policies (direct access denied); this function is the only
-- reader, and it filters server-side to the one reg_id given. A reg_id
-- is already the student's login key in this app (entering it opens his
-- page), so requiring it here matches the existing posture — and it is
-- strictly narrower than the code-gated full-register read.
-- =====================================================================

create or replace function public.tim_get_my_attendance(p_reg_id text)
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
begin
  if p_reg_id is null or length(trim(p_reg_id)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'reg_id is required');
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

  if v_student.gender = 'أنثى' then v_theo := 'A';
  elsif v_student.gender = 'ذكر' then v_theo := 'B';
  elsif v_student.theo_group ilike '%Group B%' or trim(coalesce(v_student.theo_group, '')) = 'B' then v_theo := 'B';
  else v_theo := 'A';
  end if;

  v_key := 'g' || coalesce(v_prac, '') || '|' || regexp_replace(btrim(v_student.name), '\s+', ' ', 'g');
  v_today := (now() at time zone 'Asia/Aden')::date;

  -- This student's marks only (present/absent arrays hold 'g<group>|<name>' keys).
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

  -- Held totals in HIS scope: every saved sheet for his practical group
  -- or his theoretical A/B — the denominator of "حضرت X من Y".
  select coalesce(jsonb_object_agg(h.subject, h.n), '{}'::jsonb)
    into v_held
    from (
      select sh.subject as subject, count(*)::int as n
        from public.tim_attendance_sheets sh
       where (sh.kind = 'prac' and sh.grp = v_prac)
          or (sh.kind = 'theo' and sh.grp = v_theo)
       group by sh.subject
    ) h;

  -- Subjects with a sheet TODAY in his scope (tells "حُضّر اليوم" apart
  -- from "no mark recorded for him yet").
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
      'theo_label', case when v_theo = 'B' then 'Group B – العيال' else 'Group A – البنات' end,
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

grant execute on function public.tim_get_my_attendance(text) to anon, authenticated;

-- =====================================================================
-- No bootstrap needed. Until this file is run, the app feature-detects
-- the missing RPC (PGRST202) and the "ملخص حضوري" card shows a calm
-- "غير مفعّلة بعد" note — nothing else in the app is affected.
-- =====================================================================
