// Fix 8 pglite check: run tim_rep_attendance_fix8.sql against a real
// Postgres (pglite) with a minimal stub schema, then probe the new
// behaviour. Needs @electric-sql/pglite once:
//   npm install @electric-sql/pglite   (in this folder or /tmp/pgcheck)
// then:  node fix8-pglite.mjs
// Exit 0 = all green. Set FIX8_REPO to test another checkout.
import { PGlite } from "@electric-sql/pglite";
import fs from "node:fs";

const REPO = process.env.FIX8_REPO || "/home/hatch/workspace/tim-rebuild/fix8/repo";
const sql = fs.readFileSync(REPO + "/tim_rep_attendance_fix8.sql", "utf8");

let pass = 0, fail = 0;
const failures = [];
function check(name, cond, extra) {
  if (cond) { pass++; console.log("  PASS " + name); }
  else { fail++; failures.push(name); console.log("  FAIL " + name + (extra ? " — " + extra : "")); }
}

const db = new PGlite();
// Supabase roles the GRANTs need (pglite has no anon/authenticated).
await db.exec(`do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated; end if;
end $$`);
// Minimal stubs the file needs at creation/call time.
await db.query(`create schema if not exists auth`);
await db.query(`create or replace function auth.jwt() returns jsonb language sql as $$ select '{"email":"rep@example.com"}'::jsonb $$`);
await db.query(`create table if not exists public.tim_google_users (email text, role text, active boolean, linked_student_id text)`);
await db.query(`insert into public.tim_google_users values ('rep@example.com','Representative',true,null), ('girl@example.com','Student',true,'27121161'), ('boy@example.com','Student',true,'27120034')`);
await db.query(`create table if not exists public.tim_roster94 (group_no int, full_name text, university_id text, gender text)`);
await db.query(`insert into public.tim_roster94 values (1,'ابرار ابراهيم','27121161','F'),(2,'احلام علي','27121123','F'),(10,'ابراهيم احمد','27120030','M'),(17,'محمد صادق محمد احمد منيف','27120034','M')`);
await db.query(`create table if not exists public.tim_roster_overrides (id serial primary key, action text, data jsonb, created_at timestamptz default now())`);
await db.query(`insert into public.tim_roster_overrides (action, data) values ('add_student','{"name":"ولد جديد","group":12,"gender":"ذكر","id":"27129999"}')`);
await db.query(`create table if not exists public.tim_students (reg_id text primary key, name text, group_name text, theo_group text, prac_group text, batch text, gender text, updated_at timestamptz)`);
await db.query(`insert into public.tim_students values
  ('27121161','ابرار ابراهيم','1','A','1','11','انثى', now()),
  ('27120034','محمد صادق محمد احمد منيف','17','B','17','11','ذكر', now()),
  ('27129901','بنت بلا جنس','3','A','3','11',NULL, now()),
  ('27129902','ولد بلا جنس','17','B','17','11',NULL, now())`);
await db.query(`create table if not exists public.tim_attendance_sheets (subject text, kind text, grp text, lecture_key text, session_date date, payload jsonb, saved_by_role text, updated_at timestamptz)`);
await db.query(`create table if not exists public.tim_published_schedule (id text primary key, payload jsonb, updated_at timestamptz)`);
await db.query(`create or replace function public.tim_validate_code(p_code text) returns text language sql as $$ select case when p_code='SA-CODE' then 'Super Admin' when p_code='ADMIN-CODE' then 'Admin' else null end $$`);
await db.query(`create or replace function public.tim_validate_student_code(p_email text, p_code text) returns boolean language sql as $$ select false $$`);
// Pre-existing Fix 1 starting state: rep_can_mark = false, doctor ON.
await db.query(`create table if not exists public.tim_attendance_control (id int primary key, doctor_can_mark boolean not null default true, rep_can_mark boolean not null default true, updated_at timestamptz, updated_by text)`);
await db.query(`insert into public.tim_attendance_control values (1, true, false, now(), 'Fix 1 starting state') on conflict (id) do update set rep_can_mark=false`);

// ---- run the Fix 8 file ----------------------------------------------
let runError = null;
try { await db.exec(sql); } catch (e) { runError = e; }
check("tim_rep_attendance_fix8.sql runs clean in pglite", runError === null, runError ? String(runError.message).slice(0, 300) : "");
if (runError) { console.log("\nPASS " + pass + "  FAIL " + fail); process.exit(1); }

// ---- flag flip --------------------------------------------------------
{
  const r = await db.query(`select rep_can_mark, doctor_can_mark from public.tim_attendance_control where id=1`);
  check("rep_can_mark flipped to true", r.rows[0].rep_can_mark === true);
  check("doctor_can_mark preserved (still true)", r.rows[0].doctor_can_mark === true);
}

