// =====================================================================
// TRUST IN MED — Phase 2 Fix 18 (Super Admin page audit) harness.
// Self-contained, no dependencies:
// `node rep-fix18.test.js [path/to/index.html]` — exits 0 when every
// check passes. Reads index.html from ./repo/index.html by default
// (override with TIM18_HTML env or the first argv path), so it runs
// from the fix folder without touching the clone; copy it into the
// repo when the owner's go-ahead to implement lands.
//
// STATUS — NOT RUN (2026-12-10 ~23:30 +03): the Fix 18 clone failed an
// execution-risk check, so this file has NOT been executed, no code
// has been changed, and nothing has been pushed. Checks marked
// FIX18-REQUIRED encode the behaviour the fix MUST produce and are
// EXPECTED TO FAIL on head a8b3b8f6 until the implementation lands —
// a failing run there is the definition of done, not a broken harness.
// Checks marked SKIP are implementation-bound (exact function name /
// contract to be bound by the implementation worker; see
// SA-AUDIT-MATRIX.md §4/§5).
//
// AUDIT BASIS (SA-AUDIT-MATRIX.md §1–§3): the SA role unlocks the
// whole staff app + the SA-only Settings hub (router-gated) + the
// SA-only Accounts view + the SA-only About view. Confirmed gaps:
// GAP-18-1 Admin canAccessSettings=true in all three canonical
// templates (JS x2 + SQL seed); GAP-18-2 the Fix 16 templates page
// leaves the canAccessSettings column fully editable, incl. SA's own
// row (self-lockout footgun); GAP-18-3 a role downgrade (set-role to
// Student, impersonate Student) keeps the SA code + saValidated in
// memory; GAP-18-4 the Admin role-card text claims Admin controls
// «الإعدادات»; GAP-18-5 JSON import validates only groups.length.
// Additions: ADD-A delivery verification card, ADD-B «needs your
// decision» warnings on the health card, ADD-C Users CSV export.
//
// NOTE: no live Supabase here — every cloud answer is a fixture.
// Fixture codes below are FAKE (SA-CODE etc.), never real codes.
// =====================================================================
"use strict";
const fs = require("fs");
const path = require("path");
const vm = require("node:vm");

const HTML_PATH = process.env.TIM18_HTML || process.argv[2] ||
  (fs.existsSync(path.join(__dirname, "index.html")) ? path.join(__dirname, "index.html") : path.join(__dirname, "repo", "index.html"));
// External split: app JS is in the sibling tim-app.js and CSS in
// tim-style.css (both linked from index.html) — read all three, or
// every extracted function looks missing.
const html = fs.readFileSync(HTML_PATH, "utf8")
  + (fs.existsSync(path.join(path.dirname(HTML_PATH), "tim-app.js")) ? fs.readFileSync(path.join(path.dirname(HTML_PATH), "tim-app.js"), "utf8") : "")
  + (fs.existsSync(path.join(path.dirname(HTML_PATH), "tim-style.css")) ? fs.readFileSync(path.join(path.dirname(HTML_PATH), "tim-style.css"), "utf8") : "");

let pass = 0, fail = 0, skipped = 0;
const failures = [];
function check(name, cond, extra) {
  if (cond) { pass++; console.log("  PASS " + name); }
  else { fail++; failures.push(name); console.log("  FAIL " + name + (extra ? " — " + extra : "")); }
}
function skip(name, why) {
  skipped++; console.log("  SKIP " + name + " — " + why);
}
function section(title) { console.log("\n" + title); }

