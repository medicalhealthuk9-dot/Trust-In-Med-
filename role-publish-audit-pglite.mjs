// Fix 12 pglite check: run tim_role_publish_fix12.sql against a real
// Postgres (pglite) with a minimal stub schema, then probe the new
// behaviour. Needs @electric-sql/pglite once (already in
// /tmp/pgcheck/node_modules); run from there:
//   cd /tmp/pgcheck && node /home/hatch/workspace/tim-rebuild/fix12/repo/role-publish-audit-pglite.mjs
// Exit 0 = all green. Set FIX12_REPO to test another checkout.
import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";

const REPO = process.env.FIX12_REPO || "/home/hatch/workspace/tim-rebuild/fix12/repo";
const sql = fs.readFileSync(REPO + "/tim_role_publish_fix12.sql", "utf8");

let pass = 0, fail = 0;
const failures = [];
function check(name, cond, extra) {
  if (cond) { pass++; console.log("  PASS " + name); }
  else { fail++; failures.push(name); console.log("  FAIL " + name + (extra ? " — " + extra : "")); }
}

const db = new PGlite();
await db.exec(`do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated; end if;
end $$`);
// auth.jwt() stub: reads the current test email from a setting.
await db.exec(`create schema if not exists auth;
create or replace function auth.jwt() returns jsonb language sql as $$
  select jsonb_build_object('email', current_setting('app.jwt_email', true))
$$;`);
// Minimal tables the file touches.
await db.exec(`create table if not exists public.tim_google_users (
  email text primary key, role text, name text, active boolean default true
);
create table if not exists public.tim_announcements (
  id uuid primary key default gen_random_uuid(),
  title text, body text, created_by text, created_by_role text,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);
create table if not exists public.tim_doctor_plans (
  doctor_name text primary key, plans jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now()
);
insert into public.tim_google_users (email, role, name, active) values
  ('rep@x.test', 'Representative', 'مندوب الدفعة', true),
  ('rep2@x.test', 'Representative', 'مندوبة أخرى', true),
  ('stu@x.test', 'Student', 'طالب', true)
on conflict (email) do nothing;`);
// Stubs for the Fix 1 helpers the plans gate calls.
await db.exec(`create or replace function public.tim_fx1_any_code_role(p_code text) returns text language sql as $$
  select case btrim(p_code)
    when 'DOC-TOKEN' then 'Doctor'
    when 'DOC67' then 'Doctor'
    when 'DOC-CODE' then 'Doctor'
    when 'ADMIN-CODE' then 'Admin'
    when 'SA-CODE' then 'Super Admin'
    else null end
$$;
create or replace function public.tim_fx1_resolve_actor(p_code text, p_actor_email text) returns jsonb language sql as $$
  select case btrim(p_code)
    when 'DOC-TOKEN' then '{"ok": true, "role": "Doctor", "bound": true, "name": "د. أحمد"}'::jsonb
    when 'DOC67' then '{"ok": true, "role": "Doctor", "bound": true, "name": "د. سارة"}'::jsonb
    when 'DOC-CODE' then '{"ok": true, "role": "Doctor", "bound": false, "name": null}'::jsonb
    when 'ADMIN-CODE' then '{"ok": true, "role": "Admin", "bound": false, "name": null}'::jsonb
    when 'SA-CODE' then '{"ok": true, "role": "Super Admin", "bound": false, "name": null}'::jsonb
    else '{"ok": false}'::jsonb end
$$;`);

async function setJwt(email) {
  await db.exec(`select set_config('app.jwt_email', '${email}', false)`);
}

// ---- run the Fix 12 file ----------------------------------------------
let runError = null;
try { await db.exec(sql); } catch (e) { runError = e; }
check("tim_role_publish_fix12.sql runs clean in pglite", runError === null, runError ? String(runError.message).slice(0, 300) : "");
if (runError) { console.log("\nPASS " + pass + "  FAIL " + fail); process.exit(1); }

