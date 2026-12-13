const test=require('node:test');const assert=require('node:assert');const fs=require('fs');
const read=f=>fs.existsSync(__dirname+'/'+f)?fs.readFileSync(__dirname+'/'+f,'utf8'):'';
test('96 cell28 quiz submit student scope: #41 consistency + batch filter server-side',()=>{
 const s=read('tim_bundle96_doctors.sql');
 assert.ok(s.includes('tim_fix23_student_gender_scope'),'scope must delegate to #41 consistency');
 assert.ok(s.includes('create or replace function public.tim_fix12_student_scope'));
 assert.ok(s.includes('create or replace function public.tim_submit_quiz'));
 assert.ok(s.includes('create or replace function public.tim_list_quizzes'));
 assert.ok(s.includes('batch_id73')&&s.includes('batch_id72'),'quiz batch vs student batch');
 assert.ok(s.includes('quiz_not_in_scope'));
 assert.ok(s.includes('tim_fix12_student_proof'),'proof preserved');
 assert.ok(s.includes('official'),'official-first preserved');
});
test('96 cells29-30 doctor job uniqueness Admin/SA: lock+index+arabic digits+check rpc',()=>{
 const s=read('tim_bundle96_doctors.sql');
 assert.ok(s.includes('pg_advisory_xact_lock'),'race lock in trigger');
 assert.ok(s.includes('tim_bundle96_job_uidx96'),'unconditional-when-clean unique index');
 assert.ok(s.includes('٠١٢٣٤٥٦٧٨٩'),'arabic-indic digit fold');
 assert.ok(s.includes('tim_bundle96_job_check96'));
 assert.ok(s.includes("'admin','super'")||s.includes("('super','admin')")||s.includes("'super','admin'"));
 assert.ok(s.includes('duplicate_job_number'));
 assert.ok(s.includes('bogus'),'bogus verification');
});
test('96 client: job pre-check hook + digit fold parity',()=>{
 const c=read('tim-cells96.js');
 assert.ok(c.includes('tim_bundle96_job_check96'));
 assert.ok(c.includes('tg-jobnum')&&c.includes('tim-gu-jobnum'));
 assert.ok(read('index.html').includes('tim-cells96.js?v=96'));
 const app=read('tim-app.js');
 assert.ok(app.includes('٠١٢٣٤٥٦٧٨٩'),'client norm folds arabic digits like server');
});