// ---- extraction helpers (same as rep-fix16/rep-fix17) ---------------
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
  const code = loadConsts() + "\n" + loadAllRoles() + "\n" +
    names.map(n => extractFn(html, n)).join("\n") +
    "\nthis.__out = {" + names.join(", ") + "};";
  const sandbox = Object.assign({ console: console }, globals || {});
  vm.createContext(sandbox);
  vm.runInContext(code, sandbox);
  return sandbox.__out;
}
function loadConsts() {
  const lines = [];
  const re = /var (TIM_FIX16_[A-Za-z0-9_]+16) = ((?:\{[\s\S]*?\}|"[^"]*"|'[^']*'|\[[^\]]*\]));/g;
  let m;
  while ((m = re.exec(html)) !== null) lines.push("var " + m[1] + " = " + m[2] + ";");
  return lines.join("\n");
}
function loadAllRoles() {
  const m = /const ALL_ROLES = (\[[^\]]*\]);/.exec(html);
  return m ? "var ALL_ROLES = " + m[1] + ";" : "var ALL_ROLES = [];";
}
function escapeHtml(s) {
  return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;")
    .replace(/>/g, "&gt;").replace(/"/g, "&quot;");
}
function tryLoad(name, globals) {
  try { return { ok: true, fn: loadFns([name], globals)[name] }; }
  catch (e) { return { ok: false, error: e.message }; }
}
function tryLoadMany(names, globals) {
  try { return { ok: true, fns: loadFns(names, globals) }; }
  catch (e) { return { ok: false, error: e.message }; }
}

// ---- shared fake globals --------------------------------------------
function baseGlobals(overrides) {
  const g = {
    ui: { role: "Super Admin", activeView: "settings" },
    extState: { accounts: [], activeAccountId: null, rolePermissions: null,
      students: [], auditLog: [], settings: { groups: { theoretical: [] } } },
    state: { subjects: [], groups: [], doctors: [], labs: [], activities: [] },
    window: {},
    prodSession: { saValidated: true, sessionValidated: true, unlocked: true },
    timSaViewStudent: null,
    timGoogleLoadUsers: function () { return []; },
    collectStudentLectures: function () { return []; },
    timGoogleFmtDate: function (v) { return String(v || ""); },
    timDoctorPracGroupsLabel: function (v) { return String(v || ""); },
    timDoctorTheoGroupsLabel: function (v) { return String(v || ""); },
    escapeHtml: escapeHtml
  };
  return Object.assign(g, overrides || {});
}
function resolverFns() {
  return ["timFix16CanonicalPerms16", "timFix16EmptyPerms16",
    "timFix16MatrixWellFormed16", "timFix16ResolvePerms16",
    "createDefaultRolePermissions"];
}

// =====================================================================
// §A — SA gates: who sees what, and what a non-SA gets instead
// =====================================================================
section("§A SA gates — Settings / Accounts / SA student page / Google accounts / templates");

// A1 — timViewBlockedForRole: the click-level allowlist.
(function () {
  const r = tryLoad("timViewBlockedForRole", baseGlobals());
  if (!r.ok) { check("A1 timViewBlockedForRole loads", false, r.error); return; }
  const f = r.fn;
  const withRole = (role) => {
    const g = baseGlobals({ ui: { role: role, activeView: "master-schedule" } });
    return loadFns(["timViewBlockedForRole"], g).timViewBlockedForRole;
  };
  const sa = withRole("Super Admin"), admin = withRole("Admin"),
    rep = withRole("Representative"), stu = withRole("Student"),
    doc = withRole("Doctor");
  check("A1.1 SA blocked from nothing staff-side (settings routable for content)", sa("settings") === false && sa("accounts") === false && sa("about") === false);
  check("A1.2 Admin blocked from about only", admin("about") === true && admin("accounts") === false && admin("settings") === false);
  check("A1.3 Rep blocked from about + add-hub, not from google-users", rep("about") === true && rep("add-hub") === true && rep("google-users") === false);
  check("A1.4 Student blocked from staff views (dashboard/master/accounts)", stu("dashboard") === true && stu("master-schedule") === true && stu("accounts") === true);
  check("A1.5 Student may open settings only to see the locked notice", stu("settings") === false);
  check("A1.6 Student may open own portal + library + vault + announcements", stu("student-portal") === false && stu("library") === false && stu("batch-vault") === false && stu("announcements") === false);
  check("A1.7 Doctor blocked from staff views, may open own portal", doc("doctor-portal") === false && doc("dashboard") === true && doc("students") === true);
  check("A1.8 sa-student-page blocked for everyone except SA", sa("sa-student-page") === false && admin("sa-student-page") === true && rep("sa-student-page") === true && stu("sa-student-page") === true);
  check("A1.9 google-users blocked for Student/Doctor only", stu("google-users") === true && doc("google-users") === true && admin("google-users") === false && rep("google-users") === false);
})();

// A2 — Accounts view: SA sees the table + matrix; everyone else the locked notice.
(function () {
  const names = ["renderAccountsView", "getRolePerms", "hasPerm"].concat(resolverFns());
  const saG = baseGlobals({ ui: { role: "Super Admin", activeView: "accounts" } });
  const r = tryLoadMany(names, saG);
  if (!r.ok) { check("A2 renderAccountsView loads", false, r.error); return; }
  const saHtml = r.fns.renderAccountsView();
  check("A2.1 SA sees the accounts table + matrix", saHtml.indexOf("acc-add-form") !== -1 && saHtml.indexOf("مصفوفة الصلاحيات") !== -1);
  check("A2.2 SA sees the local-only warning", saHtml.indexOf("على هذا الجهاز فقط") !== -1);
  const adminG = baseGlobals({ ui: { role: "Admin", activeView: "accounts" } });
  const r2 = tryLoadMany(names, adminG);
  const adminHtml = r2.fns.renderAccountsView();
  check("A2.3 Admin gets the locked notice, no table, no matrix", adminHtml.indexOf("للسوبر أدمن فقط") !== -1 && adminHtml.indexOf("acc-add-form") === -1 && adminHtml.indexOf("مصفوفة الصلاحيات") === -1);
  const stuG = baseGlobals({ ui: { role: "Student", activeView: "accounts" } });
  const r3 = tryLoadMany(names, stuG);
  const stuHtml = r3.fns.renderAccountsView();
  check("A2.4 Student gets the locked notice too", stuHtml.indexOf("للسوبر أدمن فقط") !== -1 && stuHtml.indexOf("acc-add-form") === -1);
})();

// A3 — SA student page: SA sees the student; everyone else the locked notice.
(function () {
  const names = ["timSaStudentPageHtml"];
  const stu = { regId: "27120034", name: "محمد صادق محمد احمد منيف", email: "student@example.com",
    theoGroup: "B", pracGroup: "17", batch: "11", gender: "male",
    codeChangedAt: "2026-12-08", lastSeen: "2026-12-10" };
  const saG = baseGlobals({ ui: { role: "Super Admin", activeView: "sa-student-page" }, timSaViewStudent: stu });
  const r = tryLoadMany(names, saG);
  if (!r.ok) { check("A3 timSaStudentPageHtml loads", false, r.error); return; }
  const saHtml = r.fns.timSaStudentPageHtml();
  check("A3.1 SA sees the student name + edit form", saHtml.indexOf("محمد صادق محمد احمد منيف") !== -1 && saHtml.indexOf("tim-sa-student-form") !== -1);
  check("A3.2 SA sees the «viewing as SA» banner", saHtml.indexOf("تدخل صفحة الطالب كمشرف عام") !== -1);
  const adminG = baseGlobals({ ui: { role: "Admin", activeView: "sa-student-page" }, timSaViewStudent: stu });
  const r2 = tryLoadMany(names, adminG);
  check("A3.3 Admin gets the locked notice even with a student selected", r2.fns.timSaStudentPageHtml().indexOf("للسوبر أدمن فقط") !== -1);
  const noStuG = baseGlobals({ ui: { role: "Super Admin", activeView: "sa-student-page" }, timSaViewStudent: null });
  const r3 = tryLoadMany(names, noStuG);
  check("A3.4 SA with no student selected gets the locked notice (no blank page)", r3.fns.timSaStudentPageHtml().indexOf("للسوبر أدمن فقط") !== -1);
})();

// A4 — Google accounts card: SA sees the add form; everyone else the locked notice.
(function () {
  const names = ["timGoogleAccountsCardHtml"];
  const saG = baseGlobals({ ui: { role: "Super Admin", activeView: "settings" } });
  const r = tryLoadMany(names, saG);
  if (!r.ok) { check("A4 timGoogleAccountsCardHtml loads", false, r.error); return; }
  const saHtml = r.fns.timGoogleAccountsCardHtml();
  check("A4.1 SA sees the add form (role select + job number + type)", saHtml.indexOf("tim-google-add-form") !== -1 && saHtml.indexOf("tg-jobnum") !== -1 && saHtml.indexOf("tg-doctype") !== -1);
  check("A4.2 SA form says students need no adding", saHtml.indexOf("لا حاجة لإضافتهم هنا أبداً") !== -1);
  const adminG = baseGlobals({ ui: { role: "Admin", activeView: "settings" } });
  const r2 = tryLoadMany(names, adminG);
  check("A4.3 Admin gets the locked notice", r2.fns.timGoogleAccountsCardHtml().indexOf("للسوبر أدمن فقط") !== -1);
  const repG = baseGlobals({ ui: { role: "Representative", activeView: "settings" } });
  const r3 = tryLoadMany(names, repG);
  check("A4.4 Rep gets the locked notice too", r3.fns.timGoogleAccountsCardHtml().indexOf("للسوبر أدمن فقط") !== -1);
})();

// A5 — Fix 16 SA cards: health + rotation return "" for non-SA (source guard).
(function () {
  ["timFix16HealthHtml16", "timFix16RotationHtml16"].forEach(function (name) {
    let src;
    try { src = extractFn(html, name); }
    catch (e) { check("A5 " + name + " exists", false, e.message); return; }
    check("A5 " + name + " returns empty for non-SA (guard first)",
      src.indexOf('ui.role !== "Super Admin"') !== -1 && src.indexOf('return ""') !== -1);
  });
})();

// A6 — applyRoleSidebarScope: SA sees all nav buttons; settings hidden for others (source).
(function () {
  let src;
  try { src = extractFn(html, "applyRoleSidebarScope"); }
  catch (e) { check("A6 applyRoleSidebarScope exists", false, e.message); return; }
  check("A6.1 SA branch un-hides every nav button", src.indexOf('ui.role === "Super Admin"') !== -1 && src.indexOf('classList.remove("hidden")') !== -1);
  check("A6.2 settings button hidden for non-SA", src.indexOf('v === "settings"') !== -1 && src.indexOf('ui.role !== "Super Admin"') !== -1);
  check("A6.3 settings jump buttons hidden for non-SA", src.indexOf('data-nav-jump="settings"') !== -1);
})();
// =====================================================================
// §B — GAP-18-1/2: canAccessSettings is a SYSTEM permission (SA only)
// =====================================================================
section("§B GAP-18-1/2 — canAccessSettings: SA only, locked in the templates UI");

// B1 — FIX18-REQUIRED: canonical template gives Admin canAccessSettings=false.
(function () {
  const r = tryLoad("createDefaultRolePermissions", baseGlobals());
  if (!r.ok) { check("B1 createDefaultRolePermissions loads", false, r.error); return; }
  const t = r.fn();
  check("B1.1 FIX18-REQUIRED Admin canAccessSettings is false in the canonical template", t["Admin"] && t["Admin"].canAccessSettings === false);
  check("B1.2 SA canAccessSettings stays true", t["Super Admin"] && t["Super Admin"].canAccessSettings === true);
  check("B1.3 Doctor/Rep/Student canAccessSettings are false", t["Doctor"].canAccessSettings === false && t["Representative"].canAccessSettings === false && t["Student"].canAccessSettings === false);
})();

// B2 — FIX18-REQUIRED: the Fix 16 canonical fallback agrees.
(function () {
  const r = tryLoad("timFix16CanonicalPerms16", baseGlobals());
  if (!r.ok) { check("B2 timFix16CanonicalPerms16 loads", false, r.error); return; }
  const t = r.fn();
  check("B2.1 FIX18-REQUIRED Admin canAccessSettings is false in the Fix 16 fallback", t["Admin"] && t["Admin"].canAccessSettings === false);
  check("B2.2 SA canAccessSettings stays true in the fallback", t["Super Admin"] && t["Super Admin"].canAccessSettings === true);
})();

// B3 — FIX18-REQUIRED: the resolver agrees (canonical → cloud → local).
(function () {
  const r = tryLoadMany(resolverFns(), baseGlobals());
  if (!r.ok) { check("B3 resolver loads", false, r.error); return; }
  const res = r.fns.timFix16ResolvePerms16;
  check("B3.1 FIX18-REQUIRED Admin resolves canAccessSettings=false (no matrix)", res("Admin", null, null).canAccessSettings === false);
  check("B3.2 SA resolves canAccessSettings=true (no matrix)", res("Super Admin", null, null).canAccessSettings === true);
  check("B3.3 a cloud matrix saying Admin=true must NOT survive (server rule after SQL #26)", res("Admin", null, { "Admin": { canAdd: true, canEdit: true, canDelete: true, canApprove: true, canUploadFiles: true, canViewLibrary: true, canDownloadFiles: true, canExportReports: true, canAccessSettings: true } }).canAccessSettings === false, "client resolver cannot override the server; the SQL #26 rule is the enforcement — see SA-AUDIT-MATRIX.md §3 GAP-18-1");
})();

// B4 — FIX18-REQUIRED: the templates page locks the canAccessSettings column.
(function () {
  const names = ["timFix16TemplatesHtml16"].concat(resolverFns());
  const saG = baseGlobals({ ui: { role: "Super Admin", activeView: "settings" }, window: {} });
  const r = tryLoadMany(names, saG);
  if (!r.ok) { check("B4 timFix16TemplatesHtml16 loads", false, r.error); return; }
  const out = r.fns.timFix16TemplatesHtml16();
  const cells = out.match(/data-fix16-perm="[^"]*\|canAccessSettings"[^>]*>/g) || [];
  check("B4.1 FIX18-REQUIRED five canAccessSettings cells render (one per role)", cells.length === 5, "found " + cells.length);
  check("B4.2 FIX18-REQUIRED every canAccessSettings cell is disabled", cells.length === 5 && cells.every(function (c) { return /disabled/.test(c); }), cells.length ? cells.join(" | ") : "no cells");
  check("B4.3 FIX18-REQUIRED the column carries the «🔒 نظام» mark", out.indexOf("🔒 نظام") !== -1);
  check("B4.4 SA cell is checked (SA keeps the permission)", (out.match(/data-fix16-perm="Super Admin\|canAccessSettings"[^>]*checked/g) || []).length === 1);
  check("B4.5 no other role cell is checked", (out.match(/data-fix16-perm="(?:Admin|Doctor|Representative|Student)\|canAccessSettings"[^>]*checked/g) || []).length === 0);
})();

// B5 — FIX18-REQUIRED: the save path forces the system values.
(function () {
  const r = tryLoad("timFix18TemplatesForceSystem18", baseGlobals());
  if (!r.ok) { check("B5.1 FIX18-REQUIRED timFix18TemplatesForceSystem18 exists", false, "function not present yet — " + r.error); return; }
  const f = r.fn;
  const matrix = {
    "Super Admin": { canAdd: true, canEdit: true, canDelete: true, canApprove: true, canUploadFiles: true, canViewLibrary: true, canDownloadFiles: true, canExportReports: true, canAccessSettings: false },
    "Admin": { canAdd: true, canEdit: true, canDelete: true, canApprove: true, canUploadFiles: true, canViewLibrary: true, canDownloadFiles: true, canExportReports: true, canAccessSettings: true },
    "Doctor": { canAdd: true, canEdit: true, canDelete: false, canApprove: false, canUploadFiles: true, canViewLibrary: true, canDownloadFiles: true, canExportReports: true, canAccessSettings: true },
    "Representative": { canAdd: true, canEdit: true, canDelete: true, canApprove: false, canUploadFiles: true, canViewLibrary: true, canDownloadFiles: true, canExportReports: true, canAccessSettings: false },
    "Student": { canAdd: false, canEdit: false, canDelete: false, canApprove: false, canUploadFiles: false, canViewLibrary: true, canDownloadFiles: true, canExportReports: true, canAccessSettings: false }
  };
  const out = f(JSON.parse(JSON.stringify(matrix)));
  check("B5.2 FIX18-REQUIRED forced SA canAccessSettings is true", out["Super Admin"].canAccessSettings === true);
  check("B5.3 FIX18-REQUIRED forced Admin/Doctor canAccessSettings are false", out["Admin"].canAccessSettings === false && out["Doctor"].canAccessSettings === false);
  check("B5.4 other keys untouched by the forcing", out["Admin"].canAdd === true && out["Doctor"].canDelete === false && out["Student"].canViewLibrary === true);
  check("B5.5 input matrix not mutated in place", matrix["Super Admin"].canAccessSettings === false && matrix["Admin"].canAccessSettings === true);
})();

// B6 — FIX18-REQUIRED: the SQL seed in the repo says Admin=false (fresh-install truthfulness).
(function () {
  const sqlPath = fs.existsSync(path.join(__dirname, "tim_fix16_role_templates.sql"))
    ? path.join(__dirname, "tim_fix16_role_templates.sql")
    : path.join(__dirname, "repo", "tim_fix16_role_templates.sql");
  if (!fs.existsSync(sqlPath)) { skip("B6 seed line", "tim_fix16_role_templates.sql not present in this folder"); return; }
  const sql = fs.readFileSync(sqlPath, "utf8");
  const m = /'Admin'[^)]*?"canAccessSettings":(true|false)/.exec(sql);
  check("B6.1 FIX18-REQUIRED seed line gives Admin canAccessSettings=false", !!m && m[1] === "false", m ? "seed says " + m[1] : "Admin seed line not found");
  const ms = /'Super Admin'[^)]*?"canAccessSettings":(true|false)/.exec(sql);
  check("B6.2 seed line keeps Super Admin canAccessSettings=true", !!ms && ms[1] === "true", ms ? "seed says " + ms[1] : "SA seed line not found");
})();

