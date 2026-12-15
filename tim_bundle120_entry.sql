-- SQL #94 Bundle120 entry security: any email = Student only.
-- record_signin now REQUIRES JWT matching email (no anon name/last_seen
-- overwrite, no anon insert). New row always Student. Existing role
-- never changed here. my_role JWT-only, SA never from Google.
create or replace function public.tim_google_record_signin(p_email text,p_name text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_jwt text:=nullif(auth.jwt()->>'email',''); v_email text:=lower(btrim(coalesce(p_email,''))); v_exists boolean;
begin
 if v_email='' then return jsonb_build_object('ok',false,'error','email_required'); end if;
 if v_jwt is null or lower(v_jwt)<>v_email then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 select exists(select 1 from public.tim_google_users where lower(email)=v_email) into v_exists;
 if v_exists then
  update public.tim_google_users set last_seen=now(),name=coalesce(nullif(btrim(coalesce(p_name,'')),''),name),updated_at=now() where lower(email)=v_email;
  return jsonb_build_object('ok',true,'known',true);
 end if;
 insert into public.tim_google_users(email,role,name,active,first_seen,last_seen,updated_at)
 values(v_email,'Student',nullif(btrim(coalesce(p_name,'')),''),true,now(),now(),now());
 return jsonb_build_object('ok',true,'known',false,'role','Student');
end $$;
grant execute on function public.tim_google_record_signin(text,text) to anon,authenticated;
create or replace function public.tim_bundle102_my_role102() returns jsonb language plpgsql security definer set search_path=public as $$ declare v_email text:=nullif(auth.jwt()->>'email',''); g record; v_role text; begin
 if v_email is null then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 select * into g from public.tim_google_users where lower(email)=lower(v_email) limit 1;
 if not found then return jsonb_build_object('ok',true,'role','Student','rep_scope','','linked_student_id','','name','','email',lower(v_email)); end if;
 if g.active is distinct from true then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 v_role:=case lower(btrim(coalesce(g.role,''))) when 'representative' then 'Representative' when 'rep' then 'Representative' when 'مندوب' then 'Representative' when 'مندوبة' then 'Representative' when 'admin' then 'Admin' when 'doctor' then 'Doctor' else 'Student' end;
 return jsonb_build_object('ok',true,'role',v_role,'rep_scope',coalesce(g.rep_scope,''),'linked_student_id',coalesce(g.linked_student_id,''),'name',coalesce(g.name,''),'email',g.email); end; $$;
grant execute on function public.tim_bundle102_my_role102() to anon,authenticated;
select 'record anon' as check_name,public.tim_google_record_signin('bogus120@example.com','x')->>'error' as result
union all select 'my role no jwt',public.tim_bundle102_my_role102()->>'error'
union all select 'sa google rows',(select count(*)::text from public.tim_google_users where lower(btrim(coalesce(role,''))) in ('super admin','المشرف العام','المشرف الأعلى'));
