const test=require('node:test'),assert=require('node:assert'),fs=require('fs');
const idx=fs.readFileSync('index.html','utf8'),app=fs.readFileSync('tim-app.js','utf8'),sw=fs.readFileSync('sw.js','utf8'),upd=fs.readFileSync('tim-update97.js','utf8');
const B='146146146146';
test('145 single build source everywhere',()=>{assert.ok(idx.includes('name="tim-build" content="'+B+'"'));assert.ok(idx.includes('var cur="'+B+'"'));assert.ok(app.includes('TIM_BUILD_ID = "'+B+'"'));assert.ok(sw.includes("TIM_SW_BUILD = '"+B+"'"));});
test('145 old student sees new build (discovery accepts it)',()=>{const html='<meta name="tim-build" content="'+B+'" />';const m=html.match(/name="tim-build" content="([A-Za-z0-9_-]{6,32})"/);assert.equal(m[1],B);assert.notEqual(m[1],'b144gate001');assert.ok(upd.includes('[A-Za-z0-9_-]{6,32}'));assert.ok(!upd.includes('[0-9a-f]{12}'));});
test('145 silent once, cache clear, no banner loop',()=>{assert.ok(idx.includes('tim145-reloaded'));assert.ok(idx.includes('caches.delete'));assert.ok(idx.includes('tim-updated='));assert.ok(!idx.includes('setInterval(check'));});
test('145 sw includes all fix files, network-first no-store',()=>{for(const f of ['tim-fix131','tim-fix136','tim-fix138','tim-fix140','tim-fix142','tim-update97.js?v=146','tim-style.css?v=146'])assert.ok(sw.includes(f),f);assert.ok((sw.match(/no-store/g)||[]).length>=2);});
test('145 cold first page no update banner markup added',()=>{assert.ok(!idx.includes('id="tim145-banner"'));});
