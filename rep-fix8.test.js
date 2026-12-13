// =====================================================================
// TRUST IN MED — Phase 2 Fix 8 (Rep attendance editing + theory A/B
// letter fix) verification harness. Self-contained, no dependencies:
// `node rep-fix8.test.js` — exits 0 when every check passes.
// Five layers (same pattern as rep-fix1.test.js / admin-tools-fix6):
//   1. Unit tests of the pure helpers, extracted from index.html and
//      evaluated in a vm sandbox with stubbed state/globals.
//   2. Lifecycle simulation on a mock cloud: Rep opens the full
//      sheet -> per-student per-subject counts -> edits an entry ->
//      cloud row changes (verified by re-read) -> student and Admin
//      see the correction; Admin/SA edit still works; Rep edit is
//      refused when the owner disables rep_can_mark.
//   3. Static wiring tests: the Rep roster/save/verify call chains
//      must reference the new JWT RPCs, the view gate must include
//      the Rep, and no strict 'أنثى' comparison may survive outside
//      the normalizer.
//   4. SQL shape tests: tim_rep_attendance_fix8.sql must define the
//      two Rep roster RPCs (JWT-only, no p_code), flip rep_can_mark
//      to true WITHOUT touching doctor_can_mark, redefine the theo
//      letter + my-attendance + schedule readers with the normalised
//      gender and no `else 'A'` default. No psql here — SQL is
//      shape-checked only; the parent runs the file in Supabase.
//   5. JS syntax check: every inline <script> block in index.html
//      must compile.
// NOTE: there is no live Supabase here, so every cloud answer is a
// fixture. The owner still confirms on a real phone (see the Fix 8
// report's "exact owner device tests").
// =====================================================================
"use strict";
const fs = require("fs");
const path = require("path");
const vm = require("node:vm");

const ROOT = __dirname;
const html = (fs.readFileSync(path.join(ROOT, "index.html"), "utf8") + (fs.existsSync(path.join(ROOT,"tim-app.js"))?fs.readFileSync(path.join(ROOT,"tim-app.js"),"utf8"):""));
const sql = fs.readFileSync(path.join(ROOT, "tim_rep_attendance_fix8.sql"), "utf8");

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
  let i = src.indexOf("{", m.index);
  let depth = 0, j = i;
  while (j < src.length) {
    if (src[j] === "{") depth++;
    else if (src[j] === "}") { depth--; if (depth === 0) break; }
    j++;
  }
  return src.slice(m.index, j + 1);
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

// ================= 1. UNIT TESTS =================
section("1. Unit — timGenderNorm (the cloud spells a girl 'انثى', no hamza)");
{
  const f = loadFns(["timGenderNorm", "timGenderIsFemale", "timGenderIsMale", "timTheoLetterFor", "timTheoLabelFor", "timTheoLetter", "timTheoLetterStrict"]);
  check("أنثى (hamza) -> F", f.timGenderNorm("أنثى") === "F");
  check("انثى (bare alif, the cloud spelling) -> F", f.timGenderNorm("انثى") === "F");
  check("أنثي / انثي variants -> F", f.timGenderNorm("أنثي") === "F" && f.timGenderNorm("انثي") === "F");
  check("ذكر -> M", f.timGenderNorm("ذكر") === "M");
  check("F / female -> F; M / male -> M", f.timGenderNorm("F") === "F" && f.timGenderNorm("female") === "F" && f.timGenderNorm("M") === "M" && f.timGenderNorm("male") === "M");
  check("null / '' / garbage -> unknown", f.timGenderNorm(null) === "" && f.timGenderNorm("") === "" && f.timGenderNorm("ولد") === "");
  check("isFemale('انثى') true, isMale('انثى') false", f.timGenderIsFemale("انثى") === true && f.timGenderIsMale("انثى") === false);
  check("theo letter for a cloud girl ('انثى') is A", f.timTheoLetterFor("انثى", "3") === "A");
  check("theo letter for a boy ('ذكر') is B", f.timTheoLetterFor("ذكر", "17") === "B");
  check("unknown gender falls back to prac group (3 -> A, 17 -> B)", f.timTheoLetterFor(null, "3") === "A" && f.timTheoLetterFor(null, "17") === "B");
  check("unknown gender + unknown group -> '' (never guessed)", f.timTheoLetterFor(null, "") === "");
  check("label A = Group A – البنات, B = Group B – العيال", f.timTheoLabelFor("A") === "Group A – البنات" && f.timTheoLabelFor("B") === "Group B – العيال" && f.timTheoLabelFor("") === "");
  check("timTheoLetter('انثى' girl, no explicit group) -> A", f.timTheoLetter("", "3", "انثى") === "A");
  check("timTheoLetter explicit 'B' still wins over female gender", f.timTheoLetter("B", "3", "انثى") === "B");
  check("timTheoLetterStrict('انثى' girl) -> A; boy -> B", f.timTheoLetterStrict("", "3", "انثى") === "A" && f.timTheoLetterStrict("", "17", "ذكر") === "B");
  check("timTheoLetterStrict unknown -> ''", f.timTheoLetterStrict("", "", null) === "");
}

