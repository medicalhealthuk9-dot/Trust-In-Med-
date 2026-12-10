-- =====================================================================
-- TRUST IN MED — Fix 16: private student lecture notes (cloud)
-- (tim_fix16_student_notes.sql)
-- Run ONCE in Supabase Dashboard > SQL Editor. Self-contained and
-- safe to re-run: CREATE TABLE IF NOT EXISTS + CREATE OR REPLACE
-- only; it changes nothing else. Do NOT run any other file with it.
--
-- WHY: a student's private notes on lectures must follow him to
-- any device he signs in from, and must be visible ONLY to him.
-- Until this file runs, notes save on the student's own device
-- only (localStorage, labelled honestly in the app) — never faked
-- as cloud-saved.
--
-- WHAT IT CREATES:
--   * public.tim_student_notes (reg_id, file_id, note, updated_at;
--     PK reg_id+file_id). RLS enabled, NO policies: nobody reads
--     or writes it directly.
--   * tim_save_student_note(p_code, p_reg_id, p_file_id, p_note) —
--     the caller proves the PERSONAL code that owns the رقم القيد:
--     the server looks up the Google row linked to that reg_id and
--     validates the code with tim_validate_student_code. An empty
--     note deletes the row. Note text is capped at 2000 chars.
--   * tim_list_my_notes(p_code, p_reg_id) — same proof; returns
--     only that student's notes (file_id + note + updated_at).
--
-- RUN ORDER: Fix 16 SQL #24 — after the Fix 16 client push lands.
-- =====================================================================

create table if not exists public.tim_student_notes (
  reg_id     text not null,
  file_id    text not null,
  note       text not null default '',
  updated_at timestamptz not null default now(),
  primary key (reg_id, file_id)
);

alter table public.tim_student_notes enable row level security;
-- Intentionally NO select/insert/update/delete policies:
-- direct table access is denied for anon and authenticated roles.

-- ---- Save one note (code-proven ownership) -------------------------
create or replace function public.tim_save_student_note(
  p_code text, p_reg_id text, p_file_id text, p_note text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_reg text;
  v_file text;
  v_note text;
  v_email text;
begin
  v_reg := btrim(coalesce(p_reg_id, ''));
  v_file := btrim(coalesce(p_file_id, ''));
  v_note := coalesce(p_note, '');
  if v_reg = '' or v_file = '' then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;
  if p_code is null or btrim(p_code) = '' then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  -- The personal code IS the authentication: it must belong to the
  -- Google account linked to this رقم القيد.
  select lower(email) into v_email
    from public.tim_google_users
   where linked_student_id = v_reg
   limit 1;
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if not public.tim_validate_student_code(v_email, btrim(p_code)) then
    return jsonb_build_object('ok', false, 'error', 'bad_code');
  end if;
  if btrim(v_note) = '' then
    delete from public.tim_student_notes
     where reg_id = v_reg and file_id = v_file;
    return jsonb_build_object('ok', true, 'deleted', true);
  end if;
  if length(v_note) > 2000 then
    return jsonb_build_object('ok', false, 'error', 'too_long');
  end if;
  insert into public.tim_student_notes (reg_id, file_id, note, updated_at)
  values (v_reg, v_file, v_note, now())
  on conflict (reg_id, file_id) do update set
    note = excluded.note,
    updated_at = now();
  return jsonb_build_object('ok', true, 'saved', true);
end;
$$;
grant execute on function public.tim_save_student_note(text, text, text, text) to anon, authenticated;

-- ---- List my notes (code-proven ownership) -------------------------
create or replace function public.tim_list_my_notes(
  p_code text, p_reg_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_reg text;
  v_email text;
  v_items jsonb;
begin
  v_reg := btrim(coalesce(p_reg_id, ''));
  if v_reg = '' then
    return jsonb_build_object('ok', false, 'error', 'bad_request');
  end if;
  if p_code is null or btrim(p_code) = '' then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  select lower(email) into v_email
    from public.tim_google_users
   where linked_student_id = v_reg
   limit 1;
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if not public.tim_validate_student_code(v_email, btrim(p_code)) then
    return jsonb_build_object('ok', false, 'error', 'bad_code');
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
             'file_id', file_id,
             'note', note,
             'updated_at', to_char(updated_at, 'YYYY-MM-DD"T"HH24:MI:SS')
           ) order by updated_at desc), '[]'::jsonb)
    into v_items
    from public.tim_student_notes
   where reg_id = v_reg;
  return jsonb_build_object('ok', true, 'notes', v_items);
end;
$$;
grant execute on function public.tim_list_my_notes(text, text) to anon, authenticated;

-- ---- verification (read-only; Supabase shows only the last result) --
select proname from pg_proc
 where proname in ('tim_save_student_note', 'tim_list_my_notes')
 order by proname;
