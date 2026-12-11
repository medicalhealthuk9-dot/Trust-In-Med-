-- =====================================================================
-- TRUST IN MED — FIX 20 (SQL #29): schedule gender fold + official-row
-- fallback so per-group schedules actually reach students.
-- File: tim_fix20_schedule_gender.sql — RUN ONCE. Safe to re-run.
--
-- CLOUD EVIDENCE (read-only check 2026-12-11 15:42 +03):
-- tim_published_schedule holds exactly ONE row: id='official',
-- published_by='Super Admin', updated 2026-12-07 21:18 UTC, payload
-- 24,535 chars carrying the per-group prac/theo grids. NO per-scope
-- fragment rows (sched-theo-A/B, sched-prac-*) were EVER published.
-- The three schedule readers below only read fragments, so today
-- every student sees «لم يتم نشر الجدول بعد» even though the schedule
-- exists in the cloud.
--
-- WHAT THIS FILE DOES (4 functions, nothing else):
--  1. tim_roster_theo_letter — gender compared after folding
--     (أإآ->ا, ى->ي, ة->ه): the cloud stores 'انثى' with a bare alif,
--     the old strict 'أنثى' test never matched. Still fail-closed
--     ('') when undetermined. Signature unchanged, so every caller
--     (tim_my_student_scopes, lecture scoping, attendance) benefits.
--  2-4. tim_get_schedule_for_me_jwt / tim_get_my_schedule /
--     tim_get_schedule_for_me — bodies verbatim from their live
--     sources (tim_accounts_fix2.sql / tim_my_schedule_lecture_
--     files.sql / tim_schedule_for_me_fix.sql) plus ONE fallback
--     block: when the student's fragment row is missing, serve ONLY
--     his own group filtered SERVER-SIDE from the 'official'
--     payload. The whole payload never leaves the server; another
--     group's schedule is never returned. Published fragments win
--     over the fallback. The JWT reader also drops its else-'A'
--     default (an unknown-gender boy was handed the girls' Theory A)
--     and resolves theo through the folded helper.
--
-- AFTER THIS RUNS: students immediately see their own group schedule
-- from the existing official payload — no re-publish needed for the
-- 2026-12-07 schedule. For FUTURE schedule changes the Rep/Admin/SA
-- should still publish from inside the app (publish modal -> his
-- scopes); fragments then take over automatically.
-- =====================================================================

-- ---- 1) Folded gender -> theory letter (fail closed) -----------------
create or replace function public.tim_roster_theo_letter(
  p_theo_group text, p_prac_group int, p_gender text
)
returns text
language sql immutable
as $$
  select case
    when coalesce(p_theo_group, '') ilike '%Group B%' or coalesce(p_theo_group, '') = 'B'
         or coalesce(p_theo_group, '') ilike '%العيال%' then 'B'
    when coalesce(p_theo_group, '') ilike '%Group A%' or coalesce(p_theo_group, '') = 'A'
         or coalesce(p_theo_group, '') ilike '%البنات%' then 'A'
    when translate(lower(btrim(coalesce(p_gender, ''))), 'أإآىة', 'ااايه') in ('ذكر', 'm', 'male') then 'B'
    when translate(lower(btrim(coalesce(p_gender, ''))), 'أإآىة', 'ااايه') in ('انثي', 'f', 'female') then 'A'
    when p_prac_group between 1 and 9 then 'A'
    when p_prac_group between 10 and 19 then 'B'
    else ''
  end;
$$;

-- ---- 2) JWT reader (Google student) ----------------------------------
create or replace function public.tim_get_schedule_for_me_jwt()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_reg text;
  v_row record;
  v_prac int;
  v_theo text;
  v_prac_payload jsonb := '[]'::jsonb;
  v_theo_payload jsonb := '{}'::jsonb;
  v_at timestamptz := null;
