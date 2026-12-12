// =====================================================================
// TRUST IN MED — Phase 2 Fix 5 (student portal) verification harness.
// Self-contained, no dependencies: `node student-portal-fix5.test.js`
// Exits 0 when every check passes, 1 otherwise.
//
// Four layers (same pattern as rep-fix1.test.js):
//   1. Unit tests of the new pure helpers, extracted from index.html
//      and evaluated in a vm sandbox with stubbed state/globals.
//   2. Lifecycle simulations: fresh device (cloud lectures, own
//      groups only), wiped device (local-only labelled), sign-out ->
//      different student (zero leakage, returning-link cache kept),
//      code-only plans, shared-code file lists.
//   3. Static wiring tests: every audit flow's call chain must
//      reference the new scoped/honest paths, and the old leaking
//      paths must be gone for students.
//   4. SQL shape tests: tim_student_plans_fix5.sql must define the
//      group-filtered plans reader (same proof, same shape) and
//      nothing else. No psql here — SQL is shape-checked only; the
//      parent runs the file in Supabase and reports.
// NOTE: there is no live Supabase here, so every cloud answer is a
// fixture. The owner still confirms on a real phone (see the Fix 5
// report's "exact owner device tests").
// =====================================================================
"use strict";
const fs = require("fs");
const path = require("path");
const vm = require("node:vm");

const ROOT = __dirname;
const html = fs.readFileSync(path.join(ROOT, "index.html"), "utf8");
const sqlPlans = fs.readFileSync(path.join(ROOT, "tim_student_plans_fix5.sql"), "utf8");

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
    Promise: Promise,
    setTimeout: setTimeout,
    parseInt: parseInt,
    isNaN: isNaN,
    window: {},
    navigator: { onLine: true },
    document: undefined,
    state: { publishedScheduleCache: null, lectureCloudCache: [], groups: [], theoSchedule: {} },
    extState: { studentProfile: {}, activities: [], doctorTomorrowPlans: [], timDpSyncedKeys: [], libraryFiles: [] },
    ui: { role: "Student", activeView: "student-portal" },
    escapeHtml: s => String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"),
    getOffsetDayInfo: off => off === 0
      ? { engDay: "Saturday", arDay: "السبت", isoDate: "2026-12-12" }
      : { engDay: "Sunday", arDay: "الأحد", isoDate: "2026-12-13" },
    timLinkedStudentInfo: () => null,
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
const student17B = { studentId: "27120034", studentName: "محمد صادق محمد احمد منيف", pracGroup: 17, theoGroup: "Group B – العيال", batch: "Batch 11", studentGender: "ذكر" };

function fixtureCache() {
  return { scopes: {
    "sched-prac-17": { scope: "sched-prac-17", kind: "prac", group: 17,
      prac: [{ id: 17, day: "Saturday", lectures: [{ subject: "Pathology", doctor: "Dr P", startTime: "08:00", endTime: "10:00", lab: "Lab 1", floor: "", status: "Not Taken", title: "L1" }] }],
      theo: {}, publishedAt: "2026-12-10T08:00:00Z" },
    "sched-prac-5": { scope: "sched-prac-5", kind: "prac", group: 5,
      prac: [{ id: 5, day: "Saturday", lectures: [{ subject: "Anatomy", doctor: "Dr A5", startTime: "08:00", endTime: "10:00", lab: "", floor: "", status: "Not Taken", title: "G5" }] }],
      theo: {}, publishedAt: "2026-12-10T08:00:00Z" },
    "sched-theo-B": { scope: "sched-theo-B", kind: "theo", group: "B", prac: [],
      theo: { B: {
        Saturday: [{ subject: "Biochemistry", doctor: "Dr B", startTime: "09:00", endTime: "11:00", lab: "", floor: "", status: "Not Taken", title: "B-L1" }],
        Sunday: [{ subject: "Physiology", doctor: "Dr B2", startTime: "09:00", endTime: "11:00", lab: "", floor: "", status: "Not Taken", title: "B-L2" }] } },
      publishedAt: "2026-12-10T08:00:00Z" },
    "sched-theo-A": { scope: "sched-theo-A", kind: "theo", group: "A", prac: [],
      theo: { A: { Saturday: [{ subject: "Biochemistry", doctor: "Dr A", startTime: "09:00", endTime: "11:00", lab: "", floor: "", status: "Not Taken", title: "A-L1" }] } },
      publishedAt: "2026-12-10T08:00:00Z" }
  } };
}

