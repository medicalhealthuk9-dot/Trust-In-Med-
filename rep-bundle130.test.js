const fs=require('fs');const assert=require('assert');
const app=fs.readFileSync('tim-app.js','utf8');
assert(app.includes('__tim130LastHtml'),'identical render skip');
assert(app.includes('_tim130ViewChanged'),'animation navigation only');
assert(!/container\.classList\.add\(ui\.navDirection/.test(app.split('_tim130ViewChanged')[0].slice(-200)),'no unconditional anim');
for(const f of ['tim-affairs89.js','tim-preview87.js','tim-audit77.js','tim-fix106.js','tim-organize74.js','tim-walk84.js']){
  const s=fs.readFileSync(f,'utf8');
  assert(!s.includes('setInterval'),f+' no interval repaint');
}
const css=fs.readFileSync('tim-style.css','utf8');
assert(css.includes('scrollbar-gutter:stable')&&css.includes('#view-container{min-height'),'stable layout');
console.log('bundle130 ok');
