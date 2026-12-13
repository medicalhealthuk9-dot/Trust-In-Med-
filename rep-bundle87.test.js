const test=require('node:test'),assert=require('node:assert'),fs=require('node:fs');
const js=fs.existsSync('tim-preview87.js')?fs.readFileSync('tim-preview87.js','utf8'):'';
const html=fs.readFileSync('index.html','utf8');
test('87 preview entry SA/Rep only, hidden others',()=>{assert.match(js,/tim87-preview-btn/);assert.match(js,/Super Admin/);assert.match(js,/Representative/);assert.match(js,/display.*none|hidden/);assert.doesNotMatch(js,/role\(\)==='Admin'/);});
test('87 synthetic TEST only, no real data/RPC/auth bypass',()=>{assert.match(js,/طالب تجريبي/);assert.match(js,/TEST-000/);assert.match(js,/بيانات تجريبية/);assert.doesNotMatch(js,/\.rpc\(|fetch\(|27120034|actorCode|localStorage/);});
test('87 results print flashcards office UI',()=>{assert.match(js,/91/);assert.match(js,/88/);assert.match(js,/طباعة نتيجتي/);assert.match(js,/بطاقة/);assert.match(js,/ساعة مكتبية/);assert.match(html,/tim-preview87\.js\?v=87/);});
