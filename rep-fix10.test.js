// =====================================================================
// TRUST IN MED — Fix 10 (doctor attendance sheet EMPTY after entry /
// reload) reproduction + verification harness. Self-contained, no
// dependencies: `node rep-fix10.test.js` — exits 0 when every check
// passes.
//
// Owner report (2026-12-10, real phone): he entered as a doctor with
// the job number + the doctor's email — entry WORKED, the portal
// opened (Pathology, عملي, group 5) — but the attendance sheet NEVER
// showed names: 0/0 summary and the two warnings:
//   (1) "الكشف فارغ — انتهت جلسة الدكتور على هذا الجهاز ولم تنجح
//        إعادة تفعيلها!"  (the `no-code` status)
//   (2) "لا أسماء في هذا الكشف لأن أسماء الطلاب لم تُجلب من السحابة
//        بعد — تحقق من الإنترنت وملف tim_privacy94.sql…"
// Verified live just before this harness: tim_privacy94.sql HAS run
// (tim_get_roster94 / tim_code_role94 / tim_get_roster_for_doctor
// exist; tim_roster94 = 450 rows; tim_students = 447; 2 active
// doctors). So the data and the functions are live — the empty sheet
// is NOT missing SQL. The harness reproduces the exact client path:
//   S1  fresh entry (email + job number) -> mint -> roster fetch
//   S1b fresh entry (job-number-only)    -> mint -> roster fetch
//   S2  RELOAD: memory cleared, localStorage kept, portal open
//       (the screenshot state) -> roster fetch + retry button
//   S2b reload with the local users cache populated
//   S2c reload with the offline record deleted
// and records, for each, which recovery candidate the client found
// (bound doctor / users row / offline record / extState profile — the
// last one is NEVER read by the recovery code) and the final status.
// =====================================================================
"use strict";
const fs = require("fs");
const path = require("path");
const vm = require("node:vm");
const nodeCrypto = require("node:crypto");

const ROOT = __dirname;
const html = (fs.readFileSync(path.join(ROOT, "index.html"), "utf8") + (fs.existsSync(path.join(ROOT,"tim-app.js"))?fs.readFileSync(path.join(ROOT,"tim-app.js"),"utf8"):""));

let pass = 0, fail = 0;
const failures = [];
function check(name, cond, extra) {
  if (cond) { pass++; console.log("  PASS " + name); }
  else { fail++; failures.push(name); console.log("  FAIL " + name + (extra ? " — " + extra : "")); }
}
function section(title) { console.log("\n" + title); }

function extractFn(src, name) {
  const m = new RegExp("function " + name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "\\s*\\(").exec(src);
  if (!m) throw new Error("function not found: " + name);
  // Keep a preceding `async ` — dropping it makes `await` a syntax error.
  let start = m.index;
  if (src.slice(Math.max(0, start - 6), start) === "async ") start -= 6;
  let i = src.indexOf("{", m.index);
  let depth = 0, j = i;
  while (j < src.length) {
    if (src[j] === "{") depth++;
    else if (src[j] === "}") { depth--; if (depth === 0) break; }
    j++;
  }
  return src.slice(start, j + 1);
}

// ---- localStorage stub (shared across "reloads") --------------------
class LS {
  constructor() { this.m = new Map(); }
  getItem(k) { const v = this.m.get(String(k)); return v === undefined ? null : v; }
  setItem(k, v) { this.m.set(String(k), String(v)); }
  removeItem(k) { this.m.delete(String(k)); }
  clear() { this.m.clear(); }
  keys() { return [...this.m.keys()]; }
  dump() { const o = {}; for (const [k, v] of this.m) o[k] = v; return o; }
}

