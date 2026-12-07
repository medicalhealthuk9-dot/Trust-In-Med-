# Trust in Med — Security Audit Report
**Date:** 2026-12-07
**Audited:** repo `medicalhealthuk9-dot/Trust-In-Med-`, branch `main`, base commit `3de090ed` (`index.html`, 29,020 lines) + SQL files in the repo
**Auditor:** Muse (security audit, three independent analysts + live Data API probes)
**Status:** client patch + Stage 1 SQL written in this commit. **Stage 1 SQL must be run once in the Supabase SQL Editor before the RPC fixes are live** (the client falls back gracefully until then). Stage 2 SQL is NOT to be run yet (see §5).

> No access code, password, token, job number or personal code value is written anywhere in this report, in any file, or in any commit. Code values were never examined.

---

## 1. Threat model

- The **anon (publishable) key is embedded in the client** — anyone who opens the app has it. Any table the anon key can touch is public.
- **Any Gmail account can get a Supabase Auth JWT** (open Google OAuth, no domain allow-list). Every policy written `to authenticated using (true)` is therefore open to any Gmail holder, not just Batch 11 students.
- The app's data (roster, attendance, results, lecture files) lives in Supabase; the app's own checks are JavaScript in the browser, which a skilled person can bypass with DevTools or direct API calls.

## 2. Loopholes found — and fixed

Severity: **Critical** = full account/data takeover · **High** = another student's private data or a role · **Medium** = tampering / policy weakness · **Low** = information leak / hygiene.

### Critical

| # | Loophole | Path | Fix (this commit) |
|---|---|---|---|
| C1 | **Any Gmail holder can self-promote to Admin.** `tim_google_users` has `for all to authenticated using (true)`; the entry clamp honours Admin, so a direct PostgREST upsert of `{role:"Admin"}` on one's own row, then a Google sign-in, opens the Admin portal. | `tim_google_users.sql` policies; `timGoogleClampEntryRole` (`index.html`) | Stage 1: reads go through `tim_google_lookup_self` (own row only) and `tim_google_list_users` (server-side role check, never returns `personal_code_hash`). Stage 2 (not yet run): drop the policies entirely; admin writes move to code-checked RPCs. |
| C2 | **Doctor job numbers are enumerable and log in as any doctor.** The client dumped job numbers from `tim_google_users`; job-number-alone login had no rate limit, and job numbers are short numerics. | `timGoogleJobNumberLogin` (`index.html`) | Job-number check now goes through the server-side RPC `tim_doctor_verify_job` (one row or nothing — numbers are never listed). Client-side throttle: 5 failed tries per 10 minutes on the device. Job-number confirmation now lives in session memory only (was forever in localStorage). |
| C3 | **Google entry trusted an unsigned, unverified JWT email from the URL hash.** `timGoogleDecodeJwtEmail` checked only `exp` — no signature, issuer or audience. A crafted `#access_token=<fake JWT>` link could impersonate an Admin/Doctor on a device holding that email's row locally (Super Admin was already clamped to Student, so SA itself was not reachable this way). | `timGoogleRestoreSession`, PATH 1, watchdog (`index.html`) | New `timGoogleVerifiedHashEmail()`: the hash email is accepted only when the Supabase GoTrue session is verified server-side **and** its user email matches. All three hash-entry sites use it. |
| C4 | **Exam results were world-readable/writable via the anon key** (file-based finding). `tim_student_results` had `for select to anon using (true)` and `for all to anon using (true)`. | `tim_student_results.sql` | **Live probe correction (see §3):** the anon hole is NOT live today — no table-level GRANTs exist for anon on that table (anon SELECT returns 42501). The policies are still removed in Stage 1 and access moves to the RPCs `tim_get_my_results` / `tim_save_results`, which also fixes the live functional bug that the app's direct results upload/load is denied in production today. |

### High

