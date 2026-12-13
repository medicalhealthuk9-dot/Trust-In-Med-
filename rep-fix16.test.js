// =====================================================================
// TRUST IN MED — Phase 2 Fix 16 (role templates + features for EVERY
// role) harness. Self-contained, no dependencies:
// `node rep-fix16.test.js` — exits 0 when every check passes.
//
// Owner report (2026-12-10 22:14 +03, verbatim):
// «أريدك أن تضيفي بعض الميزات التي ترينها مناسبة لكل من المندوب
// والطلاب… تأكدي أن الميزة تكون فعالة لجميع الذين سوف يدخلون
// بجوجل… والتحكم يكون ساري وليس على الحساب فقط الذي دخلنا به —
// حينما أضيف مندوب جديد يكون له نفس صلاحيات المندوب الحالي،
// وحينما أضيف آدمن جديد يكون له نفس صلاحيات الآدمن… وحينما أضيف
// دكتور جديد يكون كذلك… وأضيفي ميزات فعالة لكل من الطالب والدكتور
// والمندوب والآدمن والسوبر أدمن — ميزات خيالية»
//
// AUDIT (proven by code trace on head 400ac69 / build aa3772143478):
//   * Permissions ALREADY resolve from the cloud row's ROLE
//     (ui.role → getRolePerms → createDefaultRolePermissions).
//     NO hard-coded email gate exists in index.html.
//   * THE GAP: the matrix lives ONLY in per-device localStorage
//     (extState.rolePermissions); the Accounts page itself says so.
//     A NEW Rep on her own phone gets the DEFAULTS, not the SA's
//     edited matrix. Fix 16: the pure resolver (canonical template
//     first, cloud matrix overlaid, local only when well-formed,
//     unknown role → NOTHING) + the «قوالب الصلاحيات» page + the
//     handed-back cloud SQL (tim_fix16_role_templates.sql).
//   * ALREADY PRESENT (not rebuilt): doctor «تحضير سريع»
//     (timatt-all-present «✓✓ الكل حاضر»); Fix 9 what's-new inbox
//     alerts on new in-scope lectures; Fix 6 Admin audit viewer.
//     Fix 16 extends each (instant-arrivals diff, role filter +
//     cloud+local merge) instead of duplicating it.
//   * BUILT: student «خطتي اليوم», private notes (cloud when the
//     SQL runs, device-only labelled honestly until then),
//     «كم محاضرة أستطيع أن أغيبها؟», instant new-lecture alert;
//     doctor open counts (aggregate only, no names) + questions
//     per lecture (existing tim_publish_quiz, lecture_title);
//     Rep dashboard + schedule preview; Admin activity filters +
//     one-tap student transfer (existing student-list sync);
//     SA templates matrix + system health + access-code rotation
//     (existing tim_set_codes — no new SQL needed for rotation).
//   * SESSION CODE IS NOT TOUCHED anywhere in Fix 16 (static check
//     §13). The M0 session drop proved to be the old cached build.
// NOTE: no live Supabase here — every cloud answer is a fixture.
// The owner still confirms on a real phone (see the Fix 16 report).
// =====================================================================
"use strict";
const fs = require("fs");
const path = require("path");
const vm = require("node:vm");
const { execSync } = require("child_process");

const ROOT = __dirname;
const html = (fs.readFileSync(path.join(ROOT, "index.html"), "utf8") + (fs.existsSync(path.join(ROOT,"tim-app.js"))?fs.readFileSync(path.join(ROOT,"tim-app.js"),"utf8"):""));

let pass = 0, fail = 0;
const failures = [];
function check(name, cond, extra) {
  if (cond) { pass++; console.log("  PASS " + name); }
  else { fail++; failures.push(name); console.log("  FAIL " + name + (extra ? " — " + extra : "")); }
}
function section(title) { console.log("\n" + title); }

