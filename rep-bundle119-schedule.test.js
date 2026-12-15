const fs=require('fs'),assert=require('assert'),vm=require('vm');
const app=fs.readFileSync('tim-app.js','utf8'),sql=fs.readFileSync('tim_bundle119_schedule_isolation.sql','utf8');
function fn(name){const i=app.indexOf('function '+name);assert(i>=0,name);let d=0,j=app.indexOf('{',i);for(let k=j;k<app.length;k++){if(app[k]==='{')d++;if(app[k]==='}'&&--d===0)return app.slice(i,k+1);}}
const ctx={};vm.createContext(ctx);
vm.runInContext([fn('timStudentHasGroup'),fn('timFilterScopesForStudent'),fn('timFetchMyScheduleNormalize'),fn('timValidateScopeFragment'),fn('timParseScope')].join('\n'),ctx);
// Synthetic TEST publish prac17 + theoB
const cache={scopes:{
 'sched-prac-17':{scope:'sched-prac-17',kind:'prac',group:17,prac:[{id:17,lectures:[{subject:'TEST-119'}]}],theo:{},publishedAt:'2026-12-15T00:00:00Z'},
 'sched-prac-16':{scope:'sched-prac-16',kind:'prac',group:16,prac:[{id:16,lectures:[{subject:'OTHER-16'}]}],theo:{}},
 'sched-theo-B':{scope:'sched-theo-B',kind:'theo',group:'B',prac:[],theo:{B:{Saturday:[{subject:'THEO-B'}]}}},
 'sched-theo-A':{scope:'sched-theo-A',kind:'theo',group:'A',prac:[],theo:{A:{Saturday:[{subject:'THEO-A'}]}}}}};
const mine=ctx.timFilterScopesForStudent(cache,{prac:'17',theo:'B'});
assert.equal(mine.prac[0].lectures[0].subject,'TEST-119'); // prac17 sees his
assert.deepEqual(Object.keys(mine.theo),['B']); // theo B only
assert(!JSON.stringify(mine).includes('OTHER-16')); // no prac16 leak
assert(!JSON.stringify(mine).includes('THEO-A')); // no girls leak
const other=ctx.timFilterScopesForStudent(cache,{prac:'16',theo:'B'});
assert(!JSON.stringify(other).includes('TEST-119')); // 17 lecture excluded from 16
const girl=ctx.timFilterScopesForStudent(cache,{prac:'5',theo:'A'});
assert(!JSON.stringify(girl).includes('TEST-119')&&!JSON.stringify(girl).includes('THEO-B'));
// Normalize fail-closed on smuggled both theo / multiple prac
assert.deepEqual(Object.keys(ctx.timFetchMyScheduleNormalize({theo:{A:{},B:{}},prac:[{id:17},{id:16}]}).scopes),[]);
assert.deepEqual(Object.keys(ctx.timFetchMyScheduleNormalize({theo:{B:{}},prac:[{id:17}]}).scopes).sort(),['sched-prac-17','sched-theo-B']);
// Fragment validation exact-one
assert.equal(ctx.timValidateScopeFragment(cache.scopes['sched-prac-17']).ok,true);
assert.equal(ctx.timValidateScopeFragment({scope:'sched-prac-17',kind:'prac',prac:[{id:17},{id:16}],theo:{}}).ok,false);
// SQL isolation + audit + synthetic checks
assert.match(sql,/tim_bundle119_official_safe119/);assert.match(sql,/student\/doctor readers/);
assert.match(sql,/SCHEDULE_/);assert.match(sql,/tim_bundle_fragment_error\('sched-prac-17'/);
assert.match(sql,/smuggled/);
console.log('bundle119 12/12');
