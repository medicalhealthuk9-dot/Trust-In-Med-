-- =====================================================================
-- TRUST IN MED — PHASE 2 Fix 12: world-class features (2026-12-10)
-- Run in Supabase Dashboard > SQL Editor (project trust-in-med).
--
-- RUN ORDER: #21 in deploy.sql — AFTER #20 tim_role_publish_fix12.sql (and #19 tim_exam_dates.sql).
-- Idempotent: CREATE TABLE IF NOT EXISTS + CREATE OR REPLACE.
--
-- What this file adds (all in-app only, cloud-first, scoped):
--  * tim_quizzes + tim_quiz_attempts — a question bank built ONLY
--    from the app's own lectures/subjects. A quiz carries a scope
--    (prac group 1-19, theo A/B, or batch-wide "all"); a student
--    lists ONLY quizzes in his own scope, answers are NEVER sent
--    to the client — grading happens here, server-side — and the
--    attempt (score/total) is stored in the cloud.
--  * tim_messages — scoped in-app messaging. A student messages
--    ONLY a doctor assigned to his own group (prac group / theo
--    letter, from tim_google_users) or the batch Rep. A doctor
--    replies ONLY to students in his own scope. The Rep (Admin
--    code, as everywhere else) answers rep-addressed threads.
--    NO student-to-student messaging exists anywhere here.
--  * tim_admin_results_summary — Admin / Super Admin ONLY, and it
--    returns AGGREGATES ONLY (per exam+subject: n, avg/min/max
--    score). No reg_id, no name, no individual row ever leaves
--    the server through it.
--
-- Prerequisites (already run live — do NOT re-run them):
--  tim_access_codes.sql (tim_validate_code / tim_hash_code),
--  tim_student_codes.sql (tim_validate_student_code),
--  tim_students_cloud.sql (tim_students),
--  tim_google_users.sql (tim_google_users: doctor assignments),
--  tim_doctor_accounts67.sql (tim_doctor_accounts: private codes),
--  tim_student_results.sql (tim_student_results).
--
-- Security posture — identical to tim_exam_dates.sql:
--  * Every table has RLS enabled and NO policies at all: nobody
--    (anon or authenticated) can read or write it directly.
--  * All access goes through the narrow SECURITY DEFINER functions
--    below. Student proof reuses the tim_get_my_results pattern
--    (linked email + personal code via tim_validate_student_code);
--    a reg_id alone opens nothing. Doctor proof is the §67 private
--    code (hash match in tim_doctor_accounts) — the shared Doctor
--    role code proves NO identity, so it can neither publish a
--    quiz nor read a doctor inbox. The Rep acts under the Admin
--    code, exactly as in every other Rep write path.
-- =====================================================================

-- NOTE: no extension is needed — gen_random_uuid() is built into
-- PostgreSQL 13+ (Supabase runs 15+), so this file runs clean in
-- pglite as well as in Supabase.

-- ---------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------
create table if not exists public.tim_quizzes (
  id            uuid primary key default gen_random_uuid(),
  title         text not null,
  subject       text not null,
  lecture_title text,
  scope_kind    text not null check (scope_kind in ('prac', 'theo', 'all')),
  scope_value   text not null default '',
  questions     jsonb not null default '[]'::jsonb,
  created_by    text not null default '',
  created_by_role text not null default '',
  created_at    timestamptz not null default now()
);
alter table public.tim_quizzes enable row level security;

create table if not exists public.tim_quiz_attempts (
  id         uuid primary key default gen_random_uuid(),
  reg_id     text not null,
  quiz_id    uuid not null references public.tim_quizzes(id) on delete cascade,
  score      int not null default 0,
  total      int not null default 0,
  created_at timestamptz not null default now()
);
alter table public.tim_quiz_attempts enable row level security;

create table if not exists public.tim_messages (
  id             uuid primary key default gen_random_uuid(),
  sender_kind    text not null check (sender_kind in ('student', 'doctor', 'rep')),
  sender_ref     text not null,
  sender_name    text not null default '',
  recipient_kind text not null check (recipient_kind in ('student', 'doctor', 'rep')),
  recipient_ref  text not null,
  subject        text not null default '',
  body           text not null default '',
  read_at        timestamptz,
  created_at     timestamptz not null default now()
);
alter table public.tim_messages enable row level security;

