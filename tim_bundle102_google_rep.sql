-- SQL #83 Bundle102 Google return Rep auto-activate (parent after #82)
create or replace function public.tim_bundle102_my_role102() returns jsonb language plpgsql security definer set search_path=public as $$ declare v_email text:=nullif(auth.jwt()->>'email',''); g record; v_role text; begin
 if v_email is null then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 select * into g from public.tim_google_users where lower(email)=lower(v_email) limit 1;
 if not found or g.active is distinct from true then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 v_role:=case lower(btrim(coalesce(g.role,''))) when 'representative' then 'Representative' when 'rep' then 'Representative' when 'مندوب' then 'Representative' when 'مندوبة' then 'Representative' when 'admin' then 'Admin' when 'doctor' then 'Doctor' else 'Student' end;
 return jsonb_build_object('ok',true,'role',v_role,'rep_scope',coalesce(g.rep_scope,''),'linked_student_id',coalesce(g.linked_student_id,''),'name',coalesce(g.name,''),'email',g.email); end; $$;
grant execute on function public.tim_bundle102_my_role102() to anon,authenticated;
select 'my role no jwt' as check_name, public.tim_bundle102_my_role102()->>'error' as result;
