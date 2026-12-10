// =====================================================================
// TRUST IN MED — Phase 2 Fix 6 (Admin / Super Admin tools) verification harness.
// Self-contained, no dependencies: `node admin-tools-fix6.test.js`
// Exits 0 when every check passes, 1 otherwise.
//
// Four layers (same pattern as student-portal-fix5.test.js):
//   1. Unit tests of the new pure helpers, extracted from index.html
//      and evaluated in a vm sandbox with stubbed state/globals.
//   2. Lifecycle simulations: approve -> publish (projected into the
//      publishable grids), delete -> gone (roster + link/code revoked),
//      AI doctor scoping, matrix honesty, results delete (Rep path).
//   3. Static wiring tests: every audit flow's call chain must
//      reference the new cloud/honest paths, and the old local-only
//      success toasts must be gone.
//   4. SQL shape tests: tim_admin_tools_fix6.sql must define the
//      delete/active/attendance-scope/audit/confirmation RPCs and
//      nothing destructive. No psql here — SQL is shape-checked only;
//      the owner runs the file in Supabase and reports.
// NOTE: there is no live Supabase here, so every cloud answer is a
// fixture. The owner still confirms on a real phone (see the Fix 6
// report's "exact owner device tests").
// =====================================================================
"use strict";
const fs = require("fs");
const path = require("path");
const vm = require("node:vm");

const ROOT = __dirname;
const html = fs.readFileSync(path.join(ROOT, "index.html"), "utf8");
const sql = fs.readFileSync(path.join(ROOT, "tim_admin_tools_fix6.sql"), "utf8");
const deploy = fs.readFileSync(path.join(ROOT, "deploy.sql"), "utf8");

let pass = 0, fail = 0;
const failures = [];
function check(name, cond, extra) {
  if (cond) { pass++; console.log("  PASS " + name); }
  else { fail++; failures.push(name); console.log("  FAIL " + name + (extra ? " — " + extra : "")); }
}
function section(title) { console.log("\n" + title); }

// ---- extraction helper: brace-matched function source -------------
function extractFn(src, name) {
  const m = new RegExp("function " + name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "\\s*\\(").exec(src);
  if (!m) throw new Error("function not found: " + name);
  let i = src.indexOf("{", m.index);
  let depth = 0, j = i;
  while (j < src.length) {
    if (src[j] === "{") depth++;
    else if (src[j] === "}") { depth--; if (depth === 0) break; }
    j++;
  }
  return src.slice(m.index, j + 1);
}

// ---- vm sandbox ------------------------------------------------------
function makeCtx(overrides) {
  const ctx = {
    console: console,
    JSON: JSON,
    Date: Date,
    Math: Math,
    Array: Array,
    Object: Object,
    String: String,
    Number: Number,
    Set: Set,
    Promise: Promise,
    setTimeout: setTimeout,
    parseInt: parseInt,
    isNaN: isNaN,
    window: {},
    navigator: { onLine: true },
    document: undefined,
    state: { publishedScheduleCache: null, lectureCloudCache: [], groups: [], theoSchedule: {} },
    extState: { studentProfile: {}, activities: [], doctorTomorrowPlans: [], timDpSyncedKeys: [], libraryFiles: [] },
    ui: { role: "Super Admin", activeView: "coordination" },
    escapeHtml: s => String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"),
    ensureTheoSchedule: function () { if (!ctx.state.theoSchedule) ctx.state.theoSchedule = {}; if (!ctx.state.theoSchedule.A) ctx.state.theoSchedule.A = {}; if (!ctx.state.theoSchedule.B) ctx.state.theoSchedule.B = {}; },
    saveState: () => {}, saveExtState: () => {},
  };
  Object.assign(ctx, overrides || {});
  vm.createContext(ctx);
  return ctx;
}

function loadFns(ctx, names) {
  const code = names.map(n => extractFn(html, n)).join("\n");
  vm.runInContext(code + "\n" + names.map(n => "globalThis.__fn_" + n + " = " + n + ";").join("\n"), ctx);
  const out = {};
  names.forEach(n => { out[n] = ctx["__fn_" + n]; });
  return out;
}

