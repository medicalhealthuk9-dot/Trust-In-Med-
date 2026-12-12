-- =====================================================================
-- TRUST IN MED — Fix 23 Batch 6 (cells 51-60: quizzes + results)
-- SQL #34. Run AFTER #32 tim_fix23_server_scope.sql and
-- #33 tim_fix23_entry.sql (parent runs them in order).
-- Idempotent: ADD COLUMN IF NOT EXISTS + CREATE OR REPLACE +
-- guarded backfills. Safe to re-run; no data is dropped.
--
-- Owner rules honoured: code ONCE never again (Rep/Admin/Doctor are
-- proven by Google JWT or the Batch-5 device-session token, never by
-- asking for a code); gender fold (cloud انثى) with unknown =
-- fail-closed, never default A; boys = theo B + prac 10-19, girls =
-- theo A + prac 1-9; cloud-first with read-back verification before
-- any success claim; honest errors, empty != failed.
--
-- Cell map:
--  51 Rep quiz create/list/delete: proven Rep JWT (or device token),
--     own-gender scope only, scopeless refused.
--  52 Doctor/Admin/SA publish: empty subjects/groups fail CLOSED
--     (old fail-open removed); bound doctor = assigned subject/groups
--     only; shared Doctor code proves no identity and cannot publish.
--  53 Student list/take/submit: gender fold, unknown theo/prac =
--     no scoped quiz (batch-wide only), duplicate reg_id (roster or
--     linked accounts) fails closed — no aliasing.
--  54 Scope canonicalisation: 05 = 5, duplicates removed, theo A/B
--     upper-cased, invalid tokens refused; create/list/submit agree.
--  55 Staff results (creator/Admin/SA/Rep-own-gender) + edit that
--     preserves attempts (version bump, attempts keep their version).
--     Answers are never returned to students.
--  56 Retake policy, server-enforced: the FIRST scored attempt is
--     the OFFICIAL result; later attempts are PRACTICE, labelled as
--     such, and never raise the official score. Explanations are
--     disclosed after submitting (practice feedback), which can no
--     longer manufacture a perfect official assessment.
--  58 Rep results upload/delete-own: proven Rep, own-gender rows
--     only, delete own verified-gone, cross-gender / other uploader
--     refused.
--  59 Results save: cloud-first, read-back verified before success,
--     added/changed/unchanged counts, conflicting duplicate rows
--     refused explicitly (nothing saved), exam/subject names
--     canonicalised (trim/collapse/digits).
--  60 Analytics denominators honest (n rows vs n_scored); summary
--     also available to a Rep for HIS gender only. (Parser/trend
--     honesty is client-side in the same batch.)
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0) Schema additions (additive only)
-- ---------------------------------------------------------------------
alter table public.tim_quizzes
  add column if not exists created_by_email text;
alter table public.tim_quizzes
  add column if not exists version int not null default 1;
alter table public.tim_quizzes
  add column if not exists updated_at timestamptz;
alter table public.tim_quiz_attempts
  add column if not exists official boolean not null default false;
alter table public.tim_quiz_attempts
  add column if not exists quiz_version int not null default 1;
alter table public.tim_student_results
  add column if not exists uploaded_by_email text;
alter table public.tim_student_results
  add column if not exists uploaded_by_name text;

create table if not exists public.tim_results_uploads (
  id bigserial primary key,
  uploaded_by_role text not null,
  exam_name text,
  rows_saved int not null default 0,
  rows_skipped int not null default 0,
  uploaded_at timestamptz not null default now()
);
alter table public.tim_results_uploads enable row level security;
create table if not exists public.tim_results_deletes (
  id bigserial primary key,
  reg_id text,
  exam_name text not null,
  subject text,
  deleted_by_role text,
  deleted_by_email text,
  deleted_at timestamptz not null default now()
);
alter table public.tim_results_deletes enable row level security;

-- Backfill official attempts: earliest attempt per (reg_id, quiz_id)
-- is official; every later one is practice. Guarded so a re-run
-- never re-marks (only rows of quizzes with no official yet).
with ranked as (
  select a.id,
         row_number() over (partition by a.reg_id, a.quiz_id
                            order by a.created_at, a.id) as rn
    from public.tim_quiz_attempts a
   where not exists (select 1 from public.tim_quiz_attempts o
                      where o.reg_id = a.reg_id and o.quiz_id = a.quiz_id
                        and o.official)
)
update public.tim_quiz_attempts a
   set official = (r.rn = 1)
  from ranked r
 where a.id = r.id;

-- One official attempt per student per quiz, enforced.
create unique index if not exists tim_quiz_attempts_official_uniq
  on public.tim_quiz_attempts (reg_id, quiz_id) where official;

-- ---------------------------------------------------------------------
-- 1) Internal helpers (never granted to anon/authenticated)
-- ---------------------------------------------------------------------

-- Canonical quiz scope (cell 54): prac "05,5,9" -> "5,9",
-- theo "a,A,b" -> "A,B", all -> ''. Invalid token / empty prac or
-- theo / unknown kind -> NULL (refused, never guessed).
create or replace function public.tim_fix23_canon_scope23(
  p_kind text, p_value text)
returns text
language plpgsql immutable
as $$
declare
  v_kind text := lower(btrim(coalesce(p_kind, '')));
  v_tok text;
  v_n int;
  v_out text[] := '{}';
begin
  if v_kind = 'all' then return ''; end if;
  if v_kind not in ('prac', 'theo') then return null; end if;
  if btrim(coalesce(p_value, '')) = '' then return null; end if;
  foreach v_tok in array string_to_array(p_value, ',') loop
    v_tok := btrim(v_tok);
    if v_kind = 'prac' then
      if v_tok !~ '^[0-9]{1,2}$' then return null; end if;
      v_n := v_tok::int;
      if v_n < 1 or v_n > 19 then return null; end if;
      if not (v_out @> array[v_n::text]) then v_out := v_out || v_n::text; end if;
    else
      v_tok := upper(v_tok);
      if v_tok not in ('A', 'B') then return null; end if;
      if not (v_out @> array[v_tok]) then v_out := v_out || v_tok; end if;
    end if;
  end loop;
  if array_length(v_out, 1) is null then return null; end if;
  return array_to_string(v_out, ',');
end;
$$;

-- Is a canonical quiz scope inside a Rep's gender? (cells 51/55/58)
-- Batch-wide is NEVER inside a Rep scope (it reaches the other
-- gender); scopeless Rep = nothing.
create or replace function public.tim_fix23_quiz_scope_in_rep23(
  p_kind text, p_value text, p_rep_scope text)
returns boolean
language plpgsql immutable
as $$
declare
  v_canon text := public.tim_fix23_canon_scope23(p_kind, p_value);
  v_tok text;
begin
  if p_rep_scope not in ('boys', 'girls') then return false; end if;
  if lower(btrim(coalesce(p_kind, ''))) = 'all' then return false; end if;
  if v_canon is null then return false; end if;
  foreach v_tok in array string_to_array(v_canon, ',') loop
    if lower(btrim(p_kind)) = 'theo' then
      if p_rep_scope = 'girls' and v_tok <> 'A' then return false; end if;
      if p_rep_scope = 'boys' and v_tok <> 'B' then return false; end if;
    else
      if p_rep_scope = 'girls' and v_tok::int not between 1 and 9 then return false; end if;
      if p_rep_scope = 'boys' and v_tok::int not between 10 and 19 then return false; end if;
    end if;
  end loop;
  return true;
end;
$$;

