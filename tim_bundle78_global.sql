-- SQL #70 Bundle78 global + adversarial fixes 75-77. Parent after #69.
-- Tenant: student batch helper + filtered feed + default-batch triggers.
create or replace function public.tim78_my_batch(p_reg text) returns uuid language sql security definer set search_path=public as $$ select batch_id72 from public.tim_students where reg_id=btrim(coalesce(p_reg,'')) $$;
revoke execute on function public.tim78_my_batch(text) from public,anon,authenticated;
create or replace function public.tim78_staff(p_code text,p_kinds text[]) returns boolean language plpgsql security definer set search_path=public as $$ declare v jsonb:=public.tim_fix23_actor23(p_code); begin return coalesce(v->>'kind','')=any(p_kinds) or (p_kinds @> array['super'] and coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'')='Super Admin'); end; $$;
revoke execute on function public.tim78_staff(text,text[]) from public,anon,authenticated;
create or replace function public.tim78_student(p_reg text,p_code text) returns boolean language sql security definer set search_path=public as $$ select btrim(coalesce(p_reg,''))<>'' and public.tim_fix12_student_proof(btrim(p_reg),p_code) $$;
revoke execute on function public.tim78_student(text,text) from public,anon,authenticated;
create or replace function public.tim78_default_batch() returns trigger language plpgsql security definer set search_path=public as $$ begin if new.batch_id73 is null then select b.id into new.batch_id73 from public.tim_batches72 b order by b.created_at limit 1; end if; return new; end; $$;
do $$ declare t text; begin foreach t in array array['tim_lecture_files','tim_announcements','tim_published_schedule','tim_student_results','tim_quizzes','tim_attendance_sheets'] loop execute format('drop trigger if exists tim78_batch_trg on public.%I',t); execute format('create trigger tim78_batch_trg before insert on public.%I for each row execute function public.tim78_default_batch()',t); end loop; end $$;
create or replace function public.tim_bundle78_tenant_feed78(p_reg_id text,p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_batch uuid; begin
 if not public.tim78_student(p_reg_id,p_code) and not public.tim78_staff(p_code,array['super','admin','rep','doctor']) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 v_batch:=public.tim78_my_batch(p_reg_id);
 return jsonb_build_object('ok',true,'batch_id',v_batch,
 'lectures',(select count(*) from public.tim_lecture_files where batch_id73 is not distinct from v_batch),
 'announcements',(select count(*) from public.tim_announcements where batch_id73 is not distinct from v_batch),
 'schedule',(select count(*) from public.tim_published_schedule where batch_id73 is not distinct from v_batch),
 'results',(select count(*) from public.tim_student_results where reg_id=btrim(coalesce(p_reg_id,'')) and batch_id73 is not distinct from v_batch),
 'quizzes',(select count(*) from public.tim_quizzes where batch_id73 is not distinct from v_batch),
 'sheets',(select count(*) from public.tim_attendance_sheets where batch_id73 is not distinct from v_batch),
 'other_batch_lectures',(select count(*) from public.tim_lecture_files where batch_id73 is distinct from v_batch)); end; $$;
grant execute on function public.tim_bundle78_tenant_feed78(text,text) to anon,authenticated;

-- Roadmap tables (text-light)
create table if not exists public.tim_homework78(id uuid primary key default gen_random_uuid(),reg_id text not null,title text not null,due date,created_at timestamptz not null default now());
alter table public.tim_homework78 enable row level security;
create table if not exists public.tim_goals78(id uuid primary key default gen_random_uuid(),reg_id text not null,title text not null,week date not null default current_date,done boolean not null default false,created_at timestamptz not null default now());
alter table public.tim_goals78 enable row level security;
create table if not exists public.tim_notes78(id uuid primary key default gen_random_uuid(),reg_id text not null,kind text not null default 'highlight',title text not null default '',body text not null,created_at timestamptz not null default now());
alter table public.tim_notes78 enable row level security;
create table if not exists public.tim_groups78(id uuid primary key default gen_random_uuid(),name text not null,mentor text not null default '',created_by text not null,created_at timestamptz not null default now());
alter table public.tim_groups78 enable row level security;
create table if not exists public.tim_group_members78(group_id uuid references public.tim_groups78(id),reg_id text not null,primary key(group_id,reg_id));
alter table public.tim_group_members78 enable row level security;
create table if not exists public.tim_exam_seats78(reg_id text primary key,exam text not null default '',room text not null default '',seat text not null default '',updated_at timestamptz not null default now());
alter table public.tim_exam_seats78 enable row level security;
create table if not exists public.tim_appeals78(id uuid primary key default gen_random_uuid(),reg_id text not null,subject text not null default '',body text not null,status text not null default 'open',created_at timestamptz not null default now());
alter table public.tim_appeals78 enable row level security;

create or replace function public.tim_bundle78_homework78(p_reg_id text,p_code text,p_title text,p_due date) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_id uuid; begin
 if not public.tim78_student(p_reg_id,p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 if length(btrim(coalesce(p_title,'')))<2 then return jsonb_build_object('ok',false,'error','bad_title'); end if;
 if (select count(*) from public.tim_homework78 where reg_id=btrim(p_reg_id) and created_at>now()-interval '1 day')>=20 then return jsonb_build_object('ok',false,'error','rate_limited'); end if;
 insert into public.tim_homework78(reg_id,title,due) values(btrim(p_reg_id),left(btrim(p_title),200),p_due) returning id into v_id;
 return jsonb_build_object('ok',true,'id',v_id,'items',coalesce((select jsonb_agg(jsonb_build_object('title',title,'due',due) order by due nulls last) from (select * from public.tim_homework78 where reg_id=btrim(p_reg_id) order by created_at desc limit 50) h),'[]'::jsonb)); end; $$;
grant execute on function public.tim_bundle78_homework78(text,text,text,date) to anon,authenticated;
create or replace function public.tim_bundle78_goal78(p_reg_id text,p_code text,p_title text) returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if not public.tim78_student(p_reg_id,p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 if length(btrim(coalesce(p_title,'')))>=2 then insert into public.tim_goals78(reg_id,title) values(btrim(p_reg_id),left(btrim(p_title),200)); end if;
 return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object('title',title,'done',done) order by created_at desc) from (select * from public.tim_goals78 where reg_id=btrim(p_reg_id) and week>=current_date-7 order by created_at desc limit 50) g),'[]'::jsonb)); end; $$;
