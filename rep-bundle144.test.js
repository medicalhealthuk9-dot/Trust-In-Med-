const test=require('node:test');const assert=require('node:assert');const fs=require('fs');
const idx=fs.readFileSync(__dirname+'/index.html','utf8');
const css=fs.readFileSync(__dirname+'/tim-style.css','utf8');
const app=fs.readFileSync(__dirname+'/tim-app.js','utf8');
test('144 build stamped consistently',()=>{assert.match(idx,/content="145145145145"/);assert.match(idx,/var cur="145145145145"/);assert.match(app,/TIM_BUILD_ID = "145145145145"/);assert.match(idx,/tim-style\.css\?v=145/);});
test('144 no features strip or update banner before code (gate open)',()=>{assert.match(css,/html:has\(#prod-access-gate:not\(\.hidden\)\) #tim107-strip/);assert.match(css,/#tim-update-banner,\s*\nhtml:has\(#prod-access-gate:not\(\.hidden\)\) #tim-update-banner-app\{display:none!important\}/);});
test('144 strip fixed height one row, toggles cannot shift page',()=>{assert.match(css,/#tim107-strip\{height:56px;min-height:56px;max-height:56px;flex-wrap:nowrap!important/);assert.match(css,/#tim107-strip>\*\{margin:0!important/);});
test('144 silent update: one check, no 30s polling reload loop',()=>{assert.doesNotMatch(idx,/setInterval\(check,30000\)/);assert.doesNotMatch(idx,/setTimeout\(check,1500\)/);});
test('144 logos and gate intact',()=>{assert.match(idx,/tim81-features-strip/);assert.match(idx,/prod-access-gate/);assert.match(idx,/شعار قناة TRUST IN MED/);});