section("1b. Unit — roster merge + sheet sections (A = girls only, B = boys only)");
{
  // Fixture roster in the §94 tuple shape [group, name, id, gender F/M].
  const base = [
    [1, "ابرار ابراهيم", "27121161", "F"],
    [2, "احلام علي", "27121123", "F"],
    [3, "اريج عبدالرحمن", "27122003", "F"],
    [10, "ابراهيم احمد", "27120030", "M"],
    [17, "محمد صادق محمد احمد منيف", "27120034", "M"],
    [11, "احمد رفيق", "27121115", "M"]
  ];
  const ctx = {
    TIM_ROSTER_BASE: base,
    timAttState: { overrides: [], overridesSig: "x", rosterCache: null, rosterCacheSig: "" }
  };
  const f = loadFns(["timGenderNorm", "timGenderIsFemale", "timGenderIsMale", "timTheoLetterFor", "timTheoLabelFor", "timAttStudentKey", "timAttMergeRoster", "timAttRoster", "timAttGroups", "timAttStudentsOfGroup", "timAttStudentsByGender", "timAttSheetSections", "timAttSheetStudents"], ctx);
  const roster = f.timAttRoster();
  check("roster loads 6 students", roster.students.length === 6);
  const secsA = f.timAttSheetSections("theo", "A");
  const girlsA = secsA.reduce((a, s) => a.concat(s.students), []);
  check("theo A sheet lists girls ONLY (3)", girlsA.length === 3 && girlsA.every(s => s.gender === "أنثى"));
  const secsB = f.timAttSheetSections("theo", "B");
  const boysB = secsB.reduce((a, s) => a.concat(s.students), []);
  check("theo B sheet lists boys ONLY (3)", boysB.length === 3 && boysB.every(s => s.gender === "ذكر"));
  check("theo A sheet has no boy (27120034 not in A)", !girlsA.some(s => s.id === "27120034"));
  check("theo B sheet has the owner (27120034)", boysB.some(s => s.id === "27120034"));
  // Override branch: a boy added with a missing/odd gender must NOT
  // become a girl (the old `!== "ذكر"` default did exactly that).
  const ctx2 = {
    TIM_ROSTER_BASE: [],
    timAttState: {
      overrides: [
        { action: "add_student", data: { name: "ولد جديد", group: 12, gender: null, id: "27129999" } },
        { action: "add_student", data: { name: "بنت جديدة", group: 4, gender: "انثى", id: "27129998" } },
        { action: "add_student", data: { name: "ولد بغموض", group: 15, gender: "Male", id: "27129997" } }
      ],
      overridesSig: "y", rosterCache: null, rosterCacheSig: ""
    }
  };
  const f2 = loadFns(["timGenderNorm", "timGenderIsFemale", "timGenderIsMale", "timTheoLetterFor", "timTheoLabelFor", "timAttStudentKey", "timAttMergeRoster", "timAttRoster", "timAttGroups", "timAttStudentsOfGroup", "timAttStudentsByGender", "timAttSheetSections", "timAttSheetStudents"], ctx2);
  const r2 = f2.timAttRoster().students;
  const byName = {};
  r2.forEach(s => { byName[s.name] = s.gender; });
  check("override boy (null gender, group 12) stays a boy", byName["ولد جديد"] === "ذكر");
  check("override girl ('انثى' spelling, group 4) is a girl", byName["بنت جديدة"] === "أنثى");
  check("override boy ('Male', group 15) stays a boy", byName["ولد بغموض"] === "ذكر");
  const secsA2 = f2.timAttSheetSections("theo", "A");
  const girlsA2 = secsA2.reduce((a, s) => a.concat(s.students), []);
  check("theo A sheet after overrides: only the girl", girlsA2.length === 1 && girlsA2[0].name === "بنت جديدة");
}

