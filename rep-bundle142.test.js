const fs=require('fs'),assert=require('assert');global.window={};global.document={documentElement:{lang:'ar'},addEventListener(){},getElementById(){return null}};
eval(fs.readFileSync('tim-fix142.js','utf8'));
assert.equal(window.tim142Struggling([{percent:50},{percent:90}]).length,1);
assert(fs.readFileSync('tim-fix142.js','utf8').includes('tim_b5_ann_receipts'));
console.log('bundle142 2/2');
