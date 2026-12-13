-- SQL #72 Bundle83 defects + colleges lock. Parent after #71.
-- Colleges/batch/provision/assign/list: Super Admin ONLY.
-- Student/Rep/Doctor/Admin blocked even with Google confirmed.
create or replace function public.tim83_is_super(p_code text) returns boolean language plpgsql security definer set search_path=public as $$ declare v jsonb:=public.tim_fix23_actor23(p_code); begin return coalesce(v->>'kind','')='super' or coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'')='Super Admin'; end; $$;
revoke execute on function public.tim83_is_super(text) from public,anon,authenticated;
drop function if exists public.tim_bundle72_list72();
create or replace function public.tim_bundle72_list72(p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if not public.tim83_is_super(p_code) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 return jsonb_build_object('ok',true,'colleges',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'active',c.active,'batches',coalesce((select jsonb_agg(jsonb_build_object('id',b.id,'name',b.name,'active',b.active) order by b.created_at) from public.tim_batches72 b where b.college_id=c.id),'[]'::jsonb)) order by c.created_at) from public.tim_colleges72 c),'[]'::jsonb)); end; $$;
grant execute on function public.tim_bundle72_list72(text) to anon,authenticated;
-- Re-assert SA gates (college_add72/batch_add72/provision73/assign72)
do $$ declare r record; v text; begin
 for r in select pg_get_functiondef(p.oid) def from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname in ('tim_bundle72_college_add72','tim_bundle72_batch_add72','tim_bundle73_provision73','tim_bundle72_assign72') loop
  if r.def not like '%Super Admin%' then raise exception 'college gate missing SA check'; end if;
 end loop; end $$;
-- Batch promotion (admin76 promote) back to SA only: Rep/Admin blocked.
do $$ declare r record; v text; begin
 select pg_get_functiondef(p.oid) into v from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname='tim_bundle76_admin76' limit 1;
 if v is not null then
  v:=replace(v,'coalesce(v_actor->>''kind'','''') not in (''super'',''admin'',''rep'')','coalesce(v_actor->>''kind'','''') is distinct from ''super''');
  v:=replace(v,'''Super Admin'',''Admin''','''Super Admin''');
  execute v; end if; end $$;
-- Tenant guard: content rows must carry a real batch; null -> Batch 11.
create or replace function public.tim83_batch_guard() returns trigger language plpgsql security definer set search_path=public as $$ begin
 if new.batch_id73 is null then select b.id into new.batch_id73 from public.tim_batches72 b order by b.created_at limit 1; end if;
 if new.batch_id73 is not null and not exists(select 1 from public.tim_batches72 where id=new.batch_id73) then raise exception 'bad_batch'; end if;
 return new; end; $$;
do $$ declare t text; begin foreach t in array array['tim_lecture_files','tim_announcements','tim_published_schedule','tim_student_results','tim_quizzes','tim_attendance_sheets'] loop
 execute format('drop trigger if exists tim83_batch_guard on public.%I',t);
 execute format('create trigger tim83_batch_guard before insert or update on public.%I for each row execute function public.tim83_batch_guard()',t);
end loop; end $$;
-- Reader helper for legacy RPCs: own-batch predicate value.
create or replace function public.tim83_my_batch(p_reg text) returns uuid language sql security definer set search_path=public as $$ select batch_id72 from public.tim_students where reg_id=btrim(coalesce(p_reg,'')) $$;
revoke execute on function public.tim83_my_batch(text) from public,anon,authenticated;
-- batch_id73 is not distinct from tim83_my_batch(reg) is the legacy reader predicate; tenant_feed78 already applies it.
select 'list bogus' as check_name, public.tim_bundle72_list72('bogus-dummy') ->> 'error' as result
union all select 'list null', public.tim_bundle72_list72(null) ->> 'error'
union all select 'college bogus', public.tim_bundle72_college_add72('bogus-dummy','كلية اختبار') ->> 'error'
union all select 'batch bogus', public.tim_bundle72_batch_add72('bogus-dummy','00000000-0000-0000-0000-000000000000','دفعة') ->> 'error'
union all select 'provision bogus', public.tim_bundle73_provision73('bogus-dummy','كلية اختبار','الدفعة 1') ->> 'error'
union all select 'assign bogus', public.tim_bundle72_assign72('bogus-dummy','27120034','00000000-0000-0000-0000-000000000000') ->> 'error'
union all select 'super bogus', public.tim83_is_super('bogus-dummy')::text;
