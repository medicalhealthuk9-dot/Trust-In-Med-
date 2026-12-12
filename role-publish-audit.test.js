// =====================================================================
// TRUST IN MED — Phase 2 Fix 12: role publish-path audit harness.
// Self-contained, no dependencies: `node role-publish-audit.test.js`
// — exits 0 when every check passes.
//
// Audit matrix (role x action), each checked for: (1) UI exists for
// the role, (2) cloud write (not local-only), (3) scoped delivery
// (girl reader / boy reader / other-group reader), (4) delete /
// unpublish really removes it (no resurrection from local cache).
//
//   Doctor: publish lecture (assigned groups only), save attendance
//           sheet, publish his plans.
//   Rep:    publish lecture, publish schedule, publish announcement,
//           edit attendance sheets.
//   Admin:  publish schedule, publish announcement, upload exam
//           results, manage students (add/delete/disable).
//   Super Admin: everything above + role management.
//
// FINDINGS (this fix):
//   F1. Doctor plans publish was BROKEN for every current doctor
//       sign-in: tim_publish_doctor_plans gated on tim_validate_code
//       only (four shared codes), so a job-number doctor (session
//       token) or §67 private-code doctor was refused with
//       'invalid_code' and his plans stayed local-only. Fixed in
//       tim_role_publish_fix12.sql: gate via tim_fx1_any_code_role
//       + bound-name forcing (a Doctor publishes only his own
//       plans; Admin/SA still publish for any doctor).
//   F2. Representative announcement publish did not exist: the UI
//       gate (Admin/Super Admin only) and the SQL gate both refused
//       the مندوب, no Rep RPC existed, and the Rep could not even
//       READ announcements (no code, no رقم القيد) — his التعاميم
//       view was always empty. Fixed: tim_rep_post_announcement /
//       tim_rep_list_announcements / tim_rep_delete_announcement
//       (JWT) + client gates (timAnnCanPost84 / timAnnCanDelete84).
//   F3. Doctor announcement READ is broken too: tim_list_
//       announcements gates on tim_validate_code only, so a
//       job-number doctor's session token answers 'invalid access
//       code'. NOT fixed in this file's SQL: Fix 11 owns that
//       function (its A2 leak fix re-scopes it), so redefining it
//       here would silently drop one fix or the other depending
//       on run order. This harness tests the OLD-vs-NEW gate
//       behaviour in the mock cloud, and the exact gate patch to
//       merge into Fix 11's version is in tim_role_publish_
//       fix12.sql's header. The client already sends the session
//       token; no client change is needed for F3.
//
// Layers (same pattern as rep-fix9.test.js):
//   1. Unit tests of the pure helpers, extracted from index.html
//      and evaluated in a vm sandbox with stubbed state/globals.
//   2. Lifecycle simulation on a mock cloud implementing the NEW
//      server semantics (and the OLD ones where the fix changes
//      behaviour): doctor plans publish, Rep announcement post /
//      scoped read / own-delete, doctor announcement list.
//   3. Static wiring tests: gates, RPC names, toasts, no secrets.
//   4. SQL shape tests for tim_role_publish_fix12.sql.
//   5. JS syntax check: every inline <script> block compiles.
// NOTE: no live Supabase here — every cloud answer is a fixture.
// The owner still confirms on a real phone (see the Fix 12
// report's "exact owner device tests").
// =====================================================================
"use strict";
const fs = require("fs");
const path = require("path");
const vm = require("node:vm");

const ROOT = __dirname;
const html = fs.readFileSync(path.join(ROOT, "index.html"), "utf8");
const sql = fs.readFileSync(path.join(ROOT, "tim_role_publish_fix12.sql"), "utf8");

let pass = 0, fail = 0;
const failures = [];
function check(name, cond, extra) {
  if (cond) { pass++; console.log("  PASS " + name); }
  else { fail++; failures.push(name); console.log("  FAIL " + name + (extra ? " — " + extra : "")); }
}
function section(title) { console.log("\n" + title); }

// ---- extraction helpers (same as rep-fix9.test.js) -------------------
function extractFn(src, name) {
  const m = new RegExp("function " + name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "\\s*\\(").exec(src);
  if (!m) throw new Error("function not found: " + name);
  let start = m.index;
  if (src.slice(Math.max(0, m.index - 6), m.index) === "async ") start = m.index - 6;
  let i = src.indexOf("{", m.index);
  let depth = 0, j = i;
  while (j < src.length) {
    if (src[j] === "{") depth++;
    else if (src[j] === "}") { depth--; if (depth === 0) break; }
    j++;
  }
  return src.slice(start, j + 1);
}
function loadFns(names, globals) {
  const code = names.map(n => extractFn(html, n)).join("\n") +
    "\nthis.__out = {" + names.join(", ") + "};";
  const sandbox = Object.assign({ console: console }, globals || {});
  vm.createContext(sandbox);
  vm.runInContext(code, sandbox);
  return sandbox.__out;
}
function esc(s) { return String(s == null ? "" : s); }

