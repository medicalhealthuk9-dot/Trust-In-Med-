const test=require('node:test'),assert=require('node:assert'),fs=require('fs');
const walk=fs.readFileSync(__dirname+'/tim-walk84.js','utf8');
const push=fs.readFileSync(__dirname+'/tim-push67.js','utf8');
const idx=fs.readFileSync(__dirname+'/index.html','utf8');
test('91 single modal: notif closes help modal + other dialogs + toast first',()=>{
  assert.match(walk,/closeOtherModals91/);
  assert.match(walk,/modal-backdrop/);
  assert.match(walk,/tim88-toast/);
  assert.match(walk,/tim87-preview|tim89-box/);
  // closeOtherModals91 must run inside notifPanel before appendChild
  const np=walk.slice(walk.indexOf('function notifPanel'));
  assert.ok(np.indexOf('closeOtherModals91()')>-1 && np.indexOf('closeOtherModals91()')<np.indexOf('appendChild(box)'));
});
test('91 push result inline in panel, not floating toast over modal',()=>{
  assert.match(walk,/tim91-push-status/);
  assert.match(walk,/tim91-copy-link/);
  assert.match(walk,/نسخ رابط التطبيق/);
  assert.match(push,/tim91-push-status/); // enable() writes inline when panel open
});
test('91 toast repositioned top, never bottom-over-modal',()=>{
  assert.match(push,/top:calc\(env\(safe-area-inset-top/);
  assert.ok(!/bottom:150px/.test(push));
});
test('91 direct Chrome install guidance + copy link with clipboard fallback',()=>{
  assert.match(walk,/افتح في Chrome/);
  assert.match(walk,/navigator\.clipboard|execCommand/);
  assert.match(walk,/trust-in-med\.vercel\.app|location\.origin/);
  assert.match(idx,/tim-walk84\.js\?v=107/);
  assert.match(idx,/tim-push67\.js\?v=128/);
});
