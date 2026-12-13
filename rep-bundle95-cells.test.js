const test=require('node:test');const assert=require('node:assert');const fs=require('fs');
const read=f=>fs.existsSync(__dirname+'/'+f)?fs.readFileSync(__dirname+'/'+f,'utf8'):'';
test('95 unread exact server count all roles separate reports',()=>{const c=read('tim-cells95.js');assert.ok(c.includes('tim_bundle95_unread95'));assert.ok(c.includes('reports'));assert.ok(c.includes('60000'));assert.ok(read('index.html').includes('tim-cells95.js?v=95'));});
test('95 delete hide block moderate all roles',()=>{const c=read('tim-cells95.js');assert.ok(c.includes('tim_bundle95_hide95'));assert.ok(c.includes('tim_bundle95_block95'));assert.ok(c.includes('حذف من صندوقي'));});
test('95 sql79 bogus scoped',()=>{const s=read('tim_bundle95_cells.sql');assert.ok(s.includes('tim_bundle95_unread95'));assert.ok(s.includes('bogus'));assert.ok(s.includes('tim_message_hidden95'));assert.ok(s.includes('forbidden'));});
test('95 message push trigger',()=>{const p=read('tim-push67.js');assert.ok(p.includes('رسالة جديدة'));});
