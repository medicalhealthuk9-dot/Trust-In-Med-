-- SQL #76 Bundle92 announcement delivery. Parent runs AFTER #75.
-- Root: enter-once restored student holds a device-session token, not
-- the personal code (memory-only) and often no live Google JWT, so
-- tim_list_my_announcements returned auth_required and the client
-- showed a fake empty list. Accept the device token ONLY when its
-- cloud session email is linked to exactly this reg_id.
create or replace function public.tim_ann_my_proof(p_reg_id text,p_code text default null)
returns text language plpgsql security definer set search_path=public as $$
declare v_email text; v_linked text; v_gu_count int; v_gu_email text; s record; g record;
begin
 if p_reg_id is null or length(btrim(p_reg_id))=0 then return null; end if;
 if p_code is not null and btrim(p_code) like 'timdev_%' then
  select d.email,d.role,d.proof_kind,d.fingerprint into s from public.tim_device_sessions d
   where d.token_hash=public.tim_hash_code(btrim(p_code)) and d.revoked_at is null and d.expires_at>now() limit 1;
  if not found then return null; end if;
  if s.proof_kind in ('shared','personal','job')
     and public.tim_device_fingerprint23(s.role,coalesce(s.email,''),s.proof_kind) is distinct from s.fingerprint then return null; end if;
  if coalesce(s.email,'')='' then return null; end if;
  select u.email,u.role,u.active,u.linked_student_id into g from public.tim_google_users u
   where lower(u.email)=lower(s.email) limit 1;
  if not found or g.active is distinct from true then return null; end if;
  if coalesce(g.role,'') not in ('Student','Representative') then return null; end if;
  if btrim(coalesce(g.linked_student_id,'')) is distinct from btrim(p_reg_id) then return null; end if;
  if (select count(*) from public.tim_google_users u where u.linked_student_id=btrim(p_reg_id))<>1 then return null; end if;
  if (select count(*) from public.tim_students st where st.reg_id=btrim(p_reg_id))<>1 then return null; end if;
  return 'STUDENT';
 end if;
 if p_code is not null and length(btrim(p_code))>0 then
  if public.tim_validate_code(btrim(p_code)) in ('Super Admin','Admin') then return 'STAFF'; end if;
 end if;
 v_email:=nullif(auth.jwt()->>'email','');
 if v_email is not null then
  select gu.linked_student_id into v_linked from public.tim_google_users gu where lower(gu.email)=lower(v_email) limit 1;
  if v_linked is not null and btrim(v_linked)=btrim(p_reg_id) then return 'STUDENT'; end if;
 end if;
 if p_code is not null and length(btrim(p_code))>0 then
  select count(*) into v_gu_count from public.tim_google_users gu where gu.linked_student_id=btrim(p_reg_id);
  if v_gu_count=1 then
   select gu.email into v_gu_email from public.tim_google_users gu where gu.linked_student_id=btrim(p_reg_id) limit 1;
   if v_gu_email is not null and public.tim_validate_student_code(v_gu_email,p_code) then return 'STUDENT'; end if;
  end if;
 end if;
 return null;
end; $$;
revoke execute on function public.tim_ann_my_proof(text,text) from public,anon,authenticated;
select 'ann proof bogus' as check_name, coalesce(public.tim_ann_my_proof('27120034','bogus-dummy'),'forbidden') as result
union all select 'ann proof null', coalesce(public.tim_ann_my_proof('27120034',null),'forbidden')
union all select 'ann proof device bogus', coalesce(public.tim_ann_my_proof('27120034','timdev_bogus'),'forbidden')
union all select 'ann list bogus', public.tim_list_my_announcements('27120034','bogus-dummy')->>'error';