// ---- F2: Rep post -------------------------------------------------------
await setJwt("");
{
  const r = await db.query(`select public.tim_rep_post_announcement('t', 'b', 24, 'ALL') as v`);
  check("F2: post with no JWT is refused", r.rows[0].v && r.rows[0].v.ok === false);
}
await setJwt("stu@x.test");
{
  const r = await db.query(`select public.tim_rep_post_announcement('t', 'b', 24, 'ALL') as v`);
  check("F2: post as a Student is refused", r.rows[0].v && r.rows[0].v.ok === false);
}
await setJwt("rep@x.test");
let annId = null;
{
  const r = await db.query(`select public.tim_rep_post_announcement('تأجيل', 'تأجلت محاضرة الغد', 168, 'prac-17') as v`);
  check("F2: Rep posts a prac-17 announcement", r.rows[0].v && r.rows[0].v.ok === true && r.rows[0].v.target_scope === "prac-17", JSON.stringify(r.rows[0].v));
  annId = r.rows[0].v && r.rows[0].v.id;
  const row = await db.query(`select created_by_role, created_by_email, target_scope, title from public.tim_announcements where id = $1`, [annId]);
  check("F2: row stamped Representative + JWT email + scope", row.rows.length === 1 && row.rows[0].created_by_role === "Representative" && row.rows[0].created_by_email === "rep@x.test" && row.rows[0].target_scope === "prac-17");
}
{
  const r = await db.query(`select public.tim_rep_post_announcement('x', 'y', 24, 'prac-99') as v`);
  check("F2: bad scope refused, nothing written", r.rows[0].v && r.rows[0].v.ok === false && r.rows[0].v.error === "invalid target scope");
  const n = await db.query(`select count(*)::int as c from public.tim_announcements where title = 'x'`);
  check("F2: bad-scope post wrote no row", n.rows[0].c === 0);
}
{
  const r = await db.query(`select public.tim_rep_post_announcement('   ', 'y', 24, 'ALL') as v`);
  check("F2: empty title refused", r.rows[0].v && r.rows[0].v.ok === false);
}

// ---- F2: Rep list + delete ----------------------------------------------
{
  const r = await db.query(`select public.tim_rep_list_announcements() as v`);
  check("F2: Rep list returns the posted row", Array.isArray(r.rows[0].v) && r.rows[0].v.length === 1 && r.rows[0].v[0].target_scope === "prac-17" && r.rows[0].v[0].created_by_email === "rep@x.test", JSON.stringify(r.rows[0].v));
}
await setJwt("");
{
  const r = await db.query(`select public.tim_rep_list_announcements() as v`);
  check("F2: list with no JWT is refused", r.rows[0].v && r.rows[0].v.ok === false);
}
await setJwt("rep2@x.test");
{
  const r = await db.query(`select public.tim_rep_delete_announcement($1::uuid) as v`, [annId]);
  check("F2: another Rep cannot delete this Rep's announcement", r.rows[0].v && r.rows[0].v.ok === false && r.rows[0].v.error === "not_found_or_not_yours");
}
await setJwt("rep@x.test");
{
  const r = await db.query(`select public.tim_rep_delete_announcement($1::uuid) as v`, [annId]);
  check("F2: own Rep deletes his announcement", r.rows[0].v && r.rows[0].v.ok === true);
  const n = await db.query(`select count(*)::int as c from public.tim_announcements where id = $1`, [annId]);
  check("F2: deleted row is really gone from the table", n.rows[0].c === 0);
  const r2 = await db.query(`select public.tim_rep_delete_announcement($1::uuid) as v`, [annId]);
  check("F2: deleting the same id again is refused", r2.rows[0].v && r2.rows[0].v.ok === false);
}