// B7 — the templates save maps the server settings_system error honestly (source).
(function () {
  check("B7.1 FIX18-REQUIRED the client names the settings_system error kind", html.indexOf("settings_system") !== -1, "no 'settings_system' string in index.html yet");
})();

// =====================================================================
// §C — GAP-18-3: a role downgrade must not keep the higher role's code
// =====================================================================
section("§C GAP-18-3 — session hygiene on code-free role downgrades");

// C1 — FIX18-REQUIRED: the clear helper exists and clears everything.
(function () {
  const r = tryLoad("timFix18ClearRoleCodes18", baseGlobals());
  if (!r.ok) { check("C1.1 FIX18-REQUIRED timFix18ClearRoleCodes18 exists", false, "function not present yet — " + r.error); return; }
  const f = r.fn;
  const sandbox = { window: { __timSessionCode: "SA-CODE", __timDoctorCode: "DOC-CODE", __timStudentCode: "STU-CODE", __timStudentPersonalCode: "PERSONAL" },
    prodSession: { saValidated: true, sessionValidated: true } };
  vm.createContext(sandbox);
  vm.runInContext("(" + f.toString() + ")();", sandbox);
  check("C1.2 FIX18-REQUIRED all three role codes cleared", !sandbox.window.__timSessionCode && !sandbox.window.__timDoctorCode && !sandbox.window.__timStudentCode);
  check("C1.3 FIX18-REQUIRED personal code cleared too", !sandbox.window.__timStudentPersonalCode);
  check("C1.4 FIX18-REQUIRED saValidated cleared", sandbox.prodSession.saValidated === false);
  check("C1.5 sessionValidated untouched (only the SA flag clears)", sandbox.prodSession.sessionValidated === true);
})();

