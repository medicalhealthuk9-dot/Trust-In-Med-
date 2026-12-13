const test=require('node:test'),assert=require('node:assert'),fs=require('fs');
const idx=fs.readFileSync('index.html','utf8'),a11y=fs.readFileSync('tim-a11y66.js','utf8'),
 aff=fs.readFileSync('tim-affairs89.js','utf8'),fix=fs.readFileSync('tim-fix104.js','utf8'),
 sql=fs.readFileSync('tim_bundle104_affairs.sql','utf8'),
 org=fs.readFileSync('tim-organize74.js','utf8'),upd=fs.readFileSync('tim-update97.js','utf8'),
 walk=fs.readFileSync('tim-walk99.js','utf8');
test('sidebar headings arabic in markup, pre-100 labels kept',()=>{
 for(const s of ['التنظيم والجداول','الموارد والإدارة','التصدير والنظام'])assert.ok(idx.includes(s),s);});
test('EN dictionary no longer translates group headings',()=>{
 for(const s of ["'Schedules'","'Resources & Admin'","'Export & System'"])assert.ok(!a11y.includes(s),s);});
test('fix104 restores headings + loaded',()=>{
 assert.match(fix,/SCHEDULES.*التنظيم والجداول/);assert.ok(idx.includes('tim-fix104.js?v=104'));});
test('affairs role variants normalize SA/Rep',()=>{
 assert.match(aff,/norm104/);assert.match(aff,/المشرف الأعلى/);assert.match(aff,/مندوبة/);
 assert.match(aff,/allowed\(\).*norm104|norm104\(role\(\)\)/);});
test('affairs staff code is actor-first, complaint personal-first',()=>{
 assert.match(aff,/p_code:actor\|\|personal/);assert.match(aff,/p_personal:personal\|\|actor/);
 assert.match(aff,/p_code:c\.p_personal/);});
test('affairs error deduped',()=>assert.match(aff,/fail\(ov\)===fail\(r\)/));
test('SQL85 SA returns super not null, bogus forbidden checks',()=>{
 assert.match(sql,/'kind','super','scope','all'/);assert.match(sql,/tim_validate_code/);
 assert.match(sql,/overview bogus/);assert.ok(!/return v; end if;\s*return null/.test(sql));});
test('floating stack opposite sidebar (inline-end)',()=>{
 assert.match(org,/tim74-dock[\s\S]{0,200}inset-inline-end:18px/);
 assert.match(upd,/inset-inline-end:12px/);assert.match(walk,/inset-inline-end:12px/);
 assert.match(a11y,/inset-inline-end:10px/);
 for(const id of ['#tim74-dock','#tim97-update-btn','#tim99-clean','#tim66-bar'])
  assert.ok(fix.includes(id+'{inset-inline-end'),id);});
test('sidebar nav bottom clearance',()=>assert.match(fix,/#sidebar nav\{padding-bottom:150px/));