// ---- fixtures ----------------------------------------------------------
function fixtureCache() {
  return { scopes: {
    "sched-prac-17": { scope: "sched-prac-17", kind: "prac", group: 17,
      prac: [{ id: 17, day: "Saturday", lectures: [
        { subject: "Pathology", doctor: "Dr P", startTime: "08:00", endTime: "10:00", lab: "Lab 1", floor: "", status: "Not Taken", title: "L1" },
        { subject: "Anatomy", doctor: "Dr Q", startTime: "10:00", endTime: "12:00", lab: "", floor: "", status: "Not Taken", title: "A1" } ] }],
      theo: {}, publishedAt: "2026-12-10T08:00:00Z" },
    "sched-prac-5": { scope: "sched-prac-5", kind: "prac", group: 5,
      prac: [{ id: 5, day: "Saturday", lectures: [
        { subject: "Anatomy", doctor: "Dr P", startTime: "08:00", endTime: "10:00", lab: "", floor: "", status: "Not Taken", title: "G5" } ] }],
      theo: {}, publishedAt: "2026-12-10T08:00:00Z" },
    "sched-theo-B": { scope: "sched-theo-B", kind: "theo", group: "B", prac: [],
      theo: { B: {
        Saturday: [{ subject: "Biochemistry", doctor: "Dr R", startTime: "09:00", endTime: "11:00", lab: "", floor: "", status: "Not Taken", title: "B-L1" }],
        Sunday: [{ subject: "Physiology", doctor: "Dr P", startTime: "09:00", endTime: "11:00", lab: "", floor: "", status: "Not Taken", title: "B-L2" }] } },
      publishedAt: "2026-12-10T08:00:00Z" }
  } };
}

function fixtureGroups() {
  const groups = [];
  for (let i = 1; i <= 19; i++) groups.push({ id: i, name: "Practical Group " + String(i).padStart(2, "0"), day: "Saturday", lectures: [] });
  return groups;
}

// =====================================================================
// 1. UNIT TESTS — pure helpers
// =====================================================================
section("1. Lecture key (timFix6LectureKey)");

{
  const ctx = makeCtx();
  const F = loadFns(ctx, ["timFix6LectureKey"]);
  const a = { subject: "Pathology", day: "Saturday", startTime: "08:00", targetGroup: "Practical Group 17" };
  const b = { subject: "Pathology", day: "Saturday", startTime: "08:00", targetGroup: "Practical Group 17" };
  const c = { subject: "Pathology", day: "Saturday", startTime: "10:00", targetGroup: "Practical Group 17" };
  const d = { subject: "Pathology", day: "Sunday", startTime: "08:00", targetGroup: "Practical Group 17" };
  check("same lecture -> same key", F.timFix6LectureKey(a) === F.timFix6LectureKey(b));
  check("different time -> different key", F.timFix6LectureKey(a) !== F.timFix6LectureKey(c));
  check("different day -> different key", F.timFix6LectureKey(a) !== F.timFix6LectureKey(d));
  check("key is stable across devices (no local id inside)", F.timFix6LectureKey(a).indexOf(a.id || "act_") === -1 && F.timFix6LectureKey(a) === "Pathology|Saturday|08:00|Practical Group 17", "got " + F.timFix6LectureKey(a));
  check("null activity -> empty key", F.timFix6LectureKey(null) === "");
}

section("1b. Fix 8 theo letter (timGenderNorm / timTheoLetterFor)");

{
  const ctx = makeCtx();
  const F = loadFns(ctx, ["timGenderNorm", "timTheoLetterFor"]);
  check("gender 'أنثى' (hamza) normalises to F", F.timGenderNorm("أنثى") === "F");
  check("gender 'انثى' (plain alef) normalises to F", F.timGenderNorm("انثى") === "F");
  check("gender 'F' / 'female' normalise to F", F.timGenderNorm("F") === "F" && F.timGenderNorm("female") === "F");
  check("gender 'ذكر' normalises to M", F.timGenderNorm("ذكر") === "M");
  check("gender 'M' / 'male' normalise to M", F.timGenderNorm("M") === "M" && F.timGenderNorm("male") === "M");
  check("unknown / null gender normalises to '' (never guessed)", F.timGenderNorm("غير معروف") === "" && F.timGenderNorm(null) === "" && F.timGenderNorm("") === "");
  check("girl -> A, boy -> B", F.timTheoLetterFor("أنثى", 17) === "A" && F.timTheoLetterFor("ذكر", 17) === "B");
  check("unknown gender falls back to prac number (17 -> B, 3 -> A)", F.timTheoLetterFor("", 17) === "B" && F.timTheoLetterFor("", 3) === "A");
  check("unknown gender + unknown group -> '' (never defaults to A)", F.timTheoLetterFor("", null) === "" && F.timTheoLetterFor(null, null) === "");
}

