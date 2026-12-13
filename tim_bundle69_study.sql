-- SQL #62 Bundle 69 student study system: tasks + personal notes.
-- Parent runs after #61. Idempotent/additive. NULL-gate rule.
-- Own student proof only; reg alone opens nothing.
create table if not exists public.tim_study_tasks69 (
  id uuid primary key default gen_random_uuid(),
  reg_id text not null, subject text not null default '',
  title text not null, due_date date, done boolean not null default false,
  created_at timestamptz not null default now(), done_at timestamptz
);
alter table public.tim_study_tasks69 enable row level security;
create index if not exists tim_tasks69_idx on public.tim_study_tasks69(reg_id, done, due_date);
create table if not exists public.tim_notes69 (
  id uuid primary key default gen_random_uuid(),
  reg_id text not null, message text not null,
  created_at timestamptz not null default now()
);
alter table public.tim_notes69 enable row level security;
create index if not exists tim_notes69_idx on public.tim_notes69(reg_id, created_at desc);

create or replace function public.tim_bundle69_task_add69(
  p_reg_id text, p_code text, p_subject text, p_title text, p_due date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if btrim(coalesce(p_reg_id,'')) = ''
     or not public.tim_fix12_student_proof(btrim(p_reg_id), p_code) then
    return jsonb_build_object('ok',false,'error','auth_required'); end if;
  if length(btrim(coalesce(p_title,''))) < 2 or length(btrim(p_title)) > 200 then
    return jsonb_build_object('ok',false,'error','bad_title'); end if;
  if (select count(*) from public.tim_study_tasks69
       where reg_id = btrim(p_reg_id) and not done) >= 100 then
    return jsonb_build_object('ok',false,'error','too_many_open'); end if;
  insert into public.tim_study_tasks69(reg_id,subject,title,due_date)
  values (btrim(p_reg_id), left(btrim(coalesce(p_subject,'')),80), btrim(p_title), p_due)
  returning id into v_id;
  return jsonb_build_object('ok',true,'id',v_id,
    'verified', exists(select 1 from public.tim_study_tasks69 where id=v_id));
end; $$;
grant execute on function public.tim_bundle69_task_add69(text,text,text,text,date) to anon, authenticated;

create or replace function public.tim_bundle69_task_list69(p_reg_id text, p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if btrim(coalesce(p_reg_id,'')) = ''
     or not public.tim_fix12_student_proof(btrim(p_reg_id), p_code) then
    return jsonb_build_object('ok',false,'error','auth_required'); end if;
  return jsonb_build_object('ok',true,'items',coalesce((
    select jsonb_agg(jsonb_build_object('id',t.id,'subject',t.subject,'title',t.title,
      'due_date',t.due_date,'done',t.done,'created_at',t.created_at)
      order by t.done, t.due_date nulls last, t.created_at desc)
    from (select * from public.tim_study_tasks69 where reg_id=btrim(p_reg_id)
          order by done, due_date nulls last, created_at desc limit 100) t),'[]'::jsonb));
end; $$;
grant execute on function public.tim_bundle69_task_list69(text,text) to anon, authenticated;

create or replace function public.tim_bundle69_task_toggle69(
  p_reg_id text, p_code text, p_id uuid, p_done boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_n int;
begin
  if btrim(coalesce(p_reg_id,'')) = ''
     or not public.tim_fix12_student_proof(btrim(p_reg_id), p_code) then
    return jsonb_build_object('ok',false,'error','auth_required'); end if;
  update public.tim_study_tasks69
     set done = coalesce(p_done,false),
         done_at = case when coalesce(p_done,false) then now() else null end
   where id = p_id and reg_id = btrim(p_reg_id);
  get diagnostics v_n = row_count;
  if v_n = 0 then return jsonb_build_object('ok',false,'error','not_found_or_not_yours'); end if;
  return jsonb_build_object('ok',true,'verified',
    exists(select 1 from public.tim_study_tasks69 where id=p_id and done=coalesce(p_done,false)));
end; $$;
grant execute on function public.tim_bundle69_task_toggle69(text,text,uuid,boolean) to anon, authenticated;

create or replace function public.tim_bundle69_task_delete69(
  p_reg_id text, p_code text, p_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_n int;
begin
  if btrim(coalesce(p_reg_id,'')) = ''
     or not public.tim_fix12_student_proof(btrim(p_reg_id), p_code) then
    return jsonb_build_object('ok',false,'error','auth_required'); end if;
  delete from public.tim_study_tasks69 where id = p_id and reg_id = btrim(p_reg_id);
  get diagnostics v_n = row_count;
  if v_n = 0 then return jsonb_build_object('ok',false,'error','not_found_or_not_yours'); end if;
  return jsonb_build_object('ok',true,'verified_gone',
    not exists(select 1 from public.tim_study_tasks69 where id=p_id));
end; $$;
grant execute on function public.tim_bundle69_task_delete69(text,text,uuid) to anon, authenticated;

create or replace function public.tim_bundle69_note_save69(
  p_reg_id text, p_code text, p_message text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if btrim(coalesce(p_reg_id,'')) = ''
     or not public.tim_fix12_student_proof(btrim(p_reg_id), p_code) then
    return jsonb_build_object('ok',false,'error','auth_required'); end if;
  if length(btrim(coalesce(p_message,''))) < 2 or length(btrim(p_message)) > 1000 then
    return jsonb_build_object('ok',false,'error','bad_message'); end if;
  insert into public.tim_notes69(reg_id,message)
  values (btrim(p_reg_id), btrim(p_message)) returning id into v_id;
  return jsonb_build_object('ok',true,'id',v_id,
    'verified', exists(select 1 from public.tim_notes69 where id=v_id));
end; $$;
grant execute on function public.tim_bundle69_note_save69(text,text,text) to anon, authenticated;

create or replace function public.tim_bundle69_note_list69(p_reg_id text, p_code text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if btrim(coalesce(p_reg_id,'')) = ''
     or not public.tim_fix12_student_proof(btrim(p_reg_id), p_code) then
    return jsonb_build_object('ok',false,'error','auth_required'); end if;
  return jsonb_build_object('ok',true,'items',coalesce((
    select jsonb_agg(jsonb_build_object('id',n.id,'message',n.message,
      'created_at',n.created_at) order by n.created_at desc)
    from (select * from public.tim_notes69 where reg_id=btrim(p_reg_id)
          order by created_at desc limit 50) n),'[]'::jsonb));
end; $$;
grant execute on function public.tim_bundle69_note_list69(text,text) to anon, authenticated;

create or replace function public.tim_bundle69_note_delete69(
  p_reg_id text, p_code text, p_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_n int;
begin
  if btrim(coalesce(p_reg_id,'')) = ''
     or not public.tim_fix12_student_proof(btrim(p_reg_id), p_code) then
    return jsonb_build_object('ok',false,'error','auth_required'); end if;
  delete from public.tim_notes69 where id = p_id and reg_id = btrim(p_reg_id);
  get diagnostics v_n = row_count;
  if v_n = 0 then return jsonb_build_object('ok',false,'error','not_found_or_not_yours'); end if;
  return jsonb_build_object('ok',true,'verified_gone',
    not exists(select 1 from public.tim_notes69 where id=p_id));
end; $$;
grant execute on function public.tim_bundle69_note_delete69(text,text,uuid) to anon, authenticated;

-- Verification bogus refusals
select 'task add bogus' as check_name, public.tim_bundle69_task_add69('00000000','bogus-dummy','X','مهمة كافية',null) ->> 'error' as result
union all select 'task list null', public.tim_bundle69_task_list69(null,null) ->> 'error'
union all select 'task toggle bogus', public.tim_bundle69_task_toggle69('00000000','bogus-dummy','00000000-0000-0000-0000-000000000000',true) ->> 'error'
union all select 'task delete null', public.tim_bundle69_task_delete69(null,null,null) ->> 'error'
union all select 'note save bogus', public.tim_bundle69_note_save69('00000000','bogus-dummy','ملاحظة كافية') ->> 'error'
union all select 'note list bogus', public.tim_bundle69_note_list69('00000000','bogus-dummy') ->> 'error'
union all select 'note delete null', public.tim_bundle69_note_delete69(null,null,null) ->> 'error'
union all select 'tasks table', (select count(*)::text from information_schema.tables where table_schema='public' and table_name='tim_study_tasks69');
