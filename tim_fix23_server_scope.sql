-- =====================================================================
-- TRUST IN MED — Fix 23 Batch 4 (cells 31-40): server scope/identity I
-- File: tim_fix23_server_scope.sql  =  SQL #32
--
-- RUN ORDER: parent/owner runs ONCE in Supabase Dashboard > SQL Editor,
-- PROMPTLY AFTER the Batch 4 client push (index.html) is live.
--   * The shipped client calls the NEW RPCs first
--     (tim_lookup_student_by_reg_id / tim_list_students_roster /
--     tim_mark_my_messages_read / tim_delete_vault_file). While this
--     file has NOT run yet the client degrades honestly:
--       - reg-id lookup + roster merge fall back to the OLD direct
--         tim_students read (still permitted pre-SQL, because the
--         read-all policies are dropped only at the END of this file);
--       - Rep messaging / vault delete say "not enabled on server
--         yet" / device-only, never a fake success.
--   * Inside this file the order is load-bearing: replacement RPCs are
--     created BEFORE the B-13 policies are dropped (section 9), so
--     there is no window where entry has neither path.
-- Idempotent: CREATE OR REPLACE / IF NOT EXISTS throughout; safe to
-- re-run. The only drops are (a) the two named B-13 policy families
-- (tim_doctors policies, tim_students read-all policies) and (b)
-- DROP+CREATE of the two users-list functions, required because
-- Postgres cannot change a RETURNS TABLE shape in place (adding
-- rep_scope) — no data is dropped.
-- NEVER re-run an earlier file afterwards (tim_fix12.sql,
-- tim_announcements_my.sql, tim_role_publish_fix12.sql,
-- tim_upload_target_required_fix11.sql, tim_accounts_fix2.sql would
-- reinstall the unscoped definitions this file replaces).
--
-- CELLS:
--  31 Announcements x Rep: list/post constrained by rep_scope
--     (boys: ALL + theo-B + prac 10-19; girls: ALL + theo-A +
--     prac 1-9; scopeless: list empty, post refused). Delete stays
--     own-post only (identity-constrained; deleting a legacy
--     out-of-scope own post only reduces exposure).
--  32 Announcements x Doctor: staff list returns ALL + assigned
--     prac/theo only for a bound doctor (job-session token or
--     private code); shared Doctor code = ALL only; Admin/SA
--     unchanged; Student refusal unchanged.
--  33 Gender fold (bare-alif انثى) in announcement/student scope
--     helpers; unknown gender = NO theo scope (never default A);
--     anon/authenticated EXECUTE revoked on proof/scope oracles
--     (client verified: it never calls them directly).
--  34 Messaging x Rep: Google JWT Rep identity (auth email ->
--     tim_google_users role+rep_scope); mailbox split by gender;
--     student->Rep routes to own-gender mailbox; Admin/SA code =
--     labelled oversight of both mailboxes; scopeless = nothing.
--  35 Messaging x Doctor: job-session token + private code both
--     prove the doctor; identity bound from the proof, never from
--     the name claim; error doctor_identity_required.
--  36 Unread honesty: list never marks read; per-reader read state
--     (tim_message_reads) — Admin oversight reading cannot mark a
--     Rep's mail read; explicit tim_mark_my_messages_read on
--     thread open; rows carry caller-specific read_at + unread.
--  37 Users list x Rep: own-gender LINKED students only leave the
--     server; rep_scope returned by both list RPCs.
--  38 B-13a: tim_doctors policies dropped (client never reads or
--     writes tim_doctors directly — verified in index.html; all
--     doctor data arrives via SECURITY DEFINER RPCs).
--  39 B-13b: tim_students read-all policies dropped AFTER the two
--     replacement RPCs exist (reg-id lookup proven by Google JWT /
--     staff code / bound doctor; roster merge for proven staff,
--     Rep gender-scoped, students refused).
--  40 Vault: tim_delete_vault_file (Super Admin code only, returns
--     verified_gone); list/get also accept a proven Google JWT
--     (Rep/Admin/linked student) so no-code roles can sync.
--
-- Settled rules honoured: boys theo B / girls theo A, prac 1-9
-- girls / 10-19 boys, ملزمة for everyone, gender fold only,
-- code once never again (no new code is asked of anyone),
-- cloud-first, no success without verification.
-- =====================================================================

-- =====================================================================
-- 0) Internal helpers (never granted to anon/authenticated)
-- =====================================================================

-- Gender fold: bare-alif انثى and hamza أنثى both fold to انثي.
-- Returns 'A' (girls), 'B' (boys) or '' (unknown — never a default).
create or replace function public.tim_fix23_gender_theo(p_gender text)
returns text
language sql immutable
as $$
  select case
    when translate(lower(btrim(coalesce(p_gender, ''))), 'أإآىة', 'ااايه')
         in ('انثي', 'f', 'female') then 'A'
    when translate(lower(btrim(coalesce(p_gender, ''))), 'أإآىة', 'ااايه')
         in ('ذكر', 'm', 'male') then 'B'
    else ''
  end;
$$;

-- Canonical practical-group int from roster text ('05' -> 5), else null.
create or replace function public.tim_fix23_prac_int(p_text text)
returns int
language sql immutable
as $$
  select case
    when btrim(coalesce(p_text, '')) ~ '^[0-9]{1,2}$'
     and btrim(p_text)::int between 1 and 19
    then btrim(p_text)::int
    else null
  end;
$$;

-- One student's gender scope from the CLOUD roster: 'boys' / 'girls'
-- / '' (unknown or missing — fail closed). Gender fold first, then
-- prac convention (1-9 girls, 10-19 boys), then explicit theo letter.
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
begin
  if p_reg_id is null or btrim(p_reg_id) = '' then return ''; end if;
  select s.gender, s.prac_group, s.group_name, s.theo_group into v_row
    from public.tim_students s
   where s.reg_id = btrim(p_reg_id)
   limit 1;
  if not found then return ''; end if;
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

-- The caller's proven Representative identity from the Google JWT:
-- {email, name, scope} or NULL (no JWT / not a Rep / inactive).
-- scope is 'boys' / 'girls' / '' (scopeless Rep — fail closed).
create or replace function public.tim_fix23_rep_identity()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_row record;
begin
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then return null; end if;
  select g.email, g.name, g.role, g.rep_scope, g.active into v_row
    from public.tim_google_users g
   where lower(g.email) = lower(v_email)
   limit 1;
  if not found then return null; end if;
  if v_row.role <> 'Representative' or v_row.active is false then
    return null;
  end if;
  return jsonb_build_object(
    'email', lower(v_row.email),
    'name', coalesce(nullif(btrim(coalesce(v_row.name, '')), ''), 'المندوب'),
    'scope', case when v_row.rep_scope in ('boys', 'girls')
                  then v_row.rep_scope else '' end);
end;
$$;

-- Is announcement scope p_scope inside Rep scope p_rep_scope?
-- p_allow_all: list visibility includes batch-wide ALL; posting
-- never does (a Rep announcement reaches his gender only).
create or replace function public.tim_fix23_ann_scope_in_rep(
  p_scope text, p_rep_scope text, p_allow_all boolean)
