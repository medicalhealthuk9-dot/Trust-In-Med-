-- SQL #67 Bundle 75 roadmap batch 1: office hours, streak, transcript,
-- flashcards-from-bank, exam auto-plan, anonymous doctor Q.
-- Parent after #66. Idempotent. NULL-gate rule. Own proof only.
create table if not exists public.tim_office_slots75(
 id uuid primary key default gen_random_uuid(), doctor_name text not null,
 subject text not null default '', slot_at timestamptz not null,
 capacity int not null default 5, created_at timestamptz not null default now());
alter table public.tim_office_slots75 enable row level security;
create table if not exists public.tim_office_bookings75(
 id uuid primary key default gen_random_uuid(),
 slot_id uuid not null references public.tim_office_slots75(id),
 reg_id text not null, created_at timestamptz not null default now(),
 unique(slot_id,reg_id));
alter table public.tim_office_bookings75 enable row level security;
create table if not exists public.tim_anon_q75(
 id uuid primary key default gen_random_uuid(), reg_id text not null,
 subject text not null default '', question text not null,
 answer text not null default '', answered_by text not null default '',
 created_at timestamptz not null default now(), answered_at timestamptz);
alter table public.tim_anon_q75 enable row level security;
create table if not exists public.tim_exam_plan75(
 id uuid primary key default gen_random_uuid(), reg_id text not null,
 subject text not null, exam_date date not null,
 created_at timestamptz not null default now(), unique(reg_id,subject,exam_date));
alter table public.tim_exam_plan75 enable row level security;

-- Staff (SA/Admin/Doctor) publish office slot; student lists+books.
create or replace function public.tim_bundle75_office_add75(p_code text,p_doctor text,p_subject text,p_at timestamptz,p_cap int)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_actor jsonb:=public.tim_fix23_actor23(p_code); v_id uuid; begin
 if coalesce(v_actor->>'kind','') not in ('super','admin','doctor') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if length(btrim(coalesce(p_doctor,'')))<2 or p_at is null or p_at<now() then return jsonb_build_object('ok',false,'error','bad_slot'); end if;
 insert into public.tim_office_slots75(doctor_name,subject,slot_at,capacity)
 values(btrim(p_doctor),left(btrim(coalesce(p_subject,'')),80),p_at,least(greatest(coalesce(p_cap,5),1),50)) returning id into v_id;
 return jsonb_build_object('ok',true,'id',v_id,'verified',exists(select 1 from public.tim_office_slots75 where id=v_id)); end; $$;
grant execute on function public.tim_bundle75_office_add75(text,text,text,timestamptz,int) to anon,authenticated;

create or replace function public.tim_bundle75_office_list75(p_reg_id text,p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object(
  'id',s.id,'doctor',s.doctor_name,'subject',s.subject,'slot_at',s.slot_at,'capacity',s.capacity,
  'booked',(select count(*) from public.tim_office_bookings75 b where b.slot_id=s.id),
  'mine',exists(select 1 from public.tim_office_bookings75 b where b.slot_id=s.id and b.reg_id=btrim(p_reg_id)))
  order by s.slot_at) from (select * from public.tim_office_slots75 where slot_at>now() order by slot_at limit 50) s),'[]'::jsonb)); end; $$;
grant execute on function public.tim_bundle75_office_list75(text,text) to anon,authenticated;

