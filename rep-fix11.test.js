// =====================================================================
// TRUST IN MED — Phase 2 Fix 11 (scoping-leak fix) harness.
// Self-contained, no dependencies: `node rep-fix11.test.js`
// — exits 0 when every check passes.
//
// Owner report (2026-12-10, real phone): an announcement, a lecture
// file (ملزمة) or a schedule published for ONE group — or for
// girls-only / boys-only — reaches ALL students. Any leak is a fail.
//
// Live DB verification folded in (2026-12-10 20:09 +03, read-only):
//   * tim_lecture_files: ZERO rows — no lecture file ever reached
//     the cloud table. The "spread" was a LOCAL-only file on a
//     shared device (Google-only sign-in holds no access code, so
//     the 13-arg upload refused it) and/or a schedule entry
//     published to all scopes (S1/S2). This harness proves the
//     upload now fails closed with its scope, and names the true
//     reason on failure instead of "session expired".
//   * tim_announcements: exactly 1 row, scoped prac-9 — the leak
//     is on the READ side (A2): shared-code students read the
//     unscoped list. This harness proves students never take that
//     path any more.
//   * tim_published_schedule: 1 'official' row, payload still
//     carries per-group prac/theo keys — students must never read
//     it. This harness proves the student portals use the
//     batch-public reader only.
//   * tim_doctor_plans: 3 rows, no group column, items carry only
//     batch='Batch 11' — legacy batch-wide plans, visible to all
//     BY DESIGN in the scoped reader. NOT fixed here (new plans
//     already carry targetGroup); noted in the report.
//
// Layers (same pattern as role-publish-audit.test.js):
//   1. Unit tests of the pure helpers, extracted from index.html
//      and evaluated in a vm sandbox with stubbed state/globals.
//   2. Lifecycle simulation on a mock cloud implementing the NEW
//      server semantics: announcements (scoped read / post with
//      scope), publish funnel (no-scope throws, report-only,
//      single-scope, staged scopes), uploads (empty-target
//      refused, outbox drops target-less metas).
//   3. Static wiring tests: gates, RPC names, toasts, SQL shape,
//      deploy order, no secrets.
//   4. JS syntax check: the main inline <script> block compiles.
// NOTE: no live Supabase here — every cloud answer is a fixture.
// The owner still confirms on a real phone (see the Fix 11
// report's "exact owner device tests").
// =====================================================================
"use strict";
const fs = require("fs");
const path = require("path");
const vm = require("node:vm");

const ROOT = __dirname;
const html = (fs.readFileSync(path.join(ROOT, "index.html"), "utf8") + (fs.existsSync(path.join(ROOT,"tim-app.js"))?fs.readFileSync(path.join(ROOT,"tim-app.js"),"utf8"):""));
const sql = fs.readFileSync(path.join(ROOT, "tim_upload_target_required_fix11.sql"), "utf8");
const deploy = fs.readFileSync(path.join(ROOT, "deploy.sql"), "utf8");

let pass = 0, fail = 0;
const failures = [];
function check(name, cond, extra) {
  if (cond) { pass++; console.log("  PASS " + name); }
  else { fail++; failures.push(name); console.log("  FAIL " + name + (extra ? " — " + extra : "")); }
}
function section(title) { console.log("\n" + title); }

// ---- extraction helpers (same as role-publish-audit.test.js) ---------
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
section("1. Unit — announcement normalizer + scope visibility (A2)");
{
  // FIX 23 cells 24-27: visibility delegates to the Fix 23 helpers
  // and fails CLOSED (unknown/missing scope hidden, no ALL default
  // for readers) — expectations below updated from the old
  // fail-open pins for that reason.
  const fns = loadFns(["timFix23AnnScopeParse23", "timFix23AnnVisibleForStudent23", "timAnnNormalize84", "timAnnScopeVisibleForStudent84", "timFix3ScopeLabel"], {
    timLinkedStudentGroups: () => ({ prac: "17", theo: "B", batch: "Batch 11" })
  });
  const norm = fns.timAnnNormalize84([
    { id: "9", title: "t", body: "b", created_by: "x", created_by_role: "Admin", created_by_email: "a@x", target_scope: "prac-9", created_at: "2026-12-10T10:00:00Z", expires_at: "2026-12-17T10:00:00Z" },
    { id: "8", title: "t2", body: "b2" }
  ]);
  check("A2: normalizer keeps target_scope + created_by_email", norm.length === 2 && norm[0].target_scope === "prac-9" && norm[0].created_by_email === "a@x");
  check("A2: normalizer missing scope stays empty for readers (Fix 23 fail-closed)", norm[1].target_scope === "");
  check("A2: ALL visible to a boy (prac 17 / theo B)", fns.timAnnScopeVisibleForStudent84("ALL") === true);
  check("A2: theo-B visible to a boy", fns.timAnnScopeVisibleForStudent84("theo-B") === true);
  check("A2: theo-A HIDDEN from a boy (girls-only leak = fail)", fns.timAnnScopeVisibleForStudent84("theo-A") === false);
  check("A2: prac-17 visible to group 17", fns.timAnnScopeVisibleForStudent84("prac-17") === true);
  check("A2: prac-9 HIDDEN from group 17", fns.timAnnScopeVisibleForStudent84("prac-9") === false);
  check("A2: prac-5 HIDDEN from group 17", fns.timAnnScopeVisibleForStudent84("prac-5") === false);
  const girlFns = loadFns(["timFix23AnnScopeParse23", "timFix23AnnVisibleForStudent23", "timAnnScopeVisibleForStudent84"], {
    timLinkedStudentGroups: () => ({ prac: "3", theo: "A", batch: "Batch 11" })
  });
  check("A2: theo-A visible to a girl", girlFns.timAnnScopeVisibleForStudent84("theo-A") === true);
  check("A2: theo-B HIDDEN from a girl", girlFns.timAnnScopeVisibleForStudent84("theo-B") === false);
  check("A2: prac-3 visible to group 3", girlFns.timAnnScopeVisibleForStudent84("prac-3") === true);
  check("A2: unknown scope hidden (Fix 23 fail-closed)", fns.timAnnScopeVisibleForStudent84("weird-scope") === false);
  check("A2: missing scope hidden (Fix 23 fail-closed)", fns.timAnnScopeVisibleForStudent84("") === false && fns.timAnnScopeVisibleForStudent84(null) === false);
}

