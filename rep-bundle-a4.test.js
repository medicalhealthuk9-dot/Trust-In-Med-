// Bundle A4 — rotation wizard polish (2026-12-13).
// Simulation only — never phone proof. Dummy codes only.
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const html = (fs.readFileSync(path.join(__dirname, "index.html"), "utf8") + (fs.existsSync(path.join(__dirname,"tim-app.js"))?fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8"):""));
const sw = fs.readFileSync(path.join(__dirname, "sw.js"), "utf8");
const sql44 = fs.existsSync(path.join(__dirname, "tim_bundle_a4_rotation_status.sql"))
  ? fs.readFileSync(path.join(__dirname, "tim_bundle_a4_rotation_status.sql"), "utf8") : "";

function extractFn(name) {
  let i = html.indexOf("function " + name + "(");
  if (i >= 6 && html.slice(i - 6, i) === "async ") i -= 6;
  assert.ok(i >= 0, name + " exists");
  let d = 0, st = false;
  for (let k = i; k < html.length; k++) {
    if (html[k] === "{") { d++; st = true; }
    else if (html[k] === "}") { d--; if (st && d === 0) return html.slice(i, k + 1); }
  }
  throw new Error("unbalanced " + name);
}
function loadPure() {
  const ctx = { console, crypto: require("node:crypto").webcrypto };
  vm.createContext(ctx);
  vm.runInContext('const TIM_A4_ORDER = ["superNew", "admin", "doctor", "student"];', ctx);
  for (const n of ["timFix23WeakCode23", "timFix23RotationValid23", "timFix23HealthWeak23",
    "timA4Strength", "timA4Generate", "timA4WizardValid", "timA4StatusDecision", "timA4ErrorText"])
    vm.runInContext(extractFn(n), ctx);
  return ctx;
}

test("a4-1 strength meter: weak list/length/classes scored, strong passes", () => {
  const F = loadPure();
  assert.equal(F.timA4Strength("12345678").weak, true);
  assert.equal(F.timA4Strength("short1!").weak, true);
  assert.equal(F.timA4Strength("password99").weak, true);
  assert.equal(F.timA4Strength("aaaaaaaa").weak, true);
  const mid = F.timA4Strength("medbook2026x");
  assert.equal(mid.weak, false); assert.ok(mid.score >= 1 && mid.score <= 2, "mid score " + mid.score);
  const strong = F.timA4Strength("Kx7!mQ2#vR9$pL4&");
  assert.equal(strong.weak, false); assert.equal(strong.score, 4);
  assert.ok(strong.classes >= 4 && strong.length >= 12);
  assert.ok(F.timA4Strength("Kx7!mQ2#vR9$pL4&").label.length > 0);
});

test("a4-2 generate-strong: crypto random, editable value, passes weak check, distinct", () => {
  const F = loadPure();
  const a = F.timA4Generate(), b = F.timA4Generate();
  assert.ok(a.length >= 14, a.length);
  assert.notEqual(a, b);
  assert.equal(F.timFix23WeakCode23(a), false);
  assert.ok(F.timA4Strength(a).score >= 3);
  assert.match(extractFn("timA4Generate"), /getRandomValues/);
});

test("a4-3 wizard validation: order SA/Admin/Doctor/Student, dup/weak/mismatch/same-current blocked pre-send", () => {
  const F = loadPure();
  assert.deepEqual([...F.timA4WizardValid({}).order], ["superNew", "admin", "doctor", "student"]);
  const base = { currentSuper: "Curr3nt-Super!x" };
  const dup = F.timA4WizardValid({ ...base, superNew: "Str0ng!Super9", superNew2: "Str0ng!Super9", admin: "Str0ng!Super9", admin2: "Str0ng!Super9" });
  assert.equal(dup.ok, false); assert.ok(dup.errors.some((e) => /duplicate/.test(e)));
  const weak = F.timA4WizardValid({ ...base, doctor: "12345678", doctor2: "12345678" });
  assert.equal(weak.ok, false); assert.ok(weak.errors.some((e) => /weak/.test(e)));
  const mis = F.timA4WizardValid({ ...base, student: "Str0ng!Stud9", student2: "Str0ng!Stud8" });
  assert.equal(mis.ok, false);
  const same = F.timA4WizardValid({ ...base, admin: "Curr3nt-Super!x", admin2: "Curr3nt-Super!x" });
  assert.equal(same.ok, false);
  const none = F.timA4WizardValid({ ...base });
  assert.equal(none.ok, false); assert.ok(none.errors.includes("no_change"));
  const all = F.timA4WizardValid({ ...base,
    superNew: "Str0ng!Super9", superNew2: "Str0ng!Super9",
    admin: "Str0ng!Admin9", admin2: "Str0ng!Admin9",
    doctor: "Str0ng!Doct9", doctor2: "Str0ng!Doct9",
    student: "Str0ng!Stud9", student2: "Str0ng!Stud9" });
  assert.equal(all.ok, true, JSON.stringify(all.errors));
  assert.equal(all.allFour, true);
  assert.equal(all.toSend.p_new_super, "Str0ng!Super9");
  const partial = F.timA4WizardValid({ ...base, superNew: "Str0ng!Super9", superNew2: "Str0ng!Super9" });
  assert.equal(partial.ok, true); assert.equal(partial.allFour, false);
});

test("a4-4 banner decision: SA/Admin only, needs/unknown/all-rotated, dismiss-per-session", () => {
  const F = loadPure();
  const needs = { known: true, allRotated: false, version: 1, rotatedRoles: [] };
  assert.equal(F.timA4StatusDecision(needs, "Super Admin", false).show, true);
  assert.equal(F.timA4StatusDecision(needs, "Admin", false).show, true);
  for (const r of ["Student", "Doctor", "Representative", ""])
    assert.equal(F.timA4StatusDecision(needs, r, false).show, false, r);
  assert.equal(F.timA4StatusDecision(needs, "Super Admin", true).show, false, "dismissed this session");
  const done = { known: true, allRotated: true, version: 5, rotatedRoles: ["super", "admin", "doctor", "student"] };
  assert.equal(F.timA4StatusDecision(done, "Super Admin", false).show, false);
  const unknown = F.timA4StatusDecision({ known: false }, "Admin", false);
  assert.equal(unknown.show, true); assert.equal(unknown.kind, "unknown");
  assert.match(unknown.text, /غير معروف|لا نعرف|تعذّر/);
  assert.ok(!/ضعيف/.test(unknown.text), "unknown must not claim weak");
  const boot = F.timA4StatusDecision({ known: false, version: 1 }, "Super Admin", false);
  assert.equal(boot.kind, "needs");
  const partialLocal = F.timA4StatusDecision({ known: false, version: 3, localAllFour: true }, "Super Admin", false);
  assert.equal(partialLocal.show, false);
});

test("a4-5 server refusals surfaced honestly (weak/duplicate/wrong-current/missing/cloud)", () => {
  const F = loadPure();
  assert.match(F.timA4ErrorText("weak_code: doctor", ""), /ضعيف/);
  assert.match(F.timA4ErrorText("duplicate_code: each role", ""), /مختلف|يتساوى/);
  assert.match(F.timA4ErrorText("current super admin code is incorrect", ""), /الحالي غير صحيح/);
  assert.match(F.timA4ErrorText("", "missing"), /غير مهيأة|SQL/);
  assert.match(F.timA4ErrorText("network", ""), /لم يتغيّر|لم يتم تغيير/);
});

test("a4-6 wizard UI: SA-only, steps in order, show/hide, generate, meter, summary, aria/focus, RTL phone", () => {
  const ui = extractFn("timFix16RotationHtml16");
  assert.match(ui, /Super Admin/);
  assert.ok(html.includes("timA4WizardHtml") || ui.includes("tim-a4"), "wizard markup");
  const wiz = extractFn("timA4WizardHtml");
  assert.match(html, /TIM_A4_ORDER = \["superNew", "admin", "doctor", "student"\]/, "step order SA/Admin/Doctor/Student");
  assert.match(wiz, /TIM_A4_ORDER\[st\.step - 1\]/, "wizard steps walk the order");
  for (const s of ["tim-a4-show", "tim-a4-generate", "tim-a4-meter", "tim-a4-summary",
    "aria-label", "aria-live", "autocomplete=\"new-password\"", "dir=\"rtl\""])
    assert.ok(wiz.includes(s) || html.includes(s), s);
  assert.match(wiz, /السوبر أدمن أولاً|ابدأ بالسوبر أدمن/);
  assert.match(wiz, /Google/); // personal/Google unaffected explanation
  assert.match(wiz, /دون إعادة إدخال/); // this device session survives
});

test("a4-7 apply path: single tim_set_codes, verified version, session+device refresh, secrets cleared, no logging/storage of codes", () => {
  const apply = extractFn("timA4Apply");
  assert.equal((apply.match(/tim_set_codes/g) || []).length, 1, "single RPC");
  assert.match(apply, /__timSessionCode/);
  assert.match(apply, /timFix23DeviceIssue23/);
  assert.match(apply, /tim_codes_rotated_roles90/);
  assert.ok(!/console\.(log|warn|error)/.test(apply), "no code logging");
  const wizBlock = html.slice(html.indexOf("BUNDLE A4"), html.indexOf("BUNDLE A4 END"));
  assert.ok(wizBlock.length > 1000, "A4 block markers");
  assert.ok(!/localStorage\.setItem\([^)]*(values|superNew|currentSuper|toSend)/i.test(wizBlock), "code values never persisted");
  assert.ok(!/console\./.test(wizBlock), "no console in A4 block");
});

test("a4-8 banner wired in renderApp, SA/Admin only, dismiss is session-memory only", () => {
  assert.ok(html.includes('id="tim-a4-banner"'), "banner element");
  assert.match(extractFn("renderApp"), /timA4BannerRender/);
  const banner = extractFn("timA4BannerRender");
  assert.match(banner, /Super Admin/); assert.match(banner, /Admin/);
  assert.ok(!/localStorage/.test(banner), "dismiss not permanent");
});

test("a4-9 SQL #44: SA/Admin-gated status, no hash/code exposure, audit-seeded durable state, bogus probes", () => {
  assert.ok(sql44.length > 500, "SQL #44 exists");
  assert.match(sql44, /tim_a4_rotation_status/);
  assert.match(sql44, /tim_fix23_actor23/);
  assert.match(sql44, /'super', 'admin'|'super','admin'|in \('super', 'admin'\)/);
  assert.ok(!/_hash/.test(sql44.replace(/--.*$/gm, "")), "no hash columns read/returned");
  assert.match(sql44, /ACCESS_CODES_ROTATED/);
  assert.match(sql44, /create trigger/i);
  assert.match(sql44, /bogus|empty|null/i);
  assert.match(sql44, /grant execute on function public\.tim_a4_rotation_status\(text\) to anon, authenticated/);
});

test("a4-10 status fetch: #44 RPC first, tim_codes_info fallback, honest unknown, last rotation surfaced", () => {
  const fetchFn = extractFn("timA4FetchStatus");
  assert.match(fetchFn, /tim_a4_rotation_status/);
  assert.match(fetchFn, /tim_codes_info|timCodesInfo/);
  assert.ok(html.includes("آخر تدوير"), "last rotation date/version surfaced");
});

test("a4-11 build ids match sw.js", () => {
  const build = html.match(/TIM_BUILD_ID = "([0-9a-f]{12})"/)[1];
  assert.ok(sw.includes("TIM_SW_BUILD = '" + build + "'"));
});
