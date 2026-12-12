-- =====================================================================
-- TRUST IN MED — Fix 23 Batch 9 (cells 81-90) SQL #37
-- announcements dedupe / exam guards / delivery unique devices /
-- code-rotation hardening.
-- Parent runs AFTER #32 + NULL-gate patch + #33 + #34 + #35 + #36,
-- in order. Idempotent. No code/hash value is ever returned/audited.
-- NULL-gate rule throughout: validate/actor results are compared
-- with coalesce(...) / is distinct from / is null checks, never bare
-- <> / not in (tim_validate_code returns NULL for a bogus code).
-- =====================================================================

-- ---- 0) Schema guards (additive only) --------------------------------
alter table public.tim_announcements
  add column if not exists created_by_email text,
  add column if not exists target_scope text;
create table if not exists public.tim_exam_dates (
  id uuid primary key default gen_random_uuid(),
  title text not null, subject text, exam_date date not null,
  notes text, created_by text, created_by_role text,
  created_at timestamptz not null default now());
alter table public.tim_exam_dates enable row level security;
create table if not exists public.tim_lecture_opens (
  id uuid primary key default gen_random_uuid(),
  file_id text not null, opened_at timestamptz not null default now());
alter table public.tim_lecture_opens enable row level security;
-- Cell 89: hashed per-device id for unique-device opens (no student
-- identity is stored; the hash is computed on the device).
alter table public.tim_lecture_opens
  add column if not exists device_hash text;
create table if not exists public.tim_audit_log (
  id bigserial primary key, action text not null, details text,
  actor_role text, actor_name text, actor_email text,
  created_at timestamptz not null default now());
alter table public.tim_audit_log enable row level security;