function cloudCtx(cache) {
  const ctx = makeCtx({
    state: { publishedScheduleCache: cache, lectureCloudCache: [], groups: [], theoSchedule: {} },
    extState: { studentProfile: Object.assign({}, student17B), activities: [], doctorTomorrowPlans: [], timDpSyncedKeys: [], libraryFiles: [] },
    timLinkedStudentInfo: () => ({ regId: "27120034", name: "محمد صادق محمد احمد منيف", prac: "17", theo: "B", theoLabel: "Group B – العيال", batch: "Batch 11", gender: "ذكر" }),
  });
  return ctx;
}

// =====================================================================
// 1. UNIT TESTS
// =====================================================================
section("1. Cloud lectures (audit #19 — fresh device sees cloud lectures)");

{
  const ctx = cloudCtx(fixtureCache());
  const F = loadFns(ctx, ["timTheoLetter", "timStudentHasGroup", "timFilterScopesForStudent", "timFix5ProfileGroups", "timFix5CloudLectures", "timFix5LecturesSource", "parseTimeToMinutes", "timGenderNorm", "timTheoLetterFor"]);
  const week = F.timFix5CloudLectures(student17B, "week");
  check("week list has own prac + own theo only (3 lectures)", week.length === 3, "got " + week.length + ": " + week.map(w => w.subject + "/" + w.day).join(", "));
  check("no group-5 lecture leaks in (Anatomy absent)", !week.some(w => w.subject === "Anatomy"));
  check("no theo-A lecture leaks in (Dr A absent)", !week.some(w => w.doctor === "Dr A"));
  check("every cloud lecture is marked cloud + sourced from the published schedule",
    week.every(w => w.cloud === true && w.source === "☁️ الجدول المنشور"));
  check("cloud lectures carry the publishedAt stamp", week.every(w => w.publishedAt === "2026-12-10T08:00:00Z"));
  const today = F.timFix5CloudLectures(student17B, "today");
  check("today = Pathology + Biochemistry B only", today.length === 2 && today.some(w => w.subject === "Pathology") && today.some(w => w.subject === "Biochemistry"));
  const tomorrow = F.timFix5CloudLectures(student17B, "tomorrow");
  check("tomorrow = Physiology only", tomorrow.length === 1 && tomorrow[0].subject === "Physiology");
  check("unlinked profile gets no cloud lectures", F.timFix5CloudLectures({}, "week").length === 0);
  check("profile groups: prac 17 + theo B derived from the profile", JSON.stringify(F.timFix5ProfileGroups(student17B)) === JSON.stringify({ prac: "17", theo: "B", batch: "Batch 11" }));
  check("profile groups: prac 5 with no theo derives A (1-9 rule)", F.timFix5ProfileGroups({ pracGroup: 5 }).theo === "A");
  // PHASE 2 FIX 8 (leftover): the gender normaliser + theo-letter
  // helper are loaded above — the cloud 'انثى' spelling must work.
  check("Fix 8: timGenderNorm('انثى') is F, 'ذكر' is M, unknown is ''", F.timGenderNorm("انثى") === "F" && F.timGenderNorm("ذكر") === "M" && F.timGenderNorm("؟؟") === "");
  check("Fix 8: timTheoLetterFor girl -> A, boy -> B, unknown+no group -> ''", F.timTheoLetterFor("أنثى", 17) === "A" && F.timTheoLetterFor("ذكر", 17) === "B" && F.timTheoLetterFor("", null) === "");
}