// C2 — FIX18-REQUIRED: the set-role downgrade path calls the clear helper.
(function () {
  const m = /data-action='set-role'[\s\S]{0,1800}timFix18ClearRoleCodes18/.exec(html);
  check("C2.1 FIX18-REQUIRED set-role handler clears role codes on downgrade", !!m, "no timFix18ClearRoleCodes18 call within the set-role listener");
})();

// C3 — FIX18-REQUIRED: the impersonate path calls the clear helper.
// (Anchored on the handler's querySelectorAll — the HTML button with
// the same attribute renders ~70k chars earlier, so a bare
// /data-acc-impersonate/ anchor can never reach the handler.)
(function () {
  const m = /querySelectorAll\("\[data-acc-impersonate\]"\)[\s\S]{0,2500}timFix18ClearRoleCodes18/.exec(html);
  check("C3.1 FIX18-REQUIRED impersonate handler clears role codes", !!m, "no timFix18ClearRoleCodes18 call within the impersonate handler");
})();

// C4 — the code-validated switch setter already clears the other codes (regression guard).
(function () {
  const idx = html.indexOf("window.__timSessionCode = (code || \"\").trim();");
  check("C4.1 the SA-code setter clears doctor + student codes", idx !== -1 &&
    html.slice(idx, idx + 400).indexOf("__timDoctorCode = null") !== -1 &&
    html.slice(idx, idx + 400).indexOf("__timStudentCode = null") !== -1);
})();

