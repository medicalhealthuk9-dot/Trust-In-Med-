// Step 52 — remove script-src 'unsafe-inline'. Simulation only.
"use strict";
const test=require("node:test"),assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path"),vm=require("node:vm");
const R=__dirname, html=fs.readFileSync(path.join(R,"index.html"),"utf8"),
 vercel=JSON.parse(fs.readFileSync(path.join(R,"vercel.json"),"utf8")),
 sw=fs.readFileSync(path.join(R,"sw.js"),"utf8");
const csp=vercel.headers[0].headers.find(h=>h.key==="Content-Security-Policy").value;
const app=fs.existsSync(path.join(R,"tim-app.js"))?fs.readFileSync(path.join(R,"tim-app.js"),"utf8"):"";
const boot=fs.existsSync(path.join(R,"tim-boot.js"))?fs.readFileSync(path.join(R,"tim-boot.js"),"utf8"):"";

test("52-1 CSP script-src has no unsafe-inline/eval",()=>{
 const m=csp.match(/script-src ([^;]+)/); assert.ok(m);
 assert.ok(!m[1].includes("'unsafe-inline'"),m[1]);
 assert.ok(!m[1].includes("'unsafe-eval'"),m[1]);
 assert.ok(!/script-src-attr/.test(csp),"no attr loophole");
});
test("52-2 no inline executable script in index.html; app/boot external same-origin",()=>{
 for(const m of html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/g)){
   if(/application\/ld\+json/.test(m[1])) continue;
   assert.match(m[1],/\bsrc=/,"inline script: "+m[2].slice(0,60));
 }
 assert.match(html,/src="\/tim-app\.js"/); assert.match(html,/src="\/tim-boot\.js"/);
 assert.ok(app.length>1000000,"app extracted"); assert.ok(boot.includes("beforeinstallprompt"));
 new vm.Script(app); new vm.Script(boot);
});
test("52-3 no inline event handlers anywhere in app sources",()=>{
 for(const [n,s] of [["index",html],["app",app],["boot",boot]])
   assert.ok(!/\son(click|change|submit|input|load|error)\s*=/i.test(s),n);
 assert.match(app,/data-tim-retry/); assert.match(app,/addEventListener\("click"/);
});
test("52-4 print docs use external tim-print.js, no onclick",()=>{
 assert.ok(fs.existsSync(path.join(R,"tim-print.js")));
 assert.match(app,/tim-print\.js/);
 const p=fs.readFileSync(path.join(R,"tim-print.js"),"utf8");
 assert.match(p,/addEventListener/); assert.match(p,/window\.print/); new vm.Script(p);
});
test("52-5 SW precaches app/boot/print; build id in app+sw+meta agree",()=>{
 for(const f of ["tim-app.js","tim-boot.js","tim-print.js"]) assert.ok(sw.includes(f),f);
 const bid=(app.match(/TIM_BUILD_ID\s*=\s*"([0-9a-f]{12})"/)||[])[1];
 assert.ok(bid); assert.ok(sw.includes(bid),"sw build"); assert.ok(html.includes('name="tim-build" content="'+bid+'"'),"meta build");
});
test("52-6 tailwind local or honest host-restricted",()=>{
 if(html.includes("cdn.tailwindcss.com")){
   assert.match(csp,/script-src[^;]*cdn\.tailwindcss\.com/);
 } else {
   assert.match(html,/src="\/tim-tailwind\.js"/);
   assert.ok(fs.existsSync(path.join(R,"tim-tailwind.js")));
 }
});
