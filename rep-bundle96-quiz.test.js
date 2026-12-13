const test=require('node:test');const assert=require('node:assert');const fs=require('fs');
const read=f=>fs.existsSync(__dirname+'/'+f)?fs.readFileSync(__dirname+'/'+f,'utf8'):'';
const app=read('tim-app.js');const sql=read('tim_bundle96_quiz.sql');
function loadFn(name){const i=app.indexOf('function '+name+'(');assert.ok(i>=0,name+' exists');let d=0,j=app.indexOf('{',i);for(let k=j;k<app.length;k++){if(app[k]==='{')d++;if(app[k]==='}'&&--d===0)return eval('('+app.slice(i,k+1)+')');}throw new Error(name);}
test('96 cell25 Users delete Admin: Student/Rep only, never Doctor/Admin/SA/self',()=>{
 const f=loadFn('timBundle96DeletePerm96');
 assert.equal(f('Admin',{role:'Student',email:'s@x'},'a@x').ok,true);
 assert.equal(f('Admin',{role:'Representative',email:'r@x'},'a@x').ok,true);
 for(const r of ['Doctor','Admin','Super Admin'])assert.equal(f('Admin',{role:r,email:'t@x'},'a@x').ok,false,r);
 assert.equal(f('Admin',{role:'Student',email:'a@x'},'A@x').ok,false,'self');
 assert.equal(f('Super Admin',{role:'Doctor',email:'d@x'},'sa@x').ok,true);
 assert.equal(f('Student',{role:'Student',email:'s@x'},'x@x').ok,false);
 // button + handler both use the delete guard (not manage perm), double-click disabled
 assert.ok((app.match(/timBundle96DeletePerm96/g)||[]).length>=3,'wired button+handler');
 assert.match(app,/\[data-gu-del\]"\)\.forEach[\s\S]{0,2500}b\.disabled = true/,'delete disables while running');
});
test('96 cell26 CSV export Rep: staff + own-gender consistent students, links masked, dup/contradictory closed',()=>{
 const f=loadFn('timBundle96CsvVisible96');
 const roster=[
  {studentCode:'1',gender:'ذكر',pracGroup:17,theoGroup:'B'},
  {studentCode:'2',gender:'انثى',pracGroup:3,theoGroup:'A'},
  {studentCode:'3',gender:'ذكر',pracGroup:1,theoGroup:'B'},
  {studentCode:'4',gender:'ذكر',pracGroup:12,theoGroup:'B'},
  {studentCode:'4',gender:'ذكر',pracGroup:12,theoGroup:'B'}];
 const users=[
  {email:'boy@x',role:'Student',linkedStudentId:'1'},
  {email:'girl@x',role:'Student',linkedStudentId:'2'},
  {email:'bad@x',role:'Student',linkedStudentId:'3'},
  {email:'dup@x',role:'Student',linkedStudentId:'4'},
  {email:'unlinked@x',role:'Student',linkedStudentId:''},
  {email:'doc@x',role:'Doctor',linkedStudentId:'2'},
  {email:'rep@x',role:'Representative',linkedStudentId:'1'}];
 const out=f(users,roster,'boys');
 assert.deepEqual(out.map(u=>u.email),['boy@x','doc@x','rep@x']);
 assert.equal(out[1].linkedStudentId,'','cross-gender staff link masked');
 assert.equal(out[2].linkedStudentId,'1','own-gender staff link kept');
 assert.deepEqual(f(users,roster,''),[],'scopeless Rep exports nothing');
 assert.match(app,/timBundle96CsvVisible96\(all, roster/,'CSV handler uses it');
});
test('96 cell27 quiz Student: #41 consistency client belt, batch-wide only when closed',()=>{
 const f=loadFn('timBundle96QuizConsistent96');
 assert.equal(f(17,'B'),true);assert.equal(f(3,'A'),true);
 assert.equal(f(1,'B'),false,'boy in prac1 closed');assert.equal(f(17,'A'),false);
 assert.equal(f('','B'),false,'no prac closed');assert.equal(f(17,''),false);
 assert.match(app,/function timFix12QuizScopeMatch[\s\S]{0,500}timBundle96QuizConsistent96/,'scope match uses it');
});
test('96 cell27 SQL: student scope consistency + batch filter list/submit/scores, bogus fail-closed',()=>{
 assert.match(sql,/SQL #80/);
 assert.match(sql,/create or replace function public\.tim_fix12_student_scope[\s\S]*tim_fix23_student_gender_scope/,'#41 in student scope');
 assert.match(sql,/create or replace function public\.tim_list_quizzes[\s\S]*batch_id73[\s\S]*batch_id72/,'list batch filter');
 assert.match(sql,/create or replace function public\.tim_submit_quiz[\s\S]*batch_id73[\s\S]*quiz_not_in_scope/,'submit batch filter');
 assert.match(sql,/create or replace function public\.tim_my_quiz_scores[\s\S]*batch_id73/,'scores batch filter');
 assert.match(sql,/coalesce\(q\.batch_id73, v_def\) = coalesce\(v_batch, v_def\)|coalesce\(v_quiz\.batch_id73, v_def\)/,'null batch = default Batch 11 both sides');
 for(const s of ['list bogus','submit bogus','scores bogus'])assert.ok(sql.includes(s),s);
 assert.ok(sql.includes('bogus-dummy'));
 // answers still withheld in list, stored on submit (bundle62/65 behaviour preserved)
 assert.ok(!/tim_list_quizzes[\s\S]{0,3000}'answer'/.test(sql.split('tim_submit_quiz')[0]),'no answers in list');
 assert.match(sql,/insert into public\.tim_quiz_attempts[\s\S]{0,200}answers/,'submit stores answers');
});
