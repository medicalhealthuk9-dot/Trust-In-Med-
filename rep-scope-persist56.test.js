// Fix 56 — Rep scope persistence: reload must never show false
// scopeless for a known Rep. Simulation only, not phone proof.
"use strict";
const test=require("node:test"),assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path"),vm=require("node:vm");
const app=fs.readFileSync(path.join(__dirname,"tim-app.js"),"utf8");
function extract(name){const i=app.indexOf("function "+name+"(");assert.ok(i>=0,name);let d=0,j=app.indexOf("{",i);for(let k=j;k<app.length;k++){if(app[k]==="{")d++;if(app[k]==="}"){d--;if(!d)return (app.slice(Math.max(0,i-6),i)==="async "?"async ":"")+app.slice(i,k+1);}}throw new Error(name);}
function ctxWith(store){
  const ctx={console,Date,JSON,setTimeout:(f)=>{ctx._t.push(f);return 1;},_t:[],
    window:{},ui:{role:"Representative",repScope:"",activeView:"attendance-sheets"},
    localStorage:{getItem:k=>store[k]??null,setItem:(k,v)=>{store[k]=v;},removeItem:k=>{delete store[k];}},
    timFix19RepScope19:e=>{const s=String((e&&(e.repScope||e.rep_scope))||"");return (s==="boys"||s==="girls")?s:"";},
    timGoogleNormEmail:e=>String(e||"").trim().toLowerCase(),
    renderApp:()=>{ctx._renders=(ctx._renders||0)+1;}};
  vm.createContext(ctx);
  vm.runInContext(["timRepScopeEmail56","timFix19MyRepScope19","timFix19SetRepScope19","timFix19ClearRepScope19","timRepScopeRestore56"].map(extract).join("\n"),ctx);
  return ctx;
}
test("56-1 cloud-confirmed scope persists across reload (memory wiped)",()=>{
  const store={"trust_in_med_google_session_v1":JSON.stringify({email:"rep@x.com",role:"Representative"})};
  const c1=ctxWith(store);
  vm.runInContext('timFix19SetRepScope19({email:"rep@x.com",repScope:"boys"})',c1);
  const c2=ctxWith(store); // reload: fresh memory/ui
  assert.equal(vm.runInContext("timFix19MyRepScope19()",c2),"boys");
});
test("56-2 another account never inherits cached scope; clear wipes",()=>{
  const store={"trust_in_med_google_session_v1":JSON.stringify({email:"other@x.com"})};
  const c1=ctxWith(store);
  vm.runInContext('timFix19SetRepScope19({email:"rep@x.com",repScope:"boys"})',c1);
  assert.equal(vm.runInContext("timFix19MyRepScope19()",ctxWith(store)),"");
  const c3=ctxWith(store);vm.runInContext("timFix19ClearRepScope19()",c3);
  store["trust_in_med_google_session_v1"]=JSON.stringify({email:"rep@x.com"});
  assert.equal(vm.runInContext("timFix19MyRepScope19()",ctxWith(store)),"");
});
test("56-3 scopeless Rep auto-restores from cloud row, retries, renders",async()=>{
  const store={"trust_in_med_google_session_v1":JSON.stringify({email:"rep@x.com",role:"Representative"})};
  const c=ctxWith(store);let n=0;
  c.timGoogleLookup=async()=>{n++;return n<2?null:{role:"Representative",repScope:"boys",active:true};};
  await vm.runInContext("timRepScopeRestore56()",c);
  assert.equal(c._t.length,1,"retry scheduled after cloud miss");
  c._t[0]();await new Promise(r=>setImmediate(r));await new Promise(r=>setImmediate(r));
  assert.equal(vm.runInContext("timFix19MyRepScope19()",c),"boys");
  assert.ok(c._renders>=1);
});
test("56-4 wiring: attendance waits scope, banner honest while restoring",()=>{
  assert.match(app,/timRepScopeRestore56\(\)/);
  assert.match(app,/جارٍ استعادة نطاقك من السحابة/);
  assert.ok(!/\son(click|change|submit|input)\s*=/i.test(app));
  new vm.Script(app);
});
