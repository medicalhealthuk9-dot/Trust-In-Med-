// =====================================================================
// TRUST IN MED — harness tests for group-scoped schedule routing.
// Proves the "middle cross": publish A -> A only; publish B -> B only;
// publish prac 5 -> group 5 only; 5 then 6 -> each sees only its own;
// republish A -> B unaffected; unknown group -> sees NOTHING (fail closed).
// Pure Node, no network, no DOM. Run:  node schedule-routing.test.js
// =====================================================================
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const S = require("./tim_schedule_scope.js");

// ---- fixture grids: admin's local grids -------------------------------
function fixtureGrids() {
  const prac = [];
  for (let n = 1; n <= 19; n++) {
    prac.push({
      id: n, name: "Group " + n, day: "Saturday",
      lectures: [{ subject: "Pathology", title: "L" + n, doctor: "Dr " + n,
                   lab: "Lab " + n, floor: "", startTime: "08:00", endTime: "10:00", status: "Not Taken" }]
    });
  }
  const theo = {
    A: { Saturday: [{ subject: "Biochemistry", title: "A-L1", doctor: "Dr A", lab: "", floor: "", startTime: "09:00", endTime: "11:00", status: "Not Taken" }] },
    B: { Saturday: [{ subject: "Biochemistry", title: "B-L1", doctor: "Dr B", lab: "", floor: "", startTime: "09:00", endTime: "11:00", status: "Not Taken" }] }
  };
  return { prac: prac, theo: theo };
}

// Publish a scope into a cache (simulates the cloud round-trip for the
// fragment itself: validate -> merge). Returns the new cache.
function publish(cache, kind, group, grids, at) {
  const frag = S.timBuildScopeFragment(kind, group, grids, at);
  assert.ok(frag, "fragment must build for " + kind + "/" + group);
  const v = S.timValidateScopeFragment(frag);
  assert.equal(v.ok, true, "fragment must validate: " + (v.error || ""));
  return S.timMergeScopeIntoCache(cache, frag);
}

const studentA = { prac: "3", theo: "A" };   // girl, practical group 3
const studentB = { prac: "12", theo: "B" };  // boy, practical group 12
const student5 = { prac: "5", theo: "A" };
const student6 = { prac: "6", theo: "A" };
const unknown = { prac: "", theo: "" };
const noRecord = null;

test("1. publish theo A -> A students only (B sees no theo at all)", () => {
  let cache = S.timEmptyScopeCache();
  cache = publish(cache, "theo", "A", fixtureGrids(), "2026-12-08T01:00:00Z");
  const forA = S.timFilterScopesForStudent(cache, studentA);
  assert.equal(forA.empty, false);
  assert.deepEqual(Object.keys(forA.theo), ["A"]);
  assert.equal(forA.theo.A.Saturday[0].title, "A-L1");
  assert.deepEqual(forA.prac, []);
  const forB = S.timFilterScopesForStudent(cache, studentB);
  assert.deepEqual(forB.theo, {}, "B student must see NO theo lectures after an A-only publish");
  assert.deepEqual(forB.prac, []);
  assert.equal(forB.empty, true);
});

test("2. publish theo B -> B students only (A sees no theo at all)", () => {
  let cache = S.timEmptyScopeCache();
  cache = publish(cache, "theo", "B", fixtureGrids(), "2026-12-08T01:00:00Z");
  const forB = S.timFilterScopesForStudent(cache, studentB);
  assert.deepEqual(Object.keys(forB.theo), ["B"]);
  assert.equal(forB.theo.B.Saturday[0].title, "B-L1");
  const forA = S.timFilterScopesForStudent(cache, studentA);
  assert.deepEqual(forA.theo, {}, "A student must see NO theo lectures after a B-only publish");
  assert.equal(forA.empty, true);
});

test("3. publish practical 5 -> group 5 only (group 6 sees nothing)", () => {
  let cache = S.timEmptyScopeCache();
  cache = publish(cache, "prac", 5, fixtureGrids(), "2026-12-08T01:00:00Z");
  const for5 = S.timFilterScopesForStudent(cache, student5);
  assert.equal(for5.prac.length, 1);
  assert.equal(String(for5.prac[0].id), "5");
  assert.equal(for5.prac[0].lectures[0].title, "L5");
  const for6 = S.timFilterScopesForStudent(cache, student6);
  assert.deepEqual(for6.prac, [], "group 6 must see NO practical lectures after a group-5-only publish");
  assert.equal(for6.empty, true);
});

