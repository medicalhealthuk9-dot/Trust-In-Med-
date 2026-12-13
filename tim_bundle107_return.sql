-- SQL #87 Bundle107 return-after-exit proof for ALL roles.
-- Parent runs. Own proof only; wrong/empty/null refused (coalesce!).
create or replace function public.tim_bundle107_return_proof107(p_role text,p_reg_id text,p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_role text:=btrim(coalesce(p_role,'')); v_code text:=btrim(coalesce(p_code,''));
  v_shared text; v_actor jsonb; v_kind text; v_doc jsonb; v_n int;
begin
  if v_code='' or v_role not in ('Student','Representative','Admin','Super Admin','Doctor') then
    return jsonb_build_object('ok',false,'error','auth_required'); end if;
  v_shared:=public.tim_validate_code(v_code);
  if coalesce(v_shared,'')=v_role then
    return jsonb_build_object('ok',true,'role',v_role,'via','shared'); end if;
  v_actor:=public.tim_fix23_actor23(v_code);
  v_kind:=case coalesce(v_actor->>'kind','') when 'rep' then 'Representative'
    when 'admin' then 'Admin' when 'super' then 'Super Admin'
    when 'doctor' then 'Doctor' else '' end;
  if v_kind=v_role then
    return jsonb_build_object('ok',true,'role',v_role,'via','personal',
      'scope',coalesce(v_actor->>'scope','')); end if;
  if v_role='Student' and btrim(coalesce(p_reg_id,''))<>''
     and coalesce(public.tim_fix12_student_proof(btrim(p_reg_id),v_code),false) then
    return jsonb_build_object('ok',true,'role','Student','via','personal',
      'reg_id',btrim(p_reg_id)); end if;
  if v_role='Doctor' then
    v_doc:=public.tim_doctor_validate_personal_code(v_code);
    if coalesce((v_doc->>'ok')::boolean,false) then
      return jsonb_build_object('ok',true,'role','Doctor','via','personal'); end if;
    select count(*) into v_n from public.tim_google_users g
     where g.role='Doctor' and g.active is true
       and nullif(public.tim_fix23_norm_job23(g.job_number),'') is not null
       and public.tim_fix23_norm_job23(g.job_number)=public.tim_fix23_norm_job23(v_code);
    if v_n=1 then
      return jsonb_build_object('ok',true,'role','Doctor','via','job_number'); end if;
  end if;
  return jsonb_build_object('ok',false,'error','auth_required');
end; $$;
grant execute on function public.tim_bundle107_return_proof107(text,text,text) to anon,authenticated;
select 'student bogus' as check_name,public.tim_bundle107_return_proof107('Student','27120034','bogus-dummy')->>'error' as result
union all select 'rep bogus',public.tim_bundle107_return_proof107('Representative','','bogus-dummy')->>'error'
union all select 'sa null',public.tim_bundle107_return_proof107('Super Admin','',null)->>'error'
union all select 'doctor empty',public.tim_bundle107_return_proof107('Doctor','','')->>'error'
union all select 'bad role',public.tim_bundle107_return_proof107('Bogus','','bogus-dummy')->>'error';
-- Expected: auth_required x5. Correct codes proven on device per role.
