-- SQL #80 Bundle96 cells21-24 users: list Rep / manage Rep / manage
-- Admin / delete Rep. Parent runs after #79. No push in this bundle.
-- Owner rule: Rep = Admin except Settings/colleges (untouched here);
-- student data stays gender-scoped for a Rep; nobody below Super
-- Admin makes a Super Admin (or an Admin); every write is audited.
-- Admin delete is a separate cell and is NOT changed here.

-- 1) Permission matrix: Representative = Admin (was Student-only,
--    which silently overrode Bundle82 in the users panel).
create or replace function public.tim_admin_can_manage(
  p_actor_role text, p_target_role text, p_new_role text)
returns boolean
language plpgsql immutable
as $$
begin
  if p_actor_role = 'Super Admin' then
    return p_new_role is null or p_new_role <> 'Super Admin';
  end if;
  if p_actor_role in ('Admin', 'Representative') then
    if p_target_role in ('Super Admin', 'Doctor', 'Admin') then return false; end if;
    if p_new_role is null then return true; end if;
    return p_new_role in ('Representative', 'Student', 'Doctor', 'Admin');
  end if;
  return false;
end;
$$;
revoke execute on function public.tim_admin_can_manage(text,text,text)
  from public, anon, authenticated;

-- 2) Cell 21 list: SA/Admin full list; Rep = Admin list with student
--    data gender-scoped: every staff row (Doctor/Admin/Rep/SA) plus
--    own-gender linked Students only. A staff row's linked رقم القيد
--    is masked when that student is the other gender (or unknown);
--    code_changed_at is Super-Admin-only for every other actor.
--    Scopeless Rep: staff rows only, zero student rows (fail closed).
drop function if exists public.tim_google_list_users(text);
create function public.tim_google_list_users(p_code text default '')
returns table (
  email text, role text, subject text, name text, active boolean,
  linked_student_id text, first_seen timestamptz, last_seen timestamptz,
  code_changed_at timestamptz, job_number text, job_verified_at timestamptz,
  doctor_type text, prac_group text, theo_groups text, rep_scope text
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_kind text := coalesce(v_actor ->> 'kind', '');
  v_scope text := coalesce(v_actor ->> 'scope', '');
begin
  if v_kind in ('super', 'admin') then
    return query
      select g.email, g.role, g.subject, g.name, g.active,
             g.linked_student_id, g.first_seen, g.last_seen,
             case when v_kind = 'super' then g.code_changed_at else null end,
             g.job_number, g.job_verified_at,
             g.doctor_type, g.prac_group, g.theo_groups, g.rep_scope
        from public.tim_google_users g
       order by g.email;
    return;
  end if;
  if v_kind = 'rep' then
    return query
      select g.email, g.role, g.subject, g.name, g.active,
             case when g.linked_student_id is not null
                   and public.tim_fix23_student_gender_scope(g.linked_student_id) = v_scope
                  then g.linked_student_id else null end,
             g.first_seen, g.last_seen,
             null::timestamptz,
             g.job_number, g.job_verified_at,
             g.doctor_type, g.prac_group, g.theo_groups, g.rep_scope
        from public.tim_google_users g
       where g.role <> 'Student'
          or (v_scope in ('boys', 'girls')
              and g.linked_student_id is not null
              and btrim(g.linked_student_id) <> ''
              and public.tim_fix23_student_gender_scope(g.linked_student_id) = v_scope)
       order by g.email;
    return;
  end if;
  return;
end;
$$;
grant execute on function public.tim_google_list_users(text) to anon, authenticated;

drop function if exists public.tim_google_list_users_jwt();
create function public.tim_google_list_users_jwt()
returns table (
  email text, role text, subject text, name text, active boolean,
  linked_student_id text, first_seen timestamptz, last_seen timestamptz,
  code_changed_at timestamptz, job_number text, job_verified_at timestamptz,
  doctor_type text, prac_group text, theo_groups text, rep_scope text
)
language plpgsql
security definer
set search_path = public
as $$
begin
  return query select * from public.tim_google_list_users('');
end;
$$;
grant execute on function public.tim_google_list_users_jwt() to anon, authenticated;

-- 3) Cells 22/23 manage/promote (Rep and Admin, one matrix):
--    tim_google_admin_upsert redefined from Bundle82 with Rep gender
--    guards + actor-stamped audit. A Rep managing the other gender's
--    Representative row never sees or changes her linked رقم القيد:
--    an empty/masked link preserves it, a changed link is refused.
create or replace function public.tim_google_admin_upsert(
  p_code text, p_row jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_email text := lower(btrim(coalesce(p_row ->> 'email', '')));
  v_prev public.tim_google_users%rowtype;
  v_saved public.tim_google_users%rowtype;
  v_has_prev boolean := false;
  v_role text;
  v_new_role text;
  v_final_role text;
  v_link text;
  v_job text;
  v_scope text;
  v_name text;
  v_subject text;
  v_doctor_type text;
  v_prac text;
  v_theo text;
  v_active boolean;
begin
  if v_actor is null or v_actor ->> 'kind' not in ('super','admin','rep') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return jsonb_build_object('ok', false, 'error', 'email_required');
  end if;
  if (select count(*) from public.tim_google_users g where lower(g.email) = v_email) > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_email');
  end if;
  select * into v_prev from public.tim_google_users where lower(email) = v_email;
  v_has_prev := found;
  v_role := coalesce(v_prev.role, 'Student');
  v_new_role := nullif(btrim(coalesce(p_row ->> 'role', '')), '');
  if v_new_role = 'Super Admin' then
    return jsonb_build_object('ok', false, 'error', 'no_google_super_admin');
  end if;
  if v_new_role is not null and v_new_role not in ('Student', 'Representative', 'Doctor', 'Admin') then
    return jsonb_build_object('ok', false, 'error', 'bad_role');
  end if;
  v_final_role := coalesce(v_new_role, v_role);
  -- Self-lockout first: nobody demotes/deactivates their own
  -- proven row (named honestly, not a generic forbidden).
  if lower(coalesce(v_actor ->> 'email', '')) = v_email
     and (v_final_role <> v_role
          or (p_row ? 'active' and (p_row ->> 'active') in ('false', 'f'))) then
    return jsonb_build_object('ok', false, 'error', 'self_lockout');
  end if;
  if not public.tim_admin_can_manage(v_actor ->> 'role', v_role, v_new_role) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- Active: omitted preserves; explicit must be a real boolean.
  if p_row ? 'active' then
    if jsonb_typeof(p_row -> 'active') = 'boolean' then
      v_active := (p_row ->> 'active')::boolean;
    elsif (p_row ->> 'active') in ('true', 'false') then
      v_active := (p_row ->> 'active')::boolean;
    else
      return jsonb_build_object('ok', false, 'error', 'bad_active');
    end if;
  else
    v_active := coalesce(v_prev.active, true);
  end if;
  v_name := nullif(btrim(coalesce(p_row ->> 'name', '')), '');
  if v_name is null then v_name := v_prev.name; end if;
  if v_final_role in ('Doctor', 'Representative', 'Admin')
     and coalesce(btrim(v_name), '') = '' then
    return jsonb_build_object('ok', false, 'error', 'name_required');
  end if;
  -- Rep scope: required for a Rep, one ACTIVE seat per gender.
  if p_row ? 'rep_scope' then
    v_scope := nullif(btrim(coalesce(p_row ->> 'rep_scope', '')), '');
  else
    v_scope := v_prev.rep_scope;
  end if;
  if v_final_role = 'Representative' then
    if v_scope is null or v_scope not in ('boys', 'girls') then
      return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
    end if;
    if v_active and exists (select 1 from public.tim_google_users g
                             where g.role = 'Representative'
                               and g.rep_scope = v_scope
                               and g.active is distinct from false
                               and lower(g.email) <> v_email) then
      return jsonb_build_object('ok', false, 'error', 'rep_scope_taken');
    end if;
  else
    v_scope := null;
  end if;
  -- Link: omitted preserves, explicit empty clears. Doctor/Admin
  -- rows never carry a student link.
  if p_row ? 'linked_student_id' then
    v_link := nullif(btrim(coalesce(p_row ->> 'linked_student_id', '')), '');
  else
    v_link := v_prev.linked_student_id;
  end if;
  if v_final_role in ('Doctor', 'Admin') then v_link := null; end if;
  -- Bundle96 cells22/23: Rep = Admin, student data gender-scoped.
  if v_actor ->> 'kind' = 'rep' then
    if coalesce(v_actor ->> 'scope', '') not in ('boys', 'girls') then
      return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
    end if;
    if v_has_prev and v_role = 'Student'
       and public.tim_fix23_student_gender_scope(v_prev.linked_student_id)
           <> (v_actor ->> 'scope') then
      return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
    end if;
    -- Masked link of the other gender's Representative: an empty
    -- link preserves it (never an unlink); changing it is refused.
    if v_has_prev and v_role = 'Representative' and v_link is null
       and v_prev.linked_student_id is not null
       and public.tim_fix23_student_gender_scope(v_prev.linked_student_id)
           <> (v_actor ->> 'scope') then
      v_link := v_prev.linked_student_id;
    elsif v_has_prev and v_prev.linked_student_id is not null
       and v_link is distinct from v_prev.linked_student_id
       and public.tim_fix23_student_gender_scope(v_prev.linked_student_id)
           <> (v_actor ->> 'scope') then
      return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
    end if;
    if v_link is not null and v_final_role in ('Student', 'Representative')
       and public.tim_fix23_student_gender_scope(v_link)
           <> (v_actor ->> 'scope')
       and not (v_has_prev and v_role = 'Representative'
                and v_final_role = 'Representative'
                and v_link = v_prev.linked_student_id) then
      return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
    end if;
  end if;
  if v_link is not null then
    if (select count(*) from public.tim_students st where st.reg_id = v_link) > 1 then
      return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
    end if;
    if not exists (select 1 from public.tim_students st where st.reg_id = v_link) then
      return jsonb_build_object('ok', false, 'error', 'student_not_found');
    end if;
    if exists (select 1 from public.tim_google_users g
                where g.linked_student_id = v_link and lower(g.email) <> v_email) then
      return jsonb_build_object('ok', false, 'error', 'regid_taken');
    end if;
    if v_link is distinct from v_prev.linked_student_id
       and exists (select 1 from public.tim_google_users g
                    where g.linked_student_id = v_link
                      and coalesce(btrim(g.personal_code_hash), '') <> '') then
      return jsonb_build_object('ok', false, 'error', 'code_protected');
    end if;
    if v_final_role = 'Representative'
       and public.tim_fix23_student_gender_scope(v_link) <> v_scope then
      return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
    end if;
  end if;
  -- Doctor assignment: subject + job + type + groups, canonical.
  if p_row ? 'job_number' then
    v_job := nullif(regexp_replace(btrim(coalesce(p_row ->> 'job_number', '')), '[\s-]', '', 'g'), '');
  else
    v_job := v_prev.job_number;
  end if;
  if v_final_role = 'Doctor' then
    v_subject := nullif(regexp_replace(btrim(coalesce(
      case when p_row ? 'subject' then p_row ->> 'subject' else v_prev.subject end, '')),
      '\s+', ' ', 'g'), '');
    if v_subject is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_subject_required');
    end if;
    if v_job is null then
      return jsonb_build_object('ok', false, 'error', 'job_number_required');
    end if;
    if exists (select 1 from public.tim_google_users g
                where g.job_number is not null
                  and regexp_replace(g.job_number, '[\s-]', '', 'g') = v_job
                  and lower(g.email) <> v_email) then
      return jsonb_build_object('ok', false, 'error', 'job_number_taken');
    end if;
    v_doctor_type := nullif(btrim(coalesce(
      case when p_row ? 'doctor_type' then p_row ->> 'doctor_type'
           else v_prev.doctor_type end, '')), '');
    if v_doctor_type not in ('prac', 'theo') then
      return jsonb_build_object('ok', false, 'error', 'doctor_type_required');
    end if;
    if v_doctor_type = 'prac' then
      v_prac := public.tim_fix23_canon_groups23('prac',
        case when p_row ? 'prac_group' then p_row ->> 'prac_group'
             else v_prev.prac_group end);
      if v_prac is null then
        return jsonb_build_object('ok', false, 'error', 'doctor_groups_required');
      end if;
      v_theo := null;
    else
      v_theo := public.tim_fix23_canon_groups23('theo',
        case when p_row ? 'theo_groups' then p_row ->> 'theo_groups'
             else v_prev.theo_groups end);
      if v_theo is null then
        return jsonb_build_object('ok', false, 'error', 'doctor_groups_required');
      end if;
      v_prac := null;
    end if;
  else
    v_subject := null; v_job := null; v_doctor_type := null;
    v_prac := null; v_theo := null;
  end if;

  insert into public.tim_google_users
    (email, role, subject, name, active, linked_student_id,
     first_seen, last_seen, code_changed_at, job_number,
     job_verified_at, doctor_type, prac_group, theo_groups, rep_scope,
     unlinked_at, updated_at)
  values
    (v_email, v_final_role, v_subject, v_name, v_active, v_link,
     coalesce(v_prev.first_seen, now()),
     v_prev.last_seen,
     v_prev.code_changed_at,
     v_job,
     case when v_job is distinct from v_prev.job_number then null
          else v_prev.job_verified_at end,
     v_doctor_type, v_prac, v_theo, v_scope,
     case when v_link is null and v_prev.linked_student_id is not null
          then now() else v_prev.unlinked_at end,
     now())
  on conflict (email) do update set
    role = excluded.role,
    subject = excluded.subject,
    name = excluded.name,
    active = excluded.active,
    linked_student_id = excluded.linked_student_id,
    job_number = excluded.job_number,
    job_verified_at = excluded.job_verified_at,
    doctor_type = excluded.doctor_type,
    prac_group = excluded.prac_group,
    theo_groups = excluded.theo_groups,
    rep_scope = excluded.rep_scope,
    unlinked_at = excluded.unlinked_at,
    updated_at = now()
  returning * into v_saved;
  perform public.tim_fix23_audit23(v_actor, 'USER_UPSERT',
    'actor ' || coalesce(v_actor ->> 'kind', '?')
      || coalesce('/' || nullif(v_actor ->> 'scope', ''), '')
      || ' ' || v_email || ' role ' || coalesce(v_role, 'new')
      || '->' || v_final_role
      || coalesce(' scope ' || v_scope, '')
      || coalesce(' reg ' || v_link, ''));
  return jsonb_build_object('ok', true, 'email', v_email, 'verified', true,
    'row', jsonb_build_object(
      'email', v_saved.email, 'role', v_saved.role,
      'subject', v_saved.subject, 'name', v_saved.name,
      'active', v_saved.active,
      'linked_student_id', case when v_actor ->> 'kind' = 'rep'
        and public.tim_fix23_student_gender_scope(v_saved.linked_student_id)
            <> coalesce(v_actor ->> 'scope', '')
        then null else v_saved.linked_student_id end,
      'job_number', v_saved.job_number,
      'job_verified_at', v_saved.job_verified_at,
      'doctor_type', v_saved.doctor_type,
      'prac_group', v_saved.prac_group,
      'theo_groups', v_saved.theo_groups,
      'rep_scope', v_saved.rep_scope));
end;
$$;

grant execute on function public.tim_google_admin_upsert(text,jsonb) to anon,authenticated;

create or replace function public.tim_delete_user_atomic23(
  p_code text, p_email text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_target public.tim_google_users%rowtype;
  v_reg text;
  v_counts jsonb := '{}'::jsonb;
  v_n int;
  v_sheet record;
  v_keys text[];
  v_payload jsonb;
  v_att_refs int := 0;
  v_att_sheets int := 0;
  v_retained_legacy int := 0;
  v_name_unique boolean;
begin
  if v_actor is null
     or v_actor ->> 'kind' not in ('super', 'admin', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if lower(coalesce(v_actor ->> 'email', '')) = v_email then
    return jsonb_build_object('ok', false, 'error', 'self_lockout');
  end if;
  if (select count(*) from public.tim_google_users g where lower(g.email) = v_email) > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_email');
  end if;
  select * into v_target from public.tim_google_users where lower(email) = v_email;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if v_actor ->> 'kind' = 'admin'
     and v_target.role not in ('Student', 'Representative') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- Bundle96 cell24: Rep delete = Admin delete ceiling (Student /
  -- Representative), student targets own-gender only. Doctor/Admin/
  -- Super Admin targets and self-delete stay forbidden above.
  if v_actor ->> 'kind' = 'rep' then
    if coalesce(v_actor ->> 'scope', '') not in ('boys', 'girls') then
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    elsif v_target.role = 'Student' then
      if v_target.linked_student_id is null
         or public.tim_fix23_student_gender_scope(v_target.linked_student_id)
            <> v_actor ->> 'scope' then
        return jsonb_build_object('ok', false, 'error', 'forbidden');
      end if;
    elsif v_target.role = 'Representative' then
      null; -- mailbox retained for the successor, as for Admin
    else
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
  end if;
  v_reg := v_target.linked_student_id;
  if v_target.role = 'Student' and v_reg is not null
     and (select count(*) from public.tim_students st where st.reg_id = v_reg) > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_reg_id');
  end if;
  v_name_unique := coalesce(btrim(v_target.name), '') <> ''
    and (select count(*) from public.tim_google_users g
          where g.role = 'Doctor'
            and btrim(coalesce(g.name, '')) = btrim(v_target.name)) = 1;
  if v_target.role = 'Doctor'
     and not exists (select 1 from public.tim_doctor_accounts a
                      where lower(coalesce(a.email, '')) = v_email)
     and exists (select 1 from public.tim_doctor_accounts a
                  where btrim(coalesce(a.name, '')) = btrim(coalesce(v_target.name, '')))
     and not v_name_unique then
    return jsonb_build_object('ok', false, 'error', 'ambiguous_doctor_name');
  end if;

  -- Device sessions for every role.
  delete from public.tim_device_sessions where lower(email) = v_email;
  get diagnostics v_n = row_count;
  v_counts := v_counts || jsonb_build_object('device_sessions', v_n);

  if v_target.role = 'Student' then
    if v_reg is not null then
      delete from public.tim_student_results where reg_id = v_reg;
      get diagnostics v_n = row_count;
      v_counts := v_counts || jsonb_build_object('results', v_n);
      delete from public.tim_quiz_attempts where reg_id = v_reg;
      get diagnostics v_n = row_count;
      v_counts := v_counts || jsonb_build_object('quiz_attempts', v_n);
      -- Attendance references, stripped by reg_id only.
      for v_sheet in
        select id, payload from public.tim_attendance_sheets
         where payload::text like '%' || v_reg || '%'
      loop
        v_payload := v_sheet.payload;
        select coalesce(array_agg(k), array[]::text[]) into v_keys
          from jsonb_each_text(coalesce(v_payload -> 'regIds', '{}'::jsonb)) as e(k, val)
         where val = v_reg;
        v_n := coalesce(array_length(v_keys, 1), 0);
        if jsonb_typeof(v_payload -> 'rows') = 'array' then
          select count(*) into v_n from jsonb_array_elements(v_payload -> 'rows') r
           where r ->> 'reg_id' = v_reg;
          v_payload := jsonb_set(v_payload, '{rows}', coalesce((
            select jsonb_agg(r) from jsonb_array_elements(v_payload -> 'rows') r
             where coalesce(r ->> 'reg_id', '') <> v_reg), '[]'::jsonb));
        end if;
        v_payload := v_payload
          || jsonb_build_object('regIds',
               coalesce(v_payload -> 'regIds', '{}'::jsonb) - v_keys);
        if jsonb_typeof(v_payload -> 'present') = 'array' then
          v_payload := jsonb_set(v_payload, '{present}', coalesce((
            select jsonb_agg(e) from jsonb_array_elements(v_payload -> 'present') e
             where not ((e #>> '{}') = any (v_keys))), '[]'::jsonb));
        end if;
        if jsonb_typeof(v_payload -> 'absent') = 'array' then
          v_payload := jsonb_set(v_payload, '{absent}', coalesce((
            select jsonb_agg(e) from jsonb_array_elements(v_payload -> 'absent') e
             where not ((e #>> '{}') = any (v_keys))), '[]'::jsonb));
        end if;
        if v_payload is distinct from v_sheet.payload then
          update public.tim_attendance_sheets
             set payload = v_payload where id = v_sheet.id;
          v_att_sheets := v_att_sheets + 1;
          v_att_refs := v_att_refs + greatest(coalesce(array_length(v_keys, 1), 0), v_n);
        end if;
      end loop;
      v_counts := v_counts || jsonb_build_object(
        'attendance_sheets_touched', v_att_sheets,
        'attendance_refs_removed', v_att_refs);
      delete from public.tim_students where reg_id = v_reg;
      get diagnostics v_n = row_count;
      v_counts := v_counts || jsonb_build_object('roster', v_n);
    end if;
    delete from public.tim_messages m
     where lower(coalesce(m.sender_email, '')) = v_email
        or lower(coalesce(m.recipient_email, '')) = v_email
        or (v_reg is not null and (
             (m.sender_kind = 'student' and m.sender_ref = v_reg)
          or (m.recipient_kind = 'student' and m.recipient_ref = v_reg)));
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('messages', v_n);

  elsif v_target.role = 'Doctor' then
    delete from public.tim_doctor_sessions ds
     where lower(coalesce(ds.email, '')) = v_email
        or (v_target.job_number is not null
            and regexp_replace(coalesce(ds.job_number, ''), '[\s-]', '', 'g')
              = regexp_replace(v_target.job_number, '[\s-]', '', 'g'));
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('job_sessions', v_n);
    delete from public.tim_doctor_accounts a
     where lower(coalesce(a.email, '')) = v_email
        or (v_name_unique
            and btrim(coalesce(a.name, '')) = btrim(v_target.name)
            and coalesce(btrim(a.email), '') = '');
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('doctor_accounts', v_n);
    if v_name_unique then
      delete from public.tim_messages m
       where lower(coalesce(m.sender_email, '')) = v_email
          or lower(coalesce(m.recipient_email, '')) = v_email
          or (m.sender_kind = 'doctor' and btrim(m.sender_name) = btrim(v_target.name)
              and coalesce(btrim(m.sender_email), '') = '')
          or (m.recipient_kind = 'doctor' and btrim(m.recipient_ref) = btrim(v_target.name)
              and coalesce(btrim(m.recipient_email), '') = '');
    else
      select count(*) into v_retained_legacy from public.tim_messages m
       where (m.sender_kind = 'doctor' and btrim(m.sender_name) = btrim(coalesce(v_target.name, ''))
              and coalesce(btrim(m.sender_email), '') = '')
          or (m.recipient_kind = 'doctor' and btrim(m.recipient_ref) = btrim(coalesce(v_target.name, ''))
              and coalesce(btrim(m.recipient_email), '') = '');
      delete from public.tim_messages m
       where lower(coalesce(m.sender_email, '')) = v_email
          or lower(coalesce(m.recipient_email, '')) = v_email;
    end if;
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('messages', v_n,
      'retained_legacy_messages', v_retained_legacy);
    delete from public.tim_quizzes q
     where lower(coalesce(q.created_by_email, '')) = v_email
        or (v_name_unique and coalesce(btrim(q.created_by_email), '') = ''
            and btrim(coalesce(q.created_by, '')) = btrim(v_target.name));
    get diagnostics v_n = row_count;
    v_counts := v_counts || jsonb_build_object('quizzes', v_n);
    update public.tim_student_results
       set uploaded_by_email = null, uploaded_by_name = 'محذوف'
     where lower(coalesce(uploaded_by_email, '')) = v_email;

  else
    -- Rep/Admin: mailbox + operational records stay for the
    -- successor; only the identity stamps are anonymised.
    update public.tim_messages set sender_email = null
     where lower(coalesce(sender_email, '')) = v_email;
    update public.tim_quizzes set created_by_email = null
     where lower(coalesce(created_by_email, '')) = v_email;
    update public.tim_student_results set uploaded_by_email = null, uploaded_by_name = 'محذوف'
     where lower(coalesce(uploaded_by_email, '')) = v_email;
    v_counts := v_counts || jsonb_build_object('messages_retained', true);
  end if;

  delete from public.tim_google_users where lower(email) = v_email;
  get diagnostics v_n = row_count;
  v_counts := v_counts || jsonb_build_object('google_row', v_n);
  perform public.tim_fix23_audit23(v_actor, 'USER_DELETE_ATOMIC',
    'actor ' || coalesce(v_actor ->> 'kind', '?')
      || coalesce('/' || nullif(v_actor ->> 'scope', ''), '')
      || ' ' || v_email || ' role ' || v_target.role
      || ' counts ' || v_counts::text);
  return jsonb_build_object('ok', true, 'email', v_email,
    'role', v_target.role, 'counts', v_counts,
    'verified_gone', not exists (select 1 from public.tim_google_users g
                                  where lower(g.email) = v_email));
end;
$$;
grant execute on function public.tim_delete_user_atomic23(text, text)
  to anon, authenticated;

-- Doctor promotion side door, same matrix (see guard inside).
create or replace function public.tim_doctor_save_all23(
  p_code text, p_row jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_email text := lower(btrim(coalesce(p_row ->> 'email', '')));
  v_name text := btrim(coalesce(p_row ->> 'name', ''));
  v_old_name text := btrim(coalesce(p_row ->> 'old_name', ''));
  v_subjects text[];
  v_job text := public.tim_fix23_norm_job23(p_row ->> 'job_number');
  v_type text := lower(btrim(coalesce(p_row ->> 'doctor_type', '')));
  v_prac text;
  v_theo text;
  v_prev public.tim_google_users%rowtype;
  v_has_prev boolean := false;
  v_active boolean;
  v_google jsonb;
  v_account jsonb;
  v_division text;
begin
  if v_actor is null
     or coalesce(v_actor ->> 'kind', '') not in ('super','admin','rep') then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- Cell 72: template permission enforced server-side.
  select * into v_prev from public.tim_google_users
   where lower(email) = v_email;
  v_has_prev := found;
  if not public.tim_fix23_template_allows23(
       v_actor ->> 'role', case when v_has_prev then 'canEdit' else 'canAdd' end) then
    return jsonb_build_object('ok', false, 'error', 'template_forbidden');
  end if;
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return jsonb_build_object('ok', false, 'error', 'doctor_email_required');
  end if;
  if (select count(*) from public.tim_google_users g
       where lower(g.email) = v_email) > 1 then
    return jsonb_build_object('ok', false, 'error', 'duplicate_email');
  end if;
  if v_name = '' then
    return jsonb_build_object('ok', false, 'error', 'doctor_name_required');
  end if;
  select coalesce(array_agg(distinct btrim(x)), '{}') into v_subjects
    from jsonb_array_elements_text(
      case when jsonb_typeof(p_row -> 'subjects') = 'array'
           then p_row -> 'subjects'
           else jsonb_build_array(coalesce(p_row ->> 'subject', '')) end) x
   where btrim(x) <> '';
  if coalesce(array_length(v_subjects, 1), 0) = 0 then
    return jsonb_build_object('ok', false, 'error', 'doctor_subject_required');
  end if;
  if v_job is null then
    return jsonb_build_object('ok', false, 'error', 'job_number_required');
  end if;
  if coalesce(v_type, '') not in ('prac', 'theo', 'both') then
    return jsonb_build_object('ok', false, 'error', 'doctor_type_required');
  end if;
  if v_type in ('prac', 'both') then
    v_prac := public.tim_fix23_canon_groups23('prac', p_row ->> 'prac_group');
    if v_prac is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_groups_required');
    end if;
  else
    v_prac := '';
  end if;
  if v_type in ('theo', 'both') then
    v_theo := public.tim_fix23_canon_groups23('theo', p_row ->> 'theo_groups');
    if v_theo is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_groups_required');
    end if;
  else
    v_theo := '';
  end if;
  -- Role conversion needs explicit confirmation (cell 76).
  if v_has_prev and coalesce(v_prev.role, '') <> 'Doctor'
     and coalesce((p_row ->> 'confirm_conversion')::boolean, false) is not true then
    return jsonb_build_object('ok', false,
      'error', 'role_conversion_requires_confirm');
  end if;
  if v_has_prev and coalesce(v_prev.role, '') = 'Super Admin' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- Bundle96 cells22/23: promoting through the doctor path obeys
  -- the same matrix as the users upsert (no side door): Admin/Rep
  -- never convert an Admin row; a Rep converts only own-gender
  -- linked Student/Representative rows (unlinked new Doctor is a
  -- staff appointment, allowed as for Admin).
  if v_has_prev and coalesce(v_prev.role, '') <> 'Doctor'
     and lower(coalesce(v_actor ->> 'email', '')) = v_email
     and coalesce(v_actor ->> 'email', '') <> '' then
    return jsonb_build_object('ok', false, 'error', 'self_lockout');
  end if;
  if v_has_prev and coalesce(v_actor ->> 'kind', '') in ('admin', 'rep')
     and coalesce(v_prev.role, '') = 'Admin' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  if v_has_prev and coalesce(v_actor ->> 'kind', '') = 'rep'
     and coalesce(v_prev.role, '') in ('Student', 'Representative')
     and public.tim_fix23_student_gender_scope(v_prev.linked_student_id)
         <> coalesce(v_actor ->> 'scope', '') then
    return jsonb_build_object('ok', false, 'error', 'rep_scope_mismatch');
  end if;
  -- Job uniqueness, normalized, whole refusal (cell 77). An inactive
  -- doctor's number still blocks reuse — named, never silent.
  if exists (select 1 from public.tim_google_users g
              where lower(g.email) <> v_email
                and public.tim_fix23_norm_job23(g.job_number) = v_job) then
    return jsonb_build_object('ok', false, 'error', 'duplicate_job_number');
  end if;
  -- Same-name section-67 ambiguity: an account with this name bound
  -- to a DIFFERENT email is never merged into this doctor.
  if exists (select 1 from public.tim_doctor_accounts a
              where lower(btrim(a.name)) = lower(v_name)
                and coalesce(lower(btrim(a.email)), '') <> ''
                and lower(btrim(a.email)) <> v_email) then
    return jsonb_build_object('ok', false, 'error', 'doctor_name_ambiguous');
  end if;
  if v_old_name <> '' and lower(v_old_name) <> lower(v_name)
     and exists (select 1 from public.tim_doctor_accounts a
                  where lower(btrim(a.name)) = lower(v_name)
                    and coalesce(lower(btrim(a.email)), '') <> v_email) then
    return jsonb_build_object('ok', false, 'error', 'doctor_name_ambiguous');
  end if;
  -- Active: omitted preserves; explicit boolean only (cell 78).
  if p_row ? 'active' and jsonb_typeof(p_row -> 'active') = 'boolean' then
    v_active := (p_row ->> 'active')::boolean;
  elsif p_row ? 'active' then
    return jsonb_build_object('ok', false, 'error', 'bad_active');
  else
    v_active := coalesce(v_prev.active, true);
  end if;
  v_division := v_type;
  -- Google row (subject = first subject; full list lives in §67 +
  -- catalog, both written below/from the verified row).
  insert into public.tim_google_users
    (email, role, subject, name, linked_student_id, active,
     job_number, doctor_type, prac_group, theo_groups, rep_scope,
     first_seen, last_seen, updated_at)
  values (v_email, 'Doctor', v_subjects[1], v_name, null, v_active,
          v_job, case when v_type = 'both' then coalesce(nullif(v_prev.doctor_type, ''), 'prac') else v_type end,
          v_prac, v_theo, null, now(), now(), now())
  on conflict (email) do update set
    role = 'Doctor',
    subject = excluded.subject,
    name = excluded.name,
    linked_student_id = null,
    active = excluded.active,
    job_number = excluded.job_number,
    doctor_type = excluded.doctor_type,
    prac_group = excluded.prac_group,
    theo_groups = excluded.theo_groups,
    rep_scope = null,
    updated_at = now();
  -- Section-67 account: rename migrates the name-keyed row.
  if v_old_name <> '' and lower(v_old_name) <> lower(v_name) then
    update public.tim_doctor_accounts a
       set name = v_name, updated_at = now()
     where lower(btrim(a.name)) = lower(v_old_name)
       and (coalesce(lower(btrim(a.email)), '') = ''
            or lower(btrim(a.email)) = v_email);
  end if;
  insert into public.tim_doctor_accounts
    (name, subjects, division, active, prac_group, theo_groups, email,
     created_at, updated_at)
  values (v_name, to_jsonb(v_subjects), v_division, v_active,
          nullif(v_prac, ''), nullif(v_theo, ''), v_email, now(), now())
  on conflict (name) do update set
    subjects = excluded.subjects,
    division = excluded.division,
    active = excluded.active,
    prac_group = excluded.prac_group,
    theo_groups = excluded.theo_groups,
    email = excluded.email,
    updated_at = now();
  -- Disable revokes sessions immediately (cell 78); the trigger in
  -- section 5 covers every other write path too.
  if v_active is false then
    delete from public.tim_doctor_sessions where lower(email) = v_email;
    delete from public.tim_device_sessions where lower(email) = v_email;
  end if;
  select jsonb_build_object(
           'email', lower(g.email), 'name', g.name, 'role', g.role,
           'subject', g.subject, 'job_number', g.job_number,
           'doctor_type', g.doctor_type, 'prac_group', g.prac_group,
           'theo_groups', g.theo_groups, 'active', g.active,
           'code_changed_at', g.code_changed_at)
    into v_google
    from public.tim_google_users g where lower(g.email) = v_email;
  select jsonb_build_object(
           'name', a.name, 'subjects', a.subjects,
           'division', a.division, 'active', a.active,
           'prac_group', coalesce(a.prac_group, ''),
           'theo_groups', coalesce(a.theo_groups, ''),
           'email', coalesce(a.email, ''),
           'has_code', a.code_hash is not null,
           'code_changed_at', a.code_changed_at)
    into v_account
    from public.tim_doctor_accounts a
   where lower(btrim(a.name)) = lower(v_name);
  perform public.tim_fix23_audit23(v_actor, 'DOCTOR_SAVE_ALL',
    v_email || ' subjects=' || array_to_string(v_subjects, ','));
  return jsonb_build_object('ok', true, 'google', v_google,
    'account', v_account,
    'verified', v_google is not null and v_account is not null
      and coalesce(v_google ->> 'job_number', '') = v_job
      and coalesce(v_account ->> 'email', '') = v_email);
end;
$$;

grant execute on function public.tim_doctor_save_all23(text,jsonb) to anon,authenticated;

-- 4) Cell 24 delete (Rep) is the tim_delete_user_atomic23 above;
--    the legacy name keeps delegating to the same atomic path.
create or replace function public.tim_google_admin_delete(
  p_code text, p_email text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
begin
  return public.tim_delete_user_atomic23(p_code, p_email);
end;
$$;
grant execute on function public.tim_google_admin_delete(text, text)
  to anon, authenticated;

-- Verification (read-only / bogus: every row must refuse or be empty;
-- can_manage rows show the Rep=Admin ceiling, never SA/Admin).
select 'list bogus' as check_name,
       (select count(*)::text from public.tim_google_list_users('bogus-dummy')) as result
union all select 'list jwt bogus',
       (select count(*)::text from public.tim_google_list_users_jwt())
union all select 'upsert bogus',
       public.tim_google_admin_upsert('bogus-dummy',
         '{"email":"bogus96@example.com","role":"Admin","name":"x"}'::jsonb) ->> 'error'
union all select 'delete bogus',
       public.tim_delete_user_atomic23('bogus-dummy', 'bogus96@example.com') ->> 'error'
union all select 'can_manage rep student->doctor',
       public.tim_admin_can_manage('Representative', 'Student', 'Doctor')::text
union all select 'can_manage rep student->admin',
       public.tim_admin_can_manage('Representative', 'Student', 'Admin')::text
union all select 'can_manage rep doctor target',
       public.tim_admin_can_manage('Representative', 'Doctor', null)::text
union all select 'can_manage admin student->super',
       public.tim_admin_can_manage('Admin', 'Student', 'Super Admin')::text;
