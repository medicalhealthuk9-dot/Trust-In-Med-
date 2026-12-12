-- =====================================================================
-- TRUST IN MED — Fix 23 Batch 10 (cells 91-100 entry/sessions)
-- SQL #38. Parent runs AFTER #34 -> #35 -> #36 -> #37, in order.
-- Idempotent CREATE OR REPLACE. No data dropped.
-- NULL-gate rule: coalesce / is distinct from / explicit allowlist;
-- bogus shared/personal/job/device proofs refuse.
-- =====================================================================

create or replace function public.tim_device_session_issue(
  p_role text, p_email text, p_proof_kind text, p_proof text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_role text := btrim(coalesce(p_role, ''));
  v_kind text := btrim(coalesce(p_proof_kind, ''));
  v_jwt text := lower(nullif(auth.jwt() ->> 'email', ''));
  g public.tim_google_users%rowtype;
  v_effective text; v_token text; v_fp text;
begin
  if v_role not in ('Student','Doctor','Admin','Representative','Super Admin') then
    return jsonb_build_object('ok', false, 'error', 'bad_role');
  end if;
  if v_kind = 'google' then
    if v_jwt is null then return jsonb_build_object('ok', false, 'error', 'no_jwt'); end if;
    v_email := v_jwt;
    select * into g from public.tim_google_users where lower(email) = v_email;
    if not found or g.active is distinct from true or coalesce(g.role,'') not in ('Student','Doctor','Admin','Representative','Super Admin') then return jsonb_build_object('ok', false, 'error', 'no_account'); end if;
    v_effective := case when g.role = 'Super Admin' then 'Student' else g.role end;
    if v_role is distinct from v_effective then return jsonb_build_object('ok', false, 'error', 'role_mismatch'); end if;
    if v_effective = 'Doctor' and nullif(regexp_replace(coalesce(g.job_number,''),'[\s-]','','g'),'') is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_no_job');
    end if;
  elsif v_kind = 'personal' then
    if v_email = '' or not public.tim_validate_student_code(v_email, btrim(coalesce(p_proof,''))) then
      return jsonb_build_object('ok', false, 'error', 'bad_proof');
    end if;
    select * into g from public.tim_google_users where lower(email) = v_email;
    if not found or g.active is distinct from true or coalesce(g.role,'') not in ('Student','Doctor','Admin','Representative','Super Admin') then return jsonb_build_object('ok', false, 'error', 'no_account'); end if;
    v_effective := case when g.role = 'Super Admin' then 'Student' else g.role end;
    if v_role is distinct from v_effective then
      return jsonb_build_object('ok', false, 'error', 'role_mismatch');
    end if;
  elsif v_kind = 'job' then
    select * into g from public.tim_google_users
     where role = 'Doctor' and active is true
       and nullif(btrim(coalesce(subject,'')),'') is not null
       and regexp_replace(coalesce(job_number,''),'[\s-]','','g')
           = regexp_replace(btrim(coalesce(p_proof,'')),'[\s-]','','g')
       and nullif(regexp_replace(coalesce(job_number,''),'[\s-]','','g'),'') is not null
     limit 1;
    if (select count(*) from public.tim_google_users g2 where g2.role='Doctor' and g2.active is true and regexp_replace(coalesce(g2.job_number,''),'[\s-]','','g') = regexp_replace(btrim(coalesce(p_proof,'')),'[\s-]','','g')) <> 1 or not found or v_role is distinct from 'Doctor' then
      if public.tim_rate_note23('job') then perform pg_sleep(1.5); end if;
      return jsonb_build_object('ok', false, 'error', 'bad_proof');
    end if;
    v_email := lower(g.email); v_effective := 'Doctor';
  elsif v_kind = 'shared' then
    if public.tim_validate_code(btrim(coalesce(p_proof,''))) is distinct from v_role then
      return jsonb_build_object('ok', false, 'error', 'bad_proof');
    end if;
    v_effective := v_role;
    if v_role in ('Super Admin','Student') then v_email := nullif(v_email, ''); end if;
  else
    return jsonb_build_object('ok', false, 'error', 'bad_kind');
  end if;
  v_fp := public.tim_device_fingerprint23(v_role, coalesce(v_email,''), v_kind);
  if v_kind in ('shared','personal','job') and v_fp = '' then
    return jsonb_build_object('ok', false, 'error', 'no_fingerprint');
  end if;
  v_token := 'timdev_' || encode(extensions.gen_random_bytes(32), 'hex');
  insert into public.tim_device_sessions (token_hash, email, role, proof_kind, fingerprint)
  values (public.tim_hash_code(v_token), nullif(v_email,''), v_role, v_kind, v_fp);
  return jsonb_build_object('ok', true, 'token', v_token, 'role', v_role, 'email', coalesce(v_email,''));
end $$;
grant execute on function public.tim_device_session_issue(text, text, text, text) to anon, authenticated;
create or replace function public.tim_device_session_verify(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  s public.tim_device_sessions%rowtype;
  g public.tim_google_users%rowtype;
  v_role text; v_token text; v_fp text;
begin
  if p_token is null or btrim(p_token) not like 'timdev_%' then
    return jsonb_build_object('ok', false, 'error', 'bad_token');
  end if;
  select * into s from public.tim_device_sessions
   where token_hash = public.tim_hash_code(btrim(p_token));
  if not found or s.revoked_at is not null or s.expires_at <= now() then
    if public.tim_rate_note23('device-token') then perform pg_sleep(1.5); end if;
    return jsonb_build_object('ok', false, 'error', 'revoked');
  end if;
  v_role := s.role;
  -- Fingerprint: code rotation / personal-code change / job change revoke.
  v_fp := public.tim_device_fingerprint23(s.role, coalesce(s.email,''), s.proof_kind);
  if s.proof_kind in ('shared','personal','job') and v_fp is distinct from s.fingerprint then
    update public.tim_device_sessions set revoked_at = now() where token_hash = s.token_hash;
    return jsonb_build_object('ok', false, 'error', 'rotated');
  end if;
  if s.email is not null and s.email <> '' then
    select * into g from public.tim_google_users where lower(email) = lower(s.email);
    if not found or g.active is distinct from true or coalesce(g.role,'') not in ('Student','Doctor','Admin','Representative','Super Admin') then
      update public.tim_device_sessions set revoked_at = now() where token_hash = s.token_hash;
      return jsonb_build_object('ok', false, 'error', 'revoked');
    end if;
    -- Fix 18 downgrade: effective role is the CURRENT cloud role.
    v_role := case when g.role = 'Super Admin' then 'Student' else g.role end;
    if s.proof_kind = 'shared' and s.role in ('Super Admin','Admin') then v_role := s.role; end if;
    if v_role = 'Student'
       and nullif(btrim(coalesce(g.linked_student_id,'')),'') is null
       and s.proof_kind <> 'shared' then
      update public.tim_device_sessions set revoked_at = now() where token_hash = s.token_hash;
      return jsonb_build_object('ok', false, 'error', 'demoted');
    end if;
    if v_role = 'Doctor' and (nullif(regexp_replace(coalesce(g.job_number,''),'[\s-]','','g'),'') is null or nullif(btrim(coalesce(g.subject,'')),'') is null) then
      update public.tim_device_sessions set revoked_at = now() where token_hash = s.token_hash;
      return jsonb_build_object('ok', false, 'error', 'revoked');
    end if;
  end if;
  -- Rotate on every use; slide expiry.
  v_token := 'timdev_' || encode(extensions.gen_random_bytes(32), 'hex');
  update public.tim_device_sessions
     set token_hash = public.tim_hash_code(v_token), role = v_role,
         last_used_at = now(), expires_at = now() + interval '180 days'
   where token_hash = s.token_hash;
  return jsonb_build_object(
    'ok', true, 'token', v_token, 'role', v_role,
    'email', coalesce(s.email, ''),
    'name', coalesce(g.name, ''), 'subject', coalesce(g.subject, ''),
    'linked_student_id', coalesce(g.linked_student_id, ''),
    'job_number', coalesce(g.job_number, ''),
    'doctor_type', coalesce(g.doctor_type, ''),
    'prac_group', coalesce(g.prac_group, ''),
    'theo_groups', coalesce(g.theo_groups, ''),
    'rep_scope', coalesce(g.rep_scope, ''));
end $$;
grant execute on function public.tim_device_session_verify(text) to anon, authenticated;

create or replace function public.tim_device_session_revoke(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  update public.tim_device_sessions set revoked_at = now()
   where token_hash = public.tim_hash_code(btrim(coalesce(p_token,'')))
     and revoked_at is null;
  return jsonb_build_object('ok', true);
end $$;
grant execute on function public.tim_device_session_revoke(text) to anon, authenticated;

create or replace function public.tim_validate_code(p_code text)
returns text language plpgsql security definer set search_path = public as $$
declare
  r public.tim_access_codes%rowtype; h text; v_code text := btrim(coalesce(p_code,''));
  s public.tim_device_sessions%rowtype; g public.tim_google_users%rowtype;
begin
  if v_code = '' then return null; end if;
  -- Device token: proof for ITS role only (silent SA/Admin restore).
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
  h := public.tim_hash_code(v_code);
  -- Correct code always works (no weaponisable lockout).
  if r.super_hash   is not null and h = r.super_hash   then return 'Super Admin'; end if;
  if r.admin_hash   is not null and h = r.admin_hash   then return 'Admin';       end if;
  if r.doctor_hash  is not null and h = r.doctor_hash  then return 'Doctor';      end if;
  if r.student_hash is not null and h = r.student_hash then return 'Student';     end if;
  if public.tim_rate_note23('shared-code') then perform pg_sleep(1.5); end if;
  return null;
end $$;
grant execute on function public.tim_validate_code(text) to anon, authenticated;


create or replace function public.tim_google_link_self(p_reg_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_reg text := btrim(coalesce(p_reg_id, ''));
  v_other text;
  v_role text;
  v_n int;
begin
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  v_email := lower(btrim(v_email));
  if v_reg = '' then
    return jsonb_build_object('ok', false, 'error', 'regid_required');
  end if;
  select count(*) into v_n from public.tim_students s where s.reg_id = v_reg and s.active is distinct from false;
  if v_n = 0 then
    return jsonb_build_object('ok', false, 'error', 'student_not_found');
  end if;
  if v_n > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
  end if;
  select role into v_role from public.tim_google_users
   where lower(email) = v_email and active is true;
  if found and coalesce(v_role, '') not in ('Student','Representative','Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  select lower(email) into v_other from public.tim_google_users
   where linked_student_id = v_reg and lower(email) <> v_email limit 1;
  if v_other is not null then
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;
  if exists (select 1 from public.tim_google_users
              where linked_student_id = v_reg
                and lower(email) <> v_email
                and coalesce(btrim(personal_code_hash), '') <> '') then
    return jsonb_build_object('ok', false, 'error', 'code_protected');
  end if;
  insert into public.tim_google_users
    (email, role, linked_student_id, active, first_seen, last_seen, updated_at)
  values (v_email, 'Student', v_reg, true, now(), now(), now())
  on conflict (email) do update set
    linked_student_id = excluded.linked_student_id,
    unlinked_at = null,
    last_seen = now(),
    updated_at = now();
  return jsonb_build_object('ok', true, 'linked', v_reg);
end;
$$;
grant execute on function public.tim_google_link_self(text)
  to anon, authenticated;

create or replace function public.tim_google_link_by_code(
  p_email text, p_code text, p_reg_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_reg text := btrim(coalesce(p_reg_id, ''));
  v_other text;
  v_unlinked timestamptz;
  v_role text;
  v_n int;
begin
  if v_email = '' or v_reg = '' or p_code is null or btrim(p_code) = '' then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;
  if not public.tim_validate_student_code(v_email, btrim(p_code)) then
    return jsonb_build_object('ok', false, 'error', 'bad_code');
  end if;
  select count(*) into v_n from public.tim_students s where s.reg_id = v_reg and s.active is distinct from false;
  if v_n = 0 then
    return jsonb_build_object('ok', false, 'error', 'student_not_found');
  end if;
  if v_n > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
  end if;
  select unlinked_at, role into v_unlinked, v_role
    from public.tim_google_users where lower(email) = v_email and active is true;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if coalesce(v_role, '') not in ('Student','Representative','Admin') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_unlinked is not null then
    return jsonb_build_object('ok', false, 'error', 'unlinked');
  end if;
  select lower(email) into v_other from public.tim_google_users
   where linked_student_id = v_reg and lower(email) <> v_email limit 1;
  if v_other is not null then
    return jsonb_build_object('ok', false, 'error', 'taken');
  end if;
  if exists (select 1 from public.tim_google_users
              where linked_student_id = v_reg
                and lower(email) <> v_email
                and coalesce(btrim(personal_code_hash), '') <> '') then
    return jsonb_build_object('ok', false, 'error', 'code_protected');
  end if;
  update public.tim_google_users
     set linked_student_id = v_reg, unlinked_at = null,
         last_seen = now(), updated_at = now()
   where lower(email) = v_email;
  return jsonb_build_object('ok', true, 'linked', v_reg);
end;
$$;
grant execute on function public.tim_google_link_by_code(text, text, text)
  to anon, authenticated;

create or replace function public.tim_doctor_lookup_by_job_number(
  p_job_number text)
returns table (email text, role text, subject text, name text, active boolean,
  job_number text, job_verified_at timestamptz, doctor_type text,
  prac_group text, theo_groups text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job text := public.tim_fix23_norm_job23(p_job_number);
  v_n int;
begin
  if v_job is null then return; end if;
  select count(*) into v_n from public.tim_google_users g
   where g.role = 'Doctor' and g.active is true
     and public.tim_fix23_norm_job23(g.job_number) = v_job;
  if v_n <> 1 then if public.tim_rate_note23('job') then perform pg_sleep(1.5); end if; return; end if;
  return query
    select g.email, g.role, g.subject, g.name, g.active, g.job_number,
           g.job_verified_at, g.doctor_type, g.prac_group, g.theo_groups
      from public.tim_google_users g
     where g.role = 'Doctor' and g.active is true
       and public.tim_fix23_norm_job23(g.job_number) = v_job;
end;
$$;
grant execute on function public.tim_doctor_lookup_by_job_number(text)
  to anon, authenticated;

create or replace function public.tim_doctor_verify_job_email(
  p_email text, p_job_number text)
returns table (email text, role text, subject text, name text, active boolean,
  job_number text, job_verified_at timestamptz, doctor_type text, prac_group text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_job text := public.tim_fix23_norm_job23(p_job_number);
  v_n int;
begin
  if v_job is null or btrim(coalesce(p_email, '')) = '' then
    return;
  end if;
  select count(*) into v_n from public.tim_google_users g
   where g.role = 'Doctor' and g.active is true
     and public.tim_fix23_norm_job23(g.job_number) = v_job;
  if v_n <> 1 then if public.tim_rate_note23('job') then perform pg_sleep(1.5); end if; return; end if;
  return query
    select g.email, g.role, g.subject, g.name, g.active, g.job_number,
           g.job_verified_at, g.doctor_type, g.prac_group
      from public.tim_google_users g
     where lower(g.email) = lower(btrim(p_email))
       and g.role = 'Doctor' and g.active is true
       and public.tim_fix23_norm_job23(g.job_number) = v_job;
end;
$$;
grant execute on function public.tim_doctor_verify_job_email(text, text)
  to anon, authenticated;

-- ---- 5) Cell 78: disable revokes sessions on every path --------------
create or replace function public.tim_doctor_session_valid(p_code text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_s record;
begin
  if btrim(coalesce(p_code, '')) = '' then return false; end if;
  select ds.email, ds.doctor_name into v_s
    from public.tim_doctor_sessions ds
   where ds.token_hash = public.tim_hash_code(btrim(p_code))
     and ds.expires_at > now()
   limit 1;
  if not found then return false; end if;
  -- Disabled / deleted Google doctor: session dead immediately.
  if coalesce(btrim(v_s.email), '') <> ''
     and not exists (select 1 from public.tim_google_users g
                      where lower(g.email) = lower(v_s.email)
                        and g.role = 'Doctor'
                        and g.active is true and nullif(btrim(coalesce(g.subject,'')),'') is not null and nullif(public.tim_fix23_norm_job23(g.job_number),'') is not null) then
    return false;
  end if;
  -- Disabled section-67 account: session dead immediately.
  if exists (select 1 from public.tim_doctor_accounts a
              where a.active is false
                and (lower(btrim(coalesce(a.email, '')))
                       = lower(coalesce(v_s.email, ''))
                     or lower(btrim(a.name))
                       = lower(btrim(coalesce(v_s.doctor_name, ''))))) then
    return false;
  end if;
  return true;
end;
$$;
grant execute on function public.tim_doctor_session_valid(text) to anon, authenticated;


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
  if public.tim_hash_code(btrim(p_code)) = g.personal_code_hash then
    perform public.tim_rate_clear('student:' || v_email);
    return jsonb_build_object('ok',true,'role',case when g.role='Super Admin' then 'Student' else coalesce(g.role,'Student') end);
  end if;
  if public.tim_rate_note23('personal', v_email) then perform pg_sleep(1.5); end if;
  return jsonb_build_object('ok',false,'error','bad-code');
end $$;
grant execute on function public.tim_validate_student_code_checked(text,text) to anon, authenticated;

create or replace function public.tim_google_set_personal_code(
  p_new_hash text, p_email text default null, p_code text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_email text; v_updated int := 0; v_stored text; v_active boolean;
begin
  if coalesce(btrim(p_new_hash),'') !~ '^[0-9a-f]{64}$' then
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
  update public.tim_google_users
     set personal_code_hash=lower(btrim(p_new_hash)), code_changed_at=now(), updated_at=now()
   where lower(email)=v_email and active is true;
  get diagnostics v_updated = row_count;
  if v_updated <> 1 then return jsonb_build_object('ok',false,'error','not_found'); end if;
  delete from public.tim_device_sessions where lower(email)=v_email and proof_kind='personal';
  return jsonb_build_object('ok',true,'verified',exists(select 1 from public.tim_google_users where lower(email)=v_email and personal_code_hash=lower(btrim(p_new_hash))));
end $$;
grant execute on function public.tim_google_set_personal_code(text,text,text) to anon, authenticated;

create or replace function public.tim_doctor_validate_personal_code(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_hash text := public.tim_hash_code(btrim(coalesce(p_code,''))); v_n int; v_g record;
begin
  if btrim(coalesce(p_code,'')) = '' then return jsonb_build_object('ok',false,'error','bad-code'); end if;
  select count(*) into v_n from public.tim_google_users g
   where g.role='Doctor' and g.active is true and g.personal_code_hash=v_hash;
  if v_n <> 1 or exists(select 1 from public.tim_doctor_accounts a where a.code_hash=v_hash) then
    if public.tim_rate_note23('doctor-personal') then perform pg_sleep(1.5); end if;
    return jsonb_build_object('ok',false,'error',case when v_n>1 then 'duplicate' else 'bad-code' end);
  end if;
  select lower(g.email) as email,g.name,g.subject,g.job_number,g.doctor_type,g.prac_group,g.theo_groups into v_g
    from public.tim_google_users g
   where g.role='Doctor' and g.active is true and g.personal_code_hash=v_hash;
  if nullif(btrim(coalesce(v_g.subject,'')),'') is null then return jsonb_build_object('ok',false,'error','no-subject'); end if;
  if nullif(public.tim_fix23_norm_job23(v_g.job_number),'') is null then return jsonb_build_object('ok',false,'error','no-job'); end if;
  return jsonb_build_object('ok',true,'name',v_g.name,'subject',coalesce(v_g.subject,''),'email',coalesce(v_g.email,''),'job_number',coalesce(v_g.job_number,''),'doctor_type',coalesce(v_g.doctor_type,''),'prac_group',coalesce(v_g.prac_group,''),'theo_groups',coalesce(v_g.theo_groups,''));
end $$;
grant execute on function public.tim_doctor_validate_personal_code(text) to anon, authenticated;

-- Verification (bogus proofs must refuse; objects landed).
select public.tim_device_session_issue('Admin','bogus@example.invalid','google','') as issue_bogus_expect_refuse,
       public.tim_validate_student_code_checked('bogus@example.invalid','bogus-code-fix23') as personal_bogus_expect_refuse,
       public.tim_doctor_validate_personal_code('bogus-code-fix23') as doctor_personal_bogus_expect_refuse,
       public.tim_validate_code('bogus-code-fix23') as shared_bogus_expect_null;
select routine_name from information_schema.routines
 where routine_schema='public' and routine_name in
 ('tim_device_session_issue','tim_device_session_verify','tim_validate_code',
  'tim_validate_student_code_checked','tim_google_link_self','tim_google_link_by_code',
  'tim_google_set_personal_code','tim_doctor_lookup_by_job_number',
  'tim_doctor_verify_job_email','tim_doctor_session_valid','tim_doctor_validate_personal_code')
 order by routine_name;