begin
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  select g.linked_student_id into v_reg
    from public.tim_google_users g
   where lower(g.email) = lower(v_email) limit 1;
  if v_reg is null or btrim(v_reg) = '' then
    return jsonb_build_object('ok', false, 'error', 'unknown student', 'prac', '[]'::jsonb, 'theo', '{}'::jsonb);
  end if;
  select reg_id, prac_group, theo_group, gender into v_row
    from public.tim_students
   where reg_id = btrim(v_reg) limit 1;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'unknown student', 'prac', '[]'::jsonb, 'theo', '{}'::jsonb);
  end if;
  -- prac_group is TEXT in tim_students ('17', '05', ...). A bare
  -- `prac_group between 1 and 19` is a hard 42883 error (there is no
  -- text >= integer operator) — it raised for EVERY known student.
  -- Parse the digits first, then range-check the number.
  v_prac := null;
  if v_row.prac_group is not null
     and length(btrim(v_row.prac_group)) between 1 and 2
     and btrim(v_row.prac_group) ~ '^[0-9]+$'
     and btrim(v_row.prac_group)::int between 1 and 19 then
    v_prac := btrim(v_row.prac_group)::int;
  end if;
  -- FIX 20 (S3): folded gender via tim_roster_theo_letter; the old
  -- strict 'أنثى' test missed the cloud's bare-alif 'انثى' and the
  -- else-'A' default handed an unknown boy the GIRLS' schedule.
  v_theo := public.tim_roster_theo_letter(v_row.theo_group, v_prac, v_row.gender);
  if v_prac is not null then
    select payload, updated_at into v_prac_payload, v_at
      from public.tim_published_schedule
     where id = 'sched-prac-' || v_prac;
    if not found then
      v_prac_payload := '[]'::jsonb;
    else
      v_prac_payload := coalesce(v_prac_payload -> 'prac', '[]'::jsonb);
    end if;
  end if;
  if v_theo = 'A' or v_theo = 'B' then
    declare
      v_t jsonb;
      v_t_at timestamptz;
    begin
      select payload, updated_at into v_t, v_t_at
        from public.tim_published_schedule
       where id = 'sched-theo-' || v_theo;
      if found then
        v_theo_payload := jsonb_build_object(v_theo, coalesce(v_t -> 'theo' -> v_theo, '{}'::jsonb));
        if v_t_at is not null and (v_at is null or v_t_at > v_at) then v_at := v_t_at; end if;
      end if;
    end;
  end if;

  -- FIX 20 (S5): official-row fallback. Cloud evidence 2026-12-11:
  -- tim_published_schedule holds ONLY the 'official' row (2026-12-07)
  -- whose payload carries the per-group prac/theo grids; per-scope
  -- fragments were never published, so every student saw «لم يتم نشر
  -- الجدول بعد». When a fragment is missing, serve ONLY this
  -- student's own group filtered server-side from 'official' — the
  -- whole payload never leaves the server. Once fragments are
  -- published they win (this block only fills empty parts).
  if (v_prac_payload = '[]'::jsonb or v_theo_payload = '{}'::jsonb) then
    declare
      v_off jsonb;
      v_off_at timestamptz;
      v_grp jsonb;
    begin
      select payload, updated_at into v_off, v_off_at
        from public.tim_published_schedule where id = 'official';
      if found and v_off is not null then
        if v_prac is not null and v_prac_payload = '[]'::jsonb
           and jsonb_typeof(v_off -> 'prac') = 'array' then
          select g into v_grp from jsonb_array_elements(v_off -> 'prac') g
           where (g ->> 'id') ~ '^[0-9]+$' and (g ->> 'id')::int = v_prac
           limit 1;
          if v_grp is not null then
            v_prac_payload := jsonb_build_array(v_grp);
            if v_off_at is not null and (v_at is null or v_off_at > v_at) then v_at := v_off_at; end if;
          end if;
        end if;
        if (v_theo = 'A' or v_theo = 'B') and v_theo_payload = '{}'::jsonb
           and jsonb_typeof(v_off -> 'theo' -> v_theo) = 'object' then
          v_theo_payload := jsonb_build_object(v_theo, v_off -> 'theo' -> v_theo);
          if v_off_at is not null and (v_at is null or v_off_at > v_at) then v_at := v_off_at; end if;
        end if;
      end if;
    end;
  end if;
  return jsonb_build_object(
    'ok', true,
    'reg_id', v_row.reg_id,
    'prac', v_prac_payload,
    'theo', v_theo_payload,
    'publishedAt', v_at
  );
end;
$$;
grant execute on function public.tim_get_schedule_for_me_jwt() to anon, authenticated;

