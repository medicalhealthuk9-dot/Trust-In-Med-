// =====================================================================
// TRUST IN MED — Phase 2 Fix 9 (missing features) verification
// harness. Self-contained, no dependencies:
// `node rep-fix9.test.js` — exits 0 when every check passes.
// Five layers (same pattern as rep-fix8.test.js):
//   1. Unit tests of the pure helpers, extracted from index.html and
//      evaluated in a vm sandbox with stubbed state/globals.
//   2. Lifecycle simulation on a mock cloud: what's-new inbox shows
//      a new own-group lecture file (and NOT another group's),
//      reminder cards appear/hide with the toggles, the countdown
//      is computed from the published (cloud) exam date, the
//      offline pill flips on online/offline events, the exam-dates
//      loader tells "missing" apart from "offline" and falls back
//      to the saved copy honestly.
//   3. Static wiring tests: the unpublish-scope and plan-delete
//      paths are blocked behind openModal confirms naming the
//      scope/plan; search + filters live on the student portal;
//      the countdown card is on the student + doctor homes; the
//      Admin exam-dates card is rendered in the Users panel; the
//      Fix 8 leftover harness updates are present; nothing from
//      the deliberately-NOT-implemented list (§H) was added.
//   4. SQL shape tests: tim_exam_dates.sql must define the table
//      + the three RPCs (public list, code-proven publish/delete),
//      RLS with no direct policies, and grants. No psql here —
//      SQL is shape-checked only; the parent runs the file in
//      Supabase (and fix9-pglite-test.mjs runs it for real).
//   5. JS syntax check: every inline <script> block in index.html
//      must compile.
// NOTE: there is no live Supabase here, so every cloud answer is a
// fixture. The owner still confirms on a real phone (see the Fix 9
// report's "exact owner device tests").
// =====================================================================
"use strict";
const fs = require("fs");
const path = require("path");
const vm = require("node:vm");

const ROOT = __dirname;
const html = (fs.readFileSync(path.join(ROOT, "index.html"), "utf8") + (fs.existsSync(path.join(ROOT,"tim-app.js"))?fs.readFileSync(path.join(ROOT,"tim-app.js"),"utf8"):""));
const sql = fs.readFileSync(path.join(ROOT, "tim_exam_dates.sql"), "utf8");
const fix5Harness = fs.readFileSync(path.join(ROOT, "student-portal-fix5.test.js"), "utf8");
const fix6Harness = fs.readFileSync(path.join(ROOT, "admin-tools-fix6.test.js"), "utf8");

let pass = 0, fail = 0;
const failures = [];
function check(name, cond, extra) {
  if (cond) { pass++; console.log("  PASS " + name); }
  else { fail++; failures.push(name); console.log("  FAIL " + name + (extra ? " — " + extra : "")); }
}
function section(title) { console.log("\n" + title); }

