const test=require('node:test'),assert=require('node:assert'),fs=require('fs');
const js=fs.readFileSync(__dirname+'/tim-affairs89.js','utf8');
const sql=fs.readFileSync(__dirname+'/tim_bundle89_affairs.sql','utf8');
const idx=fs.readFileSync(__dirname+'/index.html','utf8');
test('big icon Rep SA only',()=>{assert.match(js,/🎓 شؤون الطلاب/);assert.match(js,/Super Admin/);assert.match(js,/Representative/);assert.match(idx,/tim-affairs89/);});
test('panel sections',()=>{for(const s of ['الشكاوى والدعم','أسئلة مجهولة','أعذار الغياب','تظلمات النتائج','اقتراحات','متفوقون','بنك مشترك'])assert.match(js,new RegExp(s));});
test('sender identity reply status block',()=>{assert.match(sql,/sender_name/);assert.match(sql,/tim_affairs_block89/);assert.match(js,/حظر المرسل/);assert.match(sql,/audit/);});
test('student complaint rate limit',()=>{assert.match(js,/إرسال شكوى/);assert.match(sql,/rate_limited/);assert.match(sql,/tim_bundle89_complaint89/);});
test('staff gate bogus checks',()=>{assert.match(sql,/forbidden/);assert.match(sql,/inbox bogus/);assert.doesNotMatch(js,/alert\(/);});
