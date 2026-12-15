const fs=require('fs'),assert=require('assert');
const s=fs.readFileSync('tim-fix122.js','utf8'),h=fs.readFileSync('index.html','utf8');
assert(s.includes('tim122GpaValid'));assert(s.includes('window.prof'));
assert(s.includes('الميزات الجديدة'));assert(h.includes('tim-fix122.js?v=122'));
console.log('bundle122 ok');