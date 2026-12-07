// =====================================================================
// TRUST IN MED — Group-scoped schedule routing (the "middle cross")
// tim_schedule_scope.js — PURE module: no DOM, no network, no Supabase.
// Every function takes plain data and returns plain data, so it can be
// unit-tested in Node and pasted verbatim into index.html.
//
// DESIGN (2026-12-08, schedule-publish step):
//   * One cloud row per scope: 'sched-theo-A', 'sched-theo-B',
//     'sched-prac-1' ... 'sched-prac-19'. A publish writes exactly ONE
//     scope row, so publishing A can never overwrite B, and publishing
//     practical 5 can never touch practical 6.
//   * The student device keeps a per-scope cache: { scopes: {...} }.
//     Republish merges ONE scope; every other scope stays byte-identical.
//   * The student view is filtered by the student's OWN groups, taken
//     from the cloud roster record (reg_id). Unknown group -> EMPTY.
//     There is NO fallback to the first group, NO default group 1 / A.
//     Fail closed, always.
// =====================================================================
"use strict";

// ---- scope ids -------------------------------------------------------
function timScopeId(kind, group) {
  if (kind === "theo") {
    const g = timTheoLetterStrict(group);
    return g ? ("sched-theo-" + g) : null;
  }
  if (kind === "prac") {
    const n = parseInt(String(group == null ? "" : group), 10);
    if (!isNaN(n) && n >= 1 && n <= 19 && String(n) === String(group).trim()) return "sched-prac-" + n;
    // tolerate "5" as string/number only; "05" or "5x" are rejected
    return null;
  }
  return null;
}

function timParseScope(scopeId) {
  if (typeof scopeId !== "string") return null;
  let m = scopeId.match(/^sched-theo-([AB])$/);
  if (m) return { kind: "theo", group: m[1] };
  m = scopeId.match(/^sched-prac-([1-9]|1[0-9])$/);
  if (m) return { kind: "prac", group: parseInt(m[1], 10) };
  return null;
}

// ---- theory letter: the single source of truth ----------------------
// Explicit letter/label wins; then gender; then practical-group number
// (roster convention: girls 1-9 -> A, boys 10-19 -> B). Unknown -> "".
// NEVER guesses: "" means "unknown", and the caller must fail closed.
function timTheoLetterStrict(v, pracGroup, gender) {
  const t = String(v == null ? "" : v).trim();
  if (t === "B" || /Group B/i.test(t) || /العيال/.test(t)) return "B";
  if (t === "A" || /Group A/i.test(t) || /البنات/.test(t)) return "A";
  if (gender === "ذكر") return "B";
  if (gender === "أنثى") return "A";
  const n = parseInt(String(pracGroup == null ? "" : pracGroup), 10);
  if (!isNaN(n)) { if (n >= 1 && n <= 9) return "A"; if (n >= 10 && n <= 19) return "B"; }
  return "";
}

// ---- resolve a student's own groups from a CLOUD roster record ------
// roster: { prac_group/group, theo_group, gender } from tim_students.
// Returns { prac: "5"|"", theo: "A"|"B"|"" }. "" = unknown (fail closed).
function timResolveStudentGroups(roster) {
  if (!roster || typeof roster !== "object") return { prac: "", theo: "" };
  const rawPrac = (roster.prac_group != null && String(roster.prac_group) !== "")
    ? roster.prac_group : (roster.group != null ? roster.group : "");
  const n = parseInt(String(rawPrac), 10);
  const prac = (!isNaN(n) && n >= 1 && n <= 19) ? String(n) : "";
  const theo = timTheoLetterStrict(roster.theo_group || "", prac, roster.gender || "");
  return { prac: prac, theo: theo };
}

function timStudentHasGroup(student) {
  if (!student || typeof student !== "object") return false;
  // Prac must be a real group 1-19 — "99" is NOT a group (fail closed).
  const n = parseInt(String(student.prac == null ? "" : student.prac), 10);
  if (!isNaN(n) && n >= 1 && n <= 19 && String(n) === String(student.prac).trim()) return true;
  return student.theo === "A" || student.theo === "B";
}

// ---- build ONE scope fragment from the admin's grids -----------------
// grids: { prac: [{id,name,day,lectures[]}], theo: {A:{day:[lec]}, B:{...}} }
// A prac fragment carries exactly ONE group; a theo fragment carries
// exactly ONE letter. Nothing else. publishedAt is stamped per scope.
function timBuildScopeFragment(kind, group, grids, publishedAt) {
  const scope = timScopeId(kind, group);
  if (!scope) return null;
  const at = publishedAt || new Date().toISOString();
  if (kind === "prac") {
    const arr = Array.isArray(grids && grids.prac) ? grids.prac : [];
    const g = arr.find(x => x && String(x.id) === String(group));
    if (!g) return null;
    return {
      scope: scope, kind: "prac", group: parseInt(String(group), 10),
      prac: [{ id: g.id, name: g.name || ("Group " + g.id), day: g.day || "",
               lectures: (Array.isArray(g.lectures) ? g.lectures : []).map(timSchedLecOut) }],
      theo: {}, publishedAt: at
    };
  }
  const letter = timTheoLetterStrict(group);
  const days = (grids && grids.theo && grids.theo[letter]) || {};
  const theo = {};
  theo[letter] = {};
  Object.keys(days).forEach(d => {
    theo[letter][d] = (Array.isArray(days[d]) ? days[d] : []).map(timSchedLecOut);
  });
  return { scope: scope, kind: "theo", group: letter, prac: [], theo: theo, publishedAt: at };
}

