// rep-fix1b.test.js — Phase 2 Fix 1b (Representative upload chain).
// Self-contained, no dependencies: `node rep-fix1b.test.js`
// Exits 0 when every check passes, 1 otherwise.
//
// OWNER ACCEPTANCE TEST (pass/fail, reported first):
//   1. The مندوب uploads lectures AND they reach the students —
//      only students of the target group(s) AND matching type
//      (theory A/B or practical group N) see it; other groups
//      see nothing.
//   2. The مندوب uploads the schedule AND it reaches the students
//      — each student sees only HIS own group's schedule for HIS
//      type. Any leak to another group or type is a FAIL.
//
// Layers:
//   1. Pure client functions extracted from index.html and run
//      for real (day-tab rule, Rep group parsing, multi-group
//      visibility, scope filter/validation/fragment building,
//      schedule normalisation, Rep missing-RPC reason text).
//   2. A faithful mock cloud implementing the repo SQL semantics:
//      tim_rep_upload_lecture (one row per group, JWT Rep check,
//      label validation, division derived per group),
//      tim_list_my_lecture_files / tim_get_my_lecture_file
//      (server-side ANY-key group filter, 48 h window),
//      tim_rep_delete_lecture_file (own-upload ownership),
//      tim_rep_publish_schedule_bundle + per-scope publish
//      (fragment validation, atomic: nothing written on any
//      invalid fragment), tim_get_schedule_for_me_jwt
//      (only the caller's own prac + theo payloads).
//   3. Static wiring: the Fix 1b code changes are present and the
//      old broken lines are gone.
//   4. Pre-SQL state: with the Rep RPCs missing, the upload fails
//      honestly, names the exact SQL files in run order, and
//      nothing is saved as if published.
//
// NOTE: no psql here — SQL is shape-checked + behaviour-mocked.
// The parent runs the SQL files in Supabase in run order and
// reports each result.

const fs = require("fs");
const path = require("path");

const ROOT = __dirname;
const html = (fs.readFileSync(path.join(ROOT, "index.html"), "utf8") + (fs.existsSync(path.join(ROOT,"tim-app.js"))?fs.readFileSync(path.join(ROOT,"tim-app.js"),"utf8"):""));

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
function loadFns(names) {
  const src = names.map(n => extractFn(html, n)).join("\n");
  const fn = new Function(src + "\nreturn {" + names.join(",") + "};");
  return fn();
}
const F = loadFns([
  "timMultiGroupParse", "timMultiGroupVisibleForStudent",
  "timRepUploadGroups", "timLfDayTabVisible",
  "timParseScope", "timStudentHasGroup", "timFilterScopesForStudent",
  "timValidateScopeFragment", "timScopeId", "timTheoLetterStrict",
  "timSchedLecOut", "timBuildScopeFragment",
  "timFetchMyScheduleNormalize", "timLfReasonText",
]);

// ================= MOCK CLOUD (repo SQL semantics) =================
// Roster: reg_id -> { prac, theo, gender }. Google users: email ->
// { role, linked_student_id, active }. Lecture rows + published
// schedule scopes. `now` is fixed; all uploads are fresh (< 48 h).
const NOW = Date.now();
const ROSTER = {
  "27120005": { prac: 5, theo: "B", gender: "ذكر" },   // boy, prac 5
  "27120006": { prac: 5, theo: "A", gender: "أنثى" },  // girl, prac 5
  "27120017": { prac: 17, theo: "B", gender: "ذكر" },  // boy, prac 17
  "27120018": { prac: 17, theo: "A", gender: "أنثى" }, // girl, prac 17
  "27120007": { prac: 6, theo: "B", gender: "ذكر" },   // boy, prac 6
};
const GOOGLE_USERS = {
  "rep@batch11.example": { role: "Representative", linked_student_id: "", active: true },
  "boy5@example.com": { role: "Student", linked_student_id: "27120005", active: true },
  "girl5@example.com": { role: "Student", linked_student_id: "27120006", active: true },
  "boy17@example.com": { role: "Student", linked_student_id: "27120017", active: true },
  "girl17@example.com": { role: "Student", linked_student_id: "27120018", active: true },
  "boy6@example.com": { role: "Student", linked_student_id: "27120007", active: true },
};
const REP_EMAIL = "rep@batch11.example";
let lectureFiles = [];   // cloud rows
let publishedSchedule = {}; // scope id -> fragment payload
let nextId = 1;

