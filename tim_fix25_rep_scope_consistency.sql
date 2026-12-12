-- =====================================================================
-- TRUST IN MED — Fix 25. SQL #41. Parent runs AFTER #34-#40, in order.
-- Idempotent. Live 2026-12-13: boys Rep recipient list contained a
-- prac-1 student and two no-group students. Gender alone decided
-- scope; prac range was never checked. Now scope requires prac in
-- the gender range AND gender/theo not contradicting it; a
-- contradictory or group-less row returns '' (fail closed) until
-- Super Admin fixes the roster row. This one function backs Rep
-- messaging recipients/send, users scope and quiz Rep scope.
-- NULL-gate safe: coalesce(...) comparisons throughout.
-- =====================================================================

create or replace function public.tim_fix23_student_gender_scope(p_reg_id text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row record;
  v_theo text;
  v_prac int;
  v_count int;
  v_scope text;
begin
  if p_reg_id is null or btrim(p_reg_id) = '' then return ''; end if;
  select count(*) into v_count from public.tim_students s
   where s.reg_id = btrim(p_reg_id);
  if v_count <> 1 then return ''; end if; -- unknown or duplicate: closed
  select s.gender, s.prac_group, s.group_name, s.theo_group into v_row
    from public.tim_students s
   where s.reg_id = btrim(p_reg_id)
   limit 1;
  v_prac := coalesce(public.tim_fix23_prac_int(v_row.prac_group),
                     public.tim_fix23_prac_int(v_row.group_name));
  -- FIX 25: no prac group = no proven scope (was: gender alone).
  if v_prac is null then return ''; end if;
  if v_prac between 1 and 9 then v_scope := 'girls';
  elsif v_prac between 10 and 19 then v_scope := 'boys';
  else return '';
  end if;
  -- Gender must not contradict the prac range (boy in prac 1 closed).
  v_theo := public.tim_fix23_gender_theo(v_row.gender);
  if v_theo = 'A' and v_scope <> 'girls' then return ''; end if;
  if v_theo = 'B' and v_scope <> 'boys' then return ''; end if;
  -- Explicit theo label must not contradict either.
  if (coalesce(v_row.theo_group, '') ilike '%Group A%'
      or btrim(coalesce(v_row.theo_group, '')) = 'A'
      or coalesce(v_row.theo_group, '') ilike '%البنات%')
     and v_scope <> 'girls' then return ''; end if;
  if (coalesce(v_row.theo_group, '') ilike '%Group B%'
      or btrim(coalesce(v_row.theo_group, '')) = 'B'
      or coalesce(v_row.theo_group, '') ilike '%العيال%')
     and v_scope <> 'boys' then return ''; end if;
  return v_scope;
end;
$$;
revoke execute on function public.tim_fix23_student_gender_scope(text)
  from public, anon, authenticated;

-- Verification (read-only): contradictory/group-less rows now closed;
-- count is a data finding for SA to fix, not a failure.
select count(*) as rows_closed_by_consistency
  from public.tim_students s
 where public.tim_fix23_student_gender_scope(s.reg_id) = '';
select public.tim_fix23_student_gender_scope('') as empty_expect_blank,
       public.tim_list_message_recipients23('rep', 'bogus-code-fix25')
         as recipients_bogus_expect_auth;