test("4. publish practical 5 then 6 -> each group sees only its own", () => {
  let cache = S.timEmptyScopeCache();
  cache = publish(cache, "prac", 5, fixtureGrids(), "2026-12-08T01:00:00Z");
  cache = publish(cache, "prac", 6, fixtureGrids(), "2026-12-08T02:00:00Z");
  const for5 = S.timFilterScopesForStudent(cache, student5);
  const for6 = S.timFilterScopesForStudent(cache, student6);
  assert.equal(for5.prac.length, 1);
  assert.equal(String(for5.prac[0].id), "5");
  assert.equal(for5.prac[0].lectures[0].title, "L5");
  assert.equal(for6.prac.length, 1);
  assert.equal(String(for6.prac[0].id), "6");
  assert.equal(for6.prac[0].lectures[0].title, "L6");
});

test("5. republish A -> B unaffected (byte-identical), and republish prac 5 replaces only 5", () => {
  const grids = fixtureGrids();
  let cache = S.timEmptyScopeCache();
  cache = publish(cache, "theo", "A", grids, "2026-12-08T01:00:00Z");
  cache = publish(cache, "theo", "B", grids, "2026-12-08T01:00:00Z");
  cache = publish(cache, "prac", 5, grids, "2026-12-08T01:00:00Z");
  cache = publish(cache, "prac", 6, grids, "2026-12-08T01:00:00Z");
  const bBefore = JSON.stringify(cache.scopes["sched-theo-B"]);
  const g6Before = JSON.stringify(cache.scopes["sched-prac-6"]);
  // Admin edits ONLY A (new lecture title) and republishes A.
  const grids2 = fixtureGrids();
  grids2.theo.A.Saturday[0].title = "A-L1-REVISED";
  cache = publish(cache, "theo", "A", grids2, "2026-12-08T03:00:00Z");
  assert.equal(JSON.stringify(cache.scopes["sched-theo-B"]), bBefore, "B fragment must be byte-identical after an A republish");
  assert.equal(JSON.stringify(cache.scopes["sched-prac-6"]), g6Before, "group 6 fragment must be byte-identical after an A republish");
  const forA = S.timFilterScopesForStudent(cache, studentA);
  assert.equal(forA.theo.A.Saturday[0].title, "A-L1-REVISED");
  // Admin edits ONLY prac 5 and republishes 5: 6 untouched, A/B untouched.
  const grids3 = fixtureGrids();
  grids3.prac.find(g => g.id === 5).lectures[0].title = "L5-REVISED";
  cache = publish(cache, "prac", 5, grids3, "2026-12-08T04:00:00Z");
  assert.equal(JSON.stringify(cache.scopes["sched-prac-6"]), g6Before, "group 6 must survive a group-5 republish");
  const for6 = S.timFilterScopesForStudent(cache, student6);
  assert.equal(for6.prac[0].lectures[0].title, "L6");
  const for5 = S.timFilterScopesForStudent(cache, student5);
  assert.equal(for5.prac[0].lectures[0].title, "L5-REVISED");
});

test("6. student with unknown group -> sees NOTHING (fail closed, never group 1 / A)", () => {
  let cache = S.timEmptyScopeCache();
  const grids = fixtureGrids();
  cache = publish(cache, "theo", "A", grids, "2026-12-08T01:00:00Z");
  cache = publish(cache, "theo", "B", grids, "2026-12-08T01:00:00Z");
  for (let n = 1; n <= 19; n++) cache = publish(cache, "prac", n, grids, "2026-12-08T01:00:00Z");
  for (const who of [unknown, noRecord, { prac: "", theo: "" }, { prac: "99", theo: "C" }]) {
    const view = S.timFilterScopesForStudent(cache, who);
    assert.deepEqual(view.prac, [], "unknown-group student must see no practical schedule: " + JSON.stringify(who));
    assert.deepEqual(view.theo, {}, "unknown-group student must see no theory schedule: " + JSON.stringify(who));
    assert.equal(view.empty, true);
    assert.equal(S.timStudentHasGroup(who), false);
  }
  // The old bug, pinned: a full cache must NEVER leak pracArr[0] (group 1)
  // to an unknown group. Group 1's lectures exist in the cache and the
  // student still sees none of them.
  const view = S.timFilterScopesForStudent(cache, unknown);
  assert.equal(JSON.stringify(view).includes("L1"), false);
});