create or replace function public.tim_bundle75_office_book75(p_reg_id text,p_code text,p_slot uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_cap int; v_n int; begin
 if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 select capacity into v_cap from public.tim_office_slots75 where id=p_slot and slot_at>now();
 if v_cap is null then return jsonb_build_object('ok',false,'error','slot_not_found'); end if;
 select count(*) into v_n from public.tim_office_bookings75 where slot_id=p_slot;
 if v_n>=v_cap and not exists(select 1 from public.tim_office_bookings75 where slot_id=p_slot and reg_id=btrim(p_reg_id)) then
  return jsonb_build_object('ok',false,'error','slot_full'); end if;
 insert into public.tim_office_bookings75(slot_id,reg_id) values(p_slot,btrim(p_reg_id)) on conflict do nothing;
 return jsonb_build_object('ok',true,'verified',exists(select 1 from public.tim_office_bookings75 where slot_id=p_slot and reg_id=btrim(p_reg_id))); end; $$;
grant execute on function public.tim_bundle75_office_book75(text,text,uuid) to anon,authenticated;

-- Attendance streak/badges from real sheets (present array), own only.
create or replace function public.tim_bundle75_streak75(p_reg_id text,p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_present int; v_absent int; v_days int; begin
 if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 select count(*) filter(where present),count(*) filter(where not present),count(distinct session_date) filter(where present)
 into v_present,v_absent,v_days from (
  select sh.session_date, exists(select 1 from jsonb_array_elements_text(coalesce(sh.payload->'present','[]'::jsonb)) t(k) where t.k=btrim(p_reg_id)) as present,
         exists(select 1 from jsonb_array_elements_text(coalesce(sh.payload->'absent','[]'::jsonb)) t(k) where t.k=btrim(p_reg_id)) as absent
  from public.tim_attendance_sheets sh) s where present or absent;
 return jsonb_build_object('ok',true,'present',coalesce(v_present,0),'absent',coalesce(v_absent,0),
  'present_days',coalesce(v_days,0),
  'badge',case when coalesce(v_present,0)>=50 then '🏆 ذهبي' when coalesce(v_present,0)>=25 then '🥈 فضي'
               when coalesce(v_present,0)>=10 then '🥉 برونزي' when coalesce(v_present,0)>=1 then '🌱 بداية' else 'لا بيانات بعد' end); end; $$;
grant execute on function public.tim_bundle75_streak75(text,text) to anon,authenticated;

-- GPA transcript: own results only, average of scored rows.
create or replace function public.tim_bundle75_transcript75(p_reg_id text,p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 return jsonb_build_object('ok',true,
  'items',coalesce((select jsonb_agg(jsonb_build_object('exam',r.exam_name,'subject',coalesce(r.subject,''),'result',r.result,'score',r.score) order by r.uploaded_at)
    from public.tim_student_results r where r.reg_id=btrim(p_reg_id)),'[]'::jsonb),
  'average',(select round(avg(score),2) from public.tim_student_results where reg_id=btrim(p_reg_id) and score is not null),
  'subjects',(select count(distinct coalesce(subject,exam_name)) from public.tim_student_results where reg_id=btrim(p_reg_id))); end; $$;
grant execute on function public.tim_bundle75_transcript75(text,text) to anon,authenticated;

-- Flashcards auto from question bank (own subject choice), capped.
create or replace function public.tim_bundle75_flash_from_bank75(p_reg_id text,p_code text,p_subject text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_n int:=0; r record; begin
 if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 for r in select q.subject,q.question from public.tim_question_bank q
   where btrim(coalesce(p_subject,''))='' or q.subject=btrim(p_subject) order by q.created_at desc limit 20 loop
  insert into public.tim_flashcards70(reg_id,subject,front,back)
  values(btrim(p_reg_id),r.subject,left(coalesce(r.question->>'q','سؤال'),300),
   left(coalesce(r.question->'choices'->>((r.question->>'answer')::int),'راجع بنك الأسئلة'),600));
  v_n:=v_n+1; end loop;
 return jsonb_build_object('ok',true,'added',v_n,'verified',v_n=0 or exists(select 1 from public.tim_flashcards70 where reg_id=btrim(p_reg_id))); end; $$;
grant execute on function public.tim_bundle75_flash_from_bank75(text,text,text) to anon,authenticated;

-- Exam countdown + auto plan: save exam, return days + daily tasks split.
create or replace function public.tim_bundle75_exam_plan75(p_reg_id text,p_code text,p_subject text,p_date date)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_days int; begin
 if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 if length(btrim(coalesce(p_subject,'')))<2 or p_date is null or p_date<(now() at time zone 'Asia/Aden')::date then return jsonb_build_object('ok',false,'error','bad_exam'); end if;
 insert into public.tim_exam_plan75(reg_id,subject,exam_date) values(btrim(p_reg_id),btrim(p_subject),p_date) on conflict do nothing;
 v_days:=p_date-(now() at time zone 'Asia/Aden')::date;
 return jsonb_build_object('ok',true,'days_left',v_days,'subject',btrim(p_subject),
  'plan',case when v_days<=1 then 'مراجعة أخيرة: بطاقات + أخطاء سابقة فقط'
              when v_days<=7 then 'كل يوم: محاضرة + بطاقات + اختبار قصير'
              when v_days<=21 then 'قسّم المادة على الأيام، يوم مراجعة أسبوعي'
              else 'مذاكرة هادئة: محاضرة يوميًا مع مراجعة متباعدة' end,
  'verified',exists(select 1 from public.tim_exam_plan75 where reg_id=btrim(p_reg_id) and subject=btrim(p_subject) and exam_date=p_date)); end; $$;
grant execute on function public.tim_bundle75_exam_plan75(text,text,text,date) to anon,authenticated;

-- Anonymous doctor Q: student asks (name never shown), staff answer,
-- answered Q visible to linked students without asker identity.
create or replace function public.tim_bundle75_anon_ask75(p_reg_id text,p_code text,p_subject text,p_q text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_id uuid; begin
 if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 if length(btrim(coalesce(p_q,'')))<5 or length(btrim(p_q))>600 then return jsonb_build_object('ok',false,'error','bad_question'); end if;
 if (select count(*) from public.tim_anon_q75 where reg_id=btrim(p_reg_id) and created_at>now()-interval '1 day')>=5 then return jsonb_build_object('ok',false,'error','rate_limited'); end if;
 insert into public.tim_anon_q75(reg_id,subject,question) values(btrim(p_reg_id),left(btrim(coalesce(p_subject,'')),80),btrim(p_q)) returning id into v_id;
 return jsonb_build_object('ok',true,'id',v_id,'verified',exists(select 1 from public.tim_anon_q75 where id=v_id)); end; $$;
grant execute on function public.tim_bundle75_anon_ask75(text,text,text,text) to anon,authenticated;

create or replace function public.tim_bundle75_anon_list75(p_reg_id text,p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_actor jsonb:=public.tim_fix23_actor23(p_code); v_kind text:=coalesce(v_actor->>'kind','');
 v_student boolean:=btrim(coalesce(p_reg_id,''))<>'' and public.tim_fix12_student_proof(btrim(p_reg_id),p_code); begin
 if not v_student and v_kind not in ('super','admin','doctor','rep') then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object(
  'id',q.id,'subject',q.subject,'question',q.question,'answer',q.answer,'answered_by',q.answered_by,
  'mine',v_student and q.reg_id=btrim(p_reg_id),'created_at',q.created_at) order by q.created_at desc)
  from (select * from public.tim_anon_q75
        where answer<>'' or (v_student and reg_id=btrim(p_reg_id)) or v_kind in ('super','admin','doctor')
        order by created_at desc limit 100) q),'[]'::jsonb)); end; $$;
grant execute on function public.tim_bundle75_anon_list75(text,text) to anon,authenticated;

create or replace function public.tim_bundle75_anon_answer75(p_code text,p_id uuid,p_answer text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_actor jsonb:=public.tim_fix23_actor23(p_code); v_n int; begin
 if coalesce(v_actor->>'kind','') not in ('super','admin','doctor') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if length(btrim(coalesce(p_answer,'')))<2 then return jsonb_build_object('ok',false,'error','bad_answer'); end if;
 update public.tim_anon_q75 set answer=btrim(p_answer),answered_by=left(coalesce(v_actor->>'name',v_actor->>'kind'),80),answered_at=now() where id=p_id;
 get diagnostics v_n=row_count; if v_n=0 then return jsonb_build_object('ok',false,'error','not_found'); end if;
 return jsonb_build_object('ok',true,'verified',exists(select 1 from public.tim_anon_q75 where id=p_id and answer<>'')); end; $$;
grant execute on function public.tim_bundle75_anon_answer75(text,uuid,text) to anon,authenticated;

select 'office add bogus' as check_name, public.tim_bundle75_office_add75('bogus-dummy','دكتور','X',now()+interval '1 day',5) ->> 'error' as result
union all select 'office book bogus', public.tim_bundle75_office_book75('00000000','bogus-dummy','00000000-0000-0000-0000-000000000000') ->> 'error'
union all select 'streak bogus', public.tim_bundle75_streak75('00000000','bogus-dummy') ->> 'error'
union all select 'transcript null', public.tim_bundle75_transcript75(null,null) ->> 'error'
union all select 'flash bank bogus', public.tim_bundle75_flash_from_bank75('00000000','bogus-dummy','') ->> 'error'
union all select 'exam plan bogus', public.tim_bundle75_exam_plan75('00000000','bogus-dummy','X',current_date+7) ->> 'error'
union all select 'anon ask bogus', public.tim_bundle75_anon_ask75('00000000','bogus-dummy','X','سؤال كافٍ هنا') ->> 'error'
union all select 'anon answer bogus', public.tim_bundle75_anon_answer75('bogus-dummy','00000000-0000-0000-0000-000000000000','جواب') ->> 'error'
union all select 'office table', (select count(*)::text from information_schema.tables where table_schema='public' and table_name='tim_office_slots75');
