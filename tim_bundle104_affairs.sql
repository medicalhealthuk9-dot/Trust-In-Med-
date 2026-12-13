-- SQL #85 Bundle104: student-affairs staff proof for Super Admin.
-- Root bug (#74): tim89_staff returned v (NULL) when the shared Super
-- Admin code validated, so overview+inbox both refused the SA with
-- 'forbidden' (shown twice). Now SA code => kind 'super', scope all.
-- Actor kind variants normalized. Bogus/null stay forbidden.
create or replace function public.tim89_staff(p_code text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare v jsonb := public.tim_fix23_actor23(p_code);
        v_kind text := lower(btrim(coalesce(v->>'kind','')));
begin
  if v_kind in ('super','super_admin','super admin','المشرف الأعلى','المشرف العام') then
    return jsonb_build_object('kind','super','scope','all');
  end if;
  if v_kind in ('rep','representative','مندوب','مندوبة') then
    return v;
  end if;
  if coalesce(public.tim_validate_code(btrim(coalesce(p_code,''))),'') = 'Super Admin' then
    return jsonb_build_object('kind','super','scope','all');
  end if;
  return null;
end; $$;
revoke execute on function public.tim89_staff(text) from public,anon,authenticated;
select 'overview bogus' as check_name,
  public.tim_bundle90_overview90('bogus-dummy','')->>'error' as result
union all select 'inbox bogus',
  public.tim_bundle89_inbox89('bogus-dummy')->>'error'
union all select 'overview null',
  public.tim_bundle90_overview90(null,'')->>'error';
-- Expected: forbidden / forbidden / forbidden. SA shared code and Rep
-- personal code are proven on device (codes never in SQL/chat).
