// Bundle A4 SQL #44 pglite simulation (NOT live/phone proof).
// Actor resolver stubbed by contract (kind from dummy proof word);
// real tim_fix23_actor23 runs on Supabase after parent runs #44.
// Dummy codes only.
import { PGlite } from "/home/hatch/workspace/tim-phase2-tests/node_modules/@electric-sql/pglite/dist/index.js";
import fs from "node:fs";
const REPO = "/home/hatch/workspace/tim-rebuild/full-qa/repo";
const sql = fs.readFileSync(REPO + "/tim_bundle_a4_rotation_status.sql", "utf8");
let pass = 0, fail = 0;
const check = (n, c, x) => { if (c) { pass++; console.log("  PASS " + n); } else { fail++; console.log("  FAIL " + n + (x !== undefined ? " — " + JSON.stringify(x) : "")); } };
const db = new PGlite();
const q = async (s, p) => (await db.query(s, p)).rows;
const one = async (s, p) => (await q(s, p))[0];

await db.exec(`
do $$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated; end if;
end $$;
create table public.tim_access_codes (id text primary key, student_hash text,
  doctor_hash text, admin_hash text, super_hash text,
  codes_version int not null default 0, updated_at timestamptz default now());
insert into public.tim_access_codes values ('official','h1','h2','h3','h4',1,now());
create table public.tim_audit_log (id bigserial primary key, action text not null,
  details text, actor_role text, actor_name text, actor_email text,
  created_at timestamptz not null default now());
-- actor contract stub: dummy proof word -> kind; anything else null
create or replace function public.tim_fix23_actor23(p_code text)
returns jsonb language sql as $$
  select case btrim(coalesce(p_code,''))
    when 'dummy-super-proof' then jsonb_build_object('kind','super')
    when 'dummy-admin-proof' then jsonb_build_object('kind','admin')
    when 'dummy-rep-proof' then jsonb_build_object('kind','rep')
    when 'dummy-doctor-proof' then jsonb_build_object('kind','doctor-shared')
    else null end $$;
insert into public.tim_audit_log (action, details, created_at)
values ('ACCESS_CODES_ROTATED', 'roles changed: super,admin version 2', now() - interval '2 days');
`);

await db.exec(sql);
await db.exec(sql); // idempotent: run twice
check("sql loads twice (idempotent)", true);

let r = (await one(`select public.tim_a4_rotation_status('bogus-dummy') as s`)).s;
check("bogus refused", r.ok === false && r.error === "forbidden", r);
r = (await one(`select public.tim_a4_rotation_status('') as s`)).s;
check("empty refused", r.ok === false, r);
r = (await one(`select public.tim_a4_rotation_status(null) as s`)).s;
check("null refused (NULL-gate safe)", r.ok === false, r);
r = (await one(`select public.tim_a4_rotation_status('dummy-rep-proof') as s`)).s;
check("rep refused", r.ok === false, r);
r = (await one(`select public.tim_a4_rotation_status('dummy-doctor-proof') as s`)).s;
check("doctor-shared refused", r.ok === false, r);

r = (await one(`select public.tim_a4_rotation_status('dummy-super-proof') as s`)).s;
check("super ok, seeded partial roles", r.ok === true && r.all_rotated === false
  && r.needs_rotation === true && r.rotated_roles.length === 2, r);
check("version surfaced, no hash/code keys", r.codes_version === 1
  && !JSON.stringify(r).match(/hash|h1|h2|h3|h4/), r);
check("last_rotated_at seeded", !!r.last_rotated_at, r);

r = (await one(`select public.tim_a4_rotation_status('dummy-admin-proof') as s`)).s;
check("admin ok", r.ok === true, r);

// Future rotation audit insert -> trigger unions roles, all four done.
await db.exec(`insert into public.tim_audit_log (action, details)
  values ('ACCESS_CODES_ROTATED', 'roles changed: doctor,student version 3');
  update public.tim_access_codes set codes_version = 3, updated_at = now() where id='official';`);
r = (await one(`select public.tim_a4_rotation_status('dummy-super-proof') as s`)).s;
check("trigger union -> all_rotated", r.all_rotated === true && r.needs_rotation === false
  && r.rotated_roles.length === 4 && r.codes_version === 3, r);

// Non-rotation audit rows never touch the state.
await db.exec(`insert into public.tim_audit_log (action, details)
  values ('SOMETHING_ELSE', 'roles changed: super version 99');`);
r = (await one(`select public.tim_a4_rotation_status('dummy-super-proof') as s`)).s;
check("other actions ignored", r.codes_version === 3 && r.all_rotated === true, r);

// Audit pruning cannot erase the durable state.
await db.exec(`delete from public.tim_audit_log;`);
r = (await one(`select public.tim_a4_rotation_status('dummy-super-proof') as s`)).s;
check("state survives audit prune", r.all_rotated === true && !!r.last_rotated_at, r);

console.log(`bundle-a4-pglite: ${pass}/${pass + fail}`);
process.exit(fail ? 1 : 0);