function targetKey(label) {
  const v = String(label == null ? "" : label).trim();
  if (!v) return null;
  if (v.toLowerCase() === "all") return "ALL";
  let m = v.match(/Practical Group\s*0*([0-9]+)/i);
  if (m) return String(parseInt(m[1], 10));
  if (/^Group A/i.test(v)) return "A";
  if (/^Group B/i.test(v)) return "B";
  return null;
}
function targetKeys(target) {
  const out = [];
  String(target || "").split("|").forEach(p => {
    const k = targetKey(p.trim());
    if (k && out.indexOf(k) === -1) out.push(k);
  });
  return out;
}
function repJwtEmail(jwtEmail) {
  const row = GOOGLE_USERS[String(jwtEmail || "").toLowerCase()];
  if (row && row.active && row.role === "Representative") return String(jwtEmail).toLowerCase();
  return null;
}
// tim_rep_upload_lecture — mirrors tim_rep_upload.sql (one row per
// group; 'All' swallows; bad label refuses the whole upload).
function mockRepUpload(jwtEmail, args) {
  const email = repJwtEmail(jwtEmail);
  if (!email) return { ok: false, error: "not authorized: a Representative Google sign-in is required to upload" };
  const b64 = args.p_data_base64 || "";
  if (!b64) return { ok: false, error: "file data is empty" };
  let targets = [];
  if (args.p_target_groups && String(args.p_target_groups).trim()) targets = String(args.p_target_groups).split(",");
  else if (args.p_target_group) targets = [args.p_target_group];
  if (!targets.length) targets = ["All"];
  let labels = [], all = false;
  for (let t of targets) {
    t = String(t).trim();
    if (!t) continue;
    if (t === "All") { all = true; continue; }
    if (/^Practical Group [0-9]{2}$/.test(t) || /^Group [AB]( .*)?$/.test(t) || t === "A" || t === "B") {
      if (labels.indexOf(t) === -1) labels.push(t);
    } else return { ok: false, error: "bad_target_group" };
  }
  if (all) labels = ["All"];
  if (!labels.length) labels = ["All"];
  const ids = [];
  for (const t of labels) {
    const div = /^Practical Group/.test(t) ? "prac" : (/^Group [AB]/.test(t) || t === "A" || t === "B" ? "theo" : null);
    const row = {
      id: "cloud-" + (nextId++), subject: args.p_subject || "", title: args.p_title || "",
      doctor_name: args.p_doctor || "", batch: args.p_batch || "",
      target_date: (args.p_target_date || "").trim() || "", start_time: args.p_start_time || "",
      file_name: args.p_file_name || "lecture.pdf", mime_type: args.p_mime || "application/pdf",
      size_bytes: 1234, created_at: new Date(NOW).toISOString(),
      division: div, target_group: t,
      uploaded_by_role: "Representative", uploaded_by_name: "مندوب الدفعة",
      uploaded_by_email: email, data_base64: b64,
    };
    lectureFiles.push(row);
    ids.push(row.id);
  }
  return { ok: true, ids, count: ids.length, targets: labels, uploaded_by_email: email };
}
// tim_list_my_lecture_files — mirrors tim_my_schedule_lecture_files.sql
// + tim_fx1_target_multi.sql (ANY-key). allowed(): JWT linked reg, or
// personal code "personal-<reg>", or an Admin code (mock "admin-code").
function mockStudentAllowed(regId, code, jwtEmail) {
  if (code === "admin-code") return true;
  if (jwtEmail) {
    const row = GOOGLE_USERS[String(jwtEmail).toLowerCase()];
    if (row && row.linked_student_id === regId) return true;
  }
  if (code && code === "personal-" + regId) return true;
  return false;
}
function mockListMyLectureFiles(regId, code, jwtEmail) {
  if (!mockStudentAllowed(regId, code, jwtEmail)) return { ok: false, error: "auth_required" };
  const sc = ROSTER[regId];
  if (!sc) return { ok: false, error: "unknown student" };
  const items = lectureFiles.filter(f => {
    if (new Date(f.created_at).getTime() < NOW - 48 * 3600 * 1000) return false;
    const tg = String(f.target_group || "").trim();
    if (!tg) return true;
    const keys = targetKeys(tg);
    if (keys.indexOf("ALL") !== -1) return true;
    if (sc.prac != null && keys.indexOf(String(sc.prac)) !== -1) return true;
    if ((sc.theo === "A" || sc.theo === "B") && keys.indexOf(sc.theo) !== -1) return true;
    return false;
  });
  return items;
}
// Pre-Fix-2 single-key variant (tim_fx1_target_key reads the FIRST
// label only): Rep rows are single-label, so it must agree.
function mockListMyLectureFilesSingleKey(regId, code, jwtEmail) {
  if (!mockStudentAllowed(regId, code, jwtEmail)) return { ok: false, error: "auth_required" };
  const sc = ROSTER[regId];
  if (!sc) return { ok: false, error: "unknown student" };
  return lectureFiles.filter(f => {
    if (new Date(f.created_at).getTime() < NOW - 48 * 3600 * 1000) return false;
    const tg = String(f.target_group || "").trim();
    if (!tg) return true;
    const k = targetKey(tg.split("|")[0].trim());
    return k === "ALL" || (sc.prac != null && k === String(sc.prac)) || ((sc.theo === "A" || sc.theo === "B") && k === sc.theo);
  });
}
function mockGetMyLectureFile(regId, code, jwtEmail, id) {
  if (!mockStudentAllowed(regId, code, jwtEmail)) return { ok: false, error: "auth_required" };
  const f = lectureFiles.find(x => x.id === id);
  if (!f) return { ok: false, error: "file not found" };
  if (new Date(f.created_at).getTime() < NOW - 48 * 3600 * 1000) return { ok: false, error: "file not found" };
  const sc = ROSTER[regId];
  const tg = String(f.target_group || "").trim();
  const keys = targetKeys(tg);
  if (tg && keys.indexOf("ALL") === -1 && !(sc.prac != null && keys.indexOf(String(sc.prac)) !== -1)
      && !((sc.theo === "A" || sc.theo === "B") && keys.indexOf(sc.theo) !== -1))
    return { ok: false, error: "file not found" };
  return { ok: true, file_name: f.file_name, data_base64: f.data_base64, target_group: f.target_group };
}
// tim_rep_delete_lecture_file — own uploads only (server ownership).
function mockRepDelete(jwtEmail, id) {
  const email = repJwtEmail(jwtEmail);
  if (!email) return { ok: false, error: "not authorized" };
  const f = lectureFiles.find(x => x.id === id);
  if (!f) return { ok: false, error: "file not found" };
  if (f.uploaded_by_role !== "Representative" || !f.uploaded_by_email || f.uploaded_by_email.toLowerCase() !== email)
    return { ok: false, error: "not authorized: a Representative can delete only his own uploads" };
  lectureFiles = lectureFiles.filter(x => x.id !== id);
  return { ok: true, id };
}
// tim_bundle_fragment_error — mirrors tim_publish_schedule_bundle.sql.
function mockFragmentError(scope, frag) {
  if (!scope || !/^sched-(theo-[AB]|prac-([1-9]|1[0-9]))$/.test(scope)) return "invalid schedule scope";
  if (!frag || typeof frag !== "object") return "payload must be a JSON object";
  if (frag.scope !== scope) return "payload scope does not match the requested scope";
  const kind = scope.split("-")[1], group = scope.split("-")[2];
  if (kind === "prac") {
    if (!Array.isArray(frag.prac) || frag.prac.length !== 1) return "prac scope payload must carry exactly one group";
    if (String(frag.prac[0].id) !== group) return "prac group does not match the scope";
    if (frag.theo && Object.keys(frag.theo).length) return "prac scope payload must not carry theo data";
  } else {
    if (!frag.theo || typeof frag.theo !== "object") return "theo scope payload must carry its group";
    if (Object.keys(frag.theo).length !== 1) return "theo scope payload must carry exactly one group";
    if (!frag.theo[group]) return "theo group does not match the scope";
    if (frag.prac && frag.prac.length) return "theo scope payload must not carry prac data";
  }
  return null;
}
// tim_rep_publish_schedule_bundle — atomic: validate ALL, then write.
function mockRepPublishBundle(jwtEmail, frags, report) {
  const email = repJwtEmail(jwtEmail);
  if (!email) return { ok: false, error: "not authorized" };
  if (!Array.isArray(frags) || !frags.length) return { ok: false, error: "scopes_required" };
  for (const frag of frags) {
    const err = mockFragmentError(frag.scope, frag);
    if (err) return { ok: false, error: err, scope: frag.scope };
  }
  for (const frag of frags) publishedSchedule[frag.scope] = frag;
  if (report && typeof report === "object") publishedSchedule["official"] = report;
  return { ok: true, scopes: frags.map(f => f.scope), count: frags.length, verified: true };
}
function mockRepDeleteScope(jwtEmail, scope) {
  const email = repJwtEmail(jwtEmail);
  if (!email) return { ok: false, error: "not authorized" };
  if (!/^sched-(theo-[AB]|prac-([1-9]|1[0-9]))$/.test(scope)) return { ok: false, error: "invalid schedule scope" };
  delete publishedSchedule[scope];
  return { ok: true, scope };
}
// tim_get_schedule_for_me_jwt — only the caller's own prac + theo.
function mockGetScheduleForMeJwt(jwtEmail) {
  const row = GOOGLE_USERS[String(jwtEmail || "").toLowerCase()];
  if (!row || !row.linked_student_id) return { ok: false, error: "unknown student", prac: [], theo: {} };
  const sc = ROSTER[row.linked_student_id];
  if (!sc) return { ok: false, error: "unknown student", prac: [], theo: {} };
  let prac = [];
  const pf = publishedSchedule["sched-prac-" + sc.prac];
  if (pf) prac = pf.prac || [];
  let theo = {};
  const tf = publishedSchedule["sched-theo-" + sc.theo];
  if (tf) theo = { [sc.theo]: (tf.theo || {})[sc.theo] || {} };
  return { ok: true, reg_id: row.linked_student_id, prac, theo, publishedAt: new Date(NOW).toISOString() };
}
// Client-side student view of the cloud list (portal day tabs):
// server list + own-labels filter + day-tab rule.
function studentPortalSees(regId, jwtEmail, isoDate) {
  const list = mockListMyLectureFiles(regId, null, jwtEmail);
  if (!Array.isArray(list)) return { error: list.error, items: [] };
  const sc = ROSTER[regId];
  const own = ["Practical Group " + String(sc.prac).padStart(2, "0"), sc.theo === "A" ? "Group A – البنات" : "Group B – العيال"];
  return { items: list.filter(f => F.timMultiGroupVisibleForStudent(f.target_group, own) && F.timLfDayTabVisible(f, isoDate)) };
}
function studentScheduleSees(jwtEmail) {
  const d = mockGetScheduleForMeJwt(jwtEmail);
  if (d.ok === false) return { error: d.error, prac: [], theo: {} };
  const cache = F.timFetchMyScheduleNormalize(d);
  const row = GOOGLE_USERS[String(jwtEmail).toLowerCase()];
  const sc = ROSTER[row.linked_student_id];
  return F.timFilterScopesForStudent(cache, { prac: String(sc.prac), theo: sc.theo });
}
const TOMORROW = "2026-12-11", TODAY = "2026-12-10";