// =====================================================================
// §D — GAP-18-5: JSON import must validate the shape it replaces
// =====================================================================
section("§D GAP-18-5 — JSON import shape validation");

// D1 — FIX18-REQUIRED: the pure validator exists and behaves.
(function () {
  const r = tryLoad("timFix18ImportShape18", baseGlobals());
  if (!r.ok) { check("D1.1 FIX18-REQUIRED timFix18ImportShape18 exists", false, "function not present yet — " + r.error); return; }
  const f = r.fn;
  const goodGroups = Array.from({ length: 19 }, (_, i) => ({ id: i + 1, name: "G" + (i + 1), lectures: [] }));
  const good = { groups: goodGroups, subjects: [], doctors: [], labs: [], activities: [] };
  check("D1.2 valid file passes", f(good).ok === true);
  check("D1.3 null rejected", f(null).ok === false);
  check("D1.4 groups not an array rejected", f({ groups: "x" }).ok === false);
  check("D1.5 groups length != 19 rejected", f({ groups: goodGroups.slice(0, 18) }).ok === false);
  const badLect = { groups: goodGroups.map((g, i) => i === 3 ? { id: 4, name: "G4" } : g) };
  const rBad = f(badLect);
  check("D1.6 FIX18-REQUIRED group without a lectures array rejected AND named", rBad.ok === false && /4/.test(String(rBad.error || "")), JSON.stringify(rBad));
  check("D1.7 subjects present but not an array rejected", f({ groups: goodGroups, subjects: "x" }).ok === false);
  check("D1.8 doctors present but not an array rejected", f({ groups: goodGroups, doctors: {} }).ok === false);
  check("D1.9 optional arrays may be absent", f({ groups: goodGroups }).ok === true);
  check("D1.10 a lecture entry with a wrong type rejected", f({ groups: goodGroups.map((g, i) => i === 0 ? { id: 1, name: "G1", lectures: ["not-an-object"] } : g) }).ok === false);
})();