| # | Loophole | Path | Fix (this commit) |
|---|---|---|---|
| H1 | **Access codes brute-forceable online without limit.** `tim_validate_code` is granted to anon with no rate limit or lockout. | `tim_access_codes.sql` (`tim_validate_code`) | **Not fully fixable in this client-only patch** — rate limiting needs a server-side attempt counter (Edge Function / new RPC with a attempts table). Mitigation in this commit: `tim_get_code_hashes` deleted (H3) so offline cracking is gone; the owner must still rotate the four weak test codes to long codes in-app (see §6). Flagged for the follow-up. |
| H2 | **Weak hashing.** Single-round unsalted SHA-256 with the published constant salt `"tim::"`. | `tim_hash_code`, `timGoogleSha256Hex` (`index.html`, `tim_access_codes.sql`) | **Not changed in this commit** — changing the hash breaks every stored code at once and needs a coordinated migration (new hash + re-hash on next successful validation). Documented as a follow-up; the immediate risk is reduced by deleting the hash oracle (H3) and by the 8-character minimum for personal codes. |
| H3 | **`tim_get_code_hashes` handed all four role-code hashes to anyone with the anon key** (offline brute-force oracle). `tim_security70.sql` only drops it, so re-running `tim_access_codes.sql` resurrects it. | `tim_access_codes.sql` | Function **deleted from the repo file** and **dropped live by Stage 1 SQL** (`drop function if exists`). `tim_hash_code` EXECUTE revoked from anon/authenticated. |
| H4 | **Legacy gate: Doctor entry by email address alone.** Knowing a doctor's email (not a secret) was enough for a Doctor session. | `initAccessGateListeners` Doctor mode (`index.html`) | Email-only Doctor branch removed (both the submit handler and the mode UI). Doctors enter with their role code, or Google + job-number confirmation. |
| H5 | **localStorage was the authority for roles when the cloud errored/offline** (local-row poisoning, incl. forged Admin/Doctor rows). | `timGoogleLookup`, `timGoogleAutoEnterStored`, `timGoogleApplyRole`, `timGoogleEnterDirect` (`index.html`) | `timGoogleLookup` now marks local-only rows (`_fromLocal`); elevated roles and linked personal-page entry **fail closed** on cloud error/timeout/offline. New `timGoogleCloudLinkedEmails` set records only cloud-confirmed links in this session. |
| H6 | **Personal codes: 4-char minimum, hash readable by every signed-in user, offline-brute-forceable, local-hash login fallback.** | `timGoogleChangeMyCode`, `timGooglePersonalCodeLogin` (`index.html`) | Minimum **8 characters**. Local-hash login fallback **removed** — a code is proven only by the server-side RPC `tim_validate_student_code`; offline/error = failure. The code is kept in memory only (`window.__timStudentPersonalCode`, cleared on lock/sign-out) for the attendance/results RPCs. |
| H7 | **Results + full roster world-readable/writable via anon key** (file-based finding). | `tim_student_results.sql`, `tim_students` policies | **Live probe correction (§3):** results anon access is NOT live (42501, no GRANTs). Roster anon SELECT is live by design (students verify رقم القيد before any session exists); anon INSERT is blocked by RLS (42501). Writes now go through `tim_save_results` (SA/Admin code, server-checked). |
| H8 | **GitHub PAT stored in plaintext in localStorage, surviving logout.** | `GH_CFG_KEY`, `loadGithubCfg`/`saveGithubCfg` (`index.html`) | PAT now lives in **sessionStorage only** (this tab/session), with a one-time migration that moves an old localStorage copy and deletes it there. Full sign-out wipes it. |

### Medium

| # | Loophole | Path | Fix (this commit) |
|---|---|---|---|
| M1 | **Plaintext role codes retained in memory** (`window.__timSessionCode/__timDoctorCode/__timStudentCode`) for the page lifetime. | `index.html` | Cleared on role-switch lock (and the personal code on lock/sign-out). Accepted residual: the codes must live in memory while the session is active; they are never written to storage. |
| M2 | **Logout did not really clear the session.** Cached users (incl. hashes/job numbers), cached roster, job-confirmation map, GitHub PAT, GoTrue token if signOut failed; no dedicated logout button; refresh silently re-entered a linked student. | `timGoogleFullSignOut` (`index.html`) | Full sign-out now wipes the cached users list, cached roster, cached results, job-confirmation map, GitHub config and all retained codes. A visible **"🚪 تسجيل الخروج"** button was added to the personal page (and the lock button in Settings already calls the full logout). |
| M3 | **Representative/Admin could hijack any student's personal page by re-linking their رقم القيد in the panel.** | Panel manage form (`index.html`) | Panel limits were already enforced in handlers; the underlying risk was the unauthenticated direct write (C1/E2). Stage 1 RPC-gates reads; Stage 2 (admin-write RPCs) closes the direct-write path. |
| M4 | **Widely-shared Student code unlocks roster/attendance PII reads.** | `tim_get_attendance`, `tim_get_roster94` (§70/§94 RPCs) | Documented, not changed: the Student code is a shared secret by design. Mitigation: `tim_get_my_attendance` is now caller-bound (§2 F7) so a student's own summary no longer needs the shared code; the full-register RPCs remain code-gated for staff. Rotating the Student code after sharing is an owner action (§6). |
| M5 | **`tim_set_codes` callable by anon, guessable.** | `tim_access_codes.sql` | Guarded only by the current Super Admin code (server-side check). No change in this commit beyond H3; rotating the SA code (§6) is the mitigation. |