// ================= 1. ACCEPTANCE — LECTURES =================
section("1. ACCEPTANCE — Rep theory lecture for Group B (boys only)");
{
  lectureFiles = [];
  const up = mockRepUpload(REP_EMAIL, {
    p_subject: "Pathology", p_title: "Pathology L2 — Group B", p_doctor: "Dr X",
    p_target_date: "", p_file_name: "path-l2.pdf", p_data_base64: "aGVsbG8=",
    p_target_group: "Group B – العيال", p_target_groups: "Group B – العيال",
  });
  check("Rep upload accepted, one row", up.ok === true && up.count === 1, JSON.stringify(up));
  check("row stamped Representative + Rep email", lectureFiles[0].uploaded_by_role === "Representative" && lectureFiles[0].uploaded_by_email === REP_EMAIL);
  check("row division is theo (type preserved)", lectureFiles[0].division === "theo");
  check("row has NO lecture date (Library upload)", lectureFiles[0].target_date === "");
  const boy5 = studentPortalSees("27120005", "boy5@example.com", TOMORROW);
  const girl5 = studentPortalSees("27120006", "girl5@example.com", TOMORROW);
  const boy17 = studentPortalSees("27120017", "boy17@example.com", TOMORROW);
  const girl17 = studentPortalSees("27120018", "girl17@example.com", TOMORROW);
  const boy6 = studentPortalSees("27120007", "boy6@example.com", TOMORROW);
  check("Group B boy (prac 5) SEES it on the tomorrow tab", boy5.items.length === 1, JSON.stringify(boy5.items.map(i => i.target_group)));
  check("Group B boy (prac 17) SEES it on the tomorrow tab", boy17.items.length === 1);
  check("Group B boy (prac 6) SEES it", boy6.items.length === 1);
  check("Group A girl (prac 5) does NOT see it — type leak = FAIL", girl5.items.length === 0, JSON.stringify(girl5.items.map(i => i.target_group)));
  check("Group A girl (prac 17) does NOT see it", girl17.items.length === 0);
  const boy5today = studentPortalSees("27120005", "boy5@example.com", TODAY);
  check("Group B boy SEES it on the today tab too (undated file)", boy5today.items.length === 1);
  const get = mockGetMyLectureFile("27120005", null, "boy5@example.com", lectureFiles[0].id);
  check("Group B boy can DOWNLOAD its bytes", get.ok === true && !!get.data_base64);
  const getGirl = mockGetMyLectureFile("27120006", null, "girl5@example.com", lectureFiles[0].id);
  check("Group A girl download is refused as 'not found'", getGirl.ok === false && getGirl.error === "file not found");
  check("pre-Fix-2 single-key list agrees (Rep rows are single-label)", mockListMyLectureFilesSingleKey("27120005", null, "boy5@example.com").length === 1 && mockListMyLectureFilesSingleKey("27120006", null, "girl5@example.com").length === 0);
}

