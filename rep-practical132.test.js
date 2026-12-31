// Bundle132 practical interface tests (static + logic, not phone proof).
const test = require("node:test");
const assert = require("node:assert");
const fs = require("node:fs");
const path = require("node:path");
const src = (f) => fs.readFileSync(path.join(__dirname, f), "utf8");

// Load pure logic from tim-fix132.js in a stubbed window/document.
function load132() {
  const window = {};
  const document = {
    documentElement: { lang: "ar" },
    getElementById: () => null,
    querySelector: () => null,
    addEventListener: () => {},
  };
  const fn = new Function("window", "document", "localStorage", src("tim-fix132.js"));
  fn(window, document, { getItem: () => null, setItem: () => {} });
  return window;
}

test("student daily tasks: today, notices, lectures, my result — real views only", () => {
  const w = load132();
  const a = w.tim132Actions("Student", false);
  assert.deepEqual(a.map((x) => x.id), ["today", "ann", "lib", "results"]);
  assert.deepEqual(a.map((x) => x.view),
    ["student-portal", "announcements", "library", "student-portal"]);
  // No staff view leaks into the student strip.
  for (const x of a) assert.ok(!["dashboard", "master-schedule", "attendance-sheets", "accounts"].includes(x.view));
});

test("doctor daily tasks: my lectures, upload, notices, library", () => {
  const w = load132();
  const a = w.tim132Actions("Doctor", false);
  assert.deepEqual(a.map((x) => x.id), ["today", "upload", "ann", "lib", "roster"]);
  assert.equal(a[1].act, "upload-form");
});

test("rep/admin: post notice, schedule, student affairs, attendance; SA adds universities", () => {
  const w = load132();
  for (const r of ["Representative", "Admin"]) {
    assert.deepEqual(w.tim132Actions(r, false).map((x) => x.id),
      ["ann-post", "sched", "affairs", "att", "roster"], r);
  }
  assert.deepEqual(w.tim132Actions("Super Admin", false).map((x) => x.id),
    ["ann-post", "sched", "affairs", "att", "roster", "unis"]);
  assert.deepEqual(w.tim132Actions("", false), []);
  assert.deepEqual(w.tim132Actions("Student", true).map((x) => x.label),
    ["Today", "Notices", "Lectures", "My result"]);
});

test("every strip action drives a real in-app control (no dead button)", () => {
  const js = src("tim-fix132.js");
  const app = src("tim-app.js");
  const html = src("index.html");
  // Navigation goes through the app's own nav buttons.
  assert.ok(js.includes("'.nav-btn[data-view=\"'+view+'\"]'"));
  for (const v of ["student-portal", "doctor-portal", "announcements", "library",
                   "master-schedule", "attendance-sheets", "dashboard"]) {
    assert.ok(html.includes('data-view="' + v + '"'), "nav view exists: " + v);
  }
  // In-view targets exist in the real app.
  for (const sel of ['[data-sp-tab="today"]', '[data-dp-tab="today"]',
                     "sp-my-results-btn", "#dp-publish-form",
                     "tim-ann-compose84", "#ms-publish-btn"]) {
    assert.ok(js.includes(sel), "strip drives " + sel);
  }
  assert.ok(app.includes('id="sp-my-results-btn"'));
  assert.ok(app.includes('id="dp-publish-form"'));
  assert.ok(app.includes('id="tim-ann-compose84"'));
  assert.ok(app.includes('id="ms-publish-btn"'));
  assert.ok(js.includes("tim89-affairs-btn"), "affairs via its real button");
  assert.ok(js.includes("__tim131.open"), "universities via 131 panel");
  // Publish is never auto-clicked: schedule only scrolls to the button.
  assert.ok(!/ms-publish-btn'\)\.click|publish-btn"\]\.click/.test(js));
});

test("strip is static reserved HTML, paint-on-change, no observer/flicker", () => {
  const html = src("index.html");
  assert.ok(html.includes('id="tim132-quick"'));
  assert.ok(html.includes("min-height:56px"), "reserved height, no shift");
  assert.ok(html.includes("/tim-fix132.js?v=132"));
  const js = src("tim-fix132.js");
  assert.ok(!js.includes("new MutationObserver"));
  assert.ok(js.includes("if(sig===lastSig)return"), "paint only on change");
  assert.ok(js.includes("min-height:52px"), "big touch targets");
  assert.ok(js.includes("touch-action:manipulation"));
});

test("student opens on today, today tab first with 44px touch", () => {
  const app = src("tim-app.js");
  assert.ok(app.includes('studentDayTab: "today"'));
  const iToday = app.indexOf('data-sp-tab="today"');
  const iTomorrow = app.indexOf('data-sp-tab="tomorrow"');
  assert.ok(iToday !== -1 && iTomorrow !== -1 && iToday < iTomorrow);
  assert.ok(app.includes('data-sp-tab="today" type="button" class="text-xs font-extrabold px-4 py-2 min-h-[44px]'));
});

test("badges reuse real app badge counts, never invented numbers", () => {
  const js = src("tim-fix132.js");
  assert.ok(js.includes("tim-ann-badge84") && js.includes("tim-lib-badge61"));
  const html = src("index.html");
  assert.ok(html.includes('id="tim-ann-badge84"') && html.includes('id="tim-lib-badge61"'));
});
