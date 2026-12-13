const test=require('node:test'),assert=require('node:assert'),fs=require('node:fs');
const read=f=>fs.readFileSync(__dirname+'/'+f,'utf8');
test('80 no horizontal overflow from RTL drawer or page',()=>{
 const css=read('tim-style.css'),idx=read('index.html');
 assert.match(css,/html,body\{[^}]*overflow-x:clip/);
 assert.match(css,/#app-shell\{[^}]*overflow-x:clip/);
 assert.match(css,/#sidebar\.translate-x-full\{visibility:hidden/);
 assert.match(idx,/viewport-fit=cover/);
});
test('80 header wraps and features button fully inside viewport',()=>{
 const css=read('tim-style.css'),idx=read('index.html');
 assert.match(idx,/id="tim80-header-row"/);
 assert.match(idx,/id="tim80-header-actions"/);
 assert.match(css,/#tim80-header-row\{[^}]*flex-wrap:wrap[^}]*min-width:0[^}]*max-width:100%/);
 assert.match(css,/#tim80-header-actions\{[^}]*flex-wrap:wrap[^}]*min-width:0[^}]*max-width:100%/);
 assert.match(css,/#tim79-features-header\{[^}]*max-width:100%[^}]*white-space:normal/);
});
test('80 dock/menu constrained to viewport width',()=>{
 const css=read('tim-style.css');
 assert.match(css,/#tim74-menu\{[^}]*max-width:calc\(100vw - 24px\)/);
 assert.match(css,/#tim74-dock\{[^}]*max-width:calc\(100vw - 24px\)/);
});
