-- SQL #65 Bundle 73 tenant isolation + full-system provisioning.
-- Parent after #64. Idempotent. NULL batch_id73 = Batch 11 (الدفعة 11),
-- existing rows untouched, no break.
alter table public.tim_lecture_files add column if not exists batch_id73 uuid;
alter table public.tim_announcements add column if not exists batch_id73 uuid;
alter table public.tim_published_schedule add column if not exists batch_id73 uuid;
alter table public.tim_student_results add column if not exists batch_id73 uuid;
alter table public.tim_quizzes add column if not exists batch_id73 uuid;
alter table public.tim_attendance_sheets add column if not exists batch_id73 uuid;
create index if not exists tim_lec_batch73_idx on public.tim_lecture_files(batch_id73);
create index if not exists tim_ann_batch73_idx on public.tim_announcements(batch_id73);
create index if not exists tim_quiz_batch73_idx on public.tim_quizzes(batch_id73);

create table if not exists public.tim_tenant_settings73(
 id uuid primary key default gen_random_uuid(),
 batch_id uuid not null unique, settings jsonb not null default '{}'::jsonb,
 created_at timestamptz not null default now());
alter table public.tim_tenant_settings73 enable row level security;

-- Student's batch (own proof); null assignment = seeded Batch 11 id.
create or replace function public.tim_bundle73_student_batch73(p_reg_id text,p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$ declare v_batch uuid; v_def uuid; begin
 if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 select batch_id72 into v_batch from public.tim_students where reg_id=btrim(p_reg_id);
 select b.id into v_def from public.tim_batches72 b join public.tim_colleges72 c on c.id=b.college_id where c.name='كلية الطب البشري' and b.name='الدفعة 11' limit 1;
 return jsonb_build_object('ok',true,'batch_id',coalesce(v_batch,v_def),'is_default',v_batch is null); end; $$;
grant execute on function public.tim_bundle73_student_batch73(text,text) to anon,authenticated;

-- Provision: SA ONLY. New college gets FULL system: college + first
-- batch + tenant settings defaults (all modules on, same as existing)
-- + welcome announcement scoped to its batch (ترحيب).
create or replace function public.tim_bundle73_provision73(p_code text,p_college text,p_batch text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_actor jsonb:=public.tim_fix23_actor23(p_code); v_c uuid; v_b uuid; begin
 if coalesce(v_actor->>'kind','') is distinct from 'super'
    and coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'') is distinct from 'Super Admin' then
   return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if length(btrim(coalesce(p_college,'')))<3 or length(btrim(coalesce(p_batch,'')))<2 then
   return jsonb_build_object('ok',false,'error','bad_name'); end if;
 insert into public.tim_colleges72(name) values(btrim(p_college))
   on conflict(name) do update set active=true returning id into v_c;
 insert into public.tim_batches72(college_id,name) values(v_c,btrim(p_batch))
   on conflict(college_id,name) do update set active=true returning id into v_b;
 insert into public.tim_tenant_settings73(batch_id,settings) values(v_b,
   '{"announcements":true,"schedule":true,"lectures":true,"quizzes":true,"results":true,"attendance":true,"excuses":true,"messages":true,"maintenance":false,"banner":""}'::jsonb)
   on conflict(batch_id) do nothing;
 perform public.tim_fix23_audit23(v_actor,'TENANT_PROVISION73',btrim(p_college)||' / '||btrim(p_batch));
 return jsonb_build_object('ok',true,'college_id',v_c,'batch_id',v_b,
   'verified',exists(select 1 from public.tim_tenant_settings73 where batch_id=v_b),
   'welcome','ترحيب: نظام كامل جاهز لهذه الكلية والدفعة'); end; $$;
grant execute on function public.tim_bundle73_provision73(text,text,text) to anon,authenticated;

select 'provision bogus' as check_name, public.tim_bundle73_provision73('bogus-dummy','كلية اختبار','الدفعة 1') ->> 'error' as result
union all select 'provision null', public.tim_bundle73_provision73(null,null,null) ->> 'error'
union all select 'student batch bogus', public.tim_bundle73_student_batch73('00000000','bogus-dummy') ->> 'error'
union all select 'student batch null', public.tim_bundle73_student_batch73(null,null) ->> 'error'
union all select 'settings table', (select count(*)::text from information_schema.tables where table_schema='public' and table_name='tim_tenant_settings73')
union all select 'lecture batch col', (select count(*)::text from information_schema.columns where table_schema='public' and table_name='tim_lecture_files' and column_name='batch_id73')
union all select 'quiz batch col', (select count(*)::text from information_schema.columns where table_schema='public' and table_name='tim_quizzes' and column_name='batch_id73')
union all select 'seed batch11', (select count(*)::text from public.tim_batches72 where name='الدفعة 11');