section("1a. Unit — scope ids from targets + labels (S1)");
{
  const fns = loadFns(["timFix11ScopeFromTargetGroup", "timFix11ScopesFromItems", "timFix11ScopeLabels", "timFix3ScopeLabel"], {});
  check("S1: 'Practical Group 05' -> prac-5", fns.timFix11ScopeFromTargetGroup("Practical Group 05") === "prac-5");
  check("S1: 'Practical Group 17' -> prac-17", fns.timFix11ScopeFromTargetGroup("Practical Group 17") === "prac-17");
  check("S1: 'Group B' -> theo-B", fns.timFix11ScopeFromTargetGroup("Group B") === "theo-B");
  check("S1: 'Group A – البنات' -> theo-A", fns.timFix11ScopeFromTargetGroup("Group A – البنات") === "theo-A");
  check("S1: unparseable target -> null (caller must refuse, never 'all')", fns.timFix11ScopeFromTargetGroup("mystery") === null && fns.timFix11ScopeFromTargetGroup("") === null && fns.timFix11ScopeFromTargetGroup(null) === null);
  const scopes = fns.timFix11ScopesFromItems([
    { targetGroup: "Practical Group 05" }, { targetGroup: "Practical Group 05" },
    { targetGroup: "Group B" }, { targetGroup: "mystery" }, {}
  ]);
  check("S1: scopes from items dedupes + drops unknowns", JSON.stringify(scopes) === JSON.stringify(["prac-5", "theo-B"]), JSON.stringify(scopes));
  const labels = fns.timFix11ScopeLabels(["prac-5", "theo-A"]);
  check("S1: scope labels name the groups (not 'للجميع')", labels.indexOf("5") !== -1 && labels.indexOf("البنات") !== -1 && labels.indexOf("للجميع") === -1, labels);
}

section("1b. Unit — publish scope normalizer (S2): never defaults to ALL");
{
  const groups = [];
  for (let n = 1; n <= 19; n++) groups.push({ id: n });
  const fns = loadFns(["timFix11NormalizePublishScope"], {});
  function throws(fn) { try { fn(); return false; } catch (e) { return true; } }
  check("S2: missing scope THROWS (was: all 21 scopes)", throws(() => fns.timFix11NormalizePublishScope(undefined, groups)));
  check("S2: null scope THROWS", throws(() => fns.timFix11NormalizePublishScope(null, groups)));
  check("S2: empty scope THROWS", throws(() => fns.timFix11NormalizePublishScope("", groups)));
  check("S2: unknown scope THROWS", throws(() => fns.timFix11NormalizePublishScope("bogus", groups)));
  check("S2: empty array THROWS", throws(() => fns.timFix11NormalizePublishScope([], groups)));
  check("S2: 'report-only' -> reportOnly, zero scopes", (() => { const r = fns.timFix11NormalizePublishScope("report-only", groups); return r.reportOnly === true && r.scopes.length === 0; })());
  check("S2: 'all' (explicit) -> 21 scopes", (() => { const r = fns.timFix11NormalizePublishScope("all", groups); return r.reportOnly === false && r.scopes.length === 21; })());
  check("S2: 'theo-A' -> one scope", (() => { const r = fns.timFix11NormalizePublishScope("theo-A", groups); return r.scopes.length === 1 && r.scopes[0].kind === "theo" && r.scopes[0].group === "A"; })());
  check("S2: ['prac-5','theo-B'] -> two scopes", (() => { const r = fns.timFix11NormalizePublishScope(["prac-5", "theo-B"], groups); return r.scopes.length === 2 && r.scopes[0].group === 5 && r.scopes[1].group === "B"; })());
  check("S2: array with one bad id still publishes the good one", (() => { const r = fns.timFix11NormalizePublishScope(["prac-5", "bogus"], groups); return r.scopes.length === 1 && r.scopes[0].group === 5; })());
}

section("1c. Unit — Rep upload groups fail closed (L1) + reason texts (L1/L3)");
{
  const fns = loadFns(["timRepUploadGroups", "timMultiGroupParse", "timLfReasonText"], {});
  check("L1: empty meta -> [] (was: ['All'])", JSON.stringify(fns.timRepUploadGroups({})) === "[]");
  check("L1: null meta -> []", JSON.stringify(fns.timRepUploadGroups(null)) === "[]");
  check("L1: empty targetGroup -> []", JSON.stringify(fns.timRepUploadGroups({ targetGroup: "" })) === "[]");
  check("L1: EXPLICIT 'All' still passes through", JSON.stringify(fns.timRepUploadGroups({ targetGroups: ["All"] })) === '["All"]');
  check("L1: explicit targetGroups win", JSON.stringify(fns.timRepUploadGroups({ targetGroups: ["Practical Group 05", "Practical Group 17"] })) === '["Practical Group 05","Practical Group 17"]');
  check("L1: encoded multi-group value parses back to labels", JSON.stringify(fns.timRepUploadGroups({ targetGroup: "Practical Group 05 | Practical Group 17" })) === '["Practical Group 05","Practical Group 17"]');
  check("L1: reason text for target_group_required names the fix", fns.timLfReasonText({ error: "target_group_required" }).indexOf("مجموعة") !== -1);
  check("L3: reason text for rep_session_required names Google sign-in", fns.timLfReasonText({ error: "rep_session_required" }).indexOf("Google") !== -1);
  check("L3: reason text for a non-Rep Google account names the promotion step", fns.timLfReasonText({ error: "not authorized: a Representative Google sign-in is required to upload" }).indexOf("مندوب") !== -1);
  check("L3: reason text for google-only-no-code names the access code", fns.timLfReasonText({ reason: "google-only-no-code" }).indexOf("رمز") !== -1);
}

section("1d. Unit — staged scopes diff (S2)");
{
  const mk = (snapGroups, snapTheo, curGroups, curTheo) => loadFns(["timFix11StagedScopes"], {
    timStage: { active: true, snapshot: (snapGroups === null ? null : { groups: snapGroups, theo: snapTheo }), count: 1, source: "ai" },
    state: { groups: curGroups, theoSchedule: curTheo }
  });
  const g5old = { id: 5, name: "Group 5", lectures: [{ subject: "Pathology" }] };
  const g5new = { id: 5, name: "Group 5", lectures: [{ subject: "Pathology" }, { subject: "Micro" }] };
  const g17 = { id: 17, name: "Group 17", lectures: [] };
  check("S2: no snapshot -> null (caller must refuse)", mk(null, {}, [g5old], {}).timFix11StagedScopes() === null);
  check("S2: unchanged grids -> [] (report-only)", JSON.stringify(mk([g5old, g17], { A: {}, B: {} }, [g5old, g17], { A: {}, B: {} }).timFix11StagedScopes()) === "[]");
  check("S2: changed prac group -> ['prac-5']", JSON.stringify(mk([g5old, g17], { A: {}, B: {} }, [g5new, g17], { A: {}, B: {} }).timFix11StagedScopes()) === '["prac-5"]');
  check("S2: changed theo-A grid -> ['theo-A']", JSON.stringify(mk([g5old], { A: { Sat: [] }, B: {} }, [g5old], { A: { Sat: [{ subject: "Pathology" }] }, B: {} }).timFix11StagedScopes()) === '["theo-A"]');
  check("S2: changed prac + theo -> both scopes", JSON.stringify(mk([g5old], { A: {}, B: {} }, [g5new], { A: {}, B: { Sun: [{ subject: "Micro" }] } }).timFix11StagedScopes()) === '["prac-5","theo-B"]');
}