// ---- mock cloud ------------------------------------------------------
// Faithful to the live SQL: tim_doctor_job_session.sql (mint: exactly
// one active Doctor row per job number, 12h token, stored hashed) and
// tim_doctor_fix4.sql §11 tim_get_roster_for_doctor (token -> groups
// -> roster tuples). tim_doctor_verify_job_email is NOT installed
// (tim_doctor_job_email.sql never run) so the pair check falls back
// to the cloud SELECT, exactly as the live code does.
function makeMockCloud(opts) {
  opts = opts || {};
  const sha = s => nodeCrypto.createHash("sha256").update(String(s)).digest("hex");
  const normJob = s => String(s == null ? "" : s).trim().replace(/[\s-]/g, "");
  const cloud = {
    doctors: [
      { email: "dr.path@example.com", name: "Dr Pathology", subject: "Pathology",
        doctor_type: "prac", prac_group: "5", theo_groups: "", job_number: "777001",
        active: true, job_verified_at: null, role: "Doctor",
        linked_student_id: "", first_seen: "", last_seen: "", code_changed_at: "" }
    ],
    roster94: [
      [5, "أحمد محمد علي", "27120011", "M"],
      [5, "خالد سعيد حسن", "27120012", "M"],
      [5, "محمد صادق محمد احمد منيف", "27120034", "M"],
      [5, "يوسف عبدالله صالح", "27120015", "M"],
      [5, "عمر أحمد ناصر", "27120016", "M"],
      [5, "طارق علي إبراهيم", "27120017", "M"]
    ],
    sessions: new Map(), // tokenHash -> {job_number, expiresAt}
    rpcCalls: [],
    normJob, sha
  };
  const selectRow = (row) => {
    if (!row) return null;
    return {
      email: row.email, role: row.role, subject: row.subject || "", name: row.name || "",
      active: row.active !== false, linked_student_id: row.linked_student_id || "",
      first_seen: row.first_seen || "", last_seen: row.last_seen || "",
      code_changed_at: row.code_changed_at || "", job_number: row.job_number || "",
      job_verified_at: row.job_verified_at || "", doctor_type: row.doctor_type || "",
      prac_group: row.prac_group || "", theo_groups: row.theo_groups || ""
    };
  };
  function queryBuilder(table) {
    const filters = [];
    const qb = {
      select() { return qb; },
      eq(col, val) { filters.push([col, val]); return qb; },
      limit() { return qb; },
      maybeSingle() {
        return Promise.resolve().then(() => {
          const rows = cloud.doctors.filter(d =>
            filters.every(([c, v]) => String(d[c] === undefined ? "" : d[c]) === String(v)));
          return { data: rows.length ? selectRow(rows[0]) : null, error: null };
        });
      },
      then(resolve, reject) {
        return Promise.resolve().then(() => {
          if (table !== "tim_google_users") return { data: [], error: null };
          const rows = cloud.doctors.filter(d =>
            filters.every(([c, v]) => String(d[c] === undefined ? "" : d[c]) === String(v)));
          return { data: rows.map(selectRow), error: null };
        }).then(resolve, reject);
      }
    };
    return qb;
  }
  cloud.client = {
    rpc(name, args) {
      cloud.rpcCalls.push(name);
      return Promise.resolve().then(() => {
        if (name === "tim_doctor_verify_job_email") {
          return { error: { message: "Could not find the function public.tim_doctor_verify_job_email in the schema cache", code: "PGRST202" } };
        }
        if (name === "tim_google_lookup_self") return { data: null, error: null };
        if (name === "tim_google_mark_job_verified") return { data: { ok: true }, error: null };
        if (name === "tim_device_session_issue") return { data: { ok: true, token: "timdev_" + nodeCrypto.randomBytes(16).toString("hex"), role: args.p_role, email: cloud.doctors[0].email }, error: null };
        if (name === "tim_doctor_job_session") {
          // S3 mode: the mint RPC itself errors server-side (the
          // other possible real-phone cause — e.g. a missing table).
          if (opts.mintFails === "rpc_error") return { error: { message: "Internal server error", code: "500" }, data: null };
          const vJob = normJob(args && args.p_job_number);
          if (!vJob) return { data: { ok: false, error: "job_number_required" }, error: null };
          const matches = cloud.doctors.filter(d => d.role === "Doctor" && d.active !== false && normJob(d.job_number) === vJob);
          if (matches.length === 0) return { data: { ok: false, error: "not_found" }, error: null };
          if (matches.length > 1) return { data: { ok: false, error: "duplicate" }, error: null };
          const d = matches[0];
          const token = nodeCrypto.randomBytes(32).toString("hex");
          cloud.sessions.set(sha(token), { job_number: vJob, expiresAt: Date.now() + 12 * 3600 * 1000 });
          return { data: { ok: true, session_token: token, email: String(d.email).toLowerCase(), name: d.name, subject: d.subject || "", expires_at: new Date(Date.now() + 12 * 3600 * 1000).toISOString() }, error: null };
        }
        if (name === "tim_get_roster_for_doctor") {
          const code = String((args && args.p_code) || "").trim();
          if (!code) return { data: { ok: false, error: "code_required" }, error: null };
          const s = cloud.sessions.get(sha(code));
          if (!s || s.expiresAt <= Date.now()) return { data: { ok: false, error: "unbound" }, error: null };
          const d = cloud.doctors.find(x => x.role === "Doctor" && x.active !== false && normJob(x.job_number) === normJob(s.job_number));
          if (!d) return { data: { ok: false, error: "unbound" }, error: null };
          const prac = String(d.prac_group || "").split(",").map(x => parseInt(x.trim(), 10)).filter(n => !isNaN(n));
          const theo = String(d.theo_groups || "").split(",").map(x => x.trim().toUpperCase()).filter(x => x === "A" || x === "B");
          if (!prac.length && !theo.length) return { data: { ok: false, error: "no_groups" }, error: null };
          const out = cloud.roster94.filter(r =>
            prac.includes(r[0]) ||
            (theo.includes("A") && r[0] >= 1 && r[0] <= 9 && r[3] === "F") ||
            (theo.includes("B") && r[0] >= 10 && r[0] <= 19 && r[3] === "M"));
          return { data: out, error: null };
        }
        if (name === "tim_get_roster94") {
          const code = String((args && args.p_code) || "").trim();
          const s = cloud.sessions.get(sha(code));
          if (!s || s.expiresAt <= Date.now()) return { data: { ok: false, error: "refused" }, error: null };
          return { data: cloud.roster94.slice(), error: null };
        }
        return { error: { message: "Could not find the function public." + name + " in the schema cache", code: "PGRST202" } };
      });
    },
    from(table) { return queryBuilder(table); },
    auth: { getSession() { return Promise.resolve({ data: { session: null }, error: null }); } }
  };
  return cloud;
}