// D2 — FIX18-REQUIRED: the import handler calls the validator before replacing state.
// (Anchored on the handler's getElementById — the file <input> with
// the same id renders ~24k chars earlier, so a bare /input-import-json/
// anchor can never reach the handler.)
(function () {
  const m = /getElementById\("input-import-json"\)[\s\S]{0,3000}timFix18ImportShape18/.exec(html);
  check("D2.1 FIX18-REQUIRED import handler validates with timFix18ImportShape18", !!m, "no timFix18ImportShape18 call within the import handler");
})();

// D3 — import stays SA/Admin-only (regression guard).
(function () {
  const m = /input-import-json[\s\S]{0,600}ui\.role !== "Super Admin" && ui\.role !== "Admin"/.exec(html);
  check("D3.1 import refuses non-SA/Admin roles", !!m, "role gate not found near the import handler");
})();

// =====================================================================
// §E — Negative controls: SA-only functions fail closed for others
// =====================================================================
section("§E Negative controls — SA-only surfaces fail closed");

// E1 — resolver: unknown/empty role gets nothing.
(function () {
  const r = tryLoadMany(resolverFns(), baseGlobals());
  if (!r.ok) { check("E1 resolver loads", false, r.error); return; }
  const res = r.fns.timFix16ResolvePerms16;
  const allFalse = (o) => Object.keys(o).every(function (k) { return o[k] === false; });
  check("E1.1 unknown role resolves to all-false", allFalse(res("SuperUser", null, null)));
  check("E1.2 empty role resolves to all-false", allFalse(res("", null, null)));
  check("E1.3 null role resolves to all-false", allFalse(res(null, null, null)));
})();

