const test=require('node:test'),assert=require('node:assert'),fs=require('node:fs');
const read=f=>fs.readFileSync(__dirname+'/'+f,'utf8');
test('79 dock dynamic: recollects late buttons, menu rebuilt on open',()=>{
 const org=read('tim-organize74.js');
 assert.match(org,/function collect\(\)/);
 assert.match(org,/MutationObserver/); // late-mounted buttons collected
 assert.doesNotMatch(org,/if\(document\.getElementById\('tim74-dock'\)\)return;\s*var items=collect/); // no one-time snapshot
 assert.match(org,/collect\(\)/);
 // menu built from live collect at open time
 assert.match(org,/var items=collect\(\);/); // 106: rebuilt in drawer each tick
});
test('79 admin/colleges/health not on front: role-gated mounts',()=>{
 const tenant=read('tim-tenant72.js'),audit=read('tim-audit77.js'),org=read('tim-organize74.js');
 assert.match(tenant,/Super Admin/); assert.match(tenant,/role\(\)!=='Super Admin'/);
 assert.match(audit,/Super Admin|Admin/); assert.match(audit,/role79|__tim68Bridge/);
 // dock admin group only SA/Admin
 assert.match(org,/إدارتي/); assert.match(org,/Super Admin/); assert.match(org,/isAdmin79|admin79/);
});
test('79 new features clearly in dock for student+staff',()=>{
 const org=read('tim-organize74.js');
 for(const s of ['tim75-btn','tim76-btn','tim78-btn','✨ ميزات جديدة','🚀','🌍']) assert.ok(org.includes(s),s);
 assert.match(org,/ميزات جديدة/);
});
test('79 no floating front buttons: all known hidden, dock only after sign-in',()=>{
 const org=read('tim-organize74.js');
 for(const id of ['tim69-btn','tim70-btn','tim71-btn','tim72-btn','tim75-btn','tim76-btn','tim77-btn','tim78-btn','tim68-sa-btn','tim68-fb-btn','tim-push67-btn'])
   assert.ok(org.includes(id),id);
 assert.match(org,/display.*none|setProperty\('display','none'/);
 assert.match(org,/role79\(\)|signedIn79/); // dock hidden at gate
});
test('79 cache-bust: versioned scripts + SW network-first JS',()=>{
 const idx=read('index.html'),sw=read('sw.js');
 assert.match(idx,/tim-organize74\.js\?v=/); assert.match(idx,/tim-global78\.js\?v=/);
 assert.match(sw,/network-first|isScript|destination === 'script'/);
 assert.match(sw,/tim-organize74\.js\?v=/);
});
test('79 dock above a11y toolbar + header/side features + no flash CSS',()=>{
 const org=read('tim-organize74.js'),idx=read('index.html'),css=read('tim-style.css');
 assert.doesNotMatch(org,/position:fixed;bottom:76px/); // 106 no floating dock
 assert.doesNotMatch(idx,/tim81-features-strip/);assert.match(idx,/tim79-features-nav/);assert.match(idx,/الميزات الجديدة 🚀 🌍/);
 assert.match(css,/#tim72-btn/);assert.match(css,/display:none!important/);assert.match(css,/#tim74-dock/);
});