-- ---------------------------------------------------------------------
-- Helper: prove a student by linked email + personal code.
-- (Same two-step proof as tim_get_my_results Path 2.)
-- ---------------------------------------------------------------------
create or replace function public.tim_fix12_student_proof(p_reg_id text, p_code text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
begin
  if p_reg_id is null or btrim(p_reg_id) = '' then return false; end if;
  if p_code is null or btrim(p_code) = '' then return false; end if;
  select g.email into v_email
    from public.tim_google_users g
   where g.linked_student_id = btrim(p_reg_id)
   limit 1;
  if v_email is null then return false; end if;
  return public.tim_validate_student_code(v_email, btrim(p_code));
end;
$$;

-- ---------------------------------------------------------------------
-- Helper: a student's scope (prac group + theo letter A/B).
-- Theo comes from gender (أنثى → A, ذكر → B), like
-- tim_get_my_attendance; falls back to the stored theo_group.
-- ---------------------------------------------------------------------
create or replace function public.tim_fix12_student_scope(p_reg_id text)
returns table (prac text, theo text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_student record;
  v_prac text;
  v_theo text;
begin
  if p_reg_id is null or btrim(p_reg_id) = '' then return; end if;
  select s.reg_id, s.name, s.group_name, s.theo_group, s.prac_group, s.batch, s.gender
    into v_student
    from public.tim_students s
   where s.reg_id = btrim(p_reg_id)
   limit 1;
  if v_student is null then return; end if;
  v_prac := coalesce(nullif(btrim(v_student.prac_group), ''), nullif(btrim(v_student.group_name), ''));
  if v_student.gender = 'أنثى' then v_theo := 'A';
  elsif v_student.gender = 'ذكر' then v_theo := 'B';
  elsif v_student.theo_group ilike '%Group B%' or btrim(coalesce(v_student.theo_group, '')) = 'B' then v_theo := 'B';
  else v_theo := 'A';
  end if;
  return query select v_prac, v_theo;
end;
$$;

-- ---------------------------------------------------------------------
-- Helper: may doctor p_doctor_name reach a student of prac p_prac /
-- theo p_theo for subject p_subject? (p_subject null/'' skips the
-- subject check — used when listing contacts.)
--  * Needs a tim_google_users Doctor row (active) for that name.
--  * Subject: the row's subject matches, OR the §67 account's
--    subjects array contains it. Empty on both sides = legacy allow.
--  * Groups: a prac doctor's prac_group list must contain p_prac
--    (empty = no assignment yet = both, legacy); a theo doctor's
--    theo_groups must contain p_theo (empty = both, legacy).
--  * No google_users row: fall back to tim_doctor_accounts alone
--    (subject in the array, division allows the kind).
-- ---------------------------------------------------------------------
create or replace function public.tim_fix12_doctor_may_reach(
  p_doctor_name text, p_prac text, p_theo text, p_subject text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_g record;
  v_has_g boolean := false;
  v_has_a boolean := false;
  v_acct_subjects jsonb;
  v_acct_division text;
  v_subject_ok boolean := false;
  v_group_ok boolean := false;
  v_tokens text[];
begin
  -- NOTE (Fix 12): NEVER test a record with IS NULL / IS NOT NULL —
  -- a ROW value is NULL only when ALL its fields are null, so a row
  -- with any null column (e.g. theo_groups) is neither NULL nor
  -- NOT NULL. Use FOUND (set by SELECT INTO) instead.
  if p_doctor_name is null or btrim(p_doctor_name) = '' then return false; end if;
  select g.name, g.subject, g.doctor_type, g.prac_group, g.theo_groups
    into v_g
    from public.tim_google_users g
   where g.role = 'Doctor'
     and g.active is distinct from false
     and btrim(g.name) = btrim(p_doctor_name)
   limit 1;
  v_has_g := found;
  select a.subjects, a.division into v_acct_subjects, v_acct_division
    from public.tim_doctor_accounts a
   where btrim(a.name) = btrim(p_doctor_name)
     and a.active is distinct from false
   limit 1;
  v_has_a := found;
  if not v_has_g and not v_has_a then return false; end if;
  -- Subject check: google row's subject wins; else the §67 account's
  -- subjects array; empty on both sides = legacy allow.
  if p_subject is null or btrim(p_subject) = '' then v_subject_ok := true;
  elsif v_has_g and v_g.subject is not null and btrim(v_g.subject) <> '' then
    v_subject_ok := (btrim(v_g.subject) = btrim(p_subject));
    if not v_subject_ok and v_has_a and v_acct_subjects is not null then
      v_subject_ok := exists (select 1 from jsonb_array_elements_text(v_acct_subjects) t(x) where btrim(t.x) = btrim(p_subject));
    end if;
  elsif v_has_a and v_acct_subjects is not null and jsonb_array_length(coalesce(v_acct_subjects, '[]'::jsonb)) > 0 then
    v_subject_ok := exists (select 1 from jsonb_array_elements_text(v_acct_subjects) t(x) where btrim(t.x) = btrim(p_subject));
  else v_subject_ok := true;
  end if;
  if not v_has_g then
    -- No google_users row: division alone decides the kind.
    if p_prac is not null and btrim(coalesce(p_prac, '')) <> '' then
      v_group_ok := v_acct_division in ('prac', 'both');
    elsif p_theo is not null and btrim(coalesce(p_theo, '')) <> '' then
      v_group_ok := v_acct_division in ('theo', 'both');
    else v_group_ok := true;
    end if;
    return v_subject_ok and v_group_ok;
  end if;
  -- Group check.
  if v_g.doctor_type = 'prac' then
    if v_g.prac_group is null or btrim(v_g.prac_group) = '' then v_group_ok := true;
    else
      v_tokens := string_to_array(v_g.prac_group, ',');
      v_group_ok := exists (select 1 from unnest(v_tokens) t(x) where btrim(t.x) = btrim(coalesce(p_prac, '')) and btrim(coalesce(p_prac, '')) <> '');
    end if;
  elsif v_g.doctor_type = 'theo' then
    if v_g.theo_groups is null or btrim(v_g.theo_groups) = '' then v_group_ok := true;
    else
      v_tokens := string_to_array(v_g.theo_groups, ',');
      v_group_ok := exists (select 1 from unnest(v_tokens) t(x) where upper(btrim(t.x)) = upper(btrim(coalesce(p_theo, ''))) and btrim(coalesce(p_theo, '')) <> '');
    end if;
  else
    -- No doctor_type: accept if EITHER assignment matches (or is empty).
    v_group_ok := true;
    if v_g.prac_group is not null and btrim(v_g.prac_group) <> '' and p_prac is not null and btrim(p_prac) <> '' then
      v_tokens := string_to_array(v_g.prac_group, ',');
      v_group_ok := exists (select 1 from unnest(v_tokens) t(x) where btrim(t.x) = btrim(p_prac));
    end if;
    if v_group_ok and v_g.theo_groups is not null and btrim(v_g.theo_groups) <> '' and p_theo is not null and btrim(p_theo) <> '' then
      v_tokens := string_to_array(v_g.theo_groups, ',');
      v_group_ok := exists (select 1 from unnest(v_tokens) t(x) where upper(btrim(t.x)) = upper(btrim(p_theo)));
    end if;
  end if;
  return v_subject_ok and v_group_ok;
end;
$$;

-- ---------------------------------------------------------------------
-- Helper: validate a quiz payload. Returns an error string, or ''.
-- questions: 1..10 items, each {q, choices[exactly 4], answer 0..3,
-- explain?}. Lengths are capped so one bad payload cannot bloat
-- the table.
-- ---------------------------------------------------------------------
create or replace function public.tim_fix12_quiz_error(p_quiz jsonb)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_q jsonb;
  v_c jsonb;
begin
  if p_quiz is null or jsonb_typeof(p_quiz) <> 'object' then return 'quiz_required'; end if;
  if p_quiz ->> 'title' is null or btrim(p_quiz ->> 'title') = '' or length(btrim(p_quiz ->> 'title')) > 120 then return 'title_required'; end if;
  if p_quiz ->> 'subject' is null or btrim(p_quiz ->> 'subject') = '' or length(btrim(p_quiz ->> 'subject')) > 80 then return 'subject_required'; end if;
  if p_quiz ->> 'scope_kind' is null or (p_quiz ->> 'scope_kind') not in ('prac', 'theo', 'all') then return 'scope_required'; end if;
  if (p_quiz ->> 'scope_kind') = 'prac' and ((p_quiz ->> 'scope_value') is null or btrim(p_quiz ->> 'scope_value') = '' or (p_quiz ->> 'scope_value') !~ '^[0-9]{1,2}$') then return 'scope_value_required'; end if;
  if (p_quiz ->> 'scope_kind') = 'theo' and ((p_quiz ->> 'scope_value') is null or upper(btrim(p_quiz ->> 'scope_value')) not in ('A', 'B')) then return 'scope_value_required'; end if;
  if p_quiz -> 'questions' is null or jsonb_typeof(p_quiz -> 'questions') <> 'array' then return 'questions_required'; end if;
  if jsonb_array_length(p_quiz -> 'questions') < 1 or jsonb_array_length(p_quiz -> 'questions') > 10 then return 'questions_1_to_10'; end if;
  for v_q in select * from jsonb_array_elements(p_quiz -> 'questions') loop
    if v_q ->> 'q' is null or btrim(v_q ->> 'q') = '' or length(btrim(v_q ->> 'q')) > 500 then return 'question_text_required'; end if;
    if v_q -> 'choices' is null or jsonb_typeof(v_q -> 'choices') <> 'array' or jsonb_array_length(v_q -> 'choices') <> 4 then return 'choices_4_required'; end if;
    for v_c in select * from jsonb_array_elements(v_q -> 'choices') loop
      if jsonb_typeof(v_c) <> 'string' or btrim(v_c #>> '{}') = '' or length(btrim(v_c #>> '{}')) > 200 then return 'choice_text_required'; end if;
    end loop;
    if v_q ->> 'answer' is null or (v_q ->> 'answer') !~ '^[0-3]$' then return 'answer_0_to_3'; end if;
    if v_q ->> 'explain' is not null and length(v_q ->> 'explain') > 500 then return 'explain_too_long'; end if;
  end loop;
  return '';
end;
$$;

-- ---------------------------------------------------------------------
-- tim_publish_quiz(p_code, p_quiz) — create a quiz in the cloud.
-- Admin / Super Admin: any scope. Doctor: ONLY with his §67 private
-- code (the shared Doctor role code is refused — it proves no
-- identity), only his own subjects, only his assigned groups, and
-- never batch-wide "all". The Rep publishes under the Admin code.
-- ---------------------------------------------------------------------
create or replace function public.tim_publish_quiz(p_code text, p_quiz jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_err text;
  v_doc text;
  v_div text;
  v_subj text;
  v_kind text;
  v_val text;
  v_g record;
  v_id uuid;
begin
  if p_code is null or btrim(p_code) = '' then return jsonb_build_object('ok', false, 'error', 'code_required'); end if;
  v_err := public.tim_fix12_quiz_error(p_quiz);
  if v_err <> '' then return jsonb_build_object('ok', false, 'error', v_err); end if;
  v_role := public.tim_validate_code(btrim(p_code));
  v_subj := btrim(p_quiz ->> 'subject');
  v_kind := p_quiz ->> 'scope_kind';
  v_val := coalesce(btrim(p_quiz ->> 'scope_value'), '');
  if v_role in ('Super Admin', 'Admin') then
    insert into public.tim_quizzes (title, subject, lecture_title, scope_kind, scope_value, questions, created_by, created_by_role)
    values (btrim(p_quiz ->> 'title'), v_subj, nullif(btrim(coalesce(p_quiz ->> 'lecture_title', '')), ''), v_kind, case when v_kind = 'all' then '' else v_val end, p_quiz -> 'questions', v_role, v_role)
    returning id into v_id;
    return jsonb_build_object('ok', true, 'id', v_id);
  end if;
  if v_role = 'Doctor' then
    return jsonb_build_object('ok', false, 'error', 'doctor_private_code_required');
  end if;
  -- Doctor private code?
  select a.name, a.division into v_doc, v_div
    from public.tim_doctor_accounts a
   where a.code_hash = public.tim_hash_code(btrim(p_code))
     and a.active is distinct from false
   limit 1;
  if v_doc is null then return jsonb_build_object('ok', false, 'error', 'forbidden'); end if;
  -- Own subjects only (empty subjects array = legacy allow).
  if exists (select 1 from public.tim_doctor_accounts a where btrim(a.name) = btrim(v_doc) and a.subjects is not null and jsonb_array_length(a.subjects) > 0) then
    if not exists (select 1 from public.tim_doctor_accounts a, jsonb_array_elements_text(a.subjects) t(x) where btrim(a.name) = btrim(v_doc) and btrim(t.x) = v_subj) then
      return jsonb_build_object('ok', false, 'error', 'doctor_subject_not_allowed');
    end if;
  end if;
  -- Assigned groups only; never batch-wide.
  if v_kind = 'all' then return jsonb_build_object('ok', false, 'error', 'scope_not_assigned'); end if;
  if v_kind = 'prac' and v_div not in ('prac', 'both') then return jsonb_build_object('ok', false, 'error', 'scope_not_assigned'); end if;
  if v_kind = 'theo' and v_div not in ('theo', 'both') then return jsonb_build_object('ok', false, 'error', 'scope_not_assigned'); end if;
  select g.prac_group, g.theo_groups, g.doctor_type into v_g
    from public.tim_google_users g
   where g.role = 'Doctor' and g.active is distinct from false and btrim(g.name) = btrim(v_doc) limit 1;
  if found then
    if v_kind = 'prac' and v_g.prac_group is not null and btrim(v_g.prac_group) <> '' then
      if not exists (select 1 from unnest(string_to_array(v_g.prac_group, ',')) t(x) where btrim(t.x) = v_val) then
        return jsonb_build_object('ok', false, 'error', 'scope_not_assigned');
      end if;
    end if;
    if v_kind = 'theo' and v_g.theo_groups is not null and btrim(v_g.theo_groups) <> '' then
      if not exists (select 1 from unnest(string_to_array(v_g.theo_groups, ',')) t(x) where upper(btrim(t.x)) = upper(v_val)) then
        return jsonb_build_object('ok', false, 'error', 'scope_not_assigned');
      end if;
    end if;
  end if;
  insert into public.tim_quizzes (title, subject, lecture_title, scope_kind, scope_value, questions, created_by, created_by_role)
  values (btrim(p_quiz ->> 'title'), v_subj, nullif(btrim(coalesce(p_quiz ->> 'lecture_title', '')), ''), v_kind, v_val, p_quiz -> 'questions', v_doc, 'Doctor')
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;

-- ---------------------------------------------------------------------
-- tim_list_quizzes(p_reg_id, p_code) — the student's OWN-scope
-- quizzes only, with answers + explanations STRIPPED (grading is
-- server-side in tim_submit_quiz). No proof → {ok:false}.
-- ---------------------------------------------------------------------
create or replace function public.tim_list_quizzes(p_reg_id text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_scope record;
  v_items jsonb;
begin
  if not public.tim_fix12_student_proof(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select s.prac, s.theo into v_scope from public.tim_fix12_student_scope(p_reg_id) s limit 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'student_not_found'); end if;
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id', q.id, 'title', q.title, 'subject', q.subject,
               'lecture_title', q.lecture_title,
               'scope_kind', q.scope_kind, 'scope_value', q.scope_value,
               'created_by', q.created_by, 'created_at', q.created_at,
               'questions', (
                 select coalesce(jsonb_agg(jsonb_build_object('q', qq ->> 'q', 'choices', qq -> 'choices') order by ord), '[]'::jsonb)
                   from jsonb_array_elements(q.questions) with ordinality as t(qq, ord)
               )
             ) as row_json,
             q.created_at as created_at
        from public.tim_quizzes q
       where q.scope_kind = 'all'
          or (q.scope_kind = 'prac' and q.scope_value = coalesce(v_scope.prac, ''))
          or (q.scope_kind = 'theo' and upper(q.scope_value) = upper(coalesce(v_scope.theo, '')))
       order by q.created_at desc
       limit 200
    ) s;
  return v_items;
end;
$$;

-- ---------------------------------------------------------------------
-- tim_submit_quiz(p_reg_id, p_code, p_quiz_id, p_answers) — grade
-- server-side, store the attempt, return instant feedback
-- (per-question correct + explanation). Answers are an array of
-- choice indexes, position-matched to the questions.
-- ---------------------------------------------------------------------
create or replace function public.tim_submit_quiz(p_reg_id text, p_code text, p_quiz_id uuid, p_answers jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_scope record;
  v_quiz record;
  v_total int := 0;
  v_score int := 0;
  v_fb jsonb := '[]'::jsonb;
  v_i int := 0;
  v_q jsonb;
  v_given int;
  v_correct int;
begin
  if not public.tim_fix12_student_proof(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select s.prac, s.theo into v_scope from public.tim_fix12_student_scope(p_reg_id) s limit 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'student_not_found'); end if;
  select q.* into v_quiz from public.tim_quizzes q where q.id = p_quiz_id limit 1;
  if v_quiz is null then return jsonb_build_object('ok', false, 'error', 'quiz_not_found'); end if;
  if not (v_quiz.scope_kind = 'all'
          or (v_quiz.scope_kind = 'prac' and v_quiz.scope_value = coalesce(v_scope.prac, ''))
          or (v_quiz.scope_kind = 'theo' and upper(v_quiz.scope_value) = upper(coalesce(v_scope.theo, '')))) then
    return jsonb_build_object('ok', false, 'error', 'quiz_not_in_scope');
  end if;
  if p_answers is null or jsonb_typeof(p_answers) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'answers_required');
  end if;
  v_total := jsonb_array_length(v_quiz.questions);
  for v_q in select * from jsonb_array_elements(v_quiz.questions) loop
    v_given := -1;
    if v_i < jsonb_array_length(p_answers) then
      begin v_given := (p_answers ->> v_i)::int; exception when others then v_given := -1; end;
    end if;
    v_correct := (v_q ->> 'answer')::int;
    if v_given = v_correct then v_score := v_score + 1; end if;
    v_fb := v_fb || jsonb_build_object('correct', v_given = v_correct, 'explain', coalesce(v_q ->> 'explain', ''), 'answer', v_correct);
    v_i := v_i + 1;
  end loop;
  insert into public.tim_quiz_attempts (reg_id, quiz_id, score, total)
  values (btrim(p_reg_id), p_quiz_id, v_score, v_total);
  return jsonb_build_object('ok', true, 'score', v_score, 'total', v_total, 'feedback', v_fb);
end;
$$;

-- ---------------------------------------------------------------------
-- tim_my_quiz_scores(p_reg_id, p_code) — best score per quiz, own
-- rows only.
-- ---------------------------------------------------------------------
create or replace function public.tim_my_quiz_scores(p_reg_id text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_items jsonb;
begin
  if not public.tim_fix12_student_proof(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select coalesce(jsonb_agg(row_json order by quiz_id), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object('quiz_id', a.quiz_id, 'best', max(a.score), 'total', max(a.total), 'attempts', count(*)) as row_json,
             a.quiz_id as quiz_id
        from public.tim_quiz_attempts a
       where a.reg_id = btrim(p_reg_id)
       group by a.quiz_id
    ) s;
  return v_items;
end;
$$;

-- ---------------------------------------------------------------------
-- tim_delete_quiz(p_code, p_quiz_id) — Admin / Super Admin, or the
-- owning doctor (private code + created_by = his name). Attempts go
-- with the quiz (ON DELETE CASCADE).
-- ---------------------------------------------------------------------
create or replace function public.tim_delete_quiz(p_code text, p_quiz_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_doc text;
  v_owner text;
begin
  if p_code is null or btrim(p_code) = '' then return jsonb_build_object('ok', false, 'error', 'code_required'); end if;
  select q.created_by into v_owner from public.tim_quizzes q where q.id = p_quiz_id limit 1;
  if v_owner is null then return jsonb_build_object('ok', false, 'error', 'quiz_not_found'); end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role in ('Super Admin', 'Admin') then
    delete from public.tim_quizzes where id = p_quiz_id;
    return jsonb_build_object('ok', true);
  end if;
  select a.name into v_doc from public.tim_doctor_accounts a
   where a.code_hash = public.tim_hash_code(btrim(p_code)) and a.active is distinct from false limit 1;
  if v_doc is not null and btrim(v_doc) = btrim(v_owner) then
    delete from public.tim_quizzes where id = p_quiz_id;
    return jsonb_build_object('ok', true);
  end if;
  return jsonb_build_object('ok', false, 'error', 'forbidden');
end;
$$;

-- ---------------------------------------------------------------------
-- tim_list_created_quizzes(p_code) — quizzes I published, for the
-- create card + delete. Admin / Super Admin see all; a doctor (his
-- §67 private code) sees only his own. No questions, no answers.
-- ---------------------------------------------------------------------
create or replace function public.tim_list_created_quizzes(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_doc text;
  v_items jsonb;
begin
  if p_code is null or btrim(p_code) = '' then return jsonb_build_object('ok', false, 'error', 'code_required'); end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role in ('Super Admin', 'Admin') then
    select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      into v_items
      from (
        select jsonb_build_object('id', q.id, 'title', q.title, 'subject', q.subject, 'scope_kind', q.scope_kind, 'scope_value', q.scope_value, 'created_by', q.created_by, 'created_at', q.created_at) as row_json,
               q.created_at as created_at
          from public.tim_quizzes q
         order by q.created_at desc
         limit 200
      ) s;
    return v_items;
  end if;
  select a.name into v_doc from public.tim_doctor_accounts a
   where a.code_hash = public.tim_hash_code(btrim(p_code)) and a.active is distinct from false limit 1;
  if v_doc is null then return jsonb_build_object('ok', false, 'error', 'forbidden'); end if;
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object('id', q.id, 'title', q.title, 'subject', q.subject, 'scope_kind', q.scope_kind, 'scope_value', q.scope_value, 'created_by', q.created_by, 'created_at', q.created_at) as row_json,
             q.created_at as created_at
        from public.tim_quizzes q
       where btrim(q.created_by) = btrim(v_doc)
       order by q.created_at desc
       limit 200
    ) s;
  return v_items;
end;
$$;

-- ---------------------------------------------------------------------
-- tim_list_my_contacts(p_reg_id, p_code) — who THIS student may
-- message: doctors assigned to his own prac group / theo letter
-- (name + subject + type), plus the batch Rep. No proof → error.
-- ---------------------------------------------------------------------
create or replace function public.tim_list_my_contacts(p_reg_id text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_scope record;
  v_items jsonb;
begin
  if not public.tim_fix12_student_proof(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select s.prac, s.theo into v_scope from public.tim_fix12_student_scope(p_reg_id) s limit 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'student_not_found'); end if;
  select coalesce(jsonb_agg(row_json order by kind, name), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object('kind', 'doctor', 'name', d.name, 'subject', coalesce(d.subject, ''), 'doctor_type', coalesce(d.doctor_type, '')) as row_json,
             'doctor' as kind, d.name as name
        from (
          select distinct on (btrim(g.name)) g.name, g.subject, g.doctor_type
            from public.tim_google_users g
           where g.role = 'Doctor' and g.active is distinct from false
             and public.tim_fix12_doctor_may_reach(btrim(g.name), v_scope.prac, v_scope.theo, null)
           order by btrim(g.name)
        ) d
      union all
      select jsonb_build_object('kind', 'rep', 'name', 'المندوب', 'subject', '', 'doctor_type', '') as row_json,
             'rep' as kind, 'المندوب' as name
    ) s;
  return v_items;
end;
$$;

-- ---------------------------------------------------------------------
-- tim_send_message(...) — send one scoped message.
--  * student sender (p_sender_kind='student', p_sender_ref=reg_id):
--    proof via personal code. Recipient 'rep' always allowed;
--    recipient 'doctor' only when tim_fix12_doctor_may_reach says
--    that doctor teaches p_subject to this student's group.
--  * doctor sender (p_sender_ref=doctor name): ONLY with his §67
--    private code, and ONLY to a student in his own scope.
--  * rep sender (p_sender_ref='rep'): ONLY with an Admin /
--    Super Admin code, to any existing student (the Rep serves
--    the whole batch).
-- No student-to-student path exists. Body capped at 2000 chars.
-- ---------------------------------------------------------------------
create or replace function public.tim_send_message(
  p_sender_kind text, p_sender_ref text, p_code text,
  p_recipient_kind text, p_recipient_ref text,
  p_subject text, p_body text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_doc text;
  v_scope record;
  v_sname text;
  v_id uuid;
begin
  if p_sender_kind is null or p_sender_kind not in ('student', 'doctor', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'sender_required');
  end if;
  if p_recipient_kind is null or p_recipient_kind not in ('student', 'doctor', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'recipient_required');
  end if;
  if p_sender_ref is null or btrim(p_sender_ref) = '' then return jsonb_build_object('ok', false, 'error', 'sender_required'); end if;
  if p_recipient_ref is null or btrim(p_recipient_ref) = '' then return jsonb_build_object('ok', false, 'error', 'recipient_required'); end if;
  if p_sender_kind = 'student' and p_recipient_kind = 'student' then return jsonb_build_object('ok', false, 'error', 'student_to_student_forbidden'); end if;
  if p_sender_kind = 'doctor' and p_recipient_kind = 'doctor' then return jsonb_build_object('ok', false, 'error', 'doctor_to_doctor_forbidden'); end if;
  if p_body is null or btrim(p_body) = '' or length(btrim(p_body)) > 2000 then return jsonb_build_object('ok', false, 'error', 'body_required'); end if;
  if p_subject is not null and length(p_subject) > 120 then return jsonb_build_object('ok', false, 'error', 'subject_too_long'); end if;

  if p_sender_kind = 'student' then
    if not public.tim_fix12_student_proof(btrim(p_sender_ref), p_code) then
      return jsonb_build_object('ok', false, 'error', 'auth_required');
    end if;
    select s.prac, s.theo into v_scope from public.tim_fix12_student_scope(btrim(p_sender_ref)) s limit 1;
    if not found then return jsonb_build_object('ok', false, 'error', 'student_not_found'); end if;
    select s.name into v_sname from public.tim_students s where s.reg_id = btrim(p_sender_ref) limit 1;
    if p_recipient_kind = 'doctor' then
      if p_subject is null or btrim(p_subject) = '' then return jsonb_build_object('ok', false, 'error', 'subject_required'); end if;
      if not public.tim_fix12_doctor_may_reach(btrim(p_recipient_ref), v_scope.prac, v_scope.theo, btrim(p_subject)) then
        return jsonb_build_object('ok', false, 'error', 'recipient_not_in_scope');
      end if;
    elsif p_recipient_kind = 'rep' then
      if btrim(p_recipient_ref) <> 'rep' then return jsonb_build_object('ok', false, 'error', 'recipient_required'); end if;
    else
      return jsonb_build_object('ok', false, 'error', 'recipient_required');
    end if;
  elsif p_sender_kind = 'doctor' then
    if p_code is null or btrim(p_code) = '' then return jsonb_build_object('ok', false, 'error', 'code_required'); end if;
    select a.name into v_doc from public.tim_doctor_accounts a
     where a.code_hash = public.tim_hash_code(btrim(p_code)) and a.active is distinct from false limit 1;
    if v_doc is null or btrim(v_doc) <> btrim(p_sender_ref) then
      return jsonb_build_object('ok', false, 'error', 'doctor_private_code_required');
    end if;
    if p_recipient_kind <> 'student' then return jsonb_build_object('ok', false, 'error', 'recipient_required'); end if;
    select s.prac, s.theo into v_scope from public.tim_fix12_student_scope(btrim(p_recipient_ref)) s limit 1;
    if not found then return jsonb_build_object('ok', false, 'error', 'student_not_found'); end if;
    if not public.tim_fix12_doctor_may_reach(btrim(p_sender_ref), v_scope.prac, v_scope.theo, btrim(coalesce(p_subject, ''))) then
      return jsonb_build_object('ok', false, 'error', 'recipient_not_in_scope');
    end if;
    v_sname := btrim(p_sender_ref);
  else -- rep sender
    if p_code is null or btrim(p_code) = '' then return jsonb_build_object('ok', false, 'error', 'code_required'); end if;
    v_role := public.tim_validate_code(btrim(p_code));
    if v_role not in ('Super Admin', 'Admin') then return jsonb_build_object('ok', false, 'error', 'forbidden'); end if;
    if p_recipient_kind <> 'student' then return jsonb_build_object('ok', false, 'error', 'recipient_required'); end if;
    if not exists (select 1 from public.tim_students s where s.reg_id = btrim(p_recipient_ref)) then
      return jsonb_build_object('ok', false, 'error', 'student_not_found');
    end if;
    v_sname := 'المندوب';
  end if;

  insert into public.tim_messages (sender_kind, sender_ref, sender_name, recipient_kind, recipient_ref, subject, body)
  values (p_sender_kind, btrim(p_sender_ref), coalesce(v_sname, btrim(p_sender_ref)), p_recipient_kind, btrim(p_recipient_ref), coalesce(btrim(p_subject), ''), btrim(p_body))
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end;
$$;

-- ---------------------------------------------------------------------
-- tim_list_my_messages(p_kind, p_ref, p_code, p_reg_id) — the
-- caller's own threads ONLY:
--  * student: proof; sent by him + addressed to his reg_id.
--  * doctor: §67 private-code proof for his name; sent by him +
--    addressed to his name. (The shared Doctor code reads nothing.)
--  * rep: Admin / Super Admin code; rep-addressed + rep-sent only.
--    Admin does NOT get doctor↔student private threads.
-- Rows addressed to the caller are marked read on list.
-- ---------------------------------------------------------------------
create or replace function public.tim_list_my_messages(p_kind text, p_ref text, p_code text, p_reg_id text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_doc text;
  v_items jsonb;
begin
  if p_kind = 'student' then
    if p_reg_id is null or btrim(p_reg_id) = '' then p_reg_id := p_ref; end if;
    if not public.tim_fix12_student_proof(btrim(p_reg_id), p_code) then
      return jsonb_build_object('ok', false, 'error', 'auth_required');
    end if;
    update public.tim_messages set read_at = now()
     where recipient_kind = 'student' and recipient_ref = btrim(p_reg_id) and read_at is null;
    select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      into v_items
      from (
        select jsonb_build_object(
                 'id', m.id, 'sender_kind', m.sender_kind, 'sender_ref', m.sender_ref, 'sender_name', m.sender_name,
                 'recipient_kind', m.recipient_kind, 'recipient_ref', m.recipient_ref,
                 'subject', m.subject, 'body', m.body, 'read_at', m.read_at, 'created_at', m.created_at
               ) as row_json, m.created_at as created_at
          from public.tim_messages m
         where (m.sender_kind = 'student' and m.sender_ref = btrim(p_reg_id))
            or (m.recipient_kind = 'student' and m.recipient_ref = btrim(p_reg_id))
         order by m.created_at desc
         limit 200
      ) s;
    return v_items;
  elsif p_kind = 'doctor' then
    if p_code is null or btrim(p_code) = '' then return jsonb_build_object('ok', false, 'error', 'code_required'); end if;
    select a.name into v_doc from public.tim_doctor_accounts a
     where a.code_hash = public.tim_hash_code(btrim(p_code)) and a.active is distinct from false limit 1;
    if v_doc is null or btrim(v_doc) <> btrim(p_ref) then
      return jsonb_build_object('ok', false, 'error', 'doctor_private_code_required');
    end if;
    update public.tim_messages set read_at = now()
     where recipient_kind = 'doctor' and recipient_ref = btrim(p_ref) and read_at is null;
    select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      into v_items
      from (
        select jsonb_build_object(
                 'id', m.id, 'sender_kind', m.sender_kind, 'sender_ref', m.sender_ref, 'sender_name', m.sender_name,
                 'recipient_kind', m.recipient_kind, 'recipient_ref', m.recipient_ref,
                 'subject', m.subject, 'body', m.body, 'read_at', m.read_at, 'created_at', m.created_at
               ) as row_json, m.created_at as created_at
          from public.tim_messages m
         where (m.sender_kind = 'doctor' and m.sender_ref = btrim(p_ref))
            or (m.recipient_kind = 'doctor' and m.recipient_ref = btrim(p_ref))
         order by m.created_at desc
         limit 200
      ) s;
    return v_items;
  elsif p_kind = 'rep' then
    if p_code is null or btrim(p_code) = '' then return jsonb_build_object('ok', false, 'error', 'code_required'); end if;
    v_role := public.tim_validate_code(btrim(p_code));
    if v_role not in ('Super Admin', 'Admin') then return jsonb_build_object('ok', false, 'error', 'forbidden'); end if;
    update public.tim_messages set read_at = now()
     where recipient_kind = 'rep' and read_at is null;
    select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      into v_items
      from (
        select jsonb_build_object(
                 'id', m.id, 'sender_kind', m.sender_kind, 'sender_ref', m.sender_ref, 'sender_name', m.sender_name,
                 'recipient_kind', m.recipient_kind, 'recipient_ref', m.recipient_ref,
                 'subject', m.subject, 'body', m.body, 'read_at', m.read_at, 'created_at', m.created_at
               ) as row_json, m.created_at as created_at
          from public.tim_messages m
         where m.recipient_kind = 'rep' or m.sender_kind = 'rep'
         order by m.created_at desc
         limit 200
      ) s;
    return v_items;
  end if;
  return jsonb_build_object('ok', false, 'error', 'kind_required');
end;
$$;

-- ---------------------------------------------------------------------
-- tim_admin_results_summary(p_code) — Admin / Super Admin ONLY.
-- AGGREGATES ONLY: per exam+subject, n / scored / avg / min / max.
-- No reg_id, no name, no individual row ever leaves the server.
-- ---------------------------------------------------------------------
create or replace function public.tim_admin_results_summary(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_items jsonb;
begin
  if p_code is null or btrim(p_code) = '' then return jsonb_build_object('ok', false, 'error', 'code_required'); end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role not in ('Super Admin', 'Admin') then return jsonb_build_object('ok', false, 'error', 'forbidden'); end if;
  select coalesce(jsonb_agg(row_json order by exam_name, subject), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'exam_name', r.exam_name, 'subject', r.subject,
               'n', count(*), 'n_scored', count(r.score),
               'avg_score', round(avg(r.score), 2),
               'min_score', min(r.score), 'max_score', max(r.score)
             ) as row_json,
             r.exam_name as exam_name, r.subject as subject
        from public.tim_student_results r
       group by r.exam_name, r.subject
    ) s;
  return v_items;
end;
$$;

-- ---------------------------------------------------------------------
-- Grants (RPC-only access; tables stay policy-less under RLS).
-- ---------------------------------------------------------------------
grant execute on function public.tim_fix12_student_proof(text, text) to anon, authenticated;
grant execute on function public.tim_fix12_student_scope(text) to anon, authenticated;
grant execute on function public.tim_fix12_doctor_may_reach(text, text, text, text) to anon, authenticated;
grant execute on function public.tim_fix12_quiz_error(jsonb) to anon, authenticated;
grant execute on function public.tim_publish_quiz(text, jsonb) to anon, authenticated;
grant execute on function public.tim_list_quizzes(text, text) to anon, authenticated;
grant execute on function public.tim_submit_quiz(text, text, uuid, jsonb) to anon, authenticated;
grant execute on function public.tim_my_quiz_scores(text, text) to anon, authenticated;
grant execute on function public.tim_delete_quiz(text, uuid) to anon, authenticated;
grant execute on function public.tim_list_created_quizzes(text) to anon, authenticated;
grant execute on function public.tim_list_my_contacts(text, text) to anon, authenticated;
grant execute on function public.tim_send_message(text, text, text, text, text, text, text) to anon, authenticated;
grant execute on function public.tim_list_my_messages(text, text, text, text) to anon, authenticated;
grant execute on function public.tim_admin_results_summary(text) to anon, authenticated;
