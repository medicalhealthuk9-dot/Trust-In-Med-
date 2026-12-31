/* Bundle140 smart student home + unified search + alerts.
   Real cloud rows only (my announcements/lectures/results/exams);
   empty means honestly empty, never invented numbers. */
(function(){'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function role(){try{return bridge().role()||'';}catch(e){return '';}}
function en(){return (document.documentElement.lang||'').toLowerCase().indexOf('en')===0;}
function L(a,e){return en()?e:a;}
function esc(s){return String(s==null?'':s).replace(/[&<>"]/g,function(x){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[x];});}
function norm140(s){return String(s||'').toLowerCase().replace(/[ً-ٰٟ]/g,'').replace(/[إأآ]/g,'ا').replace(/ة/g,'ه').replace(/ى/g,'ي').trim();}
function search140(items,q){q=norm140(q);if(!q)return items.slice();
 return items.filter(function(x){return norm140(x.title+' '+x.kind+' '+(x.body||'')).indexOf(q)>-1;});}
function nextLecture140(items,now){var t=(now||new Date()).getTime();
 var fut=items.filter(function(x){return x.when&&x.when>=t;}).sort(function(a,b){return a.when-b.when;});
 return fut[0]||null;}
window.tim140Search=search140;window.tim140Next=nextLecture140;
async function rpc(name,args){var b=bridge();if(!b)return null;
 var r=await b.rpc(name,args||{},12000).catch(function(){return null;});
 return r&&r.ok?r.data:null;}
function rows(d){if(!d)return[];if(Array.isArray(d))return d;
 return d.items||d.rows||d.announcements||d.lectures||d.results||d.exams||d.data||[];}
var cache=null;
async function load(){if(cache)return cache;var b=bridge();
 var reg=b&&b.reg?b.reg():'',code=b&&b.code?b.code():'';
 var all=await Promise.all([
  rpc('tim_list_my_announcements',{p_reg_id:reg,p_code:code}),
  rpc('tim_list_my_lecture_files',{p_reg_id:reg,p_code:code}),
  rpc('tim_get_my_results',{p_reg_id:reg,p_code:code}),
  rpc('tim_list_exam_dates',{})]);
 var items=[];
 rows(all[0]).forEach(function(x){items.push({kind:L('إعلان','Notice'),title:x.title||'',body:x.body||'',when:Date.parse(x.created_at||'')||0,view:'announcements'});});
 rows(all[1]).forEach(function(x){items.push({kind:L('محاضرة','Lecture'),title:(x.subject?x.subject+' — ':'')+(x.title||x.file_name||''),body:x.doctor_name||'',when:Date.parse((x.target_date||'')+' '+(x.start_time||''))||0,view:'library'});});
 rows(all[2]).forEach(function(x){items.push({kind:L('نتيجة','Result'),title:(x.exam_name||'')+' : '+(x.result||x.score||''),body:'',when:Date.parse(x.uploaded_at||'')||0,view:'student-portal'});});
 rows(all[3]).forEach(function(x){items.push({kind:L('امتحان','Exam'),title:x.subject||x.title||x.exam_name||'',body:x.date||x.exam_date||'',when:Date.parse(x.date||x.exam_date||'')||0,view:'student-portal'});});
 cache=items;return items;}
function go(view){var b=document.querySelector('.nav-btn[data-view="'+view+'"]');if(b)b.click();}
async function open140(){var old=document.getElementById('tim140-box');if(old)old.remove();
 var box=document.createElement('div');box.id='tim140-box';box.setAttribute('role','dialog');
 box.style.cssText='position:fixed;inset:0;z-index:1460;background:rgba(15,23,42,.65);display:flex;align-items:center;justify-content:center;padding:12px';
 box.innerHTML='<div dir="'+(en()?'ltr':'rtl')+'" style="background:#fff;color:#0f172a;border-radius:20px;max-width:620px;width:100%;max-height:94dvh;overflow:auto;padding:18px">'
 +'<div style="display:flex;justify-content:space-between;align-items:center"><h2 style="margin:0;font-weight:900">🏠 '+L('بيتي الذكي','My smart home')+'</h2>'
 +'<button id="tim140-close" type="button" style="min-width:44px;min-height:44px;border-radius:12px;border:2px solid #cbd5e1;background:#fff;font-weight:900">✕ '+L('إغلاق','Close')+'</button></div>'
 +'<input id="tim140-q" type="search" placeholder="'+L('بحث موحد: محاضرة، ملزمة، إعلان، مادة…','Unified search: lecture, handout, notice, subject…')+'" style="width:100%;min-height:48px;border:2px solid #cbd5e1;border-radius:12px;padding:10px;margin-top:12px;font-size:16px;box-sizing:border-box">'
 +'<div id="tim140-body" style="margin-top:12px">'+L('جارٍ تحميل بياناتك من السحابة…','Loading your cloud data…')+'</div></div>';
 document.body.appendChild(box);
 box.querySelector('#tim140-close').onclick=function(){box.remove();};
 box.addEventListener('click',function(e){if(e.target===box)box.remove();});
 var items=await load();var body=box.querySelector('#tim140-body');
 function render(q){var list=search140(items,q);var now=Date.now();
  var next=nextLecture140(items.filter(function(x){return x.kind===L('محاضرة','Lecture')||x.kind==='Lecture';}));
  var alerts=items.filter(function(x){return x.when>now&&x.when<now+7*864e5;}).sort(function(a,b){return a.when-b.when;});
  body.innerHTML='<div style="background:#eef0ff;border-radius:14px;padding:12px;font-weight:900">⏭️ '
   +(next?L('أقرب محاضرة/موعد: ','Next: ')+esc(next.title):L('لا محاضرة قادمة مؤكدة في بياناتك بعد.','No confirmed upcoming lecture in your data yet.'))+'</div>'
   +'<h3 style="font-weight:900;margin:14px 0 6px">🔔 '+L('تنبيهات الأسبوع','This week alerts')+' ('+alerts.length+')</h3>'
   +(alerts.length?alerts.map(function(x){return '<div style="padding:8px;border:1px solid #e2e8f0;border-radius:12px;margin-top:6px"><b>'+esc(x.kind)+'</b> '+esc(x.title)+'</div>';}).join('')
     :'<p>'+L('لا مواعيد مؤكدة هذا الأسبوع — لا بيانات، لا أرقام وهمية.','No confirmed dates this week — no data, no invented numbers.')+'</p>')
   +'<h3 style="font-weight:900;margin:14px 0 6px">🔎 '+L('نتائج البحث','Search results')+' ('+list.length+')</h3>'
   +(list.length?list.slice(0,60).map(function(x,i){return '<button type="button" data-tim140-go="'+esc(x.view)+'" style="display:block;width:100%;text-align:start;min-height:48px;border:1px solid #e2e8f0;border-radius:12px;background:#fff;padding:10px;margin-top:6px;cursor:pointer"><b>'+esc(x.kind)+'</b> '+esc(x.title)+'</button>';}).join('')
     :'<p>'+L('لا نتائج مطابقة في بياناتك.','No matching results in your data.')+'</p>');
  body.querySelectorAll('[data-tim140-go]').forEach(function(b){b.onclick=function(){box.remove();go(b.getAttribute('data-tim140-go'));};});}
 render('');box.querySelector('#tim140-q').addEventListener('input',function(e){render(e.target.value);});}
function mount(){var strip=document.getElementById('tim132-quick');
 if(!strip||role()!=='Student'||document.getElementById('tim140-btn'))return;
 var b=document.createElement('button');b.id='tim140-btn';b.type='button';
 b.textContent='🏠 '+L('بيتي الذكي','Smart home');
 b.style.cssText='flex:1 0 auto;min-width:70px;min-height:52px;border-radius:14px;border:2px solid #0ea5a4;background:#ecfeff;font-weight:900;cursor:pointer';
 b.onclick=open140;strip.appendChild(b);}
var tries=0;(function boot(){mount();if(++tries<20)setTimeout(boot,500);})();
document.addEventListener('click',function(){setTimeout(mount,400);},true);
window.__tim140={open:open140};
})();
