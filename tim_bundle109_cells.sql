-- SQL #89 Bundle109 cells51-60. Parent runs. (#80 pending separate.)
-- 56-58 results preview validation server-side (dup reg, score range, unknown reg)
create or replace function public.tim_bundle109_results_preview109(p_code text,p_rows jsonb)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v_actor jsonb:=public.tim_fix23_actor23(p_code); v_role text;
begin
 v_role:=public.tim_validate_code(btrim(coalesce(p_code,'')));
 if coalesce(v_actor->>'kind','') not in ('rep','admin','super')
    and coalesce(v_role,'') not in ('Admin','Super Admin') then
  return jsonb_build_object('ok',false,'error','forbidden'); end if;
 if p_rows is null or jsonb_typeof(p_rows)<>'array' then
  return jsonb_build_object('ok',false,'error','bad_rows109'); end if;
 return jsonb_build_object('ok',true,
  'rows',jsonb_array_length(p_rows),
  'duplicate_regs',(select count(*) from (select r->>'reg_id' g from jsonb_array_elements(p_rows) r group by 1 having count(*)>1) d),
  'score_over_100',(select count(*) from jsonb_array_elements(p_rows) r where (r->>'score') ~ '^[0-9]+(\.[0-9]+)?$' and (r->>'score')::numeric>100),
  'unknown_regs',(select count(*) from jsonb_array_elements(p_rows) r where not exists(select 1 from public.tim_students s where s.reg_id=btrim(coalesce(r->>'reg_id','')))));
end; $$;
grant execute on function public.tim_bundle109_results_preview109(text,jsonb) to anon,authenticated;
-- 60 tenant isolation guard counts (null batch = Batch 11)
create or replace function public.tim_bundle109_tenant109(p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
begin
 if coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'')<>'Super Admin' then
  return jsonb_build_object('ok',false,'error','forbidden'); end if;
 return jsonb_build_object('ok',true,
  'lectures_null_batch',(select count(*) from public.tim_lecture_files where batch_id73 is null),
  'announcements_null_batch',(select count(*) from public.tim_announcements where batch_id73 is null),
  'results_null_batch',(select count(*) from public.tim_student_results where batch_id73 is null),
  'batches',(select count(*) from public.tim_batches72));
end; $$;
grant execute on function public.tim_bundle109_tenant109(text) to anon,authenticated;
select public.tim_bundle109_results_preview109('bogus-dummy','[]'::jsonb)->>'error' as preview_bogus,
 public.tim_bundle109_results_preview109(null,null)->>'error' as preview_null,
 public.tim_bundle109_tenant109('bogus-dummy')->>'error' as tenant_bogus;
-- Expected: forbidden / forbidden / forbidden.
