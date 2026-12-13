// Bundle 66 accessibility/expansion. Failing-first.
const fs=require('fs');const assert=require('assert');
const rd=f=>fs.existsSync(__dirname+'/'+f)?fs.readFileSync(__dirname+'/'+f,'utf8'):'';
const mod=rd('tim-a11y66.js'),idx=rd('index.html'),css=rd('tim-style.css'),sql=rd('tim_bundle66_a11y.sql');
let n=0;function t(name,fn){try{fn();n++;console.log('ok',name);}catch(e){console.log('FAIL',name,e.message);process.exitCode=1;}}
function pure(name){const pre=(mod.match(/var DICT = \{[\s\S]*?\n  \};/)||[''])[0]+(mod.match(/var ICONS = \{[\s\S]*?\};/)||[''])[0];const i=mod.indexOf('function '+name+'(');assert(i>=0,name+' missing');let d=0,j=mod.indexOf('{',i);for(let k=j;k<mod.length;k++){if(mod[k]==='{')d++;if(mod[k]==='}'&&--d===0)return eval(pre+';('+mod.slice(i,k+1).replace(new RegExp('^function '+name),'function')+')');}throw new Error('unbalanced');}

t('tour steps per role, distinct and scoped',()=>{
  const f=pure('tim66TourSteps');
  for(const r of ['Student','Doctor','Representative','Admin','Super Admin']){
    const s=f(r);assert(s.length>=4,r);s.forEach(x=>{assert(x.title&&x.body);});
  }
  assert(f('Doctor').some(x=>/محاضرة|حضور/.test(x.title+x.body)));
  assert(f('Student').some(x=>/نتيج|حضور/.test(x.title+x.body)));
  assert.deepStrictEqual(f('bogus'),f('Student')); // safe default, no privilege hint
});
t('english key-UI dictionary: exact chrome only, unknown untouched',()=>{
  const f=pure('tim66TranslateKey');
  assert.strictEqual(f('الجدول الرئيسي (Master)'),'Master Schedule');
  assert.strictEqual(f('كشوفات الحضور'),'Attendance Sheets');
  assert.strictEqual(f('اسم طالب حقيقي'),null); // never translate data
});
t('icon-only label derivation',()=>{
  const f=pure('tim66IconLabel');
  assert.strictEqual(f('✕'),'إغلاق');assert.strictEqual(f('🔄'),'تحديث');
  assert.strictEqual(f('حفظ'),null);
});
t('contrast ratio math WCAG',()=>{
  const f=pure('tim66Contrast');
  assert(Math.abs(f('#000000','#ffffff')-21)<0.1);
  assert(f('#ffffff','#ffffff')<1.01);
});
t('wiring: module loaded, skip link, live region, 44px, contrast class',()=>{
  assert(idx.includes('tim-a11y66.js'));
  ['tim66-skip','aria-live','tim66-contrast','tim66-tour','tim66-lang','MutationObserver'].forEach(x=>assert(mod.includes(x),x));
  assert(/min-height:\s*44px/.test(css));
  assert(css.includes('body.tim66-contrast'));
});
t('SQL59: prefs cloud sync own-only + bogus refusals',()=>{
  assert(sql.includes('tim_bundle66_a11y_prefs66'));
  assert(/bogus/.test(sql));assert(!/tim_bundle65/.test(sql));
});
console.log(n+' passed');