section("2. Lecture source honesty (audit #13/#19/#21)");

{
  const ctx = cloudCtx(fixtureCache());
  const F = loadFns(ctx, ["timTheoLetter", "timStudentHasGroup", "timFilterScopesForStudent", "timFix5ProfileGroups", "timFix5LecturesSource", "timGenderNorm", "timTheoLetterFor"]);
  check("cloud cache, own scopes present -> cloud", F.timFix5LecturesSource(student17B).kind === "cloud");
  check("cloud cache carries publishedAt", F.timFix5LecturesSource(student17B).publishedAt === "2026-12-10T08:00:00Z");
  ctx.state.publishedScheduleCache = { scopes: {} };
  check("cloud answered but nothing for own groups -> cloud-empty", F.timFix5LecturesSource(student17B).kind === "cloud-empty");
  ctx.state.publishedScheduleCache = { scopes: {}, missing: true };
  check("missing RPC -> missing", F.timFix5LecturesSource(student17B).kind === "missing");
  ctx.state.publishedScheduleCache = null; ctx.navigator.onLine = false;
  check("no cache + offline -> local-offline", F.timFix5LecturesSource(student17B).kind === "local-offline");
  ctx.navigator.onLine = true; ctx.window.__timFix3SchedStale = true;
  check("no cache + stale flag -> local-stale", F.timFix5LecturesSource(student17B).kind === "local-stale");
  ctx.window.__timFix3SchedStale = false;
  check("no cache + online + no stale -> loading", F.timFix5LecturesSource(student17B).kind === "loading");
  check("no linked student -> nolink", F.timFix5LecturesSource({}).kind === "nolink");
}

section("3. collectStudentLectures: cloud-first, labelled local fallback, unlinked = nothing");

{
  const ctx = cloudCtx(fixtureCache());
  ctx.extState.doctorTomorrowPlans = [
    { doctor: "Dr P", batch: "Batch 11", targetGroup: "Practical Group 17", subject: "Pathology", lectureDate: "2026-12-12", day: "Saturday", startTime: "12:00", endTime: "13:00", location: "Hall", status: "مؤكدة من الدكتور", topic: "T17", activityType: "Theoretical Lectures" },
    { doctor: "Dr X", batch: "Batch 11", targetGroup: "Practical Group 5", subject: "Anatomy", lectureDate: "2026-12-12", day: "Saturday", startTime: "12:00", endTime: "13:00", location: "Hall", status: "مؤكدة من الدكتور", topic: "T5", activityType: "Theoretical Lectures" },
  ];
  ctx.state.groups = [{ id: 17, day: "Saturday", lectures: [{ subject: "LOCAL-ONLY", doctor: "Dr L", startTime: "07:00", endTime: "08:00", lab: "", floor: "", status: "Not Taken" }] }];
  const F = loadFns(ctx, ["timTheoLetter", "timStudentHasGroup", "timFilterScopesForStudent", "timFix5ProfileGroups", "timFix5CloudLectures", "timFix5LecturesSource", "timFix5PlansForStudent", "parseTimeToMinutes", "collectStudentLectures", "timGenderNorm", "timTheoLetterFor"]);
  const today = F.collectStudentLectures(student17B, "today");
  check("cloud mode: local grid lecture is NOT in the list", !today.some(w => w.subject === "LOCAL-ONLY"));
  check("cloud mode: own-group doctor plan IS in the list", today.some(w => w.topic === "T17"));
  check("cloud mode: other-group doctor plan is NOT in the list", !today.some(w => w.topic === "T5"));
  check("cloud mode: source flag is cloud", ctx.window.__timFix5LecturesSource === "cloud");
  // Wiped device: no cloud cache -> local fallback, labelled localOnly.
  ctx.state.publishedScheduleCache = null;
  const local = F.collectStudentLectures(student17B, "today");
  check("no cache: local fallback still lists the device schedule", local.some(w => w.subject === "LOCAL-ONLY"));
  check("no cache: every schedule item is flagged localOnly", local.filter(w => w.source !== "خطة الدكتور المنشورة").every(w => w.localOnly === true));
  check("no cache: source flag is loading (never presented as complete)", ctx.window.__timFix5LecturesSource === "loading");
  check("unlinked visitor: no lectures at all (not even All activities)", F.collectStudentLectures({}, "today").length === 0);
}

