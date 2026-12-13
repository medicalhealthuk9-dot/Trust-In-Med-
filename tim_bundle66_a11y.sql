-- SQL #59 Bundle 66 accessibility prefs cloud sync.
-- Parent runs after #58. Idempotent/additive. NULL-gate rule.
-- Student own prefs only (proof server-side); sanitised keys:
-- contrast bool, lang ar/en, tourDone object of booleans.
create or replace function public.tim_bundle66_a11y_prefs66(
  p_reg_id text, p_code text, p_prefs jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_clean jsonb; v_tour jsonb := '{}'::jsonb; k text;
begin
  if btrim(coalesce(p_reg_id,'')) = ''
     or not public.tim_fix12_student_proof(btrim(p_reg_id), p_code) then
    return jsonb_build_object('ok',false,'error','auth_required'); end if;
  if p_prefs is null or jsonb_typeof(p_prefs) <> 'object' then
    return jsonb_build_object('ok',false,'error','bad_prefs'); end if;
  if jsonb_typeof(p_prefs -> 'tourDone') = 'object' then
    for k in select jsonb_object_keys(p_prefs -> 'tourDone') loop
      if k in ('Student','Doctor','Representative','Admin','Super Admin')
         and jsonb_typeof(p_prefs -> 'tourDone' -> k) = 'boolean' then
        v_tour := v_tour || jsonb_build_object(k, p_prefs -> 'tourDone' -> k);
      end if;
    end loop;
  end if;
  v_clean := jsonb_build_object(
    'contrast', jsonb_typeof(p_prefs -> 'contrast') = 'boolean'
                and (p_prefs ->> 'contrast') = 'true',
    'lang', case when coalesce(p_prefs ->> 'lang','') = 'en' then 'en' else 'ar' end,
    'tourDone', v_tour);
  insert into public.tim_c1_student_prefs (reg_id, prefs, updated_at)
  values (btrim(p_reg_id),
          jsonb_build_object('a11y66', v_clean), now())
  on conflict (reg_id) do update
    set prefs = coalesce(public.tim_c1_student_prefs.prefs,'{}'::jsonb)
                || jsonb_build_object('a11y66', v_clean),
        updated_at = now();
  return jsonb_build_object('ok',true,'prefs',v_clean,
    'verified', exists(select 1 from public.tim_c1_student_prefs
      where reg_id = btrim(p_reg_id) and prefs -> 'a11y66' = v_clean));
end; $$;
grant execute on function public.tim_bundle66_a11y_prefs66(text,text,jsonb) to anon, authenticated;

-- Verification bogus refusals
select 'prefs bogus' as check_name, public.tim_bundle66_a11y_prefs66('00000000','bogus-dummy','{"contrast":true}'::jsonb) ->> 'error' as result
union all select 'prefs null', public.tim_bundle66_a11y_prefs66(null,null,null) ->> 'error'
union all select 'prefs empty code', public.tim_bundle66_a11y_prefs66('27120034','','{}'::jsonb) ->> 'error'
union all select 'function present', (select count(*)::text from pg_proc where proname='tim_bundle66_a11y_prefs66');