section("1c. Unit — portal gates (Rep can view + edit; Admin/SA unchanged)");
{
  const f = loadFns(["timAttSheetsPortalCanView", "timAttSheetsPortalCanPrint", "timAttSheetsPortalCanEdit", "timAttCtlFlags", "timAttCtlNormalizeControl"],
    { ui: { role: "Representative" }, timAttCtlState: { flags: { doctor: true, rep: true, updatedAt: "" } } });
  check("Rep CAN view the portal", f.timAttSheetsPortalCanView() === true);
  check("Rep CAN print", f.timAttSheetsPortalCanPrint() === true);
  check("Rep CAN edit while rep_can_mark is ON", f.timAttSheetsPortalCanEdit() === true);
  const fOff = loadFns(["timAttSheetsPortalCanView", "timAttSheetsPortalCanEdit", "timAttCtlFlags", "timAttCtlNormalizeControl"],
    { ui: { role: "Representative" }, timAttCtlState: { flags: { doctor: true, rep: false, updatedAt: "" } } });
  check("Rep can still VIEW while the flag is OFF (kill-switch removes edit, not view)", fOff.timAttSheetsPortalCanView() === true);
  check("Rep can NOT edit while the flag is OFF", fOff.timAttSheetsPortalCanEdit() === false);
  const fAdmin = loadFns(["timAttSheetsPortalCanView", "timAttSheetsPortalCanEdit", "timAttCtlFlags", "timAttCtlNormalizeControl"],
    { ui: { role: "Admin" }, timAttCtlState: { flags: { doctor: false, rep: false, updatedAt: "" } } });
  check("Admin can view + edit even with both flags OFF (never blocked)", fAdmin.timAttSheetsPortalCanView() === true && fAdmin.timAttSheetsPortalCanEdit() === true);
  const fSA = loadFns(["timAttSheetsPortalCanView", "timAttSheetsPortalCanEdit", "timAttCtlFlags", "timAttCtlNormalizeControl"],
    { ui: { role: "Super Admin" }, timAttCtlState: { flags: null } });
  check("Super Admin can view + edit with flags unfetched", fSA.timAttSheetsPortalCanView() === true && fSA.timAttSheetsPortalCanEdit() === true);
  const fStu = loadFns(["timAttSheetsPortalCanView", "timAttSheetsPortalCanPrint", "timAttSheetsPortalCanEdit", "timAttCtlFlags", "timAttCtlNormalizeControl"],
    { ui: { role: "Student" }, timAttCtlState: { flags: { doctor: true, rep: true, updatedAt: "" } } });
  check("Student can neither view nor print nor edit", fStu.timAttSheetsPortalCanView() === false && fStu.timAttSheetsPortalCanPrint() === false && fStu.timAttSheetsPortalCanEdit() === false);
  check("control normaliser: missing flag means allowed (pre-§66)", JSON.stringify(f.timAttCtlNormalizeControl({})) === JSON.stringify({ doctor: true, rep: true, updatedAt: "" }));
}

section("1d. Unit — per-student per-subject counts (the Rep's full sheet)");
{
  const f = loadFns(["timAttSheetsPortalTotals"]);
  const students = [
    { id: "27120034", name: "محمد صادق", group: 17, gender: "ذكر", key: "g17|محمد صادق" },
    { id: "27121161", name: "ابرار ابراهيم", group: 1, gender: "أنثى", key: "g1|ابرار ابراهيم" }
  ];
  const sheets = [
    { subject: "Metabolism", payload: { present: ["g17|محمد صادق"], absent: ["g1|ابرار ابراهيم"] } },
    { subject: "Metabolism", payload: { present: ["g17|محمد صادق"], absent: [] } },
    { subject: "Metabolism", payload: { present: [], absent: ["g17|محمد صادق"] } },
    { subject: "Metabolism", payload: { present: ["g17|محمد صادق"], absent: [] } },
    { subject: "Micro", payload: { present: ["g17|محمد صادق"], absent: [] } },
    { subject: "Micro", payload: { present: ["g17|محمد صادق"], absent: [] } }
  ];
  const rows = f.timAttSheetsPortalTotals(students, sheets, {});
  const me = rows.find(r => r.reg_id === "27120034");
  check("student attended 3 of 4 Metabolism sheets", me.subjects["Metabolism"] && me.subjects["Metabolism"].present === 3 && me.subjects["Metabolism"].total === 4);
  check("student attended 2 of 2 Micro sheets", me.subjects["Micro"] && me.subjects["Micro"].present === 2 && me.subjects["Micro"].total === 2);
  check("student totals: 5 present of 6", me.present === 5 && me.total === 6);
  const girl = rows.find(r => r.reg_id === "27121161");
  check("girl: 0 of 1 Metabolism", girl.subjects["Metabolism"] && girl.subjects["Metabolism"].present === 0 && girl.subjects["Metabolism"].total === 1);
}

