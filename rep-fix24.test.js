// Fix 24 residual repairs — named tests per defect. Simulation only.
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const html = fs.readFileSync(path.join(__dirname, "index.html"), "utf8");
function extractFn(name) {
  const i = html.indexOf("function " + name + "(");
  assert.ok(i >= 0, name + " exists");
  let d = 0, st = false;
  for (let k = i; k < html.length; k++) {
    if (html[k] === "{") { d++; st = true; }
    else if (html[k] === "}") { d--; if (st && d === 0) return html.slice(i, k + 1); }
  }
  throw new Error("unbalanced " + name);
}
function load(names, stubs) {
  const ctx = Object.assign({ console }, stubs || {});
  vm.createContext(ctx);
  names.forEach(n => vm.runInContext(extractFn(n), ctx));
  return ctx;
}

test("fix24-1a OAuth Rep scope set before gate entry", () => {
  const i = html.indexOf('timFix19SetRepScope19(v)');
  const j = html.indexOf('timGateEnterSession("Representative")', i);
  assert.ok(i > 0 && j > i, "scope before gate in EnterDirect");
});
test("fix24-1b ApplyRole scope before gate, stale cleared", () => {
  const fn = extractFn("timGoogleApplyRole");
  assert.ok(fn.indexOf("timFix19SetRepScope19") < fn.lastIndexOf("timGateEnterSession(role)"), "scope first");
  assert.ok(fn.includes('role === "Representative" ? entry : null'), "stale cleared");
});
test("fix24-2a visible groups: boys/girls/scopeless/admin", () => {
  let scope = "boys";
  const F = load(["timFix24VisibleGroups24", "timFix24GroupVisible24"],
    { ui: { role: "Representative" }, timFix19MyRepScope19: () => scope });
  assert.deepEqual([...F.timFix24VisibleGroups24().pracIds], [10,11,12,13,14,15,16,17,18,19]);
  assert.equal(F.timFix24GroupVisible24("theo", "A"), false);
  scope = "girls";
  assert.deepEqual([...F.timFix24VisibleGroups24().pracIds], [1,2,3,4,5,6,7,8,9]);
  scope = "";
  assert.deepEqual([...F.timFix24VisibleGroups24().pracIds], []);
  assert.deepEqual([...F.timFix24VisibleGroups24().theoKeys], []);
});
test("fix24-2b conflicts scoped + other label masked", () => {
  const F = load(["timFix24VisibleGroups24", "timFix24ScopeConflicts24"],
    { ui: { role: "Representative" }, timFix19MyRepScope19: () => "boys" });
  const out = F.timFix24ScopeConflicts24({ list: [
    { entity: "LabX", groups: ["Group 03", "Group 05"] },
    { entity: "LabY", groups: ["Group 17", "Group 03"] }] });
  assert.equal(out.list.length, 1);
  assert.deepEqual([...out.list[0].groups], ["Group 17", "مجموعة أخرى"]);
});
test("fix24-2c dashboard/progress/ledger/matrix use visible groups", () => {
  assert.ok(extractFn("renderDashboard").includes("timFix24ScopeConflicts24"));
  assert.ok(extractFn("renderDashboard").includes("computeGlobalStats(_vg24.rep"));
  assert.ok(extractFn("renderProgressView").includes("_pGroups24.map"));
  assert.ok(extractFn("timReportMatrix").includes("timFix24GroupVisible24"));
  assert.ok(extractFn("timLedgerExportCsv").includes("timFix24GroupVisible24"));
  assert.ok(extractFn("renderLedgerSubjectReport").includes("timFix24GroupVisible24"));
});
test("fix24-3 CSV formula injection generic engine", () => {
  const F = load(["timFix23CsvCell23", "timCsvText20"]);
  const csv = F.timCsvText20(["h"], [["=2+5"], ["+2+5"], ["-2+5"], ["@SUM(A1)"], ["\t=2+5"], [" =2+5"], ["اسم عادي"], ['a"b']]);
  for (const bad of ['"=2+5"', '"+2+5"', '"-2+5"', '"@SUM', '"\t=2+5"', '" =2+5"'])
    assert.ok(!csv.includes(bad), "guarded " + JSON.stringify(bad));
  assert.ok(csv.includes("اسم عادي"));
  assert.ok(csv.includes('"a""b"'));
});
test("fix24-4 quiz answer key stripped for read-scope Rep (SQL #39)", () => {
  const sql = fs.readFileSync(path.join(__dirname, "tim_fix24_residual1.sql"), "utf8");
  assert.ok(sql.includes("when public.tim_fix23_quiz_manage_ok23(v_actor, q, false)"));
  assert.ok(sql.includes("'q', qq ->> 'q', 'choices', qq -> 'choices'"));
});
test("fix24-5a oracle revoked net ACL (SQL #39)", () => {
  const sql = fs.readFileSync(path.join(__dirname, "tim_fix24_residual1.sql"), "utf8");
  assert.ok(/revoke execute on function public\.tim_ann_my_scopes\(text\)\s*\n?\s*from public, anon, authenticated/.test(sql));
});
test("fix24-5b reg-id owner: RPC status, empty direct read never free", () => {
  const fn = extractFn("timGoogleRegIdOwner");
  assert.ok(fn.includes("tim_reg_id_owner_status"));
  assert.ok(!fn.includes('.from("tim_google_users")'), "no filtered direct read");
  assert.ok(!/return \{ status: "free" \};/.test(fn.replace('status: "free", source: "cloud"', "")), "free only from RPC");
});
test("fix24-8 doctor subject-only fail-closed", () => {
  const F = load(["timFix23NormJob23", "timFix23DoctorReady23"]);
  assert.equal(F.timFix23DoctorReady23({ role: "Doctor", jobNumber: "1", subject: "Pathology" }).reason, "no-groups");
  assert.equal(F.timFix23DoctorReady23({ role: "Doctor", jobNumber: "1", subject: "Pathology", doctorType: "prac", pracGroup: "17" }).ok, true);
  assert.equal(F.timFix23DoctorReady23({ role: "Doctor", jobNumber: "1", subject: "Pathology", doctorType: "theo", pracGroup: "17" }).reason, "no-groups");
  assert.ok(extractFn("timDoctorReportBodyHtml").includes("empty list = NO groups"));
  assert.ok(extractFn("timGoogleBindDoctor").includes("never default both/all"));
  const sql = fs.readFileSync(path.join(__dirname, "tim_fix24_residual1.sql"), "utf8");
  assert.ok(sql.includes("doctor_groups_not_assigned"));
  assert.ok(sql.includes("v_scope := 'doctor';"), "doctor scoped, never all");
});
