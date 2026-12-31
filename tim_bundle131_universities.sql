-- SQL #131 Bundle131 multi-university phase 1 (additive, reversible).
-- University > College > Batch > Term/Level > Group(theory/practical)
-- + memberships. Batch 11 = first university (جامعة 21 سبتمبر >
-- كلية الطب البشري > الدفعة 11) seeded/linked, no student reg/code/
-- session touched. Adding university/college/batch: Super Admin ONLY
-- (student/rep/doctor/admin forbidden server-side, fail-closed).
-- Content isolation already keyed by batch_id73 (SQL #65/#70/#72);
-- this layer scopes batches under universities so a batch in another
-- university can never share schedule/announcements/lectures.
create table if not exists public.tim_universities131(
  id uuid primary key default gen_random_uuid(),
  name text not null unique, name_en text,
  active boolean not null default true,
  created_at timestamptz not null default now());
alter table public.tim_universities131 enable row level security;
alter table public.tim_colleges72
  add column if not exists university_id131 uuid
  references public.tim_universities131(id) on delete restrict;
create index if not exists tim_colleges_uni131_idx
  on public.tim_colleges72(university_id131);
create table if not exists public.tim_terms131(
  id uuid primary key default gen_random_uuid(),
  batch_id uuid not null references public.tim_batches72(id) on delete restrict,
  name text not null, is_current boolean not null default false,
  created_at timestamptz not null default now(),
  unique(batch_id,name));
alter table public.tim_terms131 enable row level security;
create unique index if not exists tim_terms131_one_current
  on public.tim_terms131(batch_id) where is_current;
create table if not exists public.tim_groups131(
  id uuid primary key default gen_random_uuid(),
  batch_id uuid not null references public.tim_batches72(id) on delete restrict,
  kind text not null check(kind in ('theory','practical')),
  name text not null, gender_scope text check(gender_scope in ('boys','girls','mixed')),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  unique(batch_id,kind,name));
alter table public.tim_groups131 enable row level security;
create table if not exists public.tim_memberships131(
  id uuid primary key default gen_random_uuid(),
  reg_id text, email text,
  role text not null check(role in ('student','doctor','rep','admin')),
  university_id uuid references public.tim_universities131(id) on delete restrict,
  college_id uuid references public.tim_colleges72(id) on delete restrict,
  batch_id uuid references public.tim_batches72(id) on delete restrict,
  theory_group text, practical_group text,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  check(reg_id is not null or email is not null),
  check(university_id is not null and college_id is not null and batch_id is not null));
alter table public.tim_memberships131 enable row level security;
create unique index if not exists tim_memberships131_student_scope
  on public.tim_memberships131(university_id,college_id,batch_id,reg_id)
  where role='student' and reg_id is not null and active;

-- Seed first university + link existing human-medicine college only.
-- Other colleges stay unassigned (null) until SA assigns them:
-- fail-closed, never guessed into a university.
insert into public.tim_universities131(name,name_en)
values('جامعة 21 سبتمبر','September 21 University') on conflict(name) do nothing;
update public.tim_colleges72 c set university_id131=u.id
from public.tim_universities131 u
where u.name='جامعة 21 سبتمبر' and c.name='كلية الطب البشري'
  and c.university_id131 is null;
-- Seed Batch 11 groups theory A/B + practical 1-19 (idempotent).
insert into public.tim_groups131(batch_id,kind,name,gender_scope)
select b.id,'theory','A','girls' from public.tim_batches72 b
join public.tim_colleges72 c on c.id=b.college_id
where c.name='كلية الطب البشري' and b.name='الدفعة 11'
on conflict(batch_id,kind,name) do nothing;
insert into public.tim_groups131(batch_id,kind,name,gender_scope)
select b.id,'theory','B','boys' from public.tim_batches72 b
join public.tim_colleges72 c on c.id=b.college_id
where c.name='كلية الطب البشري' and b.name='الدفعة 11'
on conflict(batch_id,kind,name) do nothing;
insert into public.tim_groups131(batch_id,kind,name,gender_scope)
select b.id,'practical',n::text,case when n between 1 and 9 then 'girls' else 'boys' end
from public.tim_batches72 b
join public.tim_colleges72 c on c.id=b.college_id,
generate_series(1,19) n
where c.name='كلية الطب البشري' and b.name='الدفعة 11'
on conflict(batch_id,kind,name) do nothing;

create or replace function public.tim131_is_super(p_code text)
returns boolean language plpgsql security definer set search_path=public as $$
declare v jsonb:=public.tim_fix23_actor23(p_code); begin
 return coalesce(v->>'kind','')='super'
   or coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'')='Super Admin';
