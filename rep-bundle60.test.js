const fs=require('fs');const assert=require('assert');
const app=fs.readFileSync(__dirname+'/tim-app.js','utf8');
const idx=fs.readFileSync(__dirname+'/index.html','utf8');
// External split: the stylesheet moved out of index.html into
// tim-style.css (linked from index.html) — read the CSS from there.
const css=fs.readFileSync(__dirname+'/tim-style.css','utf8');
let n=0;function t(name,fn){try{fn();n++;console.log('ok',name)}catch(e){console.log('FAIL',name,e.message);process.exitCode=1}}
t('names not truncated',()=>{assert(!/truncate[^>]*>\$\{esc\(st\.name\)\}/.test(app));assert(!/truncate[^>]*>\$\{esc\(r\.name\)\}/.test(app));assert(app.includes('tim-name-full'));assert(css.includes('.tim-name-full'));assert(idx.includes('tim-style.css'))});
t('closed rows fn+panel',()=>{assert(app.includes('timBundle60ClosedRows60'));assert(app.includes('صفوف مغلقة'));assert(app.includes('timBundle60ClosedPanel60'))});
t('sql53 template gates',()=>{const s=fs.readFileSync(__dirname+'/tim_fix60_template_enforcement.sql','utf8');['canUploadFiles','canDelete','canAdd','tim_fix23_template_allows23'].forEach(k=>assert(s.includes(k),k));assert(s.includes('tim_lecture_files'));assert(s.includes('tim_delete_quiz'));assert(!s.includes('"canExportReports":true')||s.includes('Student'))});
t('lecture multi-target match',()=>{assert(app.includes('timBundle60TargetMatches60'))});
console.log(n+'/4');