-- ---- 3) Code-proven reader (personal code) ---------------------------
create or replace function public.tim_get_my_schedule(
  p_reg_id text,
  p_code   text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_scopes jsonb;
  v_prac int;
  v_theo text;
  v_prac_payload jsonb := '[]'::jsonb;
  v_theo_payload jsonb := '{}'::jsonb;
  v_at timestamptz := null;
begin
  if not public.tim_my_student_allowed(p_reg_id, p_code) then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  v_scopes := public.tim_my_student_scopes(p_reg_id);
  if not coalesce((v_scopes ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'unknown student', 'prac', '[]'::jsonb, 'theo', '{}'::jsonb);
  end if;
  v_prac := (v_scopes ->> 'prac')::int;
  v_theo := v_scopes ->> 'theo';
  if v_prac is not null then
    select payload, updated_at into v_prac_payload, v_at
      from public.tim_published_schedule
     where id = 'sched-prac-' || v_prac;
    if not found then
      v_prac_payload := '[]'::jsonb;
    else
      v_prac_payload := coalesce(v_prac_payload -> 'prac', '[]'::jsonb);
    end if;
  end if;
  if v_theo = 'A' or v_theo = 'B' then
    declare
      v_t jsonb;
      v_t_at timestamptz;
    begin
      select payload, updated_at into v_t, v_t_at
        from public.tim_published_schedule
       where id = 'sched-theo-' || v_theo;
      if found then
        v_theo_payload := jsonb_build_object(v_theo, coalesce(v_t -> 'theo' -> v_theo, '{}'::jsonb));
        if v_t_at is not null and (v_at is null or v_t_at > v_at) then v_at := v_t_at; end if;
      end if;
    end;
  end if;

  -- FIX 20 (S5): official-row fallback. Cloud evidence 2026-12-11:
  -- tim_published_schedule holds ONLY the 'official' row (2026-12-07)
  -- whose payload carries the per-group prac/theo grids; per-scope
  -- fragments were never published, so every student saw «لم يتم نشر
  -- الجدول بعد». When a fragment is missing, serve ONLY this
  -- student's own group filtered server-side from 'official' — the
  -- whole payload never leaves the server. Once fragments are
  -- published they win (this block only fills empty parts).
  if (v_prac_payload = '[]'::jsonb or v_theo_payload = '{}'::jsonb) then
    declare
      v_off jsonb;
      v_off_at timestamptz;
      v_grp jsonb;
    begin
      select payload, updated_at into v_off, v_off_at
        from public.tim_published_schedule where id = 'official';
      if found and v_off is not null then
        if v_prac is not null and v_prac_payload = '[]'::jsonb
           and jsonb_typeof(v_off -> 'prac') = 'array' then
          select g into v_grp from jsonb_array_elements(v_off -> 'prac') g
           where (g ->> 'id') ~ '^[0-9]+$' and (g ->> 'id')::int = v_prac
           limit 1;
          if v_grp is not null then
            v_prac_payload := jsonb_build_array(v_grp);
            if v_off_at is not null and (v_at is null or v_off_at > v_at) then v_at := v_off_at; end if;
          end if;
        end if;
        if (v_theo = 'A' or v_theo = 'B') and v_theo_payload = '{}'::jsonb
           and jsonb_typeof(v_off -> 'theo' -> v_theo) = 'object' then
          v_theo_payload := jsonb_build_object(v_theo, v_off -> 'theo' -> v_theo);
          if v_off_at is not null and (v_at is null or v_off_at > v_at) then v_at := v_off_at; end if;
        end if;
      end if;
    end;
  end if;
  return jsonb_build_object(
    'ok', true,
    'reg_id', v_scopes ->> 'reg_id',
    'prac', v_prac_payload,
    'theo', v_theo_payload,
    'publishedAt', v_at
  );
end;
$$;
grant execute on function public.tim_get_my_schedule(text, text) to anon, authenticated;

-- ---- 4) SA/Admin code reader -----------------------------------------
create or replace function public.tim_get_schedule_for_me(
  p_code   text,
  p_reg_id text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row record;
  v_prac int;
  v_theo text;
  v_prac_payload jsonb := '[]'::jsonb;
  v_theo_payload jsonb := '{}'::jsonb;
  v_at timestamptz := null;
  v_norm text;
  v_norm_nozero text;
  v_role text;
begin
  v_role := public.tim_code_role94(p_code);
  if v_role is null then
    return jsonb_build_object('ok', false, 'error', 'invalid access code');
  end if;
  -- PHASE2-D (B5): the code path serves SA/Admin callers only (panel
  -- use). A Student/Doctor code asking for any reg_id is refused —
  -- students read their own schedule via the JWT reader or the
  -- code-proven tim_get_my_schedule.
  if v_role not in ('superadmin', 'admin') then
    return jsonb_build_object('ok', false, 'error', 'admin code required', 'prac', '[]'::jsonb, 'theo', '{}'::jsonb);
  end if;
  if p_reg_id is null or length(trim(p_reg_id)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'a registration number is required', 'prac', '[]'::jsonb, 'theo', '{}'::jsonb);
  end if;
  v_norm := trim(p_reg_id);
  v_norm_nozero := ltrim(v_norm, '0');
  if v_norm_nozero = '' then v_norm_nozero := '0'; end if;
  -- Cloud roster lookup (exact, then leading-zero tolerant).
  select reg_id, prac_group, theo_group, gender into v_row
    from public.tim_students
   where reg_id = v_norm
   limit 1;
  if not found then
    select reg_id, prac_group, theo_group, gender into v_row
      from public.tim_students
     where reg_id = v_norm_nozero
     limit 1;
  end if;
  if not found then
    -- FAIL CLOSED: unknown student gets an explicit refusal and no
    -- schedule — never group 1, never group A, never any group.
    return jsonb_build_object('ok', false, 'error', 'unknown student', 'prac', '[]'::jsonb, 'theo', '{}'::jsonb);
  end if;
  -- FIX (2026-12-09): prac_group is TEXT. A bare
  -- `prac_group between 1 and 19` is error 42883 for every known
  -- student. Parse the digits first, then range-check the number.
  v_prac := null;
  if v_row.prac_group is not null
     and length(btrim(v_row.prac_group)) between 1 and 2
     and btrim(v_row.prac_group) ~ '^[0-9]+$'
     and btrim(v_row.prac_group)::int between 1 and 19 then
    v_prac := btrim(v_row.prac_group)::int;
  end if;
  v_theo := public.tim_roster_theo_letter(v_row.theo_group, v_prac, v_row.gender);
  -- Fetch ONLY the student's own scope rows.
  if v_prac is not null then
    select payload, updated_at into v_prac_payload, v_at
      from public.tim_published_schedule
     where id = 'sched-prac-' || v_prac;
    if not found then
      v_prac_payload := '[]'::jsonb;
    else
      v_prac_payload := coalesce(v_prac_payload -> 'prac', '[]'::jsonb);
    end if;
  end if;
  if v_theo = 'A' or v_theo = 'B' then
    declare
      v_t jsonb;
      v_t_at timestamptz;
    begin
      select payload, updated_at into v_t, v_t_at
        from public.tim_published_schedule
       where id = 'sched-theo-' || v_theo;
      if found then
        v_theo_payload := jsonb_build_object(v_theo, coalesce(v_t -> 'theo' -> v_theo, '{}'::jsonb));
        if v_t_at is not null and (v_at is null or v_t_at > v_at) then v_at := v_t_at; end if;
      end if;
    end;
  end if;

  -- FIX 20 (S5): official-row fallback. Cloud evidence 2026-12-11:
  -- tim_published_schedule holds ONLY the 'official' row (2026-12-07)
  -- whose payload carries the per-group prac/theo grids; per-scope
  -- fragments were never published, so every student saw «لم يتم نشر
  -- الجدول بعد». When a fragment is missing, serve ONLY this
  -- student's own group filtered server-side from 'official' — the
  -- whole payload never leaves the server. Once fragments are
  -- published they win (this block only fills empty parts).
  if (v_prac_payload = '[]'::jsonb or v_theo_payload = '{}'::jsonb) then
    declare
      v_off jsonb;
      v_off_at timestamptz;
      v_grp jsonb;
    begin
      select payload, updated_at into v_off, v_off_at
        from public.tim_published_schedule where id = 'official';
      if found and v_off is not null then
        if v_prac is not null and v_prac_payload = '[]'::jsonb
           and jsonb_typeof(v_off -> 'prac') = 'array' then
          select g into v_grp from jsonb_array_elements(v_off -> 'prac') g
           where (g ->> 'id') ~ '^[0-9]+$' and (g ->> 'id')::int = v_prac
           limit 1;
          if v_grp is not null then
            v_prac_payload := jsonb_build_array(v_grp);
            if v_off_at is not null and (v_at is null or v_off_at > v_at) then v_at := v_off_at; end if;
          end if;
        end if;
        if (v_theo = 'A' or v_theo = 'B') and v_theo_payload = '{}'::jsonb
           and jsonb_typeof(v_off -> 'theo' -> v_theo) = 'object' then
          v_theo_payload := jsonb_build_object(v_theo, v_off -> 'theo' -> v_theo);
          if v_off_at is not null and (v_at is null or v_off_at > v_at) then v_at := v_off_at; end if;
        end if;
      end if;
    end;
  end if;
  return jsonb_build_object(
    'ok', true,
    'reg_id', v_row.reg_id,
    'prac', v_prac_payload,
    'theo', v_theo_payload,
    'publishedAt', v_at
  );
end;
$$;
grant execute on function public.tim_get_schedule_for_me(text, text) to anon, authenticated;

-- ---- Verification (read-only) ----------------------------------------
-- Expect: 4 rows. tim_roster_theo_letter folded checks must return
-- A / B / A / '' respectively in the second SELECT.
select p.proname, pg_get_function_identity_arguments(p.oid) as args
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and p.proname in ('tim_roster_theo_letter', 'tim_get_schedule_for_me_jwt',
                     'tim_get_my_schedule', 'tim_get_schedule_for_me')
 order by p.proname;

select public.tim_roster_theo_letter(null, null, 'انثى') as bare_alif_girl_expect_a,
       public.tim_roster_theo_letter(null, null, 'ذكر')  as boy_expect_b,
       public.tim_roster_theo_letter(null, 17, null)     as prac17_expect_b,
       public.tim_roster_theo_letter(null, null, null)   as unknown_expect_empty;
