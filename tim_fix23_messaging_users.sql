-- =====================================================================
-- TRUST IN MED — Fix 23 Batch 7 (cells 61-70: messaging completeness
-- + users I). SQL #35. Run AFTER #32 tim_fix23_server_scope.sql,
-- #33 tim_fix23_entry.sql and #34 tim_fix23_quiz_results.sql
-- (parent runs them in order; this file is NOT run by the subagent).
-- Idempotent: ADD COLUMN/TABLE IF NOT EXISTS + CREATE OR REPLACE.
-- Safe to re-run; no data is dropped.
--
-- Owner rules honoured: code ONCE never again (proven identity =
-- Google JWT, Batch-5 device-session token, doctor job-session
-- token / private code — a saved session is never asked for a code);
-- gender fold (cloud انثى) unknown = fail-closed; boys = theo B +
-- prac 10-19, girls = theo A + prac 1-9; ملزمة everyone,
-- محاضرة/جدول per group (unchanged here); cloud-first, success only
-- after server verification; honest errors; no secrets in audit rows
-- (never a code, hash, or message body).
--
-- Cell map:
--  61 Student initiate: own-gender Rep mailbox / assigned-subject
--     doctor in own groups only; cross-group/gender, unknown and
--     duplicate-reg refused honestly; topic preserved.
--  62 Staff compose: Doctor (assigned subject/groups), Rep (own
--     gender), Admin/SA (labelled oversight) — real scoped compose
--     from proven identity, no dead buttons, no code prompt.
--  63 Delete own (verified gone) / staff moderate scoped + audit /
--     student+doctor report path with scoped report inbox; deleted
--     content never resurrects, unread stays truthful.
--  64 Scope edges: prac 05=5 canonical, empty doctor assignment
--     fail-closed, same-name doctors disambiguated by proven email,
--     duplicate reg_id fail-closed, unknown gender fail-closed.
--  65 Completeness server half: rate limit, truncation total,
--     verified send/delete (drafts/states are client-side).
--  66 Rep student management: own-gender only server+client, name/
--     reg/group edits persist cloud-verified, no role creation,
--     scopeless = nothing, unlink refused for Rep.
--  67 Admin/SA upsert validation: rep_scope required + one active
--     seat/gender, active flag respected, duplicate job/reg/email
--     refused, subject/groups canonical, no silent partial save,
--     caller-supplied dates ignored.
--  68 Permission matrix: server matrix = UI matrix, settings SA
--     only (template setter proven-SA + audited + read-back).
--  69 Delete user atomic + audited (policy in the function header).
--  70 SA student page: atomic view-summary/edit/code-reset/unlink,
--     counts queried not assumed, duplicate reg fail-closed.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0) Schema additions (additive only)
-- ---------------------------------------------------------------------
alter table public.tim_messages
  add column if not exists recipient_email text;
alter table public.tim_messages
  add column if not exists mailbox text;
alter table public.tim_messages
  add column if not exists sender_email text;
alter table public.tim_google_users
  add column if not exists rep_scope text;
alter table public.tim_google_users
  add column if not exists unlinked_at timestamptz;
alter table public.tim_students
  add column if not exists active boolean not null default true;
alter table public.tim_doctor_accounts
  add column if not exists email text;

create table if not exists public.tim_message_reads (
  message_id uuid not null references public.tim_messages(id) on delete cascade,
  reader_key text not null,
  read_at timestamptz not null default now(),
  primary key (message_id, reader_key)
);
alter table public.tim_message_reads enable row level security;

create table if not exists public.tim_message_reports (
  id uuid primary key default gen_random_uuid(),
  message_id uuid not null references public.tim_messages(id) on delete cascade,
  reporter_kind text not null,
  reporter_ref text not null,
  reporter_email text,
  reason text not null default '',
  status text not null default 'open' check (status in ('open', 'dismissed', 'deleted')),
  created_at timestamptz not null default now(),
  resolved_at timestamptz,
  resolved_by text,
  unique (message_id, reporter_kind, reporter_ref)
);
alter table public.tim_message_reports enable row level security;
-- No policies: RPC-only, like tim_messages itself.

create table if not exists public.tim_audit_log (
  id bigserial primary key,
  action text not null,
  details text,
  actor_role text,
  actor_name text,
  actor_email text,
  created_at timestamptz not null default now()
);
alter table public.tim_audit_log enable row level security;

-- ---------------------------------------------------------------------
-- 1) Internal helpers (never granted to anon/authenticated)
-- ---------------------------------------------------------------------

-- Audit one proven action. Details must never carry a code/hash/body.
create or replace function public.tim_fix23_audit23(
  p_actor jsonb, p_action text, p_details text)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.tim_audit_log (action, details, actor_role, actor_name, actor_email)
  values (btrim(p_action), nullif(btrim(coalesce(p_details, '')), ''),
          coalesce(p_actor ->> 'role', ''), coalesce(p_actor ->> 'name', ''),
          nullif(lower(coalesce(p_actor ->> 'email', '')), ''));
end;
$$;