// ================= 1. UNIT TESTS =====================================
section("1. Unit — announcement gates (Admin/SA/Rep/Doctor/Student)");
{
  const fns = loadFns(
    ["timAnnCanManage84", "timAnnCanPost84", "timAnnCanDelete84", "timAnnSenderLabel84", "timAnnNormalize84"],
    { ui: { role: "Admin" }, timSessionActorEmail: () => "" }
  );
  function withRole(role, email) {
    return loadFns(
      ["timAnnCanManage84", "timAnnCanPost84", "timAnnCanDelete84"],
      { ui: { role: role }, timSessionActorEmail: () => email || "" }
    );
  }
  const admin = withRole("Admin"), sa = withRole("Super Admin"), rep = withRole("Representative", "rep@x.test"),
        doc = withRole("Doctor"), stu = withRole("Student");
  check("F2: Admin can manage + post", admin.timAnnCanManage84() === true && admin.timAnnCanPost84() === true);
  check("F2: Super Admin can manage + post", sa.timAnnCanManage84() === true && sa.timAnnCanPost84() === true);
  check("F2: Representative can POST (was: refused)", rep.timAnnCanPost84() === true);
  check("F2: Representative canNOT manage-any (delete-any stays Admin/SA)", rep.timAnnCanManage84() === false);
  check("F2: Doctor canNOT post announcements", doc.timAnnCanPost84() === false);
  check("F2: Student canNOT post announcements", stu.timAnnCanPost84() === false);
  const own = { id: "1", created_by_role: "Representative", created_by_email: "rep@x.test" };
  const otherRep = { id: "2", created_by_role: "Representative", created_by_email: "other@x.test" };
  const adminRow = { id: "3", created_by_role: "Admin", created_by_email: "" };
  check("F2: Rep deletes his OWN announcement", rep.timAnnCanDelete84(own) === true);
  check("F2: Rep canNOT delete another Rep's announcement", rep.timAnnCanDelete84(otherRep) === false);
  check("F2: Rep canNOT delete an Admin announcement", rep.timAnnCanDelete84(adminRow) === false);
  check("F2: Admin deletes any announcement", admin.timAnnCanDelete84(otherRep) === true && admin.timAnnCanDelete84(adminRow) === true);
  check("F2: Doctor deletes no announcement", doc.timAnnCanDelete84(own) === false);
  check("F2: sender label for a Rep post is المندوب", fns.timAnnSenderLabel84({ created_by: "", created_by_role: "Representative" }) === "المندوب");
  check("F2: sender label keeps the Rep's name when stamped", fns.timAnnSenderLabel84({ created_by: "أحمد", created_by_role: "Representative" }) === "أحمد");
  const norm = fns.timAnnNormalize84([{ id: "9", title: "t", body: "b", created_by: "المندوب", created_by_role: "Representative", created_by_email: "rep@x.test", target_scope: "prac-17", created_at: "2026-12-10T10:00:00Z", expires_at: "2026-12-17T10:00:00Z" }]);
  check("F2: normalizer keeps created_by_email + target_scope (own-delete needs them)", norm.length === 1 && norm[0].created_by_email === "rep@x.test" && norm[0].target_scope === "prac-17");
  const normOld = fns.timAnnNormalize84([{ id: "8", title: "t", body: "b" }]);
  check("F2: normalizer defaults scope to ALL for pre-Fix-12 rows", normOld.length === 1 && normOld[0].target_scope === "ALL" && normOld[0].created_by_email === "");
}

section("1a. Unit — announcement scope labels + options (delivery scope)");
{
  const fns = loadFns(["timFix3ScopeLabel", "timFix3AnnScopeOptionsHtml"], {});
  check("scope label ALL = كل المجموعات", fns.timFix3ScopeLabel("ALL") === "كل المجموعات");
  check("scope label theo-A names the girls", fns.timFix3ScopeLabel("theo-A").indexOf("البنات") !== -1);
  check("scope label theo-B names the boys", fns.timFix3ScopeLabel("theo-B").indexOf("العيال") !== -1);
  check("scope label prac-17 names group 17", fns.timFix3ScopeLabel("prac-17").indexOf("17") !== -1);
  const opts = fns.timFix3AnnScopeOptionsHtml("prac-17");
  check("scope options offer ALL + theo-A/B + prac 1..19", opts.indexOf('value="ALL"') !== -1 && opts.indexOf('value="theo-A"') !== -1 && opts.indexOf('value="theo-B"') !== -1 && opts.indexOf('value="prac-1"') !== -1 && opts.indexOf('value="prac-19"') !== -1);
  check("scope options pre-select the passed scope", opts.indexOf('value="prac-17" selected') !== -1);
}

