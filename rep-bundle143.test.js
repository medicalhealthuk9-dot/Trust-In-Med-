const fs=require('fs');let p=0,f=0;const t=(n,c)=>{c?p++:(f++,console.log('FAIL',n))};
const css=fs.readFileSync('tim-style.css','utf8'),idx=fs.readFileSync('index.html','utf8');
t('build143',idx.includes('145145145145'));
t('all animation off',css.includes('animation:none!important'));
t('all transition off',css.includes('transition:none!important'));
t('page enter still',css.includes('.tim-page-enter-forward,.tim-page-enter-back{animation:none'));
t('drawer still',css.includes('#sidebar,.drawer-panel{transition:none'));
t('pulse ping off',css.includes('.animate-pulse,.animate-ping'));
t('scroll auto',css.includes('scroll-behavior:auto!important'));
t('reduced motion',css.includes('prefers-reduced-motion:reduce'));
t('reload deferred typing',idx.includes('__tim143touch'));
for(const file of ['tim-app.js','tim-fix122.js','tim-fix124.js','tim-fix125.js','tim-fix129.js','tim-fix132.js','tim-fix136.js'])
 t('no smooth '+file,!/behavior\s*:\s*['"]smooth['"]/.test(fs.readFileSync(file,'utf8')));
console.log(`143: ${p}/${p+f}`);process.exit(f?1:0);
