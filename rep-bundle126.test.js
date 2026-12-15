const fs=require('fs'),assert=require('assert');
const app=fs.readFileSync('tim-app.js','utf8');
const sql=fs.readFileSync('tim_bundle126_publish.sql','utf8');
// ROOT assertions
assert(app.includes('__tim126BundleFallback'),'bundle auth failure falls back per-scope');
assert(app.includes('(!_code && (ui.role === "Admin" || ui.role === "Super Admin"))'),'Google staff JWT publish');
assert(app.includes('tim_rep_get_published_scopes'),'verify JWT fallback');
assert(sql.includes("'admin','superadmin'"),'SQL95 lowercase roles');
assert(sql.includes("tim_validate_code(p_code)='Super Admin'"),'SQL95 device token publish');
assert(fs.readFileSync('index.html','utf8').includes('tim-fix126.js?v=126'));
// Synthetic TEST prac17 fragment -> student filter (mirror server/client rules)
function filter(cache,student){
  const out={prac:[],theo:{}};
  const f=cache.scopes['sched-prac-'+student.prac];
  if(f&&f.prac.length===1&&String(f.prac[0].id)===String(student.prac))out.prac=f.prac;
  const t=cache.scopes['sched-theo-'+student.theo];
  if(t&&t.theo[student.theo])out.theo[student.theo]=t.theo[student.theo];
  return out;
}
const frag={scope:'sched-prac-17',kind:'prac',group:17,prac:[{id:17,day:'Saturday',lectures:[{subject:'TEST-126'}]}],theo:{}};
const cache={scopes:{'sched-prac-17':frag}};
assert.strictEqual(filter(cache,{prac:'17',theo:'B'}).prac[0].lectures[0].subject,'TEST-126','prac17 sees');
assert.strictEqual(filter(cache,{prac:'16',theo:'B'}).prac.length,0,'prac16 excluded');
assert.deepStrictEqual(filter(cache,{prac:'17',theo:'A'}).theo,{},'theoA excluded');
// delete = scope removed -> nobody sees
delete cache.scopes['sched-prac-17'];
assert.strictEqual(filter(cache,{prac:'17',theo:'B'}).prac.length,0,'deleted gone');
console.log('bundle126 ok');