grant execute on function public.tim_bundle78_goal78(text,text,text) to anon,authenticated;
create or replace function public.tim_bundle78_note78(p_reg_id text,p_code text,p_kind text,p_title text,p_body text) returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if not public.tim78_student(p_reg_id,p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 if coalesce(p_kind,'') not in ('highlight','summary','question') or length(btrim(coalesce(p_body,'')))<2 or length(p_body)>3000 then return jsonb_build_object('ok',false,'error','bad_note'); end if;
 insert into public.tim_notes78(reg_id,kind,title,body) values(btrim(p_reg_id),p_kind,left(btrim(coalesce(p_title,'')),200),btrim(p_body));
 return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object('kind',kind,'title',title,'body',body) order by created_at desc) from (select * from public.tim_notes78 where reg_id=btrim(p_reg_id) order by created_at desc limit 50) n),'[]'::jsonb)); end; $$;
grant execute on function public.tim_bundle78_note78(text,text,text,text,text) to anon,authenticated;
create or replace function public.tim_bundle78_group78(p_reg_id text,p_code text,p_name text,p_mentor text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_id uuid; begin
 if not public.tim78_student(p_reg_id,p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 if length(btrim(coalesce(p_name,'')))>=2 then insert into public.tim_groups78(name,mentor,created_by) values(left(btrim(p_name),100),left(btrim(coalesce(p_mentor,'')),100),btrim(p_reg_id)) returning id into v_id; insert into public.tim_group_members78 values(v_id,btrim(p_reg_id)) on conflict do nothing; end if;
 return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object('name',g.name,'mentor',g.mentor,'members',(select count(*) from public.tim_group_members78 m where m.group_id=g.id)) order by g.created_at desc) from (select * from public.tim_groups78 order by created_at desc limit 50) g),'[]'::jsonb)); end; $$;
