/* Bundle123 remaining device list */
(function(){'use strict';
function toast(m){try{if(window.showToast)showToast(m);else if(window.timToast)timToast(m);}catch(e){}}
window.tim123Title=function(t){t=String(t||'').trim();return t||'تعميم بدون عنوان';};
window.tim123IsEmptyText=function(t){return /^(لا توجد|لا يوجد|فارغ|لا بيانات|لا محاضرات|لا تعاميم|لا ملفات|لا نتائج)/.test(String(t||'').trim());};
window.tim123CountLabel=function(n,src){return n+' ('+(src||'من السحابة')+')';};
window.tim123En={'شؤون الطلاب':'Student Affairs','الجدول الرئيسي':'Master Schedule','كشوف الحضور':'Attendance Sheets','المستخدمون':'Users','التعاميم':'Circulars','المكتبة الأكاديمية':'Academic Library','لوحة المتابعة':'Dashboard','إدارة الدكاترة':'Doctors','إدارة المعامل':'Labs','مركز التقارير الشاملة':'Reports Center','تبديل الصلاحية':'Switch Role','تسجيل الخروج':'Sign Out','حفظ':'Save','نشر':'Publish','حذف':'Delete','تعديل':'Edit','بحث':'Search'};
function isSA(){return /المشرف الأعلى|Super Admin/.test(document.body?document.body.textContent.slice(0,3000):'');}
function isStaff125(){try{return !!(window.tim125IsStaff&&window.tim125IsStaff(window.__tim125Role))||document.documentElement.dataset.timStaff==='1';}catch(e){return false;}}
function fix(){
 // announcements titles
 document.querySelectorAll('h1,h2,h3,h4,strong,b').forEach(function(e){
  if(e.children.length)return;var t=(e.textContent||'').trim();
  if(t==='تعليم بدون عنوان'||t==='(بدون عنوان)')e.textContent='تعميم بدون عنوان';
 });
 // empty sections hide (heading + only empty msg, no controls)
 document.querySelectorAll('section,[class*="card"]').forEach(function(c){
  if(isStaff125()){if(c.__123e){c.style.removeProperty('display');c.__123e=0;}return;} /*125 staff see all*/
  if(c.__123e||c.querySelector('button,input,select,textarea,a'))return;
  var t=(c.textContent||'').trim();
  if(t.length<90&&window.tim123IsEmptyText(t.replace(/^[^:：]{0,40}[:：]/,''))){c.style.display='none';c.__123e=1;}
 });
 // badges sync: same badge class/id prefix -> max value
 var groups={};
 document.querySelectorAll('[class*="badge"],[id*="badge"]').forEach(function(b){
  var k=(b.id||b.className||'').replace(/\d+/g,'');var v=parseInt(b.textContent,10);
  if(!isNaN(v)){groups[k]=Math.max(groups[k]||0,v);}
 });
 document.querySelectorAll('[class*="badge"],[id*="badge"]').forEach(function(b){
  var k=(b.id||b.className||'').replace(/\d+/g,'');
  if(groups[k]!=null&&parseInt(b.textContent,10)!==groups[k])b.textContent=groups[k];
  b.style.display=(groups[k]===0&&!isStaff125())?'none':''; /*125 staff badges stay*/
 });
 // SA stats allow
 if(isSA())document.querySelectorAll('[data-sa-stats],.sa-stats').forEach(function(e){e.style.display='';e.removeAttribute('hidden');});
 // role switch confirm + back
 document.querySelectorAll('button,a').forEach(function(b){
  var t=(b.textContent||'').trim();
  if(/تبديل الصلاحية|تغيير الصلاحية/.test(t)&&!b.__123r){b.__123r=1;
   b.addEventListener('click',function(ev){if(!window.__123ok&&!confirm('تبديل الصلاحية؟ يمكنك الرجوع بزر الرجوع.')){ev.preventDefault();ev.stopImmediatePropagation();}},{capture:true});}
  // test cleanup label
  if(/TEST|cleanup|تنظيف.*اختبار/i.test(t)&&/حذف|تنظيف|🧹/.test(t))b.textContent='🧹 حذف بيانات الاختبار (TEST) فقط';
  // stale click guard: disabled-looking
  if(b.disabled&&!b.__123d){b.__123d=1;b.title='غير متاح الآن';}
 });
 // empty submit feedback
 document.querySelectorAll('form').forEach(function(f){
  if(f.__123f)return;f.__123f=1;
  f.addEventListener('submit',function(ev){
   var req=f.querySelector('[required]');var empty=[].slice.call(f.querySelectorAll('input,textarea,select')).filter(function(i){return i.required&&!String(i.value||'').trim();});
   if(empty.length){ev.preventDefault();toast('املأ الحقول المطلوبة أولًا');empty[0].focus();empty[0].style.borderColor='#dc2626';}
  });
 });
 // floating overlap: keep fixed buttons above content, offset stack
 var fi=0;document.querySelectorAll('button,a,div').forEach(function(e){
  var s=getComputedStyle(e);if(s.position==='fixed'&&e.offsetWidth>0&&e.offsetWidth<90&&e.offsetHeight<90){
   e.style.zIndex='1400';e.style.bottom=(16+fi*56)+'px';fi++;}
 });
 // counts labels
 document.querySelectorAll('[data-count],.count').forEach(function(e){
  if(e.__123c)return;e.__123c=1;e.title='العدد من السحابة — نطاقك';
 });
 // print preview all days
 document.querySelectorAll('select').forEach(function(s){
  if(s.__123p)return;var opts=[].slice.call(s.options).map(function(o){return o.textContent;});
  if(opts.some(function(o){return /كل الأيام/.test(o);})&&/يوم|طباعة|معاينة/.test((s.id||'')+(s.name||'')+opts.join(' '))){
   s.__123p=1;[].slice.call(s.options).forEach(function(o){if(/كل الأيام/.test(o.textContent))s.value=o.value;});
   s.dispatchEvent(new Event('change',{bubbles:true}));}
 });
 // smart schedules data note
 document.querySelectorAll('section,div').forEach(function(e){
  if(e.__123s||e.children.length>3)return;var t=(e.textContent||'').trim();
  if(/الجداول الذكية|جداول ذكية/.test(t)&&window.tim123IsEmptyText(t.slice(-60))){
   e.__123s=1;var p=document.createElement('p');p.textContent='لا جداول ذكية منشورة بعد — انشر الجدول الرئيسي وستظهر هنا.';e.appendChild(p);}
 });
 // duplicates warning visible
 document.querySelectorAll('div,p,span').forEach(function(e){
  if(e.children.length)return;var t=(e.textContent||'').trim();
  if(/أرقام قيد مكررة|رقم.*مكرر/.test(t)){e.style.display='';e.style.color='#b45309';e.style.fontWeight='700';}
 });
 // EN partial
 if(document.documentElement.lang==='en'||document.documentElement.dir==='ltr'){
  document.querySelectorAll('button,a,h1,h2,h3,span').forEach(function(e){
   if(e.children.length)return;var t=(e.textContent||'').trim();
   if(window.tim123En[t])e.textContent=window.tim123En[t];});
 }
}
function run(){try{fix();}catch(e){}}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',run);else run();
new MutationObserver(function(){clearTimeout(window.__123t);window.__123t=setTimeout(run,1500);}).observe(document.documentElement,{childList:true,subtree:true});
})();
