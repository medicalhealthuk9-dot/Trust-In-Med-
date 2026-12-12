-- =====================================================================
-- TRUST IN MED — Fix 23 NULL-gate patch (urgent, found by SQL #32
-- verification 2026-12-13 00:01 +03)
-- tim_validate_code returns NULL for a bogus code, so
--   v_role not in ('Super Admin','Admin')  and  code <> 'Super Admin'
-- evaluated to NULL and the forbidden branch never fired: vault
-- delete, message oversight list/send/mark-read were open to any
-- bogus code. This patch recreates the four functions with
-- coalesce(v_role,'') / is distinct from gates. Idempotent.
-- =====================================================================

create or replace function public.tim_send_message(
  p_sender_kind text, p_sender_ref text, p_code text,
  p_recipient_kind text, p_recipient_ref text,
  p_subject text, p_body text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_scope record;
  v_sname text;
  v_sender_ref text;
  v_sender_email text;
  v_mailbox text;
  v_rep jsonb;
  v_doc jsonb;
  v_id uuid;
begin
  if p_sender_kind is null or p_sender_kind not in ('student', 'doctor', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'sender_required');
  end if;
  if p_recipient_kind is null or p_recipient_kind not in ('student', 'doctor', 'rep') then
    return jsonb_build_object('ok', false, 'error', 'recipient_required');
  end if;
  if p_recipient_ref is null or btrim(p_recipient_ref) = '' then
    return jsonb_build_object('ok', false, 'error', 'recipient_required');
  end if;
  if p_sender_kind = 'student' and p_recipient_kind = 'student' then
    return jsonb_build_object('ok', false, 'error', 'student_to_student_forbidden');
  end if;
  if p_sender_kind = 'doctor' and p_recipient_kind = 'doctor' then
    return jsonb_build_object('ok', false, 'error', 'doctor_to_doctor_forbidden');
  end if;
  if p_body is null or btrim(p_body) = '' or length(btrim(p_body)) > 2000 then
    return jsonb_build_object('ok', false, 'error', 'body_required');
  end if;
  if p_subject is not null and length(p_subject) > 120 then
    return jsonb_build_object('ok', false, 'error', 'subject_too_long');
  end if;

  if p_sender_kind = 'student' then
    if p_sender_ref is null or btrim(p_sender_ref) = '' then
      return jsonb_build_object('ok', false, 'error', 'sender_required');
    end if;
    if not public.tim_fix12_student_proof(btrim(p_sender_ref), p_code) then
      return jsonb_build_object('ok', false, 'error', 'auth_required');
    end if;
    select s.prac, s.theo into v_scope
      from public.tim_fix12_student_scope(btrim(p_sender_ref)) s limit 1;
    if not found then
      return jsonb_build_object('ok', false, 'error', 'student_not_found');
    end if;
    select s.name into v_sname from public.tim_students s
     where s.reg_id = btrim(p_sender_ref) limit 1;
    v_sender_ref := btrim(p_sender_ref);
    if p_recipient_kind = 'doctor' then
      if p_subject is null or btrim(p_subject) = '' then
        return jsonb_build_object('ok', false, 'error', 'subject_required');
      end if;
      if not public.tim_fix12_doctor_may_reach(
           btrim(p_recipient_ref), v_scope.prac, v_scope.theo, btrim(p_subject)) then
        return jsonb_build_object('ok', false, 'error', 'recipient_not_in_scope');
      end if;
    elsif p_recipient_kind = 'rep' then
      v_mailbox := public.tim_fix23_student_gender_scope(btrim(p_sender_ref));
      if v_mailbox not in ('boys', 'girls') then
        return jsonb_build_object('ok', false, 'error', 'rep_mailbox_unknown');
      end if;
      p_recipient_ref := 'rep';
    else
      return jsonb_build_object('ok', false, 'error', 'recipient_required');
    end if;

  elsif p_sender_kind = 'doctor' then
    -- Cell 35: bound identity from the proof; the name claim in
    -- p_sender_ref is never trusted.
    v_doc := public.tim_fix23_doctor_identity(p_code);
    if v_doc is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_identity_required');
    end if;
    if p_recipient_kind <> 'student' then
      return jsonb_build_object('ok', false, 'error', 'recipient_required');
    end if;
    select s.prac, s.theo into v_scope
      from public.tim_fix12_student_scope(btrim(p_recipient_ref)) s limit 1;
    if not found then
      return jsonb_build_object('ok', false, 'error', 'student_not_found');
    end if;
    if not public.tim_fix12_doctor_may_reach(
         v_doc ->> 'name', v_scope.prac, v_scope.theo,
         btrim(coalesce(p_subject, ''))) then
      return jsonb_build_object('ok', false, 'error', 'recipient_not_in_scope');
    end if;
    v_sender_ref := v_doc ->> 'name';
    v_sname := v_doc ->> 'name';
    v_sender_email := nullif(v_doc ->> 'email', '');

  else -- rep sender
    if p_recipient_kind <> 'student' then
      return jsonb_build_object('ok', false, 'error', 'recipient_required');
    end if;
    if not exists (select 1 from public.tim_students s
                    where s.reg_id = btrim(p_recipient_ref)) then
      return jsonb_build_object('ok', false, 'error', 'student_not_found');
    end if;
    v_rep := public.tim_fix23_rep_identity();
    if v_rep is not null then
      if coalesce(v_rep ->> 'scope', '') = '' then
        return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
      end if;
      if public.tim_fix23_student_gender_scope(btrim(p_recipient_ref))
           <> (v_rep ->> 'scope') then
        return jsonb_build_object('ok', false, 'error', 'recipient_not_in_scope');
      end if;
      v_mailbox := v_rep ->> 'scope';
      v_sname := v_rep ->> 'name';
      v_sender_email := v_rep ->> 'email';
    else
      v_role := public.tim_validate_code(btrim(coalesce(p_code, '')));
      if coalesce(v_role, '') not in ('Super Admin', 'Admin') then
        return jsonb_build_object('ok', false, 'error', 'forbidden');
      end if;
      v_mailbox := public.tim_fix23_student_gender_scope(btrim(p_recipient_ref));
      if v_mailbox not in ('boys', 'girls') then v_mailbox := null; end if;
      v_sname := 'الإدارة (إشراف)';
    end if;
    v_sender_ref := 'rep';
  end if;

  insert into public.tim_messages
    (sender_kind, sender_ref, sender_name, recipient_kind,
     recipient_ref, subject, body, mailbox, sender_email)
  values
    (p_sender_kind, v_sender_ref, coalesce(v_sname, v_sender_ref),
     p_recipient_kind, btrim(p_recipient_ref),
     coalesce(btrim(p_subject), ''), btrim(p_body),
     v_mailbox, v_sender_email)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id, 'mailbox', v_mailbox);