// ---- extraction helpers --------------------------------------------
function extractFn(src, name) {
  const m = new RegExp("function " + name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "\\s*\\(").exec(src);
  if (!m) throw new Error("function not found: " + name);
  // An `async function` loses its prefix if we slice at "function" —
  // keep it, or the body’s await will not compile.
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
// Load several functions together (so they can call each other) into a
// vm sandbox; `globals` are the stubbed free variables they read.
function loadFns(names, globals) {
  const code = names.map(n => extractFn(html, n)).join("\n") +
    "\nthis.__out = {" + names.join(", ") + "};";
  const sandbox = Object.assign({ console: console }, globals || {});
  vm.createContext(sandbox);
  vm.runInContext(code, sandbox);
  return sandbox.__out;
}

function esc(s) {
  return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
}
function lsStub(store) {
  return {
    getItem: k => (k in store ? store[k] : null),
    setItem: (k, v) => { store[k] = String(v); },
    removeItem: k => { delete store[k]; }
  };
}

async function main() {

// ================= 1. UNIT TESTS =================
section("1. Unit — exam dates (timFix9DaysUntil / timFix9NextExam)");
{
  const f = loadFns(["timFix23ExamDays23", "timFix23ExamDup23", "timFix9DaysUntil", "timFix9NextExam"]);
  const now = Date.parse("2026-12-10T12:00:00");
  check("today -> 0 days", f.timFix9DaysUntil("2026-12-10", now) === 0);
  check("tomorrow -> 1 day", f.timFix9DaysUntil("2026-12-11", now) === 1);
  check("10 days out -> 10", f.timFix9DaysUntil("2026-12-20", now) === 10);
  check("yesterday -> -1", f.timFix9DaysUntil("2026-12-09", now) === -1);
  check("missing / garbage date -> null", f.timFix9DaysUntil("", now) === null && f.timFix9DaysUntil("not-a-date", now) === null);
  const dates = [
    { title: "قديم", exam_date: "2026-12-01" },
    { title: "قريب", exam_date: "2026-12-12" },
    { title: "بعيد", exam_date: "2026-12-25" }
  ];
  const next = f.timFix9NextExam(dates, now);
  check("next exam is the soonest upcoming (past dates drop off)", next && next.exam.title === "قريب" && next.days === 2, JSON.stringify(next));
  check("all past -> null", f.timFix9NextExam([{ title: "x", exam_date: "2026-12-01" }], now) === null);
  check("empty / null list -> null", f.timFix9NextExam([], now) === null && f.timFix9NextExam(null, now) === null);
  check("today's exam counts (days 0)", f.timFix9NextExam([{ title: "اليوم", exam_date: "2026-12-10" }], now).days === 0);
}

section("1b. Unit — what's-new inbox (timFix9WhatsNewItems)");
{
  const f = loadFns(["timFix9WhatsNewItems"]);
  const seen = "2026-12-10T08:00:00Z";
  const lectures = [
    { id: "f1", title: "Pathology L2", subject: "Pathology", doctor_name: "Dr P", created_at: "2026-12-10T09:00:00Z" },
    { id: "f0", title: "قديم", subject: "Anatomy", doctor_name: "Dr Q", created_at: "2026-12-09T09:00:00Z" }
  ];
  const anns = [{ id: "a1", title: "تعميم هام", created_by: "الإدارة", created_at: "2026-12-10T10:00:00Z" }];
  const items = f.timFix9WhatsNewItems(lectures, anns, "2026-12-10T11:00:00Z", seen);
  check("new lecture + new announcement + new schedule = 3 items", items.length === 3, "got " + items.length);
  check("old lecture (before seen) is NOT listed", !items.some(i => i.id === "f0"));
  check("items are newest first", items[0].kind === "schedule" && items[1].kind === "ann" && items[2].kind === "lecture");
  check("nothing new -> empty list", f.timFix9WhatsNewItems(lectures, anns, "2026-12-09T00:00:00Z", "2026-12-10T12:00:00Z").length === 0);
  check("null inputs -> empty, never throws", f.timFix9WhatsNewItems(null, null, null, seen).length === 0);
}

section("1c. Unit — lecture search + filters (timFix9FilterLectures)");
{
  const f = loadFns(["timFix9LectureDiv", "timFix9FilterLectures"]);
  const items = [
    { subject: "Pathology", doctor: "Dr P", topic: "Cell injury", activityType: "Theoretical Lectures", title: "L1" },
    { subject: "Pathology", doctor: "Dr P", topic: "Lab work", activityType: "Practical Lectures", title: "Lab 1" },
    { subject: "Anatomy", doctor: "Dr Q", topic: "Thorax", activityType: "Theoretical Lectures", title: "A1" },
    { subject: "Microbiology", doctor: "Dr R", topic: "Bacteria", activityType: "Practical Lectures", title: "M1" }
  ];
  check("no query/filter -> all 4", f.timFix9FilterLectures(items, "", "all", "all").length === 4);
  check("search by doctor name (Dr Q) -> 1", f.timFix9FilterLectures(items, "dr q", "all", "all").length === 1);
  check("search by subject (pathology) -> 2", f.timFix9FilterLectures(items, "pathology", "all", "all").length === 2);
  check("search by topic (thorax) -> 1", f.timFix9FilterLectures(items, "thorax", "all", "all").length === 1);
  check("search with no match -> 0", f.timFix9FilterLectures(items, "zzz-no-such", "all", "all").length === 0);
  check("type filter theo -> 2", f.timFix9FilterLectures(items, "", "theo", "all").length === 2);
  check("type filter prac -> 2", f.timFix9FilterLectures(items, "", "prac", "all").length === 2);
  check("subject filter Pathology -> 2", f.timFix9FilterLectures(items, "", "all", "Pathology").length === 2);
  check("search + type filter combine (pathology + prac -> 1)", f.timFix9FilterLectures(items, "pathology", "prac", "all").length === 1);
  check("null list -> empty", f.timFix9FilterLectures(null, "x", "all", "all").length === 0);
}

section("1d. Unit — attendance % + 75% warning (timFix9AttPct / timFix9LowAttSubjects)");
{
  const f = loadFns(["timFix9AttPct", "timFix9LowAttSubjects"]);
  check("3 of 4 -> 75% (exactly at the line: NO warning)", f.timFix9AttPct(3, 4) === 75);
  check("2 of 4 -> 50%", f.timFix9AttPct(2, 4) === 50);
  check("0 held -> null (no invented %)", f.timFix9AttPct(0, 0) === null);
  check("rounding: 2 of 3 -> 67%", f.timFix9AttPct(2, 3) === 67);
  const low = f.timFix9LowAttSubjects([
    { subject: "Pathology", present: 3, held: 4 },
    { subject: "Microbiology", present: 2, held: 4 },
    { subject: "Anatomy", present: 0, held: 0 }
  ]);
  check("warning triggers exactly below 75% (Micro 50% only)", low.length === 1 && low[0].subject === "Microbiology" && low[0].pct === 50, JSON.stringify(low));
  check("75% exactly is NOT flagged", f.timFix9LowAttSubjects([{ subject: "X", present: 3, held: 4 }]).length === 0);
  check("74% IS flagged", f.timFix9LowAttSubjects([{ subject: "X", present: 37, held: 50 }]).length === 1);
}

section("1e. Unit — scope label for the unpublish confirm (timFix9ScopeLabel)");
{
  const f = loadFns(["timFix9ScopeLabel"]);
  check("theo-A -> girls", f.timFix9ScopeLabel("theo-A") === "النظري — Group A (البنات)");
  check("theo-B -> boys", f.timFix9ScopeLabel("theo-B") === "النظري — Group B (العيال)");
  check("prac-17 -> المجموعة 17", f.timFix9ScopeLabel("prac-17") === "العملي — المجموعة 17");
  check("all -> الكل", f.timFix9ScopeLabel("all").indexOf("الكل") === 0);
}

// ================= 2. LIFECYCLE =================
section("2a. Lifecycle — countdown card from the (mock) cloud exam dates");
{
  // Dates relative to TODAY (the countdown uses real Date.now()),
  // so this section stays green whatever day it runs.
  // Fix 23 cell 86: countdown days are Asia/Aden calendar days, so the
  // fixture is built from the Aden date, not the test machine's date.
  const isoPlus = days => { const d = new Date(Date.now() + 3 * 3600000); d.setUTCDate(d.getUTCDate() + days); return d.toISOString().slice(0, 10); };
  const state = { data: null, kind: "", loading: false, error: "", loadedAt: 0, offlineSnapshot: false, subjectFilter: "" };
  const g = { timExamDatesState: state, escapeHtml: esc };
  const f = loadFns(["timFix23ExamDays23", "timFix23ExamDup23", "timFix9DaysUntil", "timFix9NextExam", "timFix9ExamCountdownHtml"], g);
  // No dates at all (cloud answered, empty list).
  state.data = []; state.kind = "ok";
  let h = f.timFix9ExamCountdownHtml("");
  check("no dates published -> honest empty (not an invented date)", h.indexOf("لم تُنشر مواعيد اختبارات بعد") !== -1);
  // Future + past dates: countdown is the soonest future one.
  state.data = [
    { id: "1", title: "اختبار قديم", exam_date: isoPlus(-9) },
    { id: "2", title: "اختبار منتصف الفصل", subject: "Pathology", exam_date: isoPlus(10) },
    { id: "3", title: "اختبار بعيد", subject: "Microbiology", exam_date: isoPlus(36) }
  ];
  h = f.timFix9ExamCountdownHtml("");
  check("countdown shows the next exam title + date", h.indexOf("اختبار منتصف الفصل") !== -1 && h.indexOf(isoPlus(10)) !== -1);
  check("countdown shows the day count (بعد 10 يوم)", h.indexOf("بعد 10 يوم") !== -1, h.slice(0, 400));
  check("past exam is NOT the countdown", h.indexOf("اختبار قديم") === -1);
  // Doctor subject filter: Pathology doctor sees his exam; another subject sees none.
  h = f.timFix9ExamCountdownHtml("Pathology");
  check("doctor filter: own subject's exam shown", h.indexOf("اختبار منتصف الفصل") !== -1);
  h = f.timFix9ExamCountdownHtml("Anatomy");
  check("doctor filter: other subject's exam NOT shown", h.indexOf("لم تُنشر مواعيد اختبارات بعد") !== -1);
  // A subject-less exam is batch-wide: every doctor sees it.
  state.data = [{ id: "4", title: "اختبار عام للدفعة", exam_date: isoPlus(5) }];
  h = f.timFix9ExamCountdownHtml("Anatomy");
  check("doctor filter: a subject-less (batch-wide) exam is shown to every doctor", h.indexOf("اختبار عام للدفعة") !== -1);
  // SQL not run yet: honest "not activated" message.
  state.data = null; state.kind = "missing";
  h = f.timFix9ExamCountdownHtml("");
  check("SQL not run -> honest 'not activated' (names tim_exam_dates.sql)", h.indexOf("غير مفعّلة بعد") !== -1 && h.indexOf("tim_exam_dates.sql") !== -1);
  // Offline snapshot: saved copy is labelled as saved.
  state.data = [{ id: "2", title: "اختبار منتصف الفصل", exam_date: isoPlus(10) }];
  state.kind = "ok"; state.offlineSnapshot = true;
  h = f.timFix9ExamCountdownHtml("");
  check("offline snapshot is labelled as a saved copy", h.indexOf("دون اتصال") !== -1 && h.indexOf("محفوظ") !== -1);
}

section("2b. Lifecycle — reminder cards honour the toggles");
{
  // Fix 23 cell 86: countdown days are Asia/Aden calendar days, so the
  // fixture is built from the Aden date, not the test machine's date.
  const isoPlus = days => { const d = new Date(Date.now() + 3 * 3600000); d.setUTCDate(d.getUTCDate() + days); return d.toISOString().slice(0, 10); };
  const state = { data: [{ id: "2", title: "اختبار منتصف الفصل", subject: "Pathology", exam_date: isoPlus(10) }], kind: "ok", loading: false, error: "", loadedAt: Date.now(), offlineSnapshot: false, subjectFilter: "" };
  const tomorrow = [
    { subject: "Pathology", startTime: "08:00", activityType: "Theoretical Lectures" },
    { subject: "Anatomy", startTime: "10:00", activityType: "Practical Lectures" }
  ];
  const base = {
    ui: { role: "Student" },
    extState: { studentProfile: { studentId: "27120034" }, settings: { notifications: { enabled: true, lectureReminders: true, examReminders: true } } },
    window: { __timFix5LecturesSource: "cloud" },
    collectStudentLectures: () => tomorrow,
    formatDisplayTime: t => t,
    escapeHtml: esc,
    timExamDatesState: state
  };
  const f = loadFns(["timFix23ExamDays23", "timFix23ExamDup23", "timFix9DaysUntil", "timFix9NextExam", "timFix9ReminderCardsHtml"], base);
  let h = f.timFix9ReminderCardsHtml();
  check("toggles ON: tomorrow reminder lists both lectures", h.indexOf("محاضرات الغد (2)") !== -1 && h.indexOf("Pathology") !== -1 && h.indexOf("Anatomy") !== -1);
  check("toggles ON: exam reminder names the next exam", h.indexOf("الاختبار القادم") !== -1 && h.indexOf("اختبار منتصف الفصل") !== -1);
  // Lecture toggle OFF: its card hides, a line says it is off.
  base.extState.settings.notifications.lectureReminders = false;
  h = f.timFix9ReminderCardsHtml();
  check("lecture toggle OFF: no tomorrow card, honest 'off' line", h.indexOf("محاضرات الغد") === -1 && h.indexOf("تذكير المحاضرات متوقف") !== -1);
  check("lecture toggle OFF: exam reminder still shows", h.indexOf("الاختبار القادم") !== -1);
  // Exam toggle OFF too.
  base.extState.settings.notifications.examReminders = false;
  h = f.timFix9ReminderCardsHtml();
  check("exam toggle OFF: no exam card, honest 'off' line", h.indexOf("الاختبار القادم") === -1 && h.indexOf("تذكير الاختبارات متوقف") !== -1);
  // Master OFF: no reminder cards at all.
  base.extState.settings.notifications.enabled = false;
  base.extState.settings.notifications.lectureReminders = true;
  base.extState.settings.notifications.examReminders = true;
  h = f.timFix9ReminderCardsHtml();
  check("master toggle OFF: no reminder cards at all", h === "");
  // Non-student: no cards.
  base.ui.role = "Doctor";
  base.extState.settings.notifications.enabled = true;
  h = f.timFix9ReminderCardsHtml();
  check("non-student role: no reminder cards", h === "");
}

section("2c. Lifecycle — what's-new inbox is scoped to the student's own groups");
{
  const store = {};
  const lectures = [
    { id: "own1", title: "Pathology L2", subject: "Pathology", doctor_name: "Dr P", created_at: "2026-12-10T09:00:00Z", target_group: "Practical Group 17" },
    { id: "other1", title: "Anatomy G5", subject: "Anatomy", doctor_name: "Dr Q", created_at: "2026-12-10T09:30:00Z", target_group: "Practical Group 5" },
    { id: "old1", title: "قديم", subject: "Microbiology", doctor_name: "Dr R", created_at: "2026-12-09T09:00:00Z", target_group: "Practical Group 17" }
  ];
  const g = {
    ui: { role: "Student" },
    escapeHtml: esc,
    localStorage: lsStub(store),
    timLfItems: () => lectures,
    // The real timLfOwnGroupItems (Fix 5): only the student's own
    // labels pass. Here the stub mirrors it for group 17 + theo B.
    timLfOwnGroupItems: items => (items || []).filter(x => String(x.target_group || "").indexOf("Practical Group 17") !== -1),
    timAnn84State: { items: [{ id: "a1", title: "تعميم جديد", created_by: "الإدارة", created_at: "2026-12-10T10:00:00Z" }] },
    timLinkedStudentGroups: () => ({ prac: "17", theo: "B" }),
    timFilterScopesForStudent: cache => cache,
    state: { publishedScheduleCache: { publishedAt: "2026-12-10T11:00:00Z" } },
    window: {}
  };
  const f = loadFns(["timFix9SeenAt", "timFix9SetSeenAt", "timFix9WhatsNewItems", "timFix9WhatsNewHtml"], g);
  g.localStorage.setItem("timFix9SeenAt", "2026-12-10T08:00:00Z");
  const h = f.timFix9WhatsNewHtml();
  check("inbox shows the new own-group lecture file", h.indexOf("Pathology L2") !== -1);
  check("inbox shows the new announcement", h.indexOf("تعميم جديد") !== -1);
  check("inbox shows the new published schedule", h.indexOf("جدول جديد منشور") !== -1);
  check("inbox does NOT show another group's file (group 5)", h.indexOf("Anatomy G5") === -1);
  check("inbox does NOT show an old file (before the seen marker)", h.indexOf("قديم") === -1);
  check("inbox shows the unread count badge", h.indexOf("bg-rose-600") !== -1);
  // Mark-all-read: the marker moves to now and the inbox empties.
  f.timFix9SetSeenAt("2026-12-10T12:00:00Z");
  const h2 = f.timFix9WhatsNewHtml();
  check("after mark-all-read: inbox says nothing new", h2.indexOf("لا جديد منذ زيارتك الأخيرة") !== -1);
  // Non-student: no inbox card.
  g.ui.role = "Doctor";
  check("non-student role: no inbox card", f.timFix9WhatsNewHtml() === "");
}

section("2d. Lifecycle — exam-dates loader: missing vs offline vs ok");
{
  const store = {};
  const mk = (rpcImpl) => {
    const state = { data: null, kind: "", loading: false, error: "", loadedAt: 0, offlineSnapshot: false, subjectFilter: "" };
    const g = {
      timExamDatesState: state,
      timLfRpc: rpcImpl,
      localStorage: lsStub(store),
      document: { getElementById: () => null },
      escapeHtml: esc
    };
    const f = loadFns(["timFix23ExamDays23", "timFix23ExamDup23", "timFix9DaysUntil", "timFix9NextExam", "timFix9ExamCountdownHtml", "timFix9ExamDatesCacheSave", "timFix9ExamDatesCacheLoad", "timFix9ExamDatesLoad"], g);
    return { state, f };
  };
  // (a) Cloud answers with dates.
  {
    const { state, f } = mk(async () => ({ ok: true, data: [{ id: "2", title: "اختبار منتصف الفصل", exam_date: "2026-12-20" }] }));
    await f.timFix9ExamDatesLoad(true);
    check("loader ok: data stored + kind ok", state.kind === "ok" && Array.isArray(state.data) && state.data.length === 1);
    check("loader ok: last-good copy cached for offline", JSON.parse(store.timFix9ExamDatesCache || "{}").rows.length === 1);
  }
  // (b) RPC missing (SQL not run yet).
  {
    const { state, f } = mk(async () => ({ ok: false, kind: "missing", error: "Could not find the function public.tim_list_exam_dates" }));
    await f.timFix9ExamDatesLoad(true);
    check("loader missing: kind is 'missing' (not 'offline')", state.kind === "missing");
  }
  // (c) Offline with a saved copy: the saved dates show, labelled.
  {
    const { state, f } = mk(async () => ({ ok: false, kind: "offline", error: "timeout" }));
    await f.timFix9ExamDatesLoad(true);
    check("loader offline: falls back to the saved copy", Array.isArray(state.data) && state.data.length === 1 && state.offlineSnapshot === true);
  }
  // (d) Offline with NO saved copy: no invented dates.
  {
    delete store.timFix9ExamDatesCache;
    const { state, f } = mk(async () => ({ ok: false, kind: "offline", error: "timeout" }));
    await f.timFix9ExamDatesLoad(true);
    check("loader offline + no cache: data stays null (nothing invented)", state.data === null && state.kind === "offline");
  }
}

section("2e. Lifecycle — exam-date publish/delete prove the code first");
{
  const calls = [];
  const state = { data: [{ id: "2", title: "اختبار منتصف الفصل", exam_date: "2026-12-20" }], kind: "ok", loading: false, error: "", loadedAt: Date.now(), offlineSnapshot: false, subjectFilter: "" };
  let code = null;
  const g = {
    timExamDatesState: state,
    timGetAnySessionCode: () => code,
    timLfRpc: async (name, args) => {
      calls.push({ name, args });
      if (name === "tim_publish_exam_date") { state.data.push({ id: "9", title: args.p_title, exam_date: args.p_exam_date, subject: args.p_subject }); return { ok: true, data: { ok: true, id: "9" } }; }
      if (name === "tim_delete_exam_date") { state.data = state.data.filter(d => String(d.id) !== String(args.p_id)); return { ok: true, data: { ok: true } }; }
      // Fix 23 cell 86: publish/delete verify by cloud read-back, so the
      // list mock must reflect the write (as the real cloud would).
      if (name === "tim_list_exam_dates") return { ok: true, data: state.data.slice() };
      return { ok: false, kind: "missing", error: "?" };
    },
    localStorage: lsStub({}),
    document: { getElementById: () => null },
    escapeHtml: esc
  };
  const f = loadFns(["timFix23ExamDays23", "timFix23ExamDup23", "timFix9DaysUntil", "timFix9NextExam", "timFix9ExamCountdownHtml", "timFix9ExamDatesCacheSave", "timFix9ExamDatesCacheLoad", "timFix9ExamDatesLoad", "timFix9ExamDatePublish", "timFix9ExamDateDelete"], g);
  let r = await f.timFix9ExamDatePublish("اختبار", "2026-12-25", "", "");
  check("publish without a session code is refused (locked)", r.ok === false && r.kind === "locked");
  code = "ADMIN-CODE";
  r = await f.timFix9ExamDatePublish("اختبار جديد", "2026-12-25", "Pathology", "");
  check("publish with a code calls the RPC with the code + fields", r.ok === true && calls.some(c => c.name === "tim_publish_exam_date" && c.args.p_code === "ADMIN-CODE" && c.args.p_title === "اختبار جديد" && c.args.p_exam_date === "2026-12-25"));
  check("publish re-reads the list afterwards (cloud-first)", calls.some(c => c.name === "tim_list_exam_dates"));
  r = await f.timFix9ExamDateDelete("2");
  check("delete with a code calls the RPC with the code + id", r.ok === true && calls.some(c => c.name === "tim_delete_exam_date" && c.args.p_code === "ADMIN-CODE" && c.args.p_id === "2"));
}

section("2f. Lifecycle — online/offline pill flips and never lies");
{
  const pill = { textContent: "", className: "" };
  const g = {
    document: { getElementById: id => (id === "tim-net-pill" ? pill : null) },
    navigator: { onLine: true }
  };
  const f = loadFns(["timFix9NetPillUpdate"], g);
  f.timFix9NetPillUpdate();
  check("online: pill says متصل", pill.textContent.indexOf("متصل") !== -1 && pill.textContent.indexOf("دون اتصال") === -1);
  g.navigator.onLine = false;
  f.timFix9NetPillUpdate();
  check("offline: pill says دون اتصال + نسخة محفوظة (never claims online)", pill.textContent.indexOf("دون اتصال") !== -1 && pill.textContent.indexOf("متصل") === -1);
  g.navigator.onLine = true;
  f.timFix9NetPillUpdate();
  check("back online: pill says متصل again", pill.textContent.indexOf("متصل") !== -1);
}

// ================= 3. STATIC WIRING =================
section("3. Static wiring — the 8 gaps are closed in the code");
{
  // G1: pill element + listeners.
  check("header pill element exists", html.indexOf('id="tim-net-pill"') !== -1);
  check("online/offline listeners are registered (none existed before Fix 9)", html.indexOf('window.addEventListener("online"') !== -1 && html.indexOf('window.addEventListener("offline"') !== -1);
  check("pill is refreshed on every renderApp", html.indexOf("timFix9NetInit(); timFix9NetPillUpdate();") !== -1);
  // E1: single-scope unpublish is behind a confirm naming the scope.
  const unpubRegion = html.slice(html.indexOf('#all-pub-unpublish'), html.indexOf("FIX 6 (audit #18): bulk unpublish"));
  check("E1: unpublish-scope handler opens a confirm first", unpubRegion.indexOf("openModal(") !== -1 && unpubRegion.indexOf("openModal(") < unpubRegion.indexOf("timUnpublishScope(id)"));
  check("E1: confirm names the exact scope label", unpubRegion.indexOf("timFix9ScopeLabel(scope)") !== -1);
  check("E1: confirm says the schedule disappears from that scope's portals", unpubRegion.indexOf("فيختفي من بوابات طلاب هذا النطاق") !== -1);
  // E2: plan delete is behind a confirm naming the plan + file.
  const delRegion = html.slice(html.indexOf("[data-dp-del]"), html.indexOf("timLfDeleteLocalTwinFromCloud(_pdfId)"));
  check("E2: plan-delete handler opens a confirm first", delRegion.indexOf("openModal(") !== -1 && delRegion.indexOf("openModal(") < delRegion.indexOf("extState.doctorTomorrowPlans = extState.doctorTomorrowPlans.filter"));
  check("E2: confirm names the plan and warns the attached file goes too", delRegion.indexOf("سيُحذف نهائياً") !== -1 && delRegion.indexOf("سيُحذف أيضاً من السحابة") !== -1);
  // B1+B3: search + filters on the student portal.
  check("B1: search input lives on the student portal", html.indexOf('id="tim-fix9-lec-search"') !== -1);
  check("B3: type + subject filters live on the student portal", html.indexOf('id="tim-fix9-lec-type"') !== -1 && html.indexOf('id="tim-fix9-lec-subject"') !== -1);
  check("B1: typing never rebuilds the view (§86 pattern: debounced transplant)", html.indexOf("timFix9LecSearchRefresh") !== -1 && html.indexOf("setTimeout(timFix9LecSearchRefresh, 150)") !== -1);
  check("B1: empty search result says so honestly (own group only)", html.indexOf("لا توجد محاضرات مطابقة لبحثك أو الفلتر في مجموعتك") !== -1);
  // A2/A3/A5: student home cards.
  check("A2+A3+A5: student home renders the Fix 9 cards", html.indexOf("timFix9StudentHomeCardsHtml()") !== -1 && html.indexOf("${timFix9StudentHomeCardsHtml()}") !== -1);
  check("A2: inbox has a mark-all-read button", html.indexOf('id="tim-fix9-mark-read"') !== -1);
  check("A3: reminder cards read the saved notification toggles", html.indexOf("extState.settings.notifications") !== -1 && html.indexOf("timFix9ReminderCardsHtml") !== -1);
  check("A5: countdown card is on the student home", html.indexOf("timFix9ExamCountdownHtml") !== -1);
  check("A5: countdown card is on the doctor home (subject-filtered)", html.indexOf("timFix9DoctorCountdownHtml()") !== -1);
  check("A5: Admin exam-dates card is rendered in the Users panel", html.indexOf("timExamDatesCardHtml()}") !== -1);
  check("A5: exam-date delete confirms naming the exam + date", html.indexOf("data-tim-examdate-del") !== -1 && html.indexOf("سيُحذف نهائياً من السحابة موعد الاختبار") !== -1);
  // C1: attendance % + warning in the summary.
  check("C1: summary shows a % per subject", html.indexOf("attPctBySubj9") !== -1);
  check("C1: below-75% warning names the subject + the 75% rule", html.indexOf("أقل من 75%") !== -1 && html.indexOf("lowAtt9") !== -1);
  // A5: loader uses the new RPCs, code-proven writes.
  check("A5: loader lists via tim_list_exam_dates", html.indexOf('"tim_list_exam_dates"') !== -1);
  check("A5: publish/delete prove the session code", html.indexOf('"tim_publish_exam_date"') !== -1 && html.indexOf('"tim_delete_exam_date"') !== -1);
  // Fix 8 leftovers are in this push's manifest (harness files updated).
  check("Fix 8 leftover: fix5 harness loads timGenderNorm + timTheoLetterFor", fix5Harness.indexOf('"timGenderNorm", "timTheoLetterFor"') !== -1);
  check("Fix 8 leftover: fix6 harness has a theo-letter unit section", fix6Harness.indexOf('timTheoLetterFor') !== -1 && fix6Harness.indexOf('1b. Fix 8 theo letter') !== -1);
  check("Fix 8 leftover: fix6 kill-switch assertion uses the NEW wording", fix6Harness.indexOf("هذا هو مفتاح إيقاف تحضير المندوب") !== -1 && fix6Harness.indexOf("لإيقاف المندوب نهائياً") === -1);
  // Deliberately NOT implemented (§H): no new Fix 9 feature of those kinds.
  const fix9Names = (html.match(/timFix9[A-Za-z]+/g) || []).filter((v, i, a) => a.indexOf(v) === i).sort();
  const allowedFix9 = ["timFix9AttPct", "timFix9DaysUntil", "timFix9DoctorCountdownHtml", "timFix9ExamCountdownHtml", "timFix9ExamDateDelete", "timFix9ExamDatePublish", "timFix9ExamDatesCache", "timFix9ExamDatesCacheLoad", "timFix9ExamDatesCacheSave", "timFix9ExamDatesLoad", "timFix9FilterLectures", "timFix9LecSearchFullRender", "timFix9LecSearchInput", "timFix9LecSearchRefresh", "timFix9LecSearchTimer", "timFix9LectureDiv", "timFix9LowAttSubjects", "timFix9NetInit", "timFix9NetInitDone", "timFix9NetPillUpdate", "timFix9NextExam", "timFix9ReminderCardsHtml", "timFix9ScopeLabel", "timFix9SeenAt", "timFix9SetSeenAt", "timFix9StudentHomeCardsHtml", "timFix9WhatsNewHtml", "timFix9WhatsNewItems"];
  check("§H: no Fix 9 identifier outside the 8 approved gaps (no chat/GPA/dark-mode/push)", JSON.stringify(fix9Names) === JSON.stringify(allowedFix9.sort()), "got " + fix9Names.join(", "));
  check("§H: Fix 9 adds no push/SMS/FCM/chat/GPA/dark-mode code", !/timFix9[A-Za-z]*(Push|Sms|Fcm|Chat|Gpa|Dark)/.test(html) && !/firebase\.messaging|sendSms|twilio/i.test(html));
}

// ================= 4. SQL SHAPE =================
section("4. SQL shape — tim_exam_dates.sql");
{
  check("table tim_exam_dates defined (title, subject, exam_date, notes)", sql.indexOf("create table if not exists public.tim_exam_dates") !== -1 && sql.indexOf("exam_date       date not null") !== -1);
  check("RLS enabled, no direct policies (RPC-only access)", sql.indexOf("enable row level security") !== -1 && !/create policy/i.test(sql));
  check("tim_list_exam_dates: public read, no code argument", sql.indexOf("create or replace function public.tim_list_exam_dates()") !== -1);
  check("tim_publish_exam_date: Admin/Super Admin code gate", sql.indexOf("create or replace function public.tim_publish_exam_date(") !== -1 && sql.indexOf("v_role not in ('Admin', 'Super Admin')") !== -1);
  check("tim_delete_exam_date: Admin/Super Admin code gate", sql.indexOf("create or replace function public.tim_delete_exam_date(") !== -1);
  check("publish/delete prove the code via tim_validate_code", (sql.match(/tim_validate_code\(trim\(p_code\)\)/g) || []).length >= 2);
  check("grants for all three RPCs (anon + authenticated)", sql.indexOf("grant execute on function public.tim_list_exam_dates()") !== -1 && sql.indexOf("grant execute on function public.tim_publish_exam_date(text, text, date, text, text)") !== -1 && sql.indexOf("grant execute on function public.tim_delete_exam_date(text, uuid)") !== -1);
  check("list is soonest-first (exam_date asc)", sql.indexOf("order by exam_date asc") !== -1);
  check("run order documented (#19, after Fix 8's #18)", sql.indexOf("#19") !== -1 && sql.indexOf("tim_rep_attendance_fix8.sql") !== -1);
  check("nothing destructive: no DROP TABLE / TRUNCATE / unguarded mass delete (the only DELETE is the by-id one inside tim_delete_exam_date)", !/\bdrop\s+table\b/i.test(sql) && !/\btruncate\b/i.test(sql) && sql.indexOf("delete from public.tim_exam_dates where id = p_id;") !== -1 && (sql.match(/delete from public\.tim_exam_dates/g) || []).length === 1);
  check("no other new SQL needed: only this file defines Fix 9 tables", (sql.match(/create table/g) || []).length === 1);
}

// ================= 5. JS SYNTAX =================
section("5. JS syntax — every inline <script> block in index.html compiles");
{
  const blocks = [];
  const re = /<script([^>]*)>([\s\S]*?)<\/script>/gi;
  let m;
  while ((m = re.exec(html)) !== null) {
    const type = /type\s*=\s*["']([^"']+)["']/.exec(m[1]);
    if (type && !/javascript|ecmascript|module/.test(type[1])) continue; // JSON-LD etc. is not JS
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
}

console.log("\n========================================");
console.log("PASS " + pass + "  FAIL " + fail);
if (fail) { console.log("Failures:\n- " + failures.join("\n- ")); process.exit(1); }
console.log("FIX 9 HARNESS: ALL GREEN");

}

main().catch(e => { console.error(e); process.exit(1); });