// ================= 2. LIFECYCLE — ANNOUNCEMENTS ========================
async function sectionAnnouncements() {
  section("2. Lifecycle — announcements: students never read the unscoped list (A2)");
  const GROUPS = { "27120001": { prac: 17, theo: "B" }, "27120002": { prac: 3, theo: "A" } };
  function freshRows() {
    return [
      { id: "a-all", title: "عام للجميع", body: "b", created_by: "الإدارة", created_by_role: "Admin", created_at: "2026-12-10T10:00:00Z", expires_at: "2026-12-17T10:00:00Z", target_scope: "ALL" },
      { id: "a-girls", title: "بنات فقط", body: "b", created_by: "الإدارة", created_by_role: "Admin", created_at: "2026-12-10T10:01:00Z", expires_at: "2026-12-17T10:00:00Z", target_scope: "theo-A" },
      { id: "a-boys", title: "عيال فقط", body: "b", created_by: "الإدارة", created_by_role: "Admin", created_at: "2026-12-10T10:02:00Z", expires_at: "2026-12-17T10:00:00Z", target_scope: "theo-B" },
      { id: "a-p9", title: "عملي 9", body: "b", created_by: "الإدارة", created_by_role: "Admin", created_at: "2026-12-10T10:03:00Z", expires_at: "2026-12-17T10:00:00Z", target_scope: "prac-9" },
      { id: "a-p17", title: "عملي 17", body: "b", created_by: "الإدارة", created_by_role: "Admin", created_at: "2026-12-10T10:04:00Z", expires_at: "2026-12-17T10:00:00Z", target_scope: "prac-17" }
    ];
  }
  function scopeVisible(scope, g) {
    if (!scope || scope === "ALL") return true;
    if (scope === "theo-A") return g.theo === "A";
    if (scope === "theo-B") return g.theo === "B";
    const m = String(scope).match(/^prac-(\d{1,2})$/);
    if (m) return String(g.prac) === String(parseInt(m[1], 10));
    return true;
  }
  function makeSandbox(role, regId, opts) {
    const rows = (opts && opts.rows) || freshRows();
    const calls = [];
    const toasts = [];
    const annState = { items: [], fetching: false, lastFetchAt: 0, sig: "", loaded: false, available: true, chimedFor: null, myMissing: false };
    const extState = { studentProfile: regId ? { studentId: regId } : null, announcements: [] };
    const ui = { role: role, activeView: "announcements" };
    const rpc = async (name, args) => {
      calls.push({ name: name, args: JSON.parse(JSON.stringify(args || {})) });
      if (name === "tim_list_my_announcements") {
        const g = GROUPS[String(args.p_reg_id)] || null;
        if (!g) return { ok: true, data: { ok: false, error: "unknown student" } };
        // NEW server semantics: filter by the student's own groups.
        // (opts.wrongServer makes the mock return EVERYTHING, to
        // prove the client-side defence-in-depth filter.)
        const out = (opts && opts.wrongServer) ? rows.slice() : rows.filter(r => scopeVisible(r.target_scope, g));
        return { ok: true, data: out };
      }
      if (name === "tim_list_announcements") return { ok: true, data: rows.slice() };
      if (name === "tim_rep_list_announcements") return { ok: true, data: rows.slice() };
      if (name === "tim_post_announcement" || name === "tim_rep_post_announcement") {
        const id = "new-" + (rows.length + 1);
        rows.push({ id: id, title: args.p_title, body: args.p_body, created_by: name === "tim_rep_post_announcement" ? "المندوب" : "الإدارة", created_by_role: name === "tim_rep_post_announcement" ? "Representative" : "Admin", created_by_email: name === "tim_rep_post_announcement" ? "rep@test" : "", created_at: "2026-12-10T11:00:00Z", expires_at: "2026-12-17T10:00:00Z", target_scope: args.p_target_scope || "ALL" });
        return { ok: true, data: { ok: true, id: id } };
      }
      return { ok: false, kind: "missing" };
    };
    const fns = loadFns(
      ["timFix23AnnScopeParse23", "timFix23RepTheo23", "timFix23AnnVisibleForRep23", "timFix23AnnVisibleForDoctor23", "timFix23AnnVisibleForStudent23", "timFix23AnnVisibleItems23", "timFix23AnnScopeValuesForRep23", "timAnnFetch84", "timAnnFetch84Inner24", "tim92AnnProof", "timAnnFetchMy84", "timAnnNormalize84", "timAnnScopeVisibleForStudent84", "timAnnOnFetch84", "timAnnUnread84", "timAnnSeenMarker84", "timAnnSetSeenMarker84", "timAnnInitMarker84", "timAnnSetInitMarker84", "timAnnBadgeSync84", "timAnnSessionCode84", "timFix23AnnLive23", "timFix23AnnDupKey23", "timFix23AnnIsDup23", "timAnnPost84", "timAnnPost84Inner", "timAnnMarkSeen84", "timFix24AnnIdentity24", "timFix24AnnMarkIds24", "timFix3ScopeLabel"],
      {
        ui: ui, extState: extState, timAnn84State: annState,
        timLinkedStudentGroups: () => (regId && GROUPS[String(regId)] ? { prac: String(GROUPS[String(regId)].prac), theo: GROUPS[String(regId)].theo, batch: "Batch 11" } : null),
        timGetAnySessionCode: () => (opts && opts.code !== undefined ? opts.code : "STU-CODE"),
        timGetSessionCode: () => (opts && opts.code !== undefined ? opts.code : "STU-CODE"),
        timAnnRpc84: rpc, renderApp: () => {},
        showToast: (t) => { toasts.push(String(t)); },
        timSessionActorEmail: () => (role === "Representative" ? "rep@test" : ""),
        timFix19MyRepScope19: () => "girls",
        timBoundDoctor: () => null,
        saveExtState: () => {}
      }
    );
    return { fns: fns, calls: calls, toasts: toasts, annState: annState, rows: rows, ui: ui, extState: extState };
  }

  // --- the live case: the owner's prac-9 test row -------------------
  {
    const s = makeSandbox("Student", "27120001", {});
    const items = await s.fns.timAnnFetch84(true);
    const ids = items.map(a => a.id);
    check("A2: boy (prac 17 / theo B) sees ALL + theo-B + prac-17 only", JSON.stringify(ids) === JSON.stringify(["a-p17", "a-boys", "a-all"]), JSON.stringify(ids));
    check("A2: boy NEVER called the unscoped list (shared-code leak closed)", s.calls.filter(c => c.name === "tim_list_announcements").length === 0, JSON.stringify(s.calls.map(c => c.name)));
    check("A2: boy read through the scoped RPC", s.calls.filter(c => c.name === "tim_list_my_announcements").length === 1);
    check("A2: boy does NOT see the owner's prac-9 row", ids.indexOf("a-p9") === -1);
    check("A2: boy does NOT see the girls-only row", ids.indexOf("a-girls") === -1);
  }
  {
    const s = makeSandbox("Student", "27120002", {});
    const items = await s.fns.timAnnFetch84(true);
    const ids = items.map(a => a.id);
    check("A2: girl (prac 3 / theo A) sees ALL + theo-A only (no prac-3 row exists)", JSON.stringify(ids) === JSON.stringify(["a-girls", "a-all"]), JSON.stringify(ids));
    check("A2: girl NEVER called the unscoped list", s.calls.filter(c => c.name === "tim_list_announcements").length === 0);
    check("A2: girl does NOT see the boys-only row", ids.indexOf("a-boys") === -1);
    check("A2: girl does NOT see prac-9 / prac-17 rows", ids.indexOf("a-p9") === -1 && ids.indexOf("a-p17") === -1);
  }
  {
    // Defence in depth: even if the server wrongly returns
    // everything, the client drops out-of-scope rows.
    const s = makeSandbox("Student", "27120001", { wrongServer: true });
    const items = await s.fns.timAnnFetch84(true);
    const ids = items.map(a => a.id);
    check("A2: defence-in-depth — a wrong server row is still filtered client-side", JSON.stringify(ids) === JSON.stringify(["a-p17", "a-boys", "a-all"]), JSON.stringify(ids));
  }
  {
    // Staff keep the unscoped list (they manage it).
    const s = makeSandbox("Super Admin", null, { code: "SA-CODE" });
    const items = await s.fns.timAnnFetch84(true);
    check("A2: Super Admin still reads the full (unscoped) list", items.length === 5, String(items.length));
    check("A2: Super Admin call went to the staff list", s.calls.filter(c => c.name === "tim_list_announcements").length === 1);
  }
  {
    // Representative keeps his JWT list (Fix 12 branch preserved).
    const s = makeSandbox("Representative", null, { code: null });
    const items = await s.fns.timAnnFetch84(true);
    // FIX 23 cells 24/31: girls' Rep list is gender-scoped
    // (ALL + theo-A + prac-9 = 3 of the 5 mock rows).
    check("A2: Representative reads via JWT Rep list, gender-scoped", items.length === 3 && s.calls.filter(c => c.name === "tim_rep_list_announcements").length === 1, JSON.stringify(items.map(a => a.id)));
  }
  {
    // A1: posting with a scope forwards it to the server, and the
    // success toast names the groups reached.
    const s = makeSandbox("Admin", null, { code: "ADMIN-CODE" });
    await s.fns.timAnnPost84("اختبار عملي 5", "تفاصيل", 168, "prac-5");
    const post = s.calls.filter(c => c.name === "tim_post_announcement")[0];
    check("A1: Admin post forwards p_target_scope prac-5 (was: ALL)", post && post.args.p_target_scope === "prac-5", JSON.stringify(post && post.args));
    check("A1: success toast names the reached group", s.toasts.some(t => t.indexOf("المجموعة 5") !== -1), JSON.stringify(s.toasts));
    check("A1: posted row re-lists with its scope", s.annState.items.some(a => a.id === "new-6" && a.target_scope === "prac-5"));
  }
  {
    // A1: girls-only post from the Rep path (Fix 12 branch).
    const s = makeSandbox("Representative", null, { code: null });
    await s.fns.timAnnPost84("بنات فقط", "تفاصيل", 168, "theo-A");
    const post = s.calls.filter(c => c.name === "tim_rep_post_announcement")[0];
    check("A1: Rep post forwards p_target_scope theo-A", post && post.args.p_target_scope === "theo-A", JSON.stringify(post && post.args));
    check("A1: Rep success toast names Group A (البنات)", s.toasts.some(t => t.indexOf("البنات") !== -1), JSON.stringify(s.toasts));
  }
}