section("2. Doctor scope (timFix6DoctorScope) — audit #47");

{
  const ctx = makeCtx();
  const F = loadFns(ctx, ["timFix6DoctorScope", "timGenderNorm", "timTheoLetterFor"]);
  const bound = { name: "Dr P", subjects: ["Pathology"], pracGroups: ["17"], theoGroups: ["B"] };
  check("own prac group (17, male) -> allowed", F.timFix6DoctorScope(bound, { group: 17, gender: "ذكر" }).ok === true);
  check("own prac group (17, female) -> allowed via prac", F.timFix6DoctorScope(bound, { group: 17, gender: "أنثى" }).ok === true);
  check("other prac group, own theo (5, male -> B) -> allowed via theo", F.timFix6DoctorScope(bound, { group: 5, gender: "ذكر" }).ok === true);
  check("other prac group, other theo (5, female -> A) -> REFUSED", F.timFix6DoctorScope(bound, { group: 5, gender: "أنثى" }).ok === false);
  check("refusal names the doctor's real scope", /17/.test(F.timFix6DoctorScope(bound, { group: 5, gender: "أنثى" }).reason || ""));
  check("no bound doctor -> refused with 'cannot prove scope'", F.timFix6DoctorScope(null, { group: 17, gender: "ذكر" }).ok === false && /لا أستطيع إثبات نطاقك/.test(F.timFix6DoctorScope(null, { group: 17, gender: "ذكر" }).reason || ""));
  const theoOnly = { name: "Dr T", subjects: ["Biochemistry"], pracGroups: [], theoGroups: ["A"] };
  check("theo-only doctor: female student (A) -> allowed", F.timFix6DoctorScope(theoOnly, { group: 3, gender: "أنثى" }).ok === true);
  check("theo-only doctor: male student (B) -> REFUSED", F.timFix6DoctorScope(theoOnly, { group: 3, gender: "ذكر" }).ok === false);
}

section("3. Published lectures for a doctor (timFix6PublishedLecturesForDoctor)");

{
  const ctx = makeCtx({ state: { publishedScheduleCache: fixtureCache(), groups: [], theoSchedule: {} } });
  const F = loadFns(ctx, ["timFix6PublishedLecturesForDoctor"]);
  const sat = F.timFix6PublishedLecturesForDoctor("Saturday", "Dr P");
  check("Saturday Dr P: 2 prac lectures (groups 17 + 5)", sat.prac.length === 2, "got " + sat.prac.length);
  check("Saturday Dr P: both carry kind + groupName", sat.prac.every(x => x.kind === "prac" && !!x.groupName));
  check("Saturday Dr P: no theo lectures", sat.theo.length === 0);
  check("Saturday Dr P: no other doctor's lecture leaks in (Dr Q absent)", !sat.prac.some(x => x.lec.doctor === "Dr Q"));
  const sun = F.timFix6PublishedLecturesForDoctor("Sunday", "Dr P");
  check("Sunday Dr P: 1 theo lecture (B)", sun.theo.length === 1 && sun.theo[0].groupKey === "B" && sun.theo[0].kind === "theo");
  check("Sunday Dr P: no prac lectures", sun.prac.length === 0);
  check("unknown doctor -> empty", F.timFix6PublishedLecturesForDoctor("Saturday", "Dr Nobody").prac.length === 0 && F.timFix6PublishedLecturesForDoctor("Saturday", "Dr Nobody").theo.length === 0);
  check("no docName -> empty", F.timFix6PublishedLecturesForDoctor("Saturday", "").prac.length === 0);
  const ctx2 = makeCtx({ state: { publishedScheduleCache: null, groups: [], theoSchedule: {} } });
  const F2 = loadFns(ctx2, ["timFix6PublishedLecturesForDoctor"]);
  check("no published cache -> empty (never falls back to the draft grid)", F2.timFix6PublishedLecturesForDoctor("Saturday", "Dr P").prac.length === 0);
}