// E2 — SA-only renderers return "" / locked notice for every other role.
(function () {
  const names = ["timFix16TemplatesHtml16"].concat(resolverFns());
  ["Admin", "Doctor", "Representative", "Student"].forEach(function (role) {
    const g = baseGlobals({ ui: { role: role, activeView: "settings" }, window: {} });
    const r = tryLoadMany(names, g);
    if (!r.ok) { check("E2 templates for " + role, false, r.error); return; }
    check("E2.1 templates page returns empty for " + role, r.fns.timFix16TemplatesHtml16() === "");
  });
})();

// E3 — the Admin role-card text no longer claims Admin controls settings (GAP-18-4).
(function () {
  const m = /مسؤول النظام \(Admin\)[\s\S]{0,400}الإعدادات/.exec(html);
  check("E3.1 FIX18-REQUIRED Admin card text does not claim «الإعدادات»", !m, "Admin card still mentions الإعدادات as under Admin control");
})();

// =====================================================================
// §F — Additions (bound in the implementation pass)
// =====================================================================
section("§F Additions — ADD-A delivery card, ADD-B decision warnings, ADD-C users CSV");

// F1 — ADD-A: the delivery-verification card (pure row builder + wiring).
(function () {
  const r = tryLoad("timFix18DeliveryRows18", baseGlobals());
  if (!r.ok) { check("F1.1 timFix18DeliveryRows18 loads", false, r.error); return; }
  const f = r.fn;
  const files = [
    { id: "f1", title: "ملزمة Pathology", subject: "Pathology", target_group: "All", created_at: "2026-12-10" },
    { id: "f2", title: "محاضرة 1", subject: "Pathology", target_group: "Practical Group 05 | Practical Group 09", created_at: "2026-12-10" },
    { id: "f3", title: "محاضرة نظري", subject: "Pathology", target_group: "Group A – البنات", created_at: "2026-12-10" },
    { id: "f4", title: "محاضرة بلا هدف", subject: "Pathology", target_group: "", created_at: "2026-12-10" },
    { id: "f5", title: "محاضرة غريبة", subject: "Pathology", target_group: "Something Else", created_at: "2026-12-10" }
  ];
  const counts = { f1: 12, f2: 3 };
  const rc = { prac: { 5: 24, 9: 23 }, theoA: 225, theoB: 225, all: 450 };
  const rows = f(files, counts, rc);
  check("F1.2 'All' (ملزمة) reaches the whole batch (450 students)", rows[0].students === 450 && rows[0].groups.join(" ").indexOf("كل الدفعة") !== -1);
  check("F1.3 multi-group lecture sums its groups (24+23=47)", rows[1].students === 47);
  check("F1.4 theo-A lecture counts the girls (225)", rows[2].students === 225);
  check("F1.5 empty target → students unknown (—), never 0 or all", rows[3].students === null);
  check("F1.6 unrecognized target → students unknown, label kept", rows[4].students === null && rows[4].groups[0] === "Something Else");
  check("F1.7 opens come from the counts map", rows[0].opens === 12 && rows[1].opens === 3 && rows[2].opens === 0);
  check("F1.8 opens null when no counts loaded yet", f(files, null, rc)[0].opens === null);
  try {
    check("F1.9 SA cards area includes the delivery card", extractFn(html, "timFix16SaCardsHtml16").indexOf("timFix18DeliveryHtml18") !== -1);
  } catch (e) { check("F1.9 SA cards area includes the delivery card", false, e.message); }
  try {
    check("F1.10 delivery loader uses the SA session code", extractFn(html, "timFix18DeliveryLoad18").indexOf("timGetSessionCode") !== -1);
  } catch (e) { check("F1.10 delivery loader uses the SA session code", false, e.message); }
})();

// F2 — ADD-B: decision warnings on the health card (pure helpers + wiring).
(function () {
  const r = tryLoadMany(["timFix18DecisionWarnings18", "timFix18DupRegIds18"], baseGlobals());
  if (!r.ok) { check("F2.1 ADD-B helpers load", false, r.error); return; }
  const dup = r.fns.timFix18DupRegIds18([
    { id: "27121194", name: "أحمد محمد" }, { id: "27121194", name: "علي حسن" },
    { id: "27120034", name: "محمد صادق" }, { id: "27120034", name: "محمد صادق" },
    { id: "27120007", name: "خالد" }
  ]);
  check("F2.2 duplicate detector flags only different names sharing one number", dup.length === 1 && dup[0].regId === "27121194" && dup[0].names.length === 2);
  const w = r.fns.timFix18DecisionWarnings18({
    dupRegIds: dup,
    untypedSubjects: ["Anatomy", "Physiology"],
    publicPortalKept: true, weakCodes: true
  });
  check("F2.3 four warnings render (dup + untyped + portal + codes)", w.length === 4);
  check("F2.4 duplicate warning names the number", w[0].text.indexOf("27121194") !== -1);
  check("F2.5 no input → no warnings (never invents a count)", r.fns.timFix18DecisionWarnings18({}).length === 0);
  try {
    check("F2.6 health card includes the «تحتاج قرارك» section", extractFn(html, "timFix16HealthHtml16").indexOf("تحتاج قرارك") !== -1);
  } catch (e) { check("F2.6 health card includes the «تحتاج قرارك» section", false, e.message); }
})();