section("1b. Unit — doctor publish scope (lecture + attendance gate)");
{
  const boundPrac17 = { name: "د. أحمد", division: "prac", pracGroups: [17], theoGroups: [], email: "doc@x.test" };
  const boundTheoA = { name: "د. سارة", division: "theo", pracGroups: [], theoGroups: ["A"], email: "doc2@x.test" };
  function scopeFns(bound, role) {
    return loadFns(
      ["timDoctorPublishScope", "timDoctorPublishTargetAllowed", "timDoctorPublishTargetAllowedMulti", "timMultiGroupParse"],
      {
        ui: { role: role || "Doctor" },
        timBoundDoctor: () => bound,
        timDivFromValue87: v => (String(v || "").toLowerCase().indexOf("prac") !== -1 || String(v || "") === "عملي") ? "prac" : (String(v || "").toLowerCase().indexOf("theo") !== -1 || String(v || "") === "نظري") ? "theo" : "",
        extState: {},
        timGoogleLoadUsers: () => []
      }
    );
  }
  const f = scopeFns(boundPrac17);
  check("Doctor prac-17: own group allowed", f.timDoctorPublishTargetAllowed("Practical Group 17", "Practical Lectures").ok === true);
  check("Doctor prac-17: girls group 3 REFUSED (leak = fail)", f.timDoctorPublishTargetAllowed("Practical Group 03", "Practical Lectures").ok === false);
  check("Doctor prac-17: theo-A REFUSED (division bound)", f.timDoctorPublishTargetAllowed("Group A – البنات", "Theoretical Lectures").ok === false);
  check("Doctor prac-17: multi [17] allowed", f.timDoctorPublishTargetAllowedMulti("Practical Group 17", "Practical Lectures").ok === true);
  check("Doctor prac-17: multi [17|03] REFUSED (one bad label fails all)", f.timDoctorPublishTargetAllowedMulti("Practical Group 17|Practical Group 03", "Practical Lectures").ok === false);
  check("Doctor prac-17: multi [17|All] REFUSED (All is never assigned)", f.timDoctorPublishTargetAllowedMulti("Practical Group 17|All", "Practical Lectures").ok === false);
  const ft = scopeFns(boundTheoA);
  check("Doctor theo-A: Group A allowed, Group B REFUSED", ft.timDoctorPublishTargetAllowed("Group A – البنات", "Theoretical Lectures").ok === true && ft.timDoctorPublishTargetAllowed("Group B – العيال", "Theoretical Lectures").ok === false);
  const unbound = scopeFns(null);
  check("Unbound Doctor: every target REFUSED (fail closed)", unbound.timDoctorPublishTargetAllowed("Practical Group 17", "Practical Lectures").ok === false);
  const noGroups = scopeFns({ name: "د. بلا مجموعات", division: "prac", pracGroups: [], theoGroups: [] });
  check("Doctor with no groups recorded: REFUSED (fail closed)", noGroups.timDoctorPublishTargetAllowed("Practical Group 17", "Practical Lectures").ok === false);
}

section("1c. Unit — lecture delete rights (own-only, per role)");
{
  function delFns(role, bound, code) {
    return loadFns(["timLfCanDeleteCloudRow", "timLfIsRepOwnUpload"],
      {
        ui: { role: role },
        timBoundDoctor: () => bound,
        timGetDoctorSessionCode: () => code || null,
        timSessionActorEmail: () => role === "Representative" ? "rep@x.test" : ""
      });
  }
  const admin = delFns("Admin"), sa = delFns("Super Admin");
  const rep = delFns("Representative");
  const doc = delFns("Doctor", { name: "د. أحمد", mode: "job" }, "DOC-TOKEN");
  const cardDoc = delFns("Doctor", { name: "د. أحمد", mode: "card" }, null);
  const stu = delFns("Student");
  const ownFile = { doctor_name: "د. أحمد", uploaded_by_email: "rep@x.test" };
  const otherFile = { doctor_name: "د. سارة", uploaded_by_email: "other@x.test" };
  check("Admin deletes any lecture file", admin.timLfCanDeleteCloudRow(otherFile).ok === true);
  check("Super Admin deletes any lecture file", sa.timLfCanDeleteCloudRow(otherFile).ok === true);
  check("Rep deletes his OWN upload", rep.timLfCanDeleteCloudRow(ownFile).ok === true);
  check("Rep canNOT delete another's upload", rep.timLfCanDeleteCloudRow(otherFile).ok === false);
  check("Doctor deletes his OWN file", doc.timLfCanDeleteCloudRow(ownFile).ok === true);
  check("Doctor canNOT delete another doctor's file", doc.timLfCanDeleteCloudRow(otherFile).ok === false);
  check("Card-mode Doctor (no private code) canNOT delete even his own", cardDoc.timLfCanDeleteCloudRow(ownFile).ok === false);
  check("Student deletes no lecture file", stu.timLfCanDeleteCloudRow(ownFile).ok === false);
}

