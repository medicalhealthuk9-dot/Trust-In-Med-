const test=require('node:test');const assert=require('node:assert');const fs=require('fs');
const read=f=>fs.existsSync(f)?fs.readFileSync(f,'utf8'):'';
const js=read('tim-organize74.js'),html=read('index.html');
test('106 features collected grouped inside drawer',()=>{assert.match(js,/tim74-dock/);for(const id of ['tim69-btn','tim70-btn','tim71-btn','tim-push67-btn','tim72-btn','tim68-sa-btn','tim68-fb-btn'])assert.ok(js.includes(id),id);assert.match(js,/دراستي/);assert.match(js,/خدماتي/);assert.match(js,/إدارتي/);});
test('student sections organized headings',()=>{assert.match(js,/أقسام الطالب/);assert.match(js,/محاضراتي وجدولي/);assert.match(js,/حضوري ونتائجي/);});
test('return after exit requires code all roles (107)',()=>{assert.match(js,/tim74_alive/);assert.match(js,/sessionStorage/);assert.match(js,/أدخل رمزك الشخصي/);assert.match(js,/tim_bundle107_return_proof107/);assert.match(js,/مرحبا بعودتك/);assert.match(js,/Student/);});
test('eye toggle on gate code',()=>{assert.match(js,/👁️/);assert.match(js,/type.*password|password.*text/);});
test('loaded in index',()=>{assert.match(html,/tim-organize74\.js/);});
test('no fake gate success',()=>{assert.match(js,/رمز غير صحيح/);assert.doesNotMatch(js,/localStorage\.setItem\([^)]*code/i);});