// ================= 3. LIFECYCLE — PUBLISH FUNNEL ======================
async function sectionPublish() {
  section("3. Lifecycle — publish funnel: scope required, report-only, staged scopes (S1/S2)");
  const GROUPS19 = [];
  for (let n = 1; n <= 19; n++) GROUPS19.push({ id: n, name: "Group " + n, lectures: [] });

  function makePubSandbox(role) {
    const calls = { bundle: [], scope: [], schedule: [], fetchScopes: 0 };
    const cloud = { scopes: {} };
    const state = {
      isDemoMode: false, groups: JSON.parse(JSON.stringify(GROUPS19)),
      theoSchedule: { A: {}, B: {} },
      publishedScheduleCache: null, publishedReportCache: null, meta: {}
    };
    const ledgerPub = { busy: false, pending: false };
    const pub = {
      state: state, ui: { role: role || "Admin" },
      timLedgerCloudPub: ledgerPub,
      timGetAnySessionCode: () => "ADMIN-CODE",
      timGetSessionCode: () => "ADMIN-CODE",
      timBuildReportPayload: () => ({ subjects: [] }),
      timBuildCatalogsAddition: () => null,
      timFetchPublishedSchedule: async () => ({}),
      timMergePayloadPreserve: (cur, add) => Object.assign({}, cur, add),
      timBuildScopeFragment: (kind, group) => ({ scope: "sched-" + kind + "-" + group, kind: kind, group: group }),
      timStagePendingSnapshot: () => null,
      timPublishBundleRpc: async (code, frags, merged) => { calls.bundle.push({ code: code, frags: frags.map(f => f.scope), merged: merged }); frags.forEach(f => { cloud.scopes[f.scope] = f; }); return { ok: true }; },
      timRepPublishBundleRpc: async (frags, merged) => { calls.bundle.push({ frags: frags.map(f => f.scope), merged: merged }); frags.forEach(f => { cloud.scopes[f.scope] = f; }); return { ok: true }; },
      timMergeScopeIntoCache: (cache, frag) => { const out = { scopes: Object.assign({}, (cache && cache.scopes) || {}) }; out.scopes[frag.scope] = frag; return out; },
      timSec70NotePublish: () => {},
      timPublishScopeRpc: async (code, frag) => { calls.scope.push(frag.scope); cloud.scopes[frag.scope] = frag; return { ok: true }; },
      timRepPublishScopeRpc: async (frag) => { calls.scope.push(frag.scope); cloud.scopes[frag.scope] = frag; return { ok: true }; },
      timPublishScheduleRpc: async (code, merged) => { calls.schedule.push(merged); return { ok: true }; },
      timRepPublishScheduleRpc: async (merged) => { calls.schedule.push(merged); return { ok: true }; },
      timRepGetPublishedScopes: async () => ({ scopes: cloud.scopes }),
      timFetchPublishedScopes: async () => { calls.fetchScopes++; return { scopes: cloud.scopes }; },
      timEmptyScopeCache: () => ({ scopes: {} }),
      saveState: () => {},
      showToast: () => {}
    };
    const fns = loadFns(
      ["timPublishAllToCloud", "timFix11NormalizePublishScope", "timFix6PublishApproved", "timFix11ScopeFromTargetGroup", "timFix11ScopesFromItems", "timFix11ScopeLabels", "timFix3ScopeLabel"],
      pub
    );
    return { fns: fns, calls: calls, cloud: cloud, state: state, ledgerPub: ledgerPub, pub: pub };
  }

  {
    const s = makePubSandbox("Admin");
    let threw = null;
    try { await s.fns.timPublishAllToCloud("ADMIN-CODE"); } catch (e) { threw = e; }
    check("S2: publish with NO scope THROWS (was: all 21 scopes)", threw !== null && String(threw.message).indexOf("نطاق النشر") !== -1, threw ? String(threw.message) : "no throw");
    check("S2: failed no-scope publish wrote NOTHING to the cloud", s.calls.bundle.length === 0 && s.calls.scope.length === 0 && s.calls.schedule.length === 0);
  }
  {
    const s = makePubSandbox("Admin");
    await s.fns.timPublishAllToCloud("ADMIN-CODE", "report-only");
    check("S2: report-only publishes the report row, no scopes", s.calls.schedule.length === 1 && s.calls.bundle.length === 0 && s.calls.scope.length === 0, JSON.stringify({ b: s.calls.bundle.length, s: s.calls.scope.length, r: s.calls.schedule.length }));
    check("S2: report-only still verifies (re-reads the cloud)", s.calls.fetchScopes === 1);
    check("S2: report-only never touches the legacy prac/theo keys", s.calls.schedule[0] && !("prac" in s.calls.schedule[0]) && !("theo" in s.calls.schedule[0]));
  }
  {
    const s = makePubSandbox("Admin");
    await s.fns.timPublishAllToCloud("ADMIN-CODE", "all");
    check("S2: explicit 'all' publishes all 21 scopes in one bundle", s.calls.bundle.length === 1 && s.calls.bundle[0].frags.length === 21, JSON.stringify(s.calls.bundle.map(b => b.frags.length)));
    check("S2: explicit 'all' does NOT fall through to per-scope calls", s.calls.scope.length === 0);
  }
  {
    const s = makePubSandbox("Admin");
    await s.fns.timPublishAllToCloud("ADMIN-CODE", ["prac-5"]);
    check("S2: single-scope publish touches ONLY prac-5", s.calls.bundle.length === 1 && JSON.stringify(s.calls.bundle[0].frags) === '["sched-prac-5"]', JSON.stringify(s.calls.bundle));
  }
  {
    // S1: approve-draft publishes only the approved items' scopes.
    const s = makePubSandbox("Admin");
    let threw = null;
    try { await s.fns.timFix6PublishApproved([]); } catch (e) { threw = e; }
    check("S1: approve with no derivable scope REFUSES (was: 'all')", threw !== null && String(threw.message).indexOf("نطاق النشر") !== -1, threw ? String(threw.message) : "no throw");
    const r = await s.fns.timFix6PublishApproved(["prac-5", "theo-B"]);
    check("S1: approve publishes exactly the approved scopes", r.ok === true && JSON.stringify(r.scopes) === '["prac-5","theo-B"]' && s.calls.bundle.length === 1 && s.calls.bundle[0].frags.length === 2, JSON.stringify(s.calls.bundle.map(b => b.frags)));
  }
  {
    // S2: ledger / catalog / report saves publish the report only.
    const s = makePubSandbox("Admin");
    const pub = s.fns;
    const ledger = loadFns(["timLedgerCloudPublishNow", "timLedgerCloudPublishKick", "timLedgerHasSessionCode"], {
      timLedgerCloudPub: s.ledgerPub, timGetSessionCode: () => "ADMIN-CODE",
      timPublishAllToCloud: async (code, scope) => { s.calls.schedule.push({ __ledger: true, scope: scope }); return { ok: true }; },
      showToast: () => {}
    });
    const nowRes = await ledger.timLedgerCloudPublishNow();
    check("S2: ledger save publishes 'report-only' (was: silent all-scopes re-publish)", nowRes.ok === true && s.calls.schedule.length === 1 && s.calls.schedule[0].scope === "report-only", JSON.stringify(s.calls.schedule));
    const cat = loadFns(["timCatalogsAutoPublish"], {
      timGetSessionCode: () => "ADMIN-CODE", timLedgerCloudPub: s.ledgerPub,
      timPublishAllToCloud: async (code, scope) => { s.calls.schedule.push({ __catalog: true, scope: scope }); return { ok: true }; }
    });
    cat.timCatalogsAutoPublish();
    await new Promise(r => setTimeout(r, 10));
    check("S2: catalog save publishes 'report-only'", s.calls.schedule.some(c => c.__catalog && c.scope === "report-only"), JSON.stringify(s.calls.schedule));
    const rep = loadFns(["timPublishReportToCloud"], {
      timPublishAllToCloud: async (code, scope) => { s.calls.schedule.push({ __report: true, scope: scope }); return { ok: true }; }
    });
    await rep.timPublishReportToCloud("ADMIN-CODE");
    check("S2: report publish publishes 'report-only'", s.calls.schedule.some(c => c.__report && c.scope === "report-only"), JSON.stringify(s.calls.schedule));
  }
  {
    // S2: staged commit derives scopes from the diff; bare "انشر" opens the modal.
    const g5old = { id: 5, name: "Group 5", lectures: [{ subject: "Pathology" }] };
    const g5new = { id: 5, name: "Group 5", lectures: [{ subject: "Pathology" }, { subject: "Micro" }] };
    const published = [];
    const modalOpened = [];
    const botMsgs = [];
    const stage = loadFns(["timStageCommit", "timFix11StagedScopes", "timStageClearDistMsg", "timStagePublishNow"], {
      timStage: { active: true, snapshot: { groups: [g5old], theo: { A: {}, B: {} } }, count: 1, source: "ai" },
      state: { groups: [g5new], theoSchedule: { A: {}, B: {} } },
      timDistUi: {},
      saveState: () => {},
      timGetSessionCode: () => "ADMIN-CODE",
      timPublishAllToCloud: async (code, scope) => { published.push(scope); return { ok: true }; },
      timStagePublishViaModal: async () => false,
      openPublishAllModal: () => { modalOpened.push(true); },
      timStagePushBot: (t) => { botMsgs.push(String(t)); }
    });
    const r = await stage.timStageCommit();
    check("S2: staged commit publishes ONLY the changed scope (prac-5)", r.published === true && JSON.stringify(published) === '[["prac-5"]]', JSON.stringify(published));
    await stage.timStagePublishNow("ADMIN-CODE");
    check("S2: bare 'انشر' opens the publish modal instead of publishing all", modalOpened.length === 1 && published.length === 1, JSON.stringify({ modal: modalOpened.length, pub: published.length }));
    check("S2: bare 'انشر' bot message names the scope choice", botMsgs.some(t => t.indexOf("النطاق") !== -1), JSON.stringify(botMsgs));
  }
  {
    // S2: staged commit with no snapshot refuses to publish blindly.
    const stage = loadFns(["timStageCommit", "timFix11StagedScopes", "timStageClearDistMsg"], {
      timStage: { active: true, snapshot: null, count: 1, source: "ai" },
      state: { groups: [], theoSchedule: {} },
      timDistUi: {},
      saveState: () => {},
      timGetSessionCode: () => "ADMIN-CODE",
      timPublishAllToCloud: async () => { throw new Error("must not be called"); },
      timStagePublishViaModal: async () => false
    });
    const r = await stage.timStageCommit();
    check("S2: staged commit with no snapshot saves locally but does NOT publish", r.saved === true && r.published === false && String(r.error || "").indexOf("نطاق") !== -1, JSON.stringify(r));
  }
}

