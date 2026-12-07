-- =====================================================================
-- Trust in Med — AUDIT2 2026-12-07 (F-06): personal-code change must
-- always prove the CURRENT code
-- =====================================================================
-- WHY: tim_google_set_personal_code (Stage 1) IGNORED p_email/p_code
-- whenever a Google JWT existed — so anyone holding an unlocked
-- session could change the owner's personal code WITHOUT knowing the
-- current one, and lock the owner out. The client asked for the
-- current code, but the server never enforced it.
--
-- WHAT: redefines the RPC (same signature, same return contract).
--   * If the account ALREADY has a personal code, the current code
--     MUST be proved (p_code validated server-side), even when the
--     caller holds a valid Google JWT. Otherwise: 'current_required'.
--   * First-time setup (no code yet) still works on JWT alone.
--   * The no-JWT path (email + current code) is unchanged.
-- Run after Stage 1 (tim_security_audit_fix.sql). Idempotent.
-- The client already sends p_code = current code (timGoogleChangeMyCode)
-- and already fails closed on refusal, so no client change is needed.
-- =====================================================================

create or replace function public.tim_google_set_personal_code(
  p_new_hash text, p_email text default null, p_code text default null)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_email text;
  v_updated int := 0;
  v_stored text;
begin
  if p_new_hash is null or length(btrim(p_new_hash)) = 0 then
    return jsonb_build_object('ok', false, 'error', 'hash_required');
  end if;
  v_email := nullif(auth.jwt() ->> 'email', '');
  if v_email is null
     and p_email is not null and p_code is not null
     and public.tim_validate_student_code(p_email, p_code) then
    v_email := lower(btrim(p_email));
  end if;
  if v_email is null then
    return jsonb_build_object('ok', false, 'error', 'auth_required');
  end if;
  -- AUDIT2: a code that already exists can only be replaced by someone
  -- who proves the CURRENT code — a JWT alone is not proof.
  select personal_code_hash into v_stored
    from public.tim_google_users g
   where lower(g.email) = lower(v_email);
  if v_stored is not null and btrim(v_stored) <> '' then
    if p_code is null or length(btrim(p_code)) = 0
       or not public.tim_validate_student_code(v_email, p_code) then
      return jsonb_build_object('ok', false, 'error', 'current_required');
    end if;
  end if;
  update public.tim_google_users g
     set personal_code_hash = btrim(p_new_hash),
         code_changed_at = now(),
         updated_at = now()
   where lower(g.email) = lower(v_email);
  get diagnostics v_updated = row_count;
  if v_updated = 0 then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  return jsonb_build_object('ok', true);
end;
$$;
grant execute on function public.tim_google_set_personal_code(text, text, text) to anon, authenticated;
