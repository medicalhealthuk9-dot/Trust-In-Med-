-- SQL #68 Bundle 76 roadmap batch2. Parent after #67. Text-only, storage-light.
create table if not exists public.tim_refs76(id uuid primary key default gen_random_uuid(),subject text not null default '',kind text not null default 'مرجع',title text not null,url text not null,created_by text not null default '',created_at timestamptz not null default now());
alter table public.tim_refs76 enable row level security;
create table if not exists public.tim_ratings76(id uuid primary key default gen_random_uuid(),reg_id text not null,lecture text not null,stars int not null check(stars between 1 and 5),created_at timestamptz not null default now(),unique(reg_id,lecture));
alter table public.tim_ratings76 enable row level security;
create table if not exists public.tim_qr76(id uuid primary key default gen_random_uuid(),code text not null unique,subject text not null default '',expires_at timestamptz not null,created_at timestamptz not null default now());
alter table public.tim_qr76 enable row level security;
create table if not exists public.tim_qr_scans76(id uuid primary key default gen_random_uuid(),qr_id uuid not null references public.tim_qr76(id),reg_id text not null,created_at timestamptz not null default now(),unique(qr_id,reg_id));
alter table public.tim_qr_scans76 enable row level security;
create table if not exists public.tim_events76(id uuid primary key default gen_random_uuid(),kind text not null,title text not null,event_date date not null,note text not null default '',created_at timestamptz not null default now());
alter table public.tim_events76 enable row level security;
create table if not exists public.tim_shared76(id uuid primary key default gen_random_uuid(),reg_id text not null,subject text not null default '',question text not null,answer text not null default '',approved boolean not null default false,created_at timestamptz not null default now());
alter table public.tim_shared76 enable row level security;
create table if not exists public.tim_essays76(id uuid primary key default gen_random_uuid(),reg_id text not null,subject text not null default '',prompt text not null,body text not null,score int,rubric text not null default '',created_at timestamptz not null default now());
alter table public.tim_essays76 enable row level security;
create table if not exists public.tim_honor76(id uuid primary key default gen_random_uuid(),reg_id text not null,name text not null default '',reason text not null default '',approved boolean not null default false,created_at timestamptz not null default now());
alter table public.tim_honor76 enable row level security;
create table if not exists public.tim_support76(id uuid primary key default gen_random_uuid(),reg_id text not null,message text not null,reply text not null default '',status text not null default 'open',created_at timestamptz not null default now());
alter table public.tim_support76 enable row level security;
create table if not exists public.tim_settings76(id int primary key check(id=1),data jsonb not null default '{}'::jsonb,updated_at timestamptz not null default now());
alter table public.tim_settings76 enable row level security;

create or replace function public.tim76_staff(p_code text,p_kinds text[]) returns boolean language plpgsql security definer set search_path=public as $$ declare v jsonb:=public.tim_fix23_actor23(p_code); begin return coalesce(v->>'kind','')=any(p_kinds) or (p_kinds @> array['super'] and coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'')='Super Admin'); end; $$;
revoke execute on function public.tim76_staff(text,text[]) from public,anon,authenticated;
create or replace function public.tim76_student(p_reg text,p_code text) returns boolean language sql security definer set search_path=public as $$ select btrim(coalesce(p_reg,''))<>'' and public.tim_fix12_student_proof(btrim(p_reg),p_code) $$;
revoke execute on function public.tim76_student(text,text) from public,anon,authenticated;