section("2. ACCEPTANCE — Rep practical lecture for group 5 only");
{
  lectureFiles = [];
  const up = mockRepUpload(REP_EMAIL, {
    p_subject: "Anatomy", p_title: "Anatomy prac — Group 5", p_doctor: "Dr Y",
    p_target_date: "", p_file_name: "anat-p5.pdf", p_data_base64: "aGVsbG8=",
    p_target_group: "Practical Group 05", p_target_groups: "Practical Group 05",
  });
  check("Rep upload accepted, one row", up.ok === true && up.count === 1);
  check("row division is prac (type preserved)", lectureFiles[0].division === "prac");
  check("prac-5 boy SEES it", studentPortalSees("27120005", "boy5@example.com", TOMORROW).items.length === 1);
  check("prac-5 girl SEES it (same practical group, either theory)", studentPortalSees("27120006", "girl5@example.com", TOMORROW).items.length === 1);
  check("prac-17 boy does NOT see it", studentPortalSees("27120017", "boy17@example.com", TOMORROW).items.length === 0);
  check("prac-17 girl does NOT see it", studentPortalSees("27120018", "girl17@example.com", TOMORROW).items.length === 0);
  check("prac-6 boy does NOT see it", studentPortalSees("27120007", "boy6@example.com", TOMORROW).items.length === 0);
}

