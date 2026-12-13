// Fix 24 residual repairs — named tests per defect. Simulation only.
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const html = (fs.readFileSync(path.join(__dirname, "index.html"), "utf8") + (fs.existsSync(path.join(__dirname,"tim-app.js"))?fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8"):""));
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
test("fix24-6a downgrade teardown unified (device token, doctor personal, assistant)", () => {
  assert.match(html, /function timFix24Teardown24\(\)/);
  assert.match(html, /__timDoctorPersonalCode23 = ""/);
  assert.match(html, /timAssistantUi\.msgs = \[\]; timAssistantUi\.pendingPlan = null/);
  assert.match(html, /data-switch-role5[\s\S]{0,400}timFix24Teardown24/);
});
test("fix24-6b sign-out residue + history epoch/gate guard", () => {
  assert.match(html, /timFix24Teardown24\(\); \} catch \(e\) \{\} \/\/ FIX 24 residue/);
  assert.match(html, /epoch: 0 \}/); assert.match(html, /timHist23\.epoch\+\+/);
  assert.match(html, /if \(timFix23HistGateOpen23\(\)\) return;/);
  assert.match(html, /Number\(st\.epoch \|\| 0\) < timHist23\.epoch/);
});
test("fix24-7a announcement seen per identity id-set, banner only shown", () => {
  assert.match(html, /annSeenIds24/); assert.match(html, /function timFix24AnnIdentity24/);
  assert.match(html, /timAnnMarkSeen84\(_u\.length \? \[._u\[0\]\.id\] : \[\]\)|timAnnMarkSeen84\(_u\.length \? \[_u\[0\]\.id\] : \[\]\)/);
  assert.ok(!html.includes("extState.annSeen84 ="));
});
test("fix24-7b fetch generation, force chains, sig full", () => {
  assert.match(html, /fetchPromise24/); assert.match(html, /_stale24\(\)\) return/);
  assert.match(html, /a\.title, a\.body, a\.target_scope, a\.expires_at/);
});
test("fix24-7c compose never drops scope, draft kept, no-id unverified", () => {
  assert.match(html, /NEVER retry dropping p_target_scope/);
  assert.ok(!/p_code: code, p_title: title, p_body: body, p_hours: hours\n/.test(html));
  assert.match(html, /tim_ann_draft24/);
  assert.match(html, /no id = unverified/);
});
test("fix24-9 AI plan intra-conflicts + stale apply refused", () => {
  assert.match(html, /_placed24\.push/); assert.match(html, /محجوز في نفس الخانة داخل الخطة/);
  assert.match(html, /هذه الخطة قديمة/);
});
test("fix24-10 backup envelope, confirm, pre-snapshot, no auto cloud push", () => {
  assert.match(html, /version: 4, exportedAt/);
  assert.match(html, /استيراد نسخة احتياطية/); assert.match(html, /saveState\(true\); renderApp\(\);/);
  assert.match(html, /استُعيدت النسخة محلياً — لم تُرفع للسحابة تلقائياً/);
});
test("fix24-11a ready sheet busy/supersede/capacitor saved", () => {
  assert.match(html, /timFix24ReadyCurrent24\("cancelled"\)/);
  assert.match(html, /if \(_busy24 \|\| _settled24\) return; _lock24\(\); \/\/ FIX 24 one delivery/);
  assert.match(html, /AbortError"\) return "saved-bridge"; \} \/\/ FIX 24/);
});
test("fix24-11b table PDF no truncation, widths fit", () => {
  const ctx = { measureText: s => ({ width: String(s).length * 10 }) };
  const words = Array.from({length:30},(_,i)=>"w"+i).join(" ");
  const _c = load(["timWrapLines20","timTableColWidths20"]);
  const lines = _c.timWrapLines20(ctx, words, 120);
  assert.equal(lines.join(" "), words);
  const tok = _c.timWrapLines20(ctx, "x".repeat(40), 120);
  assert.ok(tok.every(l => l.length * 10 <= 120));
  const w = _c.timTableColWidths20(Array(40).fill("col"), [], 1662, t => t.length * 10); assert.ok(w.reduce((a,b)=>a+b,0) <= 1662);
});
test("fix24-6c/7d reports-center conflict scope + student missing honest", () => {
  assert.match(html, /myMissing = true; timAnn84State\.available = false/);
});
test("fix24-b3-1 lookup doctor group check SQL #40", () => {
  const sql = fs.readFileSync(path.join(__dirname, "tim_fix24_lookup_doctor_scope.sql"), "utf8");
  assert.match(sql, /tim_fix23_doctor_ann_scopes/);
  assert.match(sql, /doctor_identity_required/);
  assert.match(sql, /coalesce\(v_role, ''\)/);
  assert.match(sql, /lookup_bogus_expect_auth/);
  assert.ok(!/tim_validate_code\(btrim\(p_code\)\) in \('Super Admin', 'Admin', 'Doctor'\)/.test(sql), "shared doctor code no longer proves lookup");
});
test("fix24-b3-2 conflict pair label + structured Rep scope", () => {
  const F = load(["timFix24VisibleGroups24", "timFix24GroupNameVisible24", "timFix24ConflictPair24", "timFix24ReportConflictRows24"],
    { ui: { role: "Representative" }, timFix19MyRepScope19: () => "boys" });
  const pair = F.timFix24ConflictPair24(
    { subject: "Anatomy 2", targetGroup: "Practical Group 03", startTime: "08:00", endTime: "09:30" },
    { subject: "Pathology", targetGroup: "Group B – العيال", startTime: "08:30", endTime: "10:00" });
  assert.ok(pair.includes("08:00") && pair.includes("08:30"), "both times labelled: " + pair);
  const rows = F.timFix24ReportConflictRows24([
    { type: "t", entity: "Lab", day: "Sat", time: "08:00", groups: ["Practical Group 03", "Practical Group 05"], pair: "Anatomy 17 ↔ X" },
    { type: "t", entity: "Lab", day: "Sat", time: "08:00", groups: ["Group B – العيال", "Group A – البنات"], pair: "TheoB ↔ TheoA" },
    { type: "t", entity: "Lab", day: "Sat", time: "08:00", groups: ["Practical Group 17", "Practical Group 03"], pair: "Mine17 ↔ Other3" }]);
  assert.equal(rows.length, 2, "digit-in-subject false-keep gone, theo own kept");
  assert.ok(!JSON.stringify(rows).includes("Other3"), "other side masked");
  assert.ok(JSON.stringify(rows).includes("مجموعة أخرى"));
});
test("fix24-b3-3 overlay registration + forward reopen", () => {
  for (const id of ["assistant", "lecture-drawer", "publish-all"])
    assert.ok(html.includes('timFix23HistPushOverlay23("' + id + '"'), id + " registered");
  const pop = extractFn("timFix23HistPop23");
  assert.ok(pop.includes("reopen"), "forward-to-overlay reopen in popstate");
  assert.ok(pop.includes("timHist23.epoch"), "epoch guard kept");
});
test("fix24-b3-4 announcement audit success/failure + AI apply revalidation", () => {
  assert.ok(html.includes("POST_ANNOUNCEMENT_FAILED"), "failure audited");
  assert.ok(!/await timAnnPost84\(title, body, 168, scope\);\s*\n\s*logAudit\("POST_ANNOUNCEMENT"/.test(html), "no unconditional success audit");
  const F = load(["timFix24PlanApplyConflict24"]);
  const placed = [{ slotIdx: 1, doctor: "Dr A", lab: "Lab1" }];
  assert.ok(F.timFix24PlanApplyConflict24({ slotIdx: 1, doctor: "Dr A", lab: "" }, placed, () => null));
  assert.ok(F.timFix24PlanApplyConflict24({ slotIdx: 2, doctor: "Dr B", lab: "" }, placed, () => ({ reason: "busy" })));
  assert.equal(F.timFix24PlanApplyConflict24({ slotIdx: 2, doctor: "Dr B", lab: "Lab2" }, placed, () => null), null);
  assert.ok(extractFn("timAssistantApplyPendingPlan").includes("timFix24PlanApplyConflict24"));
});
