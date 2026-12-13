// Bundle A2 — hash upgrade: single-round SHA-256 tim:: -> bcrypt (2026-12-13).
// Simulation only — never phone proof. SQL #43 parent runs after #42.
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const html = (fs.readFileSync(path.join(__dirname, "index.html"), "utf8") + (fs.existsSync(path.join(__dirname,"tim-app.js"))?fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8"):""));
const sqlPath = path.join(__dirname, "tim_bundle_a2_hash_upgrade.sql");
const sql = fs.existsSync(sqlPath) ? fs.readFileSync(sqlPath, "utf8") : "";
function extractFn(name) {
  let i = html.indexOf("function " + name + "(");
  if (i >= 6 && html.slice(i - 6, i) === "async ") i -= 6;
  assert.ok(i >= 0, name + " exists");
  let d = 0, st = false;
  for (let k = i; k < html.length; k++) {
    if (html[k] === "{") { d++; st = true; }
    else if (html[k] === "}") { d--; if (st && d === 0) return html.slice(i, k + 1); }
  }
  throw new Error("unbalanced " + name);
}
function loadA2(rpcImpl) {
  const calls = [];
  const ctx = {
    console,
    supabaseClient: { rpc: (name, args) => { calls.push([name, args]); return rpcImpl(name, args, calls.length); } },
    timWithTimeout: (p) => p,
  };
  vm.createContext(ctx);
  vm.runInContext(extractFn("timA2IsMissingRpcA2"), ctx);
  vm.runInContext(extractFn("timA2CodeFirstRpcA2"), ctx);
  return { ctx, calls };
}

test("a2-1 code-first RPC: plaintext overload tried first, success needs no fallback", async () => {
  const { ctx, calls } = loadA2(async () => ({ data: { ok: true }, error: null }));
  const r = await ctx.timA2CodeFirstRpcA2("tim_google_set_personal_code",
    { p_new_hash: "h", p_email: "a@b.c", p_code: "cur", p_new_code: "DummyCode99" },
    { p_new_hash: "h", p_email: "a@b.c", p_code: "cur" }, 7000);
  assert.equal(r.data.ok, true);
  assert.equal(calls.length, 1);
  assert.equal(calls[0][1].p_new_code, "DummyCode99");
});

test("a2-2 pre-#43 degrade: missing overload falls back to legacy hash call exactly once", async () => {
  const { ctx, calls } = loadA2(async (n, a, i) => i === 1
    ? { data: null, error: { code: "PGRST202", message: "function does not exist" } }
    : { data: { ok: true }, error: null });
  const r = await ctx.timA2CodeFirstRpcA2("tim_doctor_change_own_code",
    { p_name: "Dr", p_current: "cur", p_new_hash: "h", p_new_code: "DummyCode99" },
    { p_name: "Dr", p_current: "cur", p_new_hash: "h" }, 7000);
  assert.equal(r.data.ok, true);
  assert.equal(calls.length, 2);
  assert.equal(calls[1][1].p_new_code, undefined);
});

test("a2-3 server refusal is never masked by fallback (weak/duplicate/wrong-current)", async () => {
  const { ctx, calls } = loadA2(async () => ({ data: { ok: false, error: "weak_or_bad_hash" }, error: null }));
  const r = await ctx.timA2CodeFirstRpcA2("tim_doctor_set_personal_code",
    { p_new_code: "DummyCode99" }, { p_new_hash: "h" }, 7000);
  assert.equal(r.data.ok, false);
  assert.equal(calls.length, 1, "no legacy retry after a real refusal");
  const t2 = loadA2(async () => ({ data: null, error: { code: "42501", message: "permission denied" } }));
  const r2 = await t2.ctx.timA2CodeFirstRpcA2("x", { p_new_code: "DummyCode99" }, { p_new_hash: "h" }, 7000);
  assert.equal(r2.error.code, "42501");
  assert.equal(t2.calls.length, 1);
});

test("a2-4 every client set-code flow sends p_new_code code-first", () => {
  for (const rpc of ["tim_google_set_personal_code", "tim_doctor_change_own_code",
                     "tim_doctor_set_personal_code", "tim_admin_reset_personal_code",
                     "tim_sa_save_student23"]) {
    const i = html.indexOf('"' + rpc + '"');
    assert.ok(i >= 0, rpc + " called");
    assert.ok(html.slice(Math.max(0, i - 400), i + 600).includes("p_new_code"),
      rpc + " flow carries p_new_code");
  }
  assert.ok(html.includes("timA2CodeFirstRpcA2"), "helper wired");
});

test("a2-5 SQL #43: bcrypt helpers, self-describing format, dual verify, fail closed", () => {
  assert.ok(sql.length > 0, "tim_bundle_a2_hash_upgrade.sql exists");
  assert.match(sql, /gen_salt\('bf',\s*10\)/, "bcrypt cost 10");
  assert.match(sql, /'tim2:'/, "self-describing tim2: prefix");
  assert.match(sql, /function public\.tim_code_verify\(/, "verify helper");
  assert.match(sql, /function public\.tim_code_hash_new\(/, "hash helper");
  assert.match(sql, /function public\.tim_code_verify_hash\(/, "client-hash verify helper");
  assert.match(sql, /\^\[0-9a-f\]\{64\}\$/, "legacy format recognised");
  // verify must refuse null/empty/bogus stored formats, never raise-pass
  const v = sql.slice(sql.indexOf("function public.tim_code_verify("));
  assert.match(v.slice(0, 1600), /return false/, "fail closed");
});

test("a2-6 SQL #43: upgrade-on-verify + fingerprint migration (no session death)", () => {
  for (const fn of ["tim_a2_upgrade_shared", "tim_a2_upgrade_personal", "tim_a2_upgrade_doctor_account"]) {
    assert.ok(sql.includes("function public." + fn), fn);
  }
  assert.match(sql, /update public\.tim_device_sessions set fingerprint/, "fingerprint follows hash upgrade");
  assert.match(sql, /proof_kind = 'shared'/);
  assert.match(sql, /proof_kind = 'personal'/);
});

test("a2-7 SQL #43: every live hash path redefined dual-verify", () => {
  for (const fn of ["tim_validate_code", "tim_validate_student_code", "tim_validate_student_code_checked",
    "tim_google_set_personal_code", "tim_doctor_validate_personal_code", "tim_doctor_login",
    "tim_doctor_change_own_code", "tim_doctor_set_personal_code", "tim_admin_set_doctor",
    "tim_set_codes", "tim_fix23_doctor_identity", "tim_fix22_resolve_code", "tim_code_role94",
    "tim_fx1_any_code_role", "tim_fx1_resolve_actor", "tim_delete_lecture_file",
    "tim_admin_reset_personal_code", "tim_sa_save_student23", "tim_get_roster_for_doctor",
    "tim_get_roster_overrides", "tim_list_doctor_cards", "tim_publish_schedule",
    "tim_publish_schedule_scope", "tim_upload_lecture_file", "tim_google_mark_job_verified",
    "tim_fix23_weak_hash23"]) {
    assert.ok(sql.includes("function public." + fn + "("), fn + " redefined in #43");
  }
  // no remaining direct code-hash equality against tim_hash_code in #43
  const leftovers = sql.split("\n").filter(l =>
    /(code_hash|personal_code_hash)\s*=\s*public\.tim_hash_code/.test(l));
  assert.ok(leftovers.every(l => l.includes("p_new_code")),
    "only the guarded legacy duplicate probe remains: " + leftovers.join(" | "));
  assert.ok(!/h\s*=\s*r\.(super|admin|doctor|student)_hash/.test(sql), "shared compare dual");
});

test("a2-8 SQL #43: set paths store bcrypt, weak + duplicate checked both formats", () => {
  assert.match(sql, /tim_code_hash_new\(btrim\(p_new_code\)\)|tim_code_hash_new\(trim\(p_new_code\)\)/);
  assert.match(sql, /tim_fix23_weak_code23/, "plaintext weak check");
  assert.match(sql, /tim_code_verify\(/, "duplicate via verify");
  // rotation duplicate across roles must compare plaintexts, not salted hashes
  const sc = sql.slice(sql.indexOf("function public.tim_set_codes("));
  assert.match(sc.slice(0, 4000), /duplicate_code/);
});

test("a2-9 SQL #43: verification selects counts only, bogus refusals, idempotent", () => {
  assert.match(sql, /legacy_count|tim2_count/, "format counts");
  assert.ok(!/as (super|admin|doctor|student|personal_code|code)_hash\b/
    .test(sql.split("-- Verification")[1] || ""), "verification never outputs hash values");
  assert.match(sql, /bogus/, "bogus probes");
  assert.ok((sql.match(/create or replace function/g) || []).length >= 25, "idempotent replaces");
});

test("a2-10 device/job tokens stay fast-hash (high entropy), codes do not", () => {
  assert.match(sql, /timdev_|device token/i, "token rationale stated");
  assert.ok(!/tim_code_hash_new\(v_token\)/.test(sql), "tokens not bcrypt-hashed");
});
