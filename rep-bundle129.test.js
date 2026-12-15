const fs=require('fs'),assert=require('assert'),vm=require('vm');
const idx=fs.readFileSync('index.html','utf8'),f125=fs.readFileSync('tim-fix125.js','utf8'),
 f129=fs.readFileSync('tim-fix129.js','utf8'),app=fs.readFileSync('tim-app.js','utf8');
// ROOT regression: session CSS must exempt intentional switch gate
assert(idx.includes('html[data-tim-session="1"]:not(.tim129-switch) #prod-access-gate'),'css switch exempt');
assert(!idx.includes('html[data-tim-session="1"] #prod-access-gate{'),'old blanket hide gone');
assert(idx.includes('tim-fix129.js?v=129'));
// fix125 restore must not hide switch gate; stuck-gate cleanup un-blanks main
assert(f125.includes("!document.documentElement.classList.contains('tim129-switch')"));
assert(f125.includes("sh.classList.remove('tim-gate-open')"));
// prompt: code details opened, focused, cancel label, session preserved
['prod-gate-code-details','det.open=true','inp.focus()','إلغاء — رجوع لصلاحيتي الحالية',
 'جلستك الحالية محفوظة','Escape','tim-gate-open','tim-login-page',
 "setProperty('display','flex','important')"].forEach(x=>assert(f129.includes(x),x));
// app switch path intact (gate in switch mode, back/lock controls)
assert(app.includes('timGateOpenSwitch79')&&idx.includes('prod-gate-back79'));
// pure logic: force only switch-on + gate not success-hidden
const ctx={window:{},document:{addEventListener(){},documentElement:{classList:{contains:()=>false,add(){},remove(){}}},
 getElementById:()=>null,body:{classList:{contains:()=>false,remove(){}}},readyState:'complete'},
 MutationObserver:class{observe(){}},getComputedStyle:()=>({display:'none'}),setTimeout,console};
ctx.window=ctx;vm.createContext(ctx);vm.runInContext(f129,ctx);
assert.equal(ctx.tim129ShouldForce(true,false),true,'switch prompt forced visible');
assert.equal(ctx.tim129ShouldForce(true,true),false,'success-hidden never reopened');
assert.equal(ctx.tim129ShouldForce(false,false),false,'boot gate untouched');
console.log('bundle129 ok');