end $$;
revoke execute on function public.tim131_is_super(text) from public,anon,authenticated;

-- Full tree for SA; everyone else forbidden (no enumeration leak).
create or replace function public.tim_bundle131_list131(p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if not public.tim131_is_super(p_code) then
   return jsonb_build_object('ok',false,'error','forbidden'); end if;
 return jsonb_build_object('ok',true,'universities',coalesce((
  select jsonb_agg(jsonb_build_object('id',u.id,'name',u.name,'name_en',u.name_en,'active',u.active,
   'colleges',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'active',c.active,
     'batches',coalesce((select jsonb_agg(jsonb_build_object('id',b.id,'name',b.name,'active',b.active,
       'terms',coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'name',t.name,'is_current',t.is_current) order by t.created_at)
         from public.tim_terms131 t where t.batch_id=b.id),'[]'::jsonb),
       'groups',coalesce((select jsonb_agg(jsonb_build_object('id',g.id,'kind',g.kind,'name',g.name,'gender_scope',g.gender_scope) order by g.kind,g.name)
         from public.tim_groups131 g where g.batch_id=b.id and g.active),'[]'::jsonb))
       order by b.created_at) from public.tim_batches72 b where b.college_id=c.id),'[]'::jsonb))
     order by c.created_at) from public.tim_colleges72 c where c.university_id131=u.id),'[]'::jsonb))
   order by u.created_at) from public.tim_universities131 u),'[]'::jsonb),
  'unassigned_colleges',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'name',c.name) order by c.created_at)
   from public.tim_colleges72 c where c.university_id131 is null),'[]'::jsonb));
end $$;
grant execute on function public.tim_bundle131_list131(text) to anon,authenticated;

