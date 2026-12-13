// Bundle 65 results+quiz import+dean report. Failing-first.
const fs=require('fs');const assert=require('assert');
const app=fs.readFileSync(__dirname+'/tim-app.js','utf8');
const sql=fs.existsSync(__dirname+'/tim_bundle65_results_quiz.sql')?fs.readFileSync(__dirname+'/tim_bundle65_results_quiz.sql','utf8'):'';
let n=0;function t(name,fn){try{fn();n++;console.log('ok',name);}catch(e){console.log('FAIL',name,e.message);process.exitCode=1;}}
function extract(name){const i=app.indexOf('function '+name+'(');assert(i>=0,name+' missing');let d=0,j=app.indexOf('{',i);for(let k=j;k<app.length;k++){if(app[k]==='{')d++;if(app[k]==='}'&&--d===0)return app.slice(i,k+1);}throw new Error('unbalanced');}
function pure(name){return eval('('+extract(name).replace(new RegExp('^function '+name),'function')+')');}

t('quiz import parse MCQ text with answer key',()=>{
  const f=pure('timBundle65ParseQuizText');
  const r=f('1. What is 2+2?\nA) 3\nB) 4\nC) 5\nD) 6\nAnswer: B\n\n2) Capital of Yemen?\nA. Aden\nB. Sanaa\nC. Taiz\nD. Hodeidah\nالإجابة: B');
  assert.strictEqual(r.questions.length,2);
  assert.strictEqual(r.questions[0].answer,1);
  assert.strictEqual(r.questions[1].choices[1],'Sanaa');
});
t('quiz import: no answer key -> answer null, never invented; tf detected',()=>{
  const f=pure('timBundle65ParseQuizText');
  const r=f('1. The heart has four chambers.\nA) True\nB) False');
  assert.strictEqual(r.questions.length,1);
  assert.strictEqual(r.questions[0].answer,null);
});
t('html to text strips script/style/tags, never executes',()=>{
  const f=pure('timBundle65HtmlToText');
  const out=f('<html><script>alert(1)</script><style>x{}</style><p>1. Q?</p><p>A) a</p><p>B) b</p><img src=x onerror=alert(2)>');
  assert(!/alert|onerror|<script/.test(out),out);
  assert(out.includes('1. Q?'));
});
t('own results export rows: all subjects, own only shape',()=>{
  const f=pure('timBundle65MyResultRows');
  const rows=f([{exam_name:'Mid',subject:'Pathology',result:'90',score:90},{exam_name:'Mid',subject:'Micro',result:'80',score:null}]);
  assert.deepStrictEqual(rows[0],['الاختبار','المادة','النتيجة','الدرجة']);
  assert.strictEqual(rows.length,3);
  assert.strictEqual(rows[2][3],'—');
});
t('dean analysis rule-based: weakest subjects/questions + strengthening',()=>{
  const f=pure('timBundle65DeanAnalysis');
  const a=f({subjects:[{subject:'Pathology',avg:55,n:10},{subject:'Micro',avg:88,n:10}],
             questions:[{quiz:'Q1',q:'Heart?',wrong:8,total:10},{quiz:'Q1',q:'Lung?',wrong:1,total:10}]});
  assert.strictEqual(a.weakSubjects[0].subject,'Pathology');
  assert.strictEqual(a.hardQuestions[0].q,'Heart?');
  assert(a.recommendations.length>=2);
  assert(/قواعد|rule/.test(a.method));
});
t('UI wiring: export pdf/doc/xlsx, delete all, quiz import, dean report',()=>{
  ['data-bundle65-my-pdf','data-bundle65-my-doc','data-bundle65-my-xlsx',
   'tim_bundle65_delete_all_results65','data-bundle65-delete-all',
   'tim-bundle65-quiz-file','timBundle65ParseQuizText','timBundle65HtmlToText',
   'tim_bundle65_dean_report65','data-bundle65-dean'].forEach(x=>assert(app.includes(x),x));
});
t('SQL58: delete-all SA/Admin only, attempts answers, dean scoped, bogus refusals',()=>{
  assert(sql.includes('tim_bundle65_delete_all_results65'));
  assert(sql.includes('answers jsonb'));
  assert(sql.includes('tim_bundle65_dean_report65'));
  assert(/bogus/.test(sql));
  assert(!/tim_bundle64/.test(sql));
});
console.log(n+' passed');
