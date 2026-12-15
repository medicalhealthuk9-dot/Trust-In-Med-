const test=require('node:test'),assert=require('node:assert'),fs=require('fs');
const app=fs.readFileSync('tim-app.js','utf8'),idx=fs.readFileSync('index.html','utf8'),sw=fs.readFileSync('sw.js','utf8'),up=fs.readFileSync('tim-update97.js','utf8');
test('116 build ids agree app/meta/sw',()=>{const b=app.match(/TIM_BUILD_ID = "([0-9a-f]{12})"/)[1];assert.ok(idx.includes('name="tim-build" content="'+b+'"'));assert.ok(sw.includes(b));});
test('116 meta is current identity, no stale-literal loop',()=>{assert.match(app,/timCurrentBuild116/);assert.match(app,/remoteId !== timCurrentBuild116\(\)/);assert.match(app,/remoteId === timCurrentBuild116\(\)/);});
test('116 footer from meta',()=>{assert.match(app,/const id = timCurrentBuild116\(\);/);});
test('116 banner clears on verified live match',()=>{assert.match(up,/clearBanners116/);assert.match(up,/remote===currentBuild\(\)\)clearBanners116/);assert.match(up,/tim-update97\.js|check116/);assert.ok(idx.includes('tim-update97.js?v=116'));});