// Minimal lecture normaliser (mirrors index.html timSchedLecOut).
function timSchedLecOut(l) {
  l = l || {};
  return {
    subject: l.subject || "", title: l.title || "", doctor: l.doctor || "",
    lab: l.lab || "", floor: l.floor || "", startTime: l.startTime || "",
    endTime: l.endTime || "", status: l.status || "Not Taken"
  };
}

// ---- per-scope cache merge (republish touches ONE scope only) --------
function timEmptyScopeCache() { return { scopes: {} }; }

function timMergeScopeIntoCache(cache, fragment) {
  const out = { scopes: {} };
  const prev = (cache && typeof cache === "object" && cache.scopes && typeof cache.scopes === "object") ? cache.scopes : {};
  Object.keys(prev).forEach(k => { out.scopes[k] = prev[k]; });
  if (fragment && typeof fragment === "object" && timParseScope(fragment.scope)) {
    out.scopes[fragment.scope] = fragment; // ONLY this scope is replaced
  }
  return out;
}

// ---- strict student-side filter (the middle cross) -------------------
// cache: { scopes: { scopeId: fragment } } — may also hold legacy full
// payloads; legacy payloads are IGNORED (never trusted for routing).
// student: { prac: "5"|"", theo: "A"|"B"|"" } from the cloud roster.
// Returns ONLY the student's own groups. Unknown group -> empty arrays.
// NEVER falls back to the first group, NEVER defaults to 1 / A.
function timFilterScopesForStudent(cache, student) {
  const out = { prac: [], theo: {}, publishedAt: null, empty: true };
  if (!cache || typeof cache !== "object" || !timStudentHasGroup(student)) return out;
  const scopes = (cache.scopes && typeof cache.scopes === "object") ? cache.scopes : {};
  let latest = null;
  if (student.prac) {
    const frag = scopes["sched-prac-" + String(parseInt(student.prac, 10))];
    if (frag && Array.isArray(frag.prac) && frag.prac.length === 1 &&
        String(frag.prac[0].id) === String(student.prac)) {
      out.prac = frag.prac;
      if (frag.publishedAt) latest = frag.publishedAt;
    }
  }
  if (student.theo === "A" || student.theo === "B") {
    const frag = scopes["sched-theo-" + student.theo];
    if (frag && frag.theo && frag.theo[student.theo] &&
        typeof frag.theo[student.theo] === "object") {
      out.theo = {};
      out.theo[student.theo] = frag.theo[student.theo];
      if (frag.publishedAt && (!latest || frag.publishedAt > latest)) latest = frag.publishedAt;
    }
  }
  out.publishedAt = latest;
  out.empty = out.prac.length === 0 && Object.keys(out.theo).length === 0;
  return out;
}

// ---- scope validation for the publish path (server mirrors this) -----
// A fragment is publishable only if it carries exactly its own scope and
// exactly one group (one prac entry with matching id, or one theo key).
function timValidateScopeFragment(fragment) {
  if (!fragment || typeof fragment !== "object") return { ok: false, error: "no fragment" };
  const parsed = timParseScope(fragment.scope);
  if (!parsed) return { ok: false, error: "bad scope" };
  if (fragment.kind !== parsed.kind) return { ok: false, error: "kind mismatch" };
  if (parsed.kind === "prac") {
    if (!Array.isArray(fragment.prac) || fragment.prac.length !== 1) return { ok: false, error: "prac fragment must carry exactly one group" };
    if (String(fragment.prac[0].id) !== String(parsed.group)) return { ok: false, error: "prac group mismatch" };
    if (fragment.theo && Object.keys(fragment.theo).length) return { ok: false, error: "prac fragment must not carry theo" };
  } else {
    const keys = fragment.theo ? Object.keys(fragment.theo) : [];
    if (keys.length !== 1 || keys[0] !== parsed.group) return { ok: false, error: "theo fragment must carry exactly its own letter" };
    if (fragment.prac && fragment.prac.length) return { ok: false, error: "theo fragment must not carry prac" };
  }
  return { ok: true };
}

// Node export (stripped when pasting into index.html).
if (typeof module !== "undefined" && module.exports) {
  module.exports = {
    timScopeId: timScopeId, timParseScope: timParseScope,
    timTheoLetterStrict: timTheoLetterStrict,
    timResolveStudentGroups: timResolveStudentGroups,
    timStudentHasGroup: timStudentHasGroup,
    timBuildScopeFragment: timBuildScopeFragment,
    timSchedLecOut: timSchedLecOut,
    timEmptyScopeCache: timEmptyScopeCache,
    timMergeScopeIntoCache: timMergeScopeIntoCache,
    timFilterScopesForStudent: timFilterScopesForStudent,
    timValidateScopeFragment: timValidateScopeFragment
  };
}