section("1d. Unit — plans error wording + plan-delete tombstone");
{
  const fns = loadFns(["timDpReasonText", "timDpMergePlanLists", "timDpPlanKey"], {});
  check("F1: doctor_not_bound names the true reason (bound account needed)", fns.timDpReasonText({ kind: "rejected", error: "doctor_not_bound" }).indexOf("رقم الوظيفة") !== -1);
  check("F1: doctor_mismatch names the true reason (own name only)", fns.timDpReasonText({ kind: "rejected", error: "doctor_mismatch" }).indexOf("باسمك فقط") !== -1);
  check("plans: offline still says offline", fns.timDpReasonText({ kind: "offline" }).indexOf("لا يوجد اتصال") !== -1);
  const local = [{ doctor: "د. أحمد", lectureDate: "2026-12-11", topic: "قلب", subject: "باطنية" }];
  const merged = fns.timDpMergePlanLists(local, [], ["د. أحمد|2026-12-11|قلب"]);
  check("plans: a synced plan deleted from the cloud is dropped locally (no resurrection)", merged.merged.length === 0 && merged.changed === true);
  const kept = fns.timDpMergePlanLists(local, [], []);
  check("plans: a never-synced local draft is kept", kept.merged.length === 1);
  const cloud = [{ doctor: "د. أحمد", lectureDate: "2026-12-11", topic: "قلب", subject: "باطنية" }];
  const merged2 = fns.timDpMergePlanLists([], cloud, []);
  check("plans: a cloud-only plan is appended locally", merged2.merged.length === 1);
}

// ================= 2. MOCK-CLOUD LIFECYCLE ============================
section("2. Mock cloud — F1 doctor plans publish (old gate vs new gate)");
{
  // Mock server implementing the NEW tim_publish_doctor_plans gate
  // (tim_role_publish_fix12.sql): role via tim_fx1_any_code_role
  // (shared code, §67 code, live session token); a Doctor caller
  // is bound to his resolved account name.
  const codes = {
    "DOC-TOKEN": { role: "Doctor", bound: "د. أحمد" },   // job-number session
    "DOC67": { role: "Doctor", bound: "د. سارة" },       // §67 private code
    "DOC-CODE": { role: "Doctor", bound: null },         // shared code, unbound
    "ADMIN-CODE": { role: "Admin", bound: null },
    "SA-CODE": { role: "Super Admin", bound: null }
  };
  const plansTable = {};
  function plansPublishNew(code, doctor, plans) {
    const c = codes[code];
    if (!c) return { ok: false, error: "invalid_code" };
    if (c.role !== "Doctor" && c.role !== "Admin" && c.role !== "Super Admin") return { ok: false, error: "invalid_code" };
    if (!doctor || !String(doctor).trim()) return { ok: false, error: "doctor_required" };
    if (!Array.isArray(plans)) return { ok: false, error: "plans_must_be_array" };
    let name = String(doctor).trim();
    if (c.role === "Doctor") {
      if (!c.bound) return { ok: false, error: "doctor_not_bound" };
      if (name.toLowerCase() !== c.bound.toLowerCase()) return { ok: false, error: "doctor_mismatch" };
      name = c.bound;
    }
    plansTable[name] = plans;
    return { ok: true, doctor: name, count: plans.length };
  }
  // OLD gate (tim_doctor_plans.sql as shipped): tim_validate_code
  // only — shared codes pass, session tokens and §67 codes fail;
  // p_doctor is free text for anyone who passes.
  function plansPublishOld(code, doctor, plans) {
    const shared = { "DOC-CODE": "Doctor", "ADMIN-CODE": "Admin", "SA-CODE": "Super Admin" };
    const role = shared[code];
    if (!role) return { ok: false, error: "invalid_code" };
    if (!doctor || !String(doctor).trim()) return { ok: false, error: "doctor_required" };
    if (!Array.isArray(plans)) return { ok: false, error: "plans_must_be_array" };
    plansTable[String(doctor).trim()] = plans;
    return { ok: true, doctor: String(doctor).trim(), count: plans.length };
  }
  const plan = [{ doctor: "د. أحمد", lectureDate: "2026-12-11", topic: "قلب", subject: "باطنية" }];
  check("F1 OLD gate: job-number doctor's plans REFUSED (the bug)", plansPublishOld("DOC-TOKEN", "د. أحمد", plan).error === "invalid_code");
  check("F1 OLD gate: §67 private-code doctor's plans REFUSED (the bug)", plansPublishOld("DOC67", "د. سارة", plan).error === "invalid_code");
  check("F1 OLD gate: shared-code doctor could publish as ANY doctor (impersonation hole)", plansPublishOld("DOC-CODE", "د. سارة", plan).ok === true);
  delete plansTable["د. سارة"];
  check("F1 NEW gate: job-number doctor publishes HIS plans", plansPublishNew("DOC-TOKEN", "د. أحمد", plan).ok === true && plansTable["د. أحمد"] === plan);
  check("F1 NEW gate: §67 doctor publishes HIS plans", plansPublishNew("DOC67", "د. سارة", plan).ok === true);
  check("F1 NEW gate: doctor publishing under ANOTHER name is refused", plansPublishNew("DOC-TOKEN", "د. سارة", plan).error === "doctor_mismatch");
  check("F1 NEW gate: shared-code doctor with no bound account is refused (fail closed)", plansPublishNew("DOC-CODE", "د. أحمد", plan).error === "doctor_not_bound");
  check("F1 NEW gate: Admin publishes for any doctor (profile doctor)", plansPublishNew("ADMIN-CODE", "د. سارة", plan).ok === true);
  check("F1 NEW gate: wrong code refused", plansPublishNew("WRONG", "د. أحمد", plan).error === "invalid_code");
  check("F1 NEW gate: empty plans array clears the doctor's set", plansPublishNew("DOC-TOKEN", "د. أحمد", []).ok === true && plansTable["د. أحمد"].length === 0);
}

