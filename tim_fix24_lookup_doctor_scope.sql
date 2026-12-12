-- =====================================================================
-- TRUST IN MED — Fix 24 Batch 3. SQL #40.
-- Parent runs AFTER #34-#39 in order. Idempotent.
-- 1) tim_lookup_student_by_reg_id doctor group check: a bound doctor
--    may look up ONLY students in his assigned prac/theo groups
--    (tim_fix23_doctor_ann_scopes, doctor_type respected). The shared
--    Doctor code proves no identity and can no longer look up anyone.
--    Out-of-scope is masked as found=false (no existence oracle).
--    SA/Admin code and Google JWT (first-link entry) unchanged.
--    NULL-gate safe: coalesce(v_role,'') comparisons throughout.
-- =====================================================================

create or replace function public.tim_lookup_student_by_reg_id(
  p_reg_id text, p_code text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_norm text;
  v_nozero text;
  v_count int;
  v_row record;
  v_role text;
  v_doc jsonb;
  v_scopes jsonb;
  v_prac int;
  v_theo text;
  v_kind text := '';  -- jwt | staff | doctor
begin
  v_norm := btrim(coalesce(p_reg_id, ''));
  if v_norm = '' then
    return jsonb_build_object('ok', false, 'error', 'reg_id_required');
  end if;
  if nullif(auth.jwt() ->> 'email', '') is not null then
    v_kind := 'jwt';
  elsif p_code is not null and btrim(p_code) <> '' then
    v_role := public.tim_validate_code(btrim(p_code));
    if coalesce(v_role, '') in ('Super Admin', 'Admin') then
      v_kind := 'staff';
    elsif coalesce(v_role, '') = 'Doctor' then
      -- Shared Doctor code = no bound identity, no assigned groups
      -- to check against: refuse (same rule as quiz publish).
      return jsonb_build_object('ok', false, 'error', 'doctor_identity_required');
    else
      v_doc := public.tim_fix23_doctor_identity(btrim(p_code));
      if v_doc is not null then v_kind := 'doctor'; end if;
    end if;
  end if;
  if v_kind = '' then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  v_nozero := ltrim(v_norm, '0');
  if v_nozero = '' then v_nozero := '0'; end if;
  select count(*) into v_count from public.tim_students s
   where s.reg_id in (v_norm, v_nozero);
  if v_count = 0 then
    return jsonb_build_object('ok', true, 'found', false);
  end if;
  if v_count > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
  end if;
  select s.reg_id, s.name, s.group_name, s.theo_group, s.prac_group,
         s.batch, s.gender, s.active
    into v_row
    from public.tim_students s
   where s.reg_id in (v_norm, v_nozero)
   limit 1;
  if v_kind = 'doctor' then
    v_scopes := public.tim_fix23_doctor_ann_scopes(btrim(p_code));
    v_prac := coalesce(public.tim_fix23_prac_int(v_row.prac_group),
                       public.tim_fix23_prac_int(v_row.group_name));
    v_theo := public.tim_fix23_gender_theo(v_row.gender);
    if v_theo = '' then
      v_theo := case
        when coalesce(v_row.theo_group, '') ilike '%Group B%'
             or btrim(coalesce(v_row.theo_group, '')) = 'B'
             or coalesce(v_row.theo_group, '') ilike '%العيال%' then 'B'
        when coalesce(v_row.theo_group, '') ilike '%Group A%'
             or btrim(coalesce(v_row.theo_group, '')) = 'A'
             or coalesce(v_row.theo_group, '') ilike '%البنات%' then 'A'
        else '' end;
    end if;
    if not (
      (v_prac is not null and coalesce(v_scopes -> 'prac', '[]'::jsonb) @> to_jsonb(v_prac))
      or (v_theo in ('A', 'B') and coalesce(v_scopes -> 'theo', '[]'::jsonb) @> to_jsonb(v_theo))
    ) then
      -- Masked: indistinguishable from a nonexistent number.
      return jsonb_build_object('ok', true, 'found', false);
    end if;
  end if;
  return jsonb_build_object('ok', true, 'found', true,
    'student', jsonb_build_object(
      'reg_id', v_row.reg_id, 'name', v_row.name,
      'group_name', v_row.group_name, 'theo_group', v_row.theo_group,
      'prac_group', v_row.prac_group, 'batch', v_row.batch,
      'gender', v_row.gender, 'active', v_row.active));
end;
$$;
grant execute on function public.tim_lookup_student_by_reg_id(text, text)
  to anon, authenticated;

-- Verification (read-only): bogus code refused; empty reg refused.
select public.tim_lookup_student_by_reg_id('00000000', 'bogus-code-fix24')
         as lookup_bogus_expect_auth,
       public.tim_lookup_student_by_reg_id('', 'bogus-code-fix24')
         as lookup_empty_expect_reg_required;