section("4. Doctor plans for code-only students: own groups only (audit #20)");

{
  const ctx = cloudCtx(fixtureCache());
  const F = loadFns(ctx, ["timMultiGroupParse", "timMultiGroupVisibleForStudent", "timFix5PlansForStudent"]);
  const plans = [
    { doctor: "Dr P", targetGroup: "Practical Group 17", subject: "Pathology", batch: "Batch 11" },
    { doctor: "Dr X", targetGroup: "Practical Group 5", subject: "Anatomy", batch: "Batch 11" },
    { doctor: "Dr Y", targetGroup: "All", subject: "Ethics", batch: "Batch 11" },
    { doctor: "Dr Z", targetGroup: "Group A – البنات", subject: "Biochem", batch: "Batch 11" },
    { doctor: "Dr W", targetGroup: "Group B – العيال", subject: "Physio", batch: "Batch 11" },
    { doctor: "Dr V", targetGroup: "Practical Group 05 | Practical Group 17", subject: "Micro", batch: "Batch 11" },
    { doctor: "Dr U", targetGroup: "Practical Group 17", subject: "Pathology", batch: "Batch 12" },
    { doctor: "Dr T", subject: "Legacy", batch: "Batch 11" },
  ];
  const kept = F.timFix5PlansForStudent(plans, student17B);
  check("own prac plan kept", kept.some(p => p.doctor === "Dr P"));
  check("multi-group plan with own group kept (ANY-match)", kept.some(p => p.doctor === "Dr V"));
  check("All plan kept", kept.some(p => p.doctor === "Dr Y"));
  check("own theo plan kept", kept.some(p => p.doctor === "Dr W"));
  check("legacy untargeted plan kept", kept.some(p => p.doctor === "Dr T"));
  check("other prac group plan dropped", !kept.some(p => p.doctor === "Dr X"));
  check("other theo group plan dropped", !kept.some(p => p.doctor === "Dr Z"));
  check("other batch plan dropped", !kept.some(p => p.doctor === "Dr U"));
  check("exactly 5 plans survive", kept.length === 5, "got " + kept.length);
}

section("5. Shared-code leak closed: own-group lists only (audit #17/#18)");

{
  const ctx = cloudCtx(fixtureCache());
  const F = loadFns(ctx, ["timMultiGroupParse", "timMultiGroupVisibleForStudent", "timLfOwnGroupItems"]);
  const files = [
    { id: "f17", target_group: "Practical Group 17" },
    { id: "f5", target_group: "Practical Group 5" },
    { id: "f517", target_group: "Practical Group 05 | Practical Group 17" },
    { id: "fall", target_group: "All" },
    { id: "fleg", target_group: "" },
    { id: "fa", target_group: "Group A – البنات" },
    { id: "fb", target_group: "Group B – العيال" },
  ];
  const own = F.timLfOwnGroupItems(files);
  check("own-group file kept", own.some(f => f.id === "f17"));
  check("multi-group file with own group kept", own.some(f => f.id === "f517"));
  check("All + legacy files kept", own.some(f => f.id === "fall") && own.some(f => f.id === "fleg"));
  check("own theo file kept", own.some(f => f.id === "fb"));
  check("other-group file dropped", !own.some(f => f.id === "f5"));
  check("other-theo file dropped", !own.some(f => f.id === "fa"));
  ctx.timLinkedStudentInfo = () => null; // unlinked student
  check("UNLINKED student: empty list (fail closed, never the full list)", F.timLfOwnGroupItems(files).length === 0);
  ctx.ui.role = "Doctor";
  check("doctor role: filter is a no-op (full list, as before)", F.timLfOwnGroupItems(files).length === files.length);
}

