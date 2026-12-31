const fs=require('fs'),assert=require('assert');const h=fs.readFileSync('index.html','utf8');
assert.equal((h.match(/name="viewport"/g)||[]).length,1);
assert(h.includes('tim141-nozoom')&&h.includes('gesturestart')&&h.includes('controllerchange'));
assert(fs.readFileSync('tim-style.css','utf8').includes('touch-action:pan-y'));
console.log('bundle141 3/3');