create or replace function public.tim_bundle131_university_add131(p_code text,p_name text,p_name_en text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_id uuid; begin
 if not public.tim131_is_super(p_code) then
   return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if length(btrim(coalesce(p_name,'')))<3 or length(btrim(p_name))>120 then
   return jsonb_build_object('ok',false,'error','bad_name'); end if;
 insert into public.tim_universities131(name,name_en)
 values(btrim(p_name),nullif(btrim(coalesce(p_name_en,'')),''))
 on conflict(name) do update set active=true returning id into v_id;
 perform public.tim_fix23_audit23(public.tim_fix23_actor23(p_code),'UNIVERSITY_ADD131',btrim(p_name));
 return jsonb_build_object('ok',true,'id',v_id,
   'verified',exists(select 1 from public.tim_universities131 where id=v_id));
end $$;
grant execute on function public.tim_bundle131_university_add131(text,text,text) to anon,authenticated;

-- College inside a named university (SA only). College names stay
-- globally unique in tim_colleges72 (legacy constraint): a same-named
-- college in another university is rejected, never silently merged.
create or replace function public.tim_bundle131_college_add131(p_code text,p_university uuid,p_name text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_id uuid; v_uni uuid; begin
 if not public.tim131_is_super(p_code) then
   return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if length(btrim(coalesce(p_name,'')))<3 or length(btrim(p_name))>120
    or not exists(select 1 from public.tim_universities131 where id=p_university and active) then
   return jsonb_build_object('ok',false,'error','bad_college'); end if;
 select university_id131 into v_uni from public.tim_colleges72 where name=btrim(p_name);
 if found and v_uni is not null and v_uni is distinct from p_university then
   return jsonb_build_object('ok',false,'error','college_in_other_university'); end if;
 insert into public.tim_colleges72(name,university_id131) values(btrim(p_name),p_university)
 on conflict(name) do update set active=true,
   university_id131=coalesce(public.tim_colleges72.university_id131,excluded.university_id131)
 returning id into v_id;
 perform public.tim_fix23_audit23(public.tim_fix23_actor23(p_code),'COLLEGE_ADD131',btrim(p_name));
 return jsonb_build_object('ok',true,'id',v_id,
   'verified',exists(select 1 from public.tim_colleges72 where id=v_id and university_id131=p_university));
end $$;
grant execute on function public.tim_bundle131_college_add131(text,uuid,text) to anon,authenticated;

-- Provision a whole new university system in one SA action:
-- university + college + first batch + tenant settings (all modules).
create or replace function public.tim_bundle131_provision131(p_code text,p_university text,p_college text,p_batch text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_u uuid; v_c uuid; v_b uuid; v_r jsonb; begin
 if not public.tim131_is_super(p_code) then
   return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if length(btrim(coalesce(p_university,'')))<3 or length(btrim(coalesce(p_college,'')))<3
    or length(btrim(coalesce(p_batch,'')))<2 then
   return jsonb_build_object('ok',false,'error','bad_name'); end if;
 v_r:=public.tim_bundle131_university_add131(p_code,p_university,null);
 if not coalesce((v_r->>'ok')::boolean,false) then return v_r; end if;
 v_u:=(v_r->>'id')::uuid;
 v_r:=public.tim_bundle131_college_add131(p_code,v_u,p_college);
 if not coalesce((v_r->>'ok')::boolean,false) then return v_r; end if;
 v_c:=(v_r->>'id')::uuid;
 insert into public.tim_batches72(college_id,name) values(v_c,btrim(p_batch))
 on conflict(college_id,name) do update set active=true returning id into v_b;
 insert into public.tim_tenant_settings73(batch_id,settings) values(v_b,
  '{"announcements":true,"schedule":true,"lectures":true,"quizzes":true,"results":true,"attendance":true,"excuses":true,"messages":true,"maintenance":false,"banner":""}'::jsonb)
 on conflict(batch_id) do nothing;
 perform public.tim_fix23_audit23(public.tim_fix23_actor23(p_code),'UNIVERSITY_PROVISION131',
   btrim(p_university)||' / '||btrim(p_college)||' / '||btrim(p_batch));
 return jsonb_build_object('ok',true,'university_id',v_u,'college_id',v_c,'batch_id',v_b,
  'verified',exists(select 1 from public.tim_batches72 b
    join public.tim_colleges72 c on c.id=b.college_id
    where b.id=v_b and c.university_id131=v_u));
end $$;
grant execute on function public.tim_bundle131_provision131(text,text,text,text) to anon,authenticated;

create or replace function public.tim_bundle131_term_add131(p_code text,p_batch uuid,p_name text,p_current boolean)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_id uuid; begin
 if not public.tim131_is_super(p_code) then
   return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if length(btrim(coalesce(p_name,'')))<2
    or not exists(select 1 from public.tim_batches72 where id=p_batch) then
   return jsonb_build_object('ok',false,'error','bad_term'); end if;
 if coalesce(p_current,false) then
   update public.tim_terms131 set is_current=false where batch_id=p_batch; end if;
 insert into public.tim_terms131(batch_id,name,is_current)
 values(p_batch,btrim(p_name),coalesce(p_current,false))
 on conflict(batch_id,name) do update set is_current=excluded.is_current
 returning id into v_id;
 return jsonb_build_object('ok',true,'id',v_id,
   'verified',exists(select 1 from public.tim_terms131 where id=v_id));
end $$;
grant execute on function public.tim_bundle131_term_add131(text,uuid,text,boolean) to anon,authenticated;

create or replace function public.tim_bundle131_group_add131(p_code text,p_batch uuid,p_kind text,p_name text,p_gender text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_id uuid; begin
 if not public.tim131_is_super(p_code) then
   return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if coalesce(p_kind,'') not in ('theory','practical')
    or length(btrim(coalesce(p_name,'')))<1 or length(btrim(p_name))>40
    or (p_gender is not null and p_gender not in ('boys','girls','mixed'))
    or not exists(select 1 from public.tim_batches72 where id=p_batch) then
   return jsonb_build_object('ok',false,'error','bad_group'); end if;
 insert into public.tim_groups131(batch_id,kind,name,gender_scope)
 values(p_batch,p_kind,btrim(p_name),p_gender)
 on conflict(batch_id,kind,name) do update set active=true returning id into v_id;
 return jsonb_build_object('ok',true,'id',v_id,
   'verified',exists(select 1 from public.tim_groups131 where id=v_id));
end $$;
grant execute on function public.tim_bundle131_group_add131(text,uuid,text,text,text) to anon,authenticated;

-- Assign a student to a batch (SA only): updates legacy tenant columns
-- + membership row with full scope chain validated. Chain mismatch
-- (batch's college has no university) = refused, fail-closed.
create or replace function public.tim_bundle131_assign131(p_code text,p_reg_id text,p_batch uuid,p_theory text,p_practical text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_u uuid; v_c uuid; v_n int; begin
 if not public.tim131_is_super(p_code) then
   return jsonb_build_object('ok',false,'error','forbidden'); end if;
 select c.university_id131,c.id into v_u,v_c
 from public.tim_batches72 b join public.tim_colleges72 c on c.id=b.college_id
 where b.id=p_batch;
 if v_c is null or v_u is null then
   return jsonb_build_object('ok',false,'error','batch_without_university'); end if;
 update public.tim_students set college_id72=v_c,batch_id72=p_batch
 where reg_id=btrim(coalesce(p_reg_id,''));
 get diagnostics v_n=row_count;
 if v_n=0 then return jsonb_build_object('ok',false,'error','student_not_found'); end if;
 insert into public.tim_memberships131(reg_id,role,university_id,college_id,batch_id,theory_group,practical_group)
 values(btrim(p_reg_id),'student',v_u,v_c,p_batch,
        nullif(btrim(coalesce(p_theory,'')),''),nullif(btrim(coalesce(p_practical,'')),''))
 on conflict(university_id,college_id,batch_id,reg_id)
   where role='student' and reg_id is not null and active
 do update set theory_group=excluded.theory_group,practical_group=excluded.practical_group;
 return jsonb_build_object('ok',true,
   'verified',exists(select 1 from public.tim_students
     where reg_id=btrim(p_reg_id) and batch_id72=p_batch));
end $$;
grant execute on function public.tim_bundle131_assign131(text,text,uuid,text,text) to anon,authenticated;

-- My scope: student by own proof, staff by code. Unassigned student
-- defaults to Batch 11 scope (legacy, no break); a student assigned
-- elsewhere sees only that university/college/batch.
create or replace function public.tim_bundle131_my_scope131(p_reg_id text,p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_u text; v_c text; v_b text; v_actor jsonb; begin
 if btrim(coalesce(p_reg_id,''))<>'' and public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then
   select u.name,c.name,b.name into v_u,v_c,v_b
   from public.tim_students s
   left join public.tim_batches72 b on b.id=s.batch_id72
   left join public.tim_colleges72 c on c.id=coalesce(s.college_id72,b.college_id)
   left join public.tim_universities131 u on u.id=c.university_id131
   where s.reg_id=btrim(p_reg_id);
   return jsonb_build_object('ok',true,'role','student',
     'university',coalesce(v_u,'جامعة 21 سبتمبر'),
     'college',coalesce(v_c,'كلية الطب البشري'),
     'batch',coalesce(v_b,'الدفعة 11'));
 end if;
 v_actor:=public.tim_fix23_actor23(p_code);
 if coalesce(v_actor->>'kind','') in ('super','admin','rep','doctor')
    or public.tim_validate_code(btrim(coalesce(p_code,''))) is not null then
   return jsonb_build_object('ok',true,'role',coalesce(v_actor->>'kind','staff'),
     'university',case when public.tim131_is_super(p_code) then 'كل الجامعات'
                       else 'جامعة 21 سبتمبر' end,
     'college','كلية الطب البشري','batch','الدفعة 11');
 end if;
 return jsonb_build_object('ok',false,'error','auth_required');
end $$;
grant execute on function public.tim_bundle131_my_scope131(text,text) to anon,authenticated;

select 'list bogus' as check_name, public.tim_bundle131_list131('bogus-dummy')->>'error' as result
union all select 'list null', public.tim_bundle131_list131(null)->>'error'
union all select 'uni bogus', public.tim_bundle131_university_add131('bogus-dummy','جامعة اختبار',null)->>'error'
union all select 'college bogus', public.tim_bundle131_college_add131('bogus-dummy','00000000-0000-0000-0000-000000000000','كلية اختبار')->>'error'
union all select 'provision bogus', public.tim_bundle131_provision131('bogus-dummy','جامعة اختبار','كلية اختبار','الدفعة 1')->>'error'
union all select 'assign bogus', public.tim_bundle131_assign131('bogus-dummy','27120034','00000000-0000-0000-0000-000000000000',null,null)->>'error'
union all select 'my bogus', public.tim_bundle131_my_scope131('00000000','bogus-dummy')->>'error'
union all select 'my null', public.tim_bundle131_my_scope131(null,null)->>'error'
union all select 'seed university', (select count(*)::text from public.tim_universities131 where name='جامعة 21 سبتمبر')
union all select 'seed groups', (select count(*)::text from public.tim_groups131);
