const fs=require('fs'),assert=require('assert');
const html=fs.readFileSync('index.html','utf8'),css=fs.readFileSync('tim-style.css','utf8'),sw=fs.readFileSync('sw.js','utf8');
assert.ok(html.includes('maximum-scale=1.0, user-scalable=no'));
assert.ok(html.includes('b140smart001')&&sw.includes('b140smart001'));
assert.ok(html.includes('tim135-force-update')&&html.includes('cache:"no-store"'));
assert.ok(html.includes('tim-style.css?v=136'));
assert.ok(css.includes('input,select,textarea,[contenteditable="true"]{font-size:16px!important}'));
assert.ok(css.includes('table{display:block;overflow-x:auto'));
console.log('bundle135 6/6');
