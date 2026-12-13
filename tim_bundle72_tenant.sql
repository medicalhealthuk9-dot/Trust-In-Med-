-- SQL #64 Bundle 72 multi-tenant: colleges + batches.
-- Parent runs after #63. Idempotent/additive, Batch 11 seeded default,
-- existing data untouched. NULL-gate rule.
create table if not exists public.tim_colleges72 (
  id uuid primary key default gen_random_uuid(),
  name text not null unique, active boolean not null default true,
  created_at timestamptz not null default now());
alter table public.tim_colleges72 enable row level security;
create table if not exists public.tim_batches72 (
  id uuid primary key default gen_random_uuid(),
  college_id uuid not null references public.tim_colleges72(id),
  name text not null, active boolean not null default true,
  created_at timestamptz not null default now(),
  unique(college_id,name));
alter table public.tim_batches72 enable row level security;
insert into public.tim_colleges72(name) values('كلية الطب البشري') on conflict do nothing;
insert into public.tim_batches72(college_id,name)
  select id,'الدفعة 11' from public.tim_colleges72 where name='كلية الطب البشري'
  on conflict do nothing;
-- Student tenant columns (nullable; null = Batch 11 default, no break)
alter table public.tim_students add column if not exists college_id72 uuid;
alter table public.tim_students add column if not exists batch_id72 uuid;

create or replace function public.tim_bundle72_list72()
returns jsonb language plpgsql security definer set search_path=public as $$ begin
  return jsonb_build_object('ok',true,'colleges',coalesce((select jsonb_agg(jsonb_build_object(
    'id',c.id,'name',c.name,'active',c.active,
    'batches',coalesce((select jsonb_agg(jsonb_build_object('id',b.id,'name',b.name,'active',b.active) order by b.created_at)
      from public.tim_batches72 b where b.college_id=c.id),'[]'::jsonb)) order by c.created_at)
    from public.tim_colleges72 c),'[]'::jsonb)); end; $$;
grant execute on function public.tim_bundle72_list72() to anon,authenticated;

create or replace function public.tim_bundle72_college_add72(p_code text,p_name text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_actor jsonb:=public.tim_fix23_actor23(p_code); v_id uuid; begin
  if coalesce(v_actor->>'kind','') is distinct from 'super'
     and coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'') is distinct from 'Super Admin' then
    return jsonb_build_object('ok',false,'error','forbidden'); end if;
  if length(btrim(coalesce(p_name,'')))<3 or length(btrim(p_name))>120 then
    return jsonb_build_object('ok',false,'error','bad_name'); end if;
  insert into public.tim_colleges72(name) values(btrim(p_name))
    on conflict(name) do update set active=true returning id into v_id;
  perform public.tim_fix23_audit23(v_actor,'COLLEGE_ADD72',btrim(p_name));
  return jsonb_build_object('ok',true,'id',v_id,'verified',exists(select 1 from public.tim_colleges72 where id=v_id)); end; $$;
grant execute on function public.tim_bundle72_college_add72(text,text) to anon,authenticated;

create or replace function public.tim_bundle72_batch_add72(p_code text,p_college uuid,p_name text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_actor jsonb:=public.tim_fix23_actor23(p_code); v_id uuid; begin
  if coalesce(v_actor->>'kind','') is distinct from 'super'
     and coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'') is distinct from 'Super Admin' then
    return jsonb_build_object('ok',false,'error','forbidden'); end if;
  if length(btrim(coalesce(p_name,'')))<2 or length(btrim(p_name))>80
     or not exists(select 1 from public.tim_colleges72 where id=p_college) then
    return jsonb_build_object('ok',false,'error','bad_batch'); end if;
  insert into public.tim_batches72(college_id,name) values(p_college,btrim(p_name))
    on conflict(college_id,name) do update set active=true returning id into v_id;
  perform public.tim_fix23_audit23(v_actor,'BATCH_ADD72',btrim(p_name));
  return jsonb_build_object('ok',true,'id',v_id,'verified',exists(select 1 from public.tim_batches72 where id=v_id)); end; $$;
grant execute on function public.tim_bundle72_batch_add72(text,uuid,text) to anon,authenticated;

create or replace function public.tim_bundle72_assign72(p_code text,p_reg_id text,p_batch uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_actor jsonb:=public.tim_fix23_actor23(p_code); v_college uuid; v_n int; begin
  if coalesce(v_actor->>'kind','') is distinct from 'super'
     and coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'') is distinct from 'Super Admin' then
    return jsonb_build_object('ok',false,'error','forbidden'); end if;
  select college_id into v_college from public.tim_batches72 where id=p_batch;
  if v_college is null then return jsonb_build_object('ok',false,'error','bad_batch'); end if;
  update public.tim_students set college_id72=v_college,batch_id72=p_batch where reg_id=btrim(coalesce(p_reg_id,''));
  get diagnostics v_n=row_count;
  if v_n=0 then return jsonb_build_object('ok',false,'error','student_not_found'); end if;
  return jsonb_build_object('ok',true,'verified',exists(select 1 from public.tim_students where reg_id=btrim(p_reg_id) and batch_id72=p_batch)); end; $$;
grant execute on function public.tim_bundle72_assign72(text,text,uuid) to anon,authenticated;

create or replace function public.tim_bundle72_my_tenant72(p_reg_id text,p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_college text; v_batch text; begin
  if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then
    return jsonb_build_object('ok',false,'error','auth_required'); end if;
  select c.name,b.name into v_college,v_batch from public.tim_students s
    left join public.tim_colleges72 c on c.id=s.college_id72
    left join public.tim_batches72 b on b.id=s.batch_id72
    where s.reg_id=btrim(p_reg_id);
  return jsonb_build_object('ok',true,
    'college',coalesce(v_college,'كلية الطب البشري'),
    'batch',coalesce(v_batch,'الدفعة 11')); end; $$;
grant execute on function public.tim_bundle72_my_tenant72(text,text) to anon,authenticated;

select 'college bogus' as check_name, public.tim_bundle72_college_add72('bogus-dummy','كلية اختبار') ->> 'error' as result
union all select 'college null', public.tim_bundle72_college_add72(null,null) ->> 'error'
union all select 'batch bogus', public.tim_bundle72_batch_add72('bogus-dummy','00000000-0000-0000-0000-000000000000','دفعة') ->> 'error'
union all select 'assign bogus', public.tim_bundle72_assign72('bogus-dummy','27120034','00000000-0000-0000-0000-000000000000') ->> 'error'
union all select 'my bogus', public.tim_bundle72_my_tenant72('00000000','bogus-dummy') ->> 'error'
union all select 'my null', public.tim_bundle72_my_tenant72(null,null) ->> 'error'
union all select 'list ok', public.tim_bundle72_list72() ->> 'ok'
union all select 'seed batch11', (select count(*)::text from public.tim_batches72 where name='الدفعة 11');
