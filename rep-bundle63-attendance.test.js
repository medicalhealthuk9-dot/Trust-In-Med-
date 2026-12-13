// Bundle 63 smart attendance: excuses, 75% pre-break warning,
// doctor quick sheet, university report polish. Failing-first.
const fs=require('fs');const assert=require('assert');
const app=fs.readFileSync(__dirname+'/tim-app.js','utf8');
const sql=fs.existsSync(__dirname+'/tim_bundle63_attendance.sql')?fs.readFileSync(__dirname+'/tim_bundle63_attendance.sql','utf8'):'';
let n=0;function t(name,fn){try{fn();n++;console.log('ok',name);}catch(e){console.log('FAIL',name,e.message);process.exitCode=1;}}
function extract(name){const i=app.indexOf('function '+name+'(');assert(i>=0,name+' missing');let d=0,j=app.indexOf('{',i);for(let k=j;k<app.length;k++){if(app[k]==='{')d++;if(app[k]==='}'&&--d===0)return app.slice(i,k+1);}throw new Error('unbalanced');}
function pure(name){return eval('('+extract(name).replace(new RegExp('^function '+name),'function')+')');}

t('75 warning levels: below/edge(0)/near(1)/safe/noData',()=>{
  const f=pure('timBundle63Warn75');
  assert.strictEqual(f(2,4).level,'below'); // 50%
  assert.strictEqual(f(3,4).level,'edge'); // 75% allowed 0
  assert.strictEqual(f(6,7).level,'near'); // allowed 1
  assert.strictEqual(f(10,10).level,'safe');
  assert.strictEqual(f(0,0).level,'nodata');
  assert.strictEqual(f(5,0).level,'nodata');
  assert.strictEqual(f(3,4).allowed,0);
});
t('excuse valid: category/date/reason bounds',()=>{
  const f=pure('timBundle63ExcuseValid');
  assert.strictEqual(f({category:'مرض',date:'2026-12-10',reason:'كنت مريضاً'},'2026-12-13').ok,true);
  assert.strictEqual(f({category:'x',date:'2026-12-10',reason:'سبب كافٍ هنا'},'2026-12-13').ok,false);
  assert.strictEqual(f({category:'مرض',date:'2026-12-20',reason:'سبب كافٍ هنا'},'2026-12-13').ok,false); // future
  assert.strictEqual(f({category:'مرض',date:'2026-01-01',reason:'سبب كافٍ هنا'},'2026-12-13').ok,false); // too old
  assert.strictEqual(f({category:'مرض',date:'2026-12-10',reason:'ab'},'2026-12-13').ok,false);
});
t('quick sheet: today defaults, mark-all-present except exceptions',()=>{
  const f=pure('timBundle63QuickMarks');
  const m=f(['a','b','c'],['b']);
  assert.deepStrictEqual(m,{a:'P',b:'A',c:'P'});
  assert.deepStrictEqual(f([],[]),{});
});
t('uni report polish: summary counts + below75 flagged, nodata not zero',()=>{
  const f=pure('timBundle63UniSummary');
  const s=f([{pct:50,totalHeld:4},{pct:100,totalHeld:2},{pct:null,totalHeld:0}]);
  assert.strictEqual(s.students,3);assert.strictEqual(s.below75,1);assert.strictEqual(s.noData,1);
});
t('UI wiring: excuse submit/my/staff, quick sheet, warn banner',()=>{
  ['tim_bundle63_excuse_submit63','tim_bundle63_excuse_my63','tim_bundle63_excuse_staff63','tim_bundle63_excuse_decide63','data-bundle63-excuse-submit','data-bundle63-excuse-decide','data-bundle63-quick','timBundle63WarnHtml'].forEach(x=>assert(app.includes(x),x));
});
t('SQL56: table, scoped decide, bogus refusals, null-gate',()=>{
  assert(sql.includes('tim_absence_excuses'));
  assert(sql.includes('tim_bundle63_excuse_decide63'));
  assert(sql.includes('tim_fix23_student_gender_scope'));
  assert(sql.includes('bogus'));
  assert(!/<> 'Admin'/.test(sql));
});
console.log(n+' passed');