### Low

| # | Loophole | Path | Fix (this commit) |
|---|---|---|---|
| L1 | Wrong-code vs offline error oracle (tells an attacker whether the code or the network failed). | Access gate (`index.html`) | Accepted — the distinction is needed for usability; no code value is revealed. |
| L2 | `timMarkValidated` persists `{role, at}` in localStorage. | `index.html` | Accepted residual — role + timestamp only, no code; the role is re-derived from the cloud on boot. |
| L3 | Anon key embedded in the page (harmless only if RLS is sound). | `index.html` | Accepted — the key is public by design; this audit's Stage 1/2 work is exactly the RLS hardening that makes it safe. |

### Findings from Part 3 (personal pages / personal code / results / attendance / lectures)

| # | Loophole | Path | Fix (this commit) |
|---|---|---|---|
| F1 | Results anon read/write/overwrite all (same as C4/E1). | `tim_student_results` | Stage 1 RPCs + policy drops (see C4). |
| F2 | `tim_google_users` any-Gmail read/write/delete, self-promotion to Admin, hijack links, overwrite hashes, delete (same as C1/E2). | `tim_google_users` policies | Stage 1 RPCs; Stage 2 closes direct writes. |
| F3 | Personal-code hash exposed + trivially brute-forceable (constant salt, min 4 chars, no per-user salt, no slow hash; local-hash fallback). | `timGooglePersonalCodeLogin`, `timGoogleChangeMyCode` | See H6. |
| F4 | Changing the personal code needed no old code/re-auth and could silently fail to save (retries dropped `personal_code_hash` yet returned success). | `timGoogleSaveUser`, `timGoogleChangeMyCode` | Change now requires proving the **current code** server-side (first-time setup exempt), minimum 8 chars, saves via `tim_google_set_personal_code` (JWT- or current-code-bound), **verifies the new code works server-side** before reporting success, and never strips the hash in retries; a cloud failure now fails loudly. The form has a new "رمزك الحالي" field. |
| F5 | **FLOW B block was fail-open** (offline/timeout/RLS denial/duplicate reg_id → the check returned `false` → entry). | `timGoogleStudentHasPersonalCode`, رقم القيد prompt | The check now returns `true` / `false` / **`"unknown"`** and runs through the boolean-only RPC `tim_student_has_personal_code` (no hash ever selected). On `"unknown"` the prompt **refuses entry** ("تعذّر التحقق…") instead of entering. |
| F6 | **Fabricated localStorage link opened a victim's page offline** (EnterDirect trusted a local row synchronously; auto-entry kept a stored link when unverified). | `timGoogleEnterDirect`, `timGoogleAutoEnterStored`, `timGoogleApplyRole` | Linked entry now requires a cloud-confirmed link in this session; otherwise it verifies first and falls back to the رقم القيد prompt. Auto-entry fails closed on timeout/local-only. |
| F7 | **reg_id alone was the key to attendance and results** — neither RPC bound to the caller (`tim_get_my_attendance` took any reg_id; roster world-readable). | `tim_get_my_attendance`, `timResultsLoadMine` | Both RPCs are now caller-bound: Google JWT (linked email) **or** personal-code proof (`p_code`). A bare reg_id returns `auth_required` / empty set. Client passes the in-memory personal code where it has one. |
| F8 | **Full batch attendance register obtainable with the shared student code; unlinked name lookup showed any student's full record including رقم القيد.** | `tim_get_attendance`, `renderTimAttStudentSection` / `timAttStuResultsHtml` | The unlinked name lookup now requires **رقم القيد proof** (same gate as printing) before showing a record, and the record header **masks رقم القيد** (shows only the last 2 digits). Linked students were already limited to their own record. The code-gated full-register RPC is a staff tool (see M4). |
| F9 | Lecture upload has no subject/group binding; schedule forgeable via `tim_workspace_state` (any signed-in user can write). | Lecture upload, `tim_workspace_state` | **Not fixed in this commit** — needs the Stage 2 admin-write RPC migration (workspace save RPC with SA/Admin code check). Documented for the follow-up. |
| F10 | Admin panels: handlers check roles in-page, but the database does not (`ui.role` is flippable from DevTools; direct Supabase calls bypass). | Panel handlers, RLS policies | Partially fixed: results save/load and the Google-users list are now server-checked (Stage 1 RPCs). Full closure needs Stage 2 + the admin-write RPC migration. |
| F11 | Local results mirror holds all students' results on the SA device. | `trust_in_med_student_results_v1` (localStorage) | Accepted residual — the mirror is the SA device's offline copy; it is never synced to another device and is wiped on sign-out. |