-- Canonical group list: prac '05,5,9' -> '5,9', theo 'a,A' -> 'A'.
-- Invalid token / empty / unknown kind -> NULL (refused).
create or replace function public.tim_fix23_canon_groups23(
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
  if v_kind not in ('prac', 'theo') then return null; end if;
  if btrim(coalesce(p_value, '')) = '' then return null; end if;
  foreach v_tok in array string_to_array(p_value, ',') loop
    v_tok := btrim(v_tok);
    if v_tok = '' then return null; end if;
    if v_kind = 'prac' then
      v_n := public.tim_fix23_prac_int(v_tok);
      if v_n is null then return null; end if;
      if not (v_out @> array[v_n::text]) then v_out := v_out || v_n::text; end if;
    else
      v_tok := upper(v_tok);
      if v_tok not in ('A', 'B') then return null; end if;
      if not (v_out @> array[v_tok]) then v_out := v_out || v_tok; end if;
    end if;
  end loop;
  if array_length(v_out, 1) is null then return null; end if;
  select array_agg(x order by case when v_kind = 'prac' then x::int else 0 end, x)
    into v_out from unnest(v_out) as x;
  return array_to_string(v_out, ',');
end;
$$;

-- A doctor's assigned subjects (google row + section-67 account).
-- Empty array = unassigned = fail closed everywhere below.
create or replace function public.tim_fix23_doctor_subjects23(
  p_email text, p_name text)
returns text[]
language plpgsql
security definer
set search_path = public
as $$
declare
  v_subjects text[] := '{}';
  v_subj text;
begin
  if coalesce(p_email, '') <> '' then
    select nullif(btrim(coalesce(g.subject, '')), '') into v_subj
      from public.tim_google_users g
     where lower(g.email) = lower(p_email) and g.role = 'Doctor'
       and g.active is distinct from false
     limit 1;
    if v_subj is not null then v_subjects := v_subjects || v_subj; end if;
  end if;
  if btrim(coalesce(p_name, '')) <> '' then
    select v_subjects || coalesce(array(
             select distinct btrim(t.x)
               from public.tim_doctor_accounts a,
                    jsonb_array_elements_text(coalesce(a.subjects, '[]'::jsonb)) t(x)
              where lower(btrim(a.name)) = lower(btrim(p_name))
                and a.active is distinct from false
                and btrim(t.x) <> ''), '{}')
      into v_subjects;
  end if;
  select coalesce(array_agg(distinct x), '{}') into v_subjects
    from unnest(v_subjects) as x;
  return coalesce(v_subjects, '{}');
end;
$$;

-- May this proven doctor reach a student in (prac, theo) for a
-- subject? FAIL CLOSED (cell 64): no google row, no assigned
-- subject, empty group list, or a kind his type does not cover all
-- refuse. The old empty-assignment legacy allow is gone.
create or replace function public.tim_fix23_doctor_reach23(
  p_email text, p_name text, p_prac text, p_theo text, p_subject text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  g record;
  v_subjects text[];
  v_prac_n int := public.tim_fix23_prac_int(p_prac);
  v_theo text := upper(btrim(coalesce(p_theo, '')));
  v_prac_list text;
  v_theo_list text;
begin
  if coalesce(p_email, '') <> '' then
    select u.email, u.name, u.doctor_type, u.prac_group, u.theo_groups into g
      from public.tim_google_users u
     where lower(u.email) = lower(p_email) and u.role = 'Doctor'
       and u.active is distinct from false
     limit 1;
  end if;
  if not found then
    -- Name-only resolution only when exactly one active doctor
    -- carries the name (same-name doctors never impersonate).
    if (select count(*) from public.tim_google_users u
         where u.role = 'Doctor' and u.active is distinct from false
           and lower(btrim(coalesce(u.name, ''))) = lower(btrim(coalesce(p_name, '')))) <> 1 then
      return false;
    end if;
    select u.email, u.name, u.doctor_type, u.prac_group, u.theo_groups into g
      from public.tim_google_users u
     where u.role = 'Doctor' and u.active is distinct from false
       and lower(btrim(coalesce(u.name, ''))) = lower(btrim(p_name))
     limit 1;
    if not found then return false; end if;
  end if;
  v_subjects := public.tim_fix23_doctor_subjects23(g.email, g.name);
  if array_length(v_subjects, 1) is null then return false; end if;
  if btrim(coalesce(p_subject, '')) <> ''
     and not (v_subjects @> array[btrim(p_subject)]) then
    return false;
  end if;
  v_prac_list := public.tim_fix23_canon_groups23('prac', g.prac_group);
  v_theo_list := public.tim_fix23_canon_groups23('theo', g.theo_groups);
  if coalesce(g.doctor_type, '') = 'prac' then
    return v_prac_list is not null and v_prac_n is not null
       and (string_to_array(v_prac_list, ',') @> array[v_prac_n::text]);
  end if;
  if coalesce(g.doctor_type, '') = 'theo' then
    return v_theo_list is not null and v_theo in ('A', 'B')
       and (string_to_array(v_theo_list, ',') @> array[v_theo]);
  end if;
  -- Untyped legacy row: an explicit list must match; no list = closed.
  if v_prac_list is not null and v_prac_n is not null
     and (string_to_array(v_prac_list, ',') @> array[v_prac_n::text]) then
    return true;
  end if;
  if v_theo_list is not null and v_theo in ('A', 'B')
     and (string_to_array(v_theo_list, ',') @> array[v_theo]) then
    return true;
  end if;
  return false;
end;
$$;

-- Legacy name-keyed reach (announcements/messaging callers): an
-- ambiguous same-name doctor reaches nobody by name alone.
create or replace function public.tim_fix12_doctor_may_reach(
  p_doctor_name text, p_prac text, p_theo text, p_subject text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_doctor_name is null or btrim(p_doctor_name) = '' then return false; end if;
  return public.tim_fix23_doctor_reach23('', btrim(p_doctor_name), p_prac, p_theo, p_subject);
end;
$$;

-- Bound doctor identity, hardened (cell 64): a private code shared
-- by two section-67 accounts proves nobody; a job token whose google
-- row was deactivated/deleted proves nobody.
create or replace function public.tim_fix23_doctor_identity(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text;
  v_email text;
  v_job text;
  v_count int;
begin
  if p_code is null or btrim(p_code) = '' then return null; end if;
  select s.doctor_name, s.email, s.job_number
    into v_name, v_email, v_job
    from public.tim_doctor_sessions s
   where s.token_hash = public.tim_hash_code(btrim(p_code))
     and s.expires_at > now()
   limit 1;
  if v_name is not null then
    if coalesce(v_email, '') <> '' and not exists (
      select 1 from public.tim_google_users g
       where lower(g.email) = lower(v_email) and g.role = 'Doctor'
         and g.active is distinct from false) then
      return null;
    end if;
    return jsonb_build_object('name', btrim(v_name),
                              'email', lower(btrim(coalesce(v_email, ''))),
                              'job_number', coalesce(v_job, ''));
  end if;
  select count(*) into v_count
    from public.tim_doctor_accounts a
   where a.code_hash = public.tim_hash_code(btrim(p_code))
     and a.active is distinct from false;
  if v_count <> 1 then return null; end if;
  select a.name, coalesce(a.email, '') into v_name, v_email
    from public.tim_doctor_accounts a
   where a.code_hash = public.tim_hash_code(btrim(p_code))
     and a.active is distinct from false
   limit 1;
  return jsonb_build_object('name', btrim(v_name),
                            'email', lower(btrim(coalesce(v_email, ''))),
                            'job_number', '');
end;
$$;

-- Student proof + Batch-5 device token (cells 61/65): a saved
-- student session proves itself without re-typing the personal
-- code. Duplicate roster/linked reg_id still fails closed (#34).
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
  s record;
begin
  if p_reg_id is null or btrim(p_reg_id) = '' then return false; end if;
  select count(*) into v_roster from public.tim_students st
   where st.reg_id = btrim(p_reg_id);
  if v_roster <> 1 then return false; end if;
  select count(*) into v_count from public.tim_google_users g
   where g.linked_student_id = btrim(p_reg_id);
  if v_count <> 1 then return false; end if;
  select g.email into v_email from public.tim_google_users g
   where g.linked_student_id = btrim(p_reg_id) limit 1;
  if v_email is null then return false; end if;
  -- JWT path: the caller's own linked reg_id.
  if lower(nullif(auth.jwt() ->> 'email', '')) = lower(v_email)
     and exists (select 1 from public.tim_google_users g
                  where lower(g.email) = lower(v_email)
                    and g.active is distinct from false) then
    return true;
  end if;
  if p_code is null or btrim(p_code) = '' then return false; end if;
  -- Device-session token bound to this student's email.
  if btrim(p_code) like 'timdev_%' then
    select d.email, d.role, d.proof_kind, d.fingerprint into s
      from public.tim_device_sessions d
     where d.token_hash = public.tim_hash_code(btrim(p_code))
       and d.revoked_at is null and d.expires_at > now()
     limit 1;
    if not found then return false; end if;
    if lower(coalesce(s.email, '')) <> lower(v_email) then return false; end if;
    if s.proof_kind in ('shared', 'personal', 'job')
       and public.tim_device_fingerprint23(s.role, coalesce(s.email, ''), s.proof_kind)
           is distinct from s.fingerprint then
      return false;
    end if;
    return exists (select 1 from public.tim_google_users g
                    where lower(g.email) = lower(v_email)
                      and g.active is distinct from false);
  end if;
  return public.tim_validate_student_code(v_email, btrim(p_code));
end;
$$;

revoke execute on function public.tim_fix23_audit23(jsonb, text, text)
  from public, anon, authenticated;
revoke execute on function public.tim_fix23_canon_groups23(text, text)
  from public, anon, authenticated;
revoke execute on function public.tim_fix23_doctor_subjects23(text, text)
  from public, anon, authenticated;
revoke execute on function public.tim_fix23_doctor_reach23(text, text, text, text, text)
  from public, anon, authenticated;
revoke execute on function public.tim_fix12_doctor_may_reach(text, text, text, text)
  from public, anon, authenticated;
revoke execute on function public.tim_fix23_doctor_identity(text)
  from public, anon, authenticated;
revoke execute on function public.tim_fix12_student_proof(text, text)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 2) Messaging (cells 61-65)
-- ---------------------------------------------------------------------

-- Contacts (cell 61/64): one entry per assigned subject per doctor
-- (same-name doctors stay separate, keyed by an opaque ref token —
-- the email itself is never shown to the student); the Rep contact
-- names the student's own gender mailbox, or is honestly marked
-- unavailable when the gender cannot be resolved.
create or replace function public.tim_list_my_contacts(p_reg_id text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_scope record;
  v_items jsonb;
  v_mailbox text;
begin
  if not public.tim_fix12_student_proof(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select s.prac, s.theo into v_scope from public.tim_fix12_student_scope(p_reg_id) s limit 1;
  if not found then return jsonb_build_object('ok', false, 'error', 'student_not_found'); end if;
  v_mailbox := public.tim_fix23_student_gender_scope(p_reg_id);
  select coalesce(jsonb_agg(row_json order by kind, name, subject), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'kind', 'doctor',
               'name', btrim(g.name),
               'ref', 'doc:' || md5(lower(g.email)),
               'subject', subj,
               'doctor_type', coalesce(g.doctor_type, ''),
               'ambiguous_name', (select count(*) from public.tim_google_users g2
                                   where g2.role = 'Doctor'
                                     and g2.active is distinct from false
                                     and lower(btrim(coalesce(g2.name, ''))) = lower(btrim(g.name))) > 1,
               'ref_suffix', right(md5(lower(g.email)), 4)) as row_json,
             'doctor' as kind, btrim(g.name) as name, subj as subject
        from public.tim_google_users g,
             unnest(public.tim_fix23_doctor_subjects23(g.email, g.name)) as subj
       where g.role = 'Doctor' and g.active is distinct from false
         and btrim(coalesce(g.name, '')) <> ''
         and public.tim_fix23_doctor_reach23(g.email, g.name, v_scope.prac, v_scope.theo, subj)
      union all
      select jsonb_build_object('kind', 'rep',
               'name', case v_mailbox when 'boys' then 'مندوب العيال'
                                      when 'girls' then 'مندوبة البنات'
                                      else 'المندوب' end,
               'ref', 'rep', 'subject', '', 'doctor_type', '',
               'mailbox', v_mailbox,
               'available', v_mailbox in ('boys', 'girls')) as row_json,
             'rep' as kind, 'المندوب' as name, '' as subject
    ) s;
  return v_items;
end;
$$;

-- Staff compose recipients (cell 62): students this proven staff
-- member may message. Doctor = assigned subject/groups only (with
-- his subjects), Rep = own gender, Admin/SA = oversight (labelled).
create or replace function public.tim_list_message_recipients23(
  p_kind text, p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  v_items jsonb;
  v_subjects text[] := '{}';
begin
  v_actor := public.tim_fix23_actor23(p_code);
  if v_actor is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  if p_kind = 'doctor' then
    if v_actor ->> 'kind' <> 'doctor' then
      return jsonb_build_object('ok', false, 'error', 'doctor_identity_required');
    end if;
    v_subjects := public.tim_fix23_doctor_subjects23(v_actor ->> 'email', v_actor ->> 'name');
    select coalesce(jsonb_agg(row_json order by prac_n, name), '[]'::jsonb) into v_items
      from (
        select jsonb_build_object('reg_id', st.reg_id, 'name', st.name,
                 'prac', sc.prac, 'theo', sc.theo) as row_json,
               coalesce(public.tim_fix23_prac_int(sc.prac), 99) as prac_n,
               st.name as name
          from public.tim_students st
          cross join lateral public.tim_fix12_student_scope(st.reg_id) sc
         where coalesce(st.active, true)
           and (select count(*) from public.tim_students d where d.reg_id = st.reg_id) = 1
           and exists (select 1 from unnest(v_subjects) as subj
                        where public.tim_fix23_doctor_reach23(
                                v_actor ->> 'email', v_actor ->> 'name',
                                sc.prac, sc.theo, subj))
      ) s;
    return jsonb_build_object('ok', true, 'students', v_items,
                              'subjects', to_jsonb(v_subjects), 'oversight', false);
  elsif p_kind = 'rep' then
    if v_actor ->> 'kind' = 'rep' then
      if coalesce(v_actor ->> 'scope', '') = '' then
        return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
      end if;
      select coalesce(jsonb_agg(row_json order by prac_n, name), '[]'::jsonb) into v_items
        from (
          select jsonb_build_object('reg_id', st.reg_id, 'name', st.name,
                   'prac', sc.prac, 'theo', sc.theo) as row_json,
                 coalesce(public.tim_fix23_prac_int(sc.prac), 99) as prac_n,
                 st.name as name
            from public.tim_students st
            cross join lateral public.tim_fix12_student_scope(st.reg_id) sc
           where coalesce(st.active, true)
             and (select count(*) from public.tim_students d where d.reg_id = st.reg_id) = 1
             and public.tim_fix23_student_gender_scope(st.reg_id) = (v_actor ->> 'scope')
        ) s;
      return jsonb_build_object('ok', true, 'students', v_items,
                                'subjects', '[]'::jsonb, 'oversight', false);
    end if;
    if v_actor ->> 'kind' in ('admin', 'super') then
      select coalesce(jsonb_agg(row_json order by prac_n, name), '[]'::jsonb) into v_items
        from (
          select jsonb_build_object('reg_id', st.reg_id, 'name', st.name,
                   'prac', sc.prac, 'theo', sc.theo,
                   'mailbox', public.tim_fix23_student_gender_scope(st.reg_id)) as row_json,
                 coalesce(public.tim_fix23_prac_int(sc.prac), 99) as prac_n,
                 st.name as name
            from public.tim_students st
            cross join lateral public.tim_fix12_student_scope(st.reg_id) sc
           where coalesce(st.active, true)
             and (select count(*) from public.tim_students d where d.reg_id = st.reg_id) = 1
        ) s;
      return jsonb_build_object('ok', true, 'students', v_items,
                                'subjects', '[]'::jsonb, 'oversight', true);
    end if;
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  return jsonb_build_object('ok', false, 'error', 'kind_required');
end;
$$;

-- Send (cells 61/62/64/65). Signature unchanged.
--  * student -> doctor: opaque ref token or unique name; subject is
--    "AssignedSubject" or "AssignedSubject — topic" (topic kept).
--  * student -> rep: own-gender mailbox only.
--  * doctor -> student: proven doctor, assigned subject/groups.
--  * rep/admin/super -> student: proven actor; Rep own gender,
--    Admin/SA stamped oversight. No code is ever asked.
-- Rate limit: 30 messages/hour per sender identity.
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
  v_scope record;
  v_sname text;
  v_sender_ref text;
  v_sender_email text;
  v_recipient_ref text := btrim(coalesce(p_recipient_ref, ''));
  v_recipient_email text;
  v_mailbox text;
  v_actor jsonb;
  v_doc record;
  v_subject text := btrim(coalesce(p_subject, ''));
  v_subject_base text;
  v_id uuid;
  v_recent int;
begin
  if p_sender_kind is null or p_sender_kind not in ('student', 'doctor', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'sender_required');
  end if;
  if p_recipient_kind is null or p_recipient_kind not in ('student', 'doctor', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'recipient_required');
  end if;
  if v_recipient_ref = '' then
    return jsonb_build_object('ok', false, 'error', 'recipient_required');
  end if;
  if p_sender_kind = 'student' and p_recipient_kind = 'student' then
    return jsonb_build_object('ok', false, 'error', 'student_to_student_forbidden');
  end if;
  if p_sender_kind = 'doctor' and p_recipient_kind = 'doctor' then
    return jsonb_build_object('ok', false, 'error', 'doctor_to_doctor_forbidden');
  end if;
  if p_body is null or btrim(p_body) = '' or length(btrim(p_body)) > 2000 then
    return jsonb_build_object('ok', false, 'error', 'body_required');
  end if;
  if length(v_subject) > 120 then
    return jsonb_build_object('ok', false, 'error', 'subject_too_long');
  end if;
  v_subject_base := btrim(split_part(v_subject, ' — ', 1));

  if p_sender_kind = 'student' then
    if p_sender_ref is null or btrim(p_sender_ref) = '' then
      return jsonb_build_object('ok', false, 'error', 'sender_required');
    end if;
    if (select count(*) from public.tim_students st
         where st.reg_id = btrim(p_sender_ref)) > 1 then
      return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
    end if;
    if not public.tim_fix12_student_proof(btrim(p_sender_ref), p_code) then
      return jsonb_build_object('ok', false, 'error', 'auth_required');
    end if;
    select s.prac, s.theo into v_scope
      from public.tim_fix12_student_scope(btrim(p_sender_ref)) s limit 1;
    if not found then
      return jsonb_build_object('ok', false, 'error', 'student_not_found');
    end if;
    select st.name into v_sname from public.tim_students st
     where st.reg_id = btrim(p_sender_ref) limit 1;
    select g.email into v_sender_email from public.tim_google_users g
     where g.linked_student_id = btrim(p_sender_ref) limit 1;
    v_sender_ref := btrim(p_sender_ref);
    if p_recipient_kind = 'doctor' then
      if v_subject_base = '' then
        return jsonb_build_object('ok', false, 'error', 'subject_required');
      end if;
      if v_recipient_ref like 'doc:%' then
        select g.email, g.name into v_doc from public.tim_google_users g
         where g.role = 'Doctor' and g.active is distinct from false
           and md5(lower(g.email)) = substring(v_recipient_ref from 5)
         limit 1;
      else
        if (select count(*) from public.tim_google_users g
             where g.role = 'Doctor' and g.active is distinct from false
               and lower(btrim(coalesce(g.name, ''))) = lower(v_recipient_ref)) <> 1 then
          return jsonb_build_object('ok', false, 'error', 'recipient_not_in_scope');
        end if;
        select g.email, g.name into v_doc from public.tim_google_users g
         where g.role = 'Doctor' and g.active is distinct from false
           and lower(btrim(coalesce(g.name, ''))) = lower(v_recipient_ref)
         limit 1;
      end if;
      if not found then
        return jsonb_build_object('ok', false, 'error', 'recipient_not_in_scope');
      end if;
      if not public.tim_fix23_doctor_reach23(
           v_doc.email, v_doc.name, v_scope.prac, v_scope.theo, v_subject_base) then
        return jsonb_build_object('ok', false, 'error', 'recipient_not_in_scope');
      end if;
      v_recipient_ref := btrim(v_doc.name);
      v_recipient_email := lower(v_doc.email);
    elsif p_recipient_kind = 'rep' then
      v_mailbox := public.tim_fix23_student_gender_scope(btrim(p_sender_ref));
      if v_mailbox not in ('boys', 'girls') then
        return jsonb_build_object('ok', false, 'error', 'rep_mailbox_unknown');
      end if;
      v_recipient_ref := 'rep';
    else
      return jsonb_build_object('ok', false, 'error', 'recipient_required');
    end if;

  elsif p_sender_kind = 'doctor' then
    v_actor := public.tim_fix23_actor23(p_code);
    if v_actor is null or v_actor ->> 'kind' <> 'doctor' then
      return jsonb_build_object('ok', false, 'error', 'doctor_identity_required');
    end if;
    if p_recipient_kind <> 'student' then
      return jsonb_build_object('ok', false, 'error', 'recipient_required');
    end if;
    if (select count(*) from public.tim_students st
         where st.reg_id = v_recipient_ref) > 1 then
      return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
    end if;
    select s.prac, s.theo into v_scope
      from public.tim_fix12_student_scope(v_recipient_ref) s limit 1;
    if not found then
      return jsonb_build_object('ok', false, 'error', 'student_not_found');
    end if;
    if v_subject_base = '' then
      return jsonb_build_object('ok', false, 'error', 'subject_required');
    end if;
    if not public.tim_fix23_doctor_reach23(
         v_actor ->> 'email', v_actor ->> 'name',
         v_scope.prac, v_scope.theo, v_subject_base) then
      return jsonb_build_object('ok', false, 'error', 'recipient_not_in_scope');
    end if;
    v_sender_ref := btrim(v_actor ->> 'name');
    v_sname := v_sender_ref;
    v_sender_email := nullif(lower(coalesce(v_actor ->> 'email', '')), '');

  else -- rep mailbox sender (Rep / Admin / Super Admin oversight)
    if p_recipient_kind <> 'student' then
      return jsonb_build_object('ok', false, 'error', 'recipient_required');
    end if;
    if (select count(*) from public.tim_students st
         where st.reg_id = v_recipient_ref) > 1 then
      return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
    end if;
    if not exists (select 1 from public.tim_students st
                    where st.reg_id = v_recipient_ref) then
      return jsonb_build_object('ok', false, 'error', 'student_not_found');
    end if;
    v_actor := public.tim_fix23_actor23(p_code);
    if v_actor is not null and v_actor ->> 'kind' = 'rep' then
      if coalesce(v_actor ->> 'scope', '') = '' then
        return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
      end if;
      if public.tim_fix23_student_gender_scope(v_recipient_ref)
           <> (v_actor ->> 'scope') then
        return jsonb_build_object('ok', false, 'error', 'recipient_not_in_scope');
      end if;
      v_mailbox := v_actor ->> 'scope';
      v_sname := v_actor ->> 'name';
      v_sender_email := lower(v_actor ->> 'email');
    elsif v_actor is not null and v_actor ->> 'kind' in ('admin', 'super') then
      v_mailbox := public.tim_fix23_student_gender_scope(v_recipient_ref);
      if v_mailbox not in ('boys', 'girls') then v_mailbox := null; end if;
      v_sname := 'الإدارة (إشراف)';
      v_sender_email := nullif(lower(coalesce(v_actor ->> 'email', '')), '');
    else
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
    v_sender_ref := 'rep';
  end if;

  select count(*) into v_recent from public.tim_messages m
   where m.sender_kind = p_sender_kind
     and ((v_sender_email is not null and lower(coalesce(m.sender_email, '')) = v_sender_email)
          or (v_sender_email is null and m.sender_ref = v_sender_ref))
     and m.created_at > now() - interval '1 hour';
  if v_recent >= 30 then
    return jsonb_build_object('ok', false, 'error', 'rate_limited');
  end if;

  insert into public.tim_messages
    (sender_kind, sender_ref, sender_name, recipient_kind,
     recipient_ref, subject, body, mailbox, sender_email, recipient_email)
  values
    (p_sender_kind, v_sender_ref, coalesce(v_sname, v_sender_ref),
     p_recipient_kind, v_recipient_ref,
     v_subject, btrim(p_body), v_mailbox, v_sender_email, v_recipient_email)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'mailbox', v_mailbox,
    'verified', exists (select 1 from public.tim_messages m where m.id = v_id));
end;
$$;

-- List (cells 62-65). Signature unchanged; rows carry ref_key for
-- same-name disambiguation and total_count for honest truncation.
-- Listing NEVER marks anything read.
create or replace function public.tim_list_my_messages(
  p_kind text, p_ref text, p_code text, p_reg_id text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  v_reader text;
  v_items jsonb;
  v_email text;
  v_name text;
  v_name_unique boolean;
begin
  if p_kind = 'student' then
    if p_reg_id is null or btrim(p_reg_id) = '' then p_reg_id := p_ref; end if;
    if p_reg_id is null or btrim(p_reg_id) = '' then
      return jsonb_build_object('ok', false, 'error', 'auth_required');
    end if;
    if not public.tim_fix12_student_proof(btrim(p_reg_id), p_code) then
      return jsonb_build_object('ok', false, 'error', 'auth_required');
    end if;
    v_reader := 'student:' || btrim(p_reg_id);
    select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      into v_items
      from (
        select jsonb_build_object(
                 'id', m.id, 'sender_kind', m.sender_kind,
                 'sender_ref', m.sender_ref, 'sender_name', m.sender_name,
                 'sender_ref_key', case when m.sender_email is not null
                                        then md5(lower(m.sender_email)) else '' end,
                 'recipient_kind', m.recipient_kind,
                 'recipient_ref', m.recipient_ref,
                 'recipient_ref_key', case when m.recipient_email is not null
                                           then md5(lower(m.recipient_email)) else '' end,
                 'subject', m.subject, 'body', m.body,
                 'mailbox', m.mailbox,
                 'read_at', coalesce(r.read_at,
                   case when m.recipient_kind = 'student' then m.read_at end),
                 'unread', (m.recipient_kind = 'student'
                            and r.read_at is null and m.read_at is null),
                 'created_at', m.created_at,
                 'total_count', count(*) over ()
               ) as row_json, m.created_at as created_at
          from public.tim_messages m
          left join public.tim_message_reads r
            on r.message_id = m.id and r.reader_key = v_reader
         where (m.sender_kind = 'student' and m.sender_ref = btrim(p_reg_id))
            or (m.recipient_kind = 'student' and m.recipient_ref = btrim(p_reg_id))
         order by m.created_at desc
         limit 200
      ) s;
    return v_items;

  elsif p_kind = 'doctor' then
    v_actor := public.tim_fix23_actor23(p_code);
    if v_actor is null or v_actor ->> 'kind' <> 'doctor' then
      return jsonb_build_object('ok', false, 'error', 'doctor_identity_required');
    end if;
    v_email := lower(coalesce(v_actor ->> 'email', ''));
    v_name := btrim(coalesce(v_actor ->> 'name', ''));
    v_name_unique := (select count(*) from public.tim_google_users g
                       where g.role = 'Doctor' and g.active is distinct from false
                         and lower(btrim(coalesce(g.name, ''))) = lower(v_name)) = 1;
    v_reader := 'doctor:' || case when v_email <> '' then v_email else v_name end;
    select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      into v_items
      from (
        select jsonb_build_object(
                 'id', m.id, 'sender_kind', m.sender_kind,
                 'sender_ref', m.sender_ref, 'sender_name', m.sender_name,
                 'sender_ref_key', case when m.sender_email is not null
                                        then md5(lower(m.sender_email)) else '' end,
                 'recipient_kind', m.recipient_kind,
                 'recipient_ref', m.recipient_ref,
                 'recipient_ref_key', case when m.recipient_email is not null
                                           then md5(lower(m.recipient_email)) else '' end,
                 'subject', m.subject, 'body', m.body,
                 'mailbox', m.mailbox,
                 'read_at', coalesce(r.read_at,
                   case when m.recipient_kind = 'doctor' then m.read_at end),
                 'unread', (m.recipient_kind = 'doctor'
                            and r.read_at is null and m.read_at is null),
                 'created_at', m.created_at,
                 'total_count', count(*) over ()
               ) as row_json, m.created_at as created_at
          from public.tim_messages m
          left join public.tim_message_reads r
            on r.message_id = m.id and r.reader_key = v_reader
         where (m.sender_kind = 'doctor' and (
                  (v_email <> '' and lower(coalesce(m.sender_email, '')) = v_email)
                  or (m.sender_email is null and v_name_unique
                      and lower(btrim(m.sender_ref)) = lower(v_name))))
            or (m.recipient_kind = 'doctor' and (
                  (v_email <> '' and lower(coalesce(m.recipient_email, '')) = v_email)
                  or (m.recipient_email is null and v_name_unique
                      and lower(btrim(m.recipient_ref)) = lower(v_name))))
         order by m.created_at desc
         limit 200
      ) s;
    return v_items;

  elsif p_kind = 'rep' then
    v_actor := public.tim_fix23_actor23(p_code);
    if v_actor is not null and v_actor ->> 'kind' = 'rep' then
      if coalesce(v_actor ->> 'scope', '') = '' then
        return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
      end if;
      v_reader := 'rep:' || (v_actor ->> 'email');
      select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
        into v_items
        from (
          select jsonb_build_object(
                   'id', m.id, 'sender_kind', m.sender_kind,
                   'sender_ref', m.sender_ref, 'sender_name', m.sender_name,
                   'sender_ref_key', case when m.sender_email is not null
                                          then md5(lower(m.sender_email)) else '' end,
                   'recipient_kind', m.recipient_kind,
                   'recipient_ref', m.recipient_ref,
                   'recipient_ref_key', '',
                   'subject', m.subject, 'body', m.body,
                   'mailbox', m.mailbox, 'oversight', false,
                   'read_at', r.read_at,
                   'unread', (m.recipient_kind = 'rep' and r.read_at is null),
                   'created_at', m.created_at,
                   'total_count', count(*) over ()
                 ) as row_json, m.created_at as created_at
            from public.tim_messages m
            left join public.tim_message_reads r
              on r.message_id = m.id and r.reader_key = v_reader
           where (m.recipient_kind = 'rep' or m.sender_kind = 'rep')
             and m.mailbox = (v_actor ->> 'scope')
           order by m.created_at desc
           limit 200
        ) s;
      return v_items;
    end if;
    if v_actor is null or v_actor ->> 'kind' not in ('admin', 'super') then
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
    v_reader := 'admin-oversight';
    select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      into v_items
      from (
        select jsonb_build_object(
                 'id', m.id, 'sender_kind', m.sender_kind,
                 'sender_ref', m.sender_ref, 'sender_name', m.sender_name,
                 'sender_ref_key', case when m.sender_email is not null
                                        then md5(lower(m.sender_email)) else '' end,
                 'recipient_kind', m.recipient_kind,
                 'recipient_ref', m.recipient_ref,
                 'recipient_ref_key', '',
                 'subject', m.subject, 'body', m.body,
                 'mailbox', m.mailbox, 'oversight', true,
                 'read_at', r.read_at,
                 'unread', (m.recipient_kind = 'rep' and r.read_at is null),
                 'created_at', m.created_at,
                 'total_count', count(*) over ()
               ) as row_json, m.created_at as created_at
          from public.tim_messages m
          left join public.tim_message_reads r
            on r.message_id = m.id and r.reader_key = v_reader
         where m.recipient_kind = 'rep' or m.sender_kind = 'rep'
         order by m.created_at desc
         limit 200
      ) s;
    return v_items;
  end if;
  return jsonb_build_object('ok', false, 'error', 'kind_required');
end;
$$;

-- Explicit mark-read for one opened thread (per-reader, cell 65).
create or replace function public.tim_mark_my_messages_read(
  p_kind text, p_ref text, p_code text, p_reg_id text,
  p_other_kind text, p_other_ref text, p_subject text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb;
  v_reader text;
  v_n int;
  v_email text;
  v_name text;
  v_name_unique boolean;
begin
  if p_kind = 'student' then
    if p_reg_id is null or btrim(p_reg_id) = '' then p_reg_id := p_ref; end if;
    if not public.tim_fix12_student_proof(btrim(coalesce(p_reg_id, '')), p_code) then
      return jsonb_build_object('ok', false, 'error', 'auth_required');
    end if;
    v_reader := 'student:' || btrim(p_reg_id);
    insert into public.tim_message_reads (message_id, reader_key)
    select m.id, v_reader from public.tim_messages m
     where m.recipient_kind = 'student'
       and m.recipient_ref = btrim(p_reg_id)
       and m.sender_kind = p_other_kind
       and m.sender_ref = btrim(coalesce(p_other_ref, ''))
       and coalesce(m.subject, '') = coalesce(p_subject, '')
    on conflict (message_id, reader_key) do nothing;
  elsif p_kind = 'doctor' then
    v_actor := public.tim_fix23_actor23(p_code);
    if v_actor is null or v_actor ->> 'kind' <> 'doctor' then
      return jsonb_build_object('ok', false, 'error', 'doctor_identity_required');
    end if;
    v_email := lower(coalesce(v_actor ->> 'email', ''));
    v_name := btrim(coalesce(v_actor ->> 'name', ''));
    v_name_unique := (select count(*) from public.tim_google_users g
                       where g.role = 'Doctor' and g.active is distinct from false
                         and lower(btrim(coalesce(g.name, ''))) = lower(v_name)) = 1;
    v_reader := 'doctor:' || case when v_email <> '' then v_email else v_name end;
    insert into public.tim_message_reads (message_id, reader_key)
    select m.id, v_reader from public.tim_messages m
     where m.recipient_kind = 'doctor'
       and ((v_email <> '' and lower(coalesce(m.recipient_email, '')) = v_email)
            or (m.recipient_email is null and v_name_unique
                and lower(btrim(m.recipient_ref)) = lower(v_name)))
       and m.sender_kind = p_other_kind
       and m.sender_ref = btrim(coalesce(p_other_ref, ''))
       and coalesce(m.subject, '') = coalesce(p_subject, '')
    on conflict (message_id, reader_key) do nothing;
  elsif p_kind = 'rep' then
    v_actor := public.tim_fix23_actor23(p_code);
    if v_actor is not null and v_actor ->> 'kind' = 'rep' then
      if coalesce(v_actor ->> 'scope', '') = '' then
        return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
      end if;
      v_reader := 'rep:' || (v_actor ->> 'email');
      insert into public.tim_message_reads (message_id, reader_key)
      select m.id, v_reader from public.tim_messages m
       where m.recipient_kind = 'rep'
         and m.mailbox = (v_actor ->> 'scope')
         and m.sender_kind = p_other_kind
         and m.sender_ref = btrim(coalesce(p_other_ref, ''))
         and coalesce(m.subject, '') = coalesce(p_subject, '')
      on conflict (message_id, reader_key) do nothing;
    elsif v_actor is not null and v_actor ->> 'kind' in ('admin', 'super') then
      v_reader := 'admin-oversight';
      insert into public.tim_message_reads (message_id, reader_key)
      select m.id, v_reader from public.tim_messages m
       where m.recipient_kind = 'rep'
         and m.sender_kind = p_other_kind
         and m.sender_ref = btrim(coalesce(p_other_ref, ''))
         and coalesce(m.subject, '') = coalesce(p_subject, '')
      on conflict (message_id, reader_key) do nothing;
    else
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
  else
    return jsonb_build_object('ok', false, 'error', 'kind_required');
  end if;
  get diagnostics v_n = row_count;
  return jsonb_build_object('ok', true, 'marked', v_n, 'reader', v_reader);
end;
$$;

-- Delete / moderate one message (cell 63). Own sent message: the
-- sender. Staff moderation: Doctor own thread, Rep own mailbox,
-- Admin/SA oversight (any, audited). A student cannot delete an
-- incoming message — the report path below is for that.
create or replace function public.tim_delete_message23(
  p_kind text, p_code text, p_reg_id text, p_message_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  m record;
  v_actor jsonb;
  v_moderate boolean := false;
  v_email text;
  v_name text;
  v_name_unique boolean;
begin
  select * into m from public.tim_messages where id = p_message_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if p_kind = 'student' then
    if not public.tim_fix12_student_proof(btrim(coalesce(p_reg_id, '')), p_code) then
      return jsonb_build_object('ok', false, 'error', 'auth_required');
    end if;
    if not (m.sender_kind = 'student' and m.sender_ref = btrim(p_reg_id)) then
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
    v_actor := jsonb_build_object('role', 'Student', 'name', m.sender_name, 'email', '');
  else
    v_actor := public.tim_fix23_actor23(p_code);
    if v_actor is null then
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
    if v_actor ->> 'kind' in ('admin', 'super') then
      v_moderate := true;
    elsif v_actor ->> 'kind' = 'rep' then
      if coalesce(v_actor ->> 'scope', '') = '' then
        return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
      end if;
      if not ((m.recipient_kind = 'rep' or m.sender_kind = 'rep')
              and m.mailbox = (v_actor ->> 'scope')) then
        return jsonb_build_object('ok', false, 'error', 'forbidden');
      end if;
      v_moderate := not (m.sender_kind = 'rep'
        and lower(coalesce(m.sender_email, '')) = lower(v_actor ->> 'email'));
    elsif v_actor ->> 'kind' = 'doctor' then
      v_email := lower(coalesce(v_actor ->> 'email', ''));
      v_name := btrim(coalesce(v_actor ->> 'name', ''));
      v_name_unique := (select count(*) from public.tim_google_users g
                         where g.role = 'Doctor' and g.active is distinct from false
                           and lower(btrim(coalesce(g.name, ''))) = lower(v_name)) = 1;
      if not (
        (m.sender_kind = 'doctor' and ((v_email <> '' and lower(coalesce(m.sender_email, '')) = v_email)
          or (m.sender_email is null and v_name_unique and lower(btrim(m.sender_ref)) = lower(v_name))))
        or (m.recipient_kind = 'doctor' and ((v_email <> '' and lower(coalesce(m.recipient_email, '')) = v_email)
          or (m.recipient_email is null and v_name_unique and lower(btrim(m.recipient_ref)) = lower(v_name))))
      ) then
        return jsonb_build_object('ok', false, 'error', 'forbidden');
      end if;
      v_moderate := not (m.sender_kind = 'doctor'
        and v_email <> '' and lower(coalesce(m.sender_email, '')) = v_email);
    else
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
  end if;
  delete from public.tim_messages where id = p_message_id;
  perform public.tim_fix23_audit23(v_actor,
    case when v_moderate then 'MESSAGE_MODERATE_DELETE' else 'MESSAGE_DELETE_OWN' end,
    'message ' || p_message_id::text || ' ' || m.sender_kind || '->' || m.recipient_kind
      || coalesce(' mailbox ' || m.mailbox, ''));
  return jsonb_build_object('ok', true, 'moderated', v_moderate,
    'verified_gone', not exists (select 1 from public.tim_messages where id = p_message_id));
end;
$$;

-- Report an incoming message (cell 63). Student reports doctor/rep,
-- doctor reports student, rep reports student. Reports are read by
-- Admin/SA; a doctor's report about a student is also read by that
-- gender's Rep. The reported party never sees the report.
create or replace function public.tim_report_message23(
  p_kind text, p_code text, p_reg_id text, p_message_id uuid, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  m record;
  v_actor jsonb;
  v_reporter_ref text;
  v_reporter_email text;
begin
  select * into m from public.tim_messages where id = p_message_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if p_kind = 'student' then
    if not public.tim_fix12_student_proof(btrim(coalesce(p_reg_id, '')), p_code) then
      return jsonb_build_object('ok', false, 'error', 'auth_required');
    end if;
    if not (m.recipient_kind = 'student' and m.recipient_ref = btrim(p_reg_id)) then
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
    v_reporter_ref := btrim(p_reg_id);
    select g.email into v_reporter_email from public.tim_google_users g
     where g.linked_student_id = v_reporter_ref limit 1;
  else
    v_actor := public.tim_fix23_actor23(p_code);
    if v_actor is null or v_actor ->> 'kind' not in ('doctor', 'rep') then
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
    if v_actor ->> 'kind' = 'doctor' then
      if not (m.recipient_kind = 'doctor'
              and lower(coalesce(m.recipient_email, '')) = lower(coalesce(v_actor ->> 'email', ''))) then
        return jsonb_build_object('ok', false, 'error', 'forbidden');
      end if;
      v_reporter_ref := btrim(v_actor ->> 'name');
    else
      if coalesce(v_actor ->> 'scope', '') = '' then
        return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
      end if;
      if not (m.recipient_kind = 'rep' and m.mailbox = (v_actor ->> 'scope')) then
        return jsonb_build_object('ok', false, 'error', 'forbidden');
      end if;
      v_reporter_ref := 'rep';
    end if;
    v_reporter_email := nullif(lower(coalesce(v_actor ->> 'email', '')), '');
  end if;
  insert into public.tim_message_reports
    (message_id, reporter_kind, reporter_ref, reporter_email, reason)
  values (p_message_id, p_kind, v_reporter_ref, v_reporter_email,
          left(btrim(coalesce(p_reason, '')), 500))
  on conflict (message_id, reporter_kind, reporter_ref) do nothing;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'already_reported');
  end if;
  return jsonb_build_object('ok', true, 'reported', true);
end;
$$;

-- Scoped report inbox + resolve (cell 63).
create or replace function public.tim_list_message_reports23(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_items jsonb;
begin
  if v_actor is null or v_actor ->> 'kind' not in ('admin', 'super', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_actor ->> 'kind' = 'rep' and coalesce(v_actor ->> 'scope', '') = '' then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id', r.id, 'message_id', r.message_id,
               'reporter_kind', r.reporter_kind,
               'reason', r.reason, 'status', r.status,
               'created_at', r.created_at,
               'sender_kind', m.sender_kind, 'sender_name', m.sender_name,
               'recipient_kind', m.recipient_kind,
               'subject', m.subject, 'body', m.body,
               'mailbox', m.mailbox) as row_json,
             r.created_at as created_at
        from public.tim_message_reports r
        join public.tim_messages m on m.id = r.message_id
       where r.status = 'open'
         and (v_actor ->> 'kind' in ('admin', 'super')
              or (r.reporter_kind = 'doctor'
                  and public.tim_fix23_student_gender_scope(m.sender_ref) = (v_actor ->> 'scope')))
       order by r.created_at desc
       limit 100
    ) s;
  return jsonb_build_object('ok', true, 'reports', v_items, 'oversight',
                            v_actor ->> 'kind' in ('admin', 'super'));
end;
$$;

create or replace function public.tim_resolve_message_report23(
  p_code text, p_report_id uuid, p_action text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  r record;
  m record;
begin
  if v_actor is null or v_actor ->> 'kind' not in ('admin', 'super', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if p_action not in ('dismiss', 'delete_message') then
    return jsonb_build_object('ok', false, 'error', 'bad_action');
  end if;
  select * into r from public.tim_message_reports where id = p_report_id;
  if not found or r.status <> 'open' then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  select * into m from public.tim_messages where id = r.message_id;
  if v_actor ->> 'kind' = 'rep' then
    if coalesce(v_actor ->> 'scope', '') = ''
       or r.reporter_kind <> 'doctor'
       or public.tim_fix23_student_gender_scope(m.sender_ref) <> (v_actor ->> 'scope') then
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
  end if;
  if p_action = 'delete_message' then
    delete from public.tim_messages where id = r.message_id;
    -- The report row cascades with the message; audit is the record.
    perform public.tim_fix23_audit23(v_actor, 'MESSAGE_REPORT_DELETE',
      'report ' || p_report_id::text || ' message ' || r.message_id::text);
    return jsonb_build_object('ok', true, 'action', p_action,
      'verified_gone', not exists (select 1 from public.tim_messages where id = r.message_id));
  end if;
  update public.tim_message_reports
     set status = 'dismissed', resolved_at = now(),
         resolved_by = coalesce(v_actor ->> 'email', v_actor ->> 'role')
   where id = p_report_id;
  perform public.tim_fix23_audit23(v_actor, 'MESSAGE_REPORT_DISMISS',
    'report ' || p_report_id::text);
  return jsonb_build_object('ok', true, 'action', p_action);
end;
$$;

grant execute on function public.tim_list_my_contacts(text, text) to anon, authenticated;
grant execute on function public.tim_list_message_recipients23(text, text) to anon, authenticated;
grant execute on function public.tim_send_message(text, text, text, text, text, text, text) to anon, authenticated;
grant execute on function public.tim_list_my_messages(text, text, text, text) to anon, authenticated;
grant execute on function public.tim_mark_my_messages_read(text, text, text, text, text, text, text) to anon, authenticated;
grant execute on function public.tim_delete_message23(text, text, text, uuid) to anon, authenticated;
grant execute on function public.tim_report_message23(text, text, text, uuid, text) to anon, authenticated;
grant execute on function public.tim_list_message_reports23(text) to anon, authenticated;
grant execute on function public.tim_resolve_message_report23(text, uuid, text) to anon, authenticated;

-- ---------------------------------------------------------------------
-- 3) Users (cells 66-68)
-- ---------------------------------------------------------------------

-- Rep student save core (cell 66). One transaction: google row +
-- roster name/groups. Own-gender linked students only; creating
-- requires an own-gender roster link; unlinking is refused (Admin/
-- SA only); role/active can never change here; scopeless = nothing.
create or replace function public.tim_fix23_rep_save_student_core23(
  p_actor jsonb, p_row jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text := lower(btrim(coalesce(p_row ->> 'email', '')));
  v_prev public.tim_google_users%rowtype;
  v_has_prev boolean := false;
  v_link text;
  v_name text;
  v_scope text := coalesce(p_actor ->> 'scope', '');
  v_roster record;
  v_prac text;
  v_theo text;
  v_saved public.tim_google_users%rowtype;
begin
  if p_actor is null or p_actor ->> 'kind' <> 'rep' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_scope not in ('boys', 'girls') then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return jsonb_build_object('ok', false, 'error', 'email_required');
  end if;
  if coalesce(nullif(btrim(coalesce(p_row ->> 'role', '')), ''), 'Student') <> 'Student' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if (select count(*) from public.tim_google_users g where lower(g.email) = v_email) > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_email');
  end if;
  select * into v_prev from public.tim_google_users where lower(email) = v_email;
  v_has_prev := found;
  if v_has_prev and v_prev.role <> 'Student' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if p_row ? 'linked_student_id' then
    v_link := nullif(btrim(coalesce(p_row ->> 'linked_student_id', '')), '');
  else
    v_link := v_prev.linked_student_id;
  end if;
  -- A Rep never unlinks and never creates an unlinked account:
  -- without a roster link the gender cannot be proven.
  if v_link is null then
    return jsonb_build_object('ok', false, 'error',
      case when v_has_prev and v_prev.linked_student_id is not null
           then 'rep_unlink_forbidden' else 'rep_scope_mismatch' end);
  end if;
  if v_has_prev and v_prev.linked_student_id is not null
     and public.tim_fix23_student_gender_scope(v_prev.linked_student_id) <> v_scope then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
  end if;
  if (select count(*) from public.tim_students st where st.reg_id = v_link) > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
  end if;
  select st.reg_id, st.name, st.gender, st.prac_group, st.group_name, st.theo_group
    into v_roster from public.tim_students st where st.reg_id = v_link;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'student_not_found');
  end if;
  if public.tim_fix23_student_gender_scope(v_link) <> v_scope then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
  end if;
  if exists (select 1 from public.tim_google_users g
              where g.linked_student_id = v_link and lower(g.email) <> v_email) then
    return jsonb_build_object('ok', false, 'error', 'regid_taken');
  end if;
  if v_link is distinct from v_prev.linked_student_id
     and exists (select 1 from public.tim_google_users g
                  where g.linked_student_id = v_link
                    and coalesce(btrim(g.personal_code_hash), '') <> '') then
    return jsonb_build_object('ok', false, 'error', 'code_protected');
  end if;
  v_name := nullif(btrim(coalesce(p_row ->> 'name', '')), '');
  if v_name is null then v_name := coalesce(v_prev.name, v_roster.name); end if;
  -- Optional roster group edit, gender-consistent or refused whole.
  v_prac := nullif(btrim(coalesce(p_row ->> 'prac_group', '')), '');
  v_theo := upper(nullif(btrim(coalesce(p_row ->> 'theo_group', '')), ''));
  if v_prac is not null and public.tim_fix23_prac_int(v_prac) is null then
    return jsonb_build_object('ok', false, 'error', 'bad_group');
  end if;
  if v_theo is not null and v_theo not in ('A', 'B') then
    return jsonb_build_object('ok', false, 'error', 'bad_group');
  end if;
  if v_scope = 'girls' and ((v_theo is not null and v_theo <> 'A')
      or (v_prac is not null and public.tim_fix23_prac_int(v_prac) not between 1 and 9)) then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
  end if;
  if v_scope = 'boys' and ((v_theo is not null and v_theo <> 'B')
      or (v_prac is not null and public.tim_fix23_prac_int(v_prac) not between 10 and 19)) then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
  end if;

  if v_has_prev then
    update public.tim_google_users
       set name = v_name, linked_student_id = v_link, updated_at = now()
     where lower(email) = v_email
     returning * into v_saved;
  else
    insert into public.tim_google_users
      (email, role, subject, name, active, linked_student_id, updated_at)
    values (v_email, 'Student', null, v_name, true, v_link, now())
    returning * into v_saved;
  end if;
  -- Name/group edits persist on the roster too (same transaction),
  -- so the student's own page shows them — never a fake name edit.
  update public.tim_students
     set name = v_name,
         prac_group = case when v_prac is not null
                           then public.tim_fix23_prac_int(v_prac)::text
                           else prac_group end,
         group_name = case when v_prac is not null
                           then public.tim_fix23_prac_int(v_prac)::text
                           else group_name end,
         theo_group = case when v_theo is not null
                           then case v_theo when 'A' then 'Group A – البنات'
                                            else 'Group B – العيال' end
                           else theo_group end,
         updated_at = now()
   where reg_id = v_link;
  perform public.tim_fix23_audit23(p_actor, 'REP_SAVE_STUDENT',
    v_email || ' reg ' || v_link);
  return jsonb_build_object('ok', true, 'email', v_email,
    'created', not v_has_prev, 'verified', true,
    'row', jsonb_build_object(
      'email', v_saved.email, 'role', 'Student',
      'subject', coalesce(v_saved.subject, ''),
      'name', coalesce(v_saved.name, ''),
      'active', v_saved.active,
      'linked_student_id', v_saved.linked_student_id,
      'job_number', coalesce(v_saved.job_number, ''),
      'job_verified_at', v_saved.job_verified_at,
      'doctor_type', coalesce(v_saved.doctor_type, ''),
      'prac_group', coalesce(v_saved.prac_group, ''),
      'theo_groups', coalesce(v_saved.theo_groups, ''),
      'rep_scope', coalesce(v_saved.rep_scope, '')));
end;
$$;
revoke execute on function public.tim_fix23_rep_save_student_core23(jsonb, jsonb)
  from public, anon, authenticated;

-- JWT wrapper (existing signature) + device-token wrapper (new):
-- a saved Rep session never re-types anything.
create or replace function public.tim_rep_save_student_jwt(p_row jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_rep jsonb := public.tim_fix23_rep_identity();
begin
  if v_rep is null then
    return jsonb_build_object('ok', false, 'error',
      'not authorized: a Representative Google sign-in is required');
  end if;
  return public.tim_fix23_rep_save_student_core23(
    jsonb_build_object('kind', 'rep', 'role', 'Representative',
      'email', v_rep ->> 'email', 'name', v_rep ->> 'name',
      'scope', coalesce(v_rep ->> 'scope', '')), p_row);
end;
$$;

create or replace function public.tim_rep_save_student23(p_code text, p_row jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  return public.tim_fix23_rep_save_student_core23(
    public.tim_fix23_actor23(p_code), p_row);
end;
$$;
grant execute on function public.tim_rep_save_student_jwt(jsonb) to anon, authenticated;
grant execute on function public.tim_rep_save_student23(text, jsonb) to anon, authenticated;

-- Admin/SA upsert (cells 67/68). Proven actor (shared code, device
-- token, or Google Admin JWT); Rep writes go through the Rep RPC.
-- Validation is whole-row: any refusal saves nothing.
create or replace function public.tim_google_admin_upsert(
  p_code text, p_row jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_email text := lower(btrim(coalesce(p_row ->> 'email', '')));
  v_prev public.tim_google_users%rowtype;
  v_saved public.tim_google_users%rowtype;
  v_has_prev boolean := false;
  v_role text;
  v_new_role text;
  v_final_role text;
  v_link text;
  v_job text;
  v_scope text;
  v_name text;
  v_subject text;
  v_doctor_type text;
  v_prac text;
  v_theo text;
  v_active boolean;
begin
  if v_actor is null or v_actor ->> 'kind' not in ('super', 'admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return jsonb_build_object('ok', false, 'error', 'email_required');
  end if;
  if (select count(*) from public.tim_google_users g where lower(g.email) = v_email) > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_email');
  end if;
  select * into v_prev from public.tim_google_users where lower(email) = v_email;
  v_has_prev := found;
  v_role := coalesce(v_prev.role, 'Student');
  v_new_role := nullif(btrim(coalesce(p_row ->> 'role', '')), '');
  if v_new_role = 'Super Admin' then
    return jsonb_build_object('ok', false, 'error', 'no_google_super_admin');
  end if;
  if v_new_role is not null and v_new_role not in ('Student', 'Representative', 'Doctor', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'bad_role');
  end if;
  v_final_role := coalesce(v_new_role, v_role);
  -- Self-lockout first: nobody demotes/deactivates their own
  -- proven row (named honestly, not a generic forbidden).
  if lower(coalesce(v_actor ->> 'email', '')) = v_email
     and (v_final_role <> v_role
          or (p_row ? 'active' and (p_row ->> 'active') in ('false', 'f'))) then
    return jsonb_build_object('ok', false, 'error', 'self_lockout');
  end if;
  if not public.tim_admin_can_manage(v_actor ->> 'role', v_role, v_new_role) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- Active: omitted preserves; explicit must be a real boolean.
  if p_row ? 'active' then
    if jsonb_typeof(p_row -> 'active') = 'boolean' then
      v_active := (p_row ->> 'active')::boolean;
    elsif (p_row ->> 'active') in ('true', 'false') then
      v_active := (p_row ->> 'active')::boolean;
    else
      return jsonb_build_object('ok', false, 'error', 'bad_active');
    end if;
  else
    v_active := coalesce(v_prev.active, true);
  end if;
  v_name := nullif(btrim(coalesce(p_row ->> 'name', '')), '');
  if v_name is null then v_name := v_prev.name; end if;
  if v_final_role in ('Doctor', 'Representative', 'Admin')
     and coalesce(btrim(v_name), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'name_required');
  end if;
  -- Rep scope: required for a Rep, one ACTIVE seat per gender.
  if p_row ? 'rep_scope' then
    v_scope := nullif(btrim(coalesce(p_row ->> 'rep_scope', '')), '');
  else
    v_scope := v_prev.rep_scope;
  end if;
  if v_final_role = 'Representative' then
    if v_scope is null or v_scope not in ('boys', 'girls') then
      return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
    end if;
    if v_active and exists (select 1 from public.tim_google_users g
                             where g.role = 'Representative'
                               and g.rep_scope = v_scope
                               and g.active is distinct from false
                               and lower(g.email) <> v_email) then
      return jsonb_build_object('ok', false, 'error', 'rep_scope_taken');
    end if;
  else
    v_scope := null;
  end if;
  -- Link: omitted preserves, explicit empty clears. Doctor/Admin
  -- rows never carry a student link.
  if p_row ? 'linked_student_id' then
    v_link := nullif(btrim(coalesce(p_row ->> 'linked_student_id', '')), '');
  else
    v_link := v_prev.linked_student_id;
  end if;
  if v_final_role in ('Doctor', 'Admin') then v_link := null; end if;
  if v_link is not null then
    if (select count(*) from public.tim_students st where st.reg_id = v_link) > 1 then
      return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
    end if;
    if not exists (select 1 from public.tim_students st where st.reg_id = v_link) then
      return jsonb_build_object('ok', false, 'error', 'student_not_found');
    end if;
    if exists (select 1 from public.tim_google_users g
                where g.linked_student_id = v_link and lower(g.email) <> v_email) then
      return jsonb_build_object('ok', false, 'error', 'regid_taken');
    end if;
    if v_link is distinct from v_prev.linked_student_id
       and exists (select 1 from public.tim_google_users g
                    where g.linked_student_id = v_link
                      and coalesce(btrim(g.personal_code_hash), '') <> '') then
      return jsonb_build_object('ok', false, 'error', 'code_protected');
    end if;
    if v_final_role = 'Representative'
       and public.tim_fix23_student_gender_scope(v_link) <> v_scope then
      return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
    end if;
  end if;
  -- Doctor assignment: subject + job + type + groups, canonical.
  if p_row ? 'job_number' then
    v_job := nullif(regexp_replace(btrim(coalesce(p_row ->> 'job_number', '')), '[\s-]', '', 'g'), '');
  else
    v_job := v_prev.job_number;
  end if;
  if v_final_role = 'Doctor' then
    v_subject := nullif(regexp_replace(btrim(coalesce(
      case when p_row ? 'subject' then p_row ->> 'subject' else v_prev.subject end, '')),
      '\s+', ' ', 'g'), '');
    if v_subject is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_subject_required');
    end if;
    if v_job is null then
      return jsonb_build_object('ok', false, 'error', 'job_number_required');
    end if;
    if exists (select 1 from public.tim_google_users g
                where g.job_number is not null
                  and regexp_replace(g.job_number, '[\s-]', '', 'g') = v_job
                  and lower(g.email) <> v_email) then
      return jsonb_build_object('ok', false, 'error', 'job_number_taken');
    end if;
    v_doctor_type := nullif(btrim(coalesce(
      case when p_row ? 'doctor_type' then p_row ->> 'doctor_type'
           else v_prev.doctor_type end, '')), '');
    if v_doctor_type not in ('prac', 'theo') then
      return jsonb_build_object('ok', false, 'error', 'doctor_type_required');
    end if;
    if v_doctor_type = 'prac' then
      v_prac := public.tim_fix23_canon_groups23('prac',
        case when p_row ? 'prac_group' then p_row ->> 'prac_group'
             else v_prev.prac_group end);
      if v_prac is null then
        return jsonb_build_object('ok', false, 'error', 'doctor_groups_required');
      end if;
      v_theo := null;
    else
      v_theo := public.tim_fix23_canon_groups23('theo',
        case when p_row ? 'theo_groups' then p_row ->> 'theo_groups'
             else v_prev.theo_groups end);
      if v_theo is null then
        return jsonb_build_object('ok', false, 'error', 'doctor_groups_required');
      end if;
      v_prac := null;
    end if;
  else
    v_subject := null; v_job := null; v_doctor_type := null;
    v_prac := null; v_theo := null;
  end if;

  insert into public.tim_google_users
    (email, role, subject, name, active, linked_student_id,
     first_seen, last_seen, code_changed_at, job_number,
     job_verified_at, doctor_type, prac_group, theo_groups, rep_scope,
     unlinked_at, updated_at)
  values
    (v_email, v_final_role, v_subject, v_name, v_active, v_link,
     coalesce(v_prev.first_seen, now()),
     v_prev.last_seen,
     v_prev.code_changed_at,
     v_job,
     case when v_job is distinct from v_prev.job_number then null
          else v_prev.job_verified_at end,
     v_doctor_type, v_prac, v_theo, v_scope,
     case when v_link is null and v_prev.linked_student_id is not null
          then now() else v_prev.unlinked_at end,
     now())
  on conflict (email) do update set
    role = excluded.role,
    subject = excluded.subject,
    name = excluded.name,
    active = excluded.active,
    linked_student_id = excluded.linked_student_id,
    job_number = excluded.job_number,
    job_verified_at = excluded.job_verified_at,
    doctor_type = excluded.doctor_type,
    prac_group = excluded.prac_group,
    theo_groups = excluded.theo_groups,
    rep_scope = excluded.rep_scope,
    unlinked_at = excluded.unlinked_at,
    updated_at = now()
  returning * into v_saved;
  perform public.tim_fix23_audit23(v_actor, 'USER_UPSERT',
    v_email || ' role ' || v_final_role
      || coalesce(' scope ' || v_scope, '')
      || coalesce(' reg ' || v_link, ''));
  return jsonb_build_object('ok', true, 'email', v_email, 'verified', true,
    'row', jsonb_build_object(
      'email', v_saved.email, 'role', v_saved.role,
      'subject', v_saved.subject, 'name', v_saved.name,
      'active', v_saved.active,
      'linked_student_id', v_saved.linked_student_id,
      'job_number', v_saved.job_number,
      'job_verified_at', v_saved.job_verified_at,
      'doctor_type', v_saved.doctor_type,
      'prac_group', v_saved.prac_group,
      'theo_groups', v_saved.theo_groups,
      'rep_scope', v_saved.rep_scope));
end;
$$;
grant execute on function public.tim_google_admin_upsert(text, jsonb) to anon, authenticated;

-- Role templates setter (cell 68): proven Super Admin (shared code
-- or device token), settings forced SA-only, audited, read-back.
create or replace function public.tim_set_role_permissions(
  p_code text, p_role text, p_perms jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_key text;
  v_keys text[] := array['canAdd','canEdit','canDelete','canApprove',
    'canUploadFiles','canViewLibrary','canDownloadFiles',
    'canExportReports','canAccessSettings'];
  v_perms jsonb;
  v_saved jsonb;
begin
  if v_actor is null or v_actor ->> 'kind' <> 'super' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if p_role not in ('Super Admin', 'Admin', 'Doctor', 'Representative', 'Student') then
    return jsonb_build_object('ok', false, 'error', 'bad_role');
  end if;
  if p_perms is null or jsonb_typeof(p_perms) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'perms_required');
  end if;
  foreach v_key in array v_keys loop
    if jsonb_typeof(p_perms -> v_key) is distinct from 'boolean' then
      return jsonb_build_object('ok', false, 'error', 'bad_perms');
    end if;
  end loop;
  v_perms := p_perms || jsonb_build_object(
    'canAccessSettings', p_role = 'Super Admin');
  insert into public.tim_role_permissions (role, perms, updated_at)
  values (p_role, v_perms, now())
  on conflict (role) do update set perms = excluded.perms, updated_at = now();
  select perms into v_saved from public.tim_role_permissions where role = p_role;
  perform public.tim_fix23_audit23(v_actor, 'ROLE_TEMPLATE_SET', p_role);
  return jsonb_build_object('ok', true, 'role', p_role, 'perms', v_saved,
    'verified', v_saved = v_perms);
end;
$$;
grant execute on function public.tim_set_role_permissions(text, text, jsonb)
  to anon, authenticated;

-- ---------------------------------------------------------------------
-- 4) Atomic delete (cell 69)
-- ---------------------------------------------------------------------
-- Policy (one transaction; any refusal deletes nothing):
--   Student: google row/link/code, roster row, results, quiz
--     attempts, messages both directions (reads/reports cascade),
--     device sessions, attendance-sheet references stripped by
--     reg_id (name-only legacy keys are ambiguous and are never
--     guessed; only verified removals are counted).
--   Doctor: google row, device sessions, job sessions, §67 account
--     (by email, or by name only when the name is unique — same-name
--     ambiguity refuses whole), messages by proven email (legacy
--     name-only messages retained + counted when ambiguous),
--     quizzes created by the proven email (attempts cascade);
--     student results kept, uploader stamp anonymised.
--   Rep/Admin: google row + device sessions; mailbox messages and
--     quizzes/results retained for the successor/oversight with the
--     sender/creator/uploader email anonymised.
-- Rep actor: own-gender Student only. Admin: Student/Rep only.
-- Nobody deletes their own proven row.
create or replace function public.tim_delete_user_atomic23(
  p_code text, p_email text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_target public.tim_google_users%rowtype;
  v_reg text;
  v_counts jsonb := '{}'::jsonb;
  v_n int;
  v_sheet record;
  v_keys text[];
  v_payload jsonb;
  v_att_refs int := 0;
  v_att_sheets int := 0;
  v_retained_legacy int := 0;
  v_name_unique boolean;
begin
  if v_actor is null
     or v_actor ->> 'kind' not in ('super', 'admin', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if lower(coalesce(v_actor ->> 'email', '')) = v_email then
    return jsonb_build_object('ok', false, 'error', 'self_lockout');
  end if;
  if (select count(*) from public.tim_google_users g where lower(g.email) = v_email) > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_email');
  end if;
  select * into v_target from public.tim_google_users where lower(email) = v_email;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if v_actor ->> 'kind' = 'admin'
     and v_target.role not in ('Student', 'Representative') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_actor ->> 'kind' = 'rep' then
    if v_target.role <> 'Student'
       or coalesce(v_actor ->> 'scope', '') not in ('boys', 'girls')
       or v_target.linked_student_id is null
       or public.tim_fix23_student_gender_scope(v_target.linked_student_id)
          <> v_actor ->> 'scope' then
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
  end if;
  v_reg := v_target.linked_student_id;
  if v_target.role = 'Student' and v_reg is not null
     and (select count(*) from public.tim_students st where st.reg_id = v_reg) > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
  end if;
  v_name_unique := coalesce(btrim(v_target.name), '') <> ''
    and (select count(*) from public.tim_google_users g
          where g.role = 'Doctor'
            and btrim(coalesce(g.name, '')) = btrim(v_target.name)) = 1;
  if v_target.role = 'Doctor'
     and not exists (select 1 from public.tim_doctor_accounts a
                      where lower(coalesce(a.email, '')) = v_email)
     and exists (select 1 from public.tim_doctor_accounts a
                  where btrim(coalesce(a.name, '')) = btrim(coalesce(v_target.name, '')))
     and not v_name_unique then
    return jsonb_build_object('ok', false, 'error', 'ambiguous_doctor_name');
  end if;

  -- Device sessions for every role.
  delete from public.tim_device_sessions where lower(email) = v_email;
  get diagnostics v_n = row_count;
  v_counts := v_counts || jsonb_build_object('device_sessions', v_n);

  if v_target.role = 'Student' then
    if v_reg is not null then
      delete from public.tim_student_results where reg_id = v_reg;
      get diagnostics v_n = row_count;
      v_counts := v_counts || jsonb_build_object('results', v_n);
      delete from public.tim_quiz_attempts where reg_id = v_reg;
      get diagnostics v_n = row_count;
      v_counts := v_counts || jsonb_build_object('quiz_attempts', v_n);
      -- Attendance references, stripped by reg_id only.
      for v_sheet in
        select id, payload from public.tim_attendance_sheets
         where payload::text like '%' || v_reg || '%'
      loop
        v_payload := v_sheet.payload;
        select coalesce(array_agg(k), array[]::text[]) into v_keys
          from jsonb_each_text(coalesce(v_payload -> 'regIds', '{}'::jsonb)) as e(k, val)
         where val = v_reg;
        v_n := coalesce(array_length(v_keys, 1), 0);
        if jsonb_typeof(v_payload -> 'rows') = 'array' then
          select count(*) into v_n from jsonb_array_elements(v_payload -> 'rows') r
           where r ->> 'reg_id' = v_reg;
          v_payload := jsonb_set(v_payload, '{rows}', coalesce((
            select jsonb_agg(r) from jsonb_array_elements(v_payload -> 'rows') r
             where coalesce(r ->> 'reg_id', '') <> v_reg), '[]'::jsonb));
        end if;
        v_payload := v_payload
          || jsonb_build_object('regIds',
               coalesce(v_payload -> 'regIds', '{}'::jsonb) - v_keys);
        if jsonb_typeof(v_payload -> 'present') = 'array' then
          v_payload := jsonb_set(v_payload, '{present}', coalesce((
            select jsonb_agg(e) from jsonb_array_elements(v_payload -> 'present') e
             where not ((e #>> '{}') = any (v_keys))), '[]'::jsonb));
        end if;
        if jsonb_typeof(v_payload -> 'absent') = 'array' then
          v_payload := jsonb_set(v_payload, '{absent}', coalesce((
            select jsonb_agg(e) from jsonb_array_elements(v_payload -> 'absent') e
             where not ((e #>> '{}') = any (v_keys))), '[]'::jsonb));
        end if;
        if v_payload is distinct from v_sheet.payload then
          update public.tim_attendance_sheets
             set payload = v_payload where id = v_sheet.id;
          v_att_sheets := v_att_sheets + 1;
          v_att_refs := v_att_refs + greatest(coalesce(array_length(v_keys, 1), 0), v_n);
        end if;
      end loop;
      v_counts := v_counts || jsonb_build_object(
        'attendance_sheets_touched', v_att_sheets,
        'attendance_refs_removed', v_att_refs);
      delete from public.tim_students where reg_id = v_reg;
      get diagnostics v_n = row_count;
      v_counts := v_counts || jsonb_build_object('roster', v_n);
    end if;
    delete from public.tim_messages m
     where lower(coalesce(m.sender_email, '')) = v_email
        or lower(coalesce(m.recipient_email, '')) = v_email
        or (v_reg is not null and (
             (m.sender_kind = 'student' and m.sender_ref = v_reg)
          or (m.recipient_kind = 'student' and m.recipient_ref = v_reg)));
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('messages', v_n);

  elsif v_target.role = 'Doctor' then
    delete from public.tim_doctor_sessions ds
     where lower(coalesce(ds.email, '')) = v_email
        or (v_target.job_number is not null
            and regexp_replace(coalesce(ds.job_number, ''), '[\s-]', '', 'g')
              = regexp_replace(v_target.job_number, '[\s-]', '', 'g'));
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('job_sessions', v_n);
    delete from public.tim_doctor_accounts a
     where lower(coalesce(a.email, '')) = v_email
        or (v_name_unique
            and btrim(coalesce(a.name, '')) = btrim(v_target.name)
            and coalesce(btrim(a.email), '') = '');
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('doctor_accounts', v_n);
    if v_name_unique then
      delete from public.tim_messages m
       where lower(coalesce(m.sender_email, '')) = v_email
          or lower(coalesce(m.recipient_email, '')) = v_email
          or (m.sender_kind = 'doctor' and btrim(m.sender_name) = btrim(v_target.name)
              and coalesce(btrim(m.sender_email), '') = '')
          or (m.recipient_kind = 'doctor' and btrim(m.recipient_ref) = btrim(v_target.name)
              and coalesce(btrim(m.recipient_email), '') = '');
    else
      select count(*) into v_retained_legacy from public.tim_messages m
       where (m.sender_kind = 'doctor' and btrim(m.sender_name) = btrim(coalesce(v_target.name, ''))
              and coalesce(btrim(m.sender_email), '') = '')
          or (m.recipient_kind = 'doctor' and btrim(m.recipient_ref) = btrim(coalesce(v_target.name, ''))
              and coalesce(btrim(m.recipient_email), '') = '');
      delete from public.tim_messages m
       where lower(coalesce(m.sender_email, '')) = v_email
          or lower(coalesce(m.recipient_email, '')) = v_email;
    end if;
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('messages', v_n,
      'retained_legacy_messages', v_retained_legacy);
    delete from public.tim_quizzes q
     where lower(coalesce(q.created_by_email, '')) = v_email
        or (v_name_unique and coalesce(btrim(q.created_by_email), '') = ''
            and btrim(coalesce(q.created_by, '')) = btrim(v_target.name));
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('quizzes', v_n);
    update public.tim_student_results
       set uploaded_by_email = null, uploaded_by_name = 'محذوف'
     where lower(coalesce(uploaded_by_email, '')) = v_email;

  else
    -- Rep/Admin: mailbox + operational records stay for the
    -- successor; only the identity stamps are anonymised.
    update public.tim_messages set sender_email = null
     where lower(coalesce(sender_email, '')) = v_email;
    update public.tim_quizzes set created_by_email = null
     where lower(coalesce(created_by_email, '')) = v_email;
    update public.tim_student_results set uploaded_by_email = null, uploaded_by_name = 'محذوف'
     where lower(coalesce(uploaded_by_email, '')) = v_email;
    v_counts := v_counts || jsonb_build_object('messages_retained', true);
  end if;

  delete from public.tim_google_users where lower(email) = v_email;
  get diagnostics v_n = row_count;
  v_counts := v_counts || jsonb_build_object('google_row', v_n);
  perform public.tim_fix23_audit23(v_actor, 'USER_DELETE_ATOMIC',
    v_email || ' role ' || v_target.role || ' counts ' || v_counts::text);
  return jsonb_build_object('ok', true, 'email', v_email,
    'role', v_target.role, 'counts', v_counts,
    'verified_gone', not exists (select 1 from public.tim_google_users g
                                  where lower(g.email) = v_email));
end;
$$;
grant execute on function public.tim_delete_user_atomic23(text, text)
  to anon, authenticated;

-- The old delete name now delegates to the atomic path.
create or replace function public.tim_google_admin_delete(
  p_code text, p_email text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  return public.tim_delete_user_atomic23(p_code, p_email);
end;
$$;
grant execute on function public.tim_google_admin_delete(text, text)
  to anon, authenticated;

-- ---------------------------------------------------------------------
-- 5) SA student page (cell 70)
-- ---------------------------------------------------------------------
-- Summary: every count is queried, never assumed. Attendance marks
-- distinguish present/absent/other (a mark that is neither is NOT
-- counted absent). The view itself is audited.
create or replace function public.tim_sa_student_summary23(
  p_code text, p_email text, p_reg_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_reg text := nullif(btrim(coalesce(p_reg_id, '')), '');
  v_google public.tim_google_users%rowtype;
  v_roster record;
  v_results jsonb;
  v_attendance jsonb;
  v_messages jsonb;
  v_quizzes jsonb;
begin
  if v_actor is null or v_actor ->> 'kind' <> 'super' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_email <> '' then
    if (select count(*) from public.tim_google_users g where lower(g.email) = v_email) > 1 then
      return jsonb_build_object('ok', false, 'error', 'duplicate_email');
    end if;
    select * into v_google from public.tim_google_users where lower(email) = v_email;
    if v_reg is null then v_reg := v_google.linked_student_id; end if;
  end if;
  if v_reg is not null then
    if (select count(*) from public.tim_students st where st.reg_id = v_reg) > 1 then
      return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
    end if;
    if (select count(*) from public.tim_google_users g
         where g.linked_student_id = v_reg) > 1 then
      return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
    end if;
    select st.reg_id, st.name, st.gender, st.prac_group, st.group_name,
           st.theo_group, st.active
      into v_roster from public.tim_students st where st.reg_id = v_reg;
    if v_email = '' then
      select * into v_google from public.tim_google_users
       where linked_student_id = v_reg;
      v_email := coalesce(v_google.email, '');
    end if;
  end if;
  if v_google.email is null and v_roster.reg_id is null then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'exam_name', r.exam_name, 'subject', r.subject,
           'result', r.result, 'score', r.score,
           'uploaded_at', r.uploaded_at)
           order by r.uploaded_at desc), '[]'::jsonb)
    into v_results
    from public.tim_student_results r where r.reg_id = v_reg;

  select jsonb_build_object(
           'entries', coalesce(jsonb_agg(jsonb_build_object(
             'subject', sh.subject, 'kind', sh.kind, 'grp', sh.grp,
             'lecture_key', sh.lecture_key, 'session_date', sh.session_date,
             'status', case when (row_e ->> 'present') = 'true' then 'present'
                            when (row_e ->> 'present') = 'false' then 'absent'
                            else 'other' end)
             order by sh.session_date desc), '[]'::jsonb),
           'present', count(*) filter (where (row_e ->> 'present') = 'true'),
           'absent', count(*) filter (where (row_e ->> 'present') = 'false'),
           'other', count(*) filter (where coalesce(row_e ->> 'present', '') not in ('true', 'false')))
    into v_attendance
    from public.tim_attendance_sheets sh,
         jsonb_array_elements(coalesce(sh.payload -> 'rows', '[]'::jsonb)) row_e
   where v_reg is not null and row_e ->> 'reg_id' = v_reg;

  select jsonb_build_object(
           'total', count(*),
           'student_unread', count(*) filter (
             where m.recipient_kind = 'student'
               and not exists (select 1 from public.tim_message_reads rd
                                where rd.message_id = m.id
                                  and rd.reader_key = 'student:' || v_reg)),
           'threads', coalesce(jsonb_agg(distinct jsonb_build_object(
             'with_kind', case when m.sender_kind = 'student'
                               then m.recipient_kind else m.sender_kind end,
             'with_name', case when m.sender_kind = 'student'
                               then m.recipient_ref else m.sender_name end,
             'mailbox', coalesce(m.mailbox, ''))), '[]'::jsonb))
    into v_messages
    from public.tim_messages m
   where (v_reg is not null and (
            (m.sender_kind = 'student' and m.sender_ref = v_reg)
         or (m.recipient_kind = 'student' and m.recipient_ref = v_reg)))
      or (v_email <> '' and (
            lower(coalesce(m.sender_email, '')) = v_email
         or lower(coalesce(m.recipient_email, '')) = v_email));

  select jsonb_build_object(
           'attempts', count(a.*),
           'official', count(a.*) filter (where a.official),
           'practice', count(a.*) filter (where not a.official),
           'rows', coalesce(jsonb_agg(jsonb_build_object(
             'quiz_id', a.quiz_id, 'title', q.title, 'subject', q.subject,
             'score', a.score, 'total', a.total, 'official', a.official,
             'created_at', a.created_at)
             order by a.created_at desc), '[]'::jsonb))
    into v_quizzes
    from public.tim_quiz_attempts a
    left join public.tim_quizzes q on q.id = a.quiz_id
   where a.reg_id = v_reg;

  perform public.tim_fix23_audit23(v_actor, 'SA_STUDENT_VIEW',
    coalesce(nullif(v_email, ''), 'reg ' || coalesce(v_reg, '')));
  return jsonb_build_object('ok', true,
    'google', case when v_google.email is null then null else jsonb_build_object(
      'email', v_google.email, 'role', v_google.role, 'name', v_google.name,
      'active', v_google.active, 'linked_student_id', v_google.linked_student_id,
      'code_changed_at', v_google.code_changed_at,
      'has_personal_code', coalesce(btrim(v_google.personal_code_hash), '') <> '',
      'rep_scope', v_google.rep_scope) end,
    'roster', case when v_roster.reg_id is null then null else jsonb_build_object(
      'reg_id', v_roster.reg_id, 'name', v_roster.name,
      'gender', v_roster.gender, 'prac_group', v_roster.prac_group,
      'group_name', v_roster.group_name, 'theo_group', v_roster.theo_group,
      'active', v_roster.active,
      'gender_scope', public.tim_fix23_student_gender_scope(v_reg)) end,
    'results', v_results,
    'attendance', coalesce(v_attendance, jsonb_build_object(
      'entries', '[]'::jsonb, 'present', 0, 'absent', 0, 'other', 0)),
    'messages', coalesce(v_messages, jsonb_build_object(
      'total', 0, 'student_unread', 0, 'threads', '[]'::jsonb)),
    'quizzes', coalesce(v_quizzes, jsonb_build_object(
      'attempts', 0, 'official', 0, 'practice', 0, 'rows', '[]'::jsonb)));
end;
$$;
grant execute on function public.tim_sa_student_summary23(text, text, text)
  to anon, authenticated;

-- Atomic SA save: name/theo/prac/link/unlink/code-reset in ONE
-- transaction. The code hash is never returned or audited.
create or replace function public.tim_sa_save_student23(
  p_code text, p_email text, p_row jsonb, p_new_code_hash text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_prev public.tim_google_users%rowtype;
  v_saved public.tim_google_users%rowtype;
  v_link text;
  v_name text;
  v_prac text;
  v_theo text;
  v_scope text;
  v_hash text := nullif(btrim(coalesce(p_new_code_hash, '')), '');
  v_sessions_revoked int := 0;
begin
  if v_actor is null or v_actor ->> 'kind' <> 'super' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if (select count(*) from public.tim_google_users g where lower(g.email) = v_email) > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_email');
  end if;
  select * into v_prev from public.tim_google_users where lower(email) = v_email;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if v_prev.role <> 'Student' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if p_row ? 'linked_student_id' then
    v_link := nullif(btrim(coalesce(p_row ->> 'linked_student_id', '')), '');
  else
    v_link := v_prev.linked_student_id;
  end if;
  if v_link is not null then
    if (select count(*) from public.tim_students st where st.reg_id = v_link) > 1 then
      return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
    end if;
    if not exists (select 1 from public.tim_students st where st.reg_id = v_link) then
      return jsonb_build_object('ok', false, 'error', 'student_not_found');
    end if;
    if exists (select 1 from public.tim_google_users g
                where g.linked_student_id = v_link and lower(g.email) <> v_email) then
      return jsonb_build_object('ok', false, 'error', 'regid_taken');
    end if;
    if v_link is distinct from v_prev.linked_student_id
       and exists (select 1 from public.tim_google_users g
                    where g.linked_student_id = v_link
                      and coalesce(btrim(g.personal_code_hash), '') <> '') then
      return jsonb_build_object('ok', false, 'error', 'code_protected');
    end if;
    v_scope := public.tim_fix23_student_gender_scope(v_link);
  end if;
  v_name := nullif(btrim(coalesce(p_row ->> 'name', '')), '');
  if v_name is null then v_name := v_prev.name; end if;
  v_prac := nullif(btrim(coalesce(p_row ->> 'prac_group', '')), '');
  v_theo := upper(nullif(btrim(coalesce(p_row ->> 'theo_group', '')), ''));
  if v_prac is not null and public.tim_fix23_prac_int(v_prac) is null then
    return jsonb_build_object('ok', false, 'error', 'bad_group');
  end if;
  if v_theo is not null and v_theo not in ('A', 'B') then
    return jsonb_build_object('ok', false, 'error', 'bad_group');
  end if;
  if v_scope = 'girls' and ((v_theo is not null and v_theo <> 'A')
      or (v_prac is not null and public.tim_fix23_prac_int(v_prac) not between 1 and 9)) then
    return jsonb_build_object('ok', false, 'error', 'gender_group_mismatch');
  end if;
  if v_scope = 'boys' and ((v_theo is not null and v_theo <> 'B')
      or (v_prac is not null and public.tim_fix23_prac_int(v_prac) not between 10 and 19)) then
    return jsonb_build_object('ok', false, 'error', 'gender_group_mismatch');
  end if;
  if v_scope is null and v_prac is not null and v_theo is not null
     and ((v_theo = 'A') <> (public.tim_fix23_prac_int(v_prac) between 1 and 9)) then
    return jsonb_build_object('ok', false, 'error', 'gender_group_mismatch');
  end if;
  if v_hash is not null then
    if v_hash !~ '^[0-9a-f]{64}$' then
      return jsonb_build_object('ok', false, 'error', 'bad_code_hash');
    end if;
    if exists (select 1 from public.tim_google_users g
                where g.personal_code_hash = v_hash and lower(g.email) <> v_email) then
      return jsonb_build_object('ok', false, 'error', 'code_taken');
    end if;
  end if;

  update public.tim_google_users
     set name = v_name,
         linked_student_id = v_link,
         personal_code_hash = coalesce(v_hash, personal_code_hash),
         code_changed_at = case when v_hash is not null then now()
                                else code_changed_at end,
         unlinked_at = case when v_link is null
                              and v_prev.linked_student_id is not null then now()
                            when v_link is not null then null
                            else unlinked_at end,
         updated_at = now()
   where lower(email) = v_email
   returning * into v_saved;
  if v_link is not null then
    update public.tim_students
       set name = coalesce(v_name, name),
           prac_group = case when v_prac is not null
                             then public.tim_fix23_prac_int(v_prac)::text
                             else prac_group end,
           group_name = case when v_prac is not null
                             then public.tim_fix23_prac_int(v_prac)::text
                             else group_name end,
           theo_group = case when v_theo is not null
                             then case v_theo when 'A' then 'Group A – البنات'
                                              else 'Group B – العيال' end
                             else theo_group end,
           updated_at = now()
     where reg_id = v_link;
  end if;
  if v_hash is not null or v_link is distinct from v_prev.linked_student_id then
    update public.tim_device_sessions
       set revoked_at = now()
     where lower(email) = v_email and revoked_at is null;
    get diagnostics v_sessions_revoked = row_count;
  end if;
  perform public.tim_fix23_audit23(v_actor, 'SA_SAVE_STUDENT',
    v_email || coalesce(' reg ' || v_link, ' unlinked')
      || case when v_hash is not null then ' code-reset' else '' end);
  return jsonb_build_object('ok', true, 'verified', true,
    'sessions_revoked', v_sessions_revoked,
    'row', jsonb_build_object(
      'email', v_saved.email, 'role', v_saved.role, 'name', v_saved.name,
      'active', v_saved.active,
      'linked_student_id', v_saved.linked_student_id,
      'code_changed_at', v_saved.code_changed_at));
end;
$$;
grant execute on function public.tim_sa_save_student23(text, text, jsonb, text)
  to anon, authenticated;

-- ---------------------------------------------------------------------
-- Verification (read-only; run after the file)
-- ---------------------------------------------------------------------
select proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and proname in ('tim_list_message_recipients23', 'tim_delete_message23',
     'tim_report_message23', 'tim_list_message_reports23',
     'tim_resolve_message_report23', 'tim_rep_save_student23',
     'tim_delete_user_atomic23', 'tim_sa_student_summary23',
     'tim_sa_save_student23')
 order by proname;
-- Expect 9 rows.
select to_regclass('public.tim_message_reports') as reports_table;
-- Expect: tim_message_reports (not null).
select public.tim_fix23_canon_groups23('prac', '05,5,9') as canon_prac,
       public.tim_fix23_canon_groups23('theo', 'a,A') as canon_theo;
-- Expect: 5,9 and A.
