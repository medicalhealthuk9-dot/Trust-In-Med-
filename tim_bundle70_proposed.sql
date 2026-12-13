-- SQL #63 Bundle 70 proposed features: flashcards + bookmarks + board.
-- Parent runs after #62. Idempotent/additive. NULL-gate rule.
-- Own student proof; board staff moderation via actor; reg alone opens nothing.
create table if not exists public.tim_flashcards70 (
  id uuid primary key default gen_random_uuid(), reg_id text not null,
  subject text not null default '', front text not null, back text not null,
  interval_days int not null default 0, next_review date not null default current_date,
  reviews int not null default 0, created_at timestamptz not null default now());
alter table public.tim_flashcards70 enable row level security;
create index if not exists tim_flash70_idx on public.tim_flashcards70(reg_id, next_review);
create table if not exists public.tim_bookmarks70 (
  id uuid primary key default gen_random_uuid(), reg_id text not null,
  title text not null, page text not null default '', note text not null default '',
  created_at timestamptz not null default now());
alter table public.tim_bookmarks70 enable row level security;
create table if not exists public.tim_board70 (
  id uuid primary key default gen_random_uuid(), reg_id text not null,
  category text not null, message text not null,
  created_at timestamptz not null default now());
alter table public.tim_board70 enable row level security;
create index if not exists tim_board70_idx on public.tim_board70(created_at desc);

create or replace function public.tim_bundle70_flash_add70(p_reg_id text,p_code text,p_subject text,p_front text,p_back text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_id uuid; begin
  if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
  if length(btrim(coalesce(p_front,'')))<2 or length(btrim(p_front))>300 or length(btrim(coalesce(p_back,'')))<1 or length(btrim(p_back))>600 then return jsonb_build_object('ok',false,'error','bad_card'); end if;
  if (select count(*) from public.tim_flashcards70 where reg_id=btrim(p_reg_id))>=500 then return jsonb_build_object('ok',false,'error','too_many'); end if;
  insert into public.tim_flashcards70(reg_id,subject,front,back) values(btrim(p_reg_id),left(btrim(coalesce(p_subject,'')),80),btrim(p_front),btrim(p_back)) returning id into v_id;
  return jsonb_build_object('ok',true,'id',v_id,'verified',exists(select 1 from public.tim_flashcards70 where id=v_id)); end; $$;
grant execute on function public.tim_bundle70_flash_add70(text,text,text,text,text) to anon,authenticated;

create or replace function public.tim_bundle70_flash_list70(p_reg_id text,p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$ begin
  if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
  return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object('id',f.id,'subject',f.subject,'front',f.front,'back',f.back,'interval_days',f.interval_days,'next_review',f.next_review,'due',f.next_review<=(now() at time zone 'Asia/Aden')::date) order by f.next_review,f.created_at desc)
    from (select * from public.tim_flashcards70 where reg_id=btrim(p_reg_id) order by next_review,created_at desc limit 200) f),'[]'::jsonb)); end; $$;
grant execute on function public.tim_bundle70_flash_list70(text,text) to anon,authenticated;

create or replace function public.tim_bundle70_flash_review70(p_reg_id text,p_code text,p_id uuid,p_known boolean,p_days int)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_n int; v_days int:=least(greatest(coalesce(p_days,1),1),30); begin
  if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
  update public.tim_flashcards70 set interval_days=case when coalesce(p_known,false) then v_days else 0 end,
    next_review=(now() at time zone 'Asia/Aden')::date + (case when coalesce(p_known,false) then v_days else 1 end),
    reviews=reviews+1 where id=p_id and reg_id=btrim(p_reg_id);
  get diagnostics v_n=row_count; if v_n=0 then return jsonb_build_object('ok',false,'error','not_found_or_not_yours'); end if;
  return jsonb_build_object('ok',true,'verified',exists(select 1 from public.tim_flashcards70 where id=p_id)); end; $$;
grant execute on function public.tim_bundle70_flash_review70(text,text,uuid,boolean,int) to anon,authenticated;

create or replace function public.tim_bundle70_flash_delete70(p_reg_id text,p_code text,p_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_n int; begin
  if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
  delete from public.tim_flashcards70 where id=p_id and reg_id=btrim(p_reg_id); get diagnostics v_n=row_count;
  if v_n=0 then return jsonb_build_object('ok',false,'error','not_found_or_not_yours'); end if;
  return jsonb_build_object('ok',true,'verified_gone',not exists(select 1 from public.tim_flashcards70 where id=p_id)); end; $$;
grant execute on function public.tim_bundle70_flash_delete70(text,text,uuid) to anon,authenticated;

create or replace function public.tim_bundle70_mark_add70(p_reg_id text,p_code text,p_title text,p_page text,p_note text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_id uuid; begin
  if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
  if length(btrim(coalesce(p_title,'')))<2 or length(btrim(p_title))>160 then return jsonb_build_object('ok',false,'error','bad_title'); end if;
  insert into public.tim_bookmarks70(reg_id,title,page,note) values(btrim(p_reg_id),btrim(p_title),left(btrim(coalesce(p_page,'')),60),left(btrim(coalesce(p_note,'')),300)) returning id into v_id;
  return jsonb_build_object('ok',true,'id',v_id,'verified',exists(select 1 from public.tim_bookmarks70 where id=v_id)); end; $$;
grant execute on function public.tim_bundle70_mark_add70(text,text,text,text,text) to anon,authenticated;

create or replace function public.tim_bundle70_mark_list70(p_reg_id text,p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$ begin
  if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
  return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'title',m.title,'page',m.page,'note',m.note,'created_at',m.created_at) order by m.created_at desc)
    from (select * from public.tim_bookmarks70 where reg_id=btrim(p_reg_id) order by created_at desc limit 100) m),'[]'::jsonb)); end; $$;
