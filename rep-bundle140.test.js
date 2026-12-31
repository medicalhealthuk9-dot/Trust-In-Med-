const fs=require('fs'),assert=require('assert');global.window={};global.document={documentElement:{lang:'ar'},addEventListener(){},getElementById(){return null}};
eval(fs.readFileSync('tim-fix140.js','utf8'));
assert.equal(window.tim140Search([{title:'محاضرة الباثولوجي',kind:'محاضرة'}],'باثولوجي').length,1);
assert.equal(window.tim140Next([{when:Date.now()+1000,title:'a'}]).title,'a');
assert(fs.readFileSync('tim-fix140.js','utf8').includes('tim_list_my_announcements'));
console.log('bundle140 3/3');
