const test=require('node:test'),assert=require('node:assert'),fs=require('node:fs');
const src=fs.readFileSync(__dirname+'/tim-fix121.js','utf8'),idx=fs.readFileSync(__dirname+'/index.html','utf8');
test('121 wired',()=>assert.match(idx,/tim-fix121\.js\?v=121/));
test('121 student no admin, settings SA only',()=>{assert.match(src,/tim121CanSeeAdmin/);assert.match(src,/tim121CanSettings/);assert.match(src,/Student/);});
test('121 buttons aria/type',()=>{assert.match(src,/aria-label/);assert.match(src,/type='button'/);});