// ---- sandbox builder -------------------------------------------------
// Loads the REAL functions out of the live index.html into a vm
// context. `phase` = "entry" (fresh page) or "reload" (memory wiped,
// localStorage + extState restored from disk — the screenshot state).
const FN_NAMES = [
  "timRosterFetch94", "timDoctorRecoverSessionCode", "timRosterRetry94",
  "timRosterRpc94", "timDoctorMintJobSession", "timDoctorMintJobSessionOrWarn",
  "timGetAnySessionCode", "timGetDoctorSessionCode", "timSessionActorEmail",
  "timGoogleEnterDoctorByJobNumber", "timGoogleVerifyDoctorPair",
  "timGoogleLookupDoctorByJobNumber", "timGoogleEnterDoctorByJobNumberOnly",
  "timGoogleBindDoctor", "timGoogleMarkJobVerified", "timGoogleLookup",
  "timGoogleDoctorVerifiedFor", "timOfflineSaveSession", "timOfflineLoadSession",
  "timOfflineSaveFromCurrentState", "timOfflineIntegrityInput",
  "timOfflineSha256Hex", "timGoogleSha256Hex", "timGoogleNormEmail",
  "timGoogleNormJobNum", "timGoogleLoadUsers", "timGoogleSaveUsersLocal",
  "timGoogleResolveDoctor", "timDoctorPracGroupsOf", "timDoctorTheoGroupsOf",
  "timGoogleClearStudentIdentity", "timGoogleRecordSignIn",
  "timGateRememberCodeEntry", "timGateEnterSession", "saveExtState",
  "timFix23DeviceIssue23", "timFix23DeviceLoad23", "timFix23DeviceSave23",
  "timFix23Sha256Hex23", "timBoundDoctor",
  "timJobNumThrottleCheck", "timJobNumRecordFail", "timWithTimeout",
  "timEnsureCodesClient", "timAttRosterEmptyBannerHtml", "timBoundDoctor"
];

