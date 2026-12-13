-- SQL #69 Bundle 77 deep system audit. Parent after #68. Idempotent.
-- Backfill tenant: existing NULL batch = Batch 11 seed, so reader filtering can be exact.
do $$ declare v_batch uuid; begin
 select b.id into v_batch from public.tim_batches72 b join public.tim_colleges72 c on c.id=b.college_id order by b.created_at limit 1;
 if v_batch is not null then
  update public.tim_lecture_files set batch_id73=v_batch where batch_id73 is null;
  update public.tim_announcements set batch_id73=v_batch where batch_id73 is null;
  update public.tim_published_schedule set batch_id73=v_batch where batch_id73 is null;
  update public.tim_student_results set batch_id73=v_batch where batch_id73 is null;
  update public.tim_quizzes set batch_id73=v_batch where batch_id73 is null;
  update public.tim_attendance_sheets set batch_id73=v_batch where batch_id73 is null;
  update public.tim_students set batch_id72=v_batch where batch_id72 is null;
 end if; end $$;

create or replace function public.tim77_staff(p_code text,p_kinds text[]) returns boolean language plpgsql security definer set search_path=public as $$ declare v jsonb:=public.tim_fix23_actor23(p_code); begin return coalesce(v->>'kind','')=any(p_kinds) or (p_kinds @> array['super'] and coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'')='Super Admin'); end; $$;
revoke execute on function public.tim77_staff(text,text[]) from public,anon,authenticated;

create or replace function public.tim_bundle77_health77(p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if not public.tim77_staff(p_code,array['super','admin']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 return jsonb_build_object('ok',true,
  'db_bytes',(select coalesce(sum(pg_total_relation_size(c.oid)),0) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relname like 'tim\_%' and c.relkind='r'),
  'limit_bytes',10737418240,
  'students',(select count(*) from public.tim_students),
  'lectures',(select count(*) from public.tim_lecture_files),
  'announcements',(select count(*) from public.tim_announcements),
  'sheets',(select count(*) from public.tim_attendance_sheets),
  'results',(select count(*) from public.tim_student_results),
  'quizzes',(select count(*) from public.tim_quizzes),
  'refs',(select count(*) from public.tim_refs76),
  'support_open',(select count(*) from public.tim_support76 where status='open'),
  'essays_unmarked',(select count(*) from public.tim_essays76 where score is null),
  'shared_pending',(select count(*) from public.tim_shared76 where not approved),
  'null_batch_lectures',(select count(*) from public.tim_lecture_files where batch_id73 is null),
  'null_batch_ann',(select count(*) from public.tim_announcements where batch_id73 is null),
  'null_batch_students',(select count(*) from public.tim_students where batch_id72 is null),
  'colleges',(select count(*) from public.tim_colleges72),
  'batches',(select count(*) from public.tim_batches72),
  'batches_list',coalesce((select jsonb_agg(jsonb_build_object('id',b.id,'college',c.name,'batch',b.name)) from public.tim_batches72 b join public.tim_colleges72 c on c.id=b.college_id),'[]'::jsonb));
end; $$;
grant execute on function public.tim_bundle77_health77(text) to anon,authenticated;

create or replace function public.tim_bundle77_essay_queue77(p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if not public.tim77_staff(p_code,array['super','admin','doctor']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object('id',id,'reg_id',reg_id,'subject',subject,'prompt',prompt,'body',left(body,800),'score',score) order by created_at) from (select * from public.tim_essays76 where score is null order by created_at limit 50) e),'[]'::jsonb));
end; $$;
grant execute on function public.tim_bundle77_essay_queue77(text) to anon,authenticated;

create or replace function public.tim_bundle77_support_list77(p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if not public.tim77_staff(p_code,array['super','admin','rep']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object('id',id,'reg_id',reg_id,'message',message,'reply',reply,'status',status) order by created_at desc) from (select * from public.tim_support76 order by created_at desc limit 50) s),'[]'::jsonb));
end; $$;
grant execute on function public.tim_bundle77_support_list77(text) to anon,authenticated;

create or replace function public.tim_bundle77_support_reply77(p_code text,p_id uuid,p_reply text) returns jsonb language plpgsql security definer set search_path=public as $$ declare v_n int; begin
 if not public.tim77_staff(p_code,array['super','admin','rep']) then return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if length(btrim(coalesce(p_reply,'')))<2 then return jsonb_build_object('ok',false,'error','bad_reply'); end if;
 update public.tim_support76 set reply=left(btrim(p_reply),1000),status='answered' where id=p_id; get diagnostics v_n=row_count;
 return jsonb_build_object('ok',v_n>0,'verified',exists(select 1 from public.tim_support76 where id=p_id and reply<>'')); end; $$;
grant execute on function public.tim_bundle77_support_reply77(text,uuid,text) to anon,authenticated;

create or replace function public.tim_bundle77_my_support77(p_reg_id text,p_code text) returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then return jsonb_build_object('ok',false,'error','auth_required'); end if;
 return jsonb_build_object('ok',true,'items',coalesce((select jsonb_agg(jsonb_build_object('message',message,'reply',reply,'status',status) order by created_at desc) from (select * from public.tim_support76 where reg_id=btrim(p_reg_id) order by created_at desc limit 20) s),'[]'::jsonb));
end; $$;
grant execute on function public.tim_bundle77_my_support77(text,text) to anon,authenticated;

select 'health bogus' as check_name, public.tim_bundle77_health77('bogus-dummy') ->> 'error' as result
union all select 'essay queue bogus', public.tim_bundle77_essay_queue77('bogus-dummy') ->> 'error'
union all select 'support list bogus', public.tim_bundle77_support_list77('bogus-dummy') ->> 'error'
union all select 'support reply bogus', public.tim_bundle77_support_reply77('bogus-dummy','00000000-0000-0000-0000-000000000000','رد') ->> 'error'
union all select 'my support null', public.tim_bundle77_my_support77(null,null) ->> 'error'
union all select 'null batch lectures', (select count(*)::text from public.tim_lecture_files where batch_id73 is null)
union all select 'null batch students', (select count(*)::text from public.tim_students where batch_id72 is null);