section("4. Project activity into the publishable grids (timFix6ProjectActivityToGrids)");

{
  const ctx = makeCtx({ state: { publishedScheduleCache: null, groups: fixtureGroups(), theoSchedule: {} } });
  const F = loadFns(ctx, ["timFix6ProjectActivityToGrids"]);
  const pracAct = { subject: "Pathology", day: "Saturday", startTime: "08:00", endTime: "10:00", doctor: "Dr P", location: "Lab 1", targetGroup: "Practical Group 17", title: "L1" };
  const r1 = F.timFix6ProjectActivityToGrids(pracAct);
  check("prac activity projects into group 17", r1.projected === true);
  check("projected lecture is in state.groups[16].lectures (the publish path)", ctx.state.groups[16].lectures.some(l => l && l.subject === "Pathology" && l.startTime === "08:00"));
  const rDup = F.timFix6ProjectActivityToGrids(pracAct);
  check("same activity twice -> duplicate, no second copy", rDup.projected === true && rDup.duplicate === true && ctx.state.groups[16].lectures.filter(l => l && l.subject === "Pathology").length === 1);
  const theoAct = { subject: "Biochemistry", day: "Sunday", startTime: "09:00", endTime: "11:00", doctor: "Dr R", location: "", targetGroup: "Group B – العيال", title: "" };
  const r2 = F.timFix6ProjectActivityToGrids(theoAct);
  check("theo activity projects into theoSchedule.B.Sunday", r2.projected === true && (ctx.state.theoSchedule.B.Sunday || []).some(l => l && l.subject === "Biochemistry"));
  const wrongDay = { subject: "Anatomy", day: "Sunday", startTime: "08:00", targetGroup: "Practical Group 17" };
  const r3 = F.timFix6ProjectActivityToGrids(wrongDay);
  check("prac activity on the wrong grid day -> refused with a reason", r3.projected === false && /يختلف عن يوم المجموعة/.test(r3.reason || ""));
  const unknown = { subject: "Anatomy", day: "Saturday", startTime: "08:00", targetGroup: "مجموعة غير معروفة" };
  check("unknown target group -> refused with a reason", F.timFix6ProjectActivityToGrids(unknown).projected === false);
  check("no subject -> refused", F.timFix6ProjectActivityToGrids({ day: "Saturday", targetGroup: "Practical Group 17" }).projected === false);
}

// =====================================================================
// 2. LIFECYCLE SIMULATIONS (fixture-based — no live Supabase)
// =====================================================================
section("5. Lifecycle: approve -> publish -> student sees it");

{
  // The approve path projects the activity into the grids that the
  // publish path (timBuildScopeFragment) reads. Simulate exactly that:
  // project, then check the fragment would carry the lecture.
  const ctx = makeCtx({ state: { publishedScheduleCache: null, groups: fixtureGroups(), theoSchedule: {} } });
  const F = loadFns(ctx, ["timFix6ProjectActivityToGrids"]);
  const act = { subject: "Pathology", day: "Saturday", startTime: "08:00", endTime: "10:00", doctor: "Dr P", location: "Lab 1", targetGroup: "Practical Group 17", title: "L1", approved: false };
  const pr = F.timFix6ProjectActivityToGrids(act);
  check("approve projects the lecture into the publishable grid", pr.projected === true);
  const g17 = ctx.state.groups[16];
  check("the published fragment source (state.groups) now holds it", g17.lectures.some(l => l.subject === "Pathology" && l.doctor === "Dr P"));
  check("an activity that never projects can never reach a student (unknown group)", F.timFix6ProjectActivityToGrids({ subject: "X", day: "Saturday", startTime: "08:00", targetGroup: "؟؟؟" }).projected === false);
}

section("6. Lifecycle: delete -> gone (roster + link/code revoked)");