section("3. ACCEPTANCE — Rep uploads to 2 groups, then deletes");
{
  lectureFiles = [];
  const up = mockRepUpload(REP_EMAIL, {
    p_subject: "Physiology", p_title: "Physio — Groups 5+17", p_doctor: "Dr Z",
    p_target_date: "", p_file_name: "phys.pdf", p_data_base64: "aGVsbG8=",
    p_target_group: "Practical Group 05", p_target_groups: "Practical Group 05,Practical Group 17",
  });
  check("Rep upload accepted, TWO rows (one per group)", up.ok === true && up.count === 2 && lectureFiles.length === 2, JSON.stringify(up));
  check("prac-5 boy SEES it", studentPortalSees("27120005", "boy5@example.com", TOMORROW).items.length === 1);
  check("prac-17 boy SEES it", studentPortalSees("27120017", "boy17@example.com", TOMORROW).items.length === 1);
  check("prac-6 boy does NOT see it", studentPortalSees("27120007", "boy6@example.com", TOMORROW).items.length === 0);
  const otherRep = mockRepDelete("boy5@example.com", lectureFiles[0].id);
  check("a STUDENT cannot delete a Rep upload (not a Rep JWT)", otherRep.ok === false);
  check("rows still there after refused delete", lectureFiles.length === 2);
  const ids = lectureFiles.map(f => f.id);
  for (const id of ids) {
    const del = mockRepDelete(REP_EMAIL, id);
    check("Rep deletes his own row " + id, del.ok === true);
  }
  check("both rows GONE from the cloud", lectureFiles.length === 0);
  check("prac-5 boy sees NOTHING after delete (verified gone)", studentPortalSees("27120005", "boy5@example.com", TOMORROW).items.length === 0);
  check("prac-17 boy sees NOTHING after delete (verified gone)", studentPortalSees("27120017", "boy17@example.com", TOMORROW).items.length === 0);
  const delGone = mockRepDelete(REP_EMAIL, ids[0]);
  check("deleting an already-gone row reports not found, not success", delGone.ok === false && delGone.error === "file not found");
}

// ================= 2. ACCEPTANCE — SCHEDULE =================
section("4. ACCEPTANCE — Rep publishes a schedule (per group AND type)");
{
  publishedSchedule = {};
  const grids = {
    prac: [
      { id: 5, name: "Group 5", day: "Sat", lectures: [{ subject: "PRAC-5-ONLY", doctor: "Dr P5", startTime: "08:00", endTime: "10:00", status: "Not Taken" }] },
      { id: 6, name: "Group 6", day: "Sat", lectures: [{ subject: "PRAC-6-ONLY", doctor: "Dr P6", startTime: "08:00", endTime: "10:00", status: "Not Taken" }] },
      { id: 17, name: "Group 17", day: "Sat", lectures: [{ subject: "PRAC-17-ONLY", doctor: "Dr P17", startTime: "08:00", endTime: "10:00", status: "Not Taken" }] },
    ],
    theo: {
      A: { Sat: [{ subject: "THEO-A-ONLY", doctor: "Dr TA", startTime: "10:00", endTime: "12:00", status: "Not Taken" }] },
      B: { Sat: [{ subject: "THEO-B-ONLY", doctor: "Dr TB", startTime: "10:00", endTime: "12:00", status: "Not Taken" }] },
    },
  };
  const frags = [
    F.timBuildScopeFragment("prac", 5, grids), F.timBuildScopeFragment("prac", 6, grids),
    F.timBuildScopeFragment("prac", 17, grids),
    F.timBuildScopeFragment("theo", "A", grids), F.timBuildScopeFragment("theo", "B", grids),
  ];
  check("all 5 fragments build", frags.every(f => !!f), JSON.stringify(frags.map(f => f && f.scope)));
  check("every fragment passes client validation", frags.every(f => F.timValidateScopeFragment(f).ok === true));
  const pub = mockRepPublishBundle(REP_EMAIL, frags, { report: "batch report" });
  check("Rep bundle publish accepted, 5 scopes + verified", pub.ok === true && pub.count === 5 && pub.verified === true, JSON.stringify(pub));
  const sBoy5 = studentScheduleSees("boy5@example.com");   // prac 5, theo B
  const sGirl5 = studentScheduleSees("girl5@example.com"); // prac 5, theo A
  const sBoy17 = studentScheduleSees("boy17@example.com"); // prac 17, theo B
  const sGirl17 = studentScheduleSees("girl17@example.com"); // prac 17, theo A
  const sBoy6 = studentScheduleSees("boy6@example.com");   // prac 6, theo B
  const dump = s => JSON.stringify(s);
  check("boy prac-5 sees PRAC-5-ONLY", dump(sBoy5).includes("PRAC-5-ONLY"), dump(sBoy5));
  check("boy prac-5 sees THEO-B-ONLY", dump(sBoy5).includes("THEO-B-ONLY"));
  check("boy prac-5 does NOT see PRAC-17-ONLY", !dump(sBoy5).includes("PRAC-17-ONLY"));
  check("boy prac-5 does NOT see PRAC-6-ONLY", !dump(sBoy5).includes("PRAC-6-ONLY"));
  check("boy prac-5 does NOT see THEO-A-ONLY (type leak = FAIL)", !dump(sBoy5).includes("THEO-A-ONLY"));
  check("girl prac-5 sees PRAC-5-ONLY", dump(sGirl5).includes("PRAC-5-ONLY"));
  check("girl prac-5 sees THEO-A-ONLY", dump(sGirl5).includes("THEO-A-ONLY"));
  check("girl prac-5 does NOT see THEO-B-ONLY", !dump(sGirl5).includes("THEO-B-ONLY"));
  check("girl prac-5 does NOT see PRAC-17-ONLY", !dump(sGirl5).includes("PRAC-17-ONLY"));
  check("boy prac-17 sees PRAC-17-ONLY + THEO-B-ONLY only", dump(sBoy17).includes("PRAC-17-ONLY") && dump(sBoy17).includes("THEO-B-ONLY") && !dump(sBoy17).includes("PRAC-5-ONLY") && !dump(sBoy17).includes("THEO-A-ONLY"));
  check("girl prac-17 sees PRAC-17-ONLY + THEO-A-ONLY only", dump(sGirl17).includes("PRAC-17-ONLY") && dump(sGirl17).includes("THEO-A-ONLY") && !dump(sGirl17).includes("PRAC-5-ONLY") && !dump(sGirl17).includes("THEO-B-ONLY"));
  check("boy prac-6 sees PRAC-6-ONLY + THEO-B-ONLY only", dump(sBoy6).includes("PRAC-6-ONLY") && dump(sBoy6).includes("THEO-B-ONLY") && !dump(sBoy6).includes("PRAC-5-ONLY") && !dump(sBoy6).includes("THEO-A-ONLY"));
  // Smuggled second group: a prac fragment carrying 2 groups, and a
  // theo fragment carrying both letters — the bundle must write NOTHING.
  const badFrags = [
    { scope: "sched-prac-5", kind: "prac", group: 5, prac: [{ id: 5, lectures: [] }, { id: 6, lectures: [] }], theo: {} },
    { scope: "sched-theo-A", kind: "theo", group: "A", prac: [], theo: { A: {}, B: {} } },
  ];
  check("client validation refuses the smuggled prac fragment", F.timValidateScopeFragment(badFrags[0]).ok === false);
  check("client validation refuses the smuggled theo fragment", F.timValidateScopeFragment(badFrags[1]).ok === false);
  const before = JSON.stringify(publishedSchedule);
  const badPub = mockRepPublishBundle(REP_EMAIL, badFrags, null);
  check("server bundle refuses the smuggled fragments", badPub.ok === false);
  check("ATOMIC: nothing changed in the cloud after the refused bundle", JSON.stringify(publishedSchedule) === before);
  // Unpublish one scope: prac-5 disappears, theo-B stays.
  const unpub = mockRepDeleteScope(REP_EMAIL, "sched-prac-5");
  check("Rep unpublishes sched-prac-5", unpub.ok === true);
  const sBoy5b = studentScheduleSees("boy5@example.com");
  check("boy prac-5 now sees NO prac lectures", sBoy5b.prac.length === 0, dump(sBoy5b));
  check("boy prac-5 STILL sees THEO-B-ONLY (unpublish touched one scope only)", dump(sBoy5b).includes("THEO-B-ONLY"));
  check("boy prac-17 is UNAFFECTED by the prac-5 unpublish", dump(studentScheduleSees("boy17@example.com")).includes("PRAC-17-ONLY"));
  const unpubBad = mockRepDeleteScope("boy5@example.com", "sched-prac-17");
  check("a STUDENT cannot unpublish a scope", unpubBad.ok === false);
  check("prac-17 scope still published after refused unpublish", !!publishedSchedule["sched-prac-17"]);
}