end;
$$;

-- List. Signature unchanged; shape = array of rows, now with
-- caller-specific read_at + unread + mailbox. Listing NEVER marks
-- anything read (cell 36) — see tim_mark_my_messages_read.

create or replace function public.tim_list_my_messages(
  p_kind text, p_ref text, p_code text, p_reg_id text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_doc jsonb;
  v_rep jsonb;
  v_reader text;
  v_items jsonb;
begin
  if p_kind = 'student' then
    if p_reg_id is null or btrim(p_reg_id) = '' then p_reg_id := p_ref; end if;
    if p_reg_id is null or btrim(p_reg_id) = '' then
      return jsonb_build_object('ok', false, 'error', 'auth_required');
    end if;
    if not public.tim_fix12_student_proof(btrim(p_reg_id), p_code) then
      return jsonb_build_object('ok', false, 'error', 'auth_required');
    end if;
    v_reader := 'student:' || btrim(p_reg_id);
    select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      into v_items
      from (
        select jsonb_build_object(
                 'id', m.id, 'sender_kind', m.sender_kind,
                 'sender_ref', m.sender_ref, 'sender_name', m.sender_name,
                 'recipient_kind', m.recipient_kind,
                 'recipient_ref', m.recipient_ref,
                 'subject', m.subject, 'body', m.body,
                 'mailbox', m.mailbox,
                 'read_at', coalesce(r.read_at,
                   case when m.recipient_kind = 'student'
                        then m.read_at end),
                 'unread', (m.recipient_kind = 'student'
                            and r.read_at is null and m.read_at is null),
                 'created_at', m.created_at
               ) as row_json, m.created_at as created_at
          from public.tim_messages m
          left join public.tim_message_reads r
            on r.message_id = m.id and r.reader_key = v_reader
         where (m.sender_kind = 'student' and m.sender_ref = btrim(p_reg_id))
            or (m.recipient_kind = 'student' and m.recipient_ref = btrim(p_reg_id))
         order by m.created_at desc
         limit 200
      ) s;
    return v_items;

  elsif p_kind = 'doctor' then
    v_doc := public.tim_fix23_doctor_identity(p_code);
    if v_doc is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_identity_required');
    end if;
    v_reader := 'doctor:' || (v_doc ->> 'name');
    select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      into v_items
      from (
        select jsonb_build_object(
                 'id', m.id, 'sender_kind', m.sender_kind,
                 'sender_ref', m.sender_ref, 'sender_name', m.sender_name,
                 'recipient_kind', m.recipient_kind,
                 'recipient_ref', m.recipient_ref,
                 'subject', m.subject, 'body', m.body,
                 'mailbox', m.mailbox,
                 'read_at', coalesce(r.read_at,
                   case when m.recipient_kind = 'doctor'
                        then m.read_at end),
                 'unread', (m.recipient_kind = 'doctor'
                            and r.read_at is null and m.read_at is null),
                 'created_at', m.created_at
               ) as row_json, m.created_at as created_at
          from public.tim_messages m
          left join public.tim_message_reads r
            on r.message_id = m.id and r.reader_key = v_reader
         where (m.sender_kind = 'doctor' and m.sender_ref = (v_doc ->> 'name'))
            or (m.recipient_kind = 'doctor' and m.recipient_ref = (v_doc ->> 'name'))
         order by m.created_at desc
         limit 200
      ) s;
    return v_items;

  elsif p_kind = 'rep' then
    v_rep := public.tim_fix23_rep_identity();
    if v_rep is not null then
      if coalesce(v_rep ->> 'scope', '') = '' then
        return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
      end if;
      v_reader := 'rep:' || (v_rep ->> 'email');
      select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
        into v_items
        from (
          select jsonb_build_object(
                   'id', m.id, 'sender_kind', m.sender_kind,
                   'sender_ref', m.sender_ref, 'sender_name', m.sender_name,
                   'recipient_kind', m.recipient_kind,
                   'recipient_ref', m.recipient_ref,
                   'subject', m.subject, 'body', m.body,
                   'mailbox', m.mailbox, 'oversight', false,
                   -- Legacy shared read_at is IGNORED for the Rep
                   -- mailbox: an Admin's old read never marked the
                   -- Rep's mail read (cell 36).
                   'read_at', r.read_at,
                   'unread', (m.recipient_kind = 'rep' and r.read_at is null),
                   'created_at', m.created_at
                 ) as row_json, m.created_at as created_at
            from public.tim_messages m
            left join public.tim_message_reads r
              on r.message_id = m.id and r.reader_key = v_reader
           where (m.recipient_kind = 'rep' or m.sender_kind = 'rep')
             and m.mailbox = (v_rep ->> 'scope')
           order by m.created_at desc
           limit 200
        ) s;
      return v_items;
    end if;
    -- Admin / Super Admin oversight: both mailboxes + legacy rows,
    -- labelled oversight; per-reader state is the admin's own.
    v_role := public.tim_validate_code(btrim(coalesce(p_code, '')));
    if coalesce(v_role, '') not in ('Super Admin', 'Admin') then
      return jsonb_build_object('ok', false, 'error', 'forbidden');
    end if;
    v_reader := 'admin-oversight';
    select coalesce(jsonb_agg(row_json order by created_at desc), '[]'::jsonb)
      into v_items
      from (
        select jsonb_build_object(
                 'id', m.id, 'sender_kind', m.sender_kind,
                 'sender_ref', m.sender_ref, 'sender_name', m.sender_name,
                 'recipient_kind', m.recipient_kind,
                 'recipient_ref', m.recipient_ref,
                 'subject', m.subject, 'body', m.body,
                 'mailbox', m.mailbox, 'oversight', true,
                 'read_at', r.read_at,
                 'unread', (m.recipient_kind = 'rep' and r.read_at is null),
                 'created_at', m.created_at
               ) as row_json, m.created_at as created_at
          from public.tim_messages m
          left join public.tim_message_reads r
            on r.message_id = m.id and r.reader_key = v_reader
         where m.recipient_kind = 'rep' or m.sender_kind = 'rep'
         order by m.created_at desc
         limit 200
      ) s;
    return v_items;
  end if;
  return jsonb_build_object('ok', false, 'error', 'kind_required');
end;
$$;

-- Cell 36: explicit mark-read for ONE opened thread. Same proofs
-- as list; marks only messages addressed to the caller in that
-- thread, under the caller's own reader key.

create or replace function public.tim_mark_my_messages_read(
  p_kind text, p_ref text, p_code text, p_reg_id text,
  p_other_kind text, p_other_ref text, p_subject text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text;
  v_doc jsonb;
  v_rep jsonb;
  v_reader text;
  v_n int;
begin
  if p_kind = 'student' then
    if p_reg_id is null or btrim(p_reg_id) = '' then p_reg_id := p_ref; end if;
    if not public.tim_fix12_student_proof(btrim(coalesce(p_reg_id, '')), p_code) then
      return jsonb_build_object('ok', false, 'error', 'auth_required');
    end if;
    v_reader := 'student:' || btrim(p_reg_id);
    insert into public.tim_message_reads (message_id, reader_key)
    select m.id, v_reader from public.tim_messages m
     where m.recipient_kind = 'student'
       and m.recipient_ref = btrim(p_reg_id)
       and m.sender_kind = p_other_kind
       and m.sender_ref = btrim(coalesce(p_other_ref, ''))
       and coalesce(m.subject, '') = coalesce(p_subject, '')
    on conflict (message_id, reader_key) do nothing;
  elsif p_kind = 'doctor' then
    v_doc := public.tim_fix23_doctor_identity(p_code);
    if v_doc is null then
      return jsonb_build_object('ok', false, 'error', 'doctor_identity_required');
    end if;
    v_reader := 'doctor:' || (v_doc ->> 'name');
    insert into public.tim_message_reads (message_id, reader_key)
    select m.id, v_reader from public.tim_messages m
     where m.recipient_kind = 'doctor'
       and m.recipient_ref = (v_doc ->> 'name')
       and m.sender_kind = p_other_kind
       and m.sender_ref = btrim(coalesce(p_other_ref, ''))
       and coalesce(m.subject, '') = coalesce(p_subject, '')
    on conflict (message_id, reader_key) do nothing;
  elsif p_kind = 'rep' then
    v_rep := public.tim_fix23_rep_identity();
    if v_rep is not null then
      if coalesce(v_rep ->> 'scope', '') = '' then
        return jsonb_build_object('ok', false, 'error', 'rep_scope_required');
      end if;
      v_reader := 'rep:' || (v_rep ->> 'email');
      insert into public.tim_message_reads (message_id, reader_key)
      select m.id, v_reader from public.tim_messages m
       where m.recipient_kind = 'rep'
         and m.mailbox = (v_rep ->> 'scope')
         and m.sender_kind = p_other_kind
         and m.sender_ref = btrim(coalesce(p_other_ref, ''))
         and coalesce(m.subject, '') = coalesce(p_subject, '')
      on conflict (message_id, reader_key) do nothing;
    else
      v_role := public.tim_validate_code(btrim(coalesce(p_code, '')));
      if coalesce(v_role, '') not in ('Super Admin', 'Admin') then
        return jsonb_build_object('ok', false, 'error', 'forbidden');
      end if;
      v_reader := 'admin-oversight';
      insert into public.tim_message_reads (message_id, reader_key)
      select m.id, v_reader from public.tim_messages m
       where m.recipient_kind = 'rep'
         and m.sender_kind = p_other_kind
         and m.sender_ref = btrim(coalesce(p_other_ref, ''))
         and coalesce(m.subject, '') = coalesce(p_subject, '')
      on conflict (message_id, reader_key) do nothing;
    end if;
  else
    return jsonb_build_object('ok', false, 'error', 'kind_required');
  end if;
  get diagnostics v_n = row_count;
  return jsonb_build_object('ok', true, 'marked', v_n, 'reader', v_reader);
end;
$$;

grant execute on function public.tim_list_my_contacts(text, text) to anon, authenticated;

create or replace function public.tim_delete_vault_file(
  p_code text, p_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_n int;
begin
  if p_code is null or btrim(p_code) = '' then
    return jsonb_build_object('ok', false, 'error', 'code_required');
  end if;
  if public.tim_validate_code(btrim(p_code)) is distinct from 'Super Admin' then
    return jsonb_build_object('ok', false, 'error', 'forbidden: Super Admin code required');
  end if;
  if p_id is null or btrim(p_id) = '' then
    return jsonb_build_object('ok', false, 'error', 'file id is required');
  end if;
  delete from public.tim_vault_files where id = btrim(p_id);
  get diagnostics v_n = row_count;
  return jsonb_build_object('ok', true, 'id', btrim(p_id),
    'deleted', v_n,
    'already_gone', v_n = 0,
    'verified_gone', not exists (
      select 1 from public.tim_vault_files where id = btrim(p_id)));
end;
$$;
grant execute on function public.tim_delete_vault_file(text, text)
  to anon, authenticated;

-- Verification: every bogus gate must now refuse.
select public.tim_delete_vault_file('bogus-code-fix23', 'nope') as vault_bogus_expect_forbidden,
       public.tim_list_my_messages('rep', 'rep', 'bogus-code-fix23') as list_bogus_expect_forbidden,
       public.tim_mark_my_messages_read('rep', 'rep', 'bogus-code-fix23', null, 'student', '27120034', '') as mark_bogus_expect_forbidden;
