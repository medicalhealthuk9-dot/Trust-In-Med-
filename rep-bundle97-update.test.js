const test=require('node:test');const assert=require('node:assert');const fs=require('fs');
const read=f=>fs.existsSync(f)?fs.readFileSync(f,'utf8'):'';
test('97 update button inside app, no reinstall',()=>{const s=read('tim-update97.js');assert.match(s,/tim97-update-btn/);assert.match(s,/تحديث التطبيق/);assert.match(s,/دون إعادة تثبيت/);});
test('97 force: version check no-store',()=>{const s=read('tim-update97.js');assert.match(s,/cache:'no-store'/);assert.match(s,/tim-build/);});
test('97 force: SW update + skip waiting + clear caches',()=>{const s=read('tim-update97.js');assert.match(s,/reg\.update\(\)/);assert.match(s,/SKIP_WAITING/);assert.match(s,/caches\.keys\(\)/);assert.match(s,/caches\.delete/);});
test('97 force: cache-bust reload + verify marker, no loop',()=>{const s=read('tim-update97.js');assert.match(s,/tim97-target/);assert.match(s,/location\.replace/);assert.match(s,/تم تحديث التطبيق/);});
test('97 preserves login/data: no storage wipe',()=>{const s=read('tim-update97.js');assert.doesNotMatch(s,/localStorage\.clear|sessionStorage\.clear|indexedDB\.deleteDatabase|unregister\(\)/);});
test('97 intercepts existing banners',()=>{const s=read('tim-update97.js');for(const id of['tim-update-banner','tim-update-banner-app','tim-app-update-btn'])assert.ok(s.includes(id),id);assert.match(s,/capture|true\)/);});
test('97 SW precache bypasses HTTP cache',()=>{assert.match(read('sw.js'),/cache: 'reload'/);assert.match(read('index.html'),/tim-update97\.js\?v=106/);});