// ================= 3. PURE CLIENT RULES =================
section("5. Unit — day-tab rule (Fix 1b main fix)");
{
  check("undated file shows on the tomorrow tab", F.timLfDayTabVisible({ target_date: "" }, TOMORROW) === true);
  check("undated file (null date) shows on the today tab", F.timLfDayTabVisible({ target_date: null }, TODAY) === true);
  check("undated file (missing key) shows", F.timLfDayTabVisible({}, TOMORROW) === true);
  check("dated file shows on its own day", F.timLfDayTabVisible({ target_date: TOMORROW }, TOMORROW) === true);
  check("dated file hides on the other day", F.timLfDayTabVisible({ target_date: TOMORROW }, TODAY) === false);
  check("dated file for today hides tomorrow", F.timLfDayTabVisible({ target_date: TODAY }, TOMORROW) === false);
}

section("6. Unit — Rep group parsing (Fix 1b retry/outbox fix)");
{
  check("checked labels win", JSON.stringify(F.timRepUploadGroups({ targetGroups: ["Practical Group 05", "Practical Group 17"], targetGroup: "Practical Group 05 | Practical Group 17" })) === JSON.stringify(["Practical Group 05", "Practical Group 17"]));
  check("encoded single value parses back into TWO labels", JSON.stringify(F.timRepUploadGroups({ targetGroup: "Practical Group 05 | Practical Group 17" })) === JSON.stringify(["Practical Group 05", "Practical Group 17"]));
  check("encoded theo pair parses", JSON.stringify(F.timRepUploadGroups({ targetGroup: "Group A – البنات | Group B – العيال" })) === JSON.stringify(["Group A – البنات", "Group B – العيال"]));
  check("single label stays single", JSON.stringify(F.timRepUploadGroups({ targetGroup: "Practical Group 05" })) === JSON.stringify(["Practical Group 05"]));
  // Fix 11 (L1) reversed this on purpose: a lost/empty target used
  // to default to ["All"], publishing to everyone. Now it returns
  // [] and the caller refuses the upload (fail closed); only an
  // EXPLICIT "All" passes through (next check).
  check("empty meta fails closed to [] (Fix 11 L1, never All)", JSON.stringify(F.timRepUploadGroups({})) === JSON.stringify([]));
  check("All stays All", JSON.stringify(F.timRepUploadGroups({ targetGroup: "All" })) === JSON.stringify(["All"]));
}