// ================= 4. LIFECYCLE — UPLOADS ==============================
async function sectionUploads() {
  section("4. Lifecycle — uploads: empty target refused, outbox drops target-less metas (L1/L2/L3)");
  {
    // L1: Rep upload — empty target refused client-side; explicit
    // "All" still passes; no Google session refused honestly.
    const rpcCalls = [];
    const fns = loadFns(["timLfRepUpload", "timRepUploadGroups", "timMultiGroupParse"], {
      TIM_LF_MAX_BYTES: 12 * 1024 * 1024,
      timLfRegisterUploading: () => null,
      timLfWasUploaded: () => false,
      timLfUploadedId: () => null,
      timLfBlobToBase64: async () => "AAAA",
      timLfRpc: async (name, args) => { rpcCalls.push({ name: name, args: args }); return { ok: true, data: { ok: true, ids: ["id-1"] } }; },
      timLfFinishUploading: () => {},
      timLfMarkLocalCloud: () => {},
      timLfNoteUploaded: () => {},
      timLfVerifyInCloud: async () => true,
      timLfRefresh: () => {},
      showToast: () => {},
      timSessionActorEmail: () => "rep@test"
    });
    const file = { name: "lecture.pdf", size: 1000 };
    const metaEmpty = { subject: "Pathology", title: "t", targetGroup: "", fileName: "lecture.pdf", published: true };
    const rEmpty = await fns.timLfRepUpload(file, metaEmpty, true);
    check("L1: Rep upload with EMPTY target refused (client)", rEmpty && rEmpty.ok === false && rEmpty.error === "target_group_required", JSON.stringify(rEmpty));
    check("L1: refused upload never reached the RPC", rpcCalls.length === 0);
    const metaAll = { subject: "Pathology", title: "t", targetGroup: "All", fileName: "lecture.pdf", published: true };
    const rAll = await fns.timLfRepUpload(file, metaAll, true);
    check("L1: Rep upload with EXPLICIT 'All' reaches the RPC", rAll && rAll.ok === true && rpcCalls.length === 1 && rpcCalls[0].args.p_target_groups === "All", JSON.stringify(rpcCalls));
    const meta5 = { subject: "Pathology", title: "t", targetGroup: "Practical Group 05", fileName: "lecture.pdf", published: true };
    const r5 = await fns.timLfRepUpload(file, meta5, true);
    check("L1: Rep upload to prac-5 forwards the group", r5 && r5.ok === true && rpcCalls.length === 2 && rpcCalls[1].args.p_target_groups === "Practical Group 05", JSON.stringify(rpcCalls));
    const fnsNoSession = loadFns(["timLfRepUpload", "timRepUploadGroups", "timMultiGroupParse"], {
      TIM_LF_MAX_BYTES: 12 * 1024 * 1024,
      timLfRegisterUploading: () => null,
      timLfWasUploaded: () => false,
      timLfUploadedId: () => null,
      timLfBlobToBase64: async () => "AAAA",
      timLfRpc: async () => { throw new Error("must not be called without a session"); },
      timLfFinishUploading: () => {},
      timLfMarkLocalCloud: () => {},
      timLfNoteUploaded: () => {},
      timLfVerifyInCloud: async () => true,
      timLfRefresh: () => {},
      showToast: () => {},
      timSessionActorEmail: () => ""
    });
    const rNoSess = await fnsNoSession.timLfRepUpload(file, meta5, true);
    check("L1: Rep upload with no Google session refused honestly (rep_session_required)", rNoSess && rNoSess.ok === false && rNoSess.error === "rep_session_required", JSON.stringify(rNoSess));
  }
  {
    // L2: the outbox retry drops target-less metas honestly — they
    // never re-upload, and the good file still goes once.
    const uploaded = [];
    const toasts = [];
    const f1 = { id: "f1", fileName: "no-target.pdf", sizeBytes: 1000, cloudStatus: "pending", published: true, subject: "Pathology", targetGroup: "", _timLfCloudMeta: { subject: "Pathology", title: "t", targetGroup: "", fileName: "no-target.pdf" } };
    const f2 = { id: "f2", fileName: "good.pdf", sizeBytes: 1000, cloudStatus: "pending", published: true, subject: "Pathology", targetGroup: "Practical Group 05", _timLfCloudMeta: { subject: "Pathology", title: "t", targetGroup: "Practical Group 05", fileName: "good.pdf" } };
    const extState = { libraryFiles: [f1, f2] };
    const fns = loadFns(["timLfOutboxRetry", "timMultiGroupParse"], {
      _timLfOutboxRunning: false,
      extState: extState,
      saveExtState: () => {},
      renderApp: () => {},
      showToast: (t) => { toasts.push(String(t)); },
      timLfIsUploading: () => false,
      timLfWasUploaded: () => false,
      timLfMarkLocalCloud: () => {},
      idbGetBlob: async () => new Blob(["x"]),
      timLfUploadForRole: async (file, meta) => { uploaded.push(meta.fileName); return { ok: true }; },
      TIM_LF_MAX_BYTES: 12 * 1024 * 1024
    });
    await fns.timLfOutboxRetry();
    check("L2: target-less meta marked 'no-target' (terminal)", f1.cloudStatus === "no-target", String(f1.cloudStatus));
    check("L2: target-less meta NEVER re-uploaded", uploaded.indexOf("no-target.pdf") === -1, JSON.stringify(uploaded));
    check("L2: well-targeted meta still uploads once", uploaded.length === 1 && uploaded[0] === "good.pdf", JSON.stringify(uploaded));
    check("L2: one honest toast explains the dropped file", toasts.some(t => t.indexOf("بلا مجموعة") !== -1), JSON.stringify(toasts));
  }
  {
    // L3: a Google-only signed-in Admin/Doctor/Super Admin cannot
    // upload a lecture file (the RPC demands a code) — the client
    // now names the true reason instead of "session expired".
    const doUploadCalls = [];
    const fns = loadFns(["timLfDoctorUpload"], {
      TIM_LF_MAX_BYTES: 12 * 1024 * 1024,
      ui: { role: "Super Admin" },
      timLfWasUploaded: () => false,
      timLfUploadedId: () => null,
      timGetDoctorSessionCode: () => null,
      timGetSessionCode: () => null,
      timDoctorEnsureSessionCode: async () => null,
      timSessionActorEmail: () => "sa@test",
      timDoctorRecoverReasonText: (r) => String(r),
      timLfDoUpload: async () => { doUploadCalls.push(true); return { ok: true }; },
      showToast: () => {}
    });
    const r = await fns.timLfDoctorUpload({ name: "lecture.pdf", size: 1000 }, {});
    check("L3: Google-only sign-in -> reason google-only-no-code", r && r.ok === false && r.reason === "google-only-no-code", JSON.stringify(r));
    check("L3: Google-only failure never calls the upload RPC", doUploadCalls.length === 0);
    const fnsNoEmail = loadFns(["timLfDoctorUpload"], {
      TIM_LF_MAX_BYTES: 12 * 1024 * 1024,
      ui: { role: "Super Admin" },
      timLfWasUploaded: () => false,
      timLfUploadedId: () => null,
      timGetDoctorSessionCode: () => null,
      timGetSessionCode: () => null,
      timDoctorEnsureSessionCode: async () => null,
      timSessionActorEmail: () => "",
      timDoctorRecoverReasonText: (r) => String(r),
      timLfDoUpload: async () => { doUploadCalls.push(true); return { ok: true }; },
      showToast: () => {}
    });
    const r2 = await fnsNoEmail.timLfDoctorUpload({ name: "lecture.pdf", size: 1000 }, {});
    check("L3: no session at all -> reason no-code (distinct from Google-only)", r2 && r2.ok === false && r2.reason === "no-code", JSON.stringify(r2));
  }
}

