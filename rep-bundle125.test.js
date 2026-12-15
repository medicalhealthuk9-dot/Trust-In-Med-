const fs=require('fs'),assert=require('assert'),vm=require('vm');
// boot norm in sandbox (pre-paint role resolution)
const store={'trust_in_med_google_session_v1':JSON.stringify({role:'المشرف الأعلى',email:'x'})};
const ctx={window:{},addEventListener:()=>{},document:{documentElement:{dataset:{}}},
 localStorage:{getItem:k=>store[k]||null},
 sessionStorage:{getItem:k=>k==='tim107_alive'?'1':null},console};
ctx.window=ctx; vm.createContext(ctx);
vm.runInContext(fs.readFileSync('tim-boot.js','utf8'),ctx);
assert.strictEqual(ctx.tim125Norm('المشرف الأعلى'),'Super Admin');
assert.strictEqual(ctx.tim125Norm('مندوبة'),'Representative');
assert.strictEqual(ctx.tim125Norm('مسؤول النظام'),'Admin');
assert.strictEqual(ctx.tim125Norm(''),'');           // unknown != Student
assert.strictEqual(ctx.tim125Norm('???'),'');
assert.strictEqual(ctx.__tim125Role,'Super Admin');  // Arabic SA stored role resolves
assert.strictEqual(ctx.document.documentElement.dataset.timStaff,'1');
assert.strictEqual(ctx.document.documentElement.dataset.timSession,'1');
assert(ctx.tim125IsStaff('Representative')&&ctx.tim125IsStaff('Admin'));
assert(!ctx.tim125IsStaff('Student')&&!ctx.tim125IsStaff('Doctor')&&!ctx.tim125IsStaff(''));
const h=fs.readFileSync('index.html','utf8');
['tim125-restore','data-tim-session','tim-fix125.js?v=125','المشرف الأعلى'].forEach(x=>assert(h.includes(x),x));
const f120=fs.readFileSync('tim-fix120.js','utf8'),f121=fs.readFileSync('tim-fix121.js','utf8'),
 f123=fs.readFileSync('tim-fix123.js','utf8'),f124=fs.readFileSync('tim-fix124.js','utf8'),
 f125=fs.readFileSync('tim-fix125.js','utf8');
assert(!f120.includes("s.role='Student'"),'120 must not rewrite stored staff role to Student');
assert(f120.includes('unknown role hides NOTHING')&&f121.includes('unknown hides nothing'));
assert(f121.includes('tim121CanSettings=function(r){return window.tim121CanSeeAdmin(r);}'));
assert(f123.includes('isStaff125')&&f124.includes('isStaff125'));
assert(!f124.includes("body.textContent||'').slice(0,4000)"),'124 body-scan flip removed');
['mobile-menu-btn','tim-role-switch-btn','timGateOpenSwitch79','gate stuck','nav-btn','tim89-affairs-btn'].forEach(x=>assert(f125.includes(x),x));
assert(!f125.includes('confirm('),'no native confirm');
console.log('bundle125 ok');
