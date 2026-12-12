-- =====================================================================
-- TRUST IN MED — Bundle A2 (SQL #43): hash upgrade.
-- Parent runs AFTER #42, in order. Idempotent CREATE OR REPLACE.
-- Worker did NOT run this file.
--
-- WHAT CHANGES
--  * Stored code hashes migrate from single-round SHA-256
--    ("tim::" + code, tim_hash_code) to bcrypt via pgcrypto
--    crypt()/gen_salt('bf', 10). pgcrypto already lives in the
--    `extensions` schema on this project (tim_hash_code calls
--    extensions.digest), so crypt/gen_salt are extensions.* too;
--    the create-extension line below is a no-op safeguard.
--  * Stored format is self-describing: 'tim2:' || bcrypt hash.
--    Legacy rows are bare 64-hex. Anything else fails closed.
--  * Bcrypt input is the legacy hex digest (64 chars), never the
--    raw code: avoids bcrypt's 72-byte truncation for long codes,
--    and lets a client-sent legacy hash still be checked against
--    a migrated row (tim_code_verify_hash) during the transition.
--  * DUAL VERIFY everywhere: legacy and tim2 rows both verify.
--    No lockout: an unmigrated code keeps working until its first
--    successful verify upgrades it (upgrade-on-verify at the entry
--    paths: shared validate, student personal, doctor login /
--    doctor personal). Set/rotation paths store tim2 immediately.
--  * Upgrade does NOT touch code_changed_at and migrates the
--    device-session fingerprint (which IS the stored hash) in the
--    same transaction, so saved sessions survive the upgrade and
--    nobody is asked to re-type a code (owner enter-once rule).
--  * Device tokens (timdev_*, 180-day) and doctor job-session
--    tokens stay fast SHA-256 at rest: they are high-entropy
--    random values (not human codes), so offline brute force is
--    not the threat; bcrypt would also break token lookup by hash.
--    The rate-limit caller key (IP hash) is unchanged likewise.
--  * Plaintext codes travel only over the same HTTPS RPC channel
--    that already carries them (validate/login/set_codes/admin
--    set-doctor). Nothing here logs or stores a plaintext code;
--    audit rows keep their existing value-free wording.
--  * Weak-code refusal: plaintext paths use tim_fix23_weak_code23;
--    legacy client-hash paths keep tim_fix23_weak_hash23, now
--    format-aware. Duplicate checks verify against both formats,
--    scoped to the doctor sets (small) — see honest limits in
--    BUNDLE-A-NOTES.md (student-code duplicate scan after full
--    migration is legacy + staff rows only; student entry is
--    email-bound, so a duplicate student code opens nothing).
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

-- ---- core helpers (internal only) -----------------------------------
create or replace function public.tim_code_hash_new(p_code text)
returns text language plpgsql security definer set search_path = public as $$
begin
  if p_code is null or btrim(p_code) = '' then return null; end if;
  return 'tim2:' || extensions.crypt(
    public.tim_hash_code(btrim(p_code)), extensions.gen_salt('bf', 10));
end $$;
revoke execute on function public.tim_code_hash_new(text)
  from public, anon, authenticated;

create or replace function public.tim_code_is_legacy(p_stored text)
returns boolean language sql immutable as $$
  select coalesce(btrim(p_stored), '') ~ '^[0-9a-f]{64}$' $$;
revoke execute on function public.tim_code_is_legacy(text)
  from public, anon, authenticated;

-- Dual verify: plaintext code vs stored hash, either format.
-- NULL/empty/bogus-format stored values and empty codes refuse.
create or replace function public.tim_code_verify(p_code text, p_stored text)
returns boolean language plpgsql security definer set search_path = public cost 10000 as $$
declare v_stored text := btrim(coalesce(p_stored, ''));
begin
  if p_code is null or btrim(p_code) = '' or v_stored = '' then
    return false;
  end if;
  if v_stored ~ '^tim2:\$2[aby]\$[0-9]{2}\$[./A-Za-z0-9]{53}$' then
    return extensions.crypt(public.tim_hash_code(btrim(p_code)),
             substring(v_stored from 6)) = substring(v_stored from 6);
  end if;
  if v_stored ~ '^[0-9a-f]{64}$' then
    return public.tim_hash_code(btrim(p_code)) = v_stored;
  end if;
  return false;
exception when others then
  return false;
end $$;
revoke execute on function public.tim_code_verify(text, text)
  from public, anon, authenticated;

-- Dual verify for a client-sent LEGACY hash (transition paths that
-- still receive p_new_hash): works against both stored formats
-- because the bcrypt input is exactly that legacy hex digest.
create or replace function public.tim_code_verify_hash(p_hash text, p_stored text)
returns boolean language plpgsql security definer set search_path = public cost 10000 as $$
declare
  v_hash text := lower(btrim(coalesce(p_hash, '')));
  v_stored text := btrim(coalesce(p_stored, ''));
begin
  if v_hash !~ '^[0-9a-f]{64}$' or v_stored = '' then return false; end if;
  if v_stored ~ '^tim2:\$2[aby]\$[0-9]{2}\$[./A-Za-z0-9]{53}$' then
    return extensions.crypt(v_hash, substring(v_stored from 6))
           = substring(v_stored from 6);
  end if;
  if v_stored ~ '^[0-9a-f]{64}$' then return v_hash = v_stored; end if;
  return false;
exception when others then
  return false;
end $$;
revoke execute on function public.tim_code_verify_hash(text, text)
  from public, anon, authenticated;

-- Duplicate probe over the DOCTOR sets only (small; bcrypt verify
-- per row). p_code is plaintext. Exclusions by doctor name / email.
create or replace function public.tim_a2_doctor_code_taken(
  p_code text, p_exclude_name text, p_exclude_email text)
returns boolean language plpgsql security definer set search_path = public as $$
declare a record; g record;
begin
  if p_code is null or btrim(p_code) = '' then return false; end if;
  -- Explicit loops over the DOCTOR sets only: a WHERE-scan could
  -- bcrypt-verify every student row before filtering by role.
  for a in select name, code_hash from public.tim_doctor_accounts loop
    if lower(btrim(a.name)) is distinct from
         lower(btrim(coalesce(p_exclude_name, '')))
       and public.tim_code_verify(p_code, a.code_hash) then
      return true;
    end if;
  end loop;
  for g in select email, personal_code_hash from public.tim_google_users
            where role = 'Doctor' loop
    if lower(g.email) is distinct from
         lower(btrim(coalesce(p_exclude_email, '')))
       and public.tim_code_verify(p_code, g.personal_code_hash) then
      return true;
    end if;
  end loop;
  return false;
end $$;
revoke execute on function public.tim_a2_doctor_code_taken(text, text, text)
  from public, anon, authenticated;

-- Same probe for a client-sent legacy hash (old set paths).
create or replace function public.tim_a2_doctor_hash_taken(
  p_hash text, p_exclude_name text, p_exclude_email text)
returns boolean language plpgsql security definer set search_path = public as $$
declare a record; g record;
begin
  for a in select name, code_hash from public.tim_doctor_accounts loop
    if lower(btrim(a.name)) is distinct from
         lower(btrim(coalesce(p_exclude_name, '')))
       and public.tim_code_verify_hash(p_hash, a.code_hash) then
      return true;
    end if;
  end loop;
  for g in select email, personal_code_hash from public.tim_google_users
            where role = 'Doctor' loop
    if lower(g.email) is distinct from
         lower(btrim(coalesce(p_exclude_email, '')))
       and public.tim_code_verify_hash(p_hash, g.personal_code_hash) then
      return true;
    end if;
  end loop;
  return false;
end $$;
revoke execute on function public.tim_a2_doctor_hash_taken(text, text, text)
  from public, anon, authenticated;

-- ---- upgrade-on-verify (best effort; never blocks a proven entry) ---
create or replace function public.tim_a2_upgrade_shared(
  p_role text, p_code text, p_old text)
returns void language plpgsql security definer set search_path = public as $$
declare v_new text; v_n int := 0;
begin
  if not public.tim_code_is_legacy(p_old) then return; end if;
  v_new := public.tim_code_hash_new(p_code);
  if v_new is null then return; end if;
  if p_role = 'Super Admin' then
    update public.tim_access_codes set super_hash = v_new
     where id = 'official' and super_hash = p_old;
  elsif p_role = 'Admin' then
    update public.tim_access_codes set admin_hash = v_new
     where id = 'official' and admin_hash = p_old;
  elsif p_role = 'Doctor' then
    update public.tim_access_codes set doctor_hash = v_new
     where id = 'official' and doctor_hash = p_old;
  elsif p_role = 'Student' then
    update public.tim_access_codes set student_hash = v_new
     where id = 'official' and student_hash = p_old;
  else
    return;
  end if;
  get diagnostics v_n = row_count;
  if v_n = 1 then
    -- Fingerprint IS the old hash: follow it or saved sessions die.
    update public.tim_device_sessions set fingerprint = v_new
     where proof_kind = 'shared' and role = p_role
       and fingerprint = p_old;
  end if;
exception when others then
  null;  -- proven entry stands; next verify retries the upgrade
end $$;
revoke execute on function public.tim_a2_upgrade_shared(text, text, text)
  from public, anon, authenticated;

create or replace function public.tim_a2_upgrade_personal(
  p_email text, p_code text, p_old text)
returns void language plpgsql security definer set search_path = public as $$
declare v_new text; v_n int := 0;
begin
  if not public.tim_code_is_legacy(p_old) then return; end if;
  v_new := public.tim_code_hash_new(p_code);
  if v_new is null then return; end if;
  -- code_changed_at deliberately untouched: this is not a code
  -- change, and offline trust version checks compare against it.
  update public.tim_google_users set personal_code_hash = v_new
   where lower(email) = lower(btrim(coalesce(p_email, '')))
     and personal_code_hash = p_old;
  get diagnostics v_n = row_count;
  if v_n >= 1 then
    update public.tim_device_sessions set fingerprint = v_new
     where proof_kind = 'personal'
       and lower(coalesce(email, '')) = lower(btrim(coalesce(p_email, '')))
       and fingerprint = p_old;
  end if;
exception when others then
  null;
end $$;
revoke execute on function public.tim_a2_upgrade_personal(text, text, text)
  from public, anon, authenticated;

create or replace function public.tim_a2_upgrade_doctor_account(
  p_name text, p_code text, p_old text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.tim_code_is_legacy(p_old) then return; end if;
  update public.tim_doctor_accounts
     set code_hash = public.tim_code_hash_new(p_code)
   where name = p_name and code_hash = p_old;
exception when others then
  null;
end $$;
revoke execute on function public.tim_a2_upgrade_doctor_account(text, text, text)
  from public, anon, authenticated;

-- Weak-hash refusal, format-aware (legacy client hash or tim2).
create or replace function public.tim_fix23_weak_hash23(p_hash text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_h text := btrim(coalesce(p_hash, ''));
  v_weak text[] := array['password','password1','password123',
    'qwerty123','12345678','123456789','87654321','00000000',
    '11111111','doctor123','trust123','student123'];
  v_w text;
begin
  if lower(v_h) ~ '^[0-9a-f]{64}$' then
    foreach v_w in array v_weak loop
      if lower(v_h) = public.tim_hash_code(v_w) then return true; end if;
    end loop;
    return false;
  end if;
  if v_h ~ '^tim2:\$2[aby]\$[0-9]{2}\$[./A-Za-z0-9]{53}$' then
    foreach v_w in array v_weak loop
      if public.tim_code_verify(v_w, v_h) then return true; end if;
    end loop;
    return false;
  end if;
  return true;
end;
$$;
revoke execute on function public.tim_fix23_weak_hash23(text)
  from public, anon, authenticated;


-- ---- shared-code validate (#38 body, dual verify + upgrade) ---------
create or replace function public.tim_validate_code(p_code text)
returns text language plpgsql security definer set search_path = public as $$
declare
  r public.tim_access_codes%rowtype; v_code text := btrim(coalesce(p_code,''));
  s public.tim_device_sessions%rowtype; g public.tim_google_users%rowtype;
begin
  if v_code = '' then return null; end if;
  -- Device token: proof for ITS role only (silent SA/Admin restore).
  -- High-entropy random token: fast hash at rest stays (see header).
  if v_code like 'timdev_%' then
    select * into s from public.tim_device_sessions
     where token_hash = public.tim_hash_code(v_code);
    if not found or s.revoked_at is not null or s.expires_at <= now()
       or s.role not in ('Super Admin','Admin','Doctor','Student') then
      if public.tim_rate_note23('device-token') then perform pg_sleep(1.5); end if;
      return null;
    end if;
    if s.proof_kind in ('shared','personal','job')
       and public.tim_device_fingerprint23(s.role, coalesce(s.email,''), s.proof_kind)
           is distinct from s.fingerprint then
      return null;
    end if;
    if s.email is not null and s.email <> '' and s.proof_kind <> 'shared' then
      select * into g from public.tim_google_users where lower(email) = lower(s.email);
      if not found or g.active is distinct from true then return null; end if;
      if (case when g.role = 'Super Admin' then 'Student' else coalesce(g.role,'') end) is distinct from s.role then return null; end if;
      if s.role = 'Student' and nullif(btrim(coalesce(g.linked_student_id,'')),'') is null then return null; end if;
      if s.role = 'Doctor' and (nullif(btrim(coalesce(g.subject,'')),'') is null or nullif(regexp_replace(coalesce(g.job_number,''),'[\s-]','','g'),'') is null) then return null; end if;
    end if;
    return s.role;
  end if;
  select * into r from public.tim_access_codes where id = 'official';
  if not found then return null; end if;
  -- Correct code always works (no weaponisable lockout), either format.
  if public.tim_code_verify(v_code, r.super_hash) then
    perform public.tim_a2_upgrade_shared('Super Admin', v_code, r.super_hash);
    return 'Super Admin';
  end if;
  if public.tim_code_verify(v_code, r.admin_hash) then
    perform public.tim_a2_upgrade_shared('Admin', v_code, r.admin_hash);
    return 'Admin';
  end if;
  if public.tim_code_verify(v_code, r.doctor_hash) then
    perform public.tim_a2_upgrade_shared('Doctor', v_code, r.doctor_hash);
    return 'Doctor';
  end if;
  if public.tim_code_verify(v_code, r.student_hash) then
    perform public.tim_a2_upgrade_shared('Student', v_code, r.student_hash);
    return 'Student';
  end if;
  if public.tim_rate_note23('shared-code') then perform pg_sleep(1.5); end if;
  return null;
end $$;
grant execute on function public.tim_validate_code(text) to anon, authenticated;

-- ---- student personal validate (#33 body, dual verify + upgrade) ----
create or replace function public.tim_validate_student_code(p_email text, p_code text)
returns boolean language plpgsql security definer set search_path = public as $$
declare stored text; is_active boolean; v_email text := lower(btrim(coalesce(p_email,'')));
begin
  if v_email = '' or btrim(coalesce(p_code,'')) = '' then return false; end if;
  select personal_code_hash, active into stored, is_active
    from public.tim_google_users where lower(email) = v_email;
  if not found then
    if public.tim_rate_note23('personal', v_email) then perform pg_sleep(1.5); end if;
    return false;
  end if;
  if is_active is false or stored is null then return false; end if;
  if public.tim_code_verify(btrim(p_code), stored) then
    perform public.tim_a2_upgrade_personal(v_email, btrim(p_code), stored);
    perform public.tim_rate_clear('student:' || v_email);
    return true;
  end if;
  if public.tim_rate_note23('personal', v_email) then perform pg_sleep(1.5); end if;
  return false;
end $$;
grant execute on function public.tim_validate_student_code(text, text) to anon, authenticated;

create or replace function public.tim_validate_student_code_checked(p_email text, p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g record; v_email text := lower(btrim(coalesce(p_email,'')));
begin
  if v_email = '' or btrim(coalesce(p_code,'')) = '' then return jsonb_build_object('ok',false,'error','bad-code'); end if;
  select role, active, personal_code_hash into g from public.tim_google_users where lower(email)=v_email;
  if not found then
    if public.tim_rate_note23('personal', v_email) then perform pg_sleep(1.5); end if;
    return jsonb_build_object('ok',false,'error','bad-code');
  end if;
  if g.active is distinct from true then return jsonb_build_object('ok',false,'error','inactive'); end if;
  if coalesce(g.personal_code_hash,'') = '' then return jsonb_build_object('ok',false,'error','no-code'); end if;
  if public.tim_code_verify(btrim(p_code), g.personal_code_hash) then
    perform public.tim_a2_upgrade_personal(v_email, btrim(p_code), g.personal_code_hash);
    perform public.tim_rate_clear('student:' || v_email);
    return jsonb_build_object('ok',true,'role',case when g.role='Super Admin' then 'Student' else coalesce(g.role,'Student') end);
  end if;
  if public.tim_rate_note23('personal', v_email) then perform pg_sleep(1.5); end if;
  return jsonb_build_object('ok',false,'error','bad-code');
end $$;
grant execute on function public.tim_validate_student_code_checked(text,text) to anon, authenticated;

-- ---- doctor login, section-67 (#36 body, dual verify + upgrade) -----
create or replace function public.tim_doctor_login(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_n int;
  v_a record;
begin
  if btrim(coalesce(p_code, '')) = '' then return null; end if;
  select count(*) into v_n from public.tim_doctor_accounts a
   where a.active is distinct from false
     and public.tim_code_verify(btrim(p_code), a.code_hash);
  if v_n <> 1 then return null; end if;
  select a.name, a.subjects, a.division, a.email, a.code_hash into v_a
    from public.tim_doctor_accounts a
   where a.active is distinct from false
     and public.tim_code_verify(btrim(p_code), a.code_hash);
  if coalesce(btrim(v_a.email), '') <> ''
     and not exists (select 1 from public.tim_google_users g
                      where lower(g.email) = lower(v_a.email)
                        and g.role = 'Doctor'
                        and g.active is distinct from false) then
    return null;
  end if;
  perform public.tim_a2_upgrade_doctor_account(v_a.name, btrim(p_code), v_a.code_hash);
  return jsonb_build_object('name', v_a.name,
    'subjects', coalesce(v_a.subjects, '[]'::jsonb),
    'division', v_a.division, 'email', coalesce(v_a.email, ''));
end;
$$;
grant execute on function public.tim_doctor_login(text)
  to anon, authenticated;

-- ---- doctor personal validate (#38 body, dual verify + upgrade) -----
create or replace function public.tim_doctor_validate_personal_code(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_n int; v_g record;
begin
  if btrim(coalesce(p_code,'')) = '' then return jsonb_build_object('ok',false,'error','bad-code'); end if;
  select count(*) into v_n from public.tim_google_users g
   where g.role='Doctor' and g.active is true
     and public.tim_code_verify(btrim(p_code), g.personal_code_hash);
  if v_n <> 1 or exists(select 1 from public.tim_doctor_accounts a
                         where public.tim_code_verify(btrim(p_code), a.code_hash)) then
    if public.tim_rate_note23('doctor-personal') then perform pg_sleep(1.5); end if;
    return jsonb_build_object('ok',false,'error',case when v_n>1 then 'duplicate' else 'bad-code' end);
  end if;
  select lower(g.email) as email,g.name,g.subject,g.job_number,g.doctor_type,g.prac_group,g.theo_groups,g.personal_code_hash into v_g
    from public.tim_google_users g
   where g.role='Doctor' and g.active is true
     and public.tim_code_verify(btrim(p_code), g.personal_code_hash);
  if nullif(btrim(coalesce(v_g.subject,'')),'') is null then return jsonb_build_object('ok',false,'error','no-subject'); end if;
  if nullif(public.tim_fix23_norm_job23(v_g.job_number),'') is null then return jsonb_build_object('ok',false,'error','no-job'); end if;
  perform public.tim_a2_upgrade_personal(v_g.email, btrim(p_code), v_g.personal_code_hash);
  return jsonb_build_object('ok',true,'name',v_g.name,'subject',coalesce(v_g.subject,''),'email',coalesce(v_g.email,''),'job_number',coalesce(v_g.job_number,''),'doctor_type',coalesce(v_g.doctor_type,''),'prac_group',coalesce(v_g.prac_group,''),'theo_groups',coalesce(v_g.theo_groups,''));
end $$;
grant execute on function public.tim_doctor_validate_personal_code(text) to anon, authenticated;

-- ---- bound doctor identity (#35 body, dual verify + upgrade) --------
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
  v_old text;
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
   where public.tim_code_verify(btrim(p_code), a.code_hash)
     and a.active is distinct from false;
  if v_count <> 1 then return null; end if;
  select a.name, coalesce(a.email, ''), a.code_hash into v_name, v_email, v_old
    from public.tim_doctor_accounts a
   where public.tim_code_verify(btrim(p_code), a.code_hash)
     and a.active is distinct from false
   limit 1;
  perform public.tim_a2_upgrade_doctor_account(v_name, btrim(p_code), v_old);
  return jsonb_build_object('name', btrim(v_name),
                            'email', lower(btrim(coalesce(v_email, ''))),
                            'job_number', '');
end;
$$;
revoke execute on function public.tim_fix23_doctor_identity(text)
  from public, anon, authenticated;


-- ---- rotation (#37 body: bcrypt store, plaintext duplicate check) ---
create or replace function public.tim_set_codes(
  p_current_super text, p_student text, p_doctor text,
  p_admin text, p_new_super text)
returns int language plpgsql security definer set search_path = public as $$
declare
  r public.tim_access_codes%rowtype;
  v_student text; v_doctor text; v_admin text; v_super text;
  v_plain text[];
begin
  select * into r from public.tim_access_codes where id = 'official';
  if not found then
    raise exception 'codes not bootstrapped: owner must insert the initial row from the SQL editor';
  end if;
  if not public.tim_code_verify(trim(coalesce(p_current_super, '')), r.super_hash) then
    raise exception 'current super admin code is incorrect';
  end if;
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
  -- Duplicate check on PLAINTEXTS of new codes (salted hashes of the
  -- same code differ) and against unchanged stored rows (dual
  -- verify). Unchanged super code is the proven current code.
  v_plain := array_remove(array[
    nullif(trim(coalesce(p_student, '')), ''),
    nullif(trim(coalesce(p_doctor, '')), ''),
    nullif(trim(coalesce(p_admin, '')), ''),
    nullif(trim(coalesce(p_new_super, '')), '')], null);
  if (select count(*) from (select distinct unnest(v_plain)) d)
     is distinct from coalesce(array_length(v_plain, 1), 0) then
    raise exception 'duplicate_code: each role must have a different code';
  end if;
  if (coalesce(trim(p_student), '') <> '' and (
        (coalesce(trim(p_doctor), '') = '' and public.tim_code_verify(trim(p_student), r.doctor_hash))
     or (coalesce(trim(p_admin), '') = '' and public.tim_code_verify(trim(p_student), r.admin_hash))
     or (coalesce(trim(p_new_super), '') = '' and public.tim_code_verify(trim(p_student), r.super_hash))))
  or (coalesce(trim(p_doctor), '') <> '' and (
        (coalesce(trim(p_student), '') = '' and public.tim_code_verify(trim(p_doctor), r.student_hash))
     or (coalesce(trim(p_admin), '') = '' and public.tim_code_verify(trim(p_doctor), r.admin_hash))
     or (coalesce(trim(p_new_super), '') = '' and public.tim_code_verify(trim(p_doctor), r.super_hash))))
  or (coalesce(trim(p_admin), '') <> '' and (
        (coalesce(trim(p_student), '') = '' and public.tim_code_verify(trim(p_admin), r.student_hash))
     or (coalesce(trim(p_doctor), '') = '' and public.tim_code_verify(trim(p_admin), r.doctor_hash))
     or (coalesce(trim(p_new_super), '') = '' and public.tim_code_verify(trim(p_admin), r.super_hash))))
  or (coalesce(trim(p_new_super), '') <> '' and (
        (coalesce(trim(p_student), '') = '' and public.tim_code_verify(trim(p_new_super), r.student_hash))
     or (coalesce(trim(p_doctor), '') = '' and public.tim_code_verify(trim(p_new_super), r.doctor_hash))
     or (coalesce(trim(p_admin), '') = '' and public.tim_code_verify(trim(p_new_super), r.admin_hash)))) then
    raise exception 'duplicate_code: each role must have a different code';
  end if;
  v_student := case when coalesce(trim(p_student), '') = ''
    then r.student_hash else public.tim_code_hash_new(trim(p_student)) end;
  v_doctor := case when coalesce(trim(p_doctor), '') = ''
    then r.doctor_hash else public.tim_code_hash_new(trim(p_doctor)) end;
  v_admin := case when coalesce(trim(p_admin), '') = ''
    then r.admin_hash else public.tim_code_hash_new(trim(p_admin)) end;
  -- Unchanged super code: upgrade its hash now (plaintext proven).
  v_super := case when coalesce(trim(p_new_super), '') = ''
    then case when public.tim_code_is_legacy(r.super_hash)
              then public.tim_code_hash_new(trim(p_current_super))
              else r.super_hash end
    else public.tim_code_hash_new(trim(p_new_super)) end;
  update public.tim_access_codes set
    student_hash = v_student, doctor_hash = v_doctor,
    admin_hash = v_admin, super_hash = v_super,
    codes_version = codes_version + 1, updated_at = now()
  where id = 'official'
  returning codes_version into r.codes_version;
  if coalesce(trim(p_new_super), '') = ''
     and public.tim_code_is_legacy(r.super_hash) then
    -- Same code, stronger hash: saved SA sessions must survive.
    update public.tim_device_sessions set fingerprint = v_super
     where proof_kind = 'shared' and role = 'Super Admin'
       and fingerprint = r.super_hash;
  end if;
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
grant execute on function public.tim_set_codes(text, text, text, text, text) to anon, authenticated;

-- ---- admin set doctor (#36 body: bcrypt store, weak + duplicate) ----
create or replace function public.tim_admin_set_doctor(
  p_code text, p_name text, p_subjects jsonb, p_division text,
  p_new_code text, p_active boolean)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text := public.tim_validate_code(btrim(coalesce(p_code, '')));
  v_hash text;
begin
  if coalesce(v_role, '') not in ('Admin', 'Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if btrim(coalesce(p_name, '')) = '' then
    return jsonb_build_object('ok', false, 'error', 'doctor name is required');
  end if;
  if coalesce(p_division, '') not in ('prac', 'theo', 'both') then
    return jsonb_build_object('ok', false, 'error', 'division must be prac, theo or both');
  end if;
  if p_subjects is not null and jsonb_typeof(p_subjects) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'subjects must be an array');
  end if;
  if btrim(coalesce(p_new_code, '')) <> '' then
    if public.tim_fix23_weak_code23(btrim(p_new_code)) then
      return jsonb_build_object('ok', false, 'error', 'weak_or_bad_hash');
    end if;
    if public.tim_a2_doctor_code_taken(btrim(p_new_code), btrim(p_name), '') then
      return jsonb_build_object('ok', false, 'error', 'duplicate_code');
    end if;
    v_hash := public.tim_code_hash_new(btrim(p_new_code));
  end if;
  insert into public.tim_doctor_accounts
    (name, subjects, division, code_hash, active, code_changed_at, updated_at)
  values (btrim(p_name), coalesce(p_subjects, '[]'::jsonb), p_division,
          v_hash, coalesce(p_active, true),
          case when v_hash is null then null else now() end, now())
  on conflict (name) do update set
    subjects = excluded.subjects, division = excluded.division,
    active = excluded.active,
    code_hash = coalesce(excluded.code_hash, public.tim_doctor_accounts.code_hash),
    code_changed_at = case when excluded.code_hash is null
                           then public.tim_doctor_accounts.code_changed_at
                           else now() end,
    updated_at = now();
  insert into public.tim_audit_log (action, details, actor_role, actor_name)
  values ('DOCTOR_ACCOUNT_SET', btrim(p_name), v_role, v_role);
  return jsonb_build_object('ok', true, 'name', btrim(p_name));
end;
$$;
grant execute on function public.tim_admin_set_doctor(text, text, jsonb, text, text, boolean)
  to anon, authenticated;


-- ---- student personal set: legacy hash signature (kept) -------------
create or replace function public.tim_google_set_personal_code(
  p_new_hash text, p_email text default null, p_code text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_email text; v_updated int := 0; v_stored text; v_active boolean;
begin
  if coalesce(btrim(p_new_hash),'') !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('ok',false,'error','weak_or_bad_hash');
  end if;
  if public.tim_fix23_weak_hash23(lower(btrim(p_new_hash))) then
    return jsonb_build_object('ok',false,'error','weak_or_bad_hash');
  end if;
  v_email := lower(nullif(auth.jwt() ->> 'email',''));
  if v_email is null and p_email is not null and p_code is not null
     and public.tim_validate_student_code(p_email,p_code) then
    v_email := lower(btrim(p_email));
  end if;
  if v_email is null then return jsonb_build_object('ok',false,'error','auth_required'); end if;
  select personal_code_hash, active into v_stored, v_active
    from public.tim_google_users where lower(email)=v_email;
  if not found then return jsonb_build_object('ok',false,'error','not_found'); end if;
  if v_active is distinct from true then return jsonb_build_object('ok',false,'error','inactive'); end if;
  if coalesce(btrim(v_stored),'') <> '' and (p_code is null or not public.tim_validate_student_code(v_email,p_code)) then
    return jsonb_build_object('ok',false,'error','current_required');
  end if;
  -- Legacy store: upgraded to bcrypt on next successful verify.
  update public.tim_google_users
     set personal_code_hash=lower(btrim(p_new_hash)), code_changed_at=now(), updated_at=now()
   where lower(email)=v_email and active is true;
  get diagnostics v_updated = row_count;
  if v_updated <> 1 then return jsonb_build_object('ok',false,'error','not_found'); end if;
  delete from public.tim_device_sessions where lower(email)=v_email and proof_kind='personal';
  return jsonb_build_object('ok',true,'verified',exists(select 1 from public.tim_google_users where lower(email)=v_email and personal_code_hash=lower(btrim(p_new_hash))));
end $$;
grant execute on function public.tim_google_set_personal_code(text,text,text) to anon, authenticated;

-- ---- student personal set: A2 plaintext overload (bcrypt store) -----
create or replace function public.tim_google_set_personal_code(
  p_new_hash text, p_email text, p_code text, p_new_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_email text; v_updated int := 0; v_stored text; v_active boolean; v_new text;
begin
  if btrim(coalesce(p_new_code,'')) = ''
     or public.tim_fix23_weak_code23(btrim(p_new_code)) then
    return jsonb_build_object('ok',false,'error','weak_or_bad_hash');
  end if;
  v_email := lower(nullif(auth.jwt() ->> 'email',''));
  if v_email is null and p_email is not null and p_code is not null
     and public.tim_validate_student_code(p_email,p_code) then
    v_email := lower(btrim(p_email));
  end if;
  if v_email is null then return jsonb_build_object('ok',false,'error','auth_required'); end if;
  select personal_code_hash, active into v_stored, v_active
    from public.tim_google_users where lower(email)=v_email;
  if not found then return jsonb_build_object('ok',false,'error','not_found'); end if;
  if v_active is distinct from true then return jsonb_build_object('ok',false,'error','inactive'); end if;
  if coalesce(btrim(v_stored),'') <> '' and (p_code is null or not public.tim_validate_student_code(v_email,p_code)) then
    return jsonb_build_object('ok',false,'error','current_required');
  end if;
  v_new := public.tim_code_hash_new(btrim(p_new_code));
  update public.tim_google_users
     set personal_code_hash=v_new, code_changed_at=now(), updated_at=now()
   where lower(email)=v_email and active is true;
  get diagnostics v_updated = row_count;
  if v_updated <> 1 then return jsonb_build_object('ok',false,'error','not_found'); end if;
  delete from public.tim_device_sessions where lower(email)=v_email and proof_kind='personal';
  return jsonb_build_object('ok',true,'verified',public.tim_validate_student_code(v_email, btrim(p_new_code)));
end $$;
grant execute on function public.tim_google_set_personal_code(text,text,text,text) to anon, authenticated;

-- ---- doctor section-67 change: legacy hash signature (kept) ---------
create or replace function public.tim_doctor_change_own_code(
  p_name text, p_current text, p_new_hash text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_hash text := lower(btrim(coalesce(p_new_hash, '')));
  v_a record;
  v_n int;
begin
  if public.tim_fix23_weak_hash23(v_hash) then
    return jsonb_build_object('ok', false, 'error', 'weak_or_bad_hash');
  end if;
  select count(*) into v_n from public.tim_doctor_accounts a
   where lower(btrim(a.name)) = lower(v_name);
  if v_n <> 1 then
    return jsonb_build_object('ok', false, 'error', 'doctor_name_ambiguous');
  end if;
  select a.name, a.code_hash, a.active, a.email into v_a
    from public.tim_doctor_accounts a
   where lower(btrim(a.name)) = lower(v_name);
  if v_a.active is false then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_a.code_hash is not null
     and not public.tim_code_verify(btrim(coalesce(p_current, '')), v_a.code_hash) then
    return jsonb_build_object('ok', false, 'error', 'bad_current_code');
  end if;
  if public.tim_a2_doctor_hash_taken(v_hash, v_name, '') then
    return jsonb_build_object('ok', false, 'error', 'duplicate_code');
  end if;
  update public.tim_doctor_accounts a
     set code_hash = v_hash, code_changed_at = now(), updated_at = now()
   where lower(btrim(a.name)) = lower(v_name);
  delete from public.tim_doctor_sessions ds
   where lower(btrim(coalesce(ds.doctor_name, ''))) = lower(v_name)
      or (coalesce(btrim(v_a.email), '') <> ''
          and lower(ds.email) = lower(v_a.email));
  if coalesce(btrim(v_a.email), '') <> '' then
    delete from public.tim_device_sessions where lower(email) = lower(v_a.email);
  end if;
  insert into public.tim_audit_log (action, details, actor_role, actor_name, actor_email)
  values ('DOCTOR_CODE_CHANGED', 'section67', 'Doctor', v_name,
          nullif(lower(coalesce(v_a.email, '')), ''));
  return jsonb_build_object('ok', true, 'verified', exists (
    select 1 from public.tim_doctor_accounts a
     where lower(btrim(a.name)) = lower(v_name)
       and a.code_changed_at is not null));
end;
$$;
grant execute on function public.tim_doctor_change_own_code(text, text, text)
  to anon, authenticated;

-- ---- doctor section-67 change: A2 plaintext overload ----------------
create or replace function public.tim_doctor_change_own_code(
  p_name text, p_current text, p_new_hash text, p_new_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_a record;
  v_n int;
begin
  if btrim(coalesce(p_new_code, '')) = ''
     or public.tim_fix23_weak_code23(btrim(p_new_code)) then
    return jsonb_build_object('ok', false, 'error', 'weak_or_bad_hash');
  end if;
  select count(*) into v_n from public.tim_doctor_accounts a
   where lower(btrim(a.name)) = lower(v_name);
  if v_n <> 1 then
    return jsonb_build_object('ok', false, 'error', 'doctor_name_ambiguous');
  end if;
  select a.name, a.code_hash, a.active, a.email into v_a
    from public.tim_doctor_accounts a
   where lower(btrim(a.name)) = lower(v_name);
  if v_a.active is false then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_a.code_hash is not null
     and not public.tim_code_verify(btrim(coalesce(p_current, '')), v_a.code_hash) then
    return jsonb_build_object('ok', false, 'error', 'bad_current_code');
  end if;
  if public.tim_a2_doctor_code_taken(btrim(p_new_code), v_name, '') then
    return jsonb_build_object('ok', false, 'error', 'duplicate_code');
  end if;
  update public.tim_doctor_accounts a
     set code_hash = public.tim_code_hash_new(btrim(p_new_code)),
         code_changed_at = now(), updated_at = now()
   where lower(btrim(a.name)) = lower(v_name);
  delete from public.tim_doctor_sessions ds
   where lower(btrim(coalesce(ds.doctor_name, ''))) = lower(v_name)
      or (coalesce(btrim(v_a.email), '') <> ''
          and lower(ds.email) = lower(v_a.email));
  if coalesce(btrim(v_a.email), '') <> '' then
    delete from public.tim_device_sessions where lower(email) = lower(v_a.email);
  end if;
  insert into public.tim_audit_log (action, details, actor_role, actor_name, actor_email)
  values ('DOCTOR_CODE_CHANGED', 'section67', 'Doctor', v_name,
          nullif(lower(coalesce(v_a.email, '')), ''));
  return jsonb_build_object('ok', true, 'verified',
    public.tim_doctor_login(btrim(p_new_code)) is not null);
end;
$$;
grant execute on function public.tim_doctor_change_own_code(text, text, text, text)
  to anon, authenticated;

-- ---- doctor personal set (job session): legacy hash signature -------
create or replace function public.tim_doctor_set_personal_code(
  p_job_number text, p_session text, p_current text, p_new_hash text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job text := public.tim_fix23_norm_job23(p_job_number);
  v_hash text := lower(btrim(coalesce(p_new_hash, '')));
  v_g record;
  v_n int;
begin
  if not public.tim_doctor_session_valid(p_session) then
    return jsonb_build_object('ok', false, 'error', 'session_required');
  end if;
  if public.tim_fix23_weak_hash23(v_hash) then
    return jsonb_build_object('ok', false, 'error', 'weak_or_bad_hash');
  end if;
  select count(*) into v_n from public.tim_google_users g
   where g.role = 'Doctor' and g.active is distinct from false
     and public.tim_fix23_norm_job23(g.job_number) = v_job;
  if v_n <> 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_job_number');
  end if;
  select lower(g.email) as email, g.name, g.personal_code_hash into v_g
    from public.tim_google_users g
   where g.role = 'Doctor' and g.active is distinct from false
     and public.tim_fix23_norm_job23(g.job_number) = v_job;
  if not exists (select 1 from public.tim_doctor_sessions ds
                  where ds.token_hash = public.tim_hash_code(btrim(p_session))
                    and lower(ds.email) = v_g.email) then
    return jsonb_build_object('ok', false, 'error', 'session_required');
  end if;
  if v_g.personal_code_hash is not null
     and not public.tim_code_verify(btrim(coalesce(p_current, '')), v_g.personal_code_hash) then
    return jsonb_build_object('ok', false, 'error', 'bad_current_code');
  end if;
  if public.tim_a2_doctor_hash_taken(v_hash, '', v_g.email) then
    return jsonb_build_object('ok', false, 'error', 'duplicate_code');
  end if;
  update public.tim_google_users g
     set personal_code_hash = v_hash, code_changed_at = now(),
         updated_at = now()
   where lower(g.email) = v_g.email;
  delete from public.tim_doctor_sessions ds
   where lower(ds.email) = v_g.email
     and ds.token_hash is distinct from public.tim_hash_code(btrim(p_session));
  delete from public.tim_device_sessions where lower(email) = v_g.email;
  insert into public.tim_audit_log (action, details, actor_role, actor_name, actor_email)
  values ('DOCTOR_CODE_CHANGED', 'personal', 'Doctor',
          coalesce(v_g.name, ''), v_g.email);
  return jsonb_build_object('ok', true, 'verified', exists (
    select 1 from public.tim_google_users g
     where lower(g.email) = v_g.email and g.code_changed_at is not null));
end;
$$;
grant execute on function public.tim_doctor_set_personal_code(text, text, text, text)
  to anon, authenticated;

-- ---- doctor personal set: A2 plaintext overload ---------------------
create or replace function public.tim_doctor_set_personal_code(
  p_job_number text, p_session text, p_current text, p_new_hash text,
  p_new_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job text := public.tim_fix23_norm_job23(p_job_number);
  v_g record;
  v_n int;
begin
  if not public.tim_doctor_session_valid(p_session) then
    return jsonb_build_object('ok', false, 'error', 'session_required');
  end if;
  if btrim(coalesce(p_new_code, '')) = ''
     or public.tim_fix23_weak_code23(btrim(p_new_code)) then
    return jsonb_build_object('ok', false, 'error', 'weak_or_bad_hash');
  end if;
  select count(*) into v_n from public.tim_google_users g
   where g.role = 'Doctor' and g.active is distinct from false
     and public.tim_fix23_norm_job23(g.job_number) = v_job;
  if v_n <> 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_job_number');
  end if;
  select lower(g.email) as email, g.name, g.personal_code_hash into v_g
    from public.tim_google_users g
   where g.role = 'Doctor' and g.active is distinct from false
     and public.tim_fix23_norm_job23(g.job_number) = v_job;
  if not exists (select 1 from public.tim_doctor_sessions ds
                  where ds.token_hash = public.tim_hash_code(btrim(p_session))
                    and lower(ds.email) = v_g.email) then
    return jsonb_build_object('ok', false, 'error', 'session_required');
  end if;
  if v_g.personal_code_hash is not null
     and not public.tim_code_verify(btrim(coalesce(p_current, '')), v_g.personal_code_hash) then
    return jsonb_build_object('ok', false, 'error', 'bad_current_code');
  end if;
  if public.tim_a2_doctor_code_taken(btrim(p_new_code), '', v_g.email) then
    return jsonb_build_object('ok', false, 'error', 'duplicate_code');
  end if;
  update public.tim_google_users g
     set personal_code_hash = public.tim_code_hash_new(btrim(p_new_code)),
         code_changed_at = now(), updated_at = now()
   where lower(g.email) = v_g.email;
  delete from public.tim_doctor_sessions ds
   where lower(ds.email) = v_g.email
     and ds.token_hash is distinct from public.tim_hash_code(btrim(p_session));
  delete from public.tim_device_sessions where lower(email) = v_g.email;
  insert into public.tim_audit_log (action, details, actor_role, actor_name, actor_email)
  values ('DOCTOR_CODE_CHANGED', 'personal', 'Doctor',
          coalesce(v_g.name, ''), v_g.email);
  return jsonb_build_object('ok', true, 'verified',
    (public.tim_doctor_validate_personal_code(btrim(p_new_code)) ->> 'ok') = 'true');
end;
$$;
grant execute on function public.tim_doctor_set_personal_code(text, text, text, text, text)
  to anon, authenticated;

-- ---- admin reset personal: legacy hash + A2 plaintext overload ------
create or replace function public.tim_admin_reset_personal_code(
  p_code text, p_email text, p_new_hash text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor text;
  v_email text;
  v_role text;
  v_hash text;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_actor := public.tim_validate_code(btrim(p_code));
  if v_actor is null or v_actor not in ('Super Admin', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_email := lower(btrim(coalesce(p_email, '')));
  if v_email = '' or v_email not like '%@%.%' then
    return jsonb_build_object('ok', false, 'error', 'email_required');
  end if;
  v_hash := lower(btrim(coalesce(p_new_hash, '')));
  if v_hash !~ '^[0-9a-f]{64}$' or public.tim_fix23_weak_hash23(v_hash) then
    return jsonb_build_object('ok', false, 'error', 'bad_hash');
  end if;
  select role into v_role from public.tim_google_users where lower(email) = v_email;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if v_actor = 'Admin' and v_role <> 'Student' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  update public.tim_google_users
     set personal_code_hash = v_hash,
         code_changed_at = now(),
         updated_at = now()
   where lower(email) = v_email;
  begin
    perform public.tim_log_audit(p_code, 'RESET_PERSONAL_CODE',
      'reset personal code for ' || v_email || ' (role ' || v_role || ')',
      null);
  exception when others then
    null;
  end;
  return jsonb_build_object('ok', true, 'email', v_email, 'role', v_role);
end;
$$;
grant execute on function public.tim_admin_reset_personal_code(text, text, text) to anon, authenticated;

create or replace function public.tim_admin_reset_personal_code(
  p_code text, p_email text, p_new_hash text, p_new_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor text;
  v_email text;
  v_role text;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_actor := public.tim_validate_code(btrim(p_code));
  if v_actor is null or v_actor not in ('Super Admin', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  v_email := lower(btrim(coalesce(p_email, '')));
  if v_email = '' or v_email not like '%@%.%' then
    return jsonb_build_object('ok', false, 'error', 'email_required');
  end if;
  if btrim(coalesce(p_new_code, '')) = ''
     or public.tim_fix23_weak_code23(btrim(p_new_code)) then
    return jsonb_build_object('ok', false, 'error', 'bad_hash');
  end if;
  select role into v_role from public.tim_google_users where lower(email) = v_email;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if v_actor = 'Admin' and v_role <> 'Student' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  update public.tim_google_users
     set personal_code_hash = public.tim_code_hash_new(btrim(p_new_code)),
         code_changed_at = now(),
         updated_at = now()
   where lower(email) = v_email;
  begin
    perform public.tim_log_audit(p_code, 'RESET_PERSONAL_CODE',
      'reset personal code for ' || v_email || ' (role ' || v_role || ')',
      null);
  exception when others then
    null;
  end;
  return jsonb_build_object('ok', true, 'email', v_email, 'role', v_role,
    'verified', public.tim_validate_student_code(v_email, btrim(p_new_code)));
end;
$$;
grant execute on function public.tim_admin_reset_personal_code(text, text, text, text) to anon, authenticated;


-- ---- SA save student (#35 body; legacy + A2 overload) ---------------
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
                where lower(g.email) <> v_email
                  and (g.personal_code_hash = v_hash
                       or (g.role in ('Doctor','Admin','Representative')
                           and public.tim_code_verify_hash(v_hash, g.personal_code_hash)))) then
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

create or replace function public.tim_sa_save_student23(
  p_code text, p_email text, p_row jsonb, p_new_code_hash text,
  p_new_code text)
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
  v_hash text := case when btrim(coalesce(p_new_code, '')) <> ''
                      then public.tim_code_hash_new(btrim(p_new_code))
                      else nullif(btrim(coalesce(p_new_code_hash, '')), '') end;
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
  if btrim(coalesce(p_new_code, '')) <> ''
     and public.tim_fix23_weak_code23(btrim(p_new_code)) then
    return jsonb_build_object('ok', false, 'error', 'bad_code_hash');
  end if;
  if v_hash is not null then
    if v_hash !~ '^[0-9a-f]{64}$'
       and v_hash !~ '^tim2:\$2[aby]\$[0-9]{2}\$[./A-Za-z0-9]{53}$' then
      return jsonb_build_object('ok', false, 'error', 'bad_code_hash');
    end if;
    if btrim(coalesce(p_new_code, '')) <> '' and exists (
         select 1 from public.tim_google_users g
          where lower(g.email) <> v_email
            and ((public.tim_code_is_legacy(g.personal_code_hash)
                  and g.personal_code_hash = public.tim_hash_code(btrim(p_new_code)))
                 or (g.role in ('Doctor','Admin','Representative')
                     and public.tim_code_verify(btrim(p_new_code), g.personal_code_hash)))) then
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
grant execute on function public.tim_sa_save_student23(text, text, jsonb, text, text)
  to anon, authenticated;


-- ---- legacy direct-compare RPCs: same bodies, dual verify ----------
-- (extracted from their latest defining files; only the hash
-- comparisons changed. Token comparisons stay fast-hash.)


-- tim_code_role94 (from tim_doctor_fix4.sql)
create or replace function public.tim_code_role94(p_code text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
begin
  if p_code is null or length(trim(p_code)) = 0 then return null; end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role = 'Super Admin' then return 'superadmin'; end if;
  if v_role = 'Admin'       then return 'admin';       end if;
  if v_role = 'Doctor'      then return 'doctor';      end if;
  if v_role = 'Student'     then return 'student';     end if;
  if exists (
    select 1
      from public.tim_doctor_accounts a
     where a.active
       and a.code_hash is not null
       and public.tim_code_verify(p_code, a.code_hash)
  ) then
    return 'doctor_account';
  end if;
  if public.tim_doctor_session_valid(p_code) then
    return 'doctor_account';
  end if;
  -- FIX4: a Google/job-number doctor's personal code.
  if exists (
    select 1
      from public.tim_google_users g
     where g.role = 'Doctor'
       and g.active is distinct from false
       and g.personal_code_hash is not null
       and public.tim_code_verify(p_code, g.personal_code_hash)
  ) then
    return 'doctor_account';
  end if;
  return null;
end;
$$;

grant execute on function public.tim_code_role94(text) to anon, authenticated;


-- tim_fx1_any_code_role (from tim_doctor_fix4.sql)
create or replace function public.tim_fx1_any_code_role(p_code text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
begin
  if p_code is null or length(btrim(p_code)) = 0 then return null; end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role is not null then return v_role; end if;
  begin
    if exists (select 1 from public.tim_doctor_accounts a
                where a.active and a.code_hash is not null
                  and public.tim_code_verify(p_code, a.code_hash)) then
      return 'Doctor';
    end if;
  exception when others then
    return null;
  end;
  if public.tim_doctor_session_valid(p_code) then
    return 'Doctor';
  end if;
  -- FIX4: a Google/job-number doctor's personal code.
  begin
    if exists (select 1 from public.tim_google_users g
                where g.role = 'Doctor'
                  and g.active is distinct from false
                  and g.personal_code_hash is not null
                  and public.tim_code_verify(p_code, g.personal_code_hash)) then
      return 'Doctor';
    end if;
  exception when others then
    return null;
  end;
  return null;
end;
$$;

grant execute on function public.tim_fx1_any_code_role(text) to anon, authenticated;


-- tim_fx1_resolve_actor (from tim_doctor_fix4.sql)
create or replace function public.tim_fx1_resolve_actor(
  p_code text,
  p_actor_email text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_bound boolean := false;
  v_acct_name text;
  v_acct_subjects jsonb := '[]'::jsonb;
  v_acct_division text := 'both';
  v_email text := lower(btrim(coalesce(p_actor_email, '')));
  v_g_name text;
  v_g_role text;
  v_g_job text;
  v_g_prac text;
  v_g_theo text;
  v_found boolean := false;
  v_record_role text;
  v_name text;
  v_job text;
  v_prac text[] := '{}'::text[];
  v_theo text[] := '{}'::text[];
  v_sess_name text;
  v_sess_subjects jsonb;
  v_sess_division text;
  v_sess_email text;
  v_pc_name text;
  v_pc_subject text;
  v_pc_email text;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_role := public.tim_validate_code(btrim(p_code));
  if v_role is null then
    begin
      select a.name, a.subjects, a.division
        into v_acct_name, v_acct_subjects, v_acct_division
        from public.tim_doctor_accounts a
       where a.active and a.code_hash is not null
         and public.tim_code_verify(p_code, a.code_hash);
      if found then
        v_role := 'Doctor';
        v_bound := true;
      end if;
    exception when others then
      v_acct_name := null;
      v_bound := false;
    end;
  end if;
  -- PHASE2-C: a live job-number session token binds the doctor
  -- exactly like a §67 private code. The session row's email is
  -- server-proven (it was minted after the job-number proof), so
  -- it drives the Google-row lookup below — the client hint is
  -- never trusted for the binding.
  if v_role is null then
    begin
      select s.doctor_name, s.subjects, s.division, s.email
        into v_sess_name, v_sess_subjects, v_sess_division, v_sess_email
        from public.tim_doctor_sessions s
       where s.token_hash = public.tim_hash_code(btrim(p_code))
         and s.expires_at > now()
       limit 1;
      if found then
        v_role := 'Doctor';
        v_bound := true;
        v_acct_name := v_sess_name;
        v_acct_subjects := coalesce(v_sess_subjects, '[]'::jsonb);
        v_acct_division := coalesce(v_sess_division, 'both');
        v_email := lower(btrim(v_sess_email));
      end if;
    exception when others then
      v_bound := false;
    end;
  end if;
  -- FIX4: a Google/job-number doctor's personal code binds him
  -- the same way (his google row proves name/subject/email, which
  -- drive the group lookup below).
  if v_role is null then
    begin
      select g.name, g.subject, g.email
        into v_pc_name, v_pc_subject, v_pc_email
        from public.tim_google_users g
       where g.role = 'Doctor'
         and g.active is distinct from false
         and g.personal_code_hash is not null
         and public.tim_code_verify(p_code, g.personal_code_hash)
       limit 1;
      if found then
        v_role := 'Doctor';
        v_bound := true;
        v_acct_name := v_pc_name;
        v_acct_subjects := case when nullif(btrim(coalesce(v_pc_subject, '')), '') is not null
                                then jsonb_build_array(btrim(v_pc_subject)) else '[]'::jsonb end;
        v_email := lower(btrim(v_pc_email));
      end if;
    exception when others then
      v_bound := false;
    end;
  end if;
  if v_role is null then
    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;

  -- Google row by the email hint (the ONLY use of the hint: a DB
  -- lookup. Name/role/job/groups below all come from this row.)
  if v_email <> '' then
    begin
      select g.name, g.role, g.job_number, g.prac_group, g.theo_groups
        into v_g_name, v_g_role, v_g_job, v_g_prac, v_g_theo
        from public.tim_google_users g
       where g.active and lower(g.email) = v_email
       limit 1;
      v_found := found;
    exception when others then
      v_found := false;
    end;
  end if;
  -- Bound doctor with no email match: fall back to the Google row
  -- for the same person, matched by account NAME (Doctor rows only).
  if not v_found and v_bound and v_acct_name is not null then
    begin
      select g.name, g.role, g.job_number, g.prac_group, g.theo_groups
        into v_g_name, v_g_role, v_g_job, v_g_prac, v_g_theo
        from public.tim_google_users g
       where g.active and g.role = 'Doctor'
         and lower(btrim(coalesce(g.name, ''))) = lower(btrim(v_acct_name))
       limit 1;
      v_found := found;
      if v_found then v_email := ''; end if; -- email NOT proven by this match
    exception when others then
      v_found := false;
    end;
  end if;

  if v_found then
    v_prac := public.tim_fx1_parse_list(v_g_prac);
    v_theo := public.tim_fx1_parse_list(v_g_theo);
    -- Normalise group keys for comparison ('05' -> '5').
    v_prac := (select coalesce(array_agg(public.tim_fx1_norm_group(x)), '{}'::text[]) from unnest(v_prac) as x);
    v_theo := (select coalesce(array_agg(public.tim_fx1_norm_group(x)), '{}'::text[]) from unnest(v_theo) as x);
  end if;

  -- Stored role: the Google row's role when one matched (this is
  -- what makes a Representative on the Admin code honest), with
  -- the Super Admin guard; else the code's role.
  v_record_role := v_role;
  if v_found and v_g_role is not null and v_g_role <> '' then
    if not (v_g_role = 'Super Admin' and v_role <> 'Super Admin') then
      v_record_role := v_g_role;
    end if;
  end if;
  if v_bound then v_record_role := 'Doctor'; end if;

  -- Stored name: bound account name first, else the Google row's
  -- name; never a client string, never a generic role label.
  v_name := null;
  if v_bound and v_acct_name is not null then
    v_name := v_acct_name;
  elsif v_found and nullif(btrim(coalesce(v_g_name, '')), '') is not null then
    v_name := btrim(v_g_name);
  end if;
  v_job := null;
  if v_found and nullif(btrim(coalesce(v_g_job, '')), '') is not null then
    v_job := btrim(v_g_job);
  end if;

  return jsonb_build_object(
    'ok', true,
    'role', v_role,
    'record_role', v_record_role,
    'name', v_name,
    'email', case when v_found and v_email <> '' then v_email else null end,
    'job_number', v_job,
    'bound', v_bound,
    'bound_name', v_acct_name,
    'bound_subjects', coalesce(v_acct_subjects, '[]'::jsonb),
    'bound_division', coalesce(v_acct_division, 'both'),
    'prac_groups', to_jsonb(v_prac),
    'theo_groups', to_jsonb(v_theo)
  );
end;
$$;

grant execute on function public.tim_fx1_resolve_actor(text, text) to anon, authenticated;


-- tim_get_roster_for_doctor (from tim_doctor_fix4.sql)
create or replace function public.tim_get_roster_for_doctor(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_h text;
  v_prac text := '';
  v_theo text := '';
  v_found boolean := false;
  v_prac_list int[];
  v_theo_list text[];
  v_items jsonb;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  v_h := public.tim_hash_code(trim(p_code));
  -- (1) live session token -> google row by job number.
  begin
    select g.prac_group, g.theo_groups into v_prac, v_theo
      from public.tim_doctor_sessions s
      join public.tim_google_users g
        on regexp_replace(coalesce(g.job_number, ''), '[\s-]', '', 'g')
         = regexp_replace(coalesce(s.job_number, ''), '[\s-]', '', 'g')
       and g.role = 'Doctor'
       and g.active is distinct from false
     where s.token_hash = v_h and s.expires_at > now()
     limit 1;
    if found then v_found := true; end if;
  exception when others then v_found := false; end;
  -- (2) §67 account code -> account groups, else google row by name.
  if not v_found then
    begin
      select a.prac_group, a.theo_groups into v_prac, v_theo
        from public.tim_doctor_accounts a
       where a.active and a.code_hash is not null and public.tim_code_verify(p_code, a.code_hash)
       limit 1;
      if found then
        v_found := true;
        if (v_prac is null or btrim(v_prac) = '') and (v_theo is null or btrim(v_theo) = '') then
          select g.prac_group, g.theo_groups into v_prac, v_theo
            from public.tim_google_users g
           where g.role = 'Doctor'
             and lower(btrim(coalesce(g.name, ''))) = (
               select lower(btrim(a2.name)) from public.tim_doctor_accounts a2
                where a2.active and a2.code_hash is not null and public.tim_code_verify(p_code, a2.code_hash) limit 1)
           limit 1;
        end if;
      end if;
    exception when others then v_found := false; end;
  end if;
  -- (3) Google personal code -> google row.
  if not v_found then
    begin
      select g.prac_group, g.theo_groups into v_prac, v_theo
        from public.tim_google_users g
       where g.role = 'Doctor'
         and g.active is distinct from false
         and g.personal_code_hash is not null
         and public.tim_code_verify(p_code, g.personal_code_hash)
       limit 1;
      if found then v_found := true; end if;
    exception when others then v_found := false; end;
  end if;
  if not v_found then
    return jsonb_build_object('ok', false, 'error', 'unbound');
  end if;
  select array_agg(x::int) into v_prac_list
    from (select distinct trim(v) as v from unnest(string_to_array(coalesce(v_prac, ''), ',')) as v
           where trim(v) ~ '^[0-9]+$') s(x);
  select array_agg(upper(trim(v))) into v_theo_list
    from (select distinct trim(v) as v from unnest(string_to_array(coalesce(v_theo, ''), ',')) as v
           where upper(trim(v)) in ('A', 'B')) s(v);
  if (v_prac_list is null or coalesce(array_length(v_prac_list, 1), 0) = 0)
     and (v_theo_list is null or coalesce(array_length(v_theo_list, 1), 0) = 0) then
    return jsonb_build_object('ok', false, 'error', 'no_groups');
  end if;
  select coalesce(
           jsonb_agg(jsonb_build_array(r.group_no, r.full_name, r.university_id, r.gender)
                     order by r.group_no, r.full_name),
           '[]'::jsonb)
    into v_items
    from public.tim_roster94 r
   where (v_prac_list is not null and r.group_no = any (v_prac_list))
      or (v_theo_list is not null and 'A' = any (v_theo_list)
          and r.group_no between 1 and 9 and r.gender = 'F')
      or (v_theo_list is not null and 'B' = any (v_theo_list)
          and r.group_no between 10 and 19 and r.gender = 'M');
  return v_items;
end;
$$;

grant execute on function public.tim_get_roster_for_doctor(text) to anon, authenticated;


-- tim_list_doctor_cards (from tim_doctor_fix4.sql)
create or replace function public.tim_list_doctor_cards(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_ok   boolean := false;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to list doctor cards');
  end if;
  v_role := public.tim_validate_code(trim(p_code));
  if v_role in ('Doctor', 'Admin', 'Super Admin') then
    v_ok := true;
  else
    begin
      select true into v_ok
        from public.tim_doctor_accounts a
       where a.active
         and a.code_hash is not null
         and public.tim_code_verify(p_code, a.code_hash);
      if v_ok is null then v_ok := false; end if;
    exception when others then
      v_ok := false;
    end;
  end if;
  if not v_ok then
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Doctor, Admin or Super Admin code (or a doctor account code) is required to list doctor cards');
  end if;
  return jsonb_build_object(
    'ok', true,
    'cards', coalesce((
      select jsonb_agg(
               jsonb_build_object(
                 'name',        a.name,
                 'subjects',    a.subjects,
                 'division',    a.division,
                 'prac_group',  a.prac_group,
                 'theo_groups', a.theo_groups
               ) order by a.name)
        from public.tim_doctor_accounts a
       where a.active
    ), '[]'::jsonb)
  );
end;
$$;

grant execute on function public.tim_list_doctor_cards(text) to anon, authenticated;


-- tim_get_roster_overrides (from tim_doctor_job_session_fix.sql)
create or replace function public.tim_get_roster_overrides(
  p_code text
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
  if p_code is not null and length(trim(p_code)) > 0 then
    v_role := public.tim_validate_code(trim(p_code));
    if v_role is not null then
      v_ok := true;
    else
      begin
        select true into v_ok
          from public.tim_doctor_accounts a
         where a.active
           and a.code_hash is not null
           and public.tim_code_verify(p_code, a.code_hash);
        if v_ok is null then v_ok := false; end if;
      exception when others then
        v_ok := false;
      end;
    end if;
    -- PHASE2-C1: session token proves a Doctor.
    if not v_ok then
      v_ok := public.tim_doctor_session_valid(trim(p_code));
    end if;
  end if;
  if not v_ok then
    return '[]'::jsonb;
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

grant execute on function public.tim_get_roster_overrides(text) to anon, authenticated;


-- tim_google_mark_job_verified (from tim_doctor_job_session_fix.sql)
create or replace function public.tim_google_mark_job_verified(
  p_code  text,
  p_email text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
begin
  if p_code is null or length(btrim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  -- Proven by a live session token: the stamp may only touch the
  -- session's own (server-proven) email.
  if public.tim_doctor_session_valid(btrim(p_code)) then
    select s.email into v_email
      from public.tim_doctor_sessions s
     where s.token_hash = public.tim_hash_code(btrim(p_code))
       and s.expires_at > now()
     limit 1;
    if v_email is null then
      return jsonb_build_object('ok', false, 'error', 'invalid_session');
    end if;
    if p_email is not null and length(btrim(p_email)) > 0
       and lower(btrim(p_email)) <> lower(btrim(v_email)) then
      return jsonb_build_object('ok', false, 'error', 'email_mismatch');
    end if;
    update public.tim_google_users
       set job_verified_at = now()
     where lower(btrim(email)) = lower(btrim(v_email))
       and role = 'Doctor' and active is distinct from false;
    return jsonb_build_object('ok', true, 'email', lower(btrim(v_email)));
  end if;
  -- Proven by an Admin / Super Admin code: stamp the named email.
  if public.tim_validate_code(btrim(p_code)) in ('Admin', 'Super Admin') then
    if p_email is null or length(btrim(p_email)) = 0 then
      return jsonb_build_object('ok', false, 'error', 'email_required');
    end if;
    update public.tim_google_users
       set job_verified_at = now()
     where lower(btrim(email)) = lower(btrim(p_email))
       and role = 'Doctor' and active is distinct from false;
    return jsonb_build_object('ok', true, 'email', lower(btrim(p_email)));
  end if;
  return jsonb_build_object('ok', false, 'error', 'not_authorized');
end;
$$;

grant execute on function public.tim_google_mark_job_verified(text, text) to anon, authenticated;


-- tim_publish_schedule (from tim_upload_identity.sql)
create or replace function public.tim_publish_schedule(
  p_code    text,
  p_payload jsonb,
  p_actor_email text default null  -- FIX1: Google-email HINT only
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.tim_access_codes%rowtype;
  h text;
  v_role text;
  v_now timestamptz := now();
  v_actor jsonb;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'a publisher code is required');
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'payload must be a JSON object');
  end if;
  select * into r from public.tim_access_codes where id = 'official';
  if not found then
    return jsonb_build_object('ok', false, 'error', 'access codes are not bootstrapped');
  end if;
  h := public.tim_hash_code(trim(p_code));
  if r.super_hash is not null and public.tim_code_verify(p_code, r.super_hash) then
    v_role := 'Super Admin';
  elsif r.admin_hash is not null and public.tim_code_verify(p_code, r.admin_hash) then
    v_role := 'Admin';
  else
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to publish');
  end if;
  -- FIX1 (U11): resolve the publisher (Representative on the Admin
  -- code is stored as 'Representative' + name/email).
  v_actor := public.tim_fx1_resolve_actor(p_code, p_actor_email);
  insert into public.tim_published_schedule (id, payload, published_by, updated_at,
    published_by_name, published_by_email)
  values ('official', p_payload, v_actor ->> 'record_role', v_now,
    v_actor ->> 'name', v_actor ->> 'email')
  on conflict (id) do update
    set payload = excluded.payload,
        published_by = excluded.published_by,
        published_by_name = excluded.published_by_name,
        published_by_email = excluded.published_by_email,
        updated_at = excluded.updated_at;
  return jsonb_build_object('ok', true, 'updated_at', v_now,
    'published_by', v_actor ->> 'record_role',
    'published_by_name', v_actor ->> 'name',
    'published_by_email', v_actor ->> 'email');
end;
$$;

grant execute on function public.tim_publish_schedule(text, jsonb, text) to anon, authenticated;


-- tim_publish_schedule_scope (from tim_upload_identity.sql)
create or replace function public.tim_publish_schedule_scope(
  p_code    text,
  p_scope   text,
  p_payload jsonb,
  p_actor_email text default null  -- FIX1: Google-email HINT only
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.tim_access_codes%rowtype;
  h text;
  v_role text;
  v_now timestamptz := now();
  v_kind text;
  v_group text;
  v_prac jsonb;
  v_theo jsonb;
  v_actor jsonb;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'a publisher code is required');
  end if;
  if p_scope is null or not public.tim_schedule_scope_valid(p_scope) then
    return jsonb_build_object('ok', false, 'error', 'invalid schedule scope');
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    return jsonb_build_object('ok', false, 'error', 'payload must be a JSON object');
  end if;
  if (p_payload ->> 'scope') <> p_scope then
    return jsonb_build_object('ok', false, 'error', 'payload scope does not match the requested scope');
  end if;
  v_kind  := split_part(p_scope, '-', 2);
  v_group := split_part(p_scope, '-', 3);
  if v_kind = 'prac' then
    v_prac := p_payload -> 'prac';
    if v_prac is null or jsonb_typeof(v_prac) <> 'array' or jsonb_array_length(v_prac) <> 1 then
      return jsonb_build_object('ok', false, 'error', 'prac scope payload must carry exactly one group');
    end if;
    if (v_prac -> 0 ->> 'id') <> v_group then
      return jsonb_build_object('ok', false, 'error', 'prac group does not match the scope');
    end if;
    if p_payload -> 'theo' is not null and p_payload -> 'theo' <> '{}'::jsonb then
      return jsonb_build_object('ok', false, 'error', 'prac scope payload must not carry theo data');
    end if;
  else
    v_theo := p_payload -> 'theo';
    if v_theo is null or jsonb_typeof(v_theo) <> 'object' then
      return jsonb_build_object('ok', false, 'error', 'theo scope payload must carry its group');
    end if;
    if (select count(*) from jsonb_object_keys(v_theo)) <> 1 then
      return jsonb_build_object('ok', false, 'error', 'theo scope payload must carry exactly one group');
    end if;
    if not (v_theo ? v_group) then
      return jsonb_build_object('ok', false, 'error', 'theo group does not match the scope');
    end if;
    if p_payload -> 'prac' is not null and p_payload -> 'prac' <> '[]'::jsonb then
      return jsonb_build_object('ok', false, 'error', 'theo scope payload must not carry prac data');
    end if;
  end if;
  select * into r from public.tim_access_codes where id = 'official';
  if not found then
    return jsonb_build_object('ok', false, 'error', 'access codes are not bootstrapped');
  end if;
  h := public.tim_hash_code(trim(p_code));
  if r.super_hash is not null and public.tim_code_verify(p_code, r.super_hash) then
    v_role := 'Super Admin';
  elsif r.admin_hash is not null and public.tim_code_verify(p_code, r.admin_hash) then
    v_role := 'Admin';
  else
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to publish');
  end if;
  -- FIX1 (U11): resolve the publisher.
  v_actor := public.tim_fx1_resolve_actor(p_code, p_actor_email);
  insert into public.tim_published_schedule (id, payload, published_by, updated_at,
    published_by_name, published_by_email)
  values (p_scope, p_payload, v_actor ->> 'record_role', v_now,
    v_actor ->> 'name', v_actor ->> 'email')
  on conflict (id) do update
    set payload = excluded.payload,
        published_by = excluded.published_by,
        published_by_name = excluded.published_by_name,
        published_by_email = excluded.published_by_email,
        updated_at = excluded.updated_at;
  return jsonb_build_object('ok', true, 'scope', p_scope, 'updated_at', v_now,
    'published_by', v_actor ->> 'record_role',
    'published_by_name', v_actor ->> 'name',
    'published_by_email', v_actor ->> 'email');
end;
$$;

grant execute on function public.tim_publish_schedule_scope(text, text, jsonb, text) to anon, authenticated;


-- tim_upload_lecture_file (from tim_lecture_division90.sql)
create or replace function public.tim_upload_lecture_file(
  p_code        text,
  p_subject     text,
  p_title       text,
  p_doctor      text,
  p_batch       text,
  p_target_date text,
  p_start_time  text,
  p_file_name   text,
  p_mime        text,
  p_data_base64 text,
  p_division    text,  -- §90: division chosen at upload ('theo' | 'prac' or a spelling of them); null = not stated
  p_target_group text  -- §90: target group label exactly as the forms store it; null = none stated
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.tim_access_codes%rowtype;
  h text;
  v_role text;
  v_bytes bytea;
  v_size int;
  v_id uuid;
  -- §67 BEGIN (doctor-account declarations)
  v_acct_name text;             -- §67: bound doctor account name
  v_bound     boolean := false; -- §67: true when p_code is a doctor-account code
  -- §67 END
  -- §90 BEGIN (division declarations)
  v_div           text;   -- §90: p_division normalised to 'theo' | 'prac' | null
  v_target_group  text;   -- §90: p_target_group in stored form (trimmed; '' -> null)
  v_acct_subjects jsonb;  -- §90: bound account subjects (loaded by the §90 scope block below)
  v_acct_division text;   -- §90: bound account division (loaded by the §90 scope block below)
  -- §90 END
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to upload');
  end if;
  if p_data_base64 is null or length(p_data_base64) = 0 then
    return jsonb_build_object('ok', false, 'error', 'file data is empty');
  end if;
  -- Cheap pre-check before decoding: base64 is 4 chars per 3 bytes,
  -- so anything longer than ~8.4M chars is certainly over 6 MB.
  if length(p_data_base64) > 8400000 then
    return jsonb_build_object('ok', false, 'error', 'file is larger than 6 MB');
  end if;
  -- §90 BEGIN (division normalisation): the division arrives as
  -- the client sends it — 'theo'/'prac' from the §90 forms, with
  -- the Arabic/English spellings accepted — and is stored ONLY
  -- in the canonical form §87's explicit-field rule reads first.
  -- Anything else (null, '', 'both', free text) stores NULL:
  -- no signal, exactly like a legacy upload.
  v_div := case
    when lower(trim(coalesce(p_division, ''))) in
      ('theo', 'theoretical', 'theoretical lectures', 'نظري', 'محاضرات نظري') then 'theo'
    when lower(trim(coalesce(p_division, ''))) in
      ('prac', 'practical', 'practical lectures', 'clinical training', 'عملي', 'محاضرات عملي') then 'prac'
    else null
  end;
  v_target_group := nullif(trim(coalesce(p_target_group, '')), '');
  -- §90 END
  select * into r from public.tim_access_codes where id = 'official';
  if not found then
    return jsonb_build_object('ok', false, 'error', 'access codes are not bootstrapped');
  end if;
  h := public.tim_hash_code(trim(p_code));
  -- §67 BEGIN (doctor-account resolution): the code may not be a
  -- shared role code at all — resolve a doctor's PRIVATE account
  -- here. Only the NAME is resolved at this point; the caller
  -- becomes a bound Doctor in the chain below, and ONLY when no
  -- role hash matched before it. The lookup fails CLOSED: any
  -- anomaly leaves v_acct_name null and the ordinary refusal
  -- follows.
  begin
    select a.name into v_acct_name
      from public.tim_doctor_accounts a
     where a.active
       and a.code_hash is not null
       and public.tim_code_verify(p_code, a.code_hash);
  exception when others then
    v_acct_name := null;
  end;
  -- §67 END
  -- §90 BEGIN (bound account scope): the §67 resolution above
  -- loads the account NAME only; the division refusal below also
  -- needs the account's subjects/division (the same columns
  -- tim_save_attendance loads). Loaded only when an account
  -- matched; used only when the caller turns out BOUND — a
  -- role-code caller pays one extra indexed lookup and nothing
  -- else changes for him.
  if v_acct_name is not null then
    begin
      select a.subjects, a.division
        into v_acct_subjects, v_acct_division
        from public.tim_doctor_accounts a
       where a.active and a.name = v_acct_name;
    exception when others then
      v_acct_subjects := null;
      v_acct_division := null;
    end;
  end if;
  -- §90 END
  if r.super_hash is not null and public.tim_code_verify(p_code, r.super_hash) then
    v_role := 'Super Admin';
  elsif r.admin_hash is not null and public.tim_code_verify(p_code, r.admin_hash) then
    v_role := 'Admin';
  elsif r.doctor_hash is not null and public.tim_code_verify(p_code, r.doctor_hash) then
    v_role := 'Doctor';
  -- §67 BEGIN (doctor-account branch): an ACTIVE doctor account
  -- whose hash matched makes the caller a Doctor BOUND to that
  -- account. Deliberately NO subject/division refusal on uploads
  -- (the owner binds those in attendance only); provenance is
  -- forced below instead.
  elsif v_acct_name is not null then
    v_role := 'Doctor';
    v_bound := true;
  -- §67 END
  else
    -- Student codes and wrong codes land here: no write.
    return jsonb_build_object('ok', false, 'error', 'not authorized: a Doctor, Admin or Super Admin code is required to upload');
  end if;
  begin
    v_bytes := decode(p_data_base64, 'base64');
  exception when others then
    return jsonb_build_object('ok', false, 'error', 'file data is not valid base64');
  end;
  v_size := octet_length(v_bytes);
  if v_size > 6291456 then  -- 6 MB decoded, hard cap
    return jsonb_build_object('ok', false, 'error', 'file is larger than 6 MB');
  end if;
  if v_size = 0 then
    return jsonb_build_object('ok', false, 'error', 'file data is empty');
  end if;
  -- §67 BEGIN (provenance cannot be spoofed): a bound doctor's
  -- file is stored under HIS account name, whatever p_doctor the
  -- client claimed.
  if v_bound then
    p_doctor := v_acct_name;
  end if;
  -- §67 END
  -- §90 BEGIN (bound-doctor division): a doctor bound to a §67
  -- account files under HIS account division — a prac-bound
  -- doctor cannot file a نظري upload and a theo-bound doctor
  -- cannot file a عملي one (the attendance refusal vocabulary:
  -- doctor_division_not_allowed). A 'both' account may file
  -- either; an upload stating NO division (v_div null — every
  -- legacy/wrapper caller) is never refused by this block.
  -- NOTE on the §67 comment above ("no division refusal on
  -- uploads"): §90 supersedes it for the STATED-division case
  -- only, at the owner's §90 instruction; subject refusal on
  -- uploads remains deliberately absent, as §67 designed.
  if v_bound and v_div is not null
     and v_acct_division in ('prac', 'theo')
     and v_acct_division <> v_div then
    return jsonb_build_object('ok', false, 'error', 'doctor_division_not_allowed');
  end if;
  -- §90 END
  insert into public.tim_lecture_files
    (subject, title, doctor_name, batch, target_date, start_time,
     file_name, mime_type, size_bytes, data_base64, uploaded_by_role,
     division, target_group)
  values
    (nullif(trim(coalesce(p_subject, '')), ''),
     nullif(trim(coalesce(p_title, '')), ''),
     nullif(trim(coalesce(p_doctor, '')), ''),
     nullif(trim(coalesce(p_batch, '')), ''),
     nullif(trim(coalesce(p_target_date, '')), ''),
     nullif(trim(coalesce(p_start_time, '')), ''),
     coalesce(nullif(trim(coalesce(p_file_name, '')), ''), 'lecture.pdf'),
     coalesce(nullif(trim(coalesce(p_mime, '')), ''), 'application/pdf'),
     v_size,
     p_data_base64,
     v_role,
     v_div,
     v_target_group)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'size_bytes', v_size, 'uploaded_by_role', v_role,
                            'division', v_div, 'target_group', v_target_group);
end;
$$;

grant execute on function public.tim_upload_lecture_file(text, text, text, text, text, text, text, text, text, text, text, text) to anon, authenticated;


-- tim_delete_lecture_file (from tim_bundle_a1_lecture_correction.sql)
create or replace function public.tim_delete_lecture_file(
  p_code text,
  p_id   uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.tim_access_codes%rowtype;
  h text;
  v_role text;
  v_acct_name text;
  v_bound     boolean := false;
  f public.tim_lecture_files%rowtype;
  v_actor jsonb;
begin
  if p_code is null or length(trim(p_code)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'an access code is required to delete');
  end if;
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into r from public.tim_access_codes where id = 'official';
  if not found then
    return jsonb_build_object('ok', false, 'error', 'access codes are not bootstrapped');
  end if;
  h := public.tim_hash_code(trim(p_code));
  -- §67 account code (unchanged).
  begin
    select a.name into v_acct_name
      from public.tim_doctor_accounts a
     where a.active
       and a.code_hash is not null
       and public.tim_code_verify(p_code, a.code_hash);
  exception when others then
    v_acct_name := null;
  end;
  -- FIX4: a live job-number session token proves the doctor named
  -- on the session row (minted only after the job number itself
  -- was proven). Only when no §67 account matched.
  if v_acct_name is null then
    begin
      select s.doctor_name into v_acct_name
        from public.tim_doctor_sessions s
       where s.token_hash = h
         and s.expires_at > now()
       limit 1;
    exception when others then
      v_acct_name := null;
    end;
  end if;
  -- FIX4: a Google/job-number doctor's personal code proves the
  -- doctor named on his google row. Only when nothing matched yet.
  if v_acct_name is null then
    begin
      select g.name into v_acct_name
        from public.tim_google_users g
       where g.role = 'Doctor'
         and g.active is distinct from false
         and g.personal_code_hash is not null
         and public.tim_code_verify(p_code, g.personal_code_hash)
       limit 1;
    exception when others then
      v_acct_name := null;
    end;
  end if;
  if r.super_hash is not null and public.tim_code_verify(p_code, r.super_hash) then
    v_role := 'Super Admin';
  elsif r.admin_hash is not null and public.tim_code_verify(p_code, r.admin_hash) then
    v_role := 'Admin';
  elsif v_acct_name is not null then
    v_role := 'Doctor';
    v_bound := true;
  else
    return jsonb_build_object('ok', false, 'error', 'not authorized: an Admin or Super Admin code is required to delete');
  end if;
  select * into f from public.tim_lecture_files where id = p_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  if v_bound and coalesce(f.doctor_name, '') is distinct from v_acct_name then
    return jsonb_build_object('ok', false, 'error', 'doctor_file_not_owned');
  end if;
  if f.deleted_at is not null then
    return jsonb_build_object('ok', true, 'id', p_id,
      'deleted_by', v_role, 'duplicate', true,
      'undo_until', f.undo_until);
  end if;
  v_actor := jsonb_build_object('kind',
      case when v_role = 'Super Admin' then 'super'
           when v_role = 'Admin' then 'admin' else 'doctor' end,
    'role', v_role,
    'name', coalesce(v_acct_name,
      case when v_role = 'Super Admin' then 'المشرف العام' else 'الإدارة' end),
    'email', '', 'scope', '');
  update public.tim_lecture_files
     set deleted_at = now(), undo_until = now() + interval '15 minutes',
         deleted_by_role = v_role,
         deleted_by_name = v_actor ->> 'name',
         deleted_by_email = null
   where id = p_id
   returning * into f;
  perform public.tim_a1_audit(v_actor, p_id, 'delete', null,
    public.tim_a1_row_json(f));
  perform public.tim_a1_notice(v_actor, 'تم حذف محاضرة',
    'محاضرة «' || coalesce(f.title, f.file_name, '') || '» (' ||
    coalesce(f.subject, '') || ') لم تعد ظاهرة في المكتبة.',
    coalesce(public.tim_a1_keys(coalesce(f.target_group, '')), '{}'));
  return jsonb_build_object('ok', true, 'id', p_id,
    'deleted_by', v_role, 'undo_until', f.undo_until);
end;
$$;

grant execute on function public.tim_delete_lecture_file(text, uuid) to anon, authenticated;


-- tim_fix22_resolve_code (from tim_fix22_attendance_sheets.sql)
create or replace function public.tim_fix22_resolve_code(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_code text := btrim(coalesce(p_code, ''));
  v_role text;
  v_n int;
  v_name text; v_email text; v_subjects jsonb := '[]'::jsonb;
  v_division text := 'both';
  v_prac jsonb := '[]'::jsonb; v_theo jsonb := '[]'::jsonb;
  v_g_name text; v_g_subject text; v_g_prac text; v_g_theo text;
  v_g_type text; v_g_active boolean;
  v_a_prac text; v_a_theo text; v_a_email text;
begin
  -- tim_fix22
  if v_code = '' then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  begin
    v_role := public.tim_validate_code(v_code);
  exception when others then
    v_role := null;
  end;
  if v_role is not null then
    -- Shared role code: proves the role only, never a person.
    return jsonb_build_object('ok', true, 'role', v_role, 'bound', false,
      'name', null, 'email', null, 'subjects', '[]'::jsonb,
      'division', 'both', 'prac_groups', '[]'::jsonb,
      'theo_groups', '[]'::jsonb, 'via', 'shared_code');
  end if;

  -- (a) §67 doctor private code -> the doctor account itself.
  begin
    select count(*) into v_n from public.tim_doctor_accounts a
     where a.active and a.code_hash is not null
       and public.tim_code_verify(v_code, a.code_hash);
    if v_n > 1 then
      return jsonb_build_object('ok', false, 'error', 'ambiguous_doctor_code');
    end if;
    if v_n = 1 then
      select a.name, a.subjects, a.division, a.prac_group, a.theo_groups,
             nullif(lower(btrim(coalesce(a.email, ''))), '')
        into v_name, v_subjects, v_division, v_a_prac, v_a_theo, v_a_email
        from public.tim_doctor_accounts a
       where a.active and public.tim_code_verify(v_code, a.code_hash);
      v_email := v_a_email;  -- recorded on the proven account itself
      v_prac := public.tim_fix22_parse_prac_groups(v_a_prac);
      v_theo := public.tim_fix22_parse_theo_groups(v_a_theo);
      if jsonb_array_length(v_prac) = 0 and jsonb_array_length(v_theo) = 0 then
        -- Groups not on the account: take them from the Google row of
        -- the SAME proven identity — by the account's recorded email,
        -- else by an unambiguous exact-name Doctor row. The email is
        -- never stamped from a name match.
        begin
          if v_a_email is not null then
            select g.subject, g.prac_group, g.theo_groups, g.doctor_type
              into v_g_subject, v_g_prac, v_g_theo, v_g_type
              from public.tim_google_users g
             where g.active is distinct from false and g.role = 'Doctor'
               and lower(btrim(g.email)) = v_a_email;
          else
            select count(*) into v_n from public.tim_google_users g
             where g.active is distinct from false and g.role = 'Doctor'
               and public.tim_fix22_fold(g.name) = public.tim_fix22_fold(v_name);
            if v_n = 1 then
              select g.subject, g.prac_group, g.theo_groups, g.doctor_type
                into v_g_subject, v_g_prac, v_g_theo, v_g_type
                from public.tim_google_users g
               where g.active is distinct from false and g.role = 'Doctor'
                 and public.tim_fix22_fold(g.name) = public.tim_fix22_fold(v_name);
            end if;
          end if;
        exception when others then
          v_g_subject := null; v_g_prac := null; v_g_theo := null;
        end;
        v_prac := public.tim_fix22_parse_prac_groups(v_g_prac);
        v_theo := public.tim_fix22_parse_theo_groups(v_g_theo);
        if (v_subjects is null or jsonb_typeof(v_subjects) <> 'array'
            or jsonb_array_length(v_subjects) = 0)
           and nullif(btrim(coalesce(v_g_subject, '')), '') is not null then
          v_subjects := jsonb_build_array(btrim(v_g_subject));
        end if;
      end if;
      return jsonb_build_object('ok', true, 'role', 'Doctor', 'bound', true,
        'name', v_name, 'email', v_email,
        'subjects', coalesce(v_subjects, '[]'::jsonb),
        'division', coalesce(v_division, 'both'),
        'prac_groups', v_prac, 'theo_groups', v_theo, 'via', 'private_code');
    end if;
  exception when others then
    null;  -- fall through to the next credential type
  end;

  -- (b) Live job-number session token -> session row + its Google row.
  begin
    select count(*) into v_n from public.tim_doctor_sessions s
     where s.token_hash = public.tim_hash_code(v_code)
       and s.expires_at > now();
    if v_n > 1 then
      return jsonb_build_object('ok', false, 'error', 'ambiguous_session');
    end if;
    if v_n = 1 then
      select s.doctor_name, s.subjects, s.division, lower(btrim(s.email))
        into v_name, v_subjects, v_division, v_email
        from public.tim_doctor_sessions s
       where s.token_hash = public.tim_hash_code(v_code)
         and s.expires_at > now();
      begin
        select g.name, g.subject, g.prac_group, g.theo_groups,
               g.doctor_type, g.active
          into v_g_name, v_g_subject, v_g_prac, v_g_theo, v_g_type, v_g_active
          from public.tim_google_users g
         where lower(btrim(g.email)) = v_email and g.role = 'Doctor';
        if found and v_g_active is false then
          return jsonb_build_object('ok', false, 'error', 'doctor_inactive');
        end if;
      exception when others then
        v_g_subject := null; v_g_prac := null; v_g_theo := null;
      end;
      v_prac := public.tim_fix22_parse_prac_groups(v_g_prac);
      v_theo := public.tim_fix22_parse_theo_groups(v_g_theo);
      if (v_subjects is null or jsonb_typeof(v_subjects) <> 'array'
          or jsonb_array_length(v_subjects) = 0)
         and nullif(btrim(coalesce(v_g_subject, '')), '') is not null then
        v_subjects := jsonb_build_array(btrim(v_g_subject));
      end if;
      return jsonb_build_object('ok', true, 'role', 'Doctor', 'bound', true,
        'name', coalesce(nullif(btrim(coalesce(v_name, '')), ''), v_g_name),
        'email', v_email,
        'subjects', coalesce(v_subjects, '[]'::jsonb),
        'division', coalesce(v_division, 'both'),
        'prac_groups', v_prac, 'theo_groups', v_theo, 'via', 'job_session');
    end if;
  exception when others then
    null;
  end;

  -- (c) Doctor personal code -> his own Google row.
  begin
    select count(*) into v_n from public.tim_google_users g
     where g.role = 'Doctor' and g.active is distinct from false
       and g.personal_code_hash is not null
       and public.tim_code_verify(v_code, g.personal_code_hash);
    if v_n > 1 then
      return jsonb_build_object('ok', false, 'error', 'ambiguous_doctor_code');
    end if;
    if v_n = 1 then
      select g.name, lower(btrim(g.email)), g.subject,
             g.prac_group, g.theo_groups, g.doctor_type
        into v_name, v_email, v_g_subject, v_g_prac, v_g_theo, v_g_type
        from public.tim_google_users g
       where g.role = 'Doctor' and g.active is distinct from false
         and public.tim_code_verify(v_code, g.personal_code_hash);
      return jsonb_build_object('ok', true, 'role', 'Doctor', 'bound', true,
        'name', v_name, 'email', v_email,
        'subjects', case when nullif(btrim(coalesce(v_g_subject, '')), '') is not null
                         then jsonb_build_array(btrim(v_g_subject))
                         else '[]'::jsonb end,
        'division', case when v_g_type in ('prac', 'theo') then v_g_type
                         else 'both' end,
        'prac_groups', public.tim_fix22_parse_prac_groups(v_g_prac),
        'theo_groups', public.tim_fix22_parse_theo_groups(v_g_theo),
        'via', 'personal_code');
    end if;
  exception when others then
    null;
  end;

  return jsonb_build_object('ok', false, 'error', 'invalid_code');
end;
$$;

revoke execute on function public.tim_fix22_resolve_code(text) from public, anon, authenticated;


-- Verification (read-only; format COUNTS only, never hash values;
-- bogus/empty/missing credentials must refuse; dummy codes only).
select 'shared' as scope,
  count(*) filter (where public.tim_code_is_legacy(h)) as legacy_count,
  count(*) filter (where h like 'tim2:%') as tim2_count,
  count(*) filter (where h is not null and btrim(h) <> ''
                     and not public.tim_code_is_legacy(h)
                     and h not like 'tim2:%') as other_count
from public.tim_access_codes cross join lateral
  (values (student_hash), (doctor_hash), (admin_hash), (super_hash)) v(h)
where id = 'official';
select 'personal' as scope,
  count(*) filter (where public.tim_code_is_legacy(personal_code_hash)) as legacy_count,
  count(*) filter (where personal_code_hash like 'tim2:%') as tim2_count
from public.tim_google_users
where coalesce(btrim(personal_code_hash), '') <> '';
select 'doctor_accounts' as scope,
  count(*) filter (where public.tim_code_is_legacy(code_hash)) as legacy_count,
  count(*) filter (where code_hash like 'tim2:%') as tim2_count
from public.tim_doctor_accounts
where coalesce(btrim(code_hash), '') <> '';
select
  public.tim_code_verify('DummyRight99',
    public.tim_code_hash_new('DummyRight99')) as tim2_right_expect_true,
  public.tim_code_verify('DummyWrong99',
    public.tim_code_hash_new('DummyRight99')) as tim2_wrong_expect_false,
  public.tim_code_verify('DummyRight99',
    public.tim_hash_code('DummyRight99')) as legacy_right_expect_true,
  public.tim_code_verify('DummyWrong99',
    public.tim_hash_code('DummyRight99')) as legacy_wrong_expect_false,
  public.tim_code_verify('', public.tim_hash_code('DummyRight99'))
    as empty_code_expect_false,
  public.tim_code_verify('DummyRight99', null) as null_stored_expect_false,
  public.tim_code_verify('DummyRight99', 'bogus-format')
    as bogus_stored_expect_false,
  public.tim_validate_code('bogus-code-a2') as shared_bogus_expect_null,
  public.tim_validate_code('') as shared_empty_expect_null,
  public.tim_validate_student_code('bogus@example.invalid', 'bogus-code-a2')
    as personal_bogus_expect_false,
  public.tim_doctor_login('bogus-code-a2') as doctor_bogus_expect_null,
  public.tim_doctor_validate_personal_code('bogus-code-a2') ->> 'ok'
    as doctor_personal_bogus_expect_false;
select routine_name from information_schema.routines
 where routine_schema = 'public' and routine_name in
 ('tim_code_hash_new','tim_code_verify','tim_code_verify_hash',
  'tim_validate_code','tim_validate_student_code',
  'tim_validate_student_code_checked','tim_google_set_personal_code',
  'tim_doctor_login','tim_doctor_validate_personal_code',
  'tim_doctor_change_own_code','tim_doctor_set_personal_code',
  'tim_admin_set_doctor','tim_set_codes','tim_sa_save_student23',
  'tim_admin_reset_personal_code','tim_fix23_doctor_identity',
  'tim_fix22_resolve_code','tim_delete_lecture_file')
 order by routine_name;
