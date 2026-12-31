-- SQL #137 real memberships: staff/student scope comes from a
-- membership row, never a Batch-11 guess. Backfills current Batch 11
-- people (their real scope today); a second university gets its own
-- rows. Shared codes prove a role, not a university: scope_unassigned.
create unique index if not exists tim_memberships137_email_role_scope
  on public.tim_memberships131(lower(email),role,university_id,college_id,batch_id)
  where email is not null and active;
with scope as (
  select u.id uid,c.id cid,b.id bid from public.tim_universities131 u
  join public.tim_colleges72 c on c.university_id131=u.id
  join public.tim_batches72 b on b.college_id=c.id
  where u.name='جامعة 21 سبتمبر' and c.name='كلية الطب البشري' and b.name='الدفعة 11')
insert into public.tim_memberships131(email,reg_id,role,university_id,college_id,batch_id,theory_group,practical_group)
select lower(g.email),nullif(g.linked_student_id,''),
  case g.role when 'Doctor' then 'doctor' when 'Admin' then 'admin'
              when 'Representative' then 'rep' else 'student' end,
  s.uid,s.cid,s.bid,null,null
from public.tim_google_users g cross join scope s
where coalesce(g.active,true) and g.role in ('Doctor','Admin','Representative','Student')
on conflict do nothing;
with scope as (
  select u.id uid,c.id cid,b.id bid from public.tim_universities131 u
  join public.tim_colleges72 c on c.university_id131=u.id
  join public.tim_batches72 b on b.college_id=c.id
  where u.name='جامعة 21 سبتمبر' and c.name='كلية الطب البشري' and b.name='الدفعة 11')
insert into public.tim_memberships131(reg_id,role,university_id,college_id,batch_id,theory_group,practical_group)
select st.reg_id,'student',s.uid,s.cid,s.bid,
  nullif(st.theo_group,''),nullif(st.prac_group,'')
from public.tim_students st cross join scope s
where coalesce(st.batch_id72,s.bid)=s.bid
on conflict(university_id,college_id,batch_id,reg_id)
  where role='student' and reg_id is not null and active do nothing;
create or replace function public.tim_bundle131_my_scope131(p_reg_id text,p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_u text;v_c text;v_b text;v_actor jsonb;v_email text;v_role text;begin
 if btrim(coalesce(p_reg_id,''))<>'' and public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then
  select u.name,c.name,b.name into v_u,v_c,v_b
  from public.tim_memberships131 m
  join public.tim_universities131 u on u.id=m.university_id
  join public.tim_colleges72 c on c.id=m.college_id
  join public.tim_batches72 b on b.id=m.batch_id
  where m.active and m.role='student' and m.reg_id=btrim(p_reg_id) limit 1;
  if v_u is null then return jsonb_build_object('ok',false,'error','scope_unassigned');end if;
  return jsonb_build_object('ok',true,'role','student','university',v_u,'college',v_c,'batch',v_b);
 end if;
 v_actor:=public.tim_fix23_actor23(p_code);
 if v_actor is null then return jsonb_build_object('ok',false,'error','auth_required');end if;
 if coalesce(v_actor->>'kind','')='super' then
  return jsonb_build_object('ok',true,'role','super','university','كل الجامعات','college','','batch','');end if;
 v_email:=lower(nullif(v_actor->>'email',''));
 v_role:=case coalesce(v_actor->>'kind','') when 'rep' then 'rep'
   when 'admin' then 'admin' else 'doctor' end;
 if v_email is null then return jsonb_build_object('ok',false,'error','scope_unassigned','role',v_role);end if;
 select u.name,c.name,b.name into v_u,v_c,v_b
 from public.tim_memberships131 m
 join public.tim_universities131 u on u.id=m.university_id
 join public.tim_colleges72 c on c.id=m.college_id
 join public.tim_batches72 b on b.id=m.batch_id
 where m.active and m.role=v_role and lower(m.email)=v_email limit 1;
 if v_u is null then return jsonb_build_object('ok',false,'error','scope_unassigned','role',v_role);end if;
 return jsonb_build_object('ok',true,'role',v_role,'university',v_u,'college',v_c,'batch',v_b);
end $$;
grant execute on function public.tim_bundle131_my_scope131(text,text) to anon,authenticated;
select 'my bogus' as check_name,public.tim_bundle131_my_scope131('00000000','bogus-dummy')->>'error' as result
union all select 'memberships',(select count(*)::text from public.tim_memberships131 where active)
union all select 'staff memberships',(select count(*)::text from public.tim_memberships131 where active and role in ('doctor','rep','admin'));