// ================= 5. STATIC WIRING + SQL SHAPE =======================
function sectionStatic() {
  section("5. Static wiring — gates, RPC names, SQL shape, deploy order, syntax");
  check("A1: Coordination Center form has the scope picker", html.indexOf('id="ann-scope"') !== -1 && html.indexOf('timFix3AnnScopeOptionsHtml("ALL")') !== -1);
  check("A1: form submit + republish read the picker and forward it", html.indexOf('document.getElementById("ann-scope")') !== -1 && html.indexOf("timAnnPost84(title, body, 168, scope)") !== -1);
  check("A1: republish button no longer says 'انشر للجميع'", html.indexOf("انشر للجميع") === -1);
  // timAnnFetch84 is now a single-flight wrapper; the routing body
  // lives in timAnnFetch84Inner24 — trace that, and pin the wrapper
  // delegation so the two cannot drift apart.
  check("A2: timAnnFetch84 wrapper delegates to timAnnFetch84Inner24", extractFn(html, "timAnnFetch84").indexOf("timAnnFetch84Inner24(force") !== -1);
  const fetchSrc = extractFn(html, "timAnnFetch84Inner24");
  check("A2: fetch routes students through the scoped RPC (source)", fetchSrc.indexOf("timAnnFetchMy84") !== -1 && fetchSrc.indexOf("tim_list_my_announcements") !== -1 || extractFn(html, "timAnnFetchMy84").indexOf("tim_list_my_announcements") !== -1);
  check("A2: fetch calls the unscoped list exactly once (staff only)", (fetchSrc.match(/"tim_list_announcements"/g) || []).length === 1);
  check("A2: fetch keeps the Fix 12 Representative branch first", fetchSrc.indexOf("tim_rep_list_announcements") !== -1 && fetchSrc.indexOf("tim_rep_list_announcements") < fetchSrc.indexOf('"tim_list_announcements"'));
  const schedSrc = extractFn(html, "timRefreshPublishedSchedule");
  check("S3: student schedule refresh uses the batch reader only", schedSrc.indexOf("timFetchPublishedBatch") !== -1 && schedSrc.indexOf("timFetchPublishedSchedule(") === -1);
  const repSrc = extractFn(html, "timRefreshPublishedReport");
  check("S3: student report refresh uses the batch reader only", repSrc.indexOf("timFetchPublishedBatch") !== -1 && repSrc.indexOf("timFetchPublishedSchedule(") === -1);
  check("S3: batch reader calls tim_get_published_batch", extractFn(html, "timFetchPublishedBatch").indexOf("tim_get_published_batch") !== -1);
  check("S2: every timPublishAllToCloud call site passes an explicit scope (never a bare call)", (function () {
    const lines = html.split("\n").filter(l => l.indexOf("timPublishAllToCloud(") !== -1 && l.indexOf("function timPublishAllToCloud") === -1 && l.indexOf("typeof timPublishAllToCloud") === -1 && !l.trim().startsWith("//"));
    if (lines.length === 0) return false;
    function argsOf(line) {
      const i = line.indexOf("timPublishAllToCloud(") + "timPublishAllToCloud(".length;
      let depth = 1, j = i;
      while (j < line.length && depth > 0) { if (line[j] === "(") depth++; else if (line[j] === ")") depth--; j++; }
      return line.slice(i, j - 1);
    }
    const allNamed = lines.every(l => /report-only|scope|list/i.test(argsOf(l).toLowerCase()));
    const allTwoArg = lines.every(l => argsOf(l).indexOf(",") !== -1);
    return allNamed && allTwoArg;
  })());
  check("SQL: all six Fix 11 functions are defined", ["tim_rep_jwt_email", "tim_rep_upload_lecture", "tim_upload_lecture_file", "tim_list_my_lecture_files", "tim_get_my_lecture_file", "tim_list_announcements", "tim_get_published_batch"].every(n => sql.indexOf("function public." + n) !== -1));
  check("SQL: the Fix 12 doctor-announcements gate patch is merged verbatim", (sql.match(/tim_code_role94\((?:trim|btrim)\(p_code\)\)/g) || []).length >= 2);
  check("SQL: target_group_required is raised in both upload functions", (sql.match(/target_group_required/g) || []).length >= 3);
  check("SQL: the 13-arg upload is redefined exactly once (10-arg wrapper untouched)", (sql.match(/create or replace function public\.tim_upload_lecture_file\(/g) || []).length === 1);
  check("SQL: NO JWT fallback was smuggled into the 13-arg upload (auth.jwt used only by the rep helper + batch reader)", (function () {
    const start = sql.indexOf("create or replace function public.tim_upload_lecture_file(");
    const after = sql.slice(start);
    const nextFn = after.indexOf("create or replace function", 10);
    const section13 = nextFn === -1 ? after : after.slice(0, nextFn);
    return section13.indexOf("auth.jwt()") === -1 && (sql.match(/auth\.jwt\(\)/g) || []).length === 2;
  })());
  check("SQL: staff list does NOT reference created_by_email (column arrives with #20)", !/tim_list_announcements[\s\S]{0,4000}created_by_email/.test(sql.split("tim_get_published_batch")[0]));
  check("SQL: batch reader returns no prac/theo keys", sql.indexOf("tim_get_published_batch") !== -1 && !/tim_get_published_batch[\s\S]{0,3000}jsonb_build_object\('prac'/.test(sql));
  check("SQL: forbidden re-runs are NOT in this file (comments stripped)", (function () {
    const code = sql.split("\n").filter(l => !l.trim().startsWith("--")).join("\n");
    return code.indexOf("tim_security_audit_stage2") === -1 && code.indexOf("tim_my_attendance") === -1 && code.indexOf("tim_admin_write_rpc") === -1;
  })());
  check("SQL: no secret values in the file", sql.indexOf("eyJ") === -1 && sql.indexOf("sk-") === -1);
  check("deploy.sql: Fix 11 SQL runs AFTER #19 and BEFORE #20", deploy.indexOf("tim_upload_target_required_fix11.sql") !== -1 && deploy.indexOf("tim_upload_target_required_fix11.sql") < deploy.indexOf("20. tim_role_publish_fix12.sql"));
  check("deploy.sql: Fix 12 #21 (tim_fix12.sql) is still queued after #20", deploy.indexOf("tim_fix12.sql") !== -1 && deploy.indexOf("20. tim_role_publish_fix12.sql") < deploy.indexOf("21. tim_fix12.sql"));
  check("Fix 12 world-class features are present in the tree (rebase kept them)", html.indexOf("tim_quiz") !== -1 || html.indexOf("Fix12") !== -1 || html.indexOf("FIX 12") !== -1);
  check("Gender rule: zero strict gender comparisons in the Fix 11 diff", (function () {
    const { execSync } = require("child_process");
    const diff = execSync("git diff -- index.html", { cwd: ROOT }).toString();
    const added = diff.split("\n").filter(l => l.startsWith("+") && !l.startsWith("+++")).join("\n");
    return !/أنثى|انثى|ذكر|أنثي/.test(added);
  })());
  check("JS syntax: main script (tim-app.js, TIM_BUILD_ID) + every inline <script> block compiles", (function () {
    // External split: the main block moved to tim-app.js; index.html
    // keeps only small inline blocks. Compile both, and require the
    // build id to live in the main external script.
    const indexHtml = fs.readFileSync(path.join(ROOT, "index.html"), "utf8");
    const main = fs.readFileSync(path.join(ROOT, "tim-app.js"), "utf8");
    if (main.indexOf("TIM_BUILD_ID") === -1) return false;
    if (!/<script[^>]+src="\/tim-app\.js"/.test(indexHtml)) return false;
    const blocks = [...indexHtml.matchAll(/<script([^>]*)>([\s\S]*?)<\/script>/g)]
      .filter(m => !/src\s*=/.test(m[1]) && !/type\s*=\s*["']application\/ld\+json/.test(m[1]))
      .map(m => m[2]);
    try {
      new vm.Script(main, { filename: "tim-app.js" });
      blocks.forEach((b, i) => { new vm.Script(b, { filename: "index.html:inline-script-" + i }); });
      return true;
    } catch (e) { console.log("    syntax error: " + e.message); return false; }
  })());
}

// ================= RUN =================================================
(async () => {
  try {
    await sectionAnnouncements();
    await sectionPublish();
    await sectionUploads();
    sectionStatic();
  } catch (e) {
    fail++; failures.push("harness crashed: " + (e && e.message));
    console.log("  FAIL harness crashed — " + (e && e.stack || e));
  }
  console.log("\nPASS " + pass + "  FAIL " + fail);
  if (failures.length) console.log("Failures:\n- " + failures.join("\n- "));
  process.exit(fail ? 1 : 0);
})();
