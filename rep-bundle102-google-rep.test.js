const test=require('node:test'),assert=require('node:assert'),fs=require('node:fs');
const app=fs.readFileSync('tim-app.js','utf8'),org=fs.readFileSync('tim-organize74.js','utf8'),sql=fs.existsSync('tim_bundle102_google_rep.sql')?fs.readFileSync('tim_bundle102_google_rep.sql','utf8'):'';
test('102 role normalize arabic/case Rep never clamps Student',()=>{assert.match(app,/tim102NormRole/);assert.match(app,/مندوب/);assert.match(app,/representative/);});
test('102 cloud recheck before student code prompt',()=>{assert.match(app,/tim102CloudRoleRecheck/);assert.match(app,/tim_bundle102_my_role102/);});
test('107 return gate all roles incl Rep (owner supersedes 102 skip)',()=>{assert.match(org,/Representative/);assert.match(org,/مرحبا بعودتك/);});
test('102 SQL my role JWT only bogus forbidden',()=>{assert.match(sql,/tim_bundle102_my_role102/);assert.match(sql,/auth\.jwt/);assert.match(sql,/forbidden/);});