section("6. Name lookup needs 3 letters (audit #26)");

{
  const ctx = makeCtx({});
  const F = loadFns(ctx, ["timAttNormName", "timAttFindStudents"]);
  const students = [
    { name: "محمد صادق محمد احمد منيف", key: "k1" },
    { name: "محمد علي حسن", key: "k2" },
    { name: "أحمد محمد سعيد", key: "k3" },
  ];
  check("2 letters list nothing", F.timAttFindStudents(students, "مح").length === 0);
  check("3 letters list matches", F.timAttFindStudents(students, "محم").length >= 1);
  check("full name still finds the student", F.timAttFindStudents(students, "محمد صادق").some(s => s.key === "k1"));
}

section("7. Source banners + empty states say the true reason (audit #13/#19)");

{
  const ctx = makeCtx({});
  const F = loadFns(ctx, ["timFix5LecturesSourceHtml", "timFix5LecturesEmptyHtml"]);
  ctx.window.__timFix5LecturesSource = "cloud"; ctx.window.__timFix5LecturesPublishedAt = "2026-12-10T08:00:00Z";
  const cloudHtml = F.timFix5LecturesSourceHtml();
  check("cloud banner names the cloud + the publish date", cloudHtml.indexOf("السحابة") !== -1 && cloudHtml.indexOf("2026") !== -1);
  ctx.window.__timFix5LecturesSource = "local-stale";
  check("stale banner says the copy is saved on this device", F.timFix5LecturesSourceHtml().indexOf("محفوظة على هذا الجهاز") !== -1);
  ctx.window.__timFix5LecturesSource = "missing";
  check("missing banner names tim_my_schedule_lecture_files.sql", F.timFix5LecturesSourceHtml().indexOf("tim_my_schedule_lecture_files.sql") !== -1);
  ctx.window.__timFix5LecturesSource = "cloud";
  check("cloud empty state says the cloud was checked", F.timFix5LecturesEmptyHtml("اليوم").indexOf("تحققنا من السحابة") !== -1);
  ctx.window.__timFix5LecturesSource = "nolink";
  check("unlinked empty state says link your number first", F.timFix5LecturesEmptyHtml("اليوم").indexOf("اربط رقم قيدك") !== -1);
}

// =====================================================================
// 2. LIFECYCLE SIMULATION — sign-out -> different student (audit #30)
// =====================================================================
section("8. Sign-out wipe: next student sees zero previous data (audit #7/#30)");

