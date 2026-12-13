const fs=require('fs'),assert=require('assert'),path=require('path');const R=__dirname;
const idx=fs.readFileSync(path.join(R,'index.html'),'utf8'),sw=fs.readFileSync(path.join(R,'sw.js'),'utf8');
let js='';try{js=fs.readFileSync(path.join(R,'tim-integrate71.js'),'utf8');}catch(e){}
let pass=0;function t(n,f){try{f();pass++;console.log('PASS',n);}catch(e){console.log('FAIL',n,e.message);process.exitCode=1;}}
t('wired+precache',()=>{assert(idx.includes('/tim-integrate71.js'));assert(sw.includes('tim-integrate71.js'));});
t('share links whatsapp telegram email',()=>{assert(js.includes('wa.me'));assert(js.includes('t.me/share'));assert(js.includes('mailto:'));});
t('google calendar template',()=>{assert(js.includes('calendar.google.com/calendar/render'));});
t('honest no mandatory app + keys note',()=>{assert(js.includes('لا يحتاج'));assert(js.includes('مفاتيح'));});
t('calendar url pure logic',()=>{const m=js.match(/function tim71CalUrl71[\s\S]*?\n}/);assert(m);const f=eval('('+m[0].replace('function tim71CalUrl71','function')+')');const u=f('Bio 2','2026-12-20');assert(u.includes('20261220'));assert(u.includes('Bio'));});
console.log(pass+'/5');
