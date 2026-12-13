const test=require('node:test'),assert=require('node:assert'),fs=require('fs');
const walk=fs.readFileSync(__dirname+'/tim-walk84.js','utf8');
const idx=fs.readFileSync(__dirname+'/index.html','utf8');
test('85 schedule quick intercept direct scroll',()=>{
 assert.match(walk,/data-tim-b2-go="master-schedule"/);
 assert.match(walk,/tim85ScrollSchedule/);
 assert.match(walk,/scrollIntoView\(\{behavior:'smooth',block:'start'\}\)/);
 assert.match(walk,/stopImmediatePropagation/);
});
test('85 accounts hidden by data/text MutationObserver non-SA',()=>{
 assert.match(walk,/الحسابات والصلاحيات/);
 assert.match(walk,/data-view="accounts"|data-module="accounts"/);
 assert.match(walk,/MutationObserver/);
 assert.match(walk,/Super Admin/);
});
test('85 dock auto-hide scroll smaller translucent',()=>{
 assert.match(walk,/tim85-dock-hidden/);
 assert.match(walk,/addEventListener\('scroll'/);
 assert.match(walk,/opacity:\.72|opacity:0\.72/);
});
test('85 notifications close dock and list announcements',()=>{
 assert.match(walk,/tim74-menu.*remove|closeDock85/);
 assert.match(walk,/tim_rep_list_announcements/);
 assert.match(walk,/tim85-ann-list/);
});
test('85 walk cache bust',()=>{assert.match(idx,/tim-walk84\.js\?v=(85|91|92)/);});