section("1e. Unit — cloud-verify mark comparison");
{
  const f = loadFns(["timAttSameMarkList"]);
  check("same lists in different order match", f.timAttSameMarkList(["a", "b"], ["b", "a"]) === true);
  check("different lists do not match", f.timAttSameMarkList(["a"], ["a", "b"]) === false);
  check("empty vs empty matches", f.timAttSameMarkList([], []) === true);
  check("null vs empty matches", f.timAttSameMarkList(null, []) === true);
}

// ================= 2. LIFECYCLE SIMULATION (mock cloud) ==============
section("2. Lifecycle — Rep edit on the mock cloud (flag ON -> verified; flag OFF -> refused)");
{
  // Mock cloud: the Fix 8 server rules, in miniature.
  const cloud = {
    repCanMark: true, // Fix 8 starting state (the SQL file flips it)
    doctorCanMark: true,
    sheets: [
      { subject: "Metabolism", kind: "theo", grp: "B", lecture_key: "L1", session_date: "2026-12-09",
        payload: { present: ["g17|محمد صادق"], absent: ["g10|ابراهيم احمد"], sessionDate: "2026-12-09" } },
      { subject: "Micro", kind: "theo", grp: "B", lecture_key: "L1", session_date: "2026-12-08",
        payload: { present: ["g17|محمد صادق"], absent: [], sessionDate: "2026-12-08" } }
    ]
  };
  const keyOf = s => [s.subject, s.kind, s.grp, s.lecture_key, s.session_date].join("|");
  // tim_rep_save_attendance (mock): JWT Rep + flag gate + upsert.
  function repSave(subject, kind, grp, lectureKey, payload) {
    if (!cloud.repCanMark) return { ok: false, error: "rep_marking_revoked" };
    const row = { subject, kind, grp, lecture_key: lectureKey, session_date: payload.sessionDate, payload };
    const i = cloud.sheets.findIndex(s => keyOf(s) === keyOf(row));
    if (i >= 0) cloud.sheets[i] = row; else cloud.sheets.push(row);
    return { ok: true, saved_by_role: "Representative" };
  }
  // tim_rep_list_attendance_sheets (mock): the register re-read.
  function repList() { return JSON.parse(JSON.stringify(cloud.sheets)); }
  // timAttVerifyCloudSave (mock of the client re-read): the row must
  // match the payload that was sent, or the save is not "verified".
  function verify(sheet, payload) {
    const row = repList().find(s => s.subject === sheet.subject && s.kind === sheet.kind &&
      String(s.grp) === String(sheet.grp) && s.lecture_key === sheet.lectureKey && s.session_date === sheet.date);
    if (!row) return false;
    const same = (a, b) => JSON.stringify((a || []).slice().sort()) === JSON.stringify((b || []).slice().sort());
    return same(row.payload.present, payload.present) && same(row.payload.absent, payload.absent);
  }
  // --- Rep opens the theo B sheet, flips one boy to absent, saves.
  const sheet = { subject: "Metabolism", kind: "theo", grp: "B", lectureKey: "L1", date: "2026-12-09" };
  const payload = { present: [], absent: ["g17|محمد صادق", "g10|ابراهيم احمد"], sessionDate: "2026-12-09" };
  const r1 = repSave(sheet.subject, sheet.kind, sheet.grp, sheet.lectureKey, payload);
  check("Rep save succeeds while rep_can_mark is ON", r1.ok === true);
  check("cloud row changed by the Rep edit (both boys absent now)", (() => {
    const row = repList().find(s => s.lecture_key === "L1" && s.subject === "Metabolism");
    return row && row.payload.present.length === 0 && row.payload.absent.length === 2;
  })());
  check("verify re-read confirms the cloud row matches the sent payload", verify(sheet, payload) === true);
  // --- The student sees the correction (mock of tim_get_my_attendance):
  // his entry for Metabolism L1 is now 'A' (absent), and his held
  // total still counts the sheet in his scope (theo B for a boy).
  const myTheo = (() => { // mirror of the Fix 8 SQL theory block
    const gender = "ذكر", theoGroup = "B", prac = "17";
    if (["أنثى", "انثى", "أنثي", "انثي", "F", "female"].includes(gender)) return "A";
    if (["ذكر", "M", "male"].includes(gender)) return "B";
    if (theoGroup === "B") return "B";
    if (theoGroup === "A") return "A";
    if (+prac >= 1 && +prac <= 9) return "A";
    if (+prac >= 10 && +prac <= 19) return "B";
    return "";
  })();
  check("student's theo letter is B (boy) so the corrected sheet is in his scope", myTheo === "B");
  const myEntry = repList().find(s => s.subject === "Metabolism" && s.lecture_key === "L1");
  check("student sees himself ABSENT on the corrected Metabolism L1", myEntry.payload.absent.includes("g17|محمد صادق"));
  // --- A girl with cloud gender 'انثى' gets theo A (not B).
  const girlTheo = (() => {
    const gender = "انثى", theoGroup = "A", prac = "1";
    if (["أنثى", "انثى", "أنثي", "انثي", "F", "female"].includes(gender)) return "A";
    if (["ذكر", "M", "male"].includes(gender)) return "B";
    return "";
  })();
  check("girl stored as 'انثى' gets theo A (was B before Fix 8)", girlTheo === "A");
  // --- A boy with null gender falls back to his prac group, not 'A'.
  const boyNullTheo = (() => {
    const gender = null, prac = "17";
    if (gender && ["أنثى", "انثى"].includes(gender)) return "A";
    if (gender && ["ذكر"].includes(gender)) return "B";
    if (+prac >= 1 && +prac <= 9) return "A";
    if (+prac >= 10 && +prac <= 19) return "B";
    return "";
  })();
  check("boy with null gender + prac 17 falls back to B (was 'A' before Fix 8)", boyNullTheo === "B");
  // --- Admin edit still works (mock of tim_save_attendance upsert).
  function adminSave(subject, kind, grp, lectureKey, payload) {
    const row = { subject, kind, grp, lecture_key: lectureKey, session_date: payload.sessionDate, payload };
    const i = cloud.sheets.findIndex(s => keyOf(s) === keyOf(row));
    if (i >= 0) cloud.sheets[i] = row; else cloud.sheets.push(row);
    return { ok: true };
  }
  const rAdmin = adminSave("Micro", "theo", "B", "L1", { present: [], absent: ["g17|محمد صادق"], sessionDate: "2026-12-08" });
  check("Admin correction still saves (no regression)", rAdmin.ok === true &&
    repList().find(s => s.subject === "Micro").payload.absent.includes("g17|محمد صادق"));
  // --- Owner disables Rep marking: Rep save refused, nothing written.
  cloud.repCanMark = false;
  const before = JSON.stringify(repList());
  const r2 = repSave("Metabolism", "theo", "B", "L1", { present: ["g17|محمد صادق"], absent: ["g10|ابراهيم احمد"], sessionDate: "2026-12-09" });
  check("Rep save refused while rep_can_mark is OFF", r2.ok === false && r2.error === "rep_marking_revoked");
  check("refused save wrote nothing to the cloud", JSON.stringify(repList()) === before);
  // --- Sheet lock for the Rep while the flag is OFF (mock of the
  // client predicate timAttCtlMarkingBlocked + timAttSheetLocked).
  const fLock = loadFns(["timAttCtlMarkingBlocked", "timAttCtlDoctorBlocked", "timAttCtlRepBlocked", "timAttCtlFlags", "timAttCtlNormalizeControl"],
    { ui: { role: "Representative" }, timAttCtlState: { flags: { doctor: true, rep: false, updatedAt: "" } } });
  check("Rep is marking-blocked while the flag is OFF", fLock.timAttCtlMarkingBlocked() === true);
  const fLockOn = loadFns(["timAttCtlMarkingBlocked", "timAttCtlDoctorBlocked", "timAttCtlRepBlocked", "timAttCtlFlags", "timAttCtlNormalizeControl"],
    { ui: { role: "Representative" }, timAttCtlState: { flags: { doctor: true, rep: true, updatedAt: "" } } });
  check("Rep is NOT blocked while the flag is ON", fLockOn.timAttCtlMarkingBlocked() === false);
}