{
  // LocalStorage stub that records every removal.
  const removed = [];
  const store = {
    "tim_returning_links_v1": JSON.stringify([{ email: "a@example.com", linkedStudentId: "27120034", name: "محمد" }]),
    "trust_in_med_student_results_v1": "[...]",
    "sb-xyz-auth-token": "token",
    "trust_in_med_google_session_v1": "{}",
  };
  const localStorageStub = {
    _s: store,
    getItem: k => (k in store ? store[k] : null),
    setItem: (k, v) => { store[k] = String(v); },
    removeItem: k => { removed.push(k); delete store[k]; },
    get length() { return Object.keys(store).length; },
    key: i => Object.keys(store)[i] || null,
  };
  const sessionStorageStub = { removeItem: () => {} };
  let wipeCalled = false;
  const ctx = makeCtx({
    localStorage: localStorageStub,
    sessionStorage: sessionStorageStub,
    state: { publishedScheduleCache: { scopes: {} }, publishedReportCache: {}, progressLedger: { published: {} }, lectureCloudCache: [{ id: "f17" }, { id: "f5" }], groups: [{ id: 17 }], meta: {} },
    extState: { studentProfile: { studentId: "27120034", googleEmail: "a@example.com" }, doctorProfile: { doctorName: "Dr P" }, students: [{ name: "x" }], doctorTomorrowPlans: [{ doctor: "Dr P" }], timDpSyncedKeys: ["k1"], libraryFiles: [{ id: "f17" }] },
    ui: { role: "Student", activeView: "student-portal" },
    TIM_GOOGLE_SESSION_KEY: "trust_in_med_google_session_v1",
    TIM_VALIDATED_KEY: "tim_validated_v1",
    TIM_GOOGLE_USERS_KEY: "tim_google_users_v1",
    TIM_CLOUD_STUDENTS_KEY: "tim_cloud_students_v1",
    TIM_ROSTER_BASE: [{ id: "1" }],
    TIM_ROSTER94: { loaded: true, loading: false, status: "ok", lastAttemptAt: 1, recoverError: null },
    timAttState: { sheets: [1], overrides: [1], rosterCache: {}, rosterCacheSig: "x", sheetsSig: "x", overridesSig: "x", sheetsNoCodeWarned: true },
    timGoogleCloudLinkedEmails: { "a@example.com": true },
    timDoctorAcctState: { bound: { name: "Dr P" } },
    timGoogleSessionApplied: true,
    timGoogleLastApplied: { email: "a@example.com", at: 1, role: "Student" },
    timMyAttState: { data: { entries: [] }, kind: "ok", error: "", loading: false, regId: "27120034", retried: true },
    timLfState: { lastSig: "sig", lastFetchAt: 123, available: true },
    timDpState: { lastFetchAt: 123, available: true },
    timAnn84State: { items: [{ id: "a1" }], sig: "s", loaded: true, lastFetchAt: 123 },
    _vaultMemBlobs: { clear: () => { ctx.__vaultCleared = true; } },
    prodSession: { unlocked: true, sessionValidated: true, saValidated: false },
    lockSession: { authenticated: true },
    timOfflineWipe: () => { ctx.__offlineWiped = true; },
    timDeviceTrustWipe: () => { ctx.__trustWiped = true; },
    timGoogleClearStudentIdentity: () => { ctx.extState.studentProfile = {}; },
    timGoogleSaSelfCheck: () => {},
    timLibWipeAll83: () => { wipeCalled = true; return Promise.resolve(true); },
    timGoogleLoadUsers: () => [],
    timGoogleSaveUsersLocal: () => {},
  });
  ctx.supabaseClient = undefined;
  const F = loadFns(ctx, ["timGoogleFullSignOut"]);
  F.timGoogleFullSignOut();
  check("lecture cloud cache wiped", ctx.state.lectureCloudCache.length === 0);
  check("doctor plans + tombstone keys wiped", ctx.extState.doctorTomorrowPlans.length === 0 && ctx.extState.timDpSyncedKeys.length === 0);
  check("local library metadata wiped", ctx.extState.libraryFiles.length === 0);
  check("IndexedDB library wipe invoked", wipeCalled === true);
  check("announcements list wiped", ctx.timAnn84State.items.length === 0);
  check("published schedule + report caches wiped", ctx.state.publishedScheduleCache === null && ctx.state.publishedReportCache === null);
  check("attendance state wiped", ctx.timMyAttState.data === null && ctx.timMyAttState.regId === "");
  check("offline session wiped", ctx.__offlineWiped === true);
  check("device trust wiped", ctx.__trustWiped === true);
  check("page-memory roster/sheets wiped (Fix 4 behaviour kept)", ctx.TIM_ROSTER_BASE.length === 0 && ctx.timAttState.sheets.length === 0);
  check("role reset to Student", ctx.ui.role === "Student");
  check("RETURNING-LINK cache KEPT (owner's second-entry design)", removed.indexOf("tim_returning_links_v1") === -1 && ("tim_returning_links_v1" in store));
  check("results mirror + GoTrue token removed", removed.indexOf("trust_in_med_student_results_v1") !== -1 && removed.indexOf("sb-xyz-auth-token") !== -1);
  check("vault in-memory blobs dropped", ctx.__vaultCleared === true);
}