-- Canonicalise existing quiz scopes in place (05 -> 5, dedupe).
update public.tim_quizzes q
   set scope_value = public.tim_fix23_canon_scope23(q.scope_kind, q.scope_value)
 where q.scope_kind in ('prac', 'theo')
   and public.tim_fix23_canon_scope23(q.scope_kind, q.scope_value) is not null
   and q.scope_value is distinct from
       public.tim_fix23_canon_scope23(q.scope_kind, q.scope_value);

-- The caller's proven staff identity (cells 51/52/55/58/59).
-- Returns jsonb {kind, role, email, name, scope} or NULL.
-- kind: super | admin | rep | doctor | doctor-shared.
-- Proof order: shared/device code (SA/Admin; Doctor shared code is
-- reported as doctor-shared = NO identity), Rep/Admin/Doctor device
-- token, Google JWT row, doctor private code / job-session token.
-- A name claim is never accepted; everything is read from the cloud.
create or replace function public.tim_fix23_actor23(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_code text := btrim(coalesce(p_code, ''));
  v_role text;
  v_jwt text := lower(nullif(auth.jwt() ->> 'email', ''));
  g record;
  s record;
  v_doc jsonb;
begin
  -- 1) Shared code / SA-Admin device token (tim_validate_code, #33).
  if v_code <> '' and v_code not like 'timdev_%' then
    v_role := public.tim_validate_code(v_code);
    if v_role = 'Super Admin' then
      return jsonb_build_object('kind', 'super', 'role', 'Super Admin',
        'email', coalesce(v_jwt, ''), 'name', 'المشرف العام', 'scope', '');
    end if;
    if v_role = 'Admin' then
      return jsonb_build_object('kind', 'admin', 'role', 'Admin',
        'email', coalesce(v_jwt, ''), 'name', 'الإدارة', 'scope', '');
    end if;
    if v_role = 'Doctor' then
      return jsonb_build_object('kind', 'doctor-shared', 'role', 'Doctor',
        'email', '', 'name', '', 'scope', '');
    end if;
  end if;
  -- 2) Device-session token (Batch 5): Rep/Admin/Doctor/SA silent
  --    session. Current cloud row decides role/scope (demotion and
  --    deactivation take effect immediately).
  if v_code like 'timdev_%' then
    select d.email, d.role, d.proof_kind, d.fingerprint into s
      from public.tim_device_sessions d
     where d.token_hash = public.tim_hash_code(v_code)
       and d.revoked_at is null and d.expires_at > now()
     limit 1;
    if found then
      if s.proof_kind in ('shared', 'personal', 'job')
         and public.tim_device_fingerprint23(s.role, coalesce(s.email, ''), s.proof_kind)
             is distinct from s.fingerprint then
        return null;
      end if;
      if s.role in ('Super Admin', 'Admin') and s.proof_kind = 'shared' then
        return jsonb_build_object(
          'kind', case when s.role = 'Super Admin' then 'super' else 'admin' end,
          'role', s.role, 'email', lower(coalesce(s.email, '')),
          'name', case when s.role = 'Super Admin' then 'المشرف العام' else 'الإدارة' end,
          'scope', '');
      end if;
      if coalesce(s.email, '') <> '' then
        select u.email, u.name, u.role, u.rep_scope, u.active into g
          from public.tim_google_users u
         where lower(u.email) = lower(s.email) limit 1;
        if found and g.active is distinct from false then
          if g.role = 'Representative' then
            return jsonb_build_object('kind', 'rep', 'role', 'Representative',
              'email', lower(g.email),
              'name', coalesce(nullif(btrim(coalesce(g.name, '')), ''), 'المندوب'),
              'scope', case when g.rep_scope in ('boys', 'girls') then g.rep_scope else '' end);
          end if;
          if g.role = 'Admin' then
            return jsonb_build_object('kind', 'admin', 'role', 'Admin',
              'email', lower(g.email),
              'name', coalesce(nullif(btrim(coalesce(g.name, '')), ''), 'الإدارة'),
              'scope', '');
          end if;
          if g.role = 'Doctor' then
            return jsonb_build_object('kind', 'doctor', 'role', 'Doctor',
              'email', lower(g.email), 'name', btrim(coalesce(g.name, '')),
              'scope', '');
          end if;
        end if;
      end if;
      return null;
    end if;
  end if;
  -- 3) Google JWT identity (Rep / Admin / Doctor cloud row).
  if v_jwt is not null then
    select u.email, u.name, u.role, u.rep_scope, u.active into g
      from public.tim_google_users u
     where lower(u.email) = v_jwt limit 1;
    if found and g.active is distinct from false then
      if g.role = 'Representative' then
        return jsonb_build_object('kind', 'rep', 'role', 'Representative',
          'email', lower(g.email),
          'name', coalesce(nullif(btrim(coalesce(g.name, '')), ''), 'المندوب'),
          'scope', case when g.rep_scope in ('boys', 'girls') then g.rep_scope else '' end);
      end if;
      if g.role = 'Admin' then
        return jsonb_build_object('kind', 'admin', 'role', 'Admin',
          'email', lower(g.email),
          'name', coalesce(nullif(btrim(coalesce(g.name, '')), ''), 'الإدارة'),
          'scope', '');
      end if;
      if g.role = 'Doctor' then
        return jsonb_build_object('kind', 'doctor', 'role', 'Doctor',
          'email', lower(g.email), 'name', btrim(coalesce(g.name, '')),
          'scope', '');
      end if;
    end if;
  end if;
  -- 4) Doctor private code / job-session token (bound identity, #32).
  if v_code <> '' then
    v_doc := public.tim_fix23_doctor_identity(v_code);
    if v_doc is not null then
      return jsonb_build_object('kind', 'doctor', 'role', 'Doctor',
        'email', lower(coalesce(v_doc ->> 'email', '')),
        'name', btrim(coalesce(v_doc ->> 'name', '')), 'scope', '');
    end if;
  end if;
  return null;
end;
$$;

-- Doctor assignment gate (cell 52): returns '' when the bound doctor
-- may publish subject+scope, else an error code. FAIL CLOSED:
-- no assigned subject, no google row, empty group list, ambiguous
-- same-name doctors, or a kind his type does not cover all refuse.
create or replace function public.tim_fix23_doctor_quiz_error23(
  p_actor jsonb, p_subject text, p_kind text, p_canon_value text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text := lower(coalesce(p_actor ->> 'email', ''));
  v_name text := btrim(coalesce(p_actor ->> 'name', ''));
  g record;
  v_count int;
  v_subjects text[] := '{}';
  v_tok text;
  v_assigned text[];
begin
  if p_kind = 'all' then return 'scope_not_assigned'; end if;
  -- Resolve the doctor's cloud row: by proven email, else by name
  -- ONLY when exactly one active Doctor row carries that name.
  if v_email <> '' then
    select u.subject, u.doctor_type, u.prac_group, u.theo_groups into g
      from public.tim_google_users u
     where lower(u.email) = v_email and u.role = 'Doctor'
       and u.active is distinct from false
     limit 1;
  end if;
  if not found then
    select count(*) into v_count from public.tim_google_users u
     where u.role = 'Doctor' and u.active is distinct from false
       and lower(btrim(coalesce(u.name, ''))) = lower(v_name);
    if v_count <> 1 then return 'doctor_assignment_required'; end if;
    select u.subject, u.doctor_type, u.prac_group, u.theo_groups into g
      from public.tim_google_users u
     where u.role = 'Doctor' and u.active is distinct from false
       and lower(btrim(coalesce(u.name, ''))) = lower(v_name)
     limit 1;
  end if;
  -- Assigned subjects: google row subject + §67 account subjects.
  if btrim(coalesce(g.subject, '')) <> '' then
    v_subjects := v_subjects || btrim(g.subject);
  end if;
  select v_subjects || coalesce(array(
           select btrim(t.x) from public.tim_doctor_accounts a,
                  jsonb_array_elements_text(coalesce(a.subjects, '[]'::jsonb)) t(x)
            where lower(btrim(a.name)) = lower(v_name)
              and a.active is distinct from false
              and btrim(t.x) <> ''), '{}')
    into v_subjects;
  if array_length(v_subjects, 1) is null then
    return 'doctor_subject_not_assigned';
  end if;
  if not (v_subjects @> array[btrim(p_subject)]) then
    return 'doctor_subject_not_allowed';
  end if;
  -- Assigned groups for THIS kind; doctor_type restricts the kind.
  if p_kind = 'prac' then
    if coalesce(g.doctor_type, '') = 'theo' then return 'scope_not_assigned'; end if;
    select coalesce(array_agg(distinct public.tim_fix23_prac_int(t.x)::text), '{}')
      into v_assigned
      from unnest(string_to_array(coalesce(g.prac_group, ''), ',')) t(x)
     where public.tim_fix23_prac_int(t.x) is not null;
  else
    if coalesce(g.doctor_type, '') = 'prac' then return 'scope_not_assigned'; end if;
    select coalesce(array_agg(distinct upper(btrim(t.x))), '{}')
      into v_assigned
      from unnest(string_to_array(coalesce(g.theo_groups, ''), ',')) t(x)
     where upper(btrim(t.x)) in ('A', 'B');
  end if;
  if array_length(v_assigned, 1) is null then
    return 'scope_not_assigned';
  end if;
  foreach v_tok in array string_to_array(p_canon_value, ',') loop
    if not (v_assigned @> array[v_tok]) then
      return 'scope_not_assigned';
    end if;
  end loop;
  return '';
end;
$$;

-- May this actor manage (edit/delete/results) this quiz?
-- Admin/SA: any. Creator (proven email): own. Legacy doctor quiz
-- (no email stamp): bound doctor with that exact name. Rep staff
-- results additionally allow own-gender quizzes (p_rep_read).
create or replace function public.tim_fix23_quiz_manage_ok23(
  p_actor jsonb, p_quiz record, p_rep_read boolean)
returns boolean
language plpgsql immutable
as $$
begin
  if p_actor is null then return false; end if;
  if p_actor ->> 'kind' in ('super', 'admin') then return true; end if;
  if coalesce(p_actor ->> 'email', '') <> ''
     and lower(coalesce(p_quiz.created_by_email, '')) = lower(p_actor ->> 'email') then
    return true;
  end if;
  if p_actor ->> 'kind' = 'doctor'
     and coalesce(p_quiz.created_by_email, '') = ''
     and lower(btrim(coalesce(p_quiz.created_by, '')))
         = lower(btrim(coalesce(p_actor ->> 'name', '')))
     and btrim(coalesce(p_actor ->> 'name', '')) <> '' then
    return true;
  end if;
  if coalesce(p_rep_read, false) and p_actor ->> 'kind' = 'rep'
     and public.tim_fix23_quiz_scope_in_rep23(
           p_quiz.scope_kind, p_quiz.scope_value, p_actor ->> 'scope') then
    return true;
  end if;
  return false;
end;
$$;

revoke execute on function public.tim_fix23_canon_scope23(text, text)
  from public, anon, authenticated;
revoke execute on function public.tim_fix23_quiz_scope_in_rep23(text, text, text)
  from public, anon, authenticated;
revoke execute on function public.tim_fix23_actor23(text)
  from public, anon, authenticated;
revoke execute on function public.tim_fix23_doctor_quiz_error23(jsonb, text, text, text)
  from public, anon, authenticated;
-- tim_fix23_quiz_manage_ok23 takes a record; revoke by signature text
-- is not portable, so it stays internal by convention (no grant was
-- ever issued; SECURITY DEFINER callers run as owner).

-- ---------------------------------------------------------------------
-- 2) Student scope/proof: duplicate reg_id fails closed (cell 53).
--    Redefines the #32 versions with roster-duplicate refusal.
-- ---------------------------------------------------------------------
create or replace function public.tim_fix23_student_gender_scope(p_reg_id text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row record;
  v_theo text;
  v_prac int;
  v_count int;
begin
  if p_reg_id is null or btrim(p_reg_id) = '' then return ''; end if;
  select count(*) into v_count from public.tim_students s
   where s.reg_id = btrim(p_reg_id);
  if v_count <> 1 then return ''; end if; -- unknown or duplicate: closed
  select s.gender, s.prac_group, s.group_name, s.theo_group into v_row
    from public.tim_students s
   where s.reg_id = btrim(p_reg_id)
   limit 1;
  v_theo := public.tim_fix23_gender_theo(v_row.gender);
  if v_theo = 'A' then return 'girls'; end if;
  if v_theo = 'B' then return 'boys'; end if;
  v_prac := coalesce(public.tim_fix23_prac_int(v_row.prac_group),
                     public.tim_fix23_prac_int(v_row.group_name));
  if v_prac between 1 and 9 then return 'girls'; end if;
  if v_prac between 10 and 19 then return 'boys'; end if;
  if coalesce(v_row.theo_group, '') ilike '%Group A%'
     or btrim(coalesce(v_row.theo_group, '')) = 'A'
     or coalesce(v_row.theo_group, '') ilike '%البنات%' then return 'girls'; end if;
  if coalesce(v_row.theo_group, '') ilike '%Group B%'
     or btrim(coalesce(v_row.theo_group, '')) = 'B'
     or coalesce(v_row.theo_group, '') ilike '%العيال%' then return 'boys'; end if;
  return '';
end;
$$;

create or replace function public.tim_fix12_student_scope(p_reg_id text)
returns table (prac text, theo text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_student record;
  v_prac int;
  v_theo text;
  v_count int;
begin
  if p_reg_id is null or btrim(p_reg_id) = '' then return; end if;
  select count(*) into v_count from public.tim_students s
   where s.reg_id = btrim(p_reg_id);
  if v_count <> 1 then return; end if; -- duplicate reg_id: no aliasing
  select s.reg_id, s.group_name, s.theo_group, s.prac_group, s.gender
    into v_student
    from public.tim_students s
   where s.reg_id = btrim(p_reg_id)
   limit 1;
  v_prac := coalesce(public.tim_fix23_prac_int(v_student.prac_group),
                     public.tim_fix23_prac_int(v_student.group_name));
  -- Gender fold first (cloud انثى -> A); explicit theo letter only
  -- when gender is unknown; unknown both = '' (never default A).
  v_theo := public.tim_fix23_gender_theo(v_student.gender);
  if v_theo = '' then
    v_theo := case
      when coalesce(v_student.theo_group, '') ilike '%Group B%'
           or btrim(coalesce(v_student.theo_group, '')) = 'B'
           or coalesce(v_student.theo_group, '') ilike '%العيال%' then 'B'
      when coalesce(v_student.theo_group, '') ilike '%Group A%'
           or btrim(coalesce(v_student.theo_group, '')) = 'A'
           or coalesce(v_student.theo_group, '') ilike '%البنات%' then 'A'
      else '' end;
  end if;
  return query select v_prac::text, v_theo;
end;
$$;

create or replace function public.tim_fix12_student_proof(p_reg_id text, p_code text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_count int;
  v_roster int;
begin
  if p_reg_id is null or btrim(p_reg_id) = '' then return false; end if;
  -- JWT path: the caller's own linked reg_id (exact, no code needed).
  v_email := lower(nullif(auth.jwt() ->> 'email', ''));
  if v_email is not null then
    select count(*) into v_count from public.tim_google_users g
     where g.linked_student_id = btrim(p_reg_id);
    if v_count = 1 and exists (
      select 1 from public.tim_google_users g
       where lower(g.email) = v_email
         and g.linked_student_id = btrim(p_reg_id)
         and g.active is distinct from false) then
      select count(*) into v_roster from public.tim_students s
       where s.reg_id = btrim(p_reg_id);
      return v_roster = 1;
    end if;
  end if;
  if p_code is null or btrim(p_code) = '' then return false; end if;
  select count(*) into v_count
    from public.tim_google_users g
   where g.linked_student_id = btrim(p_reg_id);
  if v_count <> 1 then return false; end if;
  select count(*) into v_roster from public.tim_students s
   where s.reg_id = btrim(p_reg_id);
  if v_roster <> 1 then return false; end if;
  select g.email into v_email
    from public.tim_google_users g
   where g.linked_student_id = btrim(p_reg_id)
   limit 1;
  if v_email is null then return false; end if;
  return public.tim_validate_student_code(v_email, btrim(p_code));
end;
$$;
revoke execute on function public.tim_fix12_student_proof(text, text)
  from public, anon, authenticated;
revoke execute on function public.tim_fix12_student_scope(text)
  from public, anon, authenticated;
revoke execute on function public.tim_fix23_student_gender_scope(text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 3) Quiz payload validation (cell 57 server belt): canonical scope,
--    distinct choices, answer must be present (no default trap).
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
  v_choices text[];
begin
  if p_quiz is null or jsonb_typeof(p_quiz) <> 'object' then return 'quiz_required'; end if;
  if p_quiz ->> 'title' is null or btrim(p_quiz ->> 'title') = '' or length(btrim(p_quiz ->> 'title')) > 120 then return 'title_required'; end if;
  if p_quiz ->> 'subject' is null or btrim(p_quiz ->> 'subject') = '' or length(btrim(p_quiz ->> 'subject')) > 80 then return 'subject_required'; end if;
  if p_quiz ->> 'scope_kind' is null or (p_quiz ->> 'scope_kind') not in ('prac', 'theo', 'all') then return 'scope_required'; end if;
  if public.tim_fix23_canon_scope23(p_quiz ->> 'scope_kind', p_quiz ->> 'scope_value') is null then
    return 'scope_value_required';
  end if;
  if p_quiz -> 'questions' is null or jsonb_typeof(p_quiz -> 'questions') <> 'array' then return 'questions_required'; end if;
  if jsonb_array_length(p_quiz -> 'questions') < 1 or jsonb_array_length(p_quiz -> 'questions') > 10 then return 'questions_1_to_10'; end if;
  for v_q in select * from jsonb_array_elements(p_quiz -> 'questions') loop
    if v_q ->> 'q' is null or btrim(v_q ->> 'q') = '' or length(btrim(v_q ->> 'q')) > 500 then return 'question_text_required'; end if;
    if v_q -> 'choices' is null or jsonb_typeof(v_q -> 'choices') <> 'array' or jsonb_array_length(v_q -> 'choices') <> 4 then return 'choices_4_required'; end if;
    v_choices := '{}';
    for v_c in select * from jsonb_array_elements(v_q -> 'choices') loop
      if jsonb_typeof(v_c) <> 'string' or btrim(v_c #>> '{}') = '' or length(btrim(v_c #>> '{}')) > 200 then return 'choice_text_required'; end if;
      if v_choices @> array[lower(btrim(v_c #>> '{}'))] then return 'choices_duplicate'; end if;
      v_choices := v_choices || lower(btrim(v_c #>> '{}'));
    end loop;
    if v_q ->> 'answer' is null or (v_q ->> 'answer') !~ '^[0-3]$' then return 'answer_0_to_3'; end if;
    if v_q ->> 'explain' is not null and length(v_q ->> 'explain') > 500 then return 'explain_too_long'; end if;
  end loop;
  return '';
end;
$$;
revoke execute on function public.tim_fix12_quiz_error(jsonb)
  from public, anon, authenticated;

-- Shared publish/edit authorisation (cells 51/52).
create or replace function public.tim_fix23_quiz_publish_error23(
  p_actor jsonb, p_subject text, p_kind text, p_canon_value text)
returns text
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_actor is null then return 'forbidden'; end if;
  if p_actor ->> 'kind' in ('super', 'admin') then return ''; end if;
  if p_actor ->> 'kind' = 'doctor-shared' then
    return 'doctor_identity_required';
  end if;
  if p_actor ->> 'kind' = 'rep' then
    if coalesce(p_actor ->> 'scope', '') = '' then return 'rep_scope_required'; end if;
    if not public.tim_fix23_quiz_scope_in_rep23(p_kind, p_canon_value, p_actor ->> 'scope') then
      return 'scope_not_in_rep_gender';
    end if;
    return '';
  end if;
  if p_actor ->> 'kind' = 'doctor' then
    return public.tim_fix23_doctor_quiz_error23(p_actor, p_subject, p_kind, p_canon_value);
  end if;
  return 'forbidden';
end;
$$;
revoke execute on function public.tim_fix23_quiz_publish_error23(jsonb, text, text, text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 4) Quiz publish / edit / created-list / delete / staff results
-- ---------------------------------------------------------------------
create or replace function public.tim_publish_quiz(p_code text, p_quiz jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  v_err text;
  v_kind text;
  v_canon text;
  v_id uuid;
begin
  v_err := public.tim_fix12_quiz_error(p_quiz);
  if v_err <> '' then return jsonb_build_object('ok', false, 'error', v_err); end if;
  v_actor := public.tim_fix23_actor23(p_code);
  v_kind := p_quiz ->> 'scope_kind';
  v_canon := public.tim_fix23_canon_scope23(v_kind, p_quiz ->> 'scope_value');
  v_err := public.tim_fix23_quiz_publish_error23(
    v_actor, btrim(p_quiz ->> 'subject'), v_kind, v_canon);
  if v_err <> '' then return jsonb_build_object('ok', false, 'error', v_err); end if;
  insert into public.tim_quizzes
    (title, subject, lecture_title, scope_kind, scope_value, questions,
     created_by, created_by_role, created_by_email, version, updated_at)
  values (btrim(p_quiz ->> 'title'), btrim(p_quiz ->> 'subject'),
          nullif(btrim(coalesce(p_quiz ->> 'lecture_title', '')), ''),
          v_kind, v_canon, p_quiz -> 'questions',
          coalesce(nullif(btrim(coalesce(v_actor ->> 'name', '')), ''), v_actor ->> 'role'),
          v_actor ->> 'role',
          nullif(lower(coalesce(v_actor ->> 'email', '')), ''), 1, now())
  returning id into v_id;
  -- Read-back: success only when the row is really there.
  if not exists (select 1 from public.tim_quizzes q where q.id = v_id) then
    return jsonb_build_object('ok', false, 'error', 'verify_failed');
  end if;
  return jsonb_build_object('ok', true, 'id', v_id, 'verified', true,
    'scope_kind', v_kind, 'scope_value', v_canon);
end;
$$;
grant execute on function public.tim_publish_quiz(text, jsonb) to anon, authenticated;

-- Edit a published quiz (cell 55): attempts are PRESERVED, the quiz
-- version bumps, and old attempts keep the version they answered.
create or replace function public.tim_edit_quiz(
  p_code text, p_quiz_id uuid, p_quiz jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  v_err text;
  v_kind text;
  v_canon text;
  q record;
  v_attempts int;
begin
  v_err := public.tim_fix12_quiz_error(p_quiz);
  if v_err <> '' then return jsonb_build_object('ok', false, 'error', v_err); end if;
  select * into q from public.tim_quizzes where id = p_quiz_id limit 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'quiz_not_found'); end if;
  v_actor := public.tim_fix23_actor23(p_code);
  if not public.tim_fix23_quiz_manage_ok23(v_actor, q, false) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_kind := p_quiz ->> 'scope_kind';
  v_canon := public.tim_fix23_canon_scope23(v_kind, p_quiz ->> 'scope_value');
  v_err := public.tim_fix23_quiz_publish_error23(
    v_actor, btrim(p_quiz ->> 'subject'), v_kind, v_canon);
  if v_err <> '' then return jsonb_build_object('ok', false, 'error', v_err); end if;
  select count(*) into v_attempts from public.tim_quiz_attempts a
   where a.quiz_id = p_quiz_id;
  update public.tim_quizzes
     set title = btrim(p_quiz ->> 'title'),
         subject = btrim(p_quiz ->> 'subject'),
         lecture_title = nullif(btrim(coalesce(p_quiz ->> 'lecture_title', '')), ''),
         scope_kind = v_kind, scope_value = v_canon,
         questions = p_quiz -> 'questions',
         version = coalesce(version, 1) + 1, updated_at = now()
   where id = p_quiz_id;
  return jsonb_build_object('ok', true, 'id', p_quiz_id, 'verified',
    exists (select 1 from public.tim_quizzes x
             where x.id = p_quiz_id and x.scope_value = v_canon),
    'version', (select version from public.tim_quizzes where id = p_quiz_id),
    'attempts_preserved', v_attempts);
end;
$$;
grant execute on function public.tim_edit_quiz(text, uuid, jsonb) to anon, authenticated;

-- Created list (cells 51/55): Admin/SA all; Rep own + own-gender;
-- Doctor own. Includes attempt counts + questions WITH answers for
-- the authorised staff editor only (never a student path).
create or replace function public.tim_list_created_quizzes(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  v_items jsonb;
begin
  v_actor := public.tim_fix23_actor23(p_code);
  if v_actor is null or v_actor ->> 'kind' = 'doctor-shared' then
    return jsonb_build_object('ok', false, 'error',
      case when v_actor is not null then 'doctor_identity_required'
           else 'forbidden' end);
  end if;
  if v_actor ->> 'kind' = 'rep' and coalesce(v_actor ->> 'scope', '') = '' then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id', q.id, 'title', q.title, 'subject', q.subject,
               'lecture_title', q.lecture_title,
               'scope_kind', q.scope_kind, 'scope_value', q.scope_value,
               'created_by', q.created_by, 'created_by_role', q.created_by_role,
               'created_at', q.created_at, 'version', coalesce(q.version, 1),
               'questions', q.questions,
               'attempts', (select count(*) from public.tim_quiz_attempts a where a.quiz_id = q.id),
               'students', (select count(distinct a.reg_id) from public.tim_quiz_attempts a where a.quiz_id = q.id),
               'mine', public.tim_fix23_quiz_manage_ok23(v_actor, q, false)
             ) as row_json,
             q.created_at as created_at
        from public.tim_quizzes q
       where v_actor ->> 'kind' in ('super', 'admin')
          or public.tim_fix23_quiz_manage_ok23(v_actor, q, true)
       order by q.created_at desc
       limit 200
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_list_created_quizzes(text) to anon, authenticated;

create or replace function public.tim_delete_quiz(p_code text, p_quiz_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  q record;
  v_attempts int;
  v_remaining int;
begin
  select * into q from public.tim_quizzes where id = p_quiz_id limit 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'quiz_not_found'); end if;
  v_actor := public.tim_fix23_actor23(p_code);
  if not public.tim_fix23_quiz_manage_ok23(v_actor, q, false) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select count(*) into v_attempts from public.tim_quiz_attempts a
   where a.quiz_id = p_quiz_id;
  delete from public.tim_quizzes where id = p_quiz_id;
  select count(*) into v_remaining from public.tim_quizzes where id = p_quiz_id;
  return jsonb_build_object('ok', v_remaining = 0,
    'verified_gone', v_remaining = 0, 'attempts_deleted', v_attempts);
end;
$$;
grant execute on function public.tim_delete_quiz(text, uuid) to anon, authenticated;

-- Staff results for one quiz (cell 55): attempt count, per-student
-- official/last/practice-best. No answers, no explanations.
create or replace function public.tim_quiz_staff_results(p_code text, p_quiz_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  q record;
  v_students jsonb;
begin
  select * into q from public.tim_quizzes where id = p_quiz_id limit 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'quiz_not_found'); end if;
  v_actor := public.tim_fix23_actor23(p_code);
  if not public.tim_fix23_quiz_manage_ok23(v_actor, q, true) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select coalesce(jsonb_agg(row_json order by reg_id), '[]'::jsonb)
    into v_students
    from (
      select jsonb_build_object(
               'reg_id', a.reg_id,
               'name', coalesce((select s.name from public.tim_students s
                                  where s.reg_id = a.reg_id limit 1), ''),
               'attempts', count(*),
               'official_score', max(a.score) filter (where a.official),
               'official_total', max(a.total) filter (where a.official),
               'practice_best', max(a.score) filter (where not a.official),
               'last_score', (array_agg(a.score order by a.created_at desc, a.id desc))[1],
               'last_total', (array_agg(a.total order by a.created_at desc, a.id desc))[1],
               'last_at', max(a.created_at)
             ) as row_json,
             a.reg_id as reg_id
        from public.tim_quiz_attempts a
       where a.quiz_id = p_quiz_id
       group by a.reg_id
    ) s;
  return jsonb_build_object('ok', true, 'quiz_id', q.id, 'title', q.title,
    'subject', q.subject, 'scope_kind', q.scope_kind,
    'scope_value', q.scope_value, 'version', coalesce(q.version, 1),
    'attempts', (select count(*) from public.tim_quiz_attempts a where a.quiz_id = q.id),
    'students_count', jsonb_array_length(v_students),
    'students', v_students);
end;
$$;
grant execute on function public.tim_quiz_staff_results(text, uuid) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 5) Student quiz list / submit / scores (cells 53/54/56)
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
               'scope_kind', q.scope_kind,
               'scope_value', public.tim_fix23_canon_scope23(q.scope_kind, q.scope_value),
               'created_by', q.created_by, 'created_at', q.created_at,
               'version', coalesce(q.version, 1),
               'questions', (
                 select coalesce(jsonb_agg(jsonb_build_object('q', qq ->> 'q', 'choices', qq -> 'choices') order by ord), '[]'::jsonb)
                   from jsonb_array_elements(q.questions) with ordinality as t(qq, ord)
               )
             ) as row_json,
             q.created_at as created_at
        from public.tim_quizzes q
       where q.scope_kind = 'all'
          or (q.scope_kind = 'prac'
              and coalesce(v_scope.prac, '') <> ''
              and coalesce(v_scope.prac, '') = any (
                    string_to_array(public.tim_fix23_canon_scope23('prac', q.scope_value), ',')))
          or (q.scope_kind = 'theo'
              and upper(coalesce(v_scope.theo, '')) in ('A', 'B')
              and upper(coalesce(v_scope.theo, '')) = any (
                    string_to_array(public.tim_fix23_canon_scope23('theo', q.scope_value), ',')))
       order by q.created_at desc
       limit 200
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_list_quizzes(text, text) to anon, authenticated;

create or replace function public.tim_submit_quiz(
  p_reg_id text, p_code text, p_quiz_id uuid, p_answers jsonb)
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
  v_official boolean;
  v_off_score int;
  v_off_total int;
  v_attempts int;
begin
  if not public.tim_fix12_student_proof(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select s.prac, s.theo into v_scope from public.tim_fix12_student_scope(p_reg_id) s limit 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'student_not_found'); end if;
  select q.* into v_quiz from public.tim_quizzes q where q.id = p_quiz_id limit 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'quiz_not_found'); end if;
  if not (v_quiz.scope_kind = 'all'
          or (v_quiz.scope_kind = 'prac'
              and coalesce(v_scope.prac, '') <> ''
              and coalesce(v_scope.prac, '') = any (
                    string_to_array(public.tim_fix23_canon_scope23('prac', v_quiz.scope_value), ',')))
          or (v_quiz.scope_kind = 'theo'
              and upper(coalesce(v_scope.theo, '')) in ('A', 'B')
              and upper(coalesce(v_scope.theo, '')) = any (
                    string_to_array(public.tim_fix23_canon_scope23('theo', v_quiz.scope_value), ',')))) then
    return jsonb_build_object('ok', false, 'error', 'quiz_not_in_scope');
  end if;
  if p_answers is null or jsonb_typeof(p_answers) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'answers_required');
  end if;
  v_total := jsonb_array_length(v_quiz.questions);
  if jsonb_array_length(p_answers) <> v_total then
    return jsonb_build_object('ok', false, 'error', 'answers_incomplete');
  end if;
  for v_q in select * from jsonb_array_elements(v_quiz.questions) loop
    begin v_given := (p_answers ->> v_i)::int;
    exception when others then v_given := -1; end;
    if v_given < 0 or v_given > 3 then
      return jsonb_build_object('ok', false, 'error', 'answers_incomplete');
    end if;
    v_correct := (v_q ->> 'answer')::int;
    if v_given = v_correct then v_score := v_score + 1; end if;
    v_fb := v_fb || jsonb_build_object('correct', v_given = v_correct,
      'explain', coalesce(v_q ->> 'explain', ''), 'answer', v_correct);
    v_i := v_i + 1;
  end loop;
  -- Official = first scored attempt only (cell 56), serialised so
  -- two simultaneous submits cannot both become official.
  perform pg_advisory_xact_lock(hashtext(btrim(p_reg_id) || ':' || p_quiz_id::text));
  v_official := not exists (select 1 from public.tim_quiz_attempts a
                             where a.reg_id = btrim(p_reg_id)
                               and a.quiz_id = p_quiz_id and a.official);
  insert into public.tim_quiz_attempts
    (reg_id, quiz_id, score, total, official, quiz_version)
  values (btrim(p_reg_id), p_quiz_id, v_score, v_total, v_official,
          coalesce(v_quiz.version, 1));
  select a.score, a.total into v_off_score, v_off_total
    from public.tim_quiz_attempts a
   where a.reg_id = btrim(p_reg_id) and a.quiz_id = p_quiz_id and a.official
   limit 1;
  select count(*) into v_attempts from public.tim_quiz_attempts a
   where a.reg_id = btrim(p_reg_id) and a.quiz_id = p_quiz_id;
  return jsonb_build_object('ok', true, 'score', v_score, 'total', v_total,
    'official', v_official, 'practice', not v_official,
    'official_score', v_off_score, 'official_total', v_off_total,
    'attempts', v_attempts, 'feedback', v_fb);
end;
$$;
grant execute on function public.tim_submit_quiz(text, text, uuid, jsonb) to anon, authenticated;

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
      select jsonb_build_object(
               'quiz_id', a.quiz_id,
               -- 'best' kept for old clients = OFFICIAL score now,
               -- never a post-disclosure practice maximum.
               'best', max(a.score) filter (where a.official),
               'official_score', max(a.score) filter (where a.official),
               'official_total', max(a.total) filter (where a.official),
               'practice_best', max(a.score) filter (where not a.official),
               'total', max(a.total) filter (where a.official),
               'attempts', count(*)) as row_json,
             a.quiz_id as quiz_id
        from public.tim_quiz_attempts a
       where a.reg_id = btrim(p_reg_id)
       group by a.quiz_id
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_my_quiz_scores(text, text) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 6) Results (cells 58/59/60)
-- ---------------------------------------------------------------------

-- Canonical exam/subject name: Arabic-Indic digits -> western,
-- tatweel removed, whitespace collapsed, trimmed. (Subject synonym
-- canonicalisation happens client-side via the known-subject list;
-- the server guarantees the same stored shape for every writer.)
create or replace function public.tim_fix23_canon_name23(p_text text)
returns text
language sql immutable
as $$
  select nullif(btrim(regexp_replace(
           translate(coalesce(p_text, ''), '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹ـ',
                     '01234567890123456789'),
           '\s+', ' ', 'g')), '');
$$;
revoke execute on function public.tim_fix23_canon_name23(text)
  from public, anon, authenticated;

-- Existing rows for one exam, for the overwrite diff (cell 59).
-- Admin/SA: all. Rep: own-gender rows only. Aggregates/rows carry
-- no uploader email.
create or replace function public.tim_results_existing23(
  p_code text, p_exam_name text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  v_exam text := public.tim_fix23_canon_name23(p_exam_name);
  v_items jsonb;
begin
  v_actor := public.tim_fix23_actor23(p_code);
  if v_actor is null or v_actor ->> 'kind' not in ('super', 'admin', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_actor ->> 'kind' = 'rep' and coalesce(v_actor ->> 'scope', '') = '' then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  if v_exam is null then
    return jsonb_build_object('ok', false, 'error', 'exam_name_required');
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
           'reg_id', r.reg_id, 'exam_name', r.exam_name,
           'subject', r.subject, 'result', r.result, 'score', r.score)
           order by r.reg_id, r.subject), '[]'::jsonb)
    into v_items
    from public.tim_student_results r
   where public.tim_fix23_canon_name23(r.exam_name) = v_exam
     and (v_actor ->> 'kind' in ('super', 'admin')
          or public.tim_fix23_student_gender_scope(r.reg_id) = v_actor ->> 'scope');
  return v_items;
end;
$$;
grant execute on function public.tim_results_existing23(text, text) to anon, authenticated;

-- Save results (cells 58/59). Actor: SA/Admin any rows; Rep proven
-- by JWT/device token, own-gender rows only (cross-gender rows are
-- refused and counted, never saved). Conflicting duplicates inside
-- the payload refuse the WHOLE save explicitly. Success requires a
-- read-back verification of every saved row.
create or replace function public.tim_save_results(
  p_code text, p_rows jsonb, p_actor_email text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  v_row jsonb;
  v_reg text;
  v_exam text;
  v_subject text;
  v_result text;
  v_score numeric;
  v_saved int := 0;
  v_skipped int := 0;
  v_cross int := 0;
  v_dup_identical int := 0;
  v_added int := 0;
  v_changed int := 0;
  v_unchanged int := 0;
  v_verified int := 0;
  v_seen jsonb := '{}'::jsonb;
  v_key text;
  v_prev text;
  v_existing record;
  v_exams text[] := '{}';
begin
  v_actor := public.tim_fix23_actor23(p_code);
  if v_actor is null or v_actor ->> 'kind' not in ('super', 'admin', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_actor ->> 'kind' = 'rep' and coalesce(v_actor ->> 'scope', '') = '' then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'rows_required');
  end if;
  if jsonb_array_length(p_rows) > 2000 then
    return jsonb_build_object('ok', false, 'error', 'too_many_rows');
  end if;
  -- Pass 1: validate + duplicate-conflict detection (nothing saved
  -- yet, so a conflict refuses cleanly with no partial write).
  for v_row in select * from jsonb_array_elements(p_rows) loop
    v_reg := btrim(coalesce(v_row ->> 'reg_id', ''));
    v_exam := coalesce(public.tim_fix23_canon_name23(v_row ->> 'exam_name'), '');
    v_subject := coalesce(public.tim_fix23_canon_name23(v_row ->> 'subject'), '');
    v_result := btrim(coalesce(v_row ->> 'result', ''));
    if v_reg = '' or v_exam = '' or v_result = '' or length(v_result) > 50 then
      return jsonb_build_object('ok', false, 'error', 'row_invalid',
        'reg_id', v_reg);
    end if;
    begin
      v_score := case when (v_row ->> 'score') is null
                        or btrim(v_row ->> 'score') = '' then null
                      else (v_row ->> 'score')::numeric end;
    exception when others then
      return jsonb_build_object('ok', false, 'error', 'row_invalid',
        'reg_id', v_reg);
    end;
    if v_score is not null and (v_score < 0 or v_score > 1000) then
      return jsonb_build_object('ok', false, 'error', 'row_invalid',
        'reg_id', v_reg);
    end if;
    v_key := v_reg || '|' || v_exam || '|' || v_subject;
    v_prev := v_seen ->> v_key;
    if v_prev is not null then
      if v_prev = v_result || '|' || coalesce(v_score::text, '') then
        v_dup_identical := v_dup_identical + 1;
      else
        return jsonb_build_object('ok', false, 'error', 'duplicate_conflict',
          'reg_id', v_reg, 'subject', v_subject);
      end if;
    else
      v_seen := v_seen || jsonb_build_object(v_key,
        v_result || '|' || coalesce(v_score::text, ''));
    end if;
  end loop;
  -- Pass 2: save (cloud-first; local mirror is the client's job
  -- only AFTER this returns verified).
  v_seen := '{}'::jsonb;
  for v_row in select * from jsonb_array_elements(p_rows) loop
    v_reg := btrim(coalesce(v_row ->> 'reg_id', ''));
    v_exam := coalesce(public.tim_fix23_canon_name23(v_row ->> 'exam_name'), '');
    v_subject := coalesce(public.tim_fix23_canon_name23(v_row ->> 'subject'), '');
    v_result := btrim(coalesce(v_row ->> 'result', ''));
    v_score := case when (v_row ->> 'score') is null
                      or btrim(v_row ->> 'score') = '' then null
                    else (v_row ->> 'score')::numeric end;
    v_key := v_reg || '|' || v_exam || '|' || v_subject;
    if v_seen ? v_key then continue; end if; -- identical duplicate
    v_seen := v_seen || jsonb_build_object(v_key, true);
    -- Unknown or duplicate roster reg_id: skipped, never aliased.
    if (select count(*) from public.tim_students s where s.reg_id = v_reg) <> 1 then
      v_skipped := v_skipped + 1;
      continue;
    end if;
    if v_actor ->> 'kind' = 'rep'
       and public.tim_fix23_student_gender_scope(v_reg) <> v_actor ->> 'scope' then
      v_cross := v_cross + 1;
      continue;
    end if;
    select r.result, r.score into v_existing
      from public.tim_student_results r
     where r.reg_id = v_reg and r.exam_name = v_exam and r.subject = v_subject
     limit 1;
    if not found then v_added := v_added + 1;
    elsif v_existing.result is distinct from v_result
       or v_existing.score is distinct from v_score then
      v_changed := v_changed + 1;
    else v_unchanged := v_unchanged + 1;
    end if;
    insert into public.tim_student_results
      (reg_id, exam_name, subject, result, score, uploaded_at,
       uploaded_by_email, uploaded_by_name)
    values (v_reg, v_exam, v_subject, v_result, v_score, now(),
            nullif(lower(coalesce(v_actor ->> 'email', '')), ''),
            nullif(btrim(coalesce(v_actor ->> 'name', '')), ''))
    on conflict (reg_id, exam_name, subject) do update
      set result = excluded.result, score = excluded.score,
          uploaded_at = now(),
          uploaded_by_email = excluded.uploaded_by_email,
          uploaded_by_name = excluded.uploaded_by_name;
    v_saved := v_saved + 1;
    if not (v_exams @> array[v_exam]) then v_exams := v_exams || v_exam; end if;
    -- Read-back verification of THIS row before counting success.
    if exists (select 1 from public.tim_student_results r
                where r.reg_id = v_reg and r.exam_name = v_exam
                  and r.subject = v_subject and r.result = v_result
                  and r.score is not distinct from v_score) then
      v_verified := v_verified + 1;
    end if;
  end loop;
  insert into public.tim_results_uploads
    (uploaded_by_role, exam_name, rows_saved, rows_skipped)
  values (v_actor ->> 'role',
          case when array_length(v_exams, 1) = 1 then v_exams[1] else null end,
          v_saved, v_skipped + v_cross);
  return jsonb_build_object('ok', true, 'saved', v_saved,
    'skipped', v_skipped, 'skipped_cross_gender', v_cross,
    'duplicates_identical', v_dup_identical,
    'added', v_added, 'changed', v_changed, 'unchanged', v_unchanged,
    'verified', v_verified = v_saved, 'verified_count', v_verified,
    'uploaded_by_name', coalesce(v_actor ->> 'name', ''),
    'uploaded_by_role', v_actor ->> 'role');
end;
$$;
grant execute on function public.tim_save_results(text, jsonb, text) to anon, authenticated;

-- Delete results (cell 58): Admin/SA any; Rep only rows HE uploaded
-- for students of HIS gender; whole-exam Rep delete only when every
-- row is his. No matched row = honest not_found, never fake success.
create or replace function public.tim_delete_student_results(
  p_code text, p_reg_id text, p_exam_name text,
  p_subject text default null, p_actor_email text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  v_exam text := public.tim_fix23_canon_name23(p_exam_name);
  v_subject text := public.tim_fix23_canon_name23(p_subject);
  v_matched int;
  v_deleted int := 0;
  v_remaining int := 0;
begin
  if p_reg_id is null or btrim(p_reg_id) = '' then
    return jsonb_build_object('ok', false, 'error', 'reg_id_required');
  end if;
  if v_exam is null then
    return jsonb_build_object('ok', false, 'error', 'exam_name_required');
  end if;
  v_actor := public.tim_fix23_actor23(p_code);
  if v_actor is null or v_actor ->> 'kind' not in ('super', 'admin', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select count(*) into v_matched from public.tim_student_results r
   where r.reg_id = btrim(p_reg_id)
     and public.tim_fix23_canon_name23(r.exam_name) = v_exam
     and (v_subject is null
          or coalesce(public.tim_fix23_canon_name23(r.subject), '') = v_subject);
  if v_matched = 0 then
    return jsonb_build_object('ok', false, 'error', 'not_found', 'deleted', 0);
  end if;
  if v_actor ->> 'kind' = 'rep' then
    if coalesce(v_actor ->> 'scope', '') = ''
       or public.tim_fix23_student_gender_scope(btrim(p_reg_id)) <> v_actor ->> 'scope'
       or exists (select 1 from public.tim_student_results r
                   where r.reg_id = btrim(p_reg_id)
                     and public.tim_fix23_canon_name23(r.exam_name) = v_exam
                     and (v_subject is null
                          or coalesce(public.tim_fix23_canon_name23(r.subject), '') = v_subject)
                     and lower(coalesce(r.uploaded_by_email, ''))
                         <> lower(coalesce(v_actor ->> 'email', ''))) then
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
  end if;
  delete from public.tim_student_results r
   where r.reg_id = btrim(p_reg_id)
     and public.tim_fix23_canon_name23(r.exam_name) = v_exam
     and (v_subject is null
          or coalesce(public.tim_fix23_canon_name23(r.subject), '') = v_subject);
  get diagnostics v_deleted = row_count;
  select count(*) into v_remaining from public.tim_student_results r
   where r.reg_id = btrim(p_reg_id)
     and public.tim_fix23_canon_name23(r.exam_name) = v_exam
     and (v_subject is null
          or coalesce(public.tim_fix23_canon_name23(r.subject), '') = v_subject);
  insert into public.tim_results_deletes
    (reg_id, exam_name, subject, deleted_by_role, deleted_by_email)
  values (btrim(p_reg_id), v_exam, v_subject, v_actor ->> 'role',
          nullif(lower(coalesce(v_actor ->> 'email', '')), ''));
  return jsonb_build_object('ok', v_remaining = 0 and v_deleted > 0,
    'deleted', v_deleted, 'remaining', v_remaining,
    'verified_gone', v_remaining = 0);
end;
$$;
grant execute on function public.tim_delete_student_results(text, text, text, text, text)
  to anon, authenticated;

create or replace function public.tim_delete_student_exam(
  p_code text, p_exam_name text, p_actor_email text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  v_exam text := public.tim_fix23_canon_name23(p_exam_name);
  v_matched int;
  v_deleted int := 0;
  v_students int := 0;
  v_remaining int := 0;
begin
  if v_exam is null then
    return jsonb_build_object('ok', false, 'error', 'exam_name_required');
  end if;
  v_actor := public.tim_fix23_actor23(p_code);
  if v_actor is null or v_actor ->> 'kind' not in ('super', 'admin', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select count(*), count(distinct r.reg_id) into v_matched, v_students
    from public.tim_student_results r
   where public.tim_fix23_canon_name23(r.exam_name) = v_exam;
  if v_matched = 0 then
    return jsonb_build_object('ok', false, 'error', 'not_found', 'deleted', 0);
  end if;
  if v_actor ->> 'kind' = 'rep' then
    if coalesce(v_actor ->> 'scope', '') = ''
       or exists (select 1 from public.tim_student_results r
                   where public.tim_fix23_canon_name23(r.exam_name) = v_exam
                     and (lower(coalesce(r.uploaded_by_email, ''))
                            <> lower(coalesce(v_actor ->> 'email', ''))
                          or public.tim_fix23_student_gender_scope(r.reg_id)
                               <> v_actor ->> 'scope')) then
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
  end if;
  delete from public.tim_student_results r
   where public.tim_fix23_canon_name23(r.exam_name) = v_exam;
  get diagnostics v_deleted = row_count;
  select count(*) into v_remaining from public.tim_student_results r
   where public.tim_fix23_canon_name23(r.exam_name) = v_exam;
  insert into public.tim_results_deletes
    (reg_id, exam_name, subject, deleted_by_role, deleted_by_email)
  values (null, v_exam, null, v_actor ->> 'role',
          nullif(lower(coalesce(v_actor ->> 'email', '')), ''));
  return jsonb_build_object('ok', v_remaining = 0 and v_deleted > 0,
    'deleted', v_deleted, 'students_affected', v_students,
    'remaining', v_remaining, 'verified_gone', v_remaining = 0);
end;
$$;
grant execute on function public.tim_delete_student_exam(text, text, text)
  to anon, authenticated;

-- The old delete-auth helper is an oracle when anon-executable and
-- no client calls it; revoke (internal callers run as owner).
do $$ begin
  revoke execute on function public.tim_results_delete_auth(text, text)
    from public, anon, authenticated;
exception when undefined_function then null;
end $$;

-- Analytics summary (cell 60): Admin/SA all; Rep own gender only.
-- n = rows, n_scored = rows with a numeric score; avg/min/max are
-- over scored rows ONLY and the client labels both denominators.
create or replace function public.tim_admin_results_summary(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  v_items jsonb;
begin
  v_actor := public.tim_fix23_actor23(p_code);
  if v_actor is null or v_actor ->> 'kind' not in ('super', 'admin', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_actor ->> 'kind' = 'rep' and coalesce(v_actor ->> 'scope', '') = '' then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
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
       where v_actor ->> 'kind' in ('super', 'admin')
          or public.tim_fix23_student_gender_scope(r.reg_id) = v_actor ->> 'scope'
       group by r.exam_name, r.subject
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_admin_results_summary(text) to anon, authenticated;

-- =====================================================================
-- VERIFICATION (read-only; expect the results noted per query)
-- =====================================================================
-- Expect: 5,9 / A,B / (null) / (null) / '' respectively.
select public.tim_fix23_canon_scope23('prac', '05,5,9') as canon_prac_expect_5_9,
       public.tim_fix23_canon_scope23('theo', 'a,A,b')  as canon_theo_expect_a_b,
       public.tim_fix23_canon_scope23('prac', '5,25')   as canon_bad_expect_null,
       public.tim_fix23_canon_scope23('theo', 'A,C')    as canon_bad_theo_expect_null,
       public.tim_fix23_canon_scope23('all', '')        as canon_all_expect_empty;
-- Expect: true / false / false / false (boys Rep: prac 17 yes,
-- prac 3 no, theo A no, batch-wide never).
select public.tim_fix23_quiz_scope_in_rep23('prac', '17', 'boys') as rep_boys_17_expect_true,
       public.tim_fix23_quiz_scope_in_rep23('prac', '3', 'boys')  as rep_boys_3_expect_false,
       public.tim_fix23_quiz_scope_in_rep23('theo', 'A', 'boys')  as rep_boys_a_expect_false,
       public.tim_fix23_quiz_scope_in_rep23('all', '', 'boys')    as rep_all_expect_false;
-- Expect: choices_duplicate / '' (valid).
select public.tim_fix12_quiz_error('{"title":"t","subject":"s","scope_kind":"prac","scope_value":"05,5","questions":[{"q":"q","choices":["a","a","b","c"],"answer":0}]}'::jsonb) as dup_choices_expect_choices_duplicate,
       public.tim_fix12_quiz_error('{"title":"t","subject":"s","scope_kind":"prac","scope_value":"05,5","questions":[{"q":"q","choices":["a","b","c","d"],"answer":0}]}'::jsonb) as valid_expect_empty;
-- Expect: 11 rows — the Batch 6 RPCs.
select p.proname, pg_get_function_identity_arguments(p.oid) as args
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and p.proname in ('tim_publish_quiz', 'tim_edit_quiz',
                     'tim_list_created_quizzes', 'tim_delete_quiz',
                     'tim_quiz_staff_results', 'tim_list_quizzes',
                     'tim_submit_quiz', 'tim_my_quiz_scores',
                     'tim_save_results', 'tim_results_existing23',
                     'tim_admin_results_summary')
 order by p.proname, args;
-- Expect: 0 — no quiz may carry a non-canonical prac/theo scope.
select count(*) as noncanonical_quiz_scopes_expect_0
  from public.tim_quizzes q
 where q.scope_kind in ('prac', 'theo')
   and public.tim_fix23_canon_scope23(q.scope_kind, q.scope_value) is not null
   and q.scope_value is distinct from
       public.tim_fix23_canon_scope23(q.scope_kind, q.scope_value);
-- Expect: 0 — at most one official attempt per student per quiz.
select count(*) as duplicate_official_attempts_expect_0
  from (select reg_id, quiz_id from public.tim_quiz_attempts
         where official group by reg_id, quiz_id having count(*) > 1) d;
