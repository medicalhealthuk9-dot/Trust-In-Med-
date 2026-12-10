-- =====================================================================
-- TRUST IN MED — Fix 16: lecture open counts for doctors
-- (tim_fix16_lecture_opens.sql)
-- Run ONCE in Supabase Dashboard > SQL Editor. Self-contained and
-- safe to re-run: CREATE TABLE IF NOT EXISTS + CREATE OR REPLACE
-- only; it changes nothing else. Do NOT run any other file with it.
--
-- WHY: a doctor wants to know «من فتح محاضرتي؟» — as an AGGREGATE
-- count only. No student names, no per-student rows, ever: the
-- table stores only (file_id, opened_at). Until this file runs,
-- the doctor's card says so honestly and shows no numbers.
--
-- WHAT IT CREATES:
--   * public.tim_lecture_opens (id, file_id, opened_at). RLS
--     enabled, NO policies: nobody reads/writes it directly.
--   * tim_record_lecture_open(p_file_id) — inserts one open event.
--     No code needed (it is a counter, not personal data); the
--     file must exist in tim_lecture_files, otherwise not_found.
--     The client dedupes (one record per file per 5 minutes per
--     device), so a double-click never inflates the count.
--   * tim_lecture_open_counts(p_code, p_email) — returns
--     {ok:true, counts:[{file_id, opens}]}. Caller resolution:
--     Super Admin / Admin code → counts for ALL files; a doctor's
--     private code (tim_doctor_accounts.code_hash) or a Google
--     email whose tim_google_users row is role Doctor → counts for
--     HIS files only (doctor_name match, or uploaded_by_email =
--     his email). Anyone else → forbidden.
--
-- RUN ORDER: Fix 16 SQL #25 — after the Fix 16 client push lands.
-- =====================================================================

create table if not exists public.tim_lecture_opens (
  id        uuid primary key default gen_random_uuid(),
  file_id   text not null,
  opened_at timestamptz not null default now()
);

alter table public.tim_lecture_opens enable row level security;
-- Intentionally NO select/insert/update/delete policies:
-- direct table access is denied for anon and authenticated roles.

-- ---- Record one open (counter only, no personal data) --------------
create or replace function public.tim_record_lecture_open(p_file_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_file text;
begin
  v_file := btrim(coalesce(p_file_id, ''));
  if v_file = '' then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;
  if not exists (select 1 from public.tim_lecture_files where id::text = v_file) then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  insert into public.tim_lecture_opens (file_id) values (v_file);
  return jsonb_build_object('ok', true, 'recorded', true);
end;
$$;
grant execute on function public.tim_record_lecture_open(text) to anon, authenticated;

-- ---- Aggregate open counts (scoped to the caller) ------------------
create or replace function public.tim_lecture_open_counts(
  p_code text, p_email text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_doc_name text;
  v_email text;
  v_counts jsonb;
begin
  v_email := lower(btrim(coalesce(p_email, '')));
  -- Staff codes first: Super Admin / Admin see every file.
  if p_code is not null and btrim(p_code) <> '' then
    v_role := public.tim_validate_code(btrim(p_code));
    if v_role in ('Super Admin', 'Admin') then
      select coalesce(jsonb_agg(jsonb_build_object('file_id', file_id, 'opens', n) order by n desc), '[]'::jsonb)
        into v_counts
        from (select file_id, count(*)::int as n from public.tim_lecture_opens group by file_id) c;
      return jsonb_build_object('ok', true, 'counts', v_counts);
    end if;
    -- A doctor's private code resolves his account name.
    select name into v_doc_name
      from public.tim_doctor_accounts
     where code_hash is not null
       and code_hash = public.tim_hash_code(btrim(p_code))
       and active is distinct from false
     limit 1;
  end if;
  -- A Google-signed-in doctor resolves by his Google row's name.
  if v_doc_name is null and v_email <> '' then
    select name into v_doc_name
      from public.tim_google_users
     where lower(email) = v_email
       and role = 'Doctor'
     limit 1;
  end if;
  if v_doc_name is null and v_email = '' then
    return jsonb_build_object('ok', false, 'error', 'forbidden');
  end if;
  -- His files only: doctor_name match, or uploaded by his email.
  select coalesce(jsonb_agg(jsonb_build_object('file_id', file_id, 'opens', n) order by n desc), '[]'::jsonb)
    into v_counts
    from (
      select o.file_id, count(*)::int as n
        from public.tim_lecture_opens o
        join public.tim_lecture_files f on f.id::text = o.file_id
       where (v_doc_name is not null and f.doctor_name = v_doc_name)
          or (v_email <> '' and lower(coalesce(f.uploaded_by_email, '')) = v_email)
       group by o.file_id
    ) c;
  return jsonb_build_object('ok', true, 'counts', v_counts);
end;
$$;
grant execute on function public.tim_lecture_open_counts(text, text) to anon, authenticated;

-- ---- verification (read-only; Supabase shows only the last result) --
select proname from pg_proc
 where proname in ('tim_record_lecture_open', 'tim_lecture_open_counts')
 order by proname;
