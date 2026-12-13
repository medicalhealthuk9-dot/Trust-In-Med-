-- SQL #86 Bundle105 cells31-40. Parent runs. (#80 separate pending.)
-- 31-35 templates: Rep=Admin except Settings (canApprove true), blank role fail-closed.
update public.tim_role_permissions set perms=jsonb_set(perms,'{canApprove}','true'::jsonb) where role='Representative';
update public.tim_role_permissions set perms=jsonb_set(perms,'{canExportReports}','false'::jsonb) where role='Student';
do $do$ declare d text; n text; begin
 d:=pg_get_functiondef('public.tim_fix23_template_allows23(text,text)'::regprocedure);
 n:=replace(d,'"canApprove":false,"canUploadFiles":true,"canViewLibrary":true,"canDownloadFiles":true,"canExportReports":true,"canAccessSettings":false}''::jsonb),
    ''Student''','"canApprove":true,"canUploadFiles":true,"canViewLibrary":true,"canDownloadFiles":true,"canExportReports":true,"canAccessSettings":false}''::jsonb),
    ''Student''');
 if n=d then raise exception 'anchor template canonical'; end if; execute n;
 d:=pg_get_functiondef('public.tim_fix60_template_gate60()'::regprocedure);
 n:=replace(d,'if coalesce(v_role, '''') <> '''' and not public.tim_fix23_template_allows23(v_role, v_key) then',
   'if coalesce(v_role,'''') = '''' or not public.tim_fix23_template_allows23(v_role, v_key) then');
 if n=d then raise exception 'anchor gate60 blank'; end if; execute n;
 -- 36 assignment save accepts doctor_ref (md5 of email) as well as legacy email
 d:=pg_get_functiondef('public.tim_rep_set_doctor_assignment23(text,text,text,text)'::regprocedure);
 if position('doctor_ref105' in d)=0 then
  n:=replace(d,'v_email text := lower(btrim(coalesce(p_email, '''')));',
   'v_email text := lower(btrim(coalesce(p_email, ''''))); -- doctor_ref105');
  if n=d then raise exception 'anchor assign email'; end if;
  n:=replace(n,'begin','begin
  if v_email ~ ''^[0-9a-f]{32}$'' then select lower(email) into v_email from public.tim_google_users where role=''Doctor'' and md5(lower(email))=v_email limit 1; v_email:=coalesce(v_email,''''); end if;',1);
  execute n;
 end if;
end $do$;
-- 36 assignment list: no email leaves server
create or replace function public.tim_rep_doctor_assignments23(p_code text) returns jsonb language plpgsql security definer set search_path=public as $$
declare v_actor jsonb:=public.tim_fix23_actor23(p_code); v_scope text; v_rows jsonb; begin
 if v_actor is null or coalesce(v_actor->>'kind','')<>'rep' then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 v_scope:=lower(btrim(coalesce(v_actor->>'scope','')));
 if coalesce(v_scope,'') not in ('boys','girls') then return jsonb_build_object('ok',false,'error','rep_scope_required'); end if;
 select coalesce(jsonb_agg(jsonb_build_object('doctor_ref',md5(lower(g.email)),'name',g.name,'subject',g.subject,'doctor_type',g.doctor_type,'prac_group',coalesce(g.prac_group,''),'theo_groups',coalesce(g.theo_groups,''),'active',g.active) order by g.name),'[]'::jsonb) into v_rows from public.tim_google_users g where g.role='Doctor';
 return jsonb_build_object('ok',true,'scope',v_scope,'rows',v_rows); end; $$;
grant execute on function public.tim_rep_doctor_assignments23(text) to anon,authenticated;
-- 37 exam dates: Rep (actor-proven) publish/delete like Admin
create or replace function public.tim_publish_exam_date(p_code text,p_title text,p_exam_date date,p_subject text,p_notes text) returns jsonb language plpgsql security definer set search_path=public as $$
declare v_role text; v_actor jsonb:=public.tim_fix23_actor23(p_code); v_by text; v_id uuid; begin
 v_role:=public.tim_validate_code(btrim(coalesce(p_code,'')));
 if coalesce(v_actor->>'kind','')='rep' then v_role:='Representative'; end if;
 if coalesce(v_role,'') not in ('Admin','Super Admin','Representative') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if btrim(coalesce(p_title,''))='' then return jsonb_build_object('ok',false,'error','title is required'); end if;
 if p_exam_date is null then return jsonb_build_object('ok',false,'error','exam_date is required'); end if;
 if p_exam_date < (now() at time zone 'Asia/Aden')::date then return jsonb_build_object('ok',false,'error','past_date'); end if;
 select d.id into v_id from public.tim_exam_dates d where lower(btrim(d.title))=lower(btrim(p_title)) and d.exam_date=p_exam_date and lower(btrim(coalesce(d.subject,'')))=lower(btrim(coalesce(p_subject,''))) limit 1;
 if v_id is not null then return jsonb_build_object('ok',false,'error','duplicate_exam','id',v_id); end if;
 v_by:=case v_role when 'Super Admin' then 'المشرف الأعلى' when 'Representative' then 'المندوب' else 'الإدارة' end;
 insert into public.tim_exam_dates(title,subject,exam_date,notes,created_by,created_by_role) values(btrim(p_title),nullif(btrim(coalesce(p_subject,'')),''),p_exam_date,nullif(btrim(coalesce(p_notes,'')),''),v_by,v_role) returning id into v_id;
 return jsonb_build_object('ok',true,'id',v_id,'verified',exists(select 1 from public.tim_exam_dates where id=v_id)); end; $$;
create or replace function public.tim_delete_exam_date(p_code text,p_id uuid) returns jsonb language plpgsql security definer set search_path=public as $$
declare v_role text; v_actor jsonb:=public.tim_fix23_actor23(p_code); v_n int; begin
 v_role:=public.tim_validate_code(btrim(coalesce(p_code,'')));
 if coalesce(v_actor->>'kind','') in ('rep','admin','super') then v_role:='Representative'; end if;
 if coalesce(v_role,'') not in ('Admin','Super Admin','Representative') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if p_id is null then return jsonb_build_object('ok',false,'error','exam date id is required'); end if;
 delete from public.tim_exam_dates where id=p_id; get diagnostics v_n=row_count;
 return jsonb_build_object('ok',true,'deleted',v_n,'verified_gone',not exists(select 1 from public.tim_exam_dates where id=p_id)); end; $$;
grant execute on function public.tim_publish_exam_date(text,text,date,text,text) to anon,authenticated;
grant execute on function public.tim_delete_exam_date(text,uuid) to anon,authenticated;
-- 39-40 reports cloud dataset Rep own gender / Admin+SA all
create or replace function public.tim_bundle105_reports105(p_code text) returns jsonb language plpgsql security definer set search_path=public as $$
declare v jsonb:=public.tim_fix23_actor23(p_code); v_scope text; v_theo text; v_lo int; v_hi int; begin
 if v is null or coalesce(v->>'kind','') not in ('rep','admin','super') then
  if coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'') in ('Admin','Super Admin') then v_scope:='all';
  else return jsonb_build_object('ok',false,'error','forbidden'); end if;
 elsif coalesce(v->>'kind','')='rep' then
  v_scope:=coalesce(v->>'scope','');
  if v_scope not in ('boys','girls') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 else v_scope:='all'; end if;
 v_theo:=case when v_scope='boys' then 'B' when v_scope='girls' then 'A' else '' end;
 v_lo:=case when v_scope='boys' then 10 else 1 end; v_hi:=19;
 return jsonb_build_object('ok',true,'scope',v_scope,
  'students',(select count(*) from public.tim_students s where v_scope='all' or public.tim_fix23_student_gender_scope(s.reg_id)=v_scope),
  'lectures_7d',(select count(*) from public.tim_lecture_files f where f.created_at>now()-interval '7 days' and (v_scope='all' or public.tim_fx1_target_keys(f.target_group) && array['ALL',v_theo] or exists(select 1 from unnest(public.tim_fx1_target_keys(f.target_group)) k where k ~ '^[0-9]{1,2}$' and k::int between v_lo and v_hi))),
  'announcements',(select count(*) from public.tim_announcements a where a.expires_at>now() and (v_scope='all' or coalesce(nullif(btrim(coalesce(a.target_scope,'')),''),'ALL')='ALL' or a.target_scope='theo-'||v_theo or (a.target_scope ~ '^prac-[0-9]+$' and substring(a.target_scope from 6)::int between v_lo and v_hi))),
  'attendance_sheets',(select count(*) from public.tim_attendance_sheets sh where v_scope='all' or (sh.kind='theo' and sh.grp=v_theo) or (sh.kind='prac' and sh.grp ~ '^[0-9]+$' and sh.grp::int between v_lo and v_hi)),
  'results_rows',(select count(*) from public.tim_student_results r where v_scope='all' or public.tim_fix23_student_gender_scope(r.reg_id)=v_scope),
  'exam_dates',(select count(*) from public.tim_exam_dates e where e.exam_date>=(now() at time zone 'Asia/Aden')::date),
  'published_lectures',(select count(*) from public.tim_published_schedule),
  'published_at',(select max(updated_at)::text from public.tim_published_schedule));
end; $$;
grant execute on function public.tim_bundle105_reports105(text) to anon,authenticated;
select public.tim_fix23_template_allows23('','canAdd') as blank_must_false,
 public.tim_fix23_template_allows23('Representative','canApprove') as rep_approve_must_true,
 public.tim_fix23_template_allows23('Representative','canAccessSettings') as rep_settings_must_false,
 public.tim_fix23_template_allows23('Student','canExportReports') as student_export_must_false,
 public.tim_bundle105_reports105('bogus-dummy')->>'error' as reports_bogus,
 public.tim_publish_exam_date('bogus-dummy','x',current_date+7,null,null)->>'error' as exam_bogus,
 public.tim_rep_doctor_assignments23('bogus-dummy')->>'error' as assign_bogus;