returns boolean
language plpgsql immutable
as $$
declare
  v_scope text := nullif(btrim(coalesce(p_scope, '')), '');
  v_prac int;
begin
  if coalesce(p_rep_scope, '') not in ('boys', 'girls') then return false; end if;
  if v_scope is null or v_scope = 'ALL' then
    return coalesce(p_allow_all, false);
  end if;
  if p_rep_scope = 'boys' and v_scope = 'theo-B' then return true; end if;
  if p_rep_scope = 'girls' and v_scope = 'theo-A' then return true; end if;
  if v_scope ~ '^prac-([1-9]|1[0-9])$' then
    v_prac := substring(v_scope from 6)::int;
    if p_rep_scope = 'girls' then return v_prac between 1 and 9; end if;
    return v_prac between 10 and 19;
  end if;
  return false;
end;
$$;

-- Bound doctor identity from a proof code: private code (§67
-- account) or live job-session token (Fix 21 pattern). Returns
-- {name, email, job_number} or NULL. The shared Doctor role code
-- proves NO identity and returns NULL here by design.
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
begin
  if p_code is null or btrim(p_code) = '' then return null; end if;
  select s.doctor_name, s.email, s.job_number
    into v_name, v_email, v_job
    from public.tim_doctor_sessions s
   where s.token_hash = public.tim_hash_code(btrim(p_code))
     and s.expires_at > now()
   limit 1;
  if v_name is not null then
    return jsonb_build_object('name', btrim(v_name),
                              'email', lower(btrim(coalesce(v_email, ''))),
                              'job_number', coalesce(v_job, ''));
  end if;
  select a.name into v_name
    from public.tim_doctor_accounts a
   where a.code_hash = public.tim_hash_code(btrim(p_code))
     and a.active is distinct from false
   limit 1;
  if v_name is not null then
    return jsonb_build_object('name', btrim(v_name),
                              'email', '', 'job_number', '');
  end if;
  return null;
end;
$$;

-- A bound doctor's assigned announcement scopes from his cloud row:
-- {prac: [ints], theo: ['A'|'B']}. doctor_type restricts the kind
-- (prac doctor: no theo scopes even if a stale theo list exists;
-- theo doctor: no prac scopes). Unassigned = both empty = ALL only.
create or replace function public.tim_fix23_doctor_ann_scopes(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id jsonb;
  v_row record;
  v_prac jsonb := '[]'::jsonb;
  v_theo jsonb := '[]'::jsonb;
  v_tok text;
  v_n int;
begin
  v_id := public.tim_fix23_doctor_identity(p_code);
  if v_id is null then
    return jsonb_build_object('prac', v_prac, 'theo', v_theo);
  end if;
  if coalesce(v_id ->> 'email', '') <> '' then
    select g.doctor_type, g.prac_group, g.theo_groups into v_row
      from public.tim_google_users g
     where lower(g.email) = lower(v_id ->> 'email')
       and g.role = 'Doctor' and g.active is distinct from false
     limit 1;
  end if;
  if not found then
    select g.doctor_type, g.prac_group, g.theo_groups into v_row
      from public.tim_google_users g
     where g.role = 'Doctor' and g.active is distinct from false
       and lower(btrim(coalesce(g.name, ''))) = lower(btrim(v_id ->> 'name'))
     limit 1;
  end if;
  if not found then
    return jsonb_build_object('prac', v_prac, 'theo', v_theo);
  end if;
  if coalesce(v_row.doctor_type, '') <> 'theo' then
    foreach v_tok in array string_to_array(coalesce(v_row.prac_group, ''), ',')
    loop
      v_n := public.tim_fix23_prac_int(v_tok);
      if v_n is not null and not (v_prac @> to_jsonb(v_n)) then
        v_prac := v_prac || to_jsonb(v_n);
      end if;
    end loop;
  end if;
  if coalesce(v_row.doctor_type, '') <> 'prac' then
    foreach v_tok in array string_to_array(coalesce(v_row.theo_groups, ''), ',')
    loop
      if upper(btrim(v_tok)) in ('A', 'B')
         and not (v_theo @> to_jsonb(upper(btrim(v_tok)))) then
        v_theo := v_theo || to_jsonb(upper(btrim(v_tok)));
      end if;
    end loop;
  end if;
  return jsonb_build_object('prac', v_prac, 'theo', v_theo);
end;
$$;

revoke execute on function public.tim_fix23_gender_theo(text)
  from public, anon, authenticated;
revoke execute on function public.tim_fix23_prac_int(text)
  from public, anon, authenticated;
revoke execute on function public.tim_fix23_student_gender_scope(text)
  from public, anon, authenticated;
revoke execute on function public.tim_fix23_rep_identity()
  from public, anon, authenticated;
revoke execute on function public.tim_fix23_ann_scope_in_rep(text, text, boolean)
  from public, anon, authenticated;
revoke execute on function public.tim_fix23_doctor_identity(text)
  from public, anon, authenticated;
revoke execute on function public.tim_fix23_doctor_ann_scopes(text)
  from public, anon, authenticated;

-- =====================================================================
-- 1) Announcements (cells 31-32)
-- =====================================================================
alter table public.tim_announcements
  add column if not exists created_by_email text;
alter table public.tim_announcements
  add column if not exists target_scope text;

-- Cell 31: Rep post — own-gender scope only, never ALL, scopeless
-- refused. Signature unchanged (tim_role_publish_fix12.sql).
create or replace function public.tim_rep_post_announcement(
  p_title text,
  p_body text,
  p_hours int,
  p_target_scope text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_rep jsonb;
  v_hours int;
  v_id uuid;
  v_expires timestamptz;
  v_scope text;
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
  v_hours := least(greatest(coalesce(p_hours, 24), 1), 720);
  insert into public.tim_announcements
    (title, body, created_by, created_by_role, created_by_email, expires_at, target_scope)
  values (
    trim(p_title), trim(p_body), v_rep ->> 'name',
    'Representative', v_rep ->> 'email',
    now() + make_interval(hours => v_hours), v_scope)
  returning id, expires_at into v_id, v_expires;
  return jsonb_build_object('ok', true, 'id', v_id, 'expires_at', v_expires,
                            'target_scope', v_scope);
end;
$$;

-- Cell 31: Rep list — ALL (batch-wide) + own-gender scopes + his own
-- posts (so a legacy own post stays deletable). Scopeless = empty.
create or replace function public.tim_rep_list_announcements()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_rep jsonb;
  v_items jsonb;
begin
  v_rep := public.tim_fix23_rep_identity();
  if v_rep is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to list announcements');
  end if;
  delete from public.tim_announcements where expires_at <= now();
  if coalesce(v_rep ->> 'scope', '') = '' then
    return '[]'::jsonb;
  end if;
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id', a.id, 'title', a.title, 'body', a.body,
               'created_by', a.created_by,
               'created_by_role', a.created_by_role,
               'created_by_email', a.created_by_email,
               'created_at', a.created_at, 'expires_at', a.expires_at,
               'target_scope', coalesce(a.target_scope, 'ALL')
             ) as row_json, a.created_at as created_at
        from public.tim_announcements a
       where public.tim_fix23_ann_scope_in_rep(
               a.target_scope, v_rep ->> 'scope', true)
          or (a.created_by_role = 'Representative'
              and lower(coalesce(a.created_by_email, '')) = (v_rep ->> 'email'))
       order by a.created_at desc
       limit 100
    ) s;
  return v_items;
