const test=require('node:test'),assert=require('node:assert'),fs=require('node:fs');
const sql=fs.readFileSync('tim_bundle113_deep.sql','utf8'),app=fs.readFileSync('tim-app.js','utf8');
test('link_regid dropped, no relink',()=>{assert.match(sql,/drop function if exists public\.tim_google_link_regid/);assert.match(sql,/already_linked/);});
test('push scoped rep, doctor forbidden path',()=>{assert.match(sql,/v_kind='rep'/);assert.match(sql,/THEO-B/);});
test('girls hi 9',()=>{assert.match(sql,/else 9 end/);});
test('schedule full rep, scopeless fail',()=>{assert.match(sql,/tim113sched/);assert.match(sql,/rep_scope.*boys.*girls/s);assert.doesNotMatch(app,/حذف الجدول بالكامل للأدمن/);});
test('camera mic self, push same-origin',()=>{assert.match(fs.readFileSync('vercel.json','utf8'),/camera=\(self\)/);assert.match(fs.readFileSync('sw.js','utf8'),/u\.origin===self\.location\.origin/);assert.match(fs.readFileSync('api/push.js','utf8'),/body\.url/);});
test('honest catalog/update/clipboard/settings',()=>{assert.match(app,/تعذّر النشر للسحابة/);assert.match(fs.readFileSync('tim-update97.js','utf8'),/تعذّر التحقق من النسخة/);assert.match(app,/Promise\.resolve\(navigator\.clipboard/);assert.match(app,/لا تُغيّر المحرك بعد/);});
test('overlay aden/spaces',()=>{const o=fs.readFileSync('tim-fix113.js','utf8');assert.match(o,/Asia\/Aden/);assert.match(o,/مادة الأمانة الطبية/);});