// ---- tim_roster_theo_letter (the VERIFY probes from the file) ---------
{
  const q = async (...a) => (await db.query(`select public.tim_roster_theo_letter($1,$2,$3) as v`, a)).rows[0].v;
  check("theo_letter('A',17,'انثى') = A (explicit wins)", (await q("A", 17, "انثى")) === "A");
  check("theo_letter('',3,'انثى') = A (cloud girl spelling)", (await q("", 3, "انثى")) === "A");
  check("theo_letter('',17,'ذكر') = B", (await q("", 17, "ذكر")) === "B");
  check("theo_letter('',17,null) = B (prac fallback)", (await q("", 17, null)) === "B");
  check("theo_letter('',3,null) = A (prac fallback)", (await q("", 3, null)) === "A");
  check("theo_letter('',null,null) = '' (never guessed)", (await q("", null, null)) === "");
  check("theo_letter('',17,'F') = A; ('',3,'F') = A (F is female)", (await q("", 17, "F")) === "A" && (await q("", 3, "F")) === "A");
  check("theo_letter('',17,'M') = B (M is male)", (await q("", 17, "M")) === "B");
}

// ---- Rep roster RPC (JWT = rep@example.com) ---------------------------
{
  const r = await db.query(`select public.tim_rep_get_roster94() as v`);
  const rows = r.rows[0].v;
  check("tim_rep_get_roster94 returns the 4 roster tuples", Array.isArray(rows) && rows.length === 4, JSON.stringify(rows));
  const girls = rows.filter(t => t[3] === "F");
  const boys = rows.filter(t => t[3] === "M");
  check("roster tuples: 2 girls (F), 2 boys (M)", girls.length === 2 && boys.length === 2);
  check("girl tuple is [1, name, reg, F]", girls[0][0] === 1 && girls[0][2] === "27121161" && girls[0][3] === "F");
  const o = await db.query(`select public.tim_rep_get_roster_overrides() as v`);
  check("tim_rep_get_roster_overrides returns the 1 override", Array.isArray(o.rows[0].v) && o.rows[0].v.length === 1);
}

// ---- tim_get_my_attendance: auth gate + theo letter -------------------
{
  // Bare call as the Rep JWT (not linked to any student, no code).
  const bare = await db.query(`select public.tim_get_my_attendance('27121161') as v`);
  check("bare reg_id still returns auth_required", bare.rows[0].v && bare.rows[0].v.ok === false && bare.rows[0].v.error === "auth_required");
  // SA code path: girl 'انثى' must come back theo 'A'.
  const girl = await db.query(`select public.tim_get_my_attendance('27121161','SA-CODE') as v`);
  check("girl (gender 'انثى') summary: theo A, label Group A – البنات",
    girl.rows[0].v && girl.rows[0].v.student && girl.rows[0].v.student.theo_group === "A" &&
    girl.rows[0].v.student.theo_label === "Group A – البنات", JSON.stringify(girl.rows[0].v && girl.rows[0].v.student));
  const boy = await db.query(`select public.tim_get_my_attendance('27120034','SA-CODE') as v`);
  check("boy (gender 'ذكر') summary: theo B, label Group B – العيال",
    boy.rows[0].v && boy.rows[0].v.student && boy.rows[0].v.student.theo_group === "B" &&
    boy.rows[0].v.student.theo_label === "Group B – العيال");
  const girlNull = await db.query(`select public.tim_get_my_attendance('27129901','SA-CODE') as v`);
  check("girl with NULL gender + prac 3 -> A (prac fallback)",
    girlNull.rows[0].v && girlNull.rows[0].v.student && girlNull.rows[0].v.student.theo_group === "A");
  const boyNull = await db.query(`select public.tim_get_my_attendance('27129902','SA-CODE') as v`);
  check("boy with NULL gender + prac 17 -> B (was 'A' before Fix 8)",
    boyNull.rows[0].v && boyNull.rows[0].v.student && boyNull.rows[0].v.student.theo_group === "B");
}

// ---- idempotency: run the file a second time --------------------------
{
  let err2 = null;
  try { await db.exec(sql); } catch (e) { err2 = e; }
  check("file is idempotent (second run clean)", err2 === null, err2 ? String(err2.message).slice(0, 200) : "");
  const r = await db.query(`select rep_can_mark from public.tim_attendance_control where id=1`);
  check("flag still true after second run", r.rows[0].rep_can_mark === true);
}

await db.close();
console.log("\n========================================");
console.log("PASS " + pass + "  FAIL " + fail);
if (fail) { console.log("Failures:\n- " + failures.join("\n- ")); process.exit(1); }
console.log("FIX 8 PGLITE: ALL GREEN");