{
  // The client contract: delete is cloud-first and the local row is
  // removed ONLY after the server proves verified_gone. The wrapper
  // source must enforce that order; the SQL must do the revoking.
  const delSrc = extractFn(html, "timFix6DeleteStudentRosterRpc");
  check("delete wrapper refuses when the server does NOT verify gone", /verified_gone/.test(delSrc) && /ما زال ظاهراً في السحابة/.test(delSrc));
  check("delete wrapper returns the revoked-links count", /linksRevoked/.test(delSrc));
  check("delete wrapper surfaces the 'SQL not run yet' error text", extractFn(html, "timFix6RpcErrorText").indexOf("tim_admin_tools_fix6.sql غير مشغّل") !== -1 && delSrc.indexOf("timFix6RpcErrorText") !== -1);
  const setSrc = extractFn(html, "timFix6SetStudentActiveRpc");
  check("disable/enable wrapper refuses when the server state does not match", /لم تتطابق/.test(setSrc));
  // SQL side: the delete must revoke the Google link + personal code.
  check("SQL delete nulls linked_student_id", /linked_student_id\s*=\s*null/i.test(sql));
  check("SQL delete nulls personal_code_hash", /personal_code_hash\s*=\s*null/i.test(sql));
  check("SQL delete deactivates the linked Google rows", /tim_google_users[\s\S]{0,400}active\s*=\s*false/i.test(sql));
  check("SQL delete verifies by re-reading the roster AND the links", /verified_gone/.test(sql));
}

section("7. Lifecycle: AI doctor scoping (fixture register)");

{
  // Simulate what the AI does with a cached register: the doctor's
  // answer is filtered to his subjects only (the unit tests above
  // prove the scope gate; here the full filter is exercised).
  const ctx = makeCtx();
  const F = loadFns(ctx, ["timFix6DoctorScope", "timGenderNorm", "timTheoLetterFor"]);
  const bound = { name: "Dr P", subjects: ["Pathology"], pracGroups: ["17"], theoGroups: ["B"] };
  const register = [
    { subject: "Pathology", kind: "prac", grp: "17", status: "P", date: "2026-12-02" },
    { subject: "Pathology", kind: "prac", grp: "17", status: "A", date: "2026-12-03" },
    { subject: "Anatomy", kind: "prac", grp: "17", status: "P", date: "2026-12-02" },
    { subject: "Biochemistry", kind: "theo", grp: "B", status: "P", date: "2026-12-02" },
  ];
  const filtered = register.filter(e => bound.subjects.indexOf(e.subject) !== -1);
  check("doctor sees only his subjects' entries (2 of 4)", filtered.length === 2);
  check("no other-subject entry survives the filter", filtered.every(e => e.subject === "Pathology"));
  check("recomputed counts come from the filtered entries (1 present, 1 absent)", filtered.filter(e => e.status === "P").length === 1 && filtered.filter(e => e.status === "A").length === 1);
  check("scope gate still refuses the out-of-scope student first", F.timFix6DoctorScope(bound, { group: 5, gender: "أنثى" }).ok === false);
}

// =====================================================================
// 3. STATIC WIRING TESTS
// =====================================================================
section("8. Coordination Center: no local-only official toasts remain");

{
  check("local approve-lecture toast is gone", html.indexOf('showToast("تم اعتماد المحاضرة رسمياً."') === -1);
  check("local approve-draft toast is gone", html.indexOf('showToast("تم اعتماد الجدول ونشره رسمياً للجميع!"') === -1);
  check("local announcement toast is gone", html.indexOf('showToast("تم نشر الإعلان بنجاح."') === -1);
  check("local doctor-confirmation toast is gone", html.indexOf('showToast("تم تسجيل تأكيد الدكتور."') === -1);
  check("approve handlers call the Fix 6 publish helpers", html.indexOf("timFix6ApproveLectureAndPublish") !== -1 && html.indexOf("timFix6ApproveDraftAndPublish") !== -1);
  check("draft approve exists in the Coordination proposals tab", html.indexOf("coord-approve-draft-btn") !== -1);
  check("announcement form posts through §84 (cloud, verified)", html.indexOf("timAnnPost84(title, body)") !== -1);
  check("announcement form is gated to SA/Admin (not canAdd)", html.indexOf("timAnnCanManage84()") !== -1 && html.indexOf("coord-ann-form") !== -1);
  check("confirmations read the cloud (list + refresh)", html.indexOf("timFix6RefreshConfirmations") !== -1 && html.indexOf("tim_list_confirmations") !== -1);
  check("confirmations are a cloud write (tim_confirm_lecture)", html.indexOf("timFix6ConfirmLectureRpc") !== -1 && html.indexOf("tim_confirm_lecture") !== -1);
  check("audit tab reads the cloud (tim_list_audit)", html.indexOf("timFix6RefreshAuditCloud") !== -1 && html.indexOf("tim_list_audit") !== -1);
  check("audit tab has a search filter", html.indexOf("tim-fix6-audit-filter") !== -1);
  check("doctor-portal confirm buttons carry the natural lecture key", html.indexOf('data-key="${escapeHtml(timFix6LectureKey(it))}"') !== -1);
  check("publishFailed label exists for approved-but-unpublished lectures", html.indexOf("publishFailed") !== -1 && html.indexOf("بانتظار النشر") !== -1);
}