### RLS / anon-key exposure — per-table matrix (from the SQL files)

| Table | anon SELECT / INSERT / UPDATE / DELETE | authenticated |
|---|---|---|
| `tim_access_codes` | NO / NO / NO / NO (no policies, RPC-only) | NO / NO / NO / NO |
| `tim_google_users` | NO / NO / NO / NO (anon) | **YES / YES / YES / YES** (`using (true)`) — **E2, Stage 2** |
| `tim_students` | **YES** SELECT / NO writes | YES / YES / YES / YES — **E3, Stage 2** |
| `tim_student_results` | file says YES/YES/YES/YES; **live probe: 42501, no GRANTs — NOT live** | policies were `to anon` only, so authenticated also failed — **fixed by the RPC migration (F1)** |
| `tim_attendance_sheets`, `tim_roster_overrides`, `tim_lecture_files`, `tim_roster94` | NO across the board (no policies, RPC-gated) | NO across the board |
| `tim_workspace_state`, `tim_vault_files` | NO anon | **YES / YES / YES / YES** (only `auth.uid() is not null`) — **E5, Stage 2** |
| `tim_doctor_plans`, `tim_published_schedule`, `tim_announcements`, `tim_doctor_accounts`, `tim_attendance_control`, `tim_notify_poll`, `tim_codes_info` | **SQL files missing from the repo snapshot — unverified** (most dangerous unknown: `tim_doctor_accounts` holds doctor private-code hashes) | — |

RPC exposure: `tim_validate_code` (anon, unlimited brute-force oracle — H1, needs server-side rate limiting); `tim_validate_student_code` (boolean only, no enumeration signal, but a brute-force oracle — same follow-up); `tim_set_codes` (anon, guarded only by the current SA code — M5); `tim_hash_code` (EXECUTE revoked in Stage 1).

---

## 3. Live probes (2026-12-07, Data API with the publishable key)

These corrected some file-based verdicts — file analysis alone overstated two holes:

- `tim_student_results` anon SELECT → **42501 permission denied**; anon DELETE of a nonexistent row → 42501. **The anon results hole (E1/F1/H7) is NOT live for anon: no table-level GRANTs exist.** Consequence: the app's direct-table results upload/load likely **fails in production today** — the RPC migration in this commit also fixes that live functional bug.
- `tim_students` anon SELECT works (roster readable, by design); anon INSERT → 42501 RLS violation.
- `tim_google_users` anon INSERT → 42501 RLS violation; anon SELECT returned `[]` (table was wiped, count 0 — cannot distinguish policy from empty table).
- `tim_get_code_hashes` RPC → **PGRST202 not found** — the §70 drop IS live (H3 resurrection is NOT live today; the repo-file deletion prevents it coming back).
- `tim_validate_code` RPC works (returns null for a bogus code — brute-force oracle confirmed live, H1).
- `tim_get_my_attendance` enumeration confirmed live before this fix (reg_id `27121161` → that student's name, groups, held counts). **Closed by the Stage 1 SQL (F7).**

## 4. Verification — Flow A and Flow B

### Flow A — a student CAN change their personal code from their personal page

**Verdict: YES, it works — and it is now stricter and verifiable.**

Code path (after this commit): personal page → "🔑 تغيير رمز حسابي" button (`#sp-change-code-btn`) → form `#sp-change-code-form` (new code ×2 + **current code** `#sp-cur-code`) → submit handler → `timGoogleChangeMyCode(new, confirm, current)` → (1) minimum 8 chars; (2) if a code already exists, proves the **current code** server-side via `tim_validate_student_code`; (3) hashes with SHA-256 `tim::`+code; (4) saves via `tim_google_set_personal_code` (JWT- or current-code-bound to the caller's own row), direct upsert only while the SQL is not run; (5) **verifies the new code works** with `tim_validate_student_code` before reporting success — a cloud failure now fails loudly instead of silently reporting success. Hashed-only confirmed: the plaintext code is never displayed and never stored; the Super Admin sees only the change date.

Harness: the SHA-256 implementation was verified against Node's `crypto` (identical output for the same input). The full round-trip (student sets a code → signs out → signs back in with Google email + code) still needs a real student account to click through — see §6.

### Flow B — NO other student can open a student's page with that student's رقم القيد

**Verdict: BLOCKED on the happy path, and now fail-closed in the cases that used to fail open.**

- **Fresh device, different Google email:** the رقم القيد prompt checks `timGoogleStudentHasPersonalCode(email, reg_id)` first. If a personal code exists, the prompt refuses ("هذا الطالب له رمز شخصي — رقم القيد لم يعد يفتح الصفحة…") and entry needs Google email + personal code. The check now runs through the boolean-only RPC `tim_student_has_personal_code` and returns `"unknown"` on any error/timeout/offline/RLS denial — and on `"unknown"` the prompt **refuses entry** instead of entering (this was the fail-open hole, F5).
- **Same device / same Google session:** the auto-entry and direct-entry paths used to skip the prompt and any code check when a link existed. Now a linked entry requires a **cloud-confirmed link in this session** (`timGoogleCloudLinkedEmails`); a local-only link is verified against the cloud first, and on failure the رقم القيد prompt is shown (F6). The personal code is still not a session lock for an already-linked device — a student who is already signed in on their own device stays signed in — but a *different* student on the same device cannot open the victim's page: the per-email identity reset (commit `acb66f9d`) plus the cloud-verified link means the new email gets its own prompt, and the victim's رقم القيد is refused because a personal code exists.
- **Duplicate رقم قيد:** `maybeSingle()` errors on duplicate reg_ids — now treated as `"unknown"` → entry refused (was: entered).
- Harness: `timGoogleStudentHasPersonalCode` tested with stubs — local hash hit → `true`; no client → `"unknown"`; RPC true → `true`; RPC false → `false`; RPC timeout → `"unknown"`; RPC error → `"unknown"`. **42/42 harness checks pass** (see §7).

---

## 5. What this commit contains

- `index.html` — all client fixes above (C2, C3, H4, H5, H6, H8, M2, F4–F8; `sw.js` cache bumped v7 → v8).
- `tim_security_audit_fix.sql` — **Stage 1, safe to run now** (new RPCs, results policy drops + grant revokes, hardened `tim_get_my_attendance`, `tim_get_code_hashes` drop guard, `tim_hash_code` revoke). Run it once in the Supabase SQL Editor **after** this deploy.
- `tim_security_audit_stage2.sql` — **DO NOT RUN YET.** Drops the `tim_google_users` / `tim_students` / `tim_workspace_state` / `tim_vault_files` permissive policies. It may only run after the follow-up client migration to admin-write RPCs (listed in the file); running it now would lock the Super Admin/Admin out of their own panels.
- `tim_access_codes.sql` — `tim_get_code_hashes` definition + grant deleted (H3).
- `tim_student_results.sql` — permissive anon policies replaced by drops + revoke (F1/E1).
- `sw.js` — cache `trustinmed-v7` → `trustinmed-v8`.
- `SECURITY_AUDIT_2026-12-07.md` — this report.

## 6. What was NOT verified end-to-end (the user is the tester)

Exact test steps — run these on a real phone after the deploy + after Stage 1 SQL is run:

1. **Flow A (change code):** sign in with Google as a student → open your personal page → "🔑 تغيير رمز حسابي" → enter the current code (leave empty the first time), a new code of 8+ characters twice → "تم تغيير رمز حسابك بنجاح". Then sign out (new "🚪 تسجيل الخروج" button) → sign in with Google email + the new personal code → your page opens. If the current code is wrong, the change must be refused.
2. **Flow B (fresh device):** on a second phone/browser, sign in with a *different* Google email → enter the first student's رقم القيد → you must see "هذا الطالب له رمز شخصي — رقم القيد لم يعد يفتح الصفحة" and NOT the student's page. Then use Google email + personal code → the page opens.
3. **Flow B (same device):** on the first student's device, sign out, sign in with a different Google email → the app must show the رقم القيد prompt (not the first student's page); entering the first student's رقم القيد must be refused as in test 2.
4. **Doctor job number:** a doctor signs in with Google, confirms the job number once; a wrong job number must be refused; after 5 wrong tries in 10 minutes the form must refuse further tries on that device.
5. **Results upload:** Super Admin uploads a real results file (Excel or PDF) → saves → a student opens "نتيجتي" and sees only their own subjects; another student's رقم القيد must not reveal their results.
6. **Attendance summary:** a linked student opens their personal page → "ملخص حضوري" loads automatically (no hanging), showing only their own marks.
7. **Admin panel:** Super Admin opens "المستخدمون (Google)" — the list loads; a plain student Google account must see an empty list (no rows, no hashes).

## 7. Automated verification done in this commit

- `node --check` on the extracted inline script — **pass**.
- Node harness (`harness.js` logic, run locally against the patched file — not committed): **42/42 pass**, covering: SHA-256 correctness vs Node crypto, the print/proof gate (correct/wrong/empty/no-id/whitespace), the entry-role clamp (SA→Student, مندوب→Student, Admin survives, Doctor only with a job number), `timGoogleStudentHasPersonalCode` true/false/unknown in all five stubbed states, and 20 source assertions that the fixes are present and the removed holes are gone.
- Live-file check after deploy: the production `index.html` must be byte-identical to the pushed file (SHA-256 recorded in the deploy verification; see the commit message / deploy log).
- **Not done:** a real Google sign-in round-trip on a real device; the panel manage/delete flows clicked through live as SA/Admin/مندوب; live RLS behaviour for the missing tables (`tim_doctor_plans`, `tim_published_schedule`, `tim_announcements`, `tim_doctor_accounts`, `tim_attendance_control`, `tim_notify_poll`, `tim_codes_info`); actual code strength/length (no code values were examined).

## 8. Remaining work (follow-ups, NOT in this commit)

1. **Run `tim_security_audit_fix.sql` once** in the Supabase SQL Editor (owner signs in via GitHub himself — the saved Supabase password is wrong; do not retry it). Then re-run the §6 tests.
2. **Rotate all four weak test access codes** in-app (Super Admin first), and the Student code if it was ever shared widely — H1 (unlimited guessing) has no server-side rate limit yet.
3. **Server-side rate limiting** for `tim_validate_code` / `tim_validate_student_code` / job-number login (attempts table + lockout, or an Edge Function). Client-side throttle (C2) only covers one device.
4. **Hash migration** (H2): move from single-round SHA-256 `tim::` to a slow, per-user-salted hash — needs a coordinated migration, not a flag flip.
5. **Stage 2 + admin-write RPC migration** (C1/E2/E3/E5/F9/F10): `tim_google_admin_upsert`, `tim_google_admin_delete`, `tim_google_record_signin` (JWT-bound), `tim_students_sync`, `tim_workspace_save` — then run `tim_security_audit_stage2.sql`.
6. **Lecture upload subject/group binding** (F9) and schedule forgeability — part of the Stage 2 migration.
7. **Obtain the missing SQL files** (`tim_doctor_accounts` etc.) and live-probe them; reconcile the duplicate-رقم القيد sets (the source roster PDF has 4 duplicate numbers only the owner can resolve).
8. **Deploy-order discipline** (E10): keep ONE ordered deploy script; never re-run `tim_access_codes.sql`, `tim_privacy94.sql` or `tim_security70.sql` individually after §70/§94 — they resurrect no-code readers and the hash oracle.

---
*Commit: the commit that adds this file (audit base `3de090ed`). Deployment status is recorded in the deploy verification log, not in this file, so the file itself never goes stale.*
