// Bundle131 multi-university phase 1 tests (logic + wiring, not phone proof).
const test = require("node:test");
const assert = require("node:assert");
const fs = require("node:fs");
const path = require("node:path");
const src = (f) => fs.readFileSync(path.join(__dirname, f), "utf8");

// Load pure logic from tim-fix131.js in a minimal DOM stub.
const windowStub = {};
const documentStub = {
  documentElement: { lang: "ar" },
  readyState: "complete",
  getElementById: () => null,
  addEventListener: () => {},
};
global.window = windowStub;
global.document = documentStub;
global.MutationObserver = class { observe() {} };
eval(src("tim-fix131.js"));

test("only Super Admin may add university/college/batch", () => {
  assert.equal(windowStub.tim131CanManage("Super Admin"), true);
  for (const r of ["Student", "Representative", "Doctor", "Admin", "", null])
    assert.equal(windowStub.tim131CanManage(r), false, String(r));
});
test("scope label is university > college > batch", () => {
  assert.equal(
    windowStub.tim131ScopeLabel({ university: "جامعة 21 سبتمبر", college: "كلية الطب البشري", batch: "الدفعة 11" }),
    "جامعة 21 سبتمبر • كلية الطب البشري • الدفعة 11");
  assert.equal(windowStub.tim131ScopeLabel({ university: "كل الجامعات", college: "", batch: "" }), "إدارة كل الجامعات");
  assert.equal(windowStub.tim131ScopeLabel(null), "");
});
test("tree counts across universities", () => {
  const t = windowStub.tim131TreeCount([
    { colleges: [{ batches: [1, 2] }, { batches: [1] }] },
    { colleges: [{ batches: [1] }] },
  ]);
  assert.deepEqual(t, { universities: 2, colleges: 3, batches: 4 });
  assert.deepEqual(windowStub.tim131TreeCount([]), { universities: 0, colleges: 0, batches: 0 });
});
test("index loads bundle131 after bundle129", () => {
  const html = src("index.html");
  assert.ok(html.indexOf("tim-fix131.js?v=") > html.indexOf("tim-fix129.js"));
});
test("chip is static in header flow, never floating", () => {
  const js = src("tim-fix131.js");
  assert.ok(js.includes("tim80-header-row"));
  assert.ok(!/tim131-scope-chip[\s\S]{0,400}position:fixed/.test(js));
});
test("fallback to tenant72 before SQL131, honest waiting note", () => {
  const js = src("tim-fix131.js");
  assert.ok(js.includes("tim_bundle72_list72"));
  assert.ok(js.includes("tim_bundle72_my_tenant72"));
  assert.ok(js.includes("SQL #131"));
});
test("SQL131: SA-only gates, seed first university, fail-closed assign", () => {
  const sql = src("tim_bundle131_universities.sql");
  for (const fn of ["tim_bundle131_list131", "tim_bundle131_university_add131",
    "tim_bundle131_college_add131", "tim_bundle131_provision131",
    "tim_bundle131_assign131", "tim_bundle131_my_scope131"])
    assert.ok(sql.includes(fn), fn);
  assert.ok((sql.match(/tim131_is_super\(p_code\)/g) || []).length >= 6);
  assert.ok(sql.includes("جامعة 21 سبتمبر"));
  assert.ok(sql.includes("batch_without_university"));
  assert.ok(sql.includes("college_in_other_university"));
  assert.ok(!/drop table|delete from|truncate/i.test(sql), "additive only");
});

test("audit fixes: actor code, honest errors, no fake success, term/group UI", () => {
  const js = src("tim-fix131.js");
  assert.ok(js.includes("actorCode"), "staff actor code first");
  assert.ok(js.includes("p_personal"), "student personal proof kept");
  assert.ok(js.includes("انقطع الاتصال بالسحابة"), "offline honest Arabic");
  assert.ok(!js.includes("رفض الخادم"), "no raw server codes to user");
  assert.ok(js.includes("verified!==false"), "no success when unverified");
  assert.ok(js.includes("tim131-term-add") && js.includes("tim_bundle131_term_add131"));
  assert.ok(js.includes("tim131-group-add") && js.includes("tim_bundle131_group_add131"));
  assert.ok(js.includes("tim131-un-assign"), "unassigned college has an action");
  assert.ok(js.includes("Escape"), "escape closes");
  assert.ok(js.includes("أكمل الحقول المطلوبة"), "client validation");
  assert.ok(js.includes("لم تُحفظ"), "fallback drops groups honestly");
});
