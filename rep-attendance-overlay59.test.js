// Fix 59 — details overlay truly fixed in viewport (device FAIL
// cf146d092a6b: panel at document end, close untappable).
// Root: overlay rendered inside #view-container which carries
// .tim-page-enter-* animation fill both (transform retained) ->
// containing block for position:fixed = full-height container.
// Fix: portal to document.body + inline fixed styles (no Tailwind
// dependency). Simulation only, not phone proof.
"use strict";
const test=require("node:test"),assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path"),vm=require("node:vm");
const app=fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8");
test("59-1 overlay portalled to body, never inside transformed container",()=>{
  assert.match(app,/timAttOverlayPortal59/);
  assert.match(app,/document\.body\.insertAdjacentHTML\("beforeend", timAttStudentPropsOverlay54\(\)\)/);
  assert.ok(!/container\.innerHTML \+= timAttStudentPropsOverlay54/.test(app));
});
test("59-2 inline fixed inset-0 bottom-sheet styles, internal scroll",()=>{
  assert.match(app,/id="timatt-prop-overlay54"[^>]*style="position:fixed;inset:0;z-index:1200;/);
  assert.match(app,/id="timatt-prop-sheet54"[^>]*style="[^"]*max-height:92dvh;overflow-y:auto;/);
});
test("59-3 Escape + backdrop close, stale overlay removed on re-render",()=>{
  assert.match(app,/timAttOverlayEsc59/);
  assert.match(app,/ev\.target === overlay54/);
  assert.match(app,/getElementById\("timatt-prop-overlay54"\); if \(_old59\) _old59\.remove\(\)/);
  new vm.Script(app);
});
