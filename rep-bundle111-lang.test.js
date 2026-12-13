const test=require('node:test'),assert=require('node:assert'),fs=require('node:fs');
const {DICT,translateText}=require('./tim-lang111.js');
const js=fs.readFileSync(__dirname+'/tim-lang111.js','utf8');
const idx=fs.readFileSync(__dirname+'/index.html','utf8');
const sw=fs.readFileSync(__dirname+'/sw.js','utf8');
test('sidebar span labels translate (root cause: spans were missed)',()=>{
 assert.strictEqual(translateText('التعاميم'),'Announcements');
 assert.strictEqual(translateText('التنظيم والجداول'),'Organization & Schedules');
 assert.strictEqual(translateText('الموارد والإدارة'),'Resources & Admin');
 assert.strictEqual(translateText('التصدير والنظام'),'Export & System');
 assert.strictEqual(translateText('  كشوف الحضور والغياب  '),'  Attendance Sheets  ');});
test('header/strip/login chrome translates',()=>{
 assert.strictEqual(translateText('🟢 متصل'),'🟢 Online');
 assert.strictEqual(translateText('قناتي'),'My Channel');
 assert.strictEqual(translateText('✨ الميزات الجديدة 🚀 🌍'),'✨ New Features 🚀 🌍');
 assert.strictEqual(translateText('مرحبا بعودتك'),'Welcome Back');
 assert.strictEqual(translateText('دخول ←'),'Sign In');});
test('badge counts and emoji prefixes',()=>{
 assert.strictEqual(translateText('التعاميم 3'),'Announcements 3');
 assert.strictEqual(translateText('📢 التعاميم'),'📢 Announcements');});
test('data never translated: names/subjects/titles untouched',()=>{
 assert.strictEqual(translateText('محمد صادق محمد احمد منيف'),null);
 assert.strictEqual(translateText('الكيمياء الحيوية'),null);
 assert.strictEqual(translateText('محاضرة الخلية الأولى'),null);
 assert.strictEqual(translateText('غدا معانا اختبار مهم حول الخلايا'),null);});
test('dictionary is expanded key chrome (>120 phrases)',()=>{
 assert.ok(Object.keys(DICT).length>120,Object.keys(DICT).length);});
test('toggle takeover, dir/lang, persist, exact restore wiring',()=>{
 assert.match(js,/closest\('#tim66-lang'\)/);
 assert.match(js,/stopImmediatePropagation/);
 assert.match(js,/documentElement\.dir = lang === 'en' \? 'ltr' : 'rtl'/);
 assert.match(js,/documentElement\.lang = lang/);
 assert.match(js,/tim111_lang/);assert.match(js,/tim66_prefs_v1/);
 assert.match(js,/origNode/);assert.match(js,/SHOW_TEXT/);
 assert.match(js,/placeholder.*title.*aria-label/s);});
test('wiring index+sw',()=>{
 assert.match(idx,/tim-lang111\.js\?v=112/);
 assert.match(sw,/tim-lang111\.js\?v=112/);});
