-- SQL #56 Bundle 63 smart attendance: absence excuses.
-- Parent runs after #55. Idempotent/additive. NULL-gate rule.
create table if not exists public.tim_absence_excuses (
  id uuid primary key default gen_random_uuid(),
  reg_id text not null, subject text not null default '',
  session_date date not null, category text not null,
  reason text not null, status text not null default 'pending',
  decided_by text not null default '', decision_note text not null default '',
  created_at timestamptz not null default now(), decided_at timestamptz
);
alter table public.tim_absence_excuses enable row level security;
create index if not exists tim_excuses_reg_idx on public.tim_absence_excuses(reg_id, created_at desc);
create index if not exists tim_excuses_status_idx on public.tim_absence_excuses(status, created_at desc);

create or replace function public.tim_bundle63_excuse_submit63(
  p_reg_id text, p_code text, p_subject text, p_date date, p_category text, p_reason text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if btrim(coalesce(p_reg_id,'')) = '' or not public.tim_fix12_student_proof(btrim(p_reg_id), p_code) then
    return jsonb_build_object('ok',false,'error','auth_required'); end if;
  if coalesce(p_category,'') not in ('مرض','ظرف عائلي','مواصلات','اختبار آخر','أخرى') then
    return jsonb_build_object('ok',false,'error','bad_category'); end if;
  if p_date is null or p_date > (now() at time zone 'Asia/Aden')::date
     or p_date < (now() at time zone 'Asia/Aden')::date - 60 then
    return jsonb_build_object('ok',false,'error','bad_date'); end if;
  if length(btrim(coalesce(p_reason,''))) < 3 or length(btrim(p_reason)) > 500 then
    return jsonb_build_object('ok',false,'error','bad_reason'); end if;
  select id into v_id from public.tim_absence_excuses
   where reg_id=btrim(p_reg_id) and session_date=p_date
     and subject=btrim(coalesce(p_subject,'')) and status='pending' limit 1;
  if v_id is not null then
    return jsonb_build_object('ok',true,'id',v_id,'duplicate',true); end if;
  insert into public.tim_absence_excuses(reg_id,subject,session_date,category,reason)
  values (btrim(p_reg_id), left(btrim(coalesce(p_subject,'')),120), p_date, p_category, btrim(p_reason))
  returning id into v_id;
  return jsonb_build_object('ok',true,'id',v_id,'duplicate',false,
    'verified', exists(select 1 from public.tim_absence_excuses where id=v_id and status='pending'));
end; $$;
grant execute on function public.tim_bundle63_excuse_submit63(text,text,text,date,text,text) to anon, authenticated;

create or replace function public.tim_bundle63_excuse_my63(p_reg_id text, p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if btrim(coalesce(p_reg_id,'')) = '' or not public.tim_fix12_student_proof(btrim(p_reg_id), p_code) then
    return jsonb_build_object('ok',false,'error','auth_required'); end if;
  return jsonb_build_object('ok',true,'items',coalesce((
    select jsonb_agg(jsonb_build_object('id',e.id,'subject',e.subject,'session_date',e.session_date,
      'category',e.category,'reason',e.reason,'status',e.status,'decision_note',e.decision_note,
      'created_at',e.created_at,'decided_at',e.decided_at) order by e.created_at desc)
    from (select * from public.tim_absence_excuses where reg_id=btrim(p_reg_id)
          order by created_at desc limit 50) e),'[]'::jsonb));
end; $$;
grant execute on function public.tim_bundle63_excuse_my63(text,text) to anon, authenticated;

-- Staff: SA/Admin all; Rep own gender only (scope from actor/JWT);
-- scopeless/student/doctor/bogus refused.
create or replace function public.tim_bundle63_excuse_staff63(p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_kind text := coalesce(v_actor->>'kind','');
  v_scope text := coalesce(v_actor->>'scope','');
begin
  if v_kind not in ('admin','super','rep') then
    return jsonb_build_object('ok',false,'error','forbidden'); end if;
  if v_kind='rep' and v_scope not in ('boys','girls') then
    return jsonb_build_object('ok',false,'error','rep_scope_required'); end if;
  return jsonb_build_object('ok',true,'items',coalesce((
    select jsonb_agg(jsonb_build_object('id',e.id,'reg_id',e.reg_id,
      'name',coalesce(st.name,''),'subject',e.subject,'session_date',e.session_date,
      'category',e.category,'reason',e.reason,'status',e.status,
      'created_at',e.created_at) order by (e.status='pending') desc, e.created_at desc)
    from (select * from public.tim_absence_excuses
          order by (status='pending') desc, created_at desc limit 200) e
    left join public.tim_students st on st.reg_id=e.reg_id
    where v_kind in ('admin','super')
       or public.tim_fix23_student_gender_scope(e.reg_id) = v_scope),'[]'::jsonb));
end; $$;
grant execute on function public.tim_bundle63_excuse_staff63(text) to anon, authenticated;

create or replace function public.tim_bundle63_excuse_decide63(
  p_code text, p_id uuid, p_decision text, p_note text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_kind text := coalesce(v_actor->>'kind','');
  v_scope text := coalesce(v_actor->>'scope','');
  v_reg text; v_n int;
begin
  if v_kind not in ('admin','super','rep') then
    return jsonb_build_object('ok',false,'error','forbidden'); end if;
  if coalesce(p_decision,'') not in ('approved','rejected') or p_id is null then
    return jsonb_build_object('ok',false,'error','bad_decision'); end if;
  if v_kind='rep' and v_scope not in ('boys','girls') then
    return jsonb_build_object('ok',false,'error','rep_scope_required'); end if;
  select reg_id into v_reg from public.tim_absence_excuses where id=p_id;
  if v_reg is null then return jsonb_build_object('ok',false,'error','not_found'); end if;
  if v_kind='rep' and coalesce(public.tim_fix23_student_gender_scope(v_reg),'') is distinct from v_scope then
    return jsonb_build_object('ok',false,'error','rep_scope_mismatch'); end if;
  update public.tim_absence_excuses
     set status=p_decision, decided_at=now(),
         decided_by=left(coalesce(v_actor->>'name',v_kind),120),
         decision_note=left(btrim(coalesce(p_note,'')),300)
   where id=p_id and status='pending';
  get diagnostics v_n = row_count;
  if v_n=0 then return jsonb_build_object('ok',false,'error','already_decided'); end if;
  perform public.tim_fix23_audit23(v_actor,'EXCUSE_'||upper(p_decision),'excuse '||p_id::text);
  return jsonb_build_object('ok',true,'status',p_decision,
    'verified', exists(select 1 from public.tim_absence_excuses where id=p_id and status=p_decision));
end; $$;
grant execute on function public.tim_bundle63_excuse_decide63(text,uuid,text,text) to anon, authenticated;

-- Verification bogus refusals
select 'submit bogus' as check_name, public.tim_bundle63_excuse_submit63('00000000','bogus-dummy','X',current_date,'مرض','سبب كاف') ->> 'error' as result
union all select 'submit null', public.tim_bundle63_excuse_submit63(null,null,null,null,null,null) ->> 'error'
union all select 'my bogus', public.tim_bundle63_excuse_my63('00000000','bogus-dummy') ->> 'error'
union all select 'staff bogus', public.tim_bundle63_excuse_staff63('bogus-dummy') ->> 'error'
union all select 'staff null', public.tim_bundle63_excuse_staff63(null) ->> 'error'
union all select 'decide bogus', public.tim_bundle63_excuse_decide63('bogus-dummy','00000000-0000-0000-0000-000000000000','approved','') ->> 'error'
union all select 'decide null', public.tim_bundle63_excuse_decide63(null,null,null,null) ->> 'error'
union all select 'table present', (select count(*)::text from information_schema.tables where table_schema='public' and table_name='tim_absence_excuses');