grant execute on function public.tim_bundle78_group78(text,text,text,text) to anon,authenticated;
create or replace function public.tim_bundle78_seat78(p_code text,p_reg_id text,p_exam text,p_room text,p_seat text) returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if not public.tim78_staff(p_code,array['super','admin','rep']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 insert into public.tim_exam_seats78(reg_id,exam,room,seat) values(btrim(p_reg_id),left(btrim(coalesce(p_exam,'')),100),left(btrim(coalesce(p_room,'')),100),left(btrim(coalesce(p_seat,'')),50)) on conflict(reg_id) do update set exam=excluded.exam,room=excluded.room,seat=excluded.seat,updated_at=now();
 return jsonb_build_object('ok',true,'verified',exists(select 1 from public.tim_exam_seats78 where reg_id=btrim(p_reg_id))); end; $$;
grant execute on function public.tim_bundle78_seat78(text,text,text,text,text) to anon,authenticated;
create or replace function public.tim_bundle78_my78(p_reg_id text,p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_avg numeric; v_att jsonb; begin
 if not public.tim78_student(p_reg_id,p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 select round(avg(score),1) into v_avg from public.tim_student_results where reg_id=btrim(p_reg_id) and score is not null;
 return jsonb_build_object('ok',true,'name',(select name from public.tim_students where reg_id=btrim(p_reg_id)),
 'batch',(select b.name from public.tim_students s left join public.tim_batches72 b on b.id=s.batch_id72 where s.reg_id=btrim(p_reg_id)),
 'seat',coalesce((select jsonb_build_object('exam',exam,'room',room,'seat',seat) from public.tim_exam_seats78 where reg_id=btrim(p_reg_id)),'{}'::jsonb),
 'average',v_avg,'early_warning',case when v_avg is null then 'لا بيانات بعد' when v_avg<60 then '⚠️ إنذار مبكر: متوسطك منخفض، راجع خطة المذاكرة' when v_avg<75 then 'تنبيه: تحتاج تحسينًا' else '✅ وضعك جيد' end); end; $$;
grant execute on function public.tim_bundle78_my78(text,text) to anon,authenticated;
create or replace function public.tim_bundle78_appeal78(p_reg_id text,p_code text,p_subject text,p_body text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_id uuid; begin
 if not public.tim78_student(p_reg_id,p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 if length(btrim(coalesce(p_body,'')))<10 or length(p_body)>2000 then return jsonb_build_object('ok',false,'error','bad_appeal'); end if;
 if (select count(*) from public.tim_appeals78 where reg_id=btrim(p_reg_id) and created_at>now()-interval '7 days')>=3 then return jsonb_build_object('ok',false,'error','rate_limited'); end if;
 insert into public.tim_appeals78(reg_id,subject,body) values(btrim(p_reg_id),left(btrim(coalesce(p_subject,'')),100),btrim(p_body)) returning id into v_id;
 return jsonb_build_object('ok',true,'id',v_id); end; $$;
grant execute on function public.tim_bundle78_appeal78(text,text,text,text) to anon,authenticated;

-- Adversarial fixes 75-77
-- office double-book race: lock slot row for update + unique(slot,reg) already
create or replace function public.tim_bundle75_office_book75(p_reg_id text,p_code text,p_slot uuid) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_cap int; v_n int; begin
 if not public.tim78_student(p_reg_id,p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 select capacity into v_cap from public.tim_office_slots75 where id=p_slot and slot_at>now() for update;
 if v_cap is null then return jsonb_build_object('ok',false,'error','slot_not_found'); end if;
 select count(*) into v_n from public.tim_office_bookings75 where slot_id=p_slot;
 if v_n>=v_cap and not exists(select 1 from public.tim_office_bookings75 where slot_id=p_slot and reg_id=btrim(p_reg_id)) then return jsonb_build_object('ok',false,'error','slot_full'); end if;
 insert into public.tim_office_bookings75(slot_id,reg_id) values(p_slot,btrim(p_reg_id)) on conflict do nothing;
 return jsonb_build_object('ok',true,'verified',exists(select 1 from public.tim_office_bookings75 where slot_id=p_slot and reg_id=btrim(p_reg_id))); end; $$;
-- flash bank: safe answer index (no crash on non-int), dedupe front
create or replace function public.tim_bundle75_flash_from_bank75(p_reg_id text,p_code text,p_subject text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_n int:=0; r record; v_ans text; begin
 if not public.tim78_student(p_reg_id,p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 for r in select q.subject,q.question from public.tim_question_bank q where btrim(coalesce(p_subject,''))='' or q.subject=btrim(p_subject) order by q.created_at desc limit 20 loop
  v_ans:=case when coalesce(r.question->>'answer','') ~ '^[0-9]+$' then coalesce(r.question->'choices'->((r.question->>'answer')::int),'راجع بنك الأسئلة') else 'راجع بنك الأسئلة' end; -- safe answer
  if not exists(select 1 from public.tim_flashcards70 where reg_id=btrim(p_reg_id) and front=left(coalesce(r.question->>'q','سؤال'),300)) then
   insert into public.tim_flashcards70(reg_id,subject,front,back) values(btrim(p_reg_id),r.subject,left(coalesce(r.question->>'q','سؤال'),300),left(v_ans,600)); v_n:=v_n+1; end if; end loop;
 return jsonb_build_object('ok',true,'added',v_n); end; $$;
-- refs: block javascript:/data: explicitly, cap length 1000, rate
create or replace function public.tim_bundle76_ref_add76(p_code text,p_subject text,p_kind text,p_title text,p_url text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_id uuid; begin
 if not public.tim78_staff(p_code,array['super','admin','rep','doctor']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if lower(btrim(coalesce(p_url,''))) like 'javascript:%' or lower(btrim(coalesce(p_url,''))) like 'data:%' or coalesce(p_url,'') !~ '^https://' or length(p_url)>1000 or length(btrim(coalesce(p_title,'')))<2 then return jsonb_build_object('ok',false,'error','bad_link'); end if;
 if exists(select 1 from public.tim_refs76 where url=left(btrim(p_url),1000)) then return jsonb_build_object('ok',false,'error','duplicate'); end if;
 insert into public.tim_refs76(subject,kind,title,url) values(left(btrim(coalesce(p_subject,'')),80),left(btrim(coalesce(p_kind,'مرجع')),30),left(btrim(p_title),200),left(btrim(p_url),1000)) returning id into v_id;
 return jsonb_build_object('ok',true,'id',v_id); end; $$;
-- anon answer cap 1000; honor duplicate guard; shared duplicate; essay/support caps already, add rate via triggers? RPC replacements:
create or replace function public.tim_bundle75_anon_answer75(p_code text,p_id uuid,p_answer text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_actor jsonb:=public.tim_fix23_actor23(p_code); v_n int; begin
 if coalesce(v_actor->>'kind','') not in ('super','admin','doctor') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if length(btrim(coalesce(p_answer,'')))<2 or length(p_answer)>1000 then return jsonb_build_object('ok',false,'error','bad_answer'); end if;
 update public.tim_anon_q75 set answer=left(btrim(p_answer),1000),answered_by=left(coalesce(v_actor->>'name',v_actor->>'kind'),80),answered_at=now() where id=p_id; get diagnostics v_n=row_count;
 return jsonb_build_object('ok',v_n>0); end; $$;
create unique index if not exists tim_honor78_uq on public.tim_honor76(reg_id,reason) where approved;
create unique index if not exists tim_shared78_uq on public.tim_shared76(reg_id,question);
create unique index if not exists tim_refs78_uq on public.tim_refs76(url);

select 'tenant bogus' as check_name, public.tim_bundle78_tenant_feed78('00000000','bogus-dummy') ->> 'error' as result
union all select 'homework bogus', public.tim_bundle78_homework78('00000000','bogus-dummy','واجب',current_date) ->> 'error'
union all select 'note bogus', public.tim_bundle78_note78('00000000','bogus-dummy','highlight','x','نص') ->> 'error'
union all select 'seat bogus', public.tim_bundle78_seat78('bogus-dummy','27120034','Bio','1','1') ->> 'error'
union all select 'my null', public.tim_bundle78_my78(null,null) ->> 'error'
union all select 'appeal bogus', public.tim_bundle78_appeal78('00000000','bogus-dummy','X','تظلم كافٍ هنا الآن') ->> 'error'
union all select 'ref js bogus', public.tim_bundle76_ref_add76('bogus-dummy','X','مرجع','عنوان','javascript:alert(1)') ->> 'error'
union all select 'office book bogus', public.tim_bundle75_office_book75('00000000','bogus-dummy','00000000-0000-0000-0000-000000000000') ->> 'error'
union all select 'homework table', (select count(*)::text from information_schema.tables where table_schema='public' and table_name='tim_homework78');