create or replace function public.tim_bundle76_ref_add76(p_code text,p_subject text,p_kind text,p_title text,p_url text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_id uuid; begin
 if not public.tim76_staff(p_code,array['super','admin','rep','doctor']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if coalesce(p_url,'') !~ '^https?://' or length(btrim(coalesce(p_title,'')))<2 then return jsonb_build_object('ok',false,'error','bad_link'); end if;
 insert into public.tim_refs76(subject,kind,title,url) values(left(btrim(coalesce(p_subject,'')),80),left(btrim(coalesce(p_kind,'مرجع')),30),left(btrim(p_title),200),left(btrim(p_url),1000)) returning id into v_id;
 return jsonb_build_object('ok',true,'id',v_id,'verified',exists(select 1 from public.tim_refs76 where id=v_id)); end; $$;
grant execute on function public.tim_bundle76_ref_add76(text,text,text,text,text) to anon,authenticated;
create or replace function public.tim_bundle76_ref_list76(p_reg_id text,p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if not public.tim76_student(p_reg_id,p_code) and not public.tim76_staff(p_code,array['super','admin','rep','doctor']) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object('subject',subject,'kind',kind,'title',title,'url',url) order by subject,created_at desc) from (select * from public.tim_refs76 order by created_at desc limit 300) r),'[]'::jsonb)); end; $$;
grant execute on function public.tim_bundle76_ref_list76(text,text) to anon,authenticated;