section("2a. Mock cloud — F2 Rep announcements: post, scoped read, own-delete");
{
  // Mock server implementing the NEW Rep RPCs + the student-scoped
  // list (tim_list_my_announcements semantics from
  // tim_announcements_my.sql: scope ALL/theo-X/prac-N vs the
  // reader's own prac + theo).
  const anns = [];
  let seq = 0;
  const SCOPE_OK = s => s === null || s === "" || s === "ALL" || /^theo-[AB]$/.test(s) || /^prac-([1-9]|1[0-9])$/.test(s);
  function repPost(jwtEmail, title, body, hours, scope) {
    if (!jwtEmail) return { ok: false, error: "not authorized" };
    if (!title || !String(title).trim()) return { ok: false, error: "title is required" };
    if (!body || !String(body).trim()) return { ok: false, error: "body is required" };
    const sc = (scope === "ALL" || !scope) ? null : scope;
    if (sc !== null && !SCOPE_OK(sc)) return { ok: false, error: "invalid target scope" };
    const row = { id: "ann-" + (++seq), title, body, created_by: "المندوب", created_by_role: "Representative", created_by_email: jwtEmail, target_scope: sc || "ALL" };
    anns.push(row);
    return { ok: true, id: row.id, target_scope: row.target_scope };
  }
  function listMy(prac, theo) {
    return anns.filter(a =>
      a.target_scope === "ALL" ||
      (a.target_scope === "theo-" + theo && (theo === "A" || theo === "B")) ||
      (a.target_scope === "prac-" + prac && prac != null));
  }
  function repList(jwtEmail) {
    if (!jwtEmail) return { ok: false, error: "not authorized" };
    return anns.slice();
  }
  function repDelete(jwtEmail, id) {
    if (!jwtEmail) return { ok: false, error: "not authorized" };
    const i = anns.findIndex(a => a.id === id && a.created_by_role === "Representative" && a.created_by_email === jwtEmail);
    if (i === -1) return { ok: false, error: "not_found_or_not_yours" };
    anns.splice(i, 1);
    return { ok: true, deleted: 1 };
  }
  const REP = "rep@x.test", REP2 = "rep2@x.test";
  // Readers: girl prac-3/theo-A, boy prac-17/theo-B, girl prac-17/theo-A.
  const girl3 = { prac: 3, theo: "A" }, boy17 = { prac: 17, theo: "B" }, girl17 = { prac: 17, theo: "A" };
  check("F2: Rep posts a prac-17 announcement (cloud write)", repPost(REP, "تأجيل", "تأجلت محاضرة الغد", 168, "prac-17").ok === true);
  check("F2: boy prac-17 SEES the prac-17 announcement", listMy(boy17.prac, boy17.theo).some(a => a.title === "تأجيل"));
  check("F2: girl prac-17 SEES the prac-17 announcement", listMy(girl17.prac, girl17.theo).some(a => a.title === "تأجيل"));
  check("F2: girl prac-3 does NOT see the prac-17 announcement (leak = fail)", !listMy(girl3.prac, girl3.theo).some(a => a.title === "تأجيل"));
  check("F2: Rep posts a theo-A announcement", repPost(REP, "للبنات", "خاص بمجموعة البنات", 72, "theo-A").ok === true);
  check("F2: girls SEE the theo-A announcement, boys do NOT", listMy(girl3.prac, girl3.theo).some(a => a.title === "للبنات") && !listMy(boy17.prac, boy17.theo).some(a => a.title === "للبنات"));
  check("F2: Rep posts an ALL announcement — every reader sees it", repPost(REP, "للجميع", "تعميم عام", 24, "ALL").ok === true && listMy(girl3.prac, girl3.theo).some(a => a.title === "للجميع") && listMy(boy17.prac, boy17.theo).some(a => a.title === "للجميع"));
  check("F2: bad scope is refused server-side (nothing written)", repPost(REP, "x", "y", 24, "prac-99").error === "invalid target scope" && !anns.some(a => a.title === "x"));
  check("F2: empty title refused", repPost(REP, "   ", "y", 24, "ALL").error === "title is required");
  check("F2: anonymous post refused (no JWT)", repPost("", "x", "y", 24, "ALL").error === "not authorized");
  check("F2: Rep lists his announcements (JWT list works)", repList(REP).length === 3);
  check("F2: anonymous list refused", repList("").ok === false);
  // Delete + no resurrection: delete the prac-17 row, then every
  // reader + the Rep list must no longer show it.
  const target = anns.find(a => a.title === "تأجيل");
  check("F2: another Rep canNOT delete this Rep's announcement", repDelete(REP2, target.id).error === "not_found_or_not_yours");
  check("F2: own Rep deletes his announcement", repDelete(REP, target.id).ok === true);
  check("F2: deleted announcement is gone for boy-17 (no resurrection)", !listMy(boy17.prac, boy17.theo).some(a => a.id === target.id));
  check("F2: deleted announcement is gone for girl-17 too", !listMy(girl17.prac, girl17.theo).some(a => a.id === target.id));
  check("F2: deleted announcement is gone from the Rep list", !repList(REP).some(a => a.id === target.id));
  check("F2: deleting the same id again is refused (already gone)", repDelete(REP, target.id).error === "not_found_or_not_yours");
}