end;
$$;

-- Cell 31: Rep delete — own posts only (unchanged identity gate;
-- verified_gone added so success is proven, not assumed).
create or replace function public.tim_rep_delete_announcement(p_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_rep jsonb;
  v_n int;
begin
  v_rep := public.tim_fix23_rep_identity();
  if v_rep is null then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Representative Google sign-in is required to delete announcements');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'announcement id is required');
  end if;
  delete from public.tim_announcements
   where id = p_id
     and created_by_role = 'Representative'
     and lower(coalesce(created_by_email, '')) = (v_rep ->> 'email');
  get diagnostics v_n = row_count;
  if v_n = 0 then
    return jsonb_build_object('ok', false, 'error', 'not_found_or_not_yours');
  end if;
  return jsonb_build_object('ok', true, 'deleted', v_n,
    'verified_gone', not exists (
      select 1 from public.tim_announcements where id = p_id));
end;
$$;

-- Cell 32: staff list — Admin/SA everything (unchanged); bound
-- Doctor ALL + assigned prac/theo only; shared Doctor code (no
-- identity) ALL only; Student refused (unchanged). Signature
-- unchanged (tim_upload_target_required_fix11.sql newest version).
create or replace function public.tim_list_announcements(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_scopes jsonb;
  v_items jsonb;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to list announcements');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role is null then
    if public.tim_fix23_doctor_identity(trim(p_code)) is not null then
      v_role := 'Doctor';
    end if;
  end if;
  if v_role is null then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  if v_role = 'Student' then
    return jsonb_build_object('ok', false, 'error', 'student_use_scoped_list');
  end if;
  delete from public.tim_announcements where expires_at <= now();
  if v_role in ('Admin', 'Super Admin') then
    select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      into v_items
      from (
        select jsonb_build_object(
                 'id', a.id, 'title', a.title, 'body', a.body,
                 'created_by', a.created_by,
                 'created_by_role', a.created_by_role,
                 'created_by_email', a.created_by_email,
                 'created_at', a.created_at, 'expires_at', a.expires_at,
                 'target_scope', coalesce(a.target_scope, 'ALL')
               ) as row_json, a.created_at as created_at
          from public.tim_announcements a
         order by a.created_at desc
         limit 100
      ) s;
    return v_items;
  end if;
  -- Doctor: ALL + assigned scopes only. Unknown/missing scope rows
  -- (legacy NULL) are batch-wide by the original §84 contract and
  -- stay visible as ALL; a malformed scope string is hidden.
  v_scopes := public.tim_fix23_doctor_ann_scopes(trim(p_code));
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id', a.id, 'title', a.title, 'body', a.body,
               'created_by', a.created_by,
               'created_by_role', a.created_by_role,
               'created_by_email', a.created_by_email,
               'created_at', a.created_at, 'expires_at', a.expires_at,
               'target_scope', coalesce(a.target_scope, 'ALL')
             ) as row_json, a.created_at as created_at
        from public.tim_announcements a
       where a.target_scope is null or a.target_scope = ''
          or a.target_scope = 'ALL'
          or (a.target_scope in ('theo-A', 'theo-B')
              and (v_scopes -> 'theo') @> to_jsonb(substring(a.target_scope from 6)))
          or (a.target_scope ~ '^prac-([1-9]|1[0-9])$'
              and (v_scopes -> 'prac') @> to_jsonb(substring(a.target_scope from 6)::int))
       order by a.created_at desc
       limit 100
    ) s;
  return v_items;
end;
$$;

grant execute on function public.tim_rep_post_announcement(text, text, int, text) to anon, authenticated;
grant execute on function public.tim_rep_list_announcements() to anon, authenticated;
grant execute on function public.tim_rep_delete_announcement(uuid) to anon, authenticated;
grant execute on function public.tim_list_announcements(text) to anon, authenticated;

-- =====================================================================
-- 2) Gender fold + helper oracles (cell 33)
-- =====================================================================

-- tim_ann_my_scopes: fold انثى (no direct hamza compare), unknown
-- gender + no explicit theo letter = NO theo scope (the old prac
-- fallback and hamza-only compare are gone). Prac is canonicalised
-- from roster text. Signature unchanged.
create or replace function public.tim_ann_my_scopes(p_reg_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row record;
  v_norm text;
  v_norm_nozero text;
  v_prac int;
  v_theo text;
begin
  v_norm := btrim(coalesce(p_reg_id, ''));
  v_norm_nozero := ltrim(v_norm, '0');
  if v_norm_nozero = '' then v_norm_nozero := '0'; end if;
  select s.reg_id, s.prac_group, s.group_name, s.theo_group, s.gender
    into v_row
    from public.tim_students s where s.reg_id = v_norm limit 1;
  if not found then
    select s.reg_id, s.prac_group, s.group_name, s.theo_group, s.gender
      into v_row
      from public.tim_students s where s.reg_id = v_norm_nozero limit 1;
  end if;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'unknown student');
  end if;
  v_prac := coalesce(public.tim_fix23_prac_int(v_row.prac_group),
                     public.tim_fix23_prac_int(v_row.group_name));
  v_theo := case
    when coalesce(v_row.theo_group, '') ilike '%Group B%'
         or btrim(coalesce(v_row.theo_group, '')) = 'B'
         or coalesce(v_row.theo_group, '') ilike '%العيال%' then 'B'
    when coalesce(v_row.theo_group, '') ilike '%Group A%'
         or btrim(coalesce(v_row.theo_group, '')) = 'A'
         or coalesce(v_row.theo_group, '') ilike '%البنات%' then 'A'
    else public.tim_fix23_gender_theo(v_row.gender)
  end;
  return jsonb_build_object('ok', true, 'prac', v_prac, 'theo', v_theo);
end;
$$;

-- tim_fix12_student_scope: same fold, unknown = '' theo (the old
-- else-default-A is gone), prac canonical ('05' -> '5').
-- Signature unchanged.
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
begin
  if p_reg_id is null or btrim(p_reg_id) = '' then return; end if;
  select s.reg_id, s.group_name, s.theo_group, s.prac_group, s.gender
    into v_student
    from public.tim_students s
   where s.reg_id = btrim(p_reg_id)
   limit 1;
  if not found then return; end if;
  v_prac := coalesce(public.tim_fix23_prac_int(v_student.prac_group),
                     public.tim_fix23_prac_int(v_student.group_name));
  v_theo := case
    when coalesce(v_student.theo_group, '') ilike '%Group B%'
         or btrim(coalesce(v_student.theo_group, '')) = 'B'
         or coalesce(v_student.theo_group, '') ilike '%العيال%' then 'B'
    when coalesce(v_student.theo_group, '') ilike '%Group A%'
         or btrim(coalesce(v_student.theo_group, '')) = 'A'
         or coalesce(v_student.theo_group, '') ilike '%البنات%' then 'A'
    else public.tim_fix23_gender_theo(v_student.gender)
  end;
  return query select v_prac::text, v_theo;
