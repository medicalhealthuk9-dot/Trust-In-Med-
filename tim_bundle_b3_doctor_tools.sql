-- =====================================================================
-- TRUST IN MED — Bundle B3 (SQL #47): doctor tools.
-- Parent runs AFTER #46. This worker did NOT run it.
--
-- tim_b3_doctor_timeline(p_code): BOUND doctor only (actor kind
-- 'doctor' — job-number/personal/Google identity; the shared
-- Doctor code kind 'doctor-shared' is refused, it proves no
-- identity). Returns HIS lecture files (uploaded_by_email = his
-- email or doctor_name = his name) newest first with aggregate
-- open counts (no per-student data; unique devices are NOT
-- stored by tim_lecture_opens, so unique_devices is null —
-- honest unknown, never invented), plus HIS attendance sheets
-- (saved_by_email/name) as clone sources.
--
-- tim_b3_clone_draft(p_code, p_sheet_id, p_mode): read-only
-- draft builder for smart attendance. Mode 'structure' (roster
-- only, nobody marked) or 'absent_yesterday' (source sheet's
-- absent keys pre-marked). Writes NOTHING: the doctor completes
-- marks in the app and saves through the existing
-- tim_save_attendance, so completeness + lock rules (doctor
-- locked on any saved sheet) apply unchanged. Source sheet must
-- be his (saved by him, or his subject + assigned group).
-- Bogus/empty/null/shared-code refused (NULL-gate safe).
-- =====================================================================

create or replace function public.tim_b3_doctor_timeline(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_email text := lower(coalesce(v_actor ->> 'email', ''));
  v_name text := btrim(coalesce(v_actor ->> 'name', ''));
begin
  if coalesce(v_actor ->> 'kind', '') <> 'doctor' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_email = '' and v_name = '' then
    return jsonb_build_object('ok', false, 'error', 'doctor_identity_required');
  end if;
  return jsonb_build_object(
    'ok', true,
    'doctor', jsonb_build_object('name', v_name, 'email', v_email),
    'lectures', (select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      from (select jsonb_build_object(
              'id', f.id, 'subject', f.subject, 'title', f.title,
              'target_group', f.target_group, 'target_date', f.target_date,
              'created_at', f.created_at,
              'expired', f.created_at < now() - interval '48 hours',
              'opens', (select count(*) from public.tim_lecture_opens o
                         where o.file_id = f.id::text),
              'unique_devices', null) as row_json,
            f.created_at
        from public.tim_lecture_files f
       where (v_email <> '' and lower(coalesce(f.uploaded_by_email, '')) = v_email)
          or (v_name <> '' and btrim(coalesce(f.doctor_name, '')) = v_name)
       order by f.created_at desc limit 50) s),
    'sheets', (select coalesce(jsonb_agg(row_json order by session_date desc), '[]'::jsonb)
      from (select jsonb_build_object(
              'id', sh.id, 'subject', sh.subject, 'kind', sh.kind,
              'grp', sh.grp, 'lecture_key', sh.lecture_key,
              'session_date', sh.session_date,
              'present', case when jsonb_typeof(sh.payload -> 'present') = 'array'
                              then jsonb_array_length(sh.payload -> 'present') else 0 end,
              'absent', case when jsonb_typeof(sh.payload -> 'absent') = 'array'
                             then jsonb_array_length(sh.payload -> 'absent') else 0 end)
              as row_json,
            sh.session_date
        from public.tim_attendance_sheets sh
       where (v_email <> '' and lower(coalesce(sh.saved_by_email, '')) = v_email)
          or (v_name <> '' and btrim(coalesce(sh.saved_by_name, '')) = v_name)
       order by sh.session_date desc, sh.updated_at desc limit 30) s));
end;
$$;
grant execute on function public.tim_b3_doctor_timeline(text) to anon, authenticated;

create or replace function public.tim_b3_clone_draft(
  p_code text, p_sheet_id uuid, p_mode text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_email text := lower(coalesce(v_actor ->> 'email', ''));
  v_name text := btrim(coalesce(v_actor ->> 'name', ''));
  v_mode text := coalesce(nullif(btrim(coalesce(p_mode, '')), ''), 'structure');
  sh record;
  v_mine boolean;
begin
  if coalesce(v_actor ->> 'kind', '') <> 'doctor' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_mode not in ('structure', 'absent_yesterday') then
    return jsonb_build_object('ok', false, 'error', 'bad_mode');
  end if;
  if p_sheet_id is null then
    return jsonb_build_object('ok', false, 'error', 'sheet_required');
  end if;
  select * into sh from public.tim_attendance_sheets where id = p_sheet_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'sheet_not_found');
  end if;
  v_mine := (v_email <> '' and lower(coalesce(sh.saved_by_email, '')) = v_email)
         or (v_name <> '' and btrim(coalesce(sh.saved_by_name, '')) = v_name);
  if not coalesce(v_mine, false) then
    -- Or: his assigned subject + assigned group (doctor account row).
    select exists (
      select 1 from public.tim_doctor_accounts d
       where coalesce(d.active, true)
         and ((v_email <> '' and lower(coalesce(d.email, '')) = v_email)
           or (v_name <> '' and btrim(coalesce(d.name, '')) = v_name))
         and exists (select 1 from jsonb_array_elements_text(
                       coalesce(d.subjects, '[]'::jsonb)) s
                      where lower(btrim(s)) = lower(btrim(sh.subject)))
         and ((sh.kind = 'prac' and public.tim_fix22_parse_prac_groups(
                 coalesce(d.prac_group, '')) @> to_jsonb(sh.grp))
           or (sh.kind = 'theo' and public.tim_fix22_parse_theo_groups(
                 coalesce(d.theo_groups, '')) @> to_jsonb(sh.grp)))
    ) into v_mine;
  end if;
  if not coalesce(v_mine, false) then
    return jsonb_build_object('ok', false, 'error', 'sheet_not_yours');
  end if;
  return jsonb_build_object(
    'ok', true,
    'mode', v_mode,
    'source', jsonb_build_object(
      'id', sh.id, 'subject', sh.subject, 'kind', sh.kind, 'grp', sh.grp,
      'lecture_key', sh.lecture_key, 'session_date', sh.session_date),
    'absent_keys', case when v_mode = 'absent_yesterday'
                        then coalesce(sh.payload -> 'absent', '[]'::jsonb)
                        else '[]'::jsonb end,
    'roster', (select coalesce(jsonb_agg(row_json order by prac, name), '[]'::jsonb)
      from (select jsonb_build_object(
              'key', 'g' || public.tim_fix23_prac_int(st.prac_group)::text
                     || '|' || st.name,
              'name', st.name, 'reg_id', st.reg_id,
              'prac', public.tim_fix23_prac_int(st.prac_group)) as row_json,
            public.tim_fix23_prac_int(st.prac_group) as prac,
            st.name
        from public.tim_students st
       where public.tim_fix23_prac_int(st.prac_group) is not null
         and ((sh.kind = 'prac'
               and public.tim_fix23_prac_int(st.prac_group)::text = sh.grp)
           or (sh.kind = 'theo'
               and public.tim_fix22_theo_letter(st.theo_group,
                     public.tim_fix23_prac_int(st.prac_group),
                     st.gender) = sh.grp))
       order by prac, st.name) s));
end;
$$;
grant execute on function public.tim_b3_clone_draft(text, uuid, text) to anon, authenticated;

-- =====================================================================
-- Verification (read-only; dummy credentials only):
-- bogus / empty / null must answer forbidden on both RPCs.
-- =====================================================================
select 'b3 timeline bogus refused' as check_name,
       public.tim_b3_doctor_timeline('bogus-dummy-code') ->> 'error' as result
union all
select 'b3 timeline empty refused', public.tim_b3_doctor_timeline('') ->> 'error'
union all
select 'b3 timeline null refused', public.tim_b3_doctor_timeline(null) ->> 'error'
union all
select 'b3 clone bogus refused',
       public.tim_b3_clone_draft('bogus-dummy-code', null, 'structure') ->> 'error'
union all
select 'b3 clone null refused',
       public.tim_b3_clone_draft(null, null, null) ->> 'error';
