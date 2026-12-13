-- =====================================================================
-- TRUST IN MED — Bundle B2 (SQL #46): Rep «اليوم لمجموعتي» board.
-- Parent runs AFTER #45. This worker did NOT run it.
--
-- tim_b2_rep_today(p_code): Representative ONLY, with a proven
-- gender scope (boys = theo B + prac 10-19, girls = theo A +
-- prac 1-9). Scopeless Rep, other roles, bogus/empty/null are
-- refused (NULL-gate safe). EVERYTHING returned is scoped to the
-- caller's gender on the server: own published schedule payloads
-- (+ which own scopes are missing = pending publishes), recent
-- lecture files targeting own groups or ملزمة (ALL), attendance
-- sheets of own groups (today + recent), and the absence chase
-- list: own students under 75% attendance across held sheets
-- (attended/held from sheet payload regIds; held = sheets for
-- the student's theo letter or prac group; no held sheets = not
-- listed, never a fake 0%). Consistency-closed rows (#41) are
-- excluded by tim_fix23_student_gender_scope. Read-only.
-- =====================================================================

create or replace function public.tim_b2_rep_today(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_scope text := coalesce(v_actor ->> 'scope', '');
  v_theo text;
  v_lo int;
  v_hi int;
  v_own_scopes text[];
  v_missing text[];
begin
  if coalesce(v_actor ->> 'kind', '') <> 'rep' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_scope not in ('boys', 'girls') then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
  end if;
  v_theo := case when v_scope = 'boys' then 'B' else 'A' end;
  v_lo := case when v_scope = 'boys' then 10 else 1 end;
  v_hi := case when v_scope = 'boys' then 19 else 9 end;
  v_own_scopes := array['sched-theo-' || v_theo] ||
    (select array_agg('sched-prac-' || g order by g)
       from generate_series(v_lo, v_hi) g);

  select coalesce(array_agg(s order by s), '{}') into v_missing
    from unnest(v_own_scopes) s
   where not exists (select 1 from public.tim_published_schedule p
                      where p.id = s);

  return jsonb_build_object(
    'ok', true,
    'scope', v_scope,
    'theo', v_theo,
    'server_time', now(),
    'students', (select count(*) from public.tim_students s
                  where public.tim_fix23_student_gender_scope(s.reg_id) = v_scope),
    'published', (select coalesce(jsonb_agg(jsonb_build_object(
        'scope', p.id, 'updated_at', p.updated_at, 'payload', p.payload)
        order by p.id), '[]'::jsonb)
      from public.tim_published_schedule p where p.id = any (v_own_scopes)),
    'missing_scopes', to_jsonb(coalesce(v_missing, '{}')),
    'lectures_recent', (select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      from (select jsonb_build_object(
              'id', f.id, 'subject', f.subject, 'title', f.title,
              'doctor_name', f.doctor_name, 'target_group', f.target_group,
              'target_date', f.target_date, 'created_at', f.created_at) as row_json,
            f.created_at
        from public.tim_lecture_files f
       where f.created_at > now() - interval '7 days'
         and (public.tim_fx1_target_keys(f.target_group) && array['ALL', v_theo]
              or exists (select 1
                           from unnest(public.tim_fx1_target_keys(f.target_group)) k
                          where k ~ '^[0-9]{1,2}$' and k::int between v_lo and v_hi))
       order by f.created_at desc limit 20) s),
    'sheets_today', (select count(*) from public.tim_attendance_sheets sh
      where sh.session_date = (now() at time zone 'Asia/Aden')::date
        and ((sh.kind = 'theo' and sh.grp = v_theo)
          or (sh.kind = 'prac' and sh.grp ~ '^[0-9]{1,2}$'
              and sh.grp::int between v_lo and v_hi))),
    'sheets_recent', (select coalesce(jsonb_agg(row_json order by session_date desc), '[]'::jsonb)
      from (select jsonb_build_object(
              'subject', sh.subject, 'kind', sh.kind, 'grp', sh.grp,
              'lecture_key', sh.lecture_key, 'session_date', sh.session_date,
              'present', case when jsonb_typeof(sh.payload -> 'present') = 'array'
                              then jsonb_array_length(sh.payload -> 'present') else 0 end,
              'absent', case when jsonb_typeof(sh.payload -> 'absent') = 'array'
                             then jsonb_array_length(sh.payload -> 'absent') else 0 end)
              as row_json,
            sh.session_date
        from public.tim_attendance_sheets sh
       where (sh.kind = 'theo' and sh.grp = v_theo)
          or (sh.kind = 'prac' and sh.grp ~ '^[0-9]{1,2}$'
              and sh.grp::int between v_lo and v_hi)
       order by sh.session_date desc, sh.updated_at desc limit 15) s),
    'chase', (select coalesce(jsonb_agg(row_json order by pct, name), '[]'::jsonb)
      from (select jsonb_build_object(
              'name', st.name, 'reg_id', st.reg_id,
              'prac', public.tim_fix23_prac_int(st.prac_group),
              'held', agg.held, 'attended', agg.attended) as row_json,
            (agg.attended::numeric / agg.held) as pct,
            st.name
        from public.tim_students st
        join lateral (
          select count(*) as held,
                 count(*) filter (where exists (
                   select 1 from jsonb_each_text(
                     coalesce(sh.payload -> 'regIds', '{}'::jsonb)) e
                    where e.value = st.reg_id
                      and coalesce(sh.payload -> 'present', '[]'::jsonb)
                          @> to_jsonb(e.key))) as attended
            from public.tim_attendance_sheets sh
           where (sh.kind = 'theo' and sh.grp = v_theo)
              or (sh.kind = 'prac'
                  and sh.grp = public.tim_fix23_prac_int(st.prac_group)::text)
        ) agg on agg.held > 0
       where public.tim_fix23_student_gender_scope(st.reg_id) = v_scope
         and agg.attended::numeric / agg.held < 0.75
       order by pct, st.name limit 50) s));
end;
$$;
grant execute on function public.tim_b2_rep_today(text) to anon, authenticated;

-- =====================================================================
-- Verification (read-only; dummy credentials only):
-- bogus / empty / null must answer forbidden, never scoped data.
-- =====================================================================
select 'b2 bogus refused' as check_name,
       public.tim_b2_rep_today('bogus-dummy-code') ->> 'error' as result
union all
select 'b2 empty refused', public.tim_b2_rep_today('') ->> 'error'
union all
select 'b2 null refused', public.tim_b2_rep_today(null) ->> 'error';