end;
$$;

-- tim_fix12_student_proof: duplicate linked reg_id fails closed
-- (was limit-1 arbitrary). Signature unchanged.
create or replace function public.tim_fix12_student_proof(p_reg_id text, p_code text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_count int;
begin
  if p_reg_id is null or btrim(p_reg_id) = '' then return false; end if;
  if p_code is null or btrim(p_code) = '' then return false; end if;
  select count(*) into v_count
    from public.tim_google_users g
   where g.linked_student_id = btrim(p_reg_id);
  if v_count <> 1 then return false; end if;
  select g.email into v_email
    from public.tim_google_users g
   where g.linked_student_id = btrim(p_reg_id)
   limit 1;
  if v_email is null then return false; end if;
  return public.tim_validate_student_code(v_email, btrim(p_code));
end;
$$;

-- tim_fix12_doctor_may_reach: prac tokens compared canonically
-- ('05' = '5'). Assignment semantics otherwise unchanged (empty
-- assignment = legacy allow, documented in Batch 4 report).
-- Signature unchanged.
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
  v_prac_n int;
begin
  if p_doctor_name is null or btrim(p_doctor_name) = '' then return false; end if;
  v_prac_n := public.tim_fix23_prac_int(p_prac);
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
    if v_prac_n is not null then
      v_group_ok := v_acct_division in ('prac', 'both');
    elsif p_theo is not null and btrim(coalesce(p_theo, '')) <> '' then
      v_group_ok := v_acct_division in ('theo', 'both');
    else v_group_ok := true;
    end if;
    return v_subject_ok and v_group_ok;
  end if;
  if v_g.doctor_type = 'prac' then
    if v_g.prac_group is null or btrim(v_g.prac_group) = '' then v_group_ok := true;
    else
      v_tokens := string_to_array(v_g.prac_group, ',');
      v_group_ok := v_prac_n is not null and exists (
        select 1 from unnest(v_tokens) t(x)
         where public.tim_fix23_prac_int(t.x) = v_prac_n);
    end if;
  elsif v_g.doctor_type = 'theo' then
    if v_g.theo_groups is null or btrim(v_g.theo_groups) = '' then v_group_ok := true;
    else
      v_tokens := string_to_array(v_g.theo_groups, ',');
      v_group_ok := exists (select 1 from unnest(v_tokens) t(x) where upper(btrim(t.x)) = upper(btrim(coalesce(p_theo, ''))) and btrim(coalesce(p_theo, '')) <> '');
    end if;
  else
    v_group_ok := true;
    if v_g.prac_group is not null and btrim(v_g.prac_group) <> '' and v_prac_n is not null then
      v_tokens := string_to_array(v_g.prac_group, ',');
      v_group_ok := exists (
        select 1 from unnest(v_tokens) t(x)
         where public.tim_fix23_prac_int(t.x) = v_prac_n);
    end if;
    if v_group_ok and v_g.theo_groups is not null and btrim(v_g.theo_groups) <> '' and p_theo is not null and btrim(p_theo) <> '' then
      v_tokens := string_to_array(v_g.theo_groups, ',');
      v_group_ok := exists (select 1 from unnest(v_tokens) t(x) where upper(btrim(t.x)) = upper(btrim(p_theo)));
    end if;
  end if;
  return v_subject_ok and v_group_ok;
end;
$$;

-- Cell 33: proof/scope helpers are oracles when anon-executable.
-- Client verified 2026-12-12: index.html never calls any of these
-- directly (only SECURITY DEFINER RPCs call them internally, as
-- owner). Revoke direct EXECUTE; internal calls keep working.
revoke execute on function public.tim_ann_my_scopes(text)
  from public, anon, authenticated;
do $$ begin
  revoke execute on function public.tim_ann_my_proof(text, text)
    from public, anon, authenticated;
exception when undefined_function then null;
end $$;
revoke execute on function public.tim_fix12_student_proof(text, text)
  from public, anon, authenticated;
revoke execute on function public.tim_fix12_student_scope(text)
  from public, anon, authenticated;
revoke execute on function public.tim_fix12_doctor_may_reach(text, text, text, text)
  from public, anon, authenticated;
do $$ begin
  revoke execute on function public.tim_rep_jwt_email()
    from public, anon, authenticated;
exception when undefined_function then null;
end $$;

-- =====================================================================
-- 3) Messaging (cells 34-36)
-- =====================================================================
-- mailbox: 'boys' / 'girls' for Rep threads (which gender's Rep
-- mailbox owns the thread); NULL for doctor<->student threads and
-- for legacy Rep rows whose student gender cannot be resolved
-- (Admin oversight only, never a Rep — fail closed).
alter table public.tim_messages
  add column if not exists mailbox text;
alter table public.tim_messages
  add column if not exists sender_email text;

-- Cell 36: per-reader read state. One row per (message, reader):
-- 'student:<reg_id>', 'doctor:<name>', 'rep:<email>',
-- 'admin-oversight'. Admin reading can never mark a Rep's mail.
create table if not exists public.tim_message_reads (
  message_id uuid not null references public.tim_messages(id) on delete cascade,
  reader_key text not null,
  read_at timestamptz not null default now(),
  primary key (message_id, reader_key)
);
alter table public.tim_message_reads enable row level security;
-- No policies: RPC-only, like tim_messages itself.

-- Backfill legacy Rep threads into their gender mailbox from the
-- student party's cloud gender. Unresolvable rows stay NULL.
update public.tim_messages m
   set mailbox = public.tim_fix23_student_gender_scope(
         case when m.sender_kind = 'student' then m.sender_ref
              else m.recipient_ref end)
 where m.mailbox is null
   and (m.recipient_kind = 'rep' or m.sender_kind = 'rep')
   and public.tim_fix23_student_gender_scope(
         case when m.sender_kind = 'student' then m.sender_ref
              else m.recipient_ref end) in ('boys', 'girls');

-- Contacts: same shape; the Rep contact now names the student's own
-- gender mailbox. Signature unchanged.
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
      select jsonb_build_object('kind', 'rep',
               'name', case v_mailbox when 'boys' then 'مندوب العيال'
                                      when 'girls' then 'مندوبة البنات'
                                      else 'المندوب' end,
               'subject', '', 'doctor_type', '',
               'mailbox', v_mailbox) as row_json,
             'rep' as kind, 'المندوب' as name
    ) s;
  return v_items;
end;
$$;

-- Send. Signature unchanged.
--  * student: personal-code proof; ->doctor scope-checked;
--    ->rep routes to the student's OWN gender mailbox (unknown
--    gender refused honestly, never a shared mailbox).
--  * doctor: identity bound from job-session token / private code
--    (p_sender_ref claim ignored); ->student scope-checked.
--  * rep: Google JWT Rep (own gender only) OR Admin/SA code
--    (oversight, sender stamped as administration). Scopeless Rep
--    refused. No code is ever asked of a Rep.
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
  v_scope record;
  v_sname text;
  v_sender_ref text;
  v_sender_email text;
  v_mailbox text;
  v_rep jsonb;
  v_doc jsonb;
  v_id uuid;
