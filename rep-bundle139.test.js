const fs=require('fs'),assert=require('assert');const s=fs.readFileSync('tim-fix139.js','utf8');
assert(s.includes('tim139-search')&&s.includes('position:sticky')&&s.includes("role()==='Super Admin'"));
assert(fs.readFileSync('index.html','utf8').includes('tim-fix139.js'));console.log('bundle139 2/2');