grant execute on function public.tim_bundle70_mark_list70(text,text) to anon,authenticated;

create or replace function public.tim_bundle70_mark_delete70(p_reg_id text,p_code text,p_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_n int; begin
  if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
  delete from public.tim_bookmarks70 where id=p_id and reg_id=btrim(p_reg_id); get diagnostics v_n=row_count;
  if v_n=0 then return jsonb_build_object('ok',false,'error','not_found_or_not_yours'); end if;
  return jsonb_build_object('ok',true,'verified_gone',not exists(select 1 from public.tim_bookmarks70 where id=p_id)); end; $$;
grant execute on function public.tim_bundle70_mark_delete70(text,text,uuid) to anon,authenticated;

create or replace function public.tim_bundle70_board_post70(p_reg_id text,p_code text,p_category text,p_message text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_id uuid; begin
  if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
  if coalesce(p_category,'') not in ('مفقودات','وجدت شيئًا','خدمة / مساعدة','تبادل ملازم') then return jsonb_build_object('ok',false,'error','bad_category'); end if;
  if length(btrim(coalesce(p_message,'')))<3 or length(btrim(p_message))>400 then return jsonb_build_object('ok',false,'error','bad_message'); end if;
  if (select count(*) from public.tim_board70 where reg_id=btrim(p_reg_id) and created_at>now()-interval '1 day')>=3 then return jsonb_build_object('ok',false,'error','rate_limited'); end if;
  insert into public.tim_board70(reg_id,category,message) values(btrim(p_reg_id),p_category,btrim(p_message)) returning id into v_id;
  return jsonb_build_object('ok',true,'id',v_id,'verified',exists(select 1 from public.tim_board70 where id=v_id)); end; $$;
grant execute on function public.tim_bundle70_board_post70(text,text,text,text) to anon,authenticated;

create or replace function public.tim_bundle70_board_list70(p_reg_id text,p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_actor jsonb:=public.tim_fix23_actor23(p_code); v_kind text:=coalesce(v_actor->>'kind','');
  v_student boolean:=btrim(coalesce(p_reg_id,''))<>'' and public.tim_fix12_student_proof(btrim(p_reg_id),p_code); begin
  if not v_student and v_kind not in ('super','admin','rep','doctor') then return jsonb_build_object('ok',false,'error','auth_required'); end if;
  return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object('id',b.id,'category',b.category,'message',b.message,'name',coalesce(st.name,''),'created_at',b.created_at,
      'mine',v_student and b.reg_id=btrim(p_reg_id),'can_moderate',v_kind in ('super','admin','rep')) order by b.created_at desc)
    from (select * from public.tim_board70 where created_at>now()-interval '30 days' order by created_at desc limit 100) b
    left join public.tim_students st on st.reg_id=b.reg_id),'[]'::jsonb)); end; $$;
grant execute on function public.tim_bundle70_board_list70(text,text) to anon,authenticated;

create or replace function public.tim_bundle70_board_delete70(p_reg_id text,p_code text,p_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_actor jsonb:=public.tim_fix23_actor23(p_code); v_kind text:=coalesce(v_actor->>'kind',''); v_n int;
  v_student boolean:=btrim(coalesce(p_reg_id,''))<>'' and public.tim_fix12_student_proof(btrim(p_reg_id),p_code); begin
  if not v_student and v_kind not in ('super','admin','rep') then return jsonb_build_object('ok',false,'error','forbidden'); end if;
  delete from public.tim_board70 where id=p_id and ((v_student and reg_id=btrim(p_reg_id)) or v_kind in ('super','admin','rep'));
  get diagnostics v_n=row_count; if v_n=0 then return jsonb_build_object('ok',false,'error','not_found_or_not_yours'); end if;
  return jsonb_build_object('ok',true,'verified_gone',not exists(select 1 from public.tim_board70 where id=p_id)); end; $$;
grant execute on function public.tim_bundle70_board_delete70(text,text,uuid) to anon,authenticated;

select 'flash bogus' as check_name, public.tim_bundle70_flash_add70('00000000','bogus-dummy','X','سؤال كاف','جواب') ->> 'error' as result
union all select 'flash list null', public.tim_bundle70_flash_list70(null,null) ->> 'error'
union all select 'mark bogus', public.tim_bundle70_mark_add70('00000000','bogus-dummy','محاضرة','','') ->> 'error'
union all select 'board post bogus', public.tim_bundle70_board_post70('00000000','bogus-dummy','مفقودات','رسالة كافية') ->> 'error'
union all select 'board list bogus', public.tim_bundle70_board_list70('00000000','bogus-dummy') ->> 'error'
union all select 'board list null', public.tim_bundle70_board_list70(null,null) ->> 'error'
union all select 'board delete bogus', public.tim_bundle70_board_delete70('00000000','bogus-dummy','00000000-0000-0000-0000-000000000000') ->> 'error'
union all select 'flash table', (select count(*)::text from information_schema.tables where table_schema='public' and table_name='tim_flashcards70');
