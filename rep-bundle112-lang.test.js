const test=require('node:test'),assert=require('node:assert'),fs=require('node:fs');
const {translateText,pureArabicText}=require('./tim-lang111.js');
const f103=fs.readFileSync(__dirname+'/tim-fix103.js','utf8');
const f104=fs.readFileSync(__dirname+'/tim-fix104.js','utf8');
const idx=fs.readFileSync(__dirname+'/index.html','utf8');
const sw=fs.readFileSync(__dirname+'/sw.js','utf8');
test('remaining bare labels translate to English',()=>{
 assert.strictEqual(translateText('الجدول الرئيسي'),'Master Schedule');
 assert.strictEqual(translateText('تقدم المجموعات'),'Groups Progress');
 assert.strictEqual(translateText('📊 تقدم المجموعات'),'📊 Groups Progress');
 assert.strictEqual(translateText('الموارد والإدارة'),'Resources & Admin');
 assert.strictEqual(translateText('لوحة المتابعة'),'Dashboard');
 assert.strictEqual(translateText('المعامل'),'Labs');
 assert.strictEqual(translateText('الدكاترة'),'Doctors');
 assert.strictEqual(translateText('التصدير والنظام'),'Export & System');
 assert.strictEqual(translateText('ملخصات وملفات الدفعة'),'Batch Summaries & Files');
 assert.strictEqual(translateText('الطلاب والمجموعات'),'Students & Groups');
 assert.strictEqual(translateText('مركز التقارير الشاملة'),'Comprehensive Reports Center');});
test('hybrid headings translate fully, no Arabic left',()=>{
 for(const h of ['الجدول الرئيسي الموحّد – Master Schedule',
  'إدارة المعامل (Laboratories Management)',
  'إدارة الدكاترة والمواد (Doctors Management)',
  'لوحة متابعة تقدم المجموعات الـ19 (Group Progress)',
  'إدارة الطلاب والمجموعات (النظري A/B والعملي 01–19)',
  'مركز التقارير الشاملة (Reports Center)']){
  const en=translateText(h);assert.ok(en,h);assert.ok(!/[\u0600-\u06FF]/.test(en),h+' -> '+en);}});
test('Arabic mode restores pure Arabic, no English suffix',()=>{
 for(const [hy,pure] of [['الجدول الرئيسي (Master)','الجدول الرئيسي'],
  ['لوحة التحكم (Dashboard)','لوحة المتابعة'],
  ['إدارة المعامل (Labs)','إدارة المعامل'],
  ['إدارة الدكاترة (Doctors)','إدارة الدكاترة'],
  ['ملخصات وملفات الدفعة (Vault)','ملخصات وملفات الدفعة'],
  ['الطلاب والمجموعات A/B','الطلاب والمجموعات'],
  ['مركز التقارير الشاملة (Reports Center)','مركز التقارير الشاملة'],
  ['المستخدمون (Google)','المستخدمون']]){
  assert.strictEqual(pureArabicText(hy),pure);
  assert.ok(!/[A-Za-z]/.test(pureArabicText(hy)),hy);}
 assert.strictEqual(pureArabicText('محمد صادق محمد احمد منيف'),'محمد صادق محمد احمد منيف');});
test('arabizers stand down in EN mode (root cause)',()=>{
 assert.match(f103,/isEn112/);assert.match(f103,/if\(!isEn112\(\)\)Object\.keys\(MAP\)/);
 assert.match(f104,/tim111_lang.*=== 'en'/);});
test('wiring v112 index+sw',()=>{
 for(const f of ['tim-lang111','tim-fix103','tim-fix104']){
  assert.match(idx,new RegExp(f+'\\.js\\?v=112'));
  assert.match(sw,new RegExp(f+'\\.js\\?v=112'));}});
