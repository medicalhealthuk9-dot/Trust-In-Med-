const test=require('node:test');const assert=require('node:assert');const fs=require('node:fs');
const read=f=>fs.readFileSync(__dirname+'/'+f,'utf8');
const idx=read('index.html'),org=read('tim-organize74.js'),upd=read('tim-update97.js'),
 a11y=read('tim-a11y66.js'),w99=read('tim-walk99.js'),w84=read('tim-walk84.js'),
 f104=read('tim-fix104.js'),f106=read('tim-fix106.js'),css=read('tim-style.css'),sw=read('sw.js');
test('106 no floating features dock; features inside ☰ drawer',()=>{
 assert.doesNotMatch(org,/position:fixed;bottom:76px/);
 assert.match(org,/tim106-features/);assert.match(org,/#sidebar nav/);
 assert.match(org,/old\.remove\(\)/);
 for(const id of ['tim69-btn','tim70-btn','tim71-btn','tim-push67-btn','tim72-btn','tim68-sa-btn','tim68-fb-btn','tim75-btn','tim76-btn','tim78-btn','tim77-btn'])assert.ok(org.includes(id),id);
 assert.match(org,/دراستي/);assert.match(org,/خدماتي/);assert.match(org,/إدارتي/);
 assert.match(idx,/tim81-features-strip/); //107 strip restored static
 assert.match(css,/#tim74-dock,#tim74-menu,[^{]*\{display:none!important\}/);assert.doesNotMatch(css,/#tim81-features-strip[^}]*display:none/);
});
test('106 ☰ menu button beside logo always visible',()=>{
 assert.match(idx,/id="mobile-menu-btn"[^>]*aria-label="القائمة والميزات"/);
 assert.doesNotMatch(idx,/id="mobile-menu-btn"[^>]*lg:hidden/);
});
test('106 update = small header icon beside متصل pill',()=>{
 assert.match(upd,/tim80-header-actions/);assert.match(upd,/tim-net-pill/);
 assert.match(upd,/width:36px;height:36px/);
 assert.doesNotMatch(upd,/position:fixed;bottom:140px/);
 assert.match(upd,/تحديث التطبيق/);assert.match(upd,/دون إعادة تثبيت/);
});
test('106 channel small link beside متصل pill',()=>{
 const pill=idx.indexOf('id="tim-net-pill"'),chan=idx.indexOf('id="tim106-channel"');
 assert.ok(pill>0&&chan>pill&&chan-pill<600,'channel beside pill');
 assert.match(idx,/tim106-channel[^>]*t\.me\/Trustin_Med|t\.me\/Trustin_Med[^>]*tim106-channel/);
 assert.doesNotMatch(idx,/hidden md:inline-flex[^>]*قناة TRUST IN MED/);
});
test('106 toolbar + cleanup inside drawer, no body bottom padding',()=>{
 assert.doesNotMatch(a11y,/position:fixed;bottom:10px/);
 assert.match(a11y,/#sidebar nav/);
 assert.doesNotMatch(w99,/position:fixed;bottom:calc\(env\(safe-area-inset-bottom/);
 assert.match(w99,/#sidebar nav/);
 assert.doesNotMatch(w99,/padding-bottom:190px/);
 assert.doesNotMatch(w84,/padding-bottom:190px/);
 assert.doesNotMatch(f104,/#tim74-dock\{inset-inline-end/);
});
test('106 guard sweeps cached floating copies + shipped',()=>{
 assert.match(f106,/tim74-dock/);assert.match(f106,/tim66-bar/);assert.match(f106,/tim99-clean/);
 assert.match(idx,/tim-fix106\.js\?v=107/);assert.match(sw,/tim-fix106\.js\?v=107/);
});