begin
  if p_sender_kind is null or p_sender_kind not in ('student', 'doctor', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'sender_required');
  end if;
  if p_recipient_kind is null or p_recipient_kind not in ('student', 'doctor', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'recipient_required');
  end if;
  if p_recipient_ref is null or btrim(p_recipient_ref) = '' then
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
  if p_subject is not null and length(p_subject) > 120 then
    return jsonb_build_object('ok', false, 'error', 'subject_too_long');
  end if;

  if p_sender_kind = 'student' then
    if p_sender_ref is null or btrim(p_sender_ref) = '' then
      return jsonb_build_object('ok', false, 'error', 'sender_required');
    end if;
    if not public.tim_fix12_student_proof(btrim(p_sender_ref), p_code) then
      return jsonb_build_object('ok', false, 'error', 'auth_required');
    end if;
    select s.prac, s.theo into v_scope
      from public.tim_fix12_student_scope(btrim(p_sender_ref)) s limit 1;
    if not found then
      return jsonb_build_object('ok', false, 'error', 'student_not_found');
    end if;
    select s.name into v_sname from public.tim_students s
     where s.reg_id = btrim(p_sender_ref) limit 1;
    v_sender_ref := btrim(p_sender_ref);
    if p_recipient_kind = 'doctor' then
      if p_subject is null or btrim(p_subject) = '' then
        return jsonb_build_object('ok', false, 'error', 'subject_required');
      end if;
      if not public.tim_fix12_doctor_may_reach(
           btrim(p_recipient_ref), v_scope.prac, v_scope.theo, btrim(p_subject)) then
        return jsonb_build_object('ok', false, 'error', 'recipient_not_in_scope');
      end if;
    elsif p_recipient_kind = 'rep' then
      v_mailbox := public.tim_fix23_student_gender_scope(btrim(p_sender_ref));
      if v_mailbox not in ('boys', 'girls') then
        return jsonb_build_object('ok', false, 'error', 'rep_mailbox_unknown');
      end if;
      p_recipient_ref := 'rep';
    else
      return jsonb_build_object('ok', false, 'error', 'recipient_required');
    end if;

  elsif p_sender_kind = 'doctor' then
    -- Cell 35: bound identity from the proof; the name claim in
    -- p_sender_ref is never trusted.
    v_doc := public.tim_fix23_doctor_identity(p_code);
    if v_doc is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_identity_required');
    end if;
    if p_recipient_kind <> 'student' then
      return jsonb_build_object('ok', false, 'error', 'recipient_required');
    end if;
    select s.prac, s.theo into v_scope
      from public.tim_fix12_student_scope(btrim(p_recipient_ref)) s limit 1;
    if not found then
      return jsonb_build_object('ok', false, 'error', 'student_not_found');
    end if;
    if not public.tim_fix12_doctor_may_reach(
         v_doc ->> 'name', v_scope.prac, v_scope.theo,
         btrim(coalesce(p_subject, ''))) then
      return jsonb_build_object('ok', false, 'error', 'recipient_not_in_scope');
    end if;
    v_sender_ref := v_doc ->> 'name';
    v_sname := v_doc ->> 'name';
    v_sender_email := nullif(v_doc ->> 'email', '');

  else -- rep sender
    if p_recipient_kind <> 'student' then
      return jsonb_build_object('ok', false, 'error', 'recipient_required');
    end if;
    if not exists (select 1 from public.tim_students s
                    where s.reg_id = btrim(p_recipient_ref)) then
      return jsonb_build_object('ok', false, 'error', 'student_not_found');
    end if;
    v_rep := public.tim_fix23_rep_identity();
    if v_rep is not null then
      if coalesce(v_rep ->> 'scope', '') = '' then
        return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
      end if;
      if public.tim_fix23_student_gender_scope(btrim(p_recipient_ref))
           <> (v_rep ->> 'scope') then
        return jsonb_build_object('ok', false, 'error', 'recipient_not_in_scope');
      end if;
      v_mailbox := v_rep ->> 'scope';
      v_sname := v_rep ->> 'name';
      v_sender_email := v_rep ->> 'email';
    else
      v_role := public.tim_validate_code(btrim(coalesce(p_code, '')));
      if coalesce(v_role, '') not in ('Super Admin', 'Admin') then
        return jsonb_build_object('ok', false, 'error', 'forbidden');
      end if;
      v_mailbox := public.tim_fix23_student_gender_scope(btrim(p_recipient_ref));
      if v_mailbox not in ('boys', 'girls') then v_mailbox := null; end if;
      v_sname := 'الإدارة (إشراف)';
    end if;
    v_sender_ref := 'rep';
  end if;

  insert into public.tim_messages
    (sender_kind, sender_ref, sender_name, recipient_kind,
     recipient_ref, subject, body, mailbox, sender_email)
  values
    (p_sender_kind, v_sender_ref, coalesce(v_sname, v_sender_ref),
     p_recipient_kind, btrim(p_recipient_ref),
     coalesce(btrim(p_subject), ''), btrim(p_body),
     v_mailbox, v_sender_email)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'mailbox', v_mailbox);
end;
$$;