// =====================================================================
// 3. STATIC WIRING TESTS
// =====================================================================
section("9. Wiring: scoped paths everywhere for students");

function has(re, msg) { check(msg, re.test(html)); }
function lacks(re, msg) { check(msg, !re.test(html)); }

has(/_isStudent5[\s\S]{0,1200}tim_list_my_lecture_files/, "timLfList: students route to the scoped list RPC");
has(/if \(!code \|\| _isStudent5\)/, "timLfList: shared code never bypasses the scoped path for students");
has(/if \(_isStudent5\) return \{ ok: true, items: \[\] \};/, "timLfList: unlinked student gets an empty list, never the unfiltered list");
has(/_isStudentG[\s\S]{0,600}timLfOwnGroupItems\(\[item82\]\)/, "timLfGet: own-group pre-check runs before any byte fetch");
has(/if \(!code94 \|\| _isStudentG\)/, "timLfGet: students always use the scoped byte RPC");
has(/timLfOwnGroupItems\(timLfItems\(\)\)/, "auto-download iterates the own-group list, not the raw list");
has(/if \(!li\) return \[\];/, "timLfOwnGroupItems fails closed when unlinked");
has(/tim_list_my_doctor_plans/, "plans: code-only path calls tim_list_my_doctor_plans");
has(/extState\.doctorTomorrowPlans = _own5;/, "plans refresh: students REPLACE local plans with the filtered cloud list");
has(/window\.__timFix5PlansMissing = true/, "plans missing RPC is flagged for the banner");
has(/timFix5CloudLectures\(profile, tabMode\)/, "personal page reads lectures from the cloud helper");
has(/if \(!profile \|\| !profile\.studentId\) \{[\s\S]{0,200}return \[\];/, "collectStudentLectures returns nothing for an unlinked visitor");
has(/localOnly: true/, "local fallback items are flagged localOnly");
has(/__timFix5SchedSig/, "schedule refresh repaints the lecture list once per new payload");
has(/missing: true/, "timFetchMySchedule propagates a missing RPC");
has(/ميزة الجدول المنشور غير مفعّلة بعد على الخادم/, "published schedule card names the missing SQL file");
has(/لم يتم حفظ أي ملف/, "PDF export refuses an empty list");
has(/المصدر: الجدول المنشور في السحابة/, "PDF export stamps the cloud source inside the PDF");
has(/timFix5StudentPortalHtml\(\)/, "student-portal composition goes through the Fix 5 gate");
has(/renderStudentPublishedSchedule\(\)[\s\S]{0,200}renderAnnouncementsView84\(\)/, "general portal shows group schedule + announcements, no personal sections");
has(/verified\.linkedStudentId[\s\S]{0,80}!== String\(enteredLink/, "direct-link restore compares the cloud link with the entered link");
has(/await initSupabase\(true\)/, "attendance load tries to create the client before reporting offline");
has(/rpcMissing: rpcMissing/, "results loader returns the rpcMissing flag");
has(/ميزة النتائج غير مفعّلة بعد على الخادم/, "results view names the missing SQL file");
has(/q\.replace\(\/ \/g, ""\)\.length < 3/, "name lookup requires 3 letters");
has(/timDpRefresh\(false\)/, "assistant open refreshes the cloud plans");
has(/state\.lectureCloudCache = \[\];/, "sign-out wipes the lecture cloud cache");
has(/timLibWipeAll83\(\)/, "sign-out invokes the IndexedDB library wipe");
has(/tim_returning_links_v1[\s\S]{0,300}KEPT|KEPT[\s\S]{0,300}tim_returning_links_v1/, "sign-out documents the returning-link cache as deliberately kept");
lacks(/localStorage\.removeItem\(["']tim_returning_links_v1["']\)/, "sign-out never removes the returning-link cache");
has(/timFix5LecturesSourceHtml\(\)/, "portal renders the lecture source banner");
has(/timFix5LecturesEmptyHtml\(tabTitle\)/, "portal renders the honest empty state");

section("10. Second-entry acceptance (owner's top priority — static re-verification)");

has(/tim_validate_student_code/, "code is proven server-side (tim_validate_student_code)");
// FIX23 cell 43 (owner overruled Fix 14 same-device): silent restore
// ONLY with device-token / cloud-confirmed trust proof; no proof = code box.
has(/timFix23DeviceRestore23[\s\S]{0,6000}timDeviceTrustValid/, "reopen silently auto-enters only with device/trust proof (Fix 23 cell 43)");
has(/timGateGoogleVisible\(false\)/, "stored code box hides Google");
has(/timOfflineShowBanner/, "offline entry shows the offline banner");
has(/bad-code|bad_code/, "wrong code is refused");
has(/timOfflineEnterAndOpen/, "offline code entry opens the saved page");
has(/timGoogleLinkSelfRpc|timGoogleLinkByCodeRpc/, "link is persisted server-side at link time (self-heal)");

section("11. SQL: tim_student_plans_fix5.sql shape");

function sqlHas(re, msg) { check(msg, re.test(sqlPlans)); }
sqlHas(/create or replace function public\.tim_list_my_doctor_plans\(\s*p_reg_id text,\s*p_code text default null\s*\)/, "defines tim_list_my_doctor_plans(p_reg_id, p_code) with the same signature");
sqlHas(/tim_ann_my_proof\(p_reg_id, p_code\)/, "same proof as Fix 3 (JWT / personal code / staff code)");
sqlHas(/tim_ann_my_scopes\(p_reg_id\)/, "own groups resolved from the cloud roster, never the caller's claim");
sqlHas(/tim_fx1_target_keys\(/, "ANY-key group match (multi-group encoded targets honoured)");
sqlHas(/lower\(coalesce\(btrim\(elem ->> 'targetGroup'\), btrim\(elem ->> 'target_group'\), ''\)\) = 'all'/, "'All' plans pass");
sqlHas(/not \(elem \? 'targetGroup' or elem \? 'target_group'\)/, "legacy plans with no target key pass");
sqlHas(/jsonb_build_object\('ok', false, 'error', 'auth_required'\)/, "unproven caller gets auth_required, never plans");
sqlHas(/grant execute on function public\.tim_list_my_doctor_plans\(text, text\) to anon, authenticated/, "grants re-issued for anon + authenticated");
sqlHas(/tim_doctor_plans/, "reads the doctor plans table");
check("SQL redefines ONLY the plans reader (no other function)",
  (sqlPlans.match(/create or replace function public\./g) || []).length === 1,
  "found " + ((sqlPlans.match(/create or replace function public\./g) || []).length));
check("SQL touches no table and no role gate (function redefine only)",
  sqlPlans.indexOf("create table") === -1 && sqlPlans.indexOf("alter table") === -1 && sqlPlans.indexOf("tim_validate_code(") === -1);
check("SQL header records run order (after Fix 3 + Fix 2 files)",
  sqlPlans.indexOf("tim_announcements_my.sql") !== -1 && sqlPlans.indexOf("tim_fx1_target_multi.sql") !== -1);

// =====================================================================
console.log("\n========================================");
console.log("Fix 5 harness: " + pass + " passed, " + fail + " failed");
if (fail) { console.log("FAILURES:\n- " + failures.join("\n- ")); process.exit(1); }
console.log("ALL CHECKS PASSED");
