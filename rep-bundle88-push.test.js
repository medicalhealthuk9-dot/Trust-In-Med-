const test=require('node:test');const assert=require('node:assert');const fs=require('fs');
const push=fs.readFileSync(__dirname+'/tim-push67.js','utf8');
const walk=fs.readFileSync(__dirname+'/tim-walk84.js','utf8');
const prev=fs.readFileSync(__dirname+'/tim-preview87.js','utf8');
test('no native alert in push/preview',()=>{assert.ok(!/\balert\s*\(/.test(push));assert.ok(!/\balert\s*\(/.test(prev));});
test('push in-app toast + install guidance',()=>{assert.match(push,/tim88-toast/);assert.match(push,/Chrome/);assert.match(push,/تثبيت التطبيق|PWA/);assert.match(push,/مركز الإشعارات/);});
test('notif center explains unsupported/install',()=>{assert.match(walk,/Chrome/);assert.match(walk,/غير مدعومة|تثبيت/);});