function buildSandbox(cloud, ls, phase, persistedExt) {
  const windowObj = { __timSessionCode: null, __timDoctorCode: null, __timStudentCode: null, __timStudentPersonalCode: null, __timBoundDoctor: null, __timOfflineMode: false, __timOfflineIdentity: null, crypto: globalThis.crypto };
  const toasts = [];
  const extState = persistedExt
    ? JSON.parse(JSON.stringify(persistedExt))
    : { doctorProfile: {}, studentProfile: {}, students: [], errorLog: [], settings: {}, prodSecurity: {} };
  const sandbox = {
    console,
    crypto: globalThis.crypto,
    TextEncoder, TextDecoder,
    setTimeout, clearTimeout,
    window: windowObj,
    localStorage: ls,
    navigator: { onLine: true },
    document: { getElementById: () => null, createElement: () => ({ style: {}, classList: { add() {}, remove() {} }, setAttribute() {}, appendChild() {} }) },
    location: { href: "https://trust-in-med.vercel.app/" },
    fetch: () => Promise.reject(new Error("fetch not available in harness")),
    // app globals
    ui: { role: phase === "reload" ? "Doctor" : "", activeView: phase === "reload" ? "doctor-portal" : "" },
    prodSession: { unlocked: phase === "reload", sessionValidated: phase === "reload", saValidated: false },
    lockSession: { authenticated: phase === "reload" },
    extState,
    timDoctorAcctState: { bound: null, adminList: null, adminByName: {}, adminListSig: "", available: null, fetchingList: false, lastListFetchAt: 0 },
    TIM_ROSTER94: { loaded: false, loading: false, lastAttemptAt: 0, status: "idle", recoverError: null },
    TIM_ROSTER_BASE: [],
    timAttState: { rosterCache: null, rosterCacheSig: "", overrides: [], overridesSig: "" },
    timAttUi: { kind: "prac", repKind: "prac", grp: 5, subject: "Pathology", repSubject: "Pathology" },
    timGoogleCloudLinkedEmails: {},
    TIM_GOOGLE_SESSION_KEY: "trust_in_med_google_session_v1",
    TIM_GOOGLE_USERS_KEY: "trust_in_med_google_users_v1",
    TIM_OFFLINE_SESSION_KEY: "trust_in_med_offline_session_v1",
    TIM_DEVICE_SESSION_KEY23: "tim_device_session_v1",
    TIM_OFFLINE_ROLES: ["Student", "Doctor", "Admin"],
    EXT_STORAGE_KEY: "trust_in_med_v3_platform_state",
    supabaseClient: cloud.client,
    supabaseCfg: { url: "https://example.supabase.co", anonKey: "anon" },
    showToast(msg, kind) { toasts.push(String(msg)); },
    renderApp() { sandbox.__renders = (sandbox.__renders || 0) + 1; },
    closeProdGate() {},
    __toasts: toasts,
    __renders: 0
  };
  sandbox.window.window = windowObj;
  const code = FN_NAMES.map(n => extractFn(html, n)).join("\n") +
    "\nthis.__out = {" + FN_NAMES.join(", ") + "};";
  vm.createContext(sandbox);
  vm.runInContext(code, sandbox);
  sandbox.__f = sandbox.__out;
  sandbox.__window = windowObj;
  return sandbox;
}

