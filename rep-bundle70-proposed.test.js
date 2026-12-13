const fs=require('fs'),assert=require('assert'),path=require('path');const R=__dirname;
const idx=fs.readFileSync(path.join(R,'index.html'),'utf8'),sw=fs.readFileSync(path.join(R,'sw.js'),'utf8');
let js='';try{js=fs.readFileSync(path.join(R,'tim-cards70.js'),'utf8');}catch(e){}
let sql='';try{sql=fs.readFileSync(path.join(R,'tim_bundle70_proposed.sql'),'utf8');}catch(e){}
let pass=0;function t(n,f){try{f();pass++;console.log('PASS',n);}catch(e){console.log('FAIL',n,e.message);process.exitCode=1;}}
t('wired+precache',()=>{assert(idx.includes('/tim-cards70.js'));assert(sw.includes('tim-cards70.js'));});
t('flashcards spaced review UI',()=>{assert(js.includes('بطاقاتي'));assert(js.includes('أعرفها'));assert(js.includes('لا أعرفها'));});
t('bookmarks UI',()=>{assert(js.includes('علاماتي'));});
t('board UI',()=>{assert(js.includes('لوحة الخدمات'));assert(js.includes('مفقودات'));});
t('own-proof + staff moderation SQL',()=>{assert(sql.includes('tim_fix12_student_proof'));assert(sql.includes('tim_bundle70_board_delete70'));assert(sql.includes('tim_fix23_actor23'));});
t('bogus checks + honest SQL63',()=>{assert(sql.includes('bogus'));assert(js.includes('SQL #63'));});
t('spaced interval pure logic',()=>{const m=js.match(/function tim70NextDays70[^}]*/);assert(m);const f=eval('('+m[0].replace('function tim70NextDays70','function')+'} )');assert.strictEqual(f(0,false),1);assert.strictEqual(f(0,true),3);assert.strictEqual(f(3,true),7);assert.strictEqual(f(7,true),14);});
console.log(pass+'/7');
