-- SQL #96 Bundle127 delivery proof. Parent runs after #95.
-- Root: restored enter-once student holds device token, not personal
-- code/JWT. Announcement accepted it (SQL76); schedule/lecture via
-- tim_my_student_allowed, attendance, results did NOT -> empty/auth.
-- Fix: accept token ONLY via tim_ann_my_proof='STUDENT' (linked
-- exactly to this reg_id, unique roster+link, active). Idempotent.
create or replace function pg_temp.tim127_patch(p_sig text,p_marker text,p_pat text,p_rep text)
returns void language plpgsql as $$ declare v_def text; v_new text; begin
 select pg_get_functiondef(to_regprocedure(p_sig)) into v_def;
 if v_def is null then raise exception 'tim127 missing %',p_sig; end if;
 if position(p_marker in v_def)>0 then return; end if;
 v_new:=regexp_replace(v_def,p_pat,p_rep,'g');
 if v_new=v_def then raise exception 'tim127 anchor not found in %',p_sig; end if;
 execute v_new; end $$;
-- schedule + lecture gate
select pg_temp.tim127_patch('public.tim_my_student_allowed(text,text)','tim127dev',
 'if p_reg_id is null or length\(btrim\(p_reg_id\)\) = 0 then',
 $r$if p_code is not null and btrim(p_code) like 'timdev_%' and public.tim_ann_my_proof(p_reg_id,p_code)='STUDENT' then return true; end if; /*tim127dev*/
  if p_reg_id is null or length(btrim(p_reg_id)) = 0 then$r$);
-- attendance gate
select pg_temp.tim127_patch('public.tim_get_my_attendance(text,text)','tim127dev',
 'if not v_allowed then\s+return jsonb_build_object\(''ok'', false, ''error'', ''auth_required''\);',
 $r$if not v_allowed and p_code is not null and btrim(p_code) like 'timdev_%' and public.tim_ann_my_proof(v_reg,p_code)='STUDENT' then v_allowed := true; end if; /*tim127dev*/
  if not v_allowed then
    return jsonb_build_object('ok', false, 'error', 'auth_required');$r$);
-- results gate (empty set stays fail-closed for bogus)
select pg_temp.tim127_patch('public.tim_get_my_results(text,text)','tim127dev',
 'v_email := nullif\(auth\.jwt\(\) ->> ''email'', ''''\);',
 $r$if p_code is not null and btrim(p_code) like 'timdev_%' and public.tim_ann_my_proof(v_reg,p_code)='STUDENT' then return query select r.* from public.tim_student_results r where r.reg_id = v_reg order by r.exam_name, r.subject; return; end if; /*tim127dev*/
  v_email := nullif(auth.jwt() ->> 'email', '');$r$);
-- verify markers + bogus refused everywhere
select 'allowed127' as check_name,(position('tim127dev' in pg_get_functiondef('public.tim_my_student_allowed(text,text)'::regprocedure))>0)::text as result
union all select 'att127',(position('tim127dev' in pg_get_functiondef('public.tim_get_my_attendance(text,text)'::regprocedure))>0)::text
union all select 'res127',(position('tim127dev' in pg_get_functiondef('public.tim_get_my_results(text,text)'::regprocedure))>0)::text
union all select 'sched bogus',public.tim_get_my_schedule('27120034','timdev_bogus')->>'error'
union all select 'lec bogus',public.tim_list_my_lecture_files('27120034','timdev_bogus')->>'error'
union all select 'ann bogus',public.tim_list_my_announcements('27120034','timdev_bogus')->>'error'
union all select 'att bogus',public.tim_get_my_attendance('27120034','timdev_bogus')->>'error'
union all select 'res bogus rows',(select count(*) from public.tim_get_my_results('27120034','timdev_bogus'))::text;
