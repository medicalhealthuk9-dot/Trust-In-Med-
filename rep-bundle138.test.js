const fs=require('fs'),assert=require('assert');global.window={};global.document={documentElement:{lang:'en'}};
eval(fs.readFileSync('tim-fix138.js','utf8'));
assert.equal(window.tim138Translate('الجامعات والكليات والدفعات'),'Universities, colleges and batches');
assert.equal(window.tim138Translate('منظّم الكشوف'),'Roster organizer');
assert(fs.readFileSync('index.html','utf8').includes('tim-fix138.js'));
console.log('bundle138 3/3');