-- List. Signature unchanged; shape = array of rows, now with
-- caller-specific read_at + unread + mailbox. Listing NEVER marks
-- anything read (cell 36) — see tim_mark_my_messages_read.
create or replace function public.tim_list_my_messages(
  p_kind text, p_ref text, p_code text, p_reg_id text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_doc jsonb;
  v_rep jsonb;
  v_reader text;
  v_items jsonb;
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
                 'recipient_kind', m.recipient_kind,
                 'recipient_ref', m.recipient_ref,
                 'subject', m.subject, 'body', m.body,
                 'mailbox', m.mailbox,
                 'read_at', coalesce(r.read_at,
                   case when m.recipient_kind = 'student'
                        then m.read_at end),
                 'unread', (m.recipient_kind = 'student'
                            and r.read_at is null and m.read_at is null),
                 'created_at', m.created_at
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
    v_doc := public.tim_fix23_doctor_identity(p_code);
    if v_doc is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_identity_required');
    end if;
    v_reader := 'doctor:' || (v_doc ->> 'name');
    select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      into v_items
      from (
        select jsonb_build_object(
                 'id', m.id, 'sender_kind', m.sender_kind,
                 'sender_ref', m.sender_ref, 'sender_name', m.sender_name,
                 'recipient_kind', m.recipient_kind,
                 'recipient_ref', m.recipient_ref,
                 'subject', m.subject, 'body', m.body,
                 'mailbox', m.mailbox,
                 'read_at', coalesce(r.read_at,
                   case when m.recipient_kind = 'doctor'
                        then m.read_at end),
                 'unread', (m.recipient_kind = 'doctor'
                            and r.read_at is null and m.read_at is null),
                 'created_at', m.created_at
               ) as row_json, m.created_at as created_at
          from public.tim_messages m
          left join public.tim_message_reads r
            on r.message_id = m.id and r.reader_key = v_reader
         where (m.sender_kind = 'doctor' and m.sender_ref = (v_doc ->> 'name'))
            or (m.recipient_kind = 'doctor' and m.recipient_ref = (v_doc ->> 'name'))
         order by m.created_at desc
         limit 200
      ) s;
    return v_items;

  elsif p_kind = 'rep' then
    v_rep := public.tim_fix23_rep_identity();
    if v_rep is not null then
      if coalesce(v_rep ->> 'scope', '') = '' then
        return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
      end if;
      v_reader := 'rep:' || (v_rep ->> 'email');
      select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
        into v_items
        from (
          select jsonb_build_object(
                   'id', m.id, 'sender_kind', m.sender_kind,
                   'sender_ref', m.sender_ref, 'sender_name', m.sender_name,
                   'recipient_kind', m.recipient_kind,
                   'recipient_ref', m.recipient_ref,
                   'subject', m.subject, 'body', m.body,
                   'mailbox', m.mailbox, 'oversight', false,
                   -- Legacy shared read_at is IGNORED for the Rep
                   -- mailbox: an Admin's old read never marked the
                   -- Rep's mail read (cell 36).
                   'read_at', r.read_at,
                   'unread', (m.recipient_kind = 'rep' and r.read_at is null),
                   'created_at', m.created_at
                 ) as row_json, m.created_at as created_at
            from public.tim_messages m
            left join public.tim_message_reads r
              on r.message_id = m.id and r.reader_key = v_reader
           where (m.recipient_kind = 'rep' or m.sender_kind = 'rep')
             and m.mailbox = (v_rep ->> 'scope')
           order by m.created_at desc
           limit 200
        ) s;
      return v_items;
    end if;
    -- Admin / Super Admin oversight: both mailboxes + legacy rows,
    -- labelled oversight; per-reader state is the admin's own.
    v_role := public.tim_validate_code(btrim(coalesce(p_code, '')));
    if coalesce(v_role, '') not in ('Super Admin', 'Admin') then
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
    v_reader := 'admin-oversight';
    select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      into v_items
      from (
        select jsonb_build_object(
                 'id', m.id, 'sender_kind', m.sender_kind,
                 'sender_ref', m.sender_ref, 'sender_name', m.sender_name,
                 'recipient_kind', m.recipient_kind,
                 'recipient_ref', m.recipient_ref,
                 'subject', m.subject, 'body', m.body,
                 'mailbox', m.mailbox, 'oversight', true,
                 'read_at', r.read_at,
                 'unread', (m.recipient_kind = 'rep' and r.read_at is null),
                 'created_at', m.created_at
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

-- Cell 36: explicit mark-read for ONE opened thread. Same proofs
-- as list; marks only messages addressed to the caller in that
-- thread, under the caller's own reader key.
create or replace function public.tim_mark_my_messages_read(
  p_kind text, p_ref text, p_code text, p_reg_id text,
  p_other_kind text, p_other_ref text, p_subject text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_doc jsonb;
  v_rep jsonb;
  v_reader text;
  v_n int;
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
    v_doc := public.tim_fix23_doctor_identity(p_code);
    if v_doc is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_identity_required');
    end if;
    v_reader := 'doctor:' || (v_doc ->> 'name');
    insert into public.tim_message_reads (message_id, reader_key)
    select m.id, v_reader from public.tim_messages m
     where m.recipient_kind = 'doctor'
       and m.recipient_ref = (v_doc ->> 'name')
       and m.sender_kind = p_other_kind
       and m.sender_ref = btrim(coalesce(p_other_ref, ''))
       and coalesce(m.subject, '') = coalesce(p_subject, '')
    on conflict (message_id, reader_key) do nothing;
  elsif p_kind = 'rep' then
    v_rep := public.tim_fix23_rep_identity();
    if v_rep is not null then
      if coalesce(v_rep ->> 'scope', '') = '' then
        return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
      end if;
      v_reader := 'rep:' || (v_rep ->> 'email');
      insert into public.tim_message_reads (message_id, reader_key)
      select m.id, v_reader from public.tim_messages m
       where m.recipient_kind = 'rep'
         and m.mailbox = (v_rep ->> 'scope')
         and m.sender_kind = p_other_kind
         and m.sender_ref = btrim(coalesce(p_other_ref, ''))
         and coalesce(m.subject, '') = coalesce(p_subject, '')
      on conflict (message_id, reader_key) do nothing;
    else
      v_role := public.tim_validate_code(btrim(coalesce(p_code, '')));
      if coalesce(v_role, '') not in ('Super Admin', 'Admin') then
        return jsonb_build_object('ok', false, 'error', 'forbidden');
      end if;
      v_reader := 'admin-oversight';
      insert into public.tim_message_reads (message_id, reader_key)
      select m.id, v_reader from public.tim_messages m
       where m.recipient_kind = 'rep'
         and m.sender_kind = p_other_kind
         and m.sender_ref = btrim(coalesce(p_other_ref, ''))
         and coalesce(m.subject, '') = coalesce(p_subject, '')
      on conflict (message_id, reader_key) do nothing;
    end if;
  else
    return jsonb_build_object('ok', false, 'error', 'kind_required');
  end if;
  get diagnostics v_n = row_count;
  return jsonb_build_object('ok', true, 'marked', v_n, 'reader', v_reader);
end;
$$;

grant execute on function public.tim_list_my_contacts(text, text) to anon, authenticated;
grant execute on function public.tim_send_message(text, text, text, text, text, text, text) to anon, authenticated;
grant execute on function public.tim_list_my_messages(text, text, text, text) to anon, authenticated;
grant execute on function public.tim_mark_my_messages_read(text, text, text, text, text, text, text) to anon, authenticated;

-- =====================================================================
-- 4) Users list (cell 37) — rep_scope returned; Rep sees own-gender
--    LINKED students only. DROP+CREATE: RETURNS TABLE gains a column.
-- =====================================================================
drop function if exists public.tim_google_list_users(text);
create function public.tim_google_list_users(p_code text default '')
returns table (
  email text, role text, subject text, name text, active boolean,
  linked_student_id text, first_seen timestamptz, last_seen timestamptz,
  code_changed_at timestamptz, job_number text, job_verified_at timestamptz,
  doctor_type text, prac_group text, theo_groups text, rep_scope text
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_rep jsonb;
begin
  if p_code is not null and length(btrim(p_code)) > 0 then
    v_role := public.tim_validate_code(btrim(p_code));
    if v_role in ('Super Admin', 'Admin') then
      return query
        select g.email, g.role, g.subject, g.name, g.active,
               g.linked_student_id, g.first_seen, g.last_seen,
               g.code_changed_at, g.job_number, g.job_verified_at,
               g.doctor_type, g.prac_group, g.theo_groups, g.rep_scope
          from public.tim_google_users g
         order by g.email;
      return;
    end if;
  end if;
  v_rep := public.tim_fix23_rep_identity();
  if v_rep is not null then
    if coalesce(v_rep ->> 'scope', '') = '' then return; end if;
    return query
      select g.email, g.role, g.subject, g.name, g.active,
             g.linked_student_id, g.first_seen, g.last_seen,
             g.code_changed_at, g.job_number, g.job_verified_at,
             g.doctor_type, g.prac_group, g.theo_groups, g.rep_scope
        from public.tim_google_users g
       where g.role = 'Student'
         and g.linked_student_id is not null
         and btrim(g.linked_student_id) <> ''
         and public.tim_fix23_student_gender_scope(g.linked_student_id)
             = (v_rep ->> 'scope')
       order by g.email;
    return;
  end if;
  -- Google JWT Admin (no retained code): full list, as before.
  select g.role into v_role from public.tim_google_users g
   where lower(g.email) = lower(nullif(auth.jwt() ->> 'email', ''))
   limit 1;
  if v_role in ('Super Admin', 'Admin') then
    return query
      select g.email, g.role, g.subject, g.name, g.active,
             g.linked_student_id, g.first_seen, g.last_seen,
             g.code_changed_at, g.job_number, g.job_verified_at,
             g.doctor_type, g.prac_group, g.theo_groups, g.rep_scope
        from public.tim_google_users g
       order by g.email;
    return;
  end if;
  return;
end;
$$;
grant execute on function public.tim_google_list_users(text) to anon, authenticated;

drop function if exists public.tim_google_list_users_jwt();
create function public.tim_google_list_users_jwt()
returns table (
  email text, role text, subject text, name text, active boolean,
  linked_student_id text, first_seen timestamptz, last_seen timestamptz,
  code_changed_at timestamptz, job_number text, job_verified_at timestamptz,
  doctor_type text, prac_group text, theo_groups text, rep_scope text
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_rep jsonb;
begin
  v_rep := public.tim_fix23_rep_identity();
  if v_rep is not null then
    if coalesce(v_rep ->> 'scope', '') = '' then return; end if;
    return query
      select g.email, g.role, g.subject, g.name, g.active,
             g.linked_student_id, g.first_seen, g.last_seen,
             g.code_changed_at, g.job_number, g.job_verified_at,
             g.doctor_type, g.prac_group, g.theo_groups, g.rep_scope
        from public.tim_google_users g
       where g.role = 'Student'
         and g.linked_student_id is not null
         and btrim(g.linked_student_id) <> ''
         and public.tim_fix23_student_gender_scope(g.linked_student_id)
             = (v_rep ->> 'scope')
       order by g.email;
    return;
  end if;
  select g.role into v_role from public.tim_google_users g
   where lower(g.email) = lower(nullif(auth.jwt() ->> 'email', ''))
   limit 1;
  if v_role in ('Super Admin', 'Admin') then
    return query
      select g.email, g.role, g.subject, g.name, g.active,
             g.linked_student_id, g.first_seen, g.last_seen,
             g.code_changed_at, g.job_number, g.job_verified_at,
             g.doctor_type, g.prac_group, g.theo_groups, g.rep_scope
        from public.tim_google_users g
       order by g.email;
    return;
  end if;
  return;
end;
$$;
grant execute on function public.tim_google_list_users_jwt() to anon, authenticated;

-- =====================================================================
-- 5) Roster RPCs (cell 39) — replacements for the client's two direct
--    tim_students reads, created BEFORE the read-all policies drop.
-- =====================================================================

-- Single reg-id lookup for entry: proven by a Google JWT (the
-- student linking his number), a staff code, or a bound doctor.
-- Returns one row only; duplicate reg_id fails closed.
create or replace function public.tim_lookup_student_by_reg_id(
  p_reg_id text, p_code text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_norm text;
  v_nozero text;
  v_count int;
  v_row record;
  v_proven boolean := false;
begin
  v_norm := btrim(coalesce(p_reg_id, ''));
  if v_norm = '' then
    return jsonb_build_object('ok', false, 'error', 'reg_id_required');
  end if;
  if nullif(auth.jwt() ->> 'email', '') is not null then
    v_proven := true;
  elsif p_code is not null and btrim(p_code) <> '' then
    if public.tim_validate_code(btrim(p_code)) in ('Super Admin', 'Admin', 'Doctor') then
      v_proven := true;
    elsif public.tim_fix23_doctor_identity(btrim(p_code)) is not null then
      v_proven := true;
    end if;
  end if;
  if not v_proven then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  v_nozero := ltrim(v_norm, '0');
  if v_nozero = '' then v_nozero := '0'; end if;
  select count(*) into v_count from public.tim_students s
   where s.reg_id in (v_norm, v_nozero);
  if v_count = 0 then
    return jsonb_build_object('ok', true, 'found', false);
  end if;
  if v_count > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
  end if;
  select s.reg_id, s.name, s.group_name, s.theo_group, s.prac_group,
         s.batch, s.gender, s.active
    into v_row
    from public.tim_students s
   where s.reg_id in (v_norm, v_nozero)
   limit 1;
  return jsonb_build_object('ok', true, 'found', true,
    'student', jsonb_build_object(
      'reg_id', v_row.reg_id, 'name', v_row.name,
      'group_name', v_row.group_name, 'theo_group', v_row.theo_group,
      'prac_group', v_row.prac_group, 'batch', v_row.batch,
      'gender', v_row.gender, 'active', v_row.active));
end;
$$;
grant execute on function public.tim_lookup_student_by_reg_id(text, text)
  to anon, authenticated;

-- Full roster for the device merge: proven staff (SA/Admin code,
-- bound doctor) get everyone; a Rep gets his gender only
-- (scope labelled); students / unproven callers are refused —
-- the client then keeps its local cache and merges nothing.
create or replace function public.tim_list_students_roster(
  p_code text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_rep jsonb;
  v_scope text;
  v_rows jsonb;
begin
  v_rep := public.tim_fix23_rep_identity();
  if v_rep is not null then
    v_scope := coalesce(v_rep ->> 'scope', '');
    if v_scope = '' then
      return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
    end if;
  else
    if p_code is not null and btrim(p_code) <> '' then
      v_role := public.tim_validate_code(btrim(p_code));
    end if;
    if v_role in ('Super Admin', 'Admin') then
      v_scope := 'all';
    elsif p_code is not null
          and public.tim_fix23_doctor_identity(btrim(p_code)) is not null then
      v_scope := 'all';
    else
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
  end if;
  select coalesce(jsonb_agg(row_json order by reg_id), '[]'::jsonb)
    into v_rows
    from (
      select jsonb_build_object(
               'reg_id', s.reg_id, 'name', s.name,
               'group_name', s.group_name, 'theo_group', s.theo_group,
               'prac_group', s.prac_group, 'batch', s.batch,
               'gender', s.gender, 'active', s.active
             ) as row_json, s.reg_id as reg_id
        from public.tim_students s
       where v_scope = 'all'
          or public.tim_fix23_student_gender_scope(s.reg_id) = v_scope
       order by s.reg_id
       limit 5000
    ) t;
  return jsonb_build_object('ok', true, 'scope', v_scope,
                            'count', jsonb_array_length(v_rows),
                            'rows', v_rows);
end;
$$;
grant execute on function public.tim_list_students_roster(text)
  to anon, authenticated;

-- =====================================================================
-- 6) Vault (cell 40)
-- =====================================================================
-- Delete: Super Admin code only (same gate as upload). Returns
-- verified_gone proven by re-checking the table.
create or replace function public.tim_delete_vault_file(
  p_code text, p_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_n int;
begin
  if p_code is null or btrim(p_code) = '' then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  if public.tim_validate_code(btrim(p_code)) is distinct from 'Super Admin' then
    return jsonb_build_object('ok', false, 'error', 'forbidden: Super Admin code required');
  end if;
  if p_id is null or btrim(p_id) = '' then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  delete from public.tim_vault_files where id = btrim(p_id);
  get diagnostics v_n = row_count;
  return jsonb_build_object('ok', true, 'id', btrim(p_id),
    'deleted', v_n,
    'already_gone', v_n = 0,
    'verified_gone', not exists (
      select 1 from public.tim_vault_files where id = btrim(p_id)));
end;
$$;
grant execute on function public.tim_delete_vault_file(text, text)
  to anon, authenticated;

-- List/get permission: any proven role code (unchanged) OR a proven
-- Google JWT with an active account row (Rep/Admin/Doctor/linked
-- student — ملزمة is for everyone; no-code roles can now sync).
create or replace function public.tim_fix23_vault_reader_ok(p_code text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
begin
  if p_code is not null and btrim(p_code) <> '' then
    begin
      if public.tim_fx1_any_code_role(btrim(p_code)) is not null then
        return true;
      end if;
    exception when others then
      null;
    end;
    if public.tim_fix23_doctor_identity(btrim(p_code)) is not null then
      return true;
    end if;
  end if;
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then return false; end if;
  return exists (
    select 1 from public.tim_google_users g
     where lower(g.email) = lower(v_email)
       and g.active is distinct from false);
end;
$$;
revoke execute on function public.tim_fix23_vault_reader_ok(text)
  from public, anon, authenticated;

create or replace function public.tim_list_vault_files(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_items jsonb;
begin
  if not public.tim_fix23_vault_reader_ok(p_code) then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  select coalesce(jsonb_agg(row_json order by uploaded_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id', f.id, 'title', f.title, 'file_name', f.file_name,
               'subject', f.subject, 'category', f.category,
               'lec_num', f.lec_num, 'doctor', f.doctor,
               'author', f.author, 'batch', f.batch,
               'description', f.description, 'high_yield', f.high_yield,
               'size_bytes', f.size_bytes, 'version', f.version,
               'storage_path', f.storage_path, 'public_url', f.public_url,
               'uploaded_at', f.uploaded_at,
               'uploaded_by_role', f.uploaded_by_role,
               'uploaded_by_name', f.uploaded_by_name,
               'uploaded_by_email', f.uploaded_by_email,
               'uploaded_by_job_number', f.uploaded_by_job_number
             ) as row_json, f.uploaded_at as uploaded_at
        from public.tim_vault_files f
       order by f.uploaded_at desc
       limit 200
    ) s;
  return v_items;
end;
$$;
grant execute on function public.tim_list_vault_files(text) to anon, authenticated;

create or replace function public.tim_get_vault_file(p_code text, p_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  f public.tim_vault_files%rowtype;
begin
  if not public.tim_fix23_vault_reader_ok(p_code) then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  if p_id is null or length(btrim(p_id)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into f from public.tim_vault_files where id = btrim(p_id);
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  return jsonb_build_object(
    'ok', true, 'id', f.id, 'file_name', f.file_name,
    'mime_type', 'application/pdf', 'data_base64', f.data_base64,
    'title', f.title, 'subject', f.subject,
    'uploaded_by_role', f.uploaded_by_role,
    'uploaded_by_name', f.uploaded_by_name,
    'uploaded_by_email', f.uploaded_by_email);
end;
$$;
grant execute on function public.tim_get_vault_file(text, text) to anon, authenticated;

-- =====================================================================
-- 7) B-13 policy closures (cells 38-39) — LAST, after every
--    replacement RPC above exists.
-- =====================================================================
-- Cell 38: tim_doctors — client never reads/writes it directly
-- (verified); doctor data arrives via SECURITY DEFINER RPCs which
-- bypass RLS as owner. Drop ALL policies (read_all + the
-- ALL-authenticated write policy tim_doctors_write_auth).
do $$
declare
  r record;
begin
  for r in
    select policyname from pg_policies
     where schemaname = 'public' and tablename = 'tim_doctors'
  loop
    execute format('drop policy if exists %I on public.tim_doctors',
                   r.policyname);
  end loop;
end $$;
alter table public.tim_doctors enable row level security;

-- Cell 39: tim_students — drop the read-all policies (anon +
-- authenticated). Entry/roster now ride the RPCs in section 5.
do $$
declare
  r record;
begin
  for r in
    select policyname from pg_policies
     where schemaname = 'public' and tablename = 'tim_students'
  loop
    execute format('drop policy if exists %I on public.tim_students',
                   r.policyname);
  end loop;
end $$;
alter table public.tim_students enable row level security;

-- =====================================================================
-- 8) VERIFICATION (read-only; expect the PASS values in comments)
-- =====================================================================
-- Expect: 0 rows (no policies left on either B-13 table).
select tablename, policyname, cmd, roles
  from pg_policies
 where schemaname = 'public'
   and tablename in ('tim_doctors', 'tim_students')
 order by tablename, policyname;

-- Expect: every function below present (16 rows).
select p.proname, pg_get_function_identity_arguments(p.oid) as args
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and p.proname in ('tim_rep_post_announcement',
                     'tim_rep_list_announcements',
                     'tim_rep_delete_announcement',
                     'tim_list_announcements',
                     'tim_ann_my_scopes',
                     'tim_fix12_student_scope',
                     'tim_send_message', 'tim_list_my_messages',
                     'tim_mark_my_messages_read',
                     'tim_google_list_users',
                     'tim_google_list_users_jwt',
                     'tim_lookup_student_by_reg_id',
                     'tim_list_students_roster',
                     'tim_delete_vault_file',
                     'tim_list_vault_files', 'tim_get_vault_file')
 order by p.proname, args;

-- Expect: 0 rows — no anon/authenticated EXECUTE on the oracles.
select routine_name, grantee
  from information_schema.routine_privileges
 where routine_schema = 'public'
   and routine_name in ('tim_ann_my_scopes', 'tim_ann_my_proof',
                        'tim_fix12_student_proof',
                        'tim_fix12_student_scope',
                        'tim_fix12_doctor_may_reach',
                        'tim_fix23_rep_identity',
                        'tim_fix23_doctor_identity')
   and grantee in ('anon', 'authenticated', 'PUBLIC');

-- Expect: forbidden / invalid access code / auth_required —
-- unproven callers get nothing from the new gates.
select public.tim_list_students_roster('bogus-code-fix23') as roster_bogus_expect_forbidden,
       public.tim_list_announcements('bogus-code-fix23') as ann_bogus_expect_invalid,
       public.tim_lookup_student_by_reg_id('00000000', 'bogus-code-fix23') as lookup_bogus_expect_auth,
       public.tim_delete_vault_file('bogus-code-fix23', 'nope') as vault_bogus_expect_forbidden;

-- Expect: rep_scope column present in both users-list shapes
-- (2 rows: one per function).
select p.proname
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and p.proname in ('tim_google_list_users', 'tim_google_list_users_jwt')
   and pg_get_function_result(p.oid) like '%rep_scope%'
 order by p.proname;
