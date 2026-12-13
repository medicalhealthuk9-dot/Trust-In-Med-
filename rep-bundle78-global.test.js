const test=require('node:test'),assert=require('node:assert'),fs=require('node:fs');
const read=f=>fs.readFileSync(__dirname+'/'+f,'utf8');
test('78 tenant filtering + roadmap features',()=>{
 const js=read('tim-global78.js'),sql=read('tim_bundle78_global.sql'),idx=read('index.html'),org=read('tim-organize74.js');
 assert.match(js,/tim_bundle78_tenant_feed78/);assert.match(js,/واجباتي/);assert.match(js,/بومودورو/);
 assert.match(js,/أهداف أسبوعية/);assert.match(js,/تقدمي/);assert.match(js,/تظليل/);
 assert.match(js,/قاموس|حاسبات|قيم مخبرية/);assert.match(js,/مجموعات مذاكرة/);
 assert.match(js,/هوية رقمية/);assert.match(js,/سيرتي/);assert.match(js,/قاعة|مقعد/);
 assert.match(js,/تظلم|إنذار مبكر/);assert.match(js,/بحث صوتي/);
 assert.match(sql,/tim78_my_batch/);assert.match(sql,/batch_id73/);assert.match(sql,/tim_homework78/);
 assert.match(idx,/tim-global78\.js/);assert.match(org,/tim78-btn/);
});
test('78 adversarial fixes 75-77',()=>{
 const sql=read('tim_bundle78_global.sql');
 assert.match(sql,/office.*unique|unique.*office|tim_office_bookings75.*unique/i);
 assert.match(sql,/for update/i); // capacity race
 assert.match(sql,/javascript:/i);assert.match(sql,/on conflict.*do nothing/i);
 assert.match(sql,/answer.*~|safe.*answer/i);
 assert.match(sql,/rate_limited/);assert.match(sql,/length\(.*1000|left\(/);
 assert.match(sql,/forbidden/);assert.match(sql,/auth_required/);
 assert.doesNotMatch(sql,/select \* from public\.tim_anon_q75/);
});
test('78 honest SQL70 + lazy perf',()=>{
 const js=read('tim-global78.js'),idx=read('index.html');
 assert.match(js,/SQL #70/);assert.match(idx,/tim-global78\.js\?v=79" defer|defer[^>]*tim-global78/);
});