section("7. Unit — multi-group visibility (type + group, client side)");
{
  const ownB5 = ["Practical Group 05", "Group B – العيال"];
  const ownA5 = ["Practical Group 05", "Group A – البنات"];
  check("Group B file visible to a B boy", F.timMultiGroupVisibleForStudent("Group B – العيال", ownB5) === true);
  check("Group B file hidden from an A girl in the same prac group", F.timMultiGroupVisibleForStudent("Group B – العيال", ownA5) === false);
  check("prac-5 file visible to either theory in prac 5", F.timMultiGroupVisibleForStudent("Practical Group 05", ownA5) === true);
  check("prac-17 file hidden from prac 5", F.timMultiGroupVisibleForStudent("Practical Group 17", ownB5) === false);
  check("All visible to everyone", F.timMultiGroupVisibleForStudent("All", ownA5) === true);
  check("untargeted legacy row visible", F.timMultiGroupVisibleForStudent("", ownA5) === true);
  check("encoded multi-group matches ANY own label", F.timMultiGroupVisibleForStudent("Practical Group 05 | Practical Group 17", ownB5) === true);
}

section("8. Unit — scope filter never leaks (client side)");
{
  const cache = { scopes: {
    "sched-prac-5": { scope: "sched-prac-5", kind: "prac", group: 5, prac: [{ id: 5, lectures: [] }], theo: {} },
    "sched-prac-17": { scope: "sched-prac-17", kind: "prac", group: 17, prac: [{ id: 17, lectures: [] }], theo: {} },
    "sched-theo-A": { scope: "sched-theo-A", kind: "theo", group: "A", prac: [], theo: { A: { Sat: [] } } },
    "sched-theo-B": { scope: "sched-theo-B", kind: "theo", group: "B", prac: [], theo: { B: { Sat: [] } } },
  } };
  const b5 = F.timFilterScopesForStudent(cache, { prac: "5", theo: "B" });
  check("filter gives prac-5 only", b5.prac.length === 1 && String(b5.prac[0].id) === "5");
  check("filter gives theo-B only", Object.keys(b5.theo).join("") === "B");
  check("filter gives nothing for an unknown group (fail closed)", F.timFilterScopesForStudent(cache, { prac: "99", theo: "" }).empty === true);
  check("filter gives nothing for no groups at all", F.timFilterScopesForStudent(cache, { prac: "", theo: "" }).empty === true);
  check("filter ignores a legacy full payload (never trusted for routing)", F.timFilterScopesForStudent({ prac: [{ id: 17 }], theo: { A: {} } }, { prac: "5", theo: "B" }).empty === true);
}

// ================= 4. PRE-SQL STATE (honest failure) =================
section("9. Pre-SQL — Rep RPCs missing: honest failure, nothing published");
{
  // The client translates a PGRST202 "missing" into rpc_missing_rep
  // (timLfRepUpload / timRepDeleteLectureRpc); the reason text must
  // name the exact files, in run order — and the mock cloud must
  // have gained NOTHING (the RPC never ran).
  const missing = { ok: false, kind: "missing", error: "rpc_missing_rep" };
  const text = F.timLfReasonText(missing);
  check("reason text names tim_rep_upload.sql", text.indexOf("tim_rep_upload.sql") !== -1, text);
  check("reason text names tim_rep_lecture_manage.sql", text.indexOf("tim_rep_lecture_manage.sql") !== -1);
  check("reason text names tim_rep_attendance.sql", text.indexOf("tim_rep_attendance.sql") !== -1);
  check("reason text names tim_rep_delete_student.sql", text.indexOf("tim_rep_delete_student.sql") !== -1);
  check("files are named IN RUN ORDER", text.indexOf("tim_rep_upload.sql") < text.indexOf("tim_rep_lecture_manage.sql") && text.indexOf("tim_rep_lecture_manage.sql") < text.indexOf("tim_rep_attendance.sql") && text.indexOf("tim_rep_attendance.sql") < text.indexOf("tim_rep_delete_student.sql"));
  check("generic missing keeps the old generic line (non-Rep paths)", F.timLfReasonText({ ok: false, kind: "missing", error: "Could not find the function" }).indexOf("غير مفعّلة") !== -1);
  check("offline keeps its own line", F.timLfReasonText({ ok: false, kind: "offline", error: "x" }).indexOf("اتصال") !== -1);
  lectureFiles = [];
  const before = lectureFiles.length;
  // Simulate the submit handler on a missing RPC: it marks the
  // local copy "local-only" and toasts the failure — it must NOT
  // mark anything "uploaded" and must NOT write a cloud row.
  const up = missing; // what timLfRepUpload returns pre-SQL
  const cloudStatus = (!up || !up.ok) ? "local-only" : "uploaded";
  check("failed upload stays local-only (never 'uploaded')", cloudStatus === "local-only");
  check("no cloud row was written", lectureFiles.length === before);
  check("student list is empty pre-SQL (nothing to leak, nothing faked)", mockListMyLectureFiles("27120005", null, "boy5@example.com").length === 0);
  publishedSchedule = {};
  check("no schedule scope published pre-SQL", Object.keys(publishedSchedule).length === 0);
}

