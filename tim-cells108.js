/* Bundle108 cells41-50. No floating UI (106/107 kept): install button inside drawer. */
(function(){'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function role(){var b=bridge();try{return b&&b.role?b.role():'';}catch(e){return '';}}
function esc(s){return String(s==null?'':s).replace(/[&<>\"]/g,function(x){return{'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[x];});}
function dl(name,content,type){var a=document.createElement('a');a.href=URL.createObjectURL(new Blob(['\ufeff'+content],{type:type}));a.download=name;document.body.appendChild(a);a.click();setTimeout(function(){URL.revokeObjectURL(a.href);a.remove();},800);}
/* 41 Student / 42 Doctor: export own visible tables CSV/Excel/PDF-print */
function tableRows(t){return Array.prototype.map.call(t.querySelectorAll('tr'),function(tr){return Array.prototype.map.call(tr.querySelectorAll('th,td'),function(c){return c.textContent.trim().replace(/\s+/g,' ');});}).filter(function(r){return r.length;});}
function exportTable(t,kind){
 var rows=tableRows(t);if(!rows.length)return;
 if(kind==='csv')dl('trust-in-med-table.csv',rows.map(function(r){return r.map(function(c){return '"'+c.replace(/"/g,'""')+'"';}).join(',');}).join('\n'),'text/csv;charset=utf-8');
 else if(kind==='xls')dl('trust-in-med-table.xls','<html dir="rtl"><meta charset="utf-8"><table border="1">'+rows.map(function(r){return '<tr>'+r.map(function(c){return '<td>'+esc(c)+'</td>';}).join('')+'</tr>';}).join('')+'</table></html>','application/vnd.ms-excel');
 else{var w=window.open('','_blank');if(!w)return;w.document.write('<html dir="rtl"><meta charset="utf-8"><title>Trust in Med</title><style>table{border-collapse:collapse;width:100%}td,th{border:1px solid #999;padding:6px}</style><table>'+rows.map(function(r,i){return '<tr>'+r.map(function(c){return (i?'<td>':'<th>')+esc(c)+(i?'</td>':'</th>');}).join('')+'</tr>';}).join('')+'</table><script>window.print()<\/script>');w.document.close();}
}
function injectExports(){
 if(['Student','Doctor'].indexOf(role())===-1)return;
 document.querySelectorAll('table').forEach(function(t){
  if(t.dataset.tim108||t.rows.length<2)return;t.dataset.tim108='1';
  var bar=document.createElement('div');bar.className='tim108-export';bar.style.cssText='display:flex;gap:6px;flex-wrap:wrap;margin:6px 0';
  [['csv','⬇️ CSV'],['xls','⬇️ Excel'],['pdf','🖨️ PDF / طباعة']].forEach(function(x){
   var b=document.createElement('button');b.type='button';b.textContent=x[1];b.style.cssText='min-height:44px;padding:8px 14px;border-radius:10px;border:1px solid #c7d2fe;background:#eef2ff;font-weight:800;cursor:pointer';
   b.onclick=function(){exportTable(t,x[0]);};bar.appendChild(b);});
  t.parentNode.insertBefore(bar,t);
 });
}
/* 45/46 dark + larger text scaling for px utilities */
function injectStyle(){
 if(document.getElementById('tim108-style'))return;
 var s=document.createElement('style');s.id='tim108-style';
 s.textContent='html.tim-large-text .text-\\[11px\\]{font-size:13px!important}html.tim-large-text .text-\\[10px\\]{font-size:12px!important}html.tim-large-text .text-xs{font-size:14px!important}body.theme-dark .tim108-export button{background:#1e293b!important;color:#e2e8f0!important;border-color:#475569!important}';
 document.head.appendChild(s);
}
/* 47 PWA install prompt captured, button inside drawer only */
var deferred=null;
window.addEventListener('beforeinstallprompt',function(e){e.preventDefault();deferred=e;injectInstall();});
function injectInstall(){
 var host=document.getElementById('tim106-features')||document.querySelector('#sidebar nav');if(!host||document.getElementById('tim108-install'))return;
 var b=document.createElement('button');b.id='tim108-install';b.type='button';b.textContent='📲 تثبيت التطبيق على الهاتف';
 b.style.cssText='display:block;width:100%;min-height:44px;margin:8px 0;padding:10px;border-radius:12px;border:1px solid #c7d2fe;background:#eef2ff;font-weight:900;cursor:pointer';
 b.onclick=async function(){
  if(deferred){deferred.prompt();var r=await deferred.userChoice;deferred=null;b.textContent=r&&r.outcome==='accepted'?'✅ تم التثبيت':'📲 التثبيت من قائمة المتصفح ⋮ ← تثبيت التطبيق';}
  else b.textContent='📲 من قائمة المتصفح ⋮ ← تثبيت التطبيق / إضافة إلى الشاشة الرئيسية';
 };
 host.appendChild(b);
}
/* 48/49 delivery labels honest; 44 whats-new refresh hint */
function sweep(){
 document.querySelectorAll('span,small,p').forEach(function(el){
  if(el.children.length===0&&el.textContent.indexOf('أجهزة فريدة: غير معروف')!==-1)
   el.textContent=el.textContent.replace('أجهزة فريدة: غير معروف','أجهزة فريدة: لا بيانات جهاز بعد — الفتحات لا تثبت التسليم');
 });
}
function tick(){injectStyle();injectExports();injectInstall();sweep();}
new MutationObserver(tick).observe(document.documentElement,{childList:true,subtree:true});
tick();
window.__timCells108={exportTable:exportTable,tableRows:tableRows};
})();
