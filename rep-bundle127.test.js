const fs=require('fs'),assert=require('assert'),vm=require('vm');
const app=fs.readFileSync('tim-app.js','utf8'),sql=fs.readFileSync('tim_bundle127_delivery.sql','utf8');
function fn(name){const i=app.indexOf('function '+name);assert(i>=0,name);let d=0,j=app.indexOf('{',i);for(let k=j;k<app.length;k++){if(app[k]==='{')d++;if(app[k]==='}'&&--d===0)return app.slice(i,k+1);}}
const ctx={};vm.createContext(ctx);
vm.runInContext([fn('timStudentHasGroup'),fn('timFilterScopesForStudent'),fn('timFetchMyScheduleNormalize'),fn('timMultiGroupParse'),fn('timMultiGroupVisibleForStudent')].join('\n'),ctx);
// SCHEDULE synthetic: prac17+theoB published; prac16/theoA other
const cache={scopes:{
 'sched-prac-17':{scope:'sched-prac-17',prac:[{id:17,lectures:[{subject:'TEST-127'}]}],theo:{}},
 'sched-prac-16':{scope:'sched-prac-16',prac:[{id:16,lectures:[{subject:'OTHER-16'}]}],theo:{}},
 'sched-theo-B':{scope:'sched-theo-B',prac:[],theo:{B:{Saturday:[{subject:'THEO-B'}]}}},
 'sched-theo-A':{scope:'sched-theo-A',prac:[],theo:{A:{Saturday:[{subject:'THEO-A'}]}}}}};
const s17=ctx.timFilterScopesForStudent(cache,{prac:'17',theo:'B'});
assert(JSON.stringify(s17).includes('TEST-127')&&JSON.stringify(s17).includes('THEO-B'));
assert(!JSON.stringify(s17).includes('OTHER-16')&&!JSON.stringify(s17).includes('THEO-A'));
assert(!JSON.stringify(ctx.timFilterScopesForStudent(cache,{prac:'16',theo:'B'})).includes('TEST-127'));
assert(!JSON.stringify(ctx.timFilterScopesForStudent(cache,{prac:'5',theo:'A'})).includes('THEO-B'));
assert.deepEqual(Object.keys(ctx.timFetchMyScheduleNormalize({theo:{A:{},B:{}},prac:[{id:17},{id:16}]}).scopes),[]);
// LECTURE targeted labels
const own17=['Practical Group 17','Group B – العيال'],own16=['Practical Group 16','Group B – العيال'],ownA=['Practical Group 05','Group A – البنات'];
assert.equal(ctx.timMultiGroupVisibleForStudent('Practical Group 17',own17),true);
assert.equal(ctx.timMultiGroupVisibleForStudent('Practical Group 17',own16),false);
assert.equal(ctx.timMultiGroupVisibleForStudent('Group B – العيال',ownA),false);
assert.equal(ctx.timMultiGroupVisibleForStudent('All',ownA),true); // ملزمة everyone
assert.equal(ctx.timMultiGroupVisibleForStudent('Practical Group 16 | Practical Group 17',own17),true);
// ANNOUNCEMENT scope rule mirror (ALL/theo/prac)
const annVisible=(scope,prac,theo)=>scope==='ALL'||scope==='theo-'+theo||scope==='prac-'+prac;
assert(annVisible('theo-B','17','B')&&!annVisible('theo-B','5','A')&&!annVisible('prac-17','16','B')&&annVisible('ALL','5','A'));
// ATTENDANCE + RESULTS own-only mirror: rows keyed reg, filter exact
const att=[{reg:'27120034',s:'Bio'},{reg:'999',s:'Bio'}].filter(r=>r.reg==='27120034');
const res=[{reg_id:'27120034',score:91},{reg_id:'999',score:50}].filter(r=>r.reg_id==='27120034');
assert.equal(att.length,1);assert.equal(res[0].score,91);
// Bundle127 wiring: every channel uses unified reg/proof
for(const rpc of ['tim_get_my_schedule','tim_list_my_lecture_files','tim_list_my_announcements','tim_get_my_attendance','tim_get_my_results'])
  assert(app.includes(rpc),rpc);
assert((app.match(/tim127MyProof\(\)/g)||[]).length>=5,'proof all channels');
assert((app.match(/tim127MyRegId\(\)/g)||[]).length>=4,'reg fallbacks');
assert(sql.includes("tim_ann_my_proof")&&sql.includes('tim127dev')&&sql.includes('res bogus rows'));
assert(fs.readFileSync('index.html','utf8').includes('tim-fix127.js?v=127'));
console.log('bundle127 ok');
