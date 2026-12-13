/* Bundle105 cells31-40: reports cloud dataset (Rep/Admin/SA). Assignment save uses doctor_ref (no email) in tim-app. */
(function(){'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function role(){var b=bridge();try{return b&&b.role?b.role():'';}catch(e){return '';}}
function esc(s){return String(s==null?'':s).replace(/[&<>"]/g,function(x){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[x];});}
var busy=false,lastAt=0;
async function load(card){
 if(busy||Date.now()-lastAt<30000)return;busy=true;lastAt=Date.now();
 var b=bridge(),code='';try{code=(b&&b.actorCode&&b.actorCode())||'';}catch(e){}
 var body=card.querySelector('[data-tim105-body]');
 try{
  var r=b&&b.rpc?await b.rpc('tim_bundle105_reports105',{p_code:code},12000):null;
  var d=r&&r.ok?r.data:null;
  if(!d||d.ok!==true){body.innerHTML='<p style="color:#b45309;font-weight:800">⚠️ بيانات السحابة للتقارير تنتظر تشغيل SQL #86 — الأرقام أدناه من نسخة هذا الجهاز وقد تختلف.</p>';return;}
  var rows=[['طلاب نطاقك',d.students],['محاضرات آخر ٧ أيام',d.lectures_7d],['التعاميم السارية',d.announcements],['كشوفات الحضور',d.attendance_sheets],['صفوف النتائج',d.results_rows],['مواعيد الاختبارات القادمة',d.exam_dates],['نطاقات الجدول المنشور',d.published_lectures]];
  body.innerHTML='<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(130px,1fr));gap:8px">'+rows.map(function(x){return '<div style="background:#eef2ff;border-radius:12px;padding:10px"><div style="font-size:20px;font-weight:900;color:#4338ca">'+esc(x[1]==null?'—':x[1])+'</div><div style="font-size:11px;font-weight:800;color:#475569">'+esc(x[0])+' (من السحابة'+(d.scope==='boys'?' — عيال':d.scope==='girls'?' — بنات':'')+')</div></div>';}).join('')+'</div><p style="font-size:11px;color:#64748b;margin-top:8px">مصدر هذه الأرقام السحابة مباشرة، لا نسخة الجهاز. آخر تحديث للجدول المنشور: '+esc(d.published_at||'—')+'</p>';
 }catch(e){body.innerHTML='<p style="color:#b45309;font-weight:800">⚠️ تعذّر جلب بيانات التقارير من السحابة — تحقق من الإنترنت.</p>';}
 busy=false;
}
function inject(){
 if(['Representative','Admin','Super Admin'].indexOf(role())===-1)return;
 if(document.getElementById('tim105-reports'))return;
 var heads=document.querySelectorAll('h2');var target=null;
 for(var i=0;i<heads.length;i++){if(heads[i].textContent.indexOf('مركز التقارير الشاملة')!==-1){target=heads[i];break;}}
 if(!target)return;
 var card=document.createElement('div');card.id='tim105-reports';
 card.style.cssText='background:#fff;border:2px solid #c7d2fe;border-radius:16px;padding:16px;margin:12px 0';
 card.innerHTML='<h3 style="font-weight:900;color:#4338ca;margin:0 0 8px">☁️ بيانات التقارير من السحابة</h3><div data-tim105-body><p style="font-size:12px;color:#64748b">جارٍ الجلب من السحابة…</p></div>';
 var host=target.closest('div');(host&&host.parentNode?host.parentNode:target.parentNode).insertBefore(card,host?host.nextSibling:target.nextSibling);
 load(card);
}
new MutationObserver(inject).observe(document.documentElement,{childList:true,subtree:true});
inject();
window.__timCells105={inject:inject};
})();
