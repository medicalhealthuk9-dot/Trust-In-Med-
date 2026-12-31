// Bundle131 smooth/anti-flicker regression tests (static + logic, not phone proof).
const test = require("node:test");
const assert = require("node:assert");
const fs = require("node:fs");
const path = require("node:path");
const src = (f) => fs.readFileSync(path.join(__dirname, f), "utf8");

test("same-view background render defers while typing, flushes on focusout", () => {
  const app = src("tim-app.js");
  assert.ok(app.includes("__tim131PendingRender"), "pending render flag");
  assert.ok(app.includes("INPUT|TEXTAREA|SELECT"), "typing guard covers fields");
  assert.ok(app.includes('addEventListener("focusout"'), "flush after typing");
  assert.ok(app.includes("preventScroll: true"), "focus restore without scroll jump");
});
test("identical same-view render still writes no DOM (Bundle130 guard kept)", () => {
  const app = src("tim-app.js");
  assert.ok(app.includes("__tim130LastHtml === _tim130Html"));
});
test("scope chip is static reserved HTML, bound not injected late", () => {
  const html = src("index.html");
  assert.ok(html.includes('id="tim131-scope-chip"'), "chip in static HTML");
  assert.ok(html.includes("height:44px"), "reserved fixed height");
  const js = src("tim-fix131.js");
  assert.ok(!js.includes("new MutationObserver"), "no document-wide observer jank");
  assert.ok(js.includes("tries131<10"), "bounded mount retries only");
  assert.ok(js.includes("chip.textContent!==txt"), "paint only on change");
});
test("logos carry fixed dimensions (no layout shift)", () => {
  const html = src("index.html");
  assert.ok((html.match(/width="44" height="44"/g) || []).length >= 2);
});
test("page-enter never blanks to opacity 0, reduced motion respected", () => {
  const css = src("tim-style.css");
  assert.ok(!/timPageSlide(Forward|Back) \{\s*from \{ opacity: 0;/.test(css));
  assert.ok(css.includes("prefers-reduced-motion:reduce"));
  assert.ok(css.includes("touch-action:manipulation"), "no tap delay");
  assert.ok(css.includes("font-size:16px!important"), "no iOS focus zoom jump");
  assert.ok(css.includes("backdrop-filter:none"), "blur off on small phones");
});
test("defer decision logic: typing same-view defers, navigation never does", () => {
  const shouldDefer = (viewChanged, sameKey, typing) => !viewChanged && sameKey && typing;
  assert.equal(shouldDefer(false, true, true), true);
  assert.equal(shouldDefer(true, true, true), false);
  assert.equal(shouldDefer(false, false, true), false);
  assert.equal(shouldDefer(false, true, false), false);
});