section("2b. Mock cloud — F3 doctor announcement list gate (old vs new)");
{
  // OLD gate (tim_announcements84.sql): tim_validate_code only.
  // NEW gate (merge patch in tim_role_publish_fix12.sql header):
  // also accepts a live session token / §67 code.
  const shared = { "SA-CODE": "Super Admin", "ADMIN-CODE": "Admin", "DOC-CODE": "Doctor", "STU-CODE": "Student" };
  const sessionTokens = { "DOC-TOKEN": true };
  function listOld(code) {
    if (!code || !shared[code]) return { ok: false, error: "invalid access code" };
    return [{ id: "a1" }];
  }
  function listNew(code) {
    if (!code) return { ok: false, error: "an access code is required to list announcements" };
    if (shared[code]) return [{ id: "a1" }];
    if (sessionTokens[code]) return [{ id: "a1" }]; // tim_code_role94 → Doctor
    return { ok: false, error: "invalid access code" };
  }
  check("F3 OLD gate: job-number doctor token REFUSED (the bug)", listOld("DOC-TOKEN").error === "invalid access code");
  check("F3 NEW gate: job-number doctor token ACCEPTED", Array.isArray(listNew("DOC-TOKEN")));
  check("F3 NEW gate: Admin code still lists", Array.isArray(listNew("ADMIN-CODE")));
  check("F3 NEW gate: wrong code still refused", listNew("WRONG").error === "invalid access code");
  check("F3 NEW gate: empty code still refused", listNew("").error.indexOf("required") !== -1);
}

