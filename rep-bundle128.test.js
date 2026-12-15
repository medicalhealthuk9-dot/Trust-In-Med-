const fs=require('fs'),assert=require('assert'),vm=require('vm');
const push=fs.readFileSync('tim-push67.js','utf8'),app=fs.readFileSync('tim-app.js','utf8'),
 api=fs.readFileSync('api/push.js','utf8'),sql=fs.readFileSync('tim_bundle128_push.sql','utf8'),
 idx=fs.readFileSync('index.html','utf8');
function fn(src,name){const i=src.indexOf('function '+name);assert(i>=0,name);let d=0,j=src.indexOf('{',i);
 for(let k=j;k<src.length;k++){if(src[k]==='{')d++;if(src[k]==='}'&&--d===0)return src.slice(i,k+1);}}
const ctx={};vm.createContext(ctx);vm.runInContext(push.slice(push.indexOf('function scopeFor'),push.indexOf('var busy')),ctx);
const S=ctx.scopeFor;
// scoped mapping: targeted never widens, unknown fail-closed
assert.equal(S('All'),'ALL');assert.equal(S('ALL'),'ALL');
assert.equal(S('Group A – البنات'),'THEO-A');assert.equal(S('Group B – العيال'),'THEO-B');
assert.equal(S('theo-B'),'THEO-B');assert.equal(S('prac-17'),'PRAC-17');
assert.equal(S('Practical Group 17'),'PRAC-17');assert.equal(S('Practical Group 05'),'PRAC-5');
assert.equal(S('عملي — المجموعة 17'),'PRAC-17');
assert.equal(S(''),'');assert.equal(S('something else'),'');assert.equal(S(null),'');
// auto-enable: granted subscribes silently, default needs own tap
assert(push.includes("perm==='granted'")&&push.includes('enable({auto:true,silent:true})'));
assert(push.includes("error:'need_tap'")&&push.includes('opts.gesture'));
assert(push.includes('tim128-push-banner')&&push.includes('تفعيل الإشعارات الآن'));
assert(push.includes("banner('denied')")&&push.includes("banner('unsupported')"));
assert(push.includes('getSubscription')&&push.includes('tim_bundle94_push_subscribe94'));
// no floating bell, no toast-observer broadcast to ALL (the old leak)
assert(!push.includes('MutationObserver'),'observer leak removed');
assert(!push.includes("btn.id='tim-push67-btn'"),'floating bell removed');
// direct scoped hooks after cloud-verified success
assert(app.includes('tim128Notify("📢 تعميم جديد",title,[scope])'));
assert((app.match(/tim128Notify\("📅 جدول جديد"/g)||[]).length>=3,'schedule paths');
assert((app.match(/tim128Notify\("📚 محاضرة/g)||[]).length>=4,'lecture paths');
assert(app.includes('"REGS:" + _regs128.join(",")'),'results only saved students');
assert(!app.includes('لا يوجد إشعار فوري'),'stale no-push toast gone');
assert(app.includes('tim127MyRegId()')&&app.includes('authToken'),'bridge proof+jwt');
// api: JWT sender, scope validation, dedupe
assert(api.includes('Authorization: jwt')&&api.includes('REGS:[0-9,]+')&&api.includes('bad_scope'));
assert(api.includes('seen.has(ep)'));
// SQL97: student proof variants + REGS intersect
assert(sql.includes('tim128sub')&&sql.includes("tim_ann_my_proof(btrim(p_reg_id),p_code)"));
assert(sql.includes('tim128regs')&&sql.includes('string_to_array'));
assert(sql.includes('list regs bogus')&&sql.includes('sub device bogus'));
assert(idx.includes('tim-fix128.js?v=128')&&idx.includes('tim-push67.js?v=128'));
console.log('bundle128 ok');