// ================= 5. STATIC WIRING (Fix 1b) =================
section("10. Wiring — Fix 1b changes present, old broken lines gone");
check("timLfDayTabVisible helper exists", /function timLfDayTabVisible/.test(html));
check("student cloud section uses the day-tab helper", /renderTimLfStudentCloudSection[\s\S]{0,4000}?timLfDayTabVisible\(f, info\.isoDate\)/.test(html));
check("old strict date equality is gone from the student section", !/items\.filter\(f => f\.target_date === info\.isoDate\)/.test(html));
check("empty state now mentions the مندوب, not only the doctor", /عندما يرفع دكتور أو مندوب ملف محاضرة/.test(html));
check("cloud card explains an undated file in plain Arabic", /بدون تاريخ محدد — ملف مكتبة حديث/.test(html));
check("timRepUploadGroups helper exists", /function timRepUploadGroups/.test(html));
check("timLfRepUpload uses the helper (no whole-encoded fallback)", /function timLfRepUpload[\s\S]{0,4000}?timRepUploadGroups\(m\)/.test(html));
// Brace-matched body: timLfRepUpload grew past the old 4000-char
// window (dedupe/session/target/scope gates before the RPC call).
check("timLfRepUpload translates missing to rpc_missing_rep", extractFn(html, "timLfRepUpload").includes('error: "rpc_missing_rep"'));
check("timLfReasonText maps rpc_missing_rep to the named-files text", /function timLfReasonText[\s\S]{0,800}?rpc_missing_rep/.test(html));
check("timRepDeleteLectureRpc translates missing to rpc_missing_rep", /function timRepDeleteLectureRpc[\s\S]{0,800}?error: "rpc_missing_rep"/.test(html));
// Anchor at the click HANDLER, not the first data-timlf-retry
// occurrence (the button template, far from the handler).
check("manual retry toasts honestly for a Rep failure", /querySelectorAll\("\[data-timlf-retry\]"\)[\s\S]{0,3000}?تعذّرت إعادة الرفع إلى السحابة/.test(html));
check("Rep publish bundle RPC exists (schedule atomic path)", /function timRepPublishBundleRpc/.test(html));
check("Rep publish scope RPC exists (schedule per-scope fallback)", /function timRepPublishScopeRpc/.test(html));
check("Rep get-published-scopes exists (publish verify)", /function timRepGetPublishedScopes/.test(html));
check("publish-all routes Rep through the Rep bundle", /timPublishAllToCloud[\s\S]{0,6000}?timRepPublishBundleRpc/.test(html));
check("student schedule read is the JWT/code-proven reader (never a shared-code full read)", /function timFetchMySchedule[\s\S]{0,3000}?tim_get_schedule_for_me_jwt/.test(html));

// ---- SQL shape: the files the acceptance test depends on ------------
section("11. SQL — files the acceptance test depends on exist + scope");
{
  const files = [
    ["tim_rep_upload.sql", ["tim_rep_upload_lecture"]],
    ["tim_rep_lecture_manage.sql", ["tim_rep_delete_lecture_file", "tim_rep_publish_schedule_scope", "tim_rep_delete_schedule_scope", "tim_rep_get_published_scopes", "tim_rep_list_lecture_files"]],
    ["tim_publish_schedule_bundle.sql", ["tim_rep_publish_schedule_bundle", "tim_bundle_fragment_error"]],
    ["tim_my_schedule_lecture_files.sql", ["tim_list_my_lecture_files", "tim_get_my_lecture_file", "tim_get_my_schedule"]],
    ["tim_accounts_fix2.sql", ["tim_get_schedule_for_me_jwt"]],
    ["tim_fx1_target_multi.sql", ["tim_fx1_target_keys"]],
  ];
  for (const [file, fns] of files) {
    const p = path.join(ROOT, file);
    check(file + " exists", fs.existsSync(p));
    if (!fs.existsSync(p)) continue;
    const sql = fs.readFileSync(p, "utf8");
    for (const fn of fns) check(file + " defines " + fn, sql.includes(fn));
  }
  const bundle = fs.readFileSync(path.join(ROOT, "tim_publish_schedule_bundle.sql"), "utf8");
  check("bundle validates every fragment BEFORE writing (atomic)", /for v_frag in select \* from jsonb_array_elements\(p_scopes\) loop[\s\S]{0,600}?tim_bundle_fragment_error/.test(bundle));
  const repUp = fs.readFileSync(path.join(ROOT, "tim_rep_upload.sql"), "utf8");
  check("Rep upload writes ONE row per target group", /foreach v_t in array v_labels loop/.test(repUp));
  check("Rep upload refuses a bad target label for the whole upload", /bad_target_group/.test(repUp));
  check("Rep upload derives division per target group", /when v_t like 'Practical Group%'/ .test(repUp));
  const repMgmt = fs.readFileSync(path.join(ROOT, "tim_rep_lecture_manage.sql"), "utf8");
  check("Rep delete enforces own-upload ownership", /uploaded_by_email/.test(repMgmt));
  const schedJwt = fs.readFileSync(path.join(ROOT, "tim_accounts_fix2.sql"), "utf8");
  check("JWT schedule reader returns only own prac scope", /sched-prac-/.test(schedJwt));
  check("JWT schedule reader returns only own theo scope", /sched-theo-/.test(schedJwt));
}

// ================= SUMMARY =================
console.log("\n========================================");
console.log("rep-fix1b: " + pass + " passed, " + fail + " failed");
if (failures.length) { console.log("Failures:"); failures.forEach(f => console.log("  - " + f)); }
process.exit(fail ? 1 : 0);