// ---- scenarios -------------------------------------------------------
const DOC_EMAIL = "dr.path@example.com";
const DOC_JOB = "777001"; // synthetic fixture number, not a real one
const DOC_ROW = { email: DOC_EMAIL, role: "Doctor", subject: "Pathology", name: "Dr Pathology",
  active: true, linkedStudentId: "", firstSeen: "", lastSeen: "", codeChangedAt: "",
  jobNumber: DOC_JOB, jobVerifiedAt: new Date().toISOString(), doctorType: "prac",
  pracGroup: "5", theoGroups: "" };

async function main() {
  const ls = new LS();

  // ============ S1: fresh entry, email + job number (owner's path) ====
  section("S1 — fresh entry with email + job number (the owner's path)");
  {
    const cloud = makeMockCloud();
    const sb = buildSandbox(cloud, ls, "entry");
    const f = sb.__f;
    const entry = await f.timGoogleEnterDoctorByJobNumber(DOC_EMAIL, DOC_JOB);
    // timGateEnterSession() is called WITHOUT await by the entry flow,
    // and the offline save runs at its tail — give it a tick to land.
    await new Promise(r => setTimeout(r, 150));
    check("S1 entry succeeds (portal opens)", !!(entry && entry.email), JSON.stringify(entry && entry.error ? entry : entry && entry.name));
    check("S1 session token minted into memory", typeof sb.__window.__timDoctorCode === "string" && sb.__window.__timDoctorCode.length === 64,
      "token=" + String(sb.__window.__timDoctorCode).slice(0, 12));
    check("S1 bound doctor held in memory with job number",
      !!(sb.__f.timBoundDoctor() && sb.__f.timBoundDoctor().jobNumber === DOC_JOB));
    check("S1 job number persisted to extState.doctorProfile",
      sb.extState.doctorProfile.googleJobNumber === DOC_JOB,
      "googleJobNumber=" + JSON.stringify(sb.extState.doctorProfile.googleJobNumber));
    const offRec = await f.timOfflineLoadSession();
    check("S1 offline record saved WITH the job number",
      !!(offRec && offRec.role === "Doctor" && offRec.jobNumber === DOC_JOB),
      "rec=" + JSON.stringify(offRec && { role: offRec.role, jobNumber: offRec.jobNumber, subject: offRec.subject }));
    const ok = await f.timRosterFetch94(true);
    check("S1 roster fetch succeeds right after entry", ok === true, "status=" + sb.TIM_ROSTER94.status);
    check("S1 roster holds the 6 group-5 names", sb.TIM_ROSTER_BASE.length === 6,
      "got " + sb.TIM_ROSTER_BASE.length);
    check("S1 tim_get_roster_for_doctor was the RPC used",
      cloud.rpcCalls.includes("tim_get_roster_for_doctor"), cloud.rpcCalls.join(","));
    global.__s1Ext = JSON.parse(ls.getItem("trust_in_med_v3_platform_state") || "null");
    global.__s1Session = JSON.parse(ls.getItem("trust_in_med_google_session_v1") || "null");
  }

  // ============ S1b: fresh entry, job-number-only =====================
  section("S1b — fresh entry with job number only");
  {
    const ls2 = new LS();
    const cloud = makeMockCloud();
    const sb = buildSandbox(cloud, ls2, "entry");
    const f = sb.__f;
    const entry = await f.timGoogleEnterDoctorByJobNumberOnly(DOC_JOB);
    await new Promise(r => setTimeout(r, 150));
    check("S1b entry succeeds", !!(entry && entry.email), JSON.stringify(entry && entry.error ? entry : entry && entry.name));
    check("S1b session token minted into memory",
      typeof sb.__window.__timDoctorCode === "string" && sb.__window.__timDoctorCode.length === 64);
    const offRec = await f.timOfflineLoadSession();
    check("S1b offline record saved WITH the job number",
      !!(offRec && offRec.role === "Doctor" && offRec.jobNumber === DOC_JOB),
      "rec=" + JSON.stringify(offRec && { role: offRec.role, jobNumber: offRec.jobNumber }));
    const ok = await f.timRosterFetch94(true);
    check("S1b roster fetch succeeds right after entry", ok === true, "status=" + sb.TIM_ROSTER94.status);
    check("S1b roster holds the 6 group-5 names", sb.TIM_ROSTER_BASE.length === 6,
      "got " + sb.TIM_ROSTER_BASE.length);
  }

  // ============ S2: RELOAD — the screenshot state =====================
  section("S2 — RELOAD after entry (memory wiped, localStorage kept; the screenshot state)");
  {
    const cloud = makeMockCloud();
    const sb = buildSandbox(cloud, ls, "reload", global.__s1Ext);
    const f = sb.__f;
    check("S2 precondition: session token is GONE from memory (reload)",
      !sb.__window.__timDoctorCode && !sb.__window.__timSessionCode);
    check("S2 precondition: bound doctor is GONE from memory (reload)",
      f.timBoundDoctor() === null);
    check("S2 precondition: extState still holds the job number durably",
      sb.extState.doctorProfile.googleJobNumber === DOC_JOB,
      "googleJobNumber=" + JSON.stringify(sb.extState.doctorProfile.googleJobNumber));
    const offBefore = await f.timOfflineLoadSession();
    check("S2 precondition: offline record still exists with the job number",
      !!(offBefore && offBefore.role === "Doctor" && offBefore.jobNumber === DOC_JOB),
      "rec=" + JSON.stringify(offBefore && { role: offBefore.role, jobNumber: offBefore.jobNumber }));
    const ok = await f.timRosterFetch94(true);
    const banner = f.timAttRosterEmptyBannerHtml();
    console.log("    [S2] fetch returned=" + ok + " status=" + sb.TIM_ROSTER94.status +
      " recoverError=" + sb.TIM_ROSTER94.recoverError + " roster=" + sb.TIM_ROSTER_BASE.length +
      " rpc=" + cloud.rpcCalls.join(","));
    check("S2 roster loads after reload (names appear)", ok === true && sb.TIM_ROSTER_BASE.length === 6,
      "status=" + sb.TIM_ROSTER94.status + " recoverError=" + sb.TIM_ROSTER94.recoverError + " roster=" + sb.TIM_ROSTER_BASE.length);
    check("S2 no empty-sheet banner after reload", banner === "",
      banner.replace(/<[^>]+>/g, "").slice(0, 120));
    // The retry button the owner pressed:
    const ok2 = await (async () => { await f.timRosterRetry94(); return sb.TIM_ROSTER94.loaded; })();
    check("S2 retry button recovers the sheet", ok2 === true && sb.TIM_ROSTER_BASE.length === 6,
      "status=" + sb.TIM_ROSTER94.status + " roster=" + sb.TIM_ROSTER_BASE.length);
  }

  // ============ S2b: reload, users cache populated ====================
  section("S2b — reload with the local users cache populated (candidate 2 only)");
  {
    const lsB = new LS();
    for (const k of ls.keys()) lsB.setItem(k, ls.getItem(k));
    lsB.setItem("trust_in_med_google_users_v1", JSON.stringify([DOC_ROW]));
    lsB.removeItem("trust_in_med_offline_session_v1"); // isolate candidate 2
    const cloud = makeMockCloud();
    const sb = buildSandbox(cloud, lsB, "reload", global.__s1Ext);
    const f = sb.__f;
    const ok = await f.timRosterFetch94(true);
    console.log("    [S2b] fetch returned=" + ok + " status=" + sb.TIM_ROSTER94.status +
      " recoverError=" + sb.TIM_ROSTER94.recoverError + " roster=" + sb.TIM_ROSTER_BASE.length);
    check("S2b roster loads via the users-row candidate", ok === true && sb.TIM_ROSTER_BASE.length === 6,
      "status=" + sb.TIM_ROSTER94.status + " recoverError=" + sb.TIM_ROSTER94.recoverError);
  }

  // ============ S2c: reload, offline record deleted ===================
  section("S2c — reload with the offline record deleted (candidates 1+2 gone)");
  {
    const lsC = new LS();
    for (const k of ls.keys()) lsC.setItem(k, ls.getItem(k));
    lsC.removeItem("trust_in_med_offline_session_v1");
    const cloud = makeMockCloud();
    const sb = buildSandbox(cloud, lsC, "reload", global.__s1Ext);
    const f = sb.__f;
    const offBefore = await f.timOfflineLoadSession();
    check("S2c precondition: offline record is gone", offBefore === null);
    check("S2c precondition: users cache is empty on this device",
      f.timGoogleLoadUsers().length === 0);
    const ok = await f.timRosterFetch94(true);
    const banner = f.timAttRosterEmptyBannerHtml();
    console.log("    [S2c] fetch returned=" + ok + " status=" + sb.TIM_ROSTER94.status +
      " recoverError=" + sb.TIM_ROSTER94.recoverError + " roster=" + sb.TIM_ROSTER_BASE.length);
    console.log("    [S2c] banner: " + banner.replace(/<[^>]+>/g, "").slice(0, 160));
    check("S2c roster loads from the durable extState job number alone",
      ok === true && sb.TIM_ROSTER_BASE.length === 6,
      "status=" + sb.TIM_ROSTER94.status + " recoverError=" + sb.TIM_ROSTER94.recoverError + " roster=" + sb.TIM_ROSTER_BASE.length);
    check("S2c recovery re-binds the doctor in memory (portal whole again)",
      !!(f.timBoundDoctor() && f.timBoundDoctor().jobNumber === DOC_JOB),
      "bound=" + JSON.stringify(f.timBoundDoctor() && f.timBoundDoctor().jobNumber));
    check("S2c banner names the true failure (not a misleading 'session ended')",
      banner === "" || /رقم الوظيفة|وظيفة/.test(banner),
      banner.replace(/<[^>]+>/g, "").slice(0, 120));
  }

  // ============ S3: mint RPC fails server-side ========================
  section("S3 — mint RPC errors server-side (the other possible real-phone cause)");
  {
    const ls3 = new LS();
    const cloud = makeMockCloud({ mintFails: "rpc_error" });
    const sb = buildSandbox(cloud, ls3, "entry");
    const f = sb.__f;
    const entry = await f.timGoogleEnterDoctorByJobNumber(DOC_EMAIL, DOC_JOB);
    await new Promise(r => setTimeout(r, 150));
    check("S3 entry fails closed when the mint fails (Batch 10 cell 94)", !!(entry && entry.error === "mint-failed"));
    check("S3 no token in memory when the mint fails", !sb.__window.__timDoctorCode);
    const ok = await f.timRosterFetch94(true);
    const banner = f.timAttRosterEmptyBannerHtml();
    console.log("    [S3] fetch returned=" + ok + " status=" + sb.TIM_ROSTER94.status +
      " recoverError=" + sb.TIM_ROSTER94.recoverError + " roster=" + sb.TIM_ROSTER_BASE.length);
    console.log("    [S3] banner: " + banner.replace(/<[^>]+>/g, "").slice(0, 160));
    check("S3 failure is named as a MINT failure, not 'session ended'",
      entry && entry.error === "mint-failed",
      "entry=" + JSON.stringify(entry));
    check("S3 no names are shown when the mint fails (fail closed, honest)",
      sb.TIM_ROSTER_BASE.length === 0);
  }

  console.log("\n==== RESULT: " + pass + " passed, " + fail + " failed ====");
  if (fail) { console.log("FAILED: " + failures.join(" | ")); process.exit(1); }
  process.exit(0); // pending timWithTimeout timers would otherwise linger ~8s
}

main().catch(e => { console.error("HARNESS CRASH:", e && e.stack || e); process.exit(2); });