// F3 — ADD-C: CSV export of the Google users list (pure builder + wiring).
(function () {
  const r = tryLoad("timFix18UsersCsv18", baseGlobals());
  if (!r.ok) { check("F3.1 timFix18UsersCsv18 loads", false, r.error); return; }
  const f = r.fn;
  const csv = f([
    { email: "a@example.com", name: "أحمد, محمد", role: "Student", linkedStudentId: "27120034", theoGroup: "B", pracGroup: 17, firstSeen: "2026-12-01", lastSeen: "2026-12-10" },
    { email: "b@example.com", name: "سارة \"s\"", role: "Representative", linkedStudentId: "", firstSeen: "", lastSeen: "" }
  ]);
  const lines = csv.split("\r\n");
  check("F3.2 header row is exact", lines[0] === '"email","name","role","reg_id","groups","first_seen","last_seen"');
  check("F3.3 comma inside a name is quoted, not split", lines[1].indexOf('"أحمد, محمد"') !== -1);
  check("F3.4 quotes inside a name are doubled", lines[2].indexOf('سارة ""s""') !== -1);
  check("F3.5 empty list → header only", f([]).split("\r\n").length === 1);
  check("F3.6 Users panel renders the CSV export button", html.indexOf("tim-gu-export-csv") !== -1);
})();

// F4 — SQL #26 (tim_fix18_admin_settings.sql) ships in the repo root.
(function () {
  const p = path.join(__dirname, "tim_fix18_admin_settings.sql");
  if (!fs.existsSync(p)) { check("F4.1 SQL #26 file exists in the repo root", false, "tim_fix18_admin_settings.sql not found"); return; }
  const sql = fs.readFileSync(p, "utf8");
  check("F4.2 SQL #26 updates the live Admin row to canAccessSettings=false", /canAccessSettings":false/.test(sql) && /role <> 'Super Admin'/.test(sql));
  check("F4.3 SQL #26 hardens the setter with the settings_system error", sql.indexOf("settings_system") !== -1);
  check("F4.4 SQL #26 ends with the verification query", /select role, perms ->> 'canAccessSettings' as can_access_settings/.test(sql));
  check("F4.5 SQL #26 does not touch any other table", !/drop\s+table|delete\s+from\s+public\.tim_/i.test(sql));
})();

// =====================================================================
// §G — Hypotheses (H-18-1 duplicate refusals, H-18-3 snapshot label)
// =====================================================================
section("§G Hypotheses — H-18-1 duplicate refusals, H-18-3 snapshot label");

// G1 — SA student-page save refuses a roster-duplicate reg_id.
// (Anchored on that save's unique linkWarn text — «الجديد» — so the
// manage-form save's identical refusal cannot be mistaken for it.)
(function () {
  const m = /تنبيه: رقم القيد الجديد غير موجود في سجلات الطلاب — تأكد من الرقم\.\)";[\s\S]{0,800}مكرر في سجل الطلاب/.exec(html);
  check("G1.1 SA student-page save refuses a duplicate reg_id (H-18-1)", !!m);
})();

// G2 — manage-form save refuses a roster-duplicate reg_id.
(function () {
  const m = /تنبيه: رقم القيد غير موجود في سجلات الطلاب — تأكد من الرقم\.\)";[\s\S]{0,800}مكرر في سجل الطلاب/.exec(html);
  check("G2.1 manage-form save refuses a duplicate reg_id (H-18-1)", !!m);
})();

// G3 — add-student form refuses a roster-duplicate reg_id.
(function () {
  const m = /getElementById\("tim-gu-add-student-form"\)[\s\S]{0,5000}مكرر في سجل الطلاب/.exec(html);
  check("G3.1 add-student form refuses a duplicate reg_id (H-18-1)", !!m);
})();

// G4 — H-18-3: the snapshot button no longer claims «شاملة» (it stores
// only state + students/activities/settings); the full download keeps it.
(function () {
  check("G4.1 snapshot button is now «نقطة استعادة», not «شاملة»", html.indexOf("إنشاء نقطة استعادة الآن") !== -1 && html.indexOf("إنشاء نسخة احتياطية شاملة الآن") === -1);
  check("G4.2 the full download keeps its honest «شاملة» label", html.indexOf("تنزيل النسخة الشاملة (v3 JSON)") !== -1);
})();

// =====================================================================
console.log("\nrep-fix18: " + pass + " passed, " + fail + " failed, " + skipped + " skipped");
if (failures.length) console.log("failures: " + failures.join(" | "));
process.exit(fail ? 1 : 0);
