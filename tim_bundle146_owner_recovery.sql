-- SQL #146 owner recovery for forgotten Super Admin code.
-- Requires BOTH: (1) Google JWT of the known owner email, and
-- (2) a live Super Admin device-session token (existing saved
-- session). Non-owner / no JWT / bogus token: forbidden, fail-closed.
-- New code set by owner himself; old super code invalidated;
-- other SA device sessions revoked, current session fingerprint
-- follows the new hash so his saved login survives. Audit logged.
create or replace function public.tim_bundle146_owner_ok(p_device_token text)
returns boolean language plpgsql security definer set search_path=public as $$
declare v_email text:=lower(nullif(auth.jwt()->>'email',''));
begin
  if v_email is distinct from 'medicalhealthuk9@gmail.com' then return false; end if;
  if btrim(coalesce(p_device_token,'')) not like 'timdev_%' then return false; end if;
  return public.tim_validate_code(btrim(p_device_token))='Super Admin';
end $$;
revoke execute on function public.tim_bundle146_owner_ok(text) from public,anon,authenticated;
create or replace function public.tim_bundle146_owner_check(p_device_token text)
returns jsonb language plpgsql security definer set search_path=public as $$
begin
  if not public.tim_bundle146_owner_ok(p_device_token) then
    return jsonb_build_object('ok',false,'error','forbidden'); end if;
  return jsonb_build_object('ok',true,'owner',true);
end $$;
grant execute on function public.tim_bundle146_owner_check(text) to authenticated;
create or replace function public.tim_bundle146_owner_reset_super(p_device_token text,p_new_code text,p_confirm text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare r public.tim_access_codes%rowtype; v_new text; v_ver int;
begin
  if not public.tim_bundle146_owner_ok(p_device_token) then
    return jsonb_build_object('ok',false,'error','forbidden'); end if;
  if btrim(coalesce(p_new_code,''))='' or btrim(p_new_code) is distinct from btrim(coalesce(p_confirm,'')) then
    return jsonb_build_object('ok',false,'error','confirm_mismatch'); end if;
  if public.tim_fix23_weak_code23(btrim(p_new_code)) then
    return jsonb_build_object('ok',false,'error','weak_code'); end if;
  select * into r from public.tim_access_codes where id='official';
  if not found then return jsonb_build_object('ok',false,'error','codes_not_bootstrapped'); end if;
  if public.tim_code_verify(btrim(p_new_code),r.student_hash)
     or public.tim_code_verify(btrim(p_new_code),r.doctor_hash)
     or public.tim_code_verify(btrim(p_new_code),r.admin_hash) then
    return jsonb_build_object('ok',false,'error','duplicate_code'); end if;
  v_new:=public.tim_code_hash_new(btrim(p_new_code));
  update public.tim_access_codes set super_hash=v_new,
    codes_version=codes_version+1,updated_at=now()
   where id='official' returning codes_version into v_ver;
  update public.tim_device_sessions set fingerprint=v_new
   where token_hash=public.tim_hash_code(btrim(p_device_token))
     and role='Super Admin' and proof_kind='shared';
  update public.tim_device_sessions set revoked_at=now()
   where role='Super Admin' and proof_kind='shared' and revoked_at is null
     and token_hash is distinct from public.tim_hash_code(btrim(p_device_token));
  insert into public.tim_audit_log(action,details,actor_role,actor_name,actor_email)
  values('OWNER_SUPER_RECOVERY','roles changed: super version '||v_ver,
         'Super Admin','المشرف العام','medicalhealthuk9@gmail.com');
  insert into public.tim_audit_log(action,details,actor_role,actor_name,actor_email)
  values('ACCESS_CODES_ROTATED','roles changed: super version '||v_ver,
         'Super Admin','المشرف العام','medicalhealthuk9@gmail.com');
  return jsonb_build_object('ok',true,'version',v_ver,
    'verified',public.tim_validate_code(btrim(p_new_code))='Super Admin');
end $$;
grant execute on function public.tim_bundle146_owner_reset_super(text,text,text) to authenticated;
select 'check anon' as check_name,public.tim_bundle146_owner_check('bogus')->>'error' as result
union all select 'reset anon',public.tim_bundle146_owner_reset_super('bogus','x','x')->>'error'
union all select 'recovery fn',(select count(*)::text from pg_proc where proname='tim_bundle146_owner_reset_super');
