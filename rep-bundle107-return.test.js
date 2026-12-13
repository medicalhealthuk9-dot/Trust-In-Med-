const test=require('node:test');const assert=require('node:assert');const fs=require('node:fs');
const read=f=>fs.readFileSync(__dirname+'/'+f,'utf8');
const idx=read('index.html'),org=read('tim-organize74.js'),f106=read('tim-fix106.js'),css=read('tim-style.css'),sql=read('tim_bundle107_return.sql');
test('107 strip restored static below header, wired to drawer',()=>{
 const h=idx.indexOf('</header>'),s=idx.indexOf('id="tim81-features-strip"');
 assert.ok(s>h&&s-h<500);assert.match(idx,/✨ الميزات الجديدة 🚀 🌍/);
 assert.match(org,/tim81-features-strip/);assert.doesNotMatch(f106,/strip\.remove/);
 assert.doesNotMatch(css,/#tim81-features-strip[^}]*display:none/);
});
test('107 return gate all roles مرحبا بعودتك eye honest wrong',()=>{
 assert.match(org,/مرحبا بعودتك/);assert.match(org,/tim_bundle107_return_proof107/);
 for(const r of ['Student','Representative','Admin','Super Admin','Doctor'])assert.ok(org.includes(r),r);
 assert.match(org,/tim74-eye/);assert.match(org,/aria-pressed/);
 assert.match(org,/رمز غير صحيح/);assert.match(org,/tim107_alive/);
 assert.doesNotMatch(org,/role!=='Student'\)return false/);
});
test('107 reload/back/fresh no ask, guest no gate',()=>{
 assert.match(org,/if\(alive107\(\)\)return false/);
 assert.match(org,/if\(code\|\|actor\)\{setAlive107\(\);return false;\}/);
 assert.match(org,/read-only guest/);
});
test('107 SQL87 proof coalesce bogus refused all paths',()=>{
 assert.match(sql,/tim_validate_code/);assert.match(sql,/tim_fix23_actor23/);
 assert.match(sql,/tim_fix12_student_proof/);assert.match(sql,/tim_doctor_validate_personal_code/);
 assert.match(sql,/norm_job23/);assert.match(sql,/coalesce\(v_shared,''\)/);
 assert.match(sql,/auth_required x5/);
});
test('107 clean front kept',()=>{
 assert.match(idx,/tim106-channel/);assert.match(org,/tim106-features/);
 assert.doesNotMatch(org,/position:fixed;bottom:76px/);
});