// ================= 3. STATIC WIRING ================================
section("3. Static wiring — Fix 12 client paths exist and are gated");
{
  check("F2: compose button renders on the post gate (Rep included)", html.indexOf("const manage = timAnnCanPost84();") !== -1);
  check("F2: post function routes Rep through tim_rep_post_announcement", html.indexOf('"tim_rep_post_announcement"') !== -1);
  check("F2: Rep post missing-SQL toast names tim_role_publish_fix12.sql", html.indexOf("tim_role_publish_fix12.sql") !== -1);
  check("F2: delete function routes Rep through tim_rep_delete_announcement", html.indexOf('"tim_rep_delete_announcement"') !== -1);
  check("F2: fetch routes Rep through tim_rep_list_announcements", html.indexOf('"tim_rep_list_announcements"') !== -1);
  check("F2: card delete button is per-announcement (own-only)", html.indexOf("const manage = timAnnCanDelete84(a);") !== -1);
  check("F2: ask-delete checks the per-announcement rule", html.indexOf("if (!timAnnCanDelete84(a)) return;") !== -1);
  check("F2: Coordination form opens to Rep too (post gate)", html.indexOf("${timAnnCanPost84() ? `") !== -1);
  check("F2: Coordination text now says Rep publishes (old 'Admin only' wording gone)", html.indexOf("نشر الإعلانات للسوبر أدمن والأدمن والمندوب") !== -1 && html.indexOf("نشر الإعلانات للسوبر أدمن والأدمن فقط") === -1);
  check("F2: Coordination delete is per-announcement", html.indexOf("${timAnnCanDelete84(an) ? `<button data-coord-ann-del=") !== -1);
  check("F1: plans publish sends the 4-arg call (actor hint) with a 3-arg fallback", html.indexOf('p_actor_email: timSessionActorEmail() }') !== -1 && html.indexOf('timDpRpc("tim_publish_doctor_plans"') !== -1);
  check("F1: plans publish for the bound doctor only (client binding)", html.indexOf("timDpPublishCurrentPlans") !== -1 && html.indexOf("timBoundDoctor()") !== -1);
  check("Doctor lecture upload: scope check runs before any cloud write", html.indexOf("timDoctorPublishTargetAllowedMulti(meta.targetGroup") !== -1);
  check("Doctor attendance save: bound-subject + bound-group checks run first", html.indexOf("لا يمكنك حفظ تحضير لمادة خارج مادتك") !== -1 && html.indexOf("لا يمكنك حفظ تحضير لمجموعة خارج مجموعاتك") !== -1);
  check("Rep attendance save: rep_can_mark flag must be fetched true (fail closed)", html.indexOf("if (_flags.rep !== true)") !== -1);
  check("Rep attendance save: cloud verification re-reads the register", html.indexOf("timAttVerifyCloudSave(sheet, payload)") !== -1);
  check("Results upload: Admin/SA + Rep own-gender gate (Fix 23 cell 58)", html.indexOf('ui.role !== "Representative"') !== -1 && html.indexOf("رفع النتائج للسوبر أدمن والأدمن والمندوب") !== -1);
  check("Results upload: cloud-first, failure keeps preview, no local-only claim (Fix 23 cell 59)", html.indexOf("تعذّر حفظ النتائج في السحابة — لم يُحفظ شيء") !== -1 && html.indexOf("حُفظت النتائج محلياً فقط") === -1);
  check("Schedule publish: atomic bundle first, verify by re-read", html.indexOf("timRepPublishBundleRpc(_frags, merged)") !== -1 && html.indexOf("timRepGetPublishedScopes()") !== -1);
  check("Student delete: verified-gone required before success", html.indexOf("if (!d.verified_gone) return { ok: false, error: ") !== -1);
  check("Lecture delete: verified-gone + downloaded-copy purge", html.indexOf("timLfVerifyGoneFromCloud(id)") !== -1 && html.indexOf("timLfPurgeDownloadedCopy83(id)") !== -1);
  check("No Fix 10a leftovers anywhere", html.indexOf("10a") === -1 && sql.indexOf("10a") === -1);
  check("No Fix 10a filename referenced", html.indexOf("tim_role_publish_fix10a") === -1 && sql.indexOf("tim_role_publish_fix10a") === -1);
}