-- ---- 1) Cell 81: announcement post dedupe (staff + Rep) --------------
-- Same active title+body+scope returns the EXISTING row with
-- duplicate:true instead of inserting a second copy. Expired rows
-- are purged first so a re-post after expiry is a fresh row.
create or replace function public.tim_post_announcement(
  p_code text, p_title text, p_body text, p_hours int,
  p_target_scope text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_role text; v_hours int; v_by text; v_id uuid; v_expires timestamptz; v_scope text;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to post an announcement');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if coalesce(v_role, '') not in ('Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to post announcements');
  end if;
  if p_title is null or length(trim(p_title)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'title is required');
  end if;
  if p_body is null or length(trim(p_body)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'body is required');
  end if;
  v_scope := nullif(btrim(coalesce(p_target_scope, '')), '');
  if v_scope is not null and not public.tim_announcement_scope_valid(v_scope) then
    return jsonb_build_object('ok', false, 'error', 'invalid target scope');
  end if;
  delete from public.tim_announcements where expires_at <= now();
  select a.id, a.expires_at into v_id, v_expires
    from public.tim_announcements a
   where lower(btrim(a.title)) = lower(btrim(p_title))
     and lower(btrim(a.body)) = lower(btrim(p_body))
     and coalesce(nullif(btrim(coalesce(a.target_scope, '')), ''), 'ALL')
         = coalesce(v_scope, 'ALL')
   order by a.created_at desc limit 1;
  if v_id is not null then
    return jsonb_build_object('ok', true, 'id', v_id, 'expires_at', v_expires,
      'target_scope', coalesce(v_scope, 'ALL'), 'duplicate', true);
  end if;
  v_hours := least(greatest(coalesce(p_hours, 24), 1), 720);
  v_by := case v_role when 'Super Admin' then 'المشرف الأعلى' else 'الإدارة' end;
  insert into public.tim_announcements
    (title, body, created_by, created_by_role, expires_at, target_scope)
  values (trim(p_title), trim(p_body), v_by, v_role,
          now() + make_interval(hours => v_hours), v_scope)
  returning id, expires_at into v_id, v_expires;
  return jsonb_build_object('ok', true, 'id', v_id, 'expires_at', v_expires,
                            'target_scope', coalesce(v_scope, 'ALL'),
                            'duplicate', false);
end;
$$;

create or replace function public.tim_rep_post_announcement(
  p_title text, p_body text, p_hours int, p_target_scope text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_rep jsonb; v_hours int; v_id uuid; v_expires timestamptz; v_scope text;
begin
  v_rep := public.tim_fix23_rep_identity();
  if v_rep is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to post announcements');
  end if;
  if coalesce(v_rep ->> 'scope', '') = '' then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  if p_title is null or length(trim(p_title)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'title is required');
  end if;
  if p_body is null or length(trim(p_body)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'body is required');
  end if;
  v_scope := nullif(btrim(coalesce(p_target_scope, '')), '');
  if v_scope is null
     or not public.tim_fix23_ann_scope_in_rep(v_scope, v_rep ->> 'scope', false) then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
  end if;
  delete from public.tim_announcements where expires_at <= now();
  select a.id, a.expires_at into v_id, v_expires
    from public.tim_announcements a
   where lower(btrim(a.title)) = lower(btrim(p_title))
     and lower(btrim(a.body)) = lower(btrim(p_body))
     and coalesce(nullif(btrim(coalesce(a.target_scope, '')), ''), 'ALL') = v_scope
   order by a.created_at desc limit 1;
  if v_id is not null then
    return jsonb_build_object('ok', true, 'id', v_id, 'expires_at', v_expires,
      'target_scope', v_scope, 'duplicate', true);
  end if;
  v_hours := least(greatest(coalesce(p_hours, 24), 1), 720);
  insert into public.tim_announcements
    (title, body, created_by, created_by_role, created_by_email, expires_at, target_scope)
  values (trim(p_title), trim(p_body), v_rep ->> 'name', 'Representative',
          v_rep ->> 'email', now() + make_interval(hours => v_hours), v_scope)
  returning id, expires_at into v_id, v_expires;
  return jsonb_build_object('ok', true, 'id', v_id, 'expires_at', v_expires,
                            'target_scope', v_scope, 'duplicate', false);
end;
$$;

-- ---- 2) Cell 86: exam publish/delete guards --------------------------
-- Past (Asia/Aden) + duplicate refused; delete returns verified_gone.
create or replace function public.tim_publish_exam_date(
  p_code text, p_title text, p_exam_date date, p_subject text, p_notes text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_role text; v_by text; v_id uuid;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to publish an exam date');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if coalesce(v_role, '') not in ('Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to publish exam dates');
  end if;
  if p_title is null or length(trim(p_title)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'title is required');
  end if;
  if p_exam_date is null then
    return jsonb_build_object('ok', false, 'error', 'exam_date is required');
  end if;
  if p_exam_date < (now() at time zone 'Asia/Aden')::date then
    return jsonb_build_object('ok', false, 'error', 'past_date');
  end if;
  select d.id into v_id from public.tim_exam_dates d
   where lower(btrim(d.title)) = lower(btrim(p_title))
     and d.exam_date = p_exam_date
     and lower(btrim(coalesce(d.subject, '')))
         = lower(btrim(coalesce(p_subject, '')))
   limit 1;
  if v_id is not null then
    return jsonb_build_object('ok', false, 'error', 'duplicate_exam', 'id', v_id);
  end if;
  v_by := case v_role when 'Super Admin' then 'المشرف الأعلى' else 'الإدارة' end;
  insert into public.tim_exam_dates
    (title, subject, exam_date, notes, created_by, created_by_role)
  values (trim(p_title), nullif(trim(coalesce(p_subject, '')), ''),
          p_exam_date, nullif(trim(coalesce(p_notes, '')), ''), v_by, v_role)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'verified',
    exists (select 1 from public.tim_exam_dates where id = v_id));
end;
$$;

create or replace function public.tim_delete_exam_date(p_code text, p_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_role text; v_n int;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to delete an exam date');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if coalesce(v_role, '') not in ('Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to delete exam dates');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'exam date id is required');
  end if;
  delete from public.tim_exam_dates where id = p_id;
  get diagnostics v_n = row_count;
  return jsonb_build_object('ok', true, 'deleted', v_n, 'verified_gone',
    not exists (select 1 from public.tim_exam_dates where id = p_id));
end;
$$;

-- ---- 3) Cell 89: unique-device opens + scoped counts -----------------
-- Record: optional device hash (64-hex SHA-256 from the device).
-- Counts: proven actor only (actor23) — SA/Admin all files, Rep
-- own-gender targets + All, bound doctor own files; a claimed email
-- alone proves nothing (the old p_email path was spoofable).
drop function if exists public.tim_record_lecture_open(text);
create or replace function public.tim_record_lecture_open(
  p_file_id text, p_device_hash text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_file text; v_hash text;
begin
  v_file := btrim(coalesce(p_file_id, ''));
  if v_file = '' then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;
  if not exists (select 1 from public.tim_lecture_files where id::text = v_file) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  v_hash := lower(btrim(coalesce(p_device_hash, '')));
  if v_hash !~ '^[0-9a-f]{64}$' then v_hash := null; end if;
  insert into public.tim_lecture_opens (file_id, device_hash)
  values (v_file, v_hash);
  return jsonb_build_object('ok', true, 'recorded', true);
end;
$$;

create or replace function public.tim_lecture_open_counts(
  p_code text, p_email text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_actor jsonb; v_kind text; v_scope text; v_counts jsonb;
begin
  v_actor := public.tim_fix23_actor23(p_code);
  v_kind := coalesce(v_actor ->> 'kind', '');
  if v_actor is null or v_kind = 'doctor-shared' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_scope := coalesce(v_actor ->> 'scope', '');
  if v_kind = 'rep' and v_scope not in ('boys', 'girls') then
    return jsonb_build_object('ok', true, 'counts', '[]'::jsonb);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
           'file_id', c.file_id, 'opens', c.n,
           'unique_devices', c.u) order by c.n desc), '[]'::jsonb)
    into v_counts
    from (
      select o.file_id, count(*)::int as n,
             count(distinct o.device_hash)::int as u
        from public.tim_lecture_opens o
        join public.tim_lecture_files f on f.id::text = o.file_id
       where v_kind in ('super', 'admin')
          or (v_kind = 'doctor' and (
                (btrim(coalesce(v_actor ->> 'name', '')) <> ''
                 and f.doctor_name = (v_actor ->> 'name'))
                or (coalesce(v_actor ->> 'email', '') <> ''
                    and lower(coalesce(f.uploaded_by_email, ''))
                        = (v_actor ->> 'email'))))
          or (v_kind = 'rep' and (
                coalesce(f.target_group, '') = 'All'
                or exists (
                  select 1
                    from unnest(string_to_array(
                           coalesce(f.target_group, ''), '|')) part
                   where public.tim_fix23_target_in_rep23(
                           btrim(part), v_scope))))
       group by o.file_id
    ) c;
  return jsonb_build_object('ok', true, 'counts', v_counts);