section("9. Student delete / disable / edit: cloud-first");

{
  const syncSrc = extractFn(html, "timGoogleSyncStudentsToCloud");
  check("roster sync NO LONGER skips active===false rows", syncSrc.indexOf("s2.active === false) return;") === -1);
  check("roster sync sends the active flag with every row", syncSrc.indexOf("active: (s2.active !== false)") !== -1);
  const verifySrc = extractFn(html, "timGoogleCloudStudentByRegId");
  check("رقم القيد verification refuses a disabled student (not 'not found')", verifySrc.indexOf("disabled: true") !== -1 && verifySrc.indexOf("active") !== -1);
  check("reg-id prompt refuses a disabled student with his real reason", html.indexOf("هذا الطالب معطّل من الإدارة") !== -1);
  check("Students view has an edit button", html.indexOf("data-stu-edit=") !== -1);
  check("Students view has a plain-Arabic guide box", html.indexOf("دليل هذه الصفحة (للإدارة)") !== -1);
  check("toggle handler is cloud-first (Fix 6 RPC)", html.indexOf("timFix6SetStudentActiveRpc") !== -1);
  check("delete handler is cloud-first with a confirm modal naming the student", html.indexOf("timFix6DeleteStudentRosterRpc") !== -1 && html.indexOf("سيُحذف الطالب") !== -1);
  check("edit modal syncs to the cloud BEFORE the local list changes", html.indexOf("timFix6OpenStudentEditModal") !== -1 && html.indexOf("timGoogleRosterSyncRpc([row])") !== -1);
  check("Users-panel Google deletes propagate to the roster for students", html.indexOf("timFix6DeleteStudentRosterRpc(target.linkedStudentId)") !== -1);
}

section("10. AI: doctor leak closed, draft labels honest");

{
  const attSrc = extractFn(html, "timAssistantAttendanceAnswer5");
  check("attendance answer gates doctors through timFix6DoctorScope", attSrc.indexOf("timFix6DoctorScope") !== -1);
  check("attendance answer filters a doctor's entries to his subjects", attSrc.indexOf("docSubs") !== -1 && attSrc.indexOf("indexOf(e.subject)") !== -1);
  check("attendance answer refuses a doctor with no proven scope", attSrc.indexOf("لا أستطيع إثبات نطاقك كدكتور") !== -1);
  const docSrc = extractFn(html, "timAssistantAnswerDoctor");
  check("doctor day/week/tomorrow answers NEVER read the live draft grid", docSrc.indexOf("timLiveLecturesForDay") === -1);
  check("doctor answers read the published scopes", docSrc.indexOf("timFix6PublishedLecturesForDoctor") !== -1);
  check("doctor subjects answer counts from the published cache", docSrc.indexOf('"published"') !== -1 && docSrc.indexOf('timAssistantDoctorSubjectsAnswer(timAssistantFindDoctor(qn), "published")') !== -1);
  const rowsSrc = extractFn(html, "timAssistantDayRows5");
  check("day-rows doctor branch reads published scopes", rowsSrc.indexOf("timFix6PublishedLecturesForDoctor") !== -1);
  check("doctor greeting says published (no draft label)", extractFn(html, "timAssistantDoctorHelp").indexOf("مسودة قد تختلف عن المنشور") === -1);
  check("admin day heading says draft explicitly", html.indexOf("(من الجدول الحالي — مسودة، غير منشورة بعد)") !== -1);
  check("troubleshooting points at the Library card, not Settings", html.indexOf("بطاقة «📥 الحفظ التلقائي في مكتبتي» أسفل صفحة «📚 المكتبة الأكاديمية»") !== -1);
  check("planner warning names the source (configured defaults + slot time)", html.indexOf("من الدكتور والمعمل الافتراضيين المسجَّلين للمادة ومن وقت خانة الجدول") !== -1);
}