// ---- extraction helpers (same as rep-fix15.test.js) -------------------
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
  // Fix 16 pure helpers read the TIM_FIX16_*16 constants declared
  // in the page — bring them along verbatim (loadConsts), so the
  // extracted functions run exactly as they do in the app.
  const code = loadConsts() + "\n" + names.map(n => extractFn(html, n)).join("\n") +
    "\nthis.__out = {" + names.join(", ") + "};";;
  const sandbox = Object.assign({ console: console }, globals || {});
  vm.createContext(sandbox);
  vm.runInContext(code, sandbox);
  return sandbox.__out;
}
// Extract the Fix 16 `var TIM_FIX16_...16 = ...;` constants verbatim
// from the page, so render tests use the REAL constants, not copies.
function loadConsts() {
  const lines = [];
  const re = /var (TIM_FIX16_[A-Za-z0-9_]+16) = ((?:\{[\s\S]*?\}|"[^"]*"|'[^']*'|\[[^\]]*\]));/g;
  let m;
  while ((m = re.exec(html)) !== null) lines.push("var " + m[1] + " = " + m[2] + ";");
  return lines.join("\n");
}
function loadFnsWithConsts(names, globals) {
  const code = loadConsts() + "\n" + names.map(n => extractFn(html, n)).join("\n") +
    "\nthis.__out = {" + names.join(", ") + "};";
  const sandbox = Object.assign({ console: console }, globals || {});
  vm.createContext(sandbox);
  vm.runInContext(code, sandbox);
  return sandbox.__out;
}
function esc(s) { return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"); }
function fakeStorage() {
  const store = {};
  return {
    store: store,
    getItem: k => (k in store ? store[k] : null),
    setItem: (k, v) => { store[k] = String(v); },
    removeItem: k => { delete store[k]; }
  };
}
const ROLES = ["Super Admin", "Admin", "Doctor", "Representative", "Student"];
const KEYS = ["canAdd", "canEdit", "canDelete", "canApprove", "canUploadFiles", "canViewLibrary", "canDownloadFiles", "canExportReports", "canAccessSettings"];
const TEMPLATES = {
  "Super Admin":    { canAdd: true,  canEdit: true,  canDelete: true,  canApprove: true,  canUploadFiles: true,  canViewLibrary: true, canDownloadFiles: true,  canExportReports: true,  canAccessSettings: true  },
  "Admin":          { canAdd: true,  canEdit: true,  canDelete: true,  canApprove: true,  canUploadFiles: true,  canViewLibrary: true, canDownloadFiles: true,  canExportReports: true,  canAccessSettings: false },
  "Doctor":         { canAdd: true,  canEdit: true,  canDelete: false, canApprove: false, canUploadFiles: true,  canViewLibrary: true, canDownloadFiles: true,  canExportReports: true,  canAccessSettings: false },
  "Representative": { canAdd: true,  canEdit: true,  canDelete: true,  canApprove: false, canUploadFiles: true,  canViewLibrary: true, canDownloadFiles: true,  canExportReports: true,  canAccessSettings: false },
  // Bundle 60: Student canExportReports tightened true -> false in
  // the client template, aligned server-side by
  // tim_fix60_template_enforcement.sql (student_export_must_false).
  "Student":        { canAdd: false, canEdit: false, canDelete: false, canApprove: false, canUploadFiles: false, canViewLibrary: true, canDownloadFiles: true,  canExportReports: false, canAccessSettings: false }
};
function emptyPerms() { const o = {}; KEYS.forEach(k => { o[k] = false; }); return o; }

(async function () {

// ================= 1. ROLE TEMPLATES — the resolver ==================
section("1. Role templates — resolver (Part A core)");
{
  const fns = loadFns(["createDefaultRolePermissions", "timFix16CanonicalPerms16", "timFix16EmptyPerms16", "timFix16MatrixWellFormed16", "timFix16ResolvePerms16", "timFix16PermsEqual16"], {});
  // Canonical template == the real defaults (both paths).
  check("A: canonical perms equal createDefaultRolePermissions", JSON.stringify(fns.timFix16CanonicalPerms16()) === JSON.stringify(fns.createDefaultRolePermissions()));
  const noStub = loadFns(["timFix16CanonicalPerms16"], {});
  check("A: canonical perms fall back to the literal without the function", JSON.stringify(noStub.timFix16CanonicalPerms16()) === JSON.stringify(TEMPLATES));
  check("A: empty perms are all false (9 keys)", JSON.stringify(fns.timFix16EmptyPerms16()) === JSON.stringify(emptyPerms()));
  // New holder == existing holder, for EVERY role, with no stored
  // matrix at all (the owner asked for exactly this).
  ROLES.forEach(r => {
    const fresh = fns.timFix16ResolvePerms16(r, null, null);
    const existing = fns.timFix16ResolvePerms16(r, null, null);
    check("A: new " + r + " resolves exactly like the existing " + r, fns.timFix16PermsEqual16(fresh, existing) && JSON.stringify(fresh) === JSON.stringify(TEMPLATES[r]));
  });
  // Negative controls: an account with NO role gets NOTHING.
  ["", null, undefined, "Guest", "guest", "super admin", "STUDENT"].forEach(bad => {
    check("A: role " + JSON.stringify(bad) + " gets NO permissions (fail closed)", JSON.stringify(fns.timFix16ResolvePerms16(bad, null, null)) === JSON.stringify(emptyPerms()));
  });
  // Well-formed matrix gate.
  check("A: complete 5-role matrix is well-formed", fns.timFix16MatrixWellFormed16(TEMPLATES) === true);
  const partial = JSON.parse(JSON.stringify(TEMPLATES)); delete partial.Doctor.canDelete;
  check("A: partial matrix (missing one key) is NOT well-formed", fns.timFix16MatrixWellFormed16(partial) === false);
  const partial2 = JSON.parse(JSON.stringify(TEMPLATES)); delete partial2.Admin;
  check("A: partial matrix (missing one role) is NOT well-formed", fns.timFix16MatrixWellFormed16(partial2) === false);
  const wrongType = JSON.parse(JSON.stringify(TEMPLATES)); wrongType.Student.canAdd = "yes";
  check("A: matrix with a non-boolean value is NOT well-formed", fns.timFix16MatrixWellFormed16(wrongType) === false);
  check("A: null / array / string are NOT well-formed", fns.timFix16MatrixWellFormed16(null) === false && fns.timFix16MatrixWellFormed16([]) === false && fns.timFix16MatrixWellFormed16("x") === false);
  // A partial stored matrix is IGNORED — the template stands.
  check("A: partial stored matrix is ignored (template wins)", JSON.stringify(fns.timFix16ResolvePerms16("Doctor", partial, null)) === JSON.stringify(TEMPLATES.Doctor));
  // Cloud overlay: SA edits the cloud matrix → every device follows.
  const cloud = JSON.parse(JSON.stringify(TEMPLATES)); cloud.Representative.canApprove = true; cloud.Student.canUploadFiles = true;
  check("A: well-formed cloud matrix overlays the template", fns.timFix16ResolvePerms16("Representative", null, cloud).canApprove === true && fns.timFix16ResolvePerms16("Student", null, cloud).canUploadFiles === true);
  check("A: cloud overlay does not leak into other roles", fns.timFix16ResolvePerms16("Doctor", null, cloud).canApprove === false);
  // FIX 23 cell 68: cloud WINS over a stale local matrix; local is
  // only the offline cache when no cloud matrix has loaded.
  const stored = JSON.parse(JSON.stringify(TEMPLATES)); stored.Admin.canApprove = false;
  check("A: cloud matrix wins over stale stored matrix (cell 68)", fns.timFix16ResolvePerms16("Admin", stored, cloud).canApprove === true);
  check("A: stored matrix is offline cache when cloud absent", fns.timFix16ResolvePerms16("Admin", stored, null).canApprove === false);
  check("A: permsEqual detects a one-key difference", fns.timFix16PermsEqual16(TEMPLATES.Admin, stored.Admin) === false && fns.timFix16PermsEqual16(TEMPLATES.Admin, TEMPLATES.Admin) === true);
}

// ================= 2. ABSENCE ALLOWANCE ==============================
section("2. Absence allowance — «كم محاضرة أستطيع أن أغيبها؟»");
{
  const fns = loadFns(["timFix16AbsenceAllowance16", "timFix16AbsenceRows16"], {});
  const A = fns.timFix16AbsenceAllowance16;
  check("B: 12/12 attended → 4 more misses allowed", A(12, 12) === 4);
  check("B: 9/12 attended (75% exactly) → 0 allowed", A(9, 12) === 0);
  check("B: 8/12 attended (below 75%) → 0 allowed", A(8, 12) === 0);
  check("B: 15/20 attended → 0 allowed", A(15, 20) === 0);
  check("B: 18/20 attended → 4 allowed", A(18, 20) === 4);
  check("B: 0 attended → 0 allowed (nothing banked)", A(0, 5) === 0);
  check("B: no held lectures yet → 0 allowed", A(0, 0) === 0);
  check("B: 30/30 attended → 10 allowed", A(30, 30) === 10);
  check("B: allowance never goes negative", A(3, 100) === 0);
  const entries = [
    { subject: "Pathology", status: "P" }, { subject: "Pathology", status: "P" }, { subject: "Pathology", status: "A" },
    { subject: "Microbiology", status: "P" }, { subject: "Microbiology", status: "P" }, { subject: "Microbiology", status: "P" }, { subject: "Microbiology", status: "P" }
  ];
  const rows = fns.timFix16AbsenceRows16(entries, { Pathology: 3, Microbiology: 4, Anatomy: 2 });
  const path = rows.find(r => r.subject === "Pathology");
  const micro = rows.find(r => r.subject === "Microbiology");
  const anat = rows.find(r => r.subject === "Anatomy");
  check("B: per-subject rows: Pathology 2/3, 67%, 0 allowed", path.attended === 2 && path.held === 3 && path.pct === 67 && path.allowed === 0);
  check("B: per-subject rows: Microbiology 4/4, 100%, 1 allowed", micro.attended === 4 && micro.held === 4 && micro.pct === 100 && micro.allowed === 1);
  check("B: subject with held sheets but no marks yet → 0/2, 0%", anat.attended === 0 && anat.held === 2 && anat.pct === 0 && anat.allowed === 0);
  check("B: empty attendance → no rows", fns.timFix16AbsenceRows16([], {}).length === 0);
}

// ================= 3. TODAY PLAN =====================================
section("3. Today plan — «خطتي اليوم»");
{
  const fns = loadFns(["timFix16TodayPlan16"], {});
  const now = Date.parse("2026-12-10T08:00:00+03:00");
  const today = [{ subject: "Pathology", title: "L1", startTime: "08:00 AM", doctor: "د. أ" }];
  const tomorrow = [{ subject: "Micro" }, { subject: "Anatomy" }];
  const plan = fns.timFix16TodayPlan16(today, tomorrow, { title: "اختبار الباثولوجي", subject: "Pathology", date: "2026-12-20" }, now);
  check("C: plan keeps today's lectures", plan.todayCount === 1 && plan.today[0].subject === "Pathology");
  check("C: plan counts tomorrow's lectures", plan.tomorrowCount === 2);
  check("C: plan carries the next exam with days left", plan.nextExam && plan.nextExam.daysLeft === 10 && plan.nextExam.title === "اختبار الباثولوجي");
  const empty = fns.timFix16TodayPlan16([], [], null, now);
  check("C: empty day → no lectures, no exam", empty.todayCount === 0 && empty.tomorrowCount === 0 && empty.nextExam === null);
  check("C: missing inputs never crash", fns.timFix16TodayPlan16(null, null, null, now).todayCount === 0);
}

// ================= 4. PRIVATE NOTES ==================================
section("4. Private notes — keys, validation, local store");
{
  const store = fakeStorage();
  const fns = loadFns(["timFix16NoteKey16", "timFix16NoteValid16", "timFix16NoteGetLocal16", "timFix16NoteSetLocal16"], { localStorage: store });
  check("D: note key namespaces by reg_id + file_id", fns.timFix16NoteKey16("27120034", "f1") === "tim-note16:27120034:f1");
  check("D: different students never share a key", fns.timFix16NoteKey16("27120034", "f1") !== fns.timFix16NoteKey16("27120035", "f1"));
  check("D: empty note is invalid (empty)", fns.timFix16NoteValid16("   ").ok === false && fns.timFix16NoteValid16("   ").error === "empty");
  check("D: 2000-char note is valid, 2001 is too_long", fns.timFix16NoteValid16("x".repeat(2000)).ok === true && fns.timFix16NoteValid16("x".repeat(2001)).error === "too_long");
  check("D: save + read round-trips locally", fns.timFix16NoteSetLocal16("27120034", "f1", "راجع الشريحة 3") === true && fns.timFix16NoteGetLocal16("27120034", "f1") === "راجع الشريحة 3");
  check("D: saving an empty note deletes it", fns.timFix16NoteSetLocal16("27120034", "f1", "  ") === true && fns.timFix16NoteGetLocal16("27120034", "f1") === "");
  check("D: notes are per-file, not shared across files", fns.timFix16NoteSetLocal16("27120034", "f2", "ملاحظة 2") === true && fns.timFix16NoteGetLocal16("27120034", "f1") === "" && fns.timFix16NoteGetLocal16("27120034", "f2") === "ملاحظة 2");
}

// ================= 5. INSTANT INBOX ALERT =============================
section("5. Instant new-lecture alert — seen-ids diff");
{
  const store = fakeStorage();
  const fns = loadFns(["timFix16SeenFileIdsLoad16", "timFix16SeenFileIdsSave16", "timFix16NewInboxItems16"], { localStorage: store });
  // FIX 17 (GAP-13): a first visit on a new device must NOT shout
  // about every file — only files published within the 48h reader
  // window count as "new" (files with no timestamp count only after
  // the first visit). The old check asserted the buggy behaviour.
  const nowMs = Date.parse("2026-12-10T12:00:00");
  const files = [{ id: "f1", title: "L1", created_at: "2026-12-10T11:00:00" }, { id: "f2", title: "L2", created_at: "2026-11-01T11:00:00" }];
  check("D: first visit → only the file published within 48h is new", fns.timFix16NewInboxItems16(files, fns.timFix16SeenFileIdsLoad16(), nowMs).map(x => x.id).join(",") === "f1");
  fns.timFix16SeenFileIdsSave16({ f1: true, f2: true });
  check("D: second visit → nothing new", fns.timFix16NewInboxItems16(files, fns.timFix16SeenFileIdsLoad16()).length === 0);
  check("D: a newly published file is the only new item", fns.timFix16NewInboxItems16(files.concat([{ id: "f3", title: "L3" }]), fns.timFix16SeenFileIdsLoad16()).map(x => x.id).join(",") === "f3");
  check("D: missing inputs never crash", fns.timFix16NewInboxItems16(null, null).length === 0);
}

// ================= 6. OPEN COUNTS + QUIZ SCOPE ========================
section("6. Doctor — open counts + per-lecture quiz scope");
{
  const fns = loadFns(["timFix16OpenCounts16", "timFix16ShouldRecordOpen16", "timFix16QuizScopeForLecture16"], {});
  check("E: open events aggregate per file", JSON.stringify(fns.timFix16OpenCounts16([{ file_id: "a" }, { file_id: "a" }, { file_id: "b" }])) === JSON.stringify({ a: 2, b: 1 }));
  check("E: open counts ignore rows without a file id", JSON.stringify(fns.timFix16OpenCounts16([{ file_id: "" }, { }, { fileId: "c" }])) === JSON.stringify({ c: 1 }));
  check("E: empty events → empty counts", JSON.stringify(fns.timFix16OpenCounts16([])) === "{}");
  const last = { f1: 1000000 };
  check("E: dedupe gate allows the first open", fns.timFix16ShouldRecordOpen16("f1", 0, {}) === true);
  check("E: dedupe gate blocks a re-open within 5 min", fns.timFix16ShouldRecordOpen16("f1", 1000000 + 60000, last) === false);
  check("E: dedupe gate allows a re-open after 5 min", fns.timFix16ShouldRecordOpen16("f1", 1000000 + 300001, last) === true);
  check("E: dedupe gate never blocks a different file", fns.timFix16ShouldRecordOpen16("f2", 1000000 + 60000, last) === true);
  const sc1 = fns.timFix16QuizScopeForLecture16({ target_group: "All" });
  check("E: 'All' lecture → quiz scope all", sc1.scope_kind === "all" && sc1.scope_value === "" && sc1.multi === false);
  const sc2 = fns.timFix16QuizScopeForLecture16({ target_group: "Practical Group 17" });
  check("E: prac-17 lecture → quiz scope prac|17", sc2.scope_kind === "prac" && sc2.scope_value === "17" && sc2.multi === false);
  const sc3 = fns.timFix16QuizScopeForLecture16({ target_group: "Practical Group 05 | Practical Group 17" });
  check("E: multi-group lecture → ALL its groups (Fix 21, was first only)", sc3.scope_kind === "prac" && sc3.scope_value === "5,17" && sc3.multi === true);
  const sc4 = fns.timFix16QuizScopeForLecture16({ target_group: "Group A – البنات" });
  check("E: theo-A lecture → quiz scope theo|A", sc4.scope_kind === "theo" && sc4.scope_value === "A");
  const sc5 = fns.timFix16QuizScopeForLecture16({ target_group: "Group B – العيال" });
  check("E: theo-B lecture → quiz scope theo|B", sc5.scope_kind === "theo" && sc5.scope_value === "B");
}

// ================= 7. REP STATS + SCHEDULE PREVIEW ====================
section("7. Rep dashboard stats + schedule preview");
{
  const fns = loadFns(["timFix16RepStats16", "timFix16SchedulePreview16"], {});
  const items = [
    { id: "1", uploaded_by_role: "Representative", uploaded_by_email: "rep@x.com", target_group: "All" },
    { id: "2", uploaded_by_role: "Representative", uploaded_by_email: "rep@x.com", target_group: "Practical Group 17" },
    { id: "3", uploaded_by_role: "Doctor", uploaded_by_email: "doc@x.com", target_group: "Practical Group 17" },
    { id: "4", uploaded_by_role: "Representative", uploaded_by_email: "other@x.com", target_group: "Group A – البنات" }
  ];
  const students = [
    { pracGroup: "17", theoGroup: "Group B – العيال" }, { pracGroup: "17", theoGroup: "Group B – العيال" },
    { pracGroup: "5", theoGroup: "Group B – العيال" }, { pracGroup: "3", theoGroup: "Group A – البنات" }
  ];
  const audit = [
    { role: "Representative", action: "UPLOAD", details: "رفع محاضرة", at: "2026-12-10T10:00:00" },
    { role: "Admin", action: "DELETE", details: "حذف", at: "2026-12-10T11:00:00" }
  ];
  const st = fns.timFix16RepStats16(items, students, audit, "rep@x.com");
  check("F: Rep stats count MY uploads only (doctor's excluded)", st.myUploads === 2);
  check("F: Rep stats group my uploads by target label", st.byGroup["All"] === 1 && st.byGroup["Practical Group 17"] === 1 && !st.byGroup["Group A – البنات"]);
  check("F: Rep stats count students per practical group", st.studentsPerGroup["Practical 17"] === 2 && st.studentsPerGroup["Practical 5"] === 1);
  check("F: Rep stats recent activity is Rep-only", st.recent.length === 1 && st.recent[0].action === "UPLOAD");
  // FIX 17 (GAP-21): without an email, NO Rep upload counts as
  // "mine" — the old check asserted the bug (all Reps' uploads
  // counted for an email-less Rep).
  const stNoEmail = fns.timFix16RepStats16(items, students, audit, "");
  check("F: without an email, no Rep upload counts as mine", stNoEmail.myUploads === 0);
  const draft = [
    { subject: "Pathology", day: "Saturday", startTime: "08:00 AM", endTime: "09:30 AM", doctor: "د. أ", targetGroup: "Group B – العيال" },
    { subject: "Microbiology", day: "Saturday", startTime: "10:00 AM", endTime: "11:30 AM", doctor: "د. ب", targetGroup: "Practical Group 17" },
    { subject: "Anatomy", day: "Sunday", startTime: "08:00 AM", endTime: "09:30 AM", doctor: "د. ج", targetGroup: "Practical Group 17" }
  ];
  const prev = fns.timFix16SchedulePreview16(draft);
  check("F: schedule preview groups the draft per target label", prev.length === 2);
  const p17 = prev.find(g => g.label === "Practical Group 17");
  check("F: preview shows exactly what prac-17 will see (2 lectures)", p17 && p17.items.length === 2 && p17.items[0].subject === "Microbiology");
  check("F: empty draft → empty preview", fns.timFix16SchedulePreview16([]).length === 0);
}

// ================= 8. AUDIT MERGE + FILTER ============================
section("8. Admin activity — merge + filter");
{
  const fns = loadFns(["timFix16AuditMerge16", "timFix16AuditFilter16"], {});
  const cloud = [
    { created_at: "2026-12-10T10:00:00", actor_name: "المندوب", actor_role: "Representative", action: "UPLOAD", details: "رفع محاضرة" },
    { created_at: "2026-12-10T09:00:00", actor_name: "الآدمن", actor_role: "Admin", action: "DELETE", details: "حذف ملف" }
  ];
  const local = [
    { at: "2026-12-10T10:00:00", actor: "المندوب", role: "Representative", action: "UPLOAD", details: "رفع محاضرة" },
    { at: "2026-12-10T08:00:00", actor: "أنا", role: "Super Admin", action: "APPROVE", details: "اعتماد جدول" }
  ];
  const merged = fns.timFix16AuditMerge16(cloud, local);
  check("G: merge dedupes the same event seen in cloud + local", merged.length === 3);
  check("G: merge sorts newest first", merged[0].at === "2026-12-10T10:00:00" && merged[2].at === "2026-12-10T08:00:00");
  check("G: merge keeps the source (cloud vs device)", merged.find(r => r.action === "DELETE").src === "سحابة" && merged.find(r => r.action === "APPROVE").src === "هذا الجهاز");
  check("G: merge reads the real cloud field names (actor_name/actor_role)", merged.find(r => r.action === "DELETE").actor === "الآدمن" && merged.find(r => r.action === "DELETE").role === "Admin");
  check("G: text filter matches action/actor/details", fns.timFix16AuditFilter16(merged, "حذف", "").length === 1 && fns.timFix16AuditFilter16(merged, "المندوب", "").length === 1);
  check("G: role filter keeps only that role", fns.timFix16AuditFilter16(merged, "", "Admin").length === 1 && fns.timFix16AuditFilter16(merged, "", "Representative").length === 1);
  check("G: text + role filters combine", fns.timFix16AuditFilter16(merged, "رفع", "Representative").length === 1 && fns.timFix16AuditFilter16(merged, "رفع", "Admin").length === 0);
  check("G: empty filters return everything", fns.timFix16AuditFilter16(merged, "", "").length === 3);
}

// ================= 9. STUDENT TRANSFER ================================
section("9. Student transfer — one-tap practical-group move");
{
  const fns = loadFns(["timFix16TransferGroup16"], {});
  const stu = { id: "s1", name: "طالب", studentCode: "27120034", pracGroup: "17", theoGroup: "Group B – العيال" };
  const ok = fns.timFix16TransferGroup16(stu, 5);
  check("H: transfer 17 → 5 succeeds with the updated row", ok.ok === true && ok.row.pracGroup === "5" && ok.to === "5" && ok.from === "17");
  check("H: transfer derives theo B for prac 10–19", fns.timFix16TransferGroup16(stu, 12).row.theoGroup === "Group B – العيال");
  check("H: transfer derives theo A for prac 1–9", fns.timFix16TransferGroup16(stu, 3).row.theoGroup === "Group A – البنات");
  check("H: transfer to the same group is refused", fns.timFix16TransferGroup16(stu, 17).ok === false && fns.timFix16TransferGroup16(stu, 17).error === "same_group");
  check("H: transfer to group 0 / 20 is refused", fns.timFix16TransferGroup16(stu, 0).ok === false && fns.timFix16TransferGroup16(stu, 20).ok === false);
  check("H: transfer without a student is refused", fns.timFix16TransferGroup16(null, 5).ok === false);
  check("H: the original row is not mutated", stu.pracGroup === "17" && stu.theoGroup === "Group B – العيال");
}

// ================= 10. HEALTH + ROTATION ==============================
section("10. Super Admin — health summary + rotation validation");
{
  const fns = loadFns(["timFix16HealthSummary16", "timFix16RotationValid16"], {});
  const rows = fns.timFix16HealthSummary16({ students: 450, studentsSrc: "سحابة", doctors: 3, doctorsSrc: "سحابة", files: 2, filesSrc: "سحابة (آخر جلب)", lastSync: "22:15", online: true });
  check("I: health summary lists 5 rows with real counts", rows.length === 5 && rows[0].value === "450" && rows[1].value === "3" && rows[2].value === "2");
  check("I: health summary reports online state", rows[4].value === "متصل");
  check("I: health summary never invents counts", fns.timFix16HealthSummary16({ online: false })[0].value === "—");
  const V = fns.timFix16RotationValid16;
  check("J: rotation without the current super code is refused", V({ currentSuper: "", student: "newcode123" }).ok === false);
  check("J: rotation with no new code is refused", V({ currentSuper: "oldcode1" }).ok === false);
  check("J: a new code under 8 chars is refused", V({ currentSuper: "oldcode1", student: "short", student2: "short" }).ok === false);
  check("J: a mismatched confirmation is refused", V({ currentSuper: "oldcode1", student: "newcode123", student2: "othercode1" }).ok === false);
  const good = V({ currentSuper: "oldcode1", student: "newcode123", student2: "newcode123" });
  check("J: a valid single rotation passes and sends only that role", good.ok === true && good.toSend.p_student === "newcode123" && good.toSend.p_doctor === "" && good.toSend.p_admin === "" && good.toSend.p_new_super === "");
  const all = V({ currentSuper: "oldcode1", student: "aaaaaaa1", student2: "aaaaaaa1", doctor: "bbbbbbb2", doctor2: "bbbbbbb2", admin: "ccccccc3", admin2: "ccccccc3", superNew: "ddddddd4", superNew2: "ddddddd4" });
  check("J: rotating all four at once passes", all.ok === true && all.toSend.p_new_super === "ddddddd4");
  check("J: validation errors name FIELDS only — no code value ever leaks", (function () {
    const bad = V({ currentSuper: "SECRET-OLD-CODE", student: "short", student2: "short" });
    return JSON.stringify(bad).indexOf("SECRET-OLD-CODE") === -1 && JSON.stringify(bad).indexOf("short") === -1 && bad.errors.indexOf("student") !== -1;
  })());
}

// ================= 11. RENDER CHECKS (stubbed globals) ===============
section("11. Render — sections render for the right role only");
{
  // Student plan: today's lectures + tomorrow count + exam countdown.
  const planFns = loadFnsWithConsts(["timFix16TodayPlan16", "timFix16StudentPlanHtml16"], {
    ui: { role: "Student" },
    extState: { studentProfile: { studentId: "27120034", pracGroup: "17" } },
    collectStudentLectures: (prof, tab) => tab === "today" ? [{ subject: "Pathology", title: "L1", startTime: "08:00 AM", endTime: "09:30 AM", doctor: "د. أ" }] : [{ subject: "Micro" }, { subject: "Anatomy" }],
    timFix9ExamDatesCacheLoad: () => [{ title: "اختبار الباثولوجي", subject: "Pathology", date: "2026-12-20" }],
    timFix9NextExam: (dates) => dates[0] || null,
    escapeHtml: esc
  });
  const planHtml = planFns.timFix16StudentPlanHtml16();
  check("K: «خطتي اليوم» shows today's lecture + tomorrow count + exam", planHtml.indexOf("خطتي اليوم") !== -1 && planHtml.indexOf("Pathology") !== -1 && planHtml.indexOf("غداً: 2 محاضرة") !== -1 && planHtml.indexOf("اختبار الباثولوجي") !== -1);
  const planNonStudent = loadFnsWithConsts(["timFix16StudentPlanHtml16"], {
    ui: { role: "Doctor" }, extState: { studentProfile: { studentId: "27120034" } }, escapeHtml: esc
  });
  check("K: «خطتي اليوم» renders NOTHING for a Doctor", planNonStudent.timFix16StudentPlanHtml16() === "");
  // Absence allowance section from timMyAttState data.
  const absFns = loadFnsWithConsts(["timFix16AbsenceRows16", "timFix16AbsenceAllowance16", "timFix16AbsenceHtml16"], {
    ui: { role: "Student" },
    extState: { studentProfile: { studentId: "27120034" } },
    timMyAttState: { regId: "27120034", data: { entries: [
      { subject: "Pathology", status: "P" }, { subject: "Pathology", status: "P" }, { subject: "Pathology", status: "A" },
      { subject: "Microbiology", status: "P" }, { subject: "Microbiology", status: "P" }, { subject: "Microbiology", status: "P" }, { subject: "Microbiology", status: "P" }
    ], held: { Pathology: 3, Microbiology: 4 } } },
    escapeHtml: esc
  });
  const absHtml = absFns.timFix16AbsenceHtml16();
  check("K: absence section shows per-subject allowance (Pathology 0, Micro 1)", absHtml.indexOf("كم محاضرة أستطيع أن أغيبها؟") !== -1 && absHtml.indexOf("Microbiology") !== -1 && absHtml.indexOf("تستطيع أن تغيب 1 محاضرة بعد") !== -1);
  const absNoData = loadFnsWithConsts(["timFix16AbsenceHtml16"], {
    ui: { role: "Student" }, extState: { studentProfile: { studentId: "27120034" } }, timMyAttState: { data: null }, escapeHtml: esc
  });
  check("K: absence section is honest when attendance has not loaded", absNoData.timFix16AbsenceHtml16().indexOf("جارٍ جلب ملخص حضورك") !== -1);
  // Rep dashboard.
  const repFns = loadFnsWithConsts(["timFix16RepStats16", "timFix16RepDashboardHtml16"], {
    ui: { role: "Representative" },
    timLfItems: () => [
      { id: "1", uploaded_by_role: "Representative", uploaded_by_email: "rep@x.com", target_group: "All" },
      { id: "2", uploaded_by_role: "Representative", uploaded_by_email: "rep@x.com", target_group: "Practical Group 17" }
    ],
    extState: { students: [{ pracGroup: "17" }, { pracGroup: "5" }], auditLog: [{ role: "Representative", action: "UPLOAD", details: "رفع محاضرة", at: "2026-12-10T10:00:00" }] },
    timSessionActorEmail: () => "rep@x.com",
    escapeHtml: esc
  });
  const repHtml = repFns.timFix16RepDashboardHtml16();
  check("K: «لوحة المندوب» shows my uploads + students + activity", repHtml.indexOf("لوحة المندوب") !== -1 && repHtml.indexOf("محاضرات نشرتها") !== -1 && repHtml.indexOf("UPLOAD") !== -1);
  const repNonRep = loadFnsWithConsts(["timFix16RepDashboardHtml16"], {
    ui: { role: "Student" }, timLfItems: () => [], extState: { students: [], auditLog: [] }, timSessionActorEmail: () => "", escapeHtml: esc
  });
  check("K: Rep dashboard renders NOTHING for a Student", repNonRep.timFix16RepDashboardHtml16() === "");
  // Doctor cards with open counts.
  const docFns = loadFnsWithConsts(["timFix16QuizScopeForLecture16", "timFix16DoctorCardsHtml16"], {
    ui: { role: "Doctor" },
    timBoundDoctor: () => ({ name: "د. محمد الجحفلي" }),
    timLfItems: () => [
      { id: "f1", title: "Path L1", subject: "Pathology", target_group: "Practical Group 17", doctor_name: "د. محمد الجحفلي", uploaded_by_email: "doc@x.com" }
    ],
    timSessionActorEmail: () => "doc@x.com",
    window: { __timFix16OpenCounts: { f1: 7 }, __timFix16OpensOk: true },
    escapeHtml: esc
  });
  const docHtml = docFns.timFix16DoctorCardsHtml16();
  check("K: doctor card shows «فُتحت 7 مرة» and the per-lecture questions button", docHtml.indexOf("من فتح محاضرتي؟") !== -1 && docHtml.indexOf("فُتحت 7 مرة") !== -1 && docHtml.indexOf("أسئلة لهذه المحاضرة") !== -1 && docHtml.indexOf("data-fix16-quiz-lecture") !== -1);
  check("K: doctor card never prints a student name (counts only)", docHtml.indexOf("27120034") === -1 && docHtml.indexOf("محمد صادق") === -1);
  // Templates page (SA only).
  const tplFns = loadFnsWithConsts(["timFix16CanonicalPerms16", "timFix16EmptyPerms16", "timFix16MatrixWellFormed16", "timFix16ResolvePerms16", "timFix16TemplatesHtml16"], {
    ui: { role: "Super Admin" },
    extState: { rolePermissions: null },
    window: { __timFix16CloudMatrix: null, __timFix16CloudMatrixOk: false, __timFix16PreviewRole: "Representative" },
    createDefaultRolePermissions: () => TEMPLATES,
    escapeHtml: esc
  });
  const tplHtml = tplFns.timFix16TemplatesHtml16();
  check("K: «قوالب الصلاحيات» renders the 5-role matrix + new-holder preview", tplHtml.indexOf("قوالب الصلاحيات") !== -1 && tplHtml.indexOf("Representative") !== -1 && tplHtml.indexOf("معاينة حساب جديد") !== -1);
  check("K: templates page is honest that the cloud is not live yet", tplHtml.indexOf("tim_fix16_role_templates.sql") !== -1);
  const tplNonSa = loadFnsWithConsts(["timFix16TemplatesHtml16"], {
    ui: { role: "Admin" }, extState: { rolePermissions: null }, window: {}, escapeHtml: esc
  });
  check("K: templates page renders NOTHING for an Admin", tplNonSa.timFix16TemplatesHtml16() === "");
}

// ================= 12. STATIC WIRING ================================
section("12. Static wiring — the features are actually connected");
{
  check("L: getRolePerms resolves through timFix16ResolvePerms16", extractFn(html, "getRolePerms").indexOf("timFix16ResolvePerms16") !== -1);
  check("L: getRolePerms no longer falls back to Student for unknown roles", extractFn(html, "getRolePerms").indexOf('["Student"]') === -1);
  check("L: student portal composes the Fix 16 sections (arrivals, plan, absence, notes)", (function () {
    const i = html.indexOf("function timFix5StudentPortalHtml");
    const seg = html.slice(i, i + 4000);
    return seg.indexOf("timFix16NewArrivalsHtml16") !== -1 && seg.indexOf("timFix16StudentPlanHtml16") !== -1 && seg.indexOf("timFix16AbsenceHtml16") !== -1 && seg.indexOf("timFix16NotesHtml16") !== -1;
  })());
  check("L: doctor portal appends the Fix 16 doctor cards", html.indexOf("timFix16DoctorCardsHtml16()") !== -1);
  check("L: settings appends the Fix 16 Super Admin cards", html.indexOf("timFix16SaCardsHtml16()") !== -1);
  check("L: coordination view renders the Rep dashboard", html.indexOf("timFix16RepDashboardHtml16()") !== -1);
  check("L: coordination proposals tab renders the schedule preview", html.indexOf("timFix16SchedulePreviewHtml16()") !== -1);
  check("L: students view renders the transfer panel", html.indexOf("timFix16TransferHtml16()") !== -1);
  check("L: audit tab uses the Fix 16 merge + filter helpers", html.indexOf("timFix16AuditMerge16(") !== -1 && html.indexOf("timFix16AuditFilter16(") !== -1 && html.indexOf("tim-fix16-audit-role") !== -1);
  check("L: timLfOpen records the open for the doctor counts", extractFn(html, "timLfOpen").indexOf("timFix16RecordOpen16") !== -1);
  check("L: the signed-in footer carries the build-id slot", (function () {
    const m = html.match(/<footer[\s\S]*?<\/footer>/);
    return !!m && m[0].indexOf("data-tim-build-id") !== -1 && m[0].indexOf("النسخة:") !== -1;
  })());
  check("L: doctor «تحضير سريع» (mark-all-present) exists — not rebuilt", html.indexOf("timatt-all-present") !== -1 && html.indexOf("✓✓ الكل حاضر") !== -1);
  check("L: rotation UI calls the existing tim_set_codes (no new RPC)", html.indexOf('timLfRpc("tim_set_codes"') !== -1);
  check("L: rotation UI password fields by default (A4 wizard show-toggle only)", (function () {
    // Bundle A4 superseded the all-fields form with a guided wizard:
    // inputs are password unless the SA taps show; typed values live
    // in memory only so step navigation does not lose them.
    const src = extractFn(html, "timA4WizardHtml");
    return src.indexOf('"password"') !== -1 && src.indexOf("tim-a4-show") !== -1
      && extractFn(html, "timFix16RotationHtml16").indexOf("timA4WizardHtml") !== -1;
  })());
  check("L: the templates page offers a new-holder preview per role", html.indexOf("tim-fix16-templates-preview-role") !== -1);
  // Session code untouched by Fix 16 (hard constraint).
  check("L: Fix 16 touches NO session/entry code", (function () {
    const i = html.indexOf("// ============================================================ FIX16");
    const end = html.indexOf("// ============================================================ SEARCHFIX86", i);
    if (i === -1 || end === -1) return false;
    const block = html.slice(i, end);
    return ["timSecondEntryVerify", "timUnifiedEntrySubmit", "TIM_OFFLINE_ROLES", "timGoogleRecordSignIn", "timFix14"].every(bad => block.indexOf(bad) === -1);
  })());
  check("L: Fix 16 adds no secret (no tim:: literal, no 64-hex in the new code)", (function () {
    const i = html.indexOf("// ============================================================ FIX16");
    const end = html.indexOf("// ============================================================ SEARCHFIX86", i);
    if (i === -1 || end === -1) return false;
    const block = html.slice(i, end);
    return block.indexOf("tim::") === -1 && !/[0-9a-f]{64}/.test(block);
  })());
  check("L: no new feature claims files land in Downloads", (function () {
    const i = html.indexOf("// ============================================================ FIX16");
    const end = html.indexOf("// ============================================================ SEARCHFIX86", i);
    if (i === -1 || end === -1) return false;
    return html.slice(i, end).indexOf("التنزيلات") === -1;
  })());
  // Handed-back SQL files.
  ["tim_fix16_role_templates.sql", "tim_fix16_student_notes.sql", "tim_fix16_lecture_opens.sql"].forEach(f => {
    const p = path.join(ROOT, f);
    check("L: SQL file present: " + f, fs.existsSync(p));
  });
  const sqlTemplates = fs.readFileSync(path.join(ROOT, "tim_fix16_role_templates.sql"), "utf8");
  check("L: role-templates SQL defines get + set RPCs, SA-gated set", sqlTemplates.indexOf("tim_get_role_permissions") !== -1 && sqlTemplates.indexOf("tim_set_role_permissions") !== -1 && sqlTemplates.indexOf("Super Admin") !== -1);
  check("L: role-templates SQL seeds the canonical template", sqlTemplates.indexOf("canAccessSettings") !== -1 && sqlTemplates.indexOf("'Representative'") !== -1);
  const sqlNotes = fs.readFileSync(path.join(ROOT, "tim_fix16_student_notes.sql"), "utf8");
  check("L: notes SQL defines save + list with code-proven ownership", sqlNotes.indexOf("tim_save_student_note") !== -1 && sqlNotes.indexOf("tim_list_my_notes") !== -1 && sqlNotes.indexOf("tim_validate_student_code") !== -1);
  const sqlOpens = fs.readFileSync(path.join(ROOT, "tim_fix16_lecture_opens.sql"), "utf8");
  check("L: opens SQL defines record + counts, no personal data stored", sqlOpens.indexOf("tim_record_lecture_open") !== -1 && sqlOpens.indexOf("tim_lecture_open_counts") !== -1 && sqlOpens.indexOf("actor") === -1 && sqlOpens.indexOf("reg_id") === -1);
  check("L: no SQL file touches the audit-stage-2 file or re-runs old SQL", ["tim_fix16_role_templates.sql", "tim_fix16_student_notes.sql", "tim_fix16_lecture_opens.sql"].every(f => fs.readFileSync(path.join(ROOT, f), "utf8").indexOf("tim_security_audit_stage2") === -1));
}

// ================= 13. MAIN SCRIPT COMPILES ==========================
section("13. Main script compiles");
{
  try {
    // External split: main script is tim-app.js (linked from
    // index.html) — node --check it directly, plus inline blocks.
    const indexHtml = fs.readFileSync(path.join(ROOT, "index.html"), "utf8");
    if (!/<script[^>]+src="\/tim-app\.js"/.test(indexHtml)) throw new Error("index.html does not link /tim-app.js");
    execSync("node --check " + JSON.stringify(path.join(ROOT, "tim-app.js")), { stdio: "ignore" });
    [...indexHtml.matchAll(/<script([^>]*)>([\s\S]*?)<\/script>/g)]
      .filter(m => !/src\s*=/.test(m[1]) && !/type\s*=\s*["']application\/ld\+json/.test(m[1]))
      .forEach((m, i) => { new vm.Script(m[2], { filename: "index.html:inline-script-" + i }); });
    check("M: main script tim-app.js + inline blocks compile (node --check)", true);
  } catch (e) {
    check("M: main script tim-app.js + inline blocks compile (node --check)", false, String(e && e.message || e));
  }
}

// ================= SUMMARY =======================================
console.log("\n================ RESULT ================");
console.log("PASS: " + pass + "  FAIL: " + fail);
if (failures.length) console.log("Failures:\n- " + failures.join("\n- "));
process.exit(fail ? 1 : 0);
})().catch(e => { console.error("HARNESS CRASH:", e); process.exit(2); });
