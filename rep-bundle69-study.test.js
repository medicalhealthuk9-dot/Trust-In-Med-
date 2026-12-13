const fs=require('fs'),assert=require('assert'),path=require('path');
const R=__dirname;
const idx=fs.readFileSync(path.join(R,'index.html'),'utf8');
const app=fs.readFileSync(path.join(R,'tim-app.js'),'utf8');
const sw=fs.readFileSync(path.join(R,'sw.js'),'utf8');
let js='';try{js=fs.readFileSync(path.join(R,'tim-study69.js'),'utf8');}catch(e){}
let sql='';try{sql=fs.readFileSync(path.join(R,'tim_bundle69_study.sql'),'utf8');}catch(e){}
let pass=0;function t(n,f){try{f();pass++;console.log('PASS',n);}catch(e){console.log('FAIL',n,e.message);process.exitCode=1;}}
t('study script wired + sw precache',()=>{assert(idx.includes('/tim-study69.js'));assert(sw.includes('tim-study69.js'));});
t('tasks+notes+gpa UI present',()=>{assert(js.includes('خطة مذاكرتي'));assert(js.includes('ملاحظاتي'));assert(js.includes('حاسبة التقدير'));});
t('own-proof RPCs only, no reg-alone',()=>{assert(sql.includes('tim_fix12_student_proof'));assert(sql.includes('tim_bundle69_task_add69'));assert(sql.includes('tim_bundle69_note_save69'));assert(!/grant execute[^;]*tim_bundle69[^;]*to public/i.test(sql));});
t('bogus verification in SQL',()=>{assert(sql.includes('bogus'));assert(sql.includes('auth_required'));});
t('honest SQL-missing refusal',()=>{assert(js.includes('SQL #62'));});
t('gender variant normalized in closed-rows check',()=>{assert(!app.includes('gender === "أنثى"'));});
t('gpa calc pure logic',()=>{const m=js.match(/function tim69Grade69[^\n]*/);assert(m);const f=eval('('+m[0].replace('function tim69Grade69','function')+')');assert.strictEqual(f(95),'ممتاز');assert.strictEqual(f(40),'راسب');});
console.log(pass+'/7');