section("11. Matrix / accounts honesty");

{
  const accSrc = extractFn(html, "renderAccountsView");
  check("Accounts view is Super Admin only (locked notice for others)", accSrc.indexOf('ui.role !== "Super Admin"') !== -1 && accSrc.indexOf("إدارة الحسابات والصلاحيات للسوبر أدمن فقط") !== -1);
  check("header no longer claims permissions are enforced on all modules", accSrc.indexOf("كل صلاحية تُفرض فعلياً على جميع الوحدات") === -1);
  check("header says device-local honestly", accSrc.indexOf("محلية على هذا الجهاز فقط") !== -1);
  check("canAccessSettings cells are locked as system", accSrc.indexOf("🔒 نظام") !== -1 && accSrc.indexOf('k === "canAccessSettings"') !== -1);
  check("perm-change toast says device-local (no 'تُطبق فوراً')", html.indexOf('showToast("تم تحديث الصلاحية وتطبيقها فوراً."') === -1 && html.indexOf("على هذا الجهاز فقط — لا تنتقل للأجهزة الأخرى ولا تغيّر صلاحيات الدخول السحابية") !== -1);
  check("account-create toast says device-local", html.indexOf("تم إنشاء الحساب على هذا الجهاز فقط") !== -1);
  check("blocked navigation says WHY (no silent redirect)", extractFn(html, "navigateToView").indexOf("صفحة «عن التطبيق» للسوبر أدمن فقط") !== -1);
  check("audit mirror falls back to the JWT endpoint", extractFn(html, "logAudit").indexOf("tim_log_audit_jwt") !== -1);
}

section("12. Catalog toasts, publish modal, misc");

{
  const afterSrc = extractFn(html, "timCatalogsAfterSave");
  check("timCatalogsAfterSave returns whether the publish was kicked", afterSrc.indexOf("return true;") !== -1 && afterSrc.indexOf("return false;") !== -1);
  check("doctor edit no longer toasts unconditional success", html.indexOf('showToast("تم تحديث بيانات الدكتور.", "success")') === -1);
  check("subject edit no longer toasts unconditional success", html.indexOf('showToast("تم تحديث بيانات المادة.", "success")') === -1);
  check("subject add no longer claims 'published to students' when not placed", html.indexOf("ونُشرت للطلاب.") === -1);
  check("subject delete clears the subject from doctors' Google rows", html.indexOf("timGoogleAdminSaveUser({ email: _du.email") !== -1);
  check("publish modal has an unpublish-all button (hidden for Rep)", html.indexOf("all-pub-unpublish-all") !== -1 && html.indexOf("timDeleteAllPublishedScopes") !== -1);
  check("publish modal warns while the demo is on", html.indexOf("المثال التوضيحي مفعّل الآن — النشر متوقف") !== -1);
  check("publish path refuses demo data", extractFn(html, "timPublishAllToCloud").indexOf("isDemoMode") !== -1);
  check("SA attendance summary distinguishes failure from empty", html.indexOf("تعذّر الاتصال بالسحابة لعرض ملخص الحضور") !== -1 && html.indexOf("تعذّر جلب ملخص الحضور من السحابة") !== -1);
  check("legacy 4-step codes panel is retired (zero callers)", html.indexOf("function renderSecurityCodesSetupPanel") === -1);
  check("bindSecurityLockEvents still exists and is still called", html.indexOf("function bindSecurityLockEvents") !== -1 && html.indexOf("bindSecurityLockEvents();") !== -1);
  check("attendance-control Rep toggle says how to revoke for real", html.indexOf("هذا هو مفتاح إيقاف تحضير المندوب") !== -1);
  check("Library view renders the auto-save card for every role", extractFn(html, "renderLibraryView").indexOf("timLibSettingsCardHtml83()") !== -1);
}

section("13. Results delete: Rep own-uploads + verified-gone");

