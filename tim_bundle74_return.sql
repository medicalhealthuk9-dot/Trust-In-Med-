-- SQL #66 Bundle 74 return-after-kill personal-code proof.
-- Parent after #65. Idempotent. Own proof only; reg alone opens nothing.
create or replace function public.tim_bundle74_return_proof74(p_reg_id text,p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$ begin
 if btrim(coalesce(p_reg_id,''))='' or not public.tim_fix12_student_proof(btrim(p_reg_id),p_code) then
   return jsonb_build_object('ok',false,'error','auth_required'); end if;
 return jsonb_build_object('ok',true,'reg_id',btrim(p_reg_id)); end; $$;
grant execute on function public.tim_bundle74_return_proof74(text,text) to anon,authenticated;
select 'return bogus' as check_name, public.tim_bundle74_return_proof74('00000000','bogus-dummy') ->> 'error' as result
union all select 'return null', public.tim_bundle74_return_proof74(null,null) ->> 'error'
union all select 'return empty code', public.tim_bundle74_return_proof74('27120034','') ->> 'error'
union all select 'function present', (select count(*)::text from pg_proc where proname='tim_bundle74_return_proof74');