test("7. invalid scopes are rejected at build time (no publish possible)", () => {
  const grids = fixtureGrids();
  assert.equal(S.timScopeId("prac", 0), null);
  assert.equal(S.timScopeId("prac", 20), null);
  assert.equal(S.timScopeId("prac", "05"), null);
  assert.equal(S.timScopeId("theo", "C"), null);
  assert.equal(S.timScopeId("theo", ""), null);
  assert.equal(S.timBuildScopeFragment("prac", 20, grids), null);
  assert.equal(S.timBuildScopeFragment("theo", "C", grids), null);
  assert.equal(S.timParseScope("sched-prac-0"), null);
  assert.equal(S.timParseScope("official"), null);
  assert.equal(S.timParseScope("sched-theo-A; DROP TABLE"), null);
});

test("8. fragment validation rejects cross-group smuggling", () => {
  const grids = fixtureGrids();
  const fragA = S.timBuildScopeFragment("theo", "A", grids);
  // Smuggle B's lectures into an A fragment -> invalid.
  const smuggled = JSON.parse(JSON.stringify(fragA));
  smuggled.theo.B = grids.theo.B;
  assert.equal(S.timValidateScopeFragment(smuggled).ok, false);
  // Smuggle a second prac group into a prac-5 fragment -> invalid.
  const frag5 = S.timBuildScopeFragment("prac", 5, grids);
  const smuggled5 = JSON.parse(JSON.stringify(frag5));
  smuggled5.prac.push({ id: 6, name: "Group 6", day: "Saturday", lectures: [] });
  assert.equal(S.timValidateScopeFragment(smuggled5).ok, false);
  // Wrong-group prac entry -> invalid.
  const wrong = JSON.parse(JSON.stringify(frag5));
  wrong.prac[0].id = 6;
  assert.equal(S.timValidateScopeFragment(wrong).ok, false);
});

test("9. merge never mutates the previous cache (stale readers stay consistent)", () => {
  const grids = fixtureGrids();
  let cache = S.timEmptyScopeCache();
  cache = publish(cache, "theo", "A", grids, "2026-12-08T01:00:00Z");
  const frozen = JSON.parse(JSON.stringify(cache));
  Object.freeze(cache.scopes);
  const next = publish(cache, "theo", "B", grids, "2026-12-08T02:00:00Z");
  assert.deepEqual(cache, frozen, "previous cache object must be untouched by a later publish");
  assert.ok(next.scopes["sched-theo-A"] && next.scopes["sched-theo-B"]);
});

test("10. roster -> groups derivation (cloud record is the source of truth)", () => {
  assert.deepEqual(S.timResolveStudentGroups({ prac_group: 3, theo_group: "", gender: "أنثى" }), { prac: "3", theo: "A" });
  assert.deepEqual(S.timResolveStudentGroups({ prac_group: 12, theo_group: "", gender: "ذكر" }), { prac: "12", theo: "B" });
  assert.deepEqual(S.timResolveStudentGroups({ prac_group: 5, theo_group: "Group B – العيال", gender: "أنثى" }), { prac: "5", theo: "B" }, "explicit theo_group wins over gender/prac derivation");
  assert.deepEqual(S.timResolveStudentGroups({ prac_group: null, theo_group: "", gender: "" }), { prac: "", theo: "" });
  assert.deepEqual(S.timResolveStudentGroups({ prac_group: 99, theo_group: "", gender: "" }), { prac: "", theo: "" }, "out-of-range prac group is unknown, not clamped");
  assert.deepEqual(S.timResolveStudentGroups(null), { prac: "", theo: "" });
  assert.equal(S.timTheoLetterStrict("", 9, ""), "A");
  assert.equal(S.timTheoLetterStrict("", 10, ""), "B");
  assert.equal(S.timTheoLetterStrict("", "", ""), "", "no data -> unknown, never guessed");
});

test("11. a student sees BOTH of his own scopes together, and nothing else", () => {
  const grids = fixtureGrids();
  let cache = S.timEmptyScopeCache();
  cache = publish(cache, "theo", "A", grids, "2026-12-08T01:00:00Z");
  cache = publish(cache, "theo", "B", grids, "2026-12-08T01:00:00Z");
  cache = publish(cache, "prac", 3, grids, "2026-12-08T01:00:00Z");
  cache = publish(cache, "prac", 12, grids, "2026-12-08T01:00:00Z");
  const forA = S.timFilterScopesForStudent(cache, studentA);
  assert.equal(forA.prac.length, 1);
  assert.equal(String(forA.prac[0].id), "3");
  assert.deepEqual(Object.keys(forA.theo), ["A"]);
  const forB = S.timFilterScopesForStudent(cache, studentB);
  assert.equal(String(forB.prac[0].id), "12");
  assert.deepEqual(Object.keys(forB.theo), ["B"]);
});