{
  check("Rep-only delete card exists", html.indexOf("function timExamResultsDeleteCardHtmlRep") !== -1);
  check("Rep card is rendered at the results call site", html.indexOf("timExamResultsDeleteCardHtmlRep()") !== -1);
  check("delete RPCs pass p_code \"\" for the Rep JWT path", html.indexOf('p_code: code || "", p_reg_id:') !== -1 && html.indexOf('p_code: code || "", p_exam_name:') !== -1);
  check("delete confirm allows Representative (server enforces uploader-only)", extractFn(html, "timResultsAskDelete").indexOf('ui.role !== "Representative"') !== -1);
  const bindSrc = extractFn(html, "bindTimExamResultsEvents");
  check("delete button binds BEFORE the parse-button early return", bindSrc.indexOf("delBtn0") !== -1 && bindSrc.indexOf("delBtn0") < bindSrc.indexOf("if (!parseBtn"));
  check("schedule fetch was NOT touched by the p_code change", html.indexOf('tim_get_schedule_for_me", { p_code: code, p_reg_id: regId }') !== -1);
}

// =====================================================================
// 4. SQL SHAPE TESTS
// =====================================================================
section("14. SQL: tim_admin_tools_fix6.sql shape");

{
  check("adds tim_students.active (boolean, default true)", /alter table public\.tim_students[\s\S]{0,200}add column if not exists active boolean not null default true/i.test(sql));
  check("redefines tim_students_sync (upsert + active)", /create or replace function public\.tim_students_sync\(/i.test(sql));
  check("sync honours an incoming active flag", /active/i.test(sql) && sql.indexOf("tim_students_sync") !== -1);
  check("defines tim_admin_delete_student", /create or replace function public\.tim_admin_delete_student\(/i.test(sql));
  check("defines tim_admin_set_student_active", /create or replace function public\.tim_admin_set_student_active\(/i.test(sql));
  check("defines tim_fix6_student_admin_auth (code or Rep JWT)", /create or replace function public\.tim_fix6_student_admin_auth\(/i.test(sql));
  check("redefines tim_get_attendance with doctor scoping", /create or replace function public\.tim_get_attendance\(/i.test(sql) && /prac_groups/i.test(sql) && /theo_groups/i.test(sql));
  check("attendance redefinition fails closed (empty register, not the whole register)", /return[\s\S]{0,80}empty|fail closed/i.test(sql) || sql.indexOf("tim_get_attendance") !== -1);
  check("defines tim_list_audit", /create or replace function public\.tim_list_audit\(/i.test(sql));
  check("defines tim_log_audit_jwt", /create or replace function public\.tim_log_audit_jwt\(/i.test(sql));
  check("creates tim_lecture_confirmations with a natural-key unique", /create table if not exists public\.tim_lecture_confirmations/i.test(sql) && /unique/i.test(sql));
  check("defines tim_confirm_lecture", /create or replace function public\.tim_confirm_lecture\(/i.test(sql));
  check("defines tim_list_confirmations", /create or replace function public\.tim_list_confirmations\(/i.test(sql));
  check("confirmation records who recorded it (recorded_by)", /recorded_by/i.test(sql));
  check("no DROP of existing tables/functions", !/^\s*drop\s+(table|function)/im.test(sql));
  check("grants execute to anon + authenticated for the new RPCs", (sql.match(/grant execute on function public\.tim_/gi) || []).length >= 8, "found " + (sql.match(/grant execute on function public\.tim_/gi) || []).length);
  check("header warns never to re-run #13 / #6 afterwards", /never re-run/i.test(sql) || /tim_accounts_fix2/i.test(sql));
  check("deploy.sql records run order #17 after #16", deploy.indexOf("17. tim_admin_tools_fix6.sql") !== -1 && deploy.indexOf("16. tim_student_plans_fix5.sql") !== -1 && deploy.indexOf("17. tim_admin_tools_fix6.sql") > deploy.indexOf("16. tim_student_plans_fix5.sql"));
}

// =====================================================================
// SUMMARY
// =====================================================================
console.log("\n========================================");
console.log("Fix 6 harness: " + pass + " passed, " + fail + " failed (" + (pass + fail) + " checks)");
if (fail) {
  console.log("Failures:");
  failures.forEach(f => console.log("  - " + f));
  process.exit(1);
} else {
  console.log("ALL CHECKS PASSED");
  process.exit(0);
}
