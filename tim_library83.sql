-- =====================================================================
-- TRUST IN MED — §83 LIBRARY83: 48-hour cloud + on-device library
-- Run in Supabase Dashboard > SQL Editor (project trust-in-med).
--
-- RUN AFTER: tim_lecture_files.sql, tim_doctor_accounts67.sql and
-- tim_card_rule_fix75.sql (this file's list/get bodies are the LIVE
-- ones from tim_lecture_files.sql — the §67/§75 files never touched
-- list/get; §67 replaced upload/delete only, and those two are NOT
-- redefined here). Idempotent: CREATE OR REPLACE only.
--
-- Owner decision (2026-12-05): the §82 Google Drive plan is
-- CANCELLED — its migration (tim_drive_backend82.sql) was NEVER run
-- and must stay unrun. The live table therefore has NO
-- storage_backend / drive_file_id columns, and this file does not
-- reference them. Instead, the cloud becomes a 48-HOUR distribution
-- window:
--
--  * A lecture file lives in the cloud for 48 hours from its
--    created_at (the table's upload timestamp), then it is gone.
--  * tim_list_lecture_files() PURGES expired rows first
--    (delete ... where created_at < now() - interval '48 hours')
--    and only then returns the list — because the function is
--    SECURITY DEFINER, the cloud cleans itself on every list call
--    from any device: no cron, no pg_cron, no external job.
--  * tim_get_lecture_file(p_id) treats an expired row as NOT FOUND
--    (same {ok:false, error:'file not found'} shape), so a stale
--    link or a cached id can never resurrect bytes past the window
--    even between list calls.
--  * Students' devices copy each new file into their own on-device
--    library (IndexedDB, client-side §83) while it is inside the
--    window; local copies are NOT affected by the purge — that is
--    the whole point of the model.
--
-- Signatures are the LIVE ones, unchanged: the list takes NO code
-- (metadata is public to every student by design) and the get takes
-- only the file id — exactly what the app calls today. All other
-- rules are preserved byte-for-byte: uploads stay code-gated with
-- the §67 doctor-account binding + provenance forcing + the §75
-- card rule (tim_upload_lecture_file is NOT replaced here), deletes
-- keep the §67 rule (Admin / Super Admin any file; a bound doctor
-- only his own — tim_delete_lecture_file is NOT replaced here).
-- =====================================================================

-- ---------------------------------------------------------------------
-- tim_list_lecture_files — REPLACED (the tim_lecture_files.sql body
-- verbatim, plus the §83 purge marked inline; deleting the marked
-- block reproduces the live function). Metadata ONLY (never the
-- base64 payload), newest first, limit 100. Granted to anon on
-- purpose: lecture files are for all students.
-- ---------------------------------------------------------------------
create or replace function public.tim_list_lecture_files()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_items jsonb;
begin
  -- §83 BEGIN (48-hour cloud): purge every expired row BEFORE
  -- listing, so the cloud window is exactly 48 hours and the
  -- table (and the free-plan database) never grows beyond it.
  -- This list call is the ONLY cleanup trigger — it runs on every
  -- device, so expiry needs no scheduler.
  delete from public.tim_lecture_files
   where created_at < now() - interval '48 hours';
  -- §83 END
  select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
    into v_items
    from (
      select jsonb_build_object(
               'id',          f.id,
               'subject',     f.subject,
               'title',       f.title,
               'doctor_name', f.doctor_name,
               'batch',       f.batch,
               'target_date', f.target_date,
               'start_time',  f.start_time,
               'file_name',   f.file_name,
               'mime_type',   f.mime_type,
               'size_bytes',  f.size_bytes,
               'created_at',  f.created_at
             ) as row_json,
             f.created_at as created_at
        from public.tim_lecture_files f
       order by f.created_at desc
       limit 100
    ) s;
  return v_items;
end;
$$;

-- ---------------------------------------------------------------------
-- tim_get_lecture_file — REPLACED (the tim_lecture_files.sql body
-- verbatim, plus the §83 age check marked inline). Fetch ONE file's
-- bytes (base64) on demand — called when a student taps «فتح» /
-- «تنزيل» on a cloud file card, and by the §83 auto-download that
-- fills the student's on-device library inside the window.
-- ---------------------------------------------------------------------
create or replace function public.tim_get_lecture_file(
  p_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  f public.tim_lecture_files%rowtype;
begin
  if p_id is null then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  select * into f from public.tim_lecture_files where id = p_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  -- §83 BEGIN (48-hour cloud): an expired row is indistinguishable
  -- from a missing one — its bytes are never served past the
  -- window, even if no list call has purged it yet.
  if f.created_at < now() - interval '48 hours' then
    return jsonb_build_object('ok', false, 'error', 'file not found');
  end if;
  -- §83 END
  return jsonb_build_object(
    'ok',          true,
    'file_name',   f.file_name,
    'mime_type',   f.mime_type,
    'data_base64', f.data_base64
  );
end;
$$;

grant execute on function public.tim_list_lecture_files()   to anon, authenticated;
grant execute on function public.tim_get_lecture_file(uuid) to anon, authenticated;

-- =====================================================================
-- No bootstrap needed. From the moment this file runs, every row
-- already older than 48 hours disappears on the next list call
-- from any device, and no get can serve it. Upload and delete keep
-- the live §67/§75 definitions — they are intentionally absent
-- from this file.
-- =====================================================================