end;
$$;

-- Target label inside a Rep gender? (cell 89; mirrors the client
-- timFix23TargetLabelInRepScope23 — girls A/1-9, boys B/10-19.)
create or replace function public.tim_fix23_target_in_rep23(
  p_label text, p_scope text)
returns boolean language plpgsql immutable as $$
declare v text := btrim(coalesce(p_label, '')); v_n int;
begin
  if p_scope not in ('boys', 'girls') then return false; end if;
  if v ~ 'Practical Group\s*0*[0-9]{1,2}' then
    v_n := (regexp_match(v, 'Practical Group\s*0*([0-9]{1,2})'))[1]::int;
    return case when p_scope = 'girls' then v_n between 1 and 9
                else v_n between 10 and 19 end;
  end if;
  if v like '%Group A%' or v like '%البنات%' then return p_scope = 'girls'; end if;
  if v like '%Group B%' or v like '%العيال%' then return p_scope = 'boys'; end if;
  return false;
end;
$$;
revoke execute on function public.tim_fix23_target_in_rep23(text, text)
  from public, anon, authenticated;

-- ---- 4) Cell 90: code rotation hardening -----------------------------
-- Current-SA proof (NULL-safe), min-8 + known-weak refused, and no
-- two roles may share a code (a student code equal to the SA code
-- validated as Super Admin). Unchanged roles keep their hash and
-- still take part in the duplicate check. Audited without values.
create or replace function public.tim_set_codes(
  p_current_super text, p_student text, p_doctor text,
  p_admin text, p_new_super text)
returns int language plpgsql security definer set search_path = public as $$
declare
  r public.tim_access_codes%rowtype;
  v_student text; v_doctor text; v_admin text; v_super text;
  v_hashes text[];
