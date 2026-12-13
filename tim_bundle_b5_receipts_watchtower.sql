-- =====================================================================
-- TRUST IN MED — Bundle B5 (SQL #49): announcement read receipts
-- + publish watchtower.
-- Parent runs AFTER #48. This worker did NOT run it.
--
-- tim_b5_mark_ann_read(p_reg_id, p_code, p_ann_ids): a proven
-- student (tim_ann_my_proof = 'STUDENT' — Google-linked or
-- personal code; STAFF proof does not forge receipts) marks
-- announcements he can actually see (ALL / own theo / own prac)
-- as read. Idempotent per (announcement, student).
--
-- tim_b5_ann_receipts(p_code) + tim_b5_watchtower(p_code):
-- SA/Admin see all; Rep sees OWN gender scope only (announcements
-- targeting ALL/own theo/own prac, lectures targeting ALL/own
-- groups, own schedule scopes, own attendance sheets).
-- Doctor/Student/scopeless/bogus/empty/null refused
-- (NULL-gate safe). Receipts: reads + eligible students per
-- announcement + reader names (staff only, scoped). Watchtower:
-- newest publish events across lectures/announcements/schedule/
-- sheets. Audit rows are SA/Admin only in the feed.
-- =====================================================================

create table if not exists public.tim_b5_ann_reads (
  ann_id  uuid not null,
  reg_id  text not null,
  scope   text,
  read_at timestamptz not null default now(),
  primary key (ann_id, reg_id)
);
alter table public.tim_b5_ann_reads enable row level security;

create or replace function public.tim_b5_mark_ann_read(
  p_reg_id text, p_code text, p_ann_ids uuid[])
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_proof text := public.tim_ann_my_proof(p_reg_id, p_code);
  v_scopes jsonb;
  v_prac int;
  v_theo text;
  v_scope text := public.tim_fix23_student_gender_scope(p_reg_id);
  v_marked int := 0;
begin
  if coalesce(v_proof, '') <> 'STUDENT' then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  if p_ann_ids is null or coalesce(array_length(p_ann_ids, 1), 0) = 0 then
    return jsonb_build_object('ok', true, 'marked', 0);
  end if;
  v_scopes := public.tim_ann_my_scopes(p_reg_id);
  v_prac := (v_scopes ->> 'prac')::int;
  v_theo := coalesce(v_scopes ->> 'theo', '');
  insert into public.tim_b5_ann_reads (ann_id, reg_id, scope)
  select a.id, btrim(p_reg_id), nullif(v_scope, '')
    from public.tim_announcements a
   where a.id = any (p_ann_ids[1:100])
     and a.expires_at > now()
     and (coalesce(nullif(a.target_scope, ''), 'ALL') = 'ALL'
       or a.target_scope = 'theo-' || v_theo
       or (v_prac is not null and a.target_scope = 'prac-' || v_prac::text))
  on conflict (ann_id, reg_id) do nothing;
  get diagnostics v_marked = row_count;
  return jsonb_build_object('ok', true, 'marked', v_marked);
end;
$$;
grant execute on function public.tim_b5_mark_ann_read(text, text, uuid[])
  to anon, authenticated;

-- Staff gate shared by receipts + watchtower (fail closed).
create or replace function public.tim_b5_staff(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_actor jsonb := public.tim_fix23_actor23(p_code);
  v_kind text := coalesce(v_actor ->> 'kind', '');
begin
  if v_kind in ('super', 'admin') then
    return jsonb_build_object('ok', true, 'kind', v_kind, 'scope', 'all',
      'theo', '', 'lo', 1, 'hi', 19);
  end if;
  if v_kind = 'rep' and coalesce(v_actor ->> 'scope', '') in ('boys', 'girls') then
    return jsonb_build_object('ok', true, 'kind', 'rep',
      'scope', v_actor ->> 'scope',
      'theo', case when (v_actor ->> 'scope') = 'boys' then 'B' else 'A' end,
      'lo', case when (v_actor ->> 'scope') = 'boys' then 10 else 1 end,
      'hi', case when (v_actor ->> 'scope') = 'boys' then 19 else 9 end);
  end if;
  return jsonb_build_object('ok', false, 'error', 'forbidden');
end;
$$;
revoke execute on function public.tim_b5_staff(text)
  from public, anon, authenticated;

create or replace function public.tim_b5_ann_receipts(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_s jsonb := public.tim_b5_staff(p_code);
  v_scope text := coalesce(v_s ->> 'scope', '');
  v_theo text := coalesce(v_s ->> 'theo', '');
  v_lo int := coalesce((v_s ->> 'lo')::int, 1);
  v_hi int := coalesce((v_s ->> 'hi')::int, 19);
begin
  if not coalesce((v_s ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  return jsonb_build_object('ok', true, 'scope', v_scope, 'items', (
    select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      from (select jsonb_build_object(
              'id', a.id, 'title', a.title,
              'target_scope', coalesce(nullif(a.target_scope, ''), 'ALL'),
              'created_at', a.created_at, 'expires_at', a.expires_at,
              'reads', (select count(*) from public.tim_b5_ann_reads r
                         where r.ann_id = a.id
                           and (v_scope = 'all' or r.scope = v_scope)),
              'eligible', (select count(*) from public.tim_students st
                            where (v_scope = 'all'
                                   or public.tim_fix23_student_gender_scope(st.reg_id) = v_scope)
                              and (coalesce(nullif(a.target_scope, ''), 'ALL') = 'ALL'
                                or a.target_scope = 'theo-' || public.tim_fix22_theo_letter(
                                     st.theo_group,
                                     public.tim_fix23_prac_int(st.prac_group), st.gender)
                                or a.target_scope = 'prac-'
                                     || public.tim_fix23_prac_int(st.prac_group)::text)),
              'readers', (select coalesce(jsonb_agg(jsonb_build_object(
                    'name', st.name, 'reg_id', r.reg_id,
                    'prac', public.tim_fix23_prac_int(st.prac_group),
                    'read_at', r.read_at) order by r.read_at desc), '[]'::jsonb)
                  from (select * from public.tim_b5_ann_reads
                         where ann_id = a.id
                           and (v_scope = 'all' or scope = v_scope)
                         order by read_at desc limit 100) r
                  left join public.tim_students st on st.reg_id = r.reg_id)
            ) as row_json,
            a.created_at
        from public.tim_announcements a
       where a.expires_at > now()
         and (v_scope = 'all'
           or coalesce(nullif(a.target_scope, ''), 'ALL') = 'ALL'
           or a.target_scope = 'theo-' || v_theo
           or (a.target_scope ~ '^prac-[0-9]{1,2}$'
               and substring(a.target_scope from 6)::int between v_lo and v_hi))
       order by a.created_at desc limit 30) s));
end;
$$;
grant execute on function public.tim_b5_ann_receipts(text) to anon, authenticated;

create or replace function public.tim_b5_watchtower(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_s jsonb := public.tim_b5_staff(p_code);
  v_scope text := coalesce(v_s ->> 'scope', '');
  v_theo text := coalesce(v_s ->> 'theo', '');
  v_lo int := coalesce((v_s ->> 'lo')::int, 1);
  v_hi int := coalesce((v_s ->> 'hi')::int, 19);
begin
  if not coalesce((v_s ->> 'ok')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  return jsonb_build_object('ok', true, 'scope', v_scope, 'feed', (
    select coalesce(jsonb_agg(row_json order by at desc), '[]'::jsonb)
      from (select row_json, at from (
        select jsonb_build_object('kind', 'lecture',
                 'title', coalesce(nullif(f.title, ''), f.subject, 'محاضرة'),
                 'scope', coalesce(f.target_group, ''), 'at', f.created_at,
                 'by', coalesce(f.uploaded_by_role, '')) as row_json,
               f.created_at as at
          from public.tim_lecture_files f
         where f.created_at > now() - interval '14 days'
           and (v_scope = 'all'
             or public.tim_fx1_target_keys(f.target_group) && array['ALL', v_theo]
             or exists (select 1
                          from unnest(public.tim_fx1_target_keys(f.target_group)) k
                         where k ~ '^[0-9]{1,2}$' and k::int between v_lo and v_hi))
        union all
        select jsonb_build_object('kind', 'announcement', 'title', a.title,
                 'scope', coalesce(nullif(a.target_scope, ''), 'ALL'),
                 'at', a.created_at, 'by', coalesce(a.created_by_role, '')),
               a.created_at
          from public.tim_announcements a
         where a.created_at > now() - interval '14 days'
           and (v_scope = 'all'
             or coalesce(nullif(a.target_scope, ''), 'ALL') = 'ALL'
             or a.target_scope = 'theo-' || v_theo
             or (a.target_scope ~ '^prac-[0-9]{1,2}$'
                 and substring(a.target_scope from 6)::int between v_lo and v_hi))
        union all
        select jsonb_build_object('kind', 'schedule', 'title', 'نشر جدول ' || p.id,
                 'scope', p.id, 'at', p.updated_at,
                 'by', coalesce(p.published_by, '')),
               p.updated_at
          from public.tim_published_schedule p
         where p.updated_at > now() - interval '14 days'
           and (v_scope = 'all'
             or p.id = 'sched-theo-' || v_theo
             or (p.id ~ '^sched-prac-[0-9]{1,2}$'
                 and substring(p.id from 12)::int between v_lo and v_hi))
        union all
        select jsonb_build_object('kind', 'sheet',
                 'title', sh.subject || ' ' || sh.lecture_key,
                 'scope', sh.kind || ' ' || sh.grp, 'at', sh.updated_at,
                 'by', coalesce(sh.saved_by_role, '')),
               sh.updated_at
          from public.tim_attendance_sheets sh
         where sh.updated_at > now() - interval '14 days'
           and (v_scope = 'all'
             or (sh.kind = 'theo' and sh.grp = v_theo)
             or (sh.kind = 'prac' and sh.grp ~ '^[0-9]{1,2}$'
                 and sh.grp::int between v_lo and v_hi))
        union all
        select jsonb_build_object('kind', 'audit', 'title', au.action,
                 'scope', '', 'at', au.created_at,
                 'by', coalesce(au.actor_role, '')),
               au.created_at
          from public.tim_audit_log au
         where v_scope = 'all'
           and au.created_at > now() - interval '14 days'
      ) feed
      order by at desc limit 50) s));
end;
$$;
grant execute on function public.tim_b5_watchtower(text) to anon, authenticated;

-- =====================================================================
-- Verification (read-only; dummy credentials only):
-- bogus / empty / null must answer forbidden / auth_required.
-- =====================================================================
select 'b5 receipts bogus refused' as check_name,
       public.tim_b5_ann_receipts('bogus-dummy-code') ->> 'error' as result
union all
select 'b5 watchtower empty refused', public.tim_b5_watchtower('') ->> 'error'
union all
select 'b5 watchtower null refused', public.tim_b5_watchtower(null) ->> 'error'
union all
select 'b5 mark bogus refused',
       public.tim_b5_mark_ann_read('00000000', 'bogus-dummy-code', null) ->> 'error'
union all
select 'b5 mark null refused',
       public.tim_b5_mark_ann_read(null, null, null) ->> 'error';