create or replace function public.tim_bundle76_rate76(p_reg_id text,p_code text,p_lecture text,p_stars int) returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if not public.tim76_student(p_reg_id,p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 if coalesce(p_stars,0) not between 1 and 5 or length(btrim(coalesce(p_lecture,'')))<2 then return jsonb_build_object('ok',false,'error','bad_rating'); end if;
 insert into public.tim_ratings76(reg_id,lecture,stars) values(btrim(p_reg_id),left(btrim(p_lecture),200),p_stars) on conflict(reg_id,lecture) do update set stars=excluded.stars;
 return jsonb_build_object('ok',true,'avg',(select round(avg(stars),2) from public.tim_ratings76 where lecture=left(btrim(p_lecture),200)),'n',(select count(*) from public.tim_ratings76 where lecture=left(btrim(p_lecture),200))); end; $$;
grant execute on function public.tim_bundle76_rate76(text,text,text,int) to anon,authenticated;

create or replace function public.tim_bundle76_qr_create76(p_code text,p_subject text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_code text:=upper(substr(md5(random()::text||clock_timestamp()::text),1,8)); begin
 if not public.tim76_staff(p_code,array['super','admin','rep','doctor']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 insert into public.tim_qr76(code,subject,expires_at) values(v_code,left(btrim(coalesce(p_subject,'')),80),now()+interval '15 minutes');
 return jsonb_build_object('ok',true,'code',v_code,'expires_minutes',15); end; $$;
grant execute on function public.tim_bundle76_qr_create76(text,text) to anon,authenticated;
create or replace function public.tim_bundle76_qr_scan76(p_reg_id text,p_code text,p_qr text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_id uuid; begin
 if not public.tim76_student(p_reg_id,p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 select id into v_id from public.tim_qr76 where code=upper(btrim(coalesce(p_qr,''))) and expires_at>now();
 if v_id is null then return jsonb_build_object('ok',false,'error','qr_expired_or_wrong'); end if;
 insert into public.tim_qr_scans76(qr_id,reg_id) values(v_id,btrim(p_reg_id)) on conflict do nothing;
 return jsonb_build_object('ok',true,'verified',exists(select 1 from public.tim_qr_scans76 where qr_id=v_id and reg_id=btrim(p_reg_id))); end; $$;
grant execute on function public.tim_bundle76_qr_scan76(text,text,text) to anon,authenticated;

create or replace function public.tim_bundle76_monthly76(p_reg_id text,p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if not public.tim76_student(p_reg_id,p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 return jsonb_build_object('ok',true,'month',to_char(now() at time zone 'Asia/Aden','YYYY-MM'),
  'results',(select count(*) from public.tim_student_results where reg_id=btrim(p_reg_id) and uploaded_at>=date_trunc('month',now())),
  'excuses',(select count(*) from public.tim_absence_excuses where reg_id=btrim(p_reg_id) and created_at>=date_trunc('month',now())),
  'quizzes',(select count(*) from public.tim_quiz_attempts where reg_id=btrim(p_reg_id) and created_at>=date_trunc('month',now())),
  'qr',(select count(*) from public.tim_qr_scans76 where reg_id=btrim(p_reg_id) and created_at>=date_trunc('month',now()))); end; $$;
grant execute on function public.tim_bundle76_monthly76(text,text) to anon,authenticated;

create or replace function public.tim_bundle76_event_add76(p_code text,p_kind text,p_title text,p_date date,p_note text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_id uuid; begin
 if not public.tim76_staff(p_code,array['super','admin','rep']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if coalesce(p_kind,'') not in ('holiday','compensation') or p_date is null or length(btrim(coalesce(p_title,'')))<2 then return jsonb_build_object('ok',false,'error','bad_event'); end if;
 insert into public.tim_events76(kind,title,event_date,note) values(p_kind,left(btrim(p_title),200),p_date,left(btrim(coalesce(p_note,'')),300)) returning id into v_id;
 return jsonb_build_object('ok',true,'id',v_id); end; $$;
grant execute on function public.tim_bundle76_event_add76(text,text,text,date,text) to anon,authenticated;
create or replace function public.tim_bundle76_event_list76(p_reg_id text,p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if not public.tim76_student(p_reg_id,p_code) and not public.tim76_staff(p_code,array['super','admin','rep','doctor']) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object('kind',kind,'title',title,'date',event_date,'note',note) order by event_date) from (select * from public.tim_events76 where event_date>=current_date-30 order by event_date limit 100) e),'[]'::jsonb)); end; $$;
grant execute on function public.tim_bundle76_event_list76(text,text) to anon,authenticated;

create or replace function public.tim_bundle76_shared_submit76(p_reg_id text,p_code text,p_subject text,p_q text,p_a text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_id uuid; begin
 if not public.tim76_student(p_reg_id,p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 if length(btrim(coalesce(p_q,'')))<5 then return jsonb_build_object('ok',false,'error','bad_question'); end if;
 insert into public.tim_shared76(reg_id,subject,question,answer) values(btrim(p_reg_id),left(btrim(coalesce(p_subject,'')),80),left(btrim(p_q),600),left(btrim(coalesce(p_a,'')),600)) returning id into v_id;
 return jsonb_build_object('ok',true,'id',v_id,'approved',false); end; $$;
grant execute on function public.tim_bundle76_shared_submit76(text,text,text,text,text) to anon,authenticated;
create or replace function public.tim_bundle76_shared_list76(p_reg_id text,p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_staff boolean:=public.tim76_staff(p_code,array['super','admin','rep','doctor']); begin
 if not public.tim76_student(p_reg_id,p_code) and not v_staff then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object('id',id,'subject',subject,'question',question,'answer',answer,'approved',approved) order by created_at desc) from (select * from public.tim_shared76 where approved or v_staff order by created_at desc limit 100) s),'[]'::jsonb)); end; $$;
grant execute on function public.tim_bundle76_shared_list76(text,text) to anon,authenticated;
create or replace function public.tim_bundle76_shared_approve76(p_code text,p_id uuid) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_n int; begin
 if not public.tim76_staff(p_code,array['super','admin','rep','doctor']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 update public.tim_shared76 set approved=true where id=p_id; get diagnostics v_n=row_count;
 return jsonb_build_object('ok',v_n>0); end; $$;
grant execute on function public.tim_bundle76_shared_approve76(text,uuid) to anon,authenticated;

create or replace function public.tim_bundle76_errors76(p_reg_id text,p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if not public.tim76_student(p_reg_id,p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 return jsonb_build_object('ok',true,'attempts',(select count(*) from public.tim_quiz_attempts where reg_id=btrim(p_reg_id) and official),
  'avg_pct',(select round(avg(case when total>0 then score::numeric/total*100 end),1) from public.tim_quiz_attempts where reg_id=btrim(p_reg_id) and official),
  'weak',coalesce((select jsonb_agg(jsonb_build_object('subject',subject,'pct',pct) order by pct) from (select q.subject,round(avg(case when a.total>0 then a.score::numeric/a.total*100 end),1) pct from public.tim_quiz_attempts a join public.tim_quizzes q on q.id=a.quiz_id where a.reg_id=btrim(p_reg_id) and a.official group by q.subject) w),'[]'::jsonb)); end; $$;
grant execute on function public.tim_bundle76_errors76(text,text) to anon,authenticated;

create or replace function public.tim_bundle76_essay_submit76(p_reg_id text,p_code text,p_subject text,p_prompt text,p_body text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_id uuid; begin
 if not public.tim76_student(p_reg_id,p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 if length(btrim(coalesce(p_body,'')))<20 or length(p_body)>5000 then return jsonb_build_object('ok',false,'error','bad_essay'); end if;
 insert into public.tim_essays76(reg_id,subject,prompt,body) values(btrim(p_reg_id),left(btrim(coalesce(p_subject,'')),80),left(btrim(coalesce(p_prompt,'')),500),btrim(p_body)) returning id into v_id;
 return jsonb_build_object('ok',true,'id',v_id); end; $$;
grant execute on function public.tim_bundle76_essay_submit76(text,text,text,text,text) to anon,authenticated;
create or replace function public.tim_bundle76_essay_mark76(p_code text,p_id uuid,p_score int,p_rubric text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_n int; begin
 if not public.tim76_staff(p_code,array['super','admin','doctor']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 update public.tim_essays76 set score=least(greatest(coalesce(p_score,0),0),100),rubric=left(btrim(coalesce(p_rubric,'')),1000) where id=p_id; get diagnostics v_n=row_count;
 return jsonb_build_object('ok',v_n>0); end; $$;
grant execute on function public.tim_bundle76_essay_mark76(text,uuid,int,text) to anon,authenticated;

create or replace function public.tim_bundle76_honor76(p_code text,p_reg_id text,p_reason text,p_approve boolean) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_id uuid; begin
 if coalesce(p_approve,false) and not public.tim76_staff(p_code,array['super','admin']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if not coalesce(p_approve,false) and not public.tim76_staff(p_code,array['super','admin','rep']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 insert into public.tim_honor76(reg_id,name,reason,approved) select btrim(p_reg_id),coalesce((select name from public.tim_students where reg_id=btrim(p_reg_id)),''),left(btrim(coalesce(p_reason,'')),300),coalesce(p_approve,false) returning id into v_id;
 return jsonb_build_object('ok',true,'id',v_id,'approved',coalesce(p_approve,false)); end; $$;
grant execute on function public.tim_bundle76_honor76(text,text,text,boolean) to anon,authenticated;
create or replace function public.tim_bundle76_honor_list76(p_reg_id text,p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if not public.tim76_student(p_reg_id,p_code) and not public.tim76_staff(p_code,array['super','admin','rep','doctor']) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object('name',name,'reason',reason) order by created_at desc) from (select * from public.tim_honor76 where approved order by created_at desc limit 50) h),'[]'::jsonb)); end; $$;
grant execute on function public.tim_bundle76_honor_list76(text,text) to anon,authenticated;

create or replace function public.tim_bundle76_support76(p_reg_id text,p_code text,p_message text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_id uuid; begin
 if not public.tim76_student(p_reg_id,p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 if length(btrim(coalesce(p_message,'')))<5 then return jsonb_build_object('ok',false,'error','bad_message'); end if;
 insert into public.tim_support76(reg_id,message) values(btrim(p_reg_id),left(btrim(p_message),1000)) returning id into v_id;
 return jsonb_build_object('ok',true,'id',v_id); end; $$;
grant execute on function public.tim_bundle76_support76(text,text,text) to anon,authenticated;

create or replace function public.tim_bundle76_admin76(p_code text,p_action text,p_data jsonb) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_actor jsonb:=public.tim_fix23_actor23(p_code); v_n int:=0; r jsonb; begin
 if coalesce(p_action,'') in ('promote','term_close','dean_schedule') then
  if coalesce(v_actor->>'kind','') is distinct from 'super' and coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'') is distinct from 'Super Admin' then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 elsif not public.tim76_staff(p_code,array['super','admin']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if p_action='usage' then return jsonb_build_object('ok',true,'students',(select count(*) from public.tim_students),'refs',(select count(*) from public.tim_refs76),'support_open',(select count(*) from public.tim_support76 where status='open'),'essays',(select count(*) from public.tim_essays76),'qr_scans',(select count(*) from public.tim_qr_scans76));
 elsif p_action='audit' then return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object('action',action,'details',details,'actor',actor_name,'at',created_at) order by created_at desc) from (select * from public.tim_audit_log order by created_at desc limit 50) a),'[]'::jsonb));
 elsif p_action='archive' then return jsonb_build_object('ok',true,'batches',coalesce((select jsonb_agg(jsonb_build_object('college',c.name,'batch',b.name)) from public.tim_batches72 b join public.tim_colleges72 c on c.id=b.college_id),'[]'::jsonb));
 elsif p_action='import' then
  for r in select * from jsonb_array_elements(coalesce(p_data->'rows','[]'::jsonb)) loop
   if btrim(coalesce(r->>'reg_id',''))<>'' and btrim(coalesce(r->>'name',''))<>'' then
    insert into public.tim_students(reg_id,name,group_name,theo_group,prac_group,batch,gender,updated_at) values(btrim(r->>'reg_id'),btrim(r->>'name'),coalesce(r->>'group_name',''),coalesce(r->>'theo_group',''),coalesce(r->>'prac_group',''),coalesce(r->>'batch',''),coalesce(r->>'gender',''),now())
    on conflict(reg_id) do update set name=excluded.name,updated_at=now(); v_n:=v_n+1; end if; end loop;
  return jsonb_build_object('ok',true,'imported',v_n);
 elsif p_action='promote' then
  update public.tim_students set batch_id72=(p_data->>'to_batch')::uuid where batch_id72=(p_data->>'from_batch')::uuid; get diagnostics v_n=row_count;
  return jsonb_build_object('ok',true,'promoted',v_n);
 elsif p_action in ('term_close','dean_schedule') then
  insert into public.tim_settings76(id,data) values(1,jsonb_build_object(p_action,p_data)) on conflict(id) do update set data=public.tim_settings76.data||jsonb_build_object(p_action,p_data),updated_at=now();
  perform public.tim_fix23_audit23(v_actor,upper(p_action),coalesce(p_data::text,''));
  return jsonb_build_object('ok',true,'verified',exists(select 1 from public.tim_settings76 where id=1 and data ? p_action));
 end if;
 return jsonb_build_object('ok',false,'error','bad_action'); end; $$;
grant execute on function public.tim_bundle76_admin76(text,text,jsonb) to anon,authenticated;

select 'ref bogus' as check_name, public.tim_bundle76_ref_add76('bogus-dummy','X','مرجع','عنوان','https://example.com') ->> 'error' as result
union all select 'rate bogus', public.tim_bundle76_rate76('00000000','bogus-dummy','محاضرة',5) ->> 'error'
union all select 'qr create bogus', public.tim_bundle76_qr_create76('bogus-dummy','X') ->> 'error'
union all select 'qr scan null', public.tim_bundle76_qr_scan76(null,null,null) ->> 'error'
union all select 'monthly bogus', public.tim_bundle76_monthly76('00000000','bogus-dummy') ->> 'error'
union all select 'event bogus', public.tim_bundle76_event_add76('bogus-dummy','holiday','عيد',current_date,'') ->> 'error'
union all select 'shared bogus', public.tim_bundle76_shared_submit76('00000000','bogus-dummy','X','سؤال كافٍ','') ->> 'error'
union all select 'essay bogus', public.tim_bundle76_essay_submit76('00000000','bogus-dummy','X','س','نص طويل كافٍ للاختبار هنا') ->> 'error'
union all select 'honor bogus', public.tim_bundle76_honor76('bogus-dummy','27120034','تفوق',true) ->> 'error'
union all select 'support bogus', public.tim_bundle76_support76('00000000','bogus-dummy','رسالة دعم كافية') ->> 'error'
union all select 'admin bogus', public.tim_bundle76_admin76('bogus-dummy','usage','{}'::jsonb) ->> 'error'
union all select 'refs table', (select count(*)::text from information_schema.tables where table_schema='public' and table_name='tim_refs76');