// ================= 4. SQL SHAPE ======================================
section("4. SQL shape — tim_role_publish_fix12.sql");
{
  check("file names itself Fix 12", sql.indexOf("Phase 2 Fix 12") !== -1 && sql.indexOf("tim_role_publish_fix12.sql") !== -1);
  check("Rep post RPC defined (4 args, scope default null)", sql.indexOf("create or replace function public.tim_rep_post_announcement(") !== -1);
  check("Rep list RPC defined (no args)", sql.indexOf("create or replace function public.tim_rep_list_announcements()") !== -1);
  check("Rep delete RPC defined (uuid)", sql.indexOf("create or replace function public.tim_rep_delete_announcement(") !== -1);
  check("Rep JWT helper defined (self-contained copy)", sql.indexOf("create or replace function public.tim_rep_jwt_email()") !== -1);
  check("created_by_email column added (IF NOT EXISTS)", sql.indexOf("add column if not exists created_by_email text;") !== -1);
  check("target_scope column guarded too (post inserts it)", sql.indexOf("add column if not exists target_scope text;") !== -1);
  check("plans publish redefined (3-arg canonical)", sql.indexOf("create or replace function public.tim_publish_doctor_plans(\n  p_code   text,\n  p_doctor text,\n  p_plans  jsonb\n)") !== -1);
  check("plans publish 4-arg overload added (actor hint, no default → no ambiguity)", sql.indexOf("create or replace function public.tim_publish_doctor_plans(\n  p_code text,\n  p_doctor text,\n  p_plans jsonb,\n  p_actor_email text\n)") !== -1);
  check("F1: plans gate uses tim_fx1_any_code_role (session/§67 proof)", sql.indexOf("v_role := public.tim_fx1_any_code_role(btrim(p_code));") !== -1);
  check("F1: plans gate binds via tim_fx1_resolve_actor", sql.indexOf("v_actor := public.tim_fx1_resolve_actor(btrim(p_code), null);") !== -1);
  check("F1: plans function refuses unbound doctors + mismatches", sql.indexOf("doctor_not_bound") !== -1 && sql.indexOf("doctor_mismatch") !== -1);
  check("F1: plans function forces the stored name to the resolved account", sql.indexOf("p_doctor := v_name;") !== -1);
  check("F1: plans function does NOT use tim_validate_code (old gate gone)", (() => {
    const start = sql.indexOf("create or replace function public.tim_publish_doctor_plans(\n  p_code   text,");
    const end = sql.indexOf("create or replace function public.tim_publish_doctor_plans(\n  p_code text,");
    const body = sql.slice(start, end);
    return body.indexOf("tim_validate_code") === -1;
  })());
  check("F2: Rep post validates scope server-side (same ids as Admin poster)", sql.indexOf("v_scope !~ '^theo-[AB]$'") !== -1 && sql.indexOf("v_scope !~ '^prac-([1-9]|1[0-9])$'") !== -1);
  check("F2: Rep post stamps Representative + JWT email", sql.indexOf("'Representative',") !== -1 && sql.indexOf("created_by_email, expires_at, target_scope") !== -1);
  check("F2: Rep delete checks own role + own email", sql.indexOf("and created_by_role = 'Representative'") !== -1 && sql.indexOf("and lower(coalesce(created_by_email, '')) = v_email;") !== -1);
  check("F2: Rep delete returns not_found_or_not_yours when nothing deleted", sql.indexOf("not_found_or_not_yours") !== -1);
  check("F3: NO tim_list_announcements redefinition here (Fix 11 owns it)", sql.indexOf("function public.tim_list_announcements(") === -1);
  check("F3: Fix 11 merge patch documented in the header", sql.indexOf("tim_code_role94(trim(p_code))") !== -1 && sql.indexOf("MERGE this gate") !== -1);
  check("No Fix 11 territory touched: no upload/schedule-bundle redefinition", sql.indexOf("function public.tim_upload_lecture_file(") === -1 && sql.indexOf("function public.tim_publish_schedule_bundle(") === -1 && sql.indexOf("function public.tim_rep_upload_lecture(") === -1);
  check("Grants for all six new/changed functions", ["tim_rep_jwt_email()", "tim_rep_post_announcement(text, text, int, text)", "tim_rep_list_announcements()", "tim_rep_delete_announcement(uuid)", "tim_publish_doctor_plans(text, text, jsonb)", "tim_publish_doctor_plans(text, text, jsonb, text)"].every(g => sql.indexOf("grant execute on function public." + g) !== -1));
  check("Nothing destructive: no DROP TABLE / TRUNCATE / CREATE POLICY", !/\bdrop\s+table\b/i.test(sql) && !/\btruncate\b/i.test(sql) && !/create policy/i.test(sql));
  check("No secret-looking literal (no 32+ hex string)", !/'[0-9a-f]{32,}'/i.test(sql));
  check("Prerequisites + run order documented", sql.indexOf("RUN ONCE, AFTER all of:") !== -1 && sql.indexOf("tim_doctor_plans.sql") !== -1 && sql.indexOf("tim_announcements_my.sql") !== -1);
  check("Never-re-run warning names the file that would clobber the plans gate", sql.indexOf("tim_doctor_plans.sql\n-- would reinstall the shared-code-only plans gate") !== -1);
}

// ================= 5. JS SYNTAX ======================================
section("5. JS syntax — every inline <script> block in index.html compiles");
{
  const blocks = [];
  const re = /<script([^>]*)>([\s\S]*?)<\/script>/gi;
  let m;
  while ((m = re.exec(html)) !== null) {
    const type = /type\s*=\s*["']([^"']+)["']/.exec(m[1]);
    if (type && !/javascript|ecmascript|module/.test(type[1])) continue;
    blocks.push(m[2]);
  }
  check("found inline script blocks", blocks.length >= 1, blocks.length + " blocks");
  let compiled = 0, bad = null;
  for (const b of blocks) {
    if (!b.trim()) continue;
    try { new vm.Script(b, { filename: "index.html:inline" }); compiled++; }
    catch (e) { bad = String((e && e.message) || e); break; }
  }
  check("all inline script blocks compile", bad === null, bad || (compiled + " blocks compiled"));
  try { new vm.Script(sql, { filename: "tim_role_publish_fix12.sql" }); check("SQL file is not JS (skipped, not a failure)", true); }
  catch (e) { check("SQL file is not JS (skipped, not a failure)", true); }
}

console.log("\n========================================");
console.log("PASS " + pass + "  FAIL " + fail);
if (fail) { console.log("Failures:\n- " + failures.join("\n- ")); process.exit(1); }
console.log("ROLE PUBLISH AUDIT (FIX 12) HARNESS: ALL GREEN");
