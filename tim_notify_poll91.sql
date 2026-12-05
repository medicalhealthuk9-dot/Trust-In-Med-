-- §91 — Notification poll endpoint for the Android shell (app v1.5).
-- The native shell polls this (no login code) to learn whether anything new
-- was published since the phone's last check, then posts a system
-- notification. TITLES ONLY by design: announcements are broadcast content
-- for all students, and lecture titles/subjects are the notification text.
-- No bodies, no file bytes, no personal data are exposed here.
-- Run AFTER tim_announcements84.sql and tim_library83.sql.

create or replace function public.tim_notify_poll(p_since timestamptz)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_since timestamptz := coalesce(p_since, now() - interval '7 days');
  v_ann_count int;
  v_ann_title text;
  v_ann_at timestamptz;
  v_file_count int;
  v_file_title text;
  v_file_subject text;
  v_file_at timestamptz;
begin
  select count(*), max(created_at) into v_ann_count, v_ann_at
    from public.tim_announcements
   where created_at > v_since and expires_at > now();
  if coalesce(v_ann_count, 0) > 0 then
    select title into v_ann_title
      from public.tim_announcements
     where created_at > v_since and expires_at > now()
     order by created_at desc limit 1;
  end if;

  select count(*), max(created_at) into v_file_count, v_file_at
    from public.tim_lecture_files
   where created_at > v_since;
  if coalesce(v_file_count, 0) > 0 then
    select title, subject into v_file_title, v_file_subject
      from public.tim_lecture_files
     where created_at > v_since
     order by created_at desc limit 1;
  end if;

  return jsonb_build_object(
    'ann_count', coalesce(v_ann_count, 0),
    'ann_title', v_ann_title,
    'ann_at', v_ann_at,
    'file_count', coalesce(v_file_count, 0),
    'file_title', v_file_title,
    'file_subject', v_file_subject,
    'file_at', v_file_at,
    'server_now', now()
  );
end;
$$;

grant execute on function public.tim_notify_poll(timestamptz) to anon, authenticated;