begin
  select * into r from public.tim_access_codes where id = 'official';
  if not found then
    raise exception 'codes not bootstrapped: owner must insert the initial row from the SQL editor';
  end if;
  if r.super_hash is null
     or public.tim_hash_code(trim(coalesce(p_current_super, '')))
        is distinct from r.super_hash then
    raise exception 'current super admin code is incorrect';
  end if;
  -- Validate every NEW code before writing anything.
  if coalesce(trim(p_student), '') <> ''
     and public.tim_fix23_weak_code23(trim(p_student)) then
    raise exception 'weak_code: student';
  end if;
  if coalesce(trim(p_doctor), '') <> ''
     and public.tim_fix23_weak_code23(trim(p_doctor)) then
    raise exception 'weak_code: doctor';
  end if;
  if coalesce(trim(p_admin), '') <> ''
     and public.tim_fix23_weak_code23(trim(p_admin)) then
    raise exception 'weak_code: admin';
  end if;
  if coalesce(trim(p_new_super), '') <> ''
     and public.tim_fix23_weak_code23(trim(p_new_super)) then
    raise exception 'weak_code: super';
  end if;
  v_student := case when coalesce(trim(p_student), '') = ''
    then r.student_hash else public.tim_hash_code(trim(p_student)) end;
  v_doctor := case when coalesce(trim(p_doctor), '') = ''
    then r.doctor_hash else public.tim_hash_code(trim(p_doctor)) end;
  v_admin := case when coalesce(trim(p_admin), '') = ''
    then r.admin_hash else public.tim_hash_code(trim(p_admin)) end;
  v_super := case when coalesce(trim(p_new_super), '') = ''
    then r.super_hash else public.tim_hash_code(trim(p_new_super)) end;
  v_hashes := array_remove(array[v_student, v_doctor, v_admin, v_super], null);
  if (select count(*) from (select distinct unnest(v_hashes)) d)
     is distinct from coalesce(array_length(v_hashes, 1), 0) then
    raise exception 'duplicate_code: each role must have a different code';
  end if;
  update public.tim_access_codes set
    student_hash = v_student, doctor_hash = v_doctor,
    admin_hash = v_admin, super_hash = v_super,
    codes_version = codes_version + 1, updated_at = now()
  where id = 'official'
  returning codes_version into r.codes_version;
  insert into public.tim_audit_log (action, details, actor_role, actor_name)
  values ('ACCESS_CODES_ROTATED',
          'roles changed: '
            || concat_ws(',',
                 case when coalesce(trim(p_student), '') <> '' then 'student' end,
                 case when coalesce(trim(p_doctor), '') <> '' then 'doctor' end,
                 case when coalesce(trim(p_admin), '') <> '' then 'admin' end,
                 case when coalesce(trim(p_new_super), '') <> '' then 'super' end)
            || ' version ' || r.codes_version,
          'Super Admin', 'المشرف العام');
  return r.codes_version;
end;
$$;

-- Known-weak code check (cell 90; mirrors timFix23WeakCode23).
create or replace function public.tim_fix23_weak_code23(p_code text)
returns boolean language plpgsql immutable as $$
declare c text := btrim(coalesce(p_code, ''));
begin
  if length(c) < 8 then return true; end if;
  if c ~ '^(.)\1+$' then return true; end if;
  if c ~* '^(01234567|12345678|87654321|password|qwerty|letmein|trust|doctor|student)' then
    return true;
  end if;
  if c ~ '^[0-9]+$' and c ~ '^(1234|0000|1111|2024|2025|2026)' then
    return true;
  end if;
  return false;
end;
$$;
revoke execute on function public.tim_fix23_weak_code23(text)
  from public, anon, authenticated;

grant execute on function public.tim_post_announcement(text, text, text, int, text) to anon, authenticated;
grant execute on function public.tim_rep_post_announcement(text, text, int, text) to anon, authenticated;
grant execute on function public.tim_publish_exam_date(text, text, date, text, text) to anon, authenticated;
grant execute on function public.tim_delete_exam_date(text, uuid) to anon, authenticated;
grant execute on function public.tim_record_lecture_open(text, text) to anon, authenticated;
grant execute on function public.tim_lecture_open_counts(text, text) to anon, authenticated;
grant execute on function public.tim_set_codes(text, text, text, text, text) to anon, authenticated;

-- ---- Verification (read-only; bogus code must refuse everywhere) -----
select
  public.tim_post_announcement('bogus-code-fix23', 'x', 'y', 24, null)
    as ann_bogus_expect_not_authorized,
  public.tim_publish_exam_date('bogus-code-fix23', 'x', current_date + 7, null, null)
    as exam_bogus_expect_not_authorized,
  public.tim_delete_exam_date('bogus-code-fix23', gen_random_uuid())
    as exam_del_bogus_expect_not_authorized,
  public.tim_lecture_open_counts('bogus-code-fix23', 'spoof@example.com')
    as counts_bogus_expect_forbidden;