// ---- F1: doctor plans publish -------------------------------------------
{
  const r = await db.query(`select public.tim_publish_doctor_plans('DOC-TOKEN', 'د. أحمد', '[{"topic":"قلب"}]'::jsonb) as v`);
  check("F1: job-number doctor (session token) publishes HIS plans", r.rows[0].v && r.rows[0].v.ok === true && r.rows[0].v.doctor === "د. أحمد", JSON.stringify(r.rows[0].v));
}
{
  const r = await db.query(`select public.tim_publish_doctor_plans('DOC-TOKEN', 'د. سارة', '[{"topic":"قلب"}]'::jsonb) as v`);
  check("F1: doctor publishing under ANOTHER name is refused", r.rows[0].v && r.rows[0].v.ok === false && r.rows[0].v.error === "doctor_mismatch");
}
{
  const r = await db.query(`select public.tim_publish_doctor_plans('DOC67', 'د. سارة', '[{"topic":"صدر"}]'::jsonb) as v`);
  check("F1: §67 private-code doctor publishes HIS plans", r.rows[0].v && r.rows[0].v.ok === true);
}
{
  const r = await db.query(`select public.tim_publish_doctor_plans('DOC-CODE', 'د. أحمد', '[]'::jsonb) as v`);
  check("F1: shared-code doctor with no bound account is refused", r.rows[0].v && r.rows[0].v.ok === false && r.rows[0].v.error === "doctor_not_bound");
}
{
  const r = await db.query(`select public.tim_publish_doctor_plans('ADMIN-CODE', 'د. سارة', '[{"topic":"صدر"}]'::jsonb) as v`);
  check("F1: Admin publishes for any doctor", r.rows[0].v && r.rows[0].v.ok === true);
}
{
  const r = await db.query(`select public.tim_publish_doctor_plans('WRONG', 'د. أحمد', '[]'::jsonb) as v`);
  check("F1: wrong code refused", r.rows[0].v && r.rows[0].v.ok === false && r.rows[0].v.error === "invalid_code");
}
{
  const r = await db.query(`select public.tim_publish_doctor_plans('DOC-TOKEN', 'د. أحمد', '[{"topic":"قلب"}]'::jsonb, 'doc@x.test') as v`);
  check("F1: 4-arg overload (actor hint) works", r.rows[0].v && r.rows[0].v.ok === true, JSON.stringify(r.rows[0].v));
}
{
  const row = await db.query(`select plans from public.tim_doctor_plans where doctor_name = 'د. أحمد'`);
  check("F1: plans row is really in the table", row.rows.length === 1 && Array.isArray(row.rows[0].plans) && row.rows[0].plans.length === 1);
  const r = await db.query(`select public.tim_publish_doctor_plans('DOC-TOKEN', 'د. أحمد', '[]'::jsonb) as v`);
  const row2 = await db.query(`select plans from public.tim_doctor_plans where doctor_name = 'د. أحمد'`);
  check("F1: empty array clears the doctor's set (plan delete reaches the cloud)", r.rows[0].v && r.rows[0].v.ok === true && Array.isArray(row2.rows[0].plans) && row2.rows[0].plans.length === 0);
}

// ---- functions + column really exist ------------------------------------
{
  const fns = await db.query(`select proname, pg_get_function_identity_arguments(oid) as args from pg_proc where proname in ('tim_rep_post_announcement','tim_rep_list_announcements','tim_rep_delete_announcement','tim_publish_doctor_plans','tim_rep_jwt_email') order by proname, args`);
  const sigs = fns.rows.map(r => r.proname + "(" + r.args + ")");
  check("all six Fix 12 functions exist with the right signatures", sigs.includes("tim_rep_post_announcement(p_title text, p_body text, p_hours integer, p_target_scope text)") && sigs.includes("tim_rep_list_announcements()") && sigs.includes("tim_rep_delete_announcement(p_id uuid)") && sigs.includes("tim_publish_doctor_plans(p_code text, p_doctor text, p_plans jsonb)") && sigs.includes("tim_publish_doctor_plans(p_code text, p_doctor text, p_plans jsonb, p_actor_email text)") && sigs.includes("tim_rep_jwt_email()"), sigs.join(" | "));
  const col = await db.query(`select count(*)::int as c from information_schema.columns where table_name = 'tim_announcements' and column_name = 'created_by_email'`);
  check("created_by_email column exists on tim_announcements", col.rows[0].c === 1);
}

console.log("\nPASS " + pass + "  FAIL " + fail);
if (fail) { console.log("Failures:\n- " + failures.join("\n- ")); process.exit(1); }
console.log("ROLE PUBLISH AUDIT (FIX 12) PGLITE: ALL GREEN");
