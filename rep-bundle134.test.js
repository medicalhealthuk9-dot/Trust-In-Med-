// Bundle134 auto-zoom root fix: no lazy maximum-scale/user-scalable ban.
const fs=require('fs');let pass=0,fail=0;const ok=(n,c)=>{c?pass++:fail++;console.log((c?'PASS ':'FAIL ')+n)};
const css=fs.readFileSync('tim-style.css','utf8'),html=fs.readFileSync('index.html','utf8');
ok('viewport correct, manual zoom allowed',/width=device-width, initial-scale=1\.0, viewport-fit=cover/.test(html)&&!/maximum-scale|user-scalable=no/.test(html));
ok('16px fields on any coarse pointer width',/@media \(pointer:coarse\)\{\s*input,select,textarea,\[contenteditable="true"\]\{font-size:16px!important\}/.test(css));
ok('double-tap zoom off on controls',/button,a,input,select,textarea,label,\[role="button"\]\{touch-action:manipulation\}/.test(css));
ok('no scale motion',!/(transform:[^;]*scale\()/.test(css));
ok('no horizontal overflow rescale',/html,body\{overflow-x:clip;max-width:100%\}/.test(css));
ok('text-size-adjust 100',/text-size-adjust:100%/.test(css));
ok('style cache-busted v134',html.includes('/tim-style.css?v=134'));
console.log(pass+'/'+(pass+fail));process.exit(fail?1:0);