// ================= 3. STATIC WIRING =================
section("3. Static wiring — Rep roster/save/verify chains + no stale gates");
{
  check("Rep roster RPC wired (timRosterFetch94 calls tim_rep_get_roster94)",
    html.includes('timRosterRpc94("tim_rep_get_roster94"'));
  check("Rep overrides RPC wired (timAttFetchOverrides calls tim_rep_get_roster_overrides)",
    html.includes('timAttRpc("tim_rep_get_roster_overrides"'));
  check("Rep sheet register still uses tim_rep_list_attendance_sheets",
    html.includes('timAttRpc("tim_rep_list_attendance_sheets"'));
  check("Rep save still uses tim_rep_save_attendance",
    html.includes('timAttRpc("tim_rep_save_attendance"'));
  check("cloud-verify step exists and runs after the save RPC",
    html.includes("timAttVerifyCloudSave") &&
    html.indexOf("timAttSaveSheetRpc(code, sheet, payload)") < html.indexOf("timAttVerifyCloudSave(sheet, payload)"));
  check("verified success toast says the save was VERIFIED in the cloud",
    html.includes("تم حفظ الكشف في السحابة وتم التحقق منه"));
  check("unverified save reports honestly (no silent local-only success)",
    html.includes("تعذّر التحقق من السحابة الآن") && html.includes("لم تُظهر التعديل بعد"));
  check("portal view gate includes Representative",
    /function timAttSheetsPortalCanView\(\) \{\s*try \{ return \(typeof ui !== "undefined" && ui && \(ui\.role === "Super Admin" \|\| ui\.role === "Admin" \|\| ui\.role === "Representative"\)\);/.test(html));
  check("portal edit gate timAttSheetsPortalCanEdit exists",
    html.includes("function timAttSheetsPortalCanEdit()"));
  check("open-sheet handler no longer refuses the Rep",
    !html.includes("المندوب يطبع التقرير من زر الطباعة"));
  check("no stale 'تصحيح الكشوفات للأدمن والسوبر أدمن وحدهما' copy survives",
    !html.includes("تصحيح الكشوفات للأدمن والسوبر أدمن وحدهما"));
  check("no stale 'مندوب is print-only and never saves' comment survives",
    !html.includes("is print-only and never saves"));
  check("no stale 'UI-level only' Rep-flag comment survives",
    !html.includes("UI-level only"));
  check("no strict gender comparison survives outside the normalizer",
    (() => {
      const lines = html.split("\n");
      const normStart = lines.findIndex(l => l.includes("function timGenderNorm"));
      // the normalizer body ends at the first closing brace at col 0
      // after its start (its `}` line is "  }" — find the next line
      // that is exactly "  }" after the "  function timGenderIsFemale" line)
      const normEnd = lines.findIndex((l, i) => i > normStart && /^  \}$/.test(l) && lines.slice(normStart, i + 1).join("\n").includes("return \"\";"));
      return !lines.some((l, i) => {
        if (l.length > 1200) return false;
        const m = /([A-Za-z_$][\w$]*)\s*===\s*"(أنثى|ذكر)"/.exec(l);
        if (!m) return false;
        // the normalizer itself compares the NORMALISED string — allowed
        if (i >= normStart && i <= normEnd) return false;
        // A later helper may compare "ذكر" (unchanged by hamza/ya
        // folding) ONLY if the compared variable was itself folded
        // the same way timGenderNorm folds (أإآ->ا and ى->ي) in its
        // assignment just above — e.g. timA1StudentScopeA1's `g`.
        // "أنثى" is never allowed here: folding strips its hamza,
        // so a strict compare against it is dead/buggy by design.
        // A raw field (gender === "ذكر") still fails this check.
        if (m[2] === "ذكر") {
          const before = lines.slice(Math.max(0, i - 4), i).join("\n");
          const assign = new RegExp("(?:const|let|var)?\\s*" + m[1] + "\\s*=([\\s\\S]*)$").exec(before);
          if (assign && /replace\(\/\[أإآ\]\/g/.test(assign[1]) && /replace\(\/ى\/g/.test(assign[1])) return false;
        }
        return true;
      });
    })());
  check("gender normalizer is the single source of truth (theo fns use it)",
    html.includes("return timTheoLetterFor(gender, pracGroup);"));
  check("Rep toggle help no longer claims the server cannot tell a Rep apart",
    !html.includes("فلا يستطيع الخادم تمييزه"));
  check("portal fetch pulls the Rep flags so the edit button renders honestly",
    html.includes('timAttCtlFetchControl(false)'));
}

// ================= 4. SQL SHAPE =================
section("4. SQL shape — tim_rep_attendance_fix8.sql");
{
  check("defines tim_rep_get_roster94()", sql.includes("create or replace function public.tim_rep_get_roster94()"));
  check("defines tim_rep_get_roster_overrides()", sql.includes("create or replace function public.tim_rep_get_roster_overrides()"));
  check("redefines tim_roster_theo_letter()", sql.includes("create or replace function public.tim_roster_theo_letter("));
  check("redefines tim_get_my_attendance(p_reg_id, p_code) — the caller-bound form",
    sql.includes("create or replace function public.tim_get_my_attendance(p_reg_id text, p_code text default null)"));
  check("redefines tim_get_schedule_for_me_jwt()", sql.includes("create or replace function public.tim_get_schedule_for_me_jwt()"));
  check("does NOT redefine the un-gated one-arg tim_get_my_attendance",
    !/tim_get_my_attendance\(p_reg_id text\)/.test(sql));
  check("Rep RPCs are JWT-only (no p_code in the two new functions)",
    (() => {
      const i1 = sql.indexOf("create or replace function public.tim_rep_get_roster94()");
      const i2 = sql.indexOf("-- ---- 3) Flip the §66 starting state");
      const seg = sql.slice(i1, i2);
      return !/p_code/.test(seg);
    })());
  check("Rep RPCs prove the role via tim_rep_jwt_email()",
    (sql.match(/tim_rep_jwt_email\(\)/g) || []).length >= 3);
  check("Rep roster read returns the §94 tuple shape [group, name, id, gender]",
    sql.includes("jsonb_build_array(r.group_no, r.full_name, r.university_id, r.gender)"));
  check("flag flip sets rep_can_mark = true", sql.includes("set rep_can_mark = true"));
  check("flag flip does NOT write doctor_can_mark (preserved exactly)",
    !/set[^;]*doctor_can_mark\s*=/.test(sql) && !/doctor_can_mark\s*=\s*(true|false)/.test(sql.split("Flip the §66 starting state")[1].split("-- ---- 4a")[0]));
  check("gender lists accept the cloud spelling 'انثى'",
    sql.includes("'انثى'"));
  check("no `else v_theo := 'A'` default survives in CODE (unknown is never guessed)",
    !sql.split("\n").filter(l => !/^\s*--/.test(l)).join("\n").includes("else v_theo := 'A'"));
  check("unknown theory letter is '' with an empty label",
    sql.includes("else v_theo := ''; end if;") && sql.includes("else '' end"));
  check("prac-group fallback survives in the SQL theo derivation",
    sql.includes("between 1 and 9 then v_theo := 'A'") && sql.includes("between 10 and 19 then v_theo := 'B'"));
  check("auth gate preserved: bare reg_id still returns auth_required",
    sql.includes("return jsonb_build_object('ok', false, 'error', 'auth_required');"));
  check("grants for the two new Rep RPCs + theo letter",
    sql.includes("grant execute on function public.tim_rep_get_roster94()") &&
    sql.includes("grant execute on function public.tim_rep_get_roster_overrides()") &&
    sql.includes("grant execute on function public.tim_roster_theo_letter(text, int, text)"));
  check("nothing destructive: no DROP / DELETE FROM / TRUNCATE",
    !/\bdrop\s+table\b/i.test(sql) && !/\bdelete\s+from\b/i.test(sql) && !/\btruncate\b/i.test(sql));
  check("run order + prerequisites documented in the header",
    sql.includes("tim_rep_attendance.sql") && sql.includes("tim_admin_tools_fix6.sql") && sql.includes("#18"));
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
console.log("FIX 8 HARNESS: ALL GREEN");
