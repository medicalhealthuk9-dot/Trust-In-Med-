/* Bundle96 cells28-30: Admin/SA doctor job-number pre-check (server is enforcer on save; this warns before). Quiz scope is server-side (SQL #80). */
(function(){'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function role(){var b=bridge();try{return b&&b.role?b.role():'';}catch(e){return '';}}
async function rpc(n,a){var b=bridge();if(!b||!b.rpc)return null;var r=await b.rpc(n,a||{},10000).catch(function(){return null;});return r&&r.ok&&r.data?r.data:null;}
function norm(v){return String(v||'').replace(/[٠-٩]/g,function(d){return String('٠١٢٣٤٥٦٧٨٩'.indexOf(d));}).replace(/[۰-۹]/g,function(d){return String('۰۱۲۳۴۵۶۷۸۹'.indexOf(d));}).replace(/[\s-]/g,'');}
function hook(id,emailId){
 var el=document.getElementById(id);if(!el||el.dataset.tim96)return;el.dataset.tim96='1';
 var note=document.createElement('p');note.className='tim96-job-note';note.style.cssText='font-size:11px;font-weight:800;margin-top:4px;min-height:14px';
 el.parentNode.appendChild(note);
 var timer=null;
 el.addEventListener('input',function(){
  clearTimeout(timer);
  var job=norm(el.value);
  if(!job){note.textContent='';return;}
  if(['Admin','Super Admin'].indexOf(role())===-1)return;
  timer=setTimeout(async function(){
   var b=bridge();var code='';try{code=(b&&b.actorCode&&b.actorCode())||'';}catch(e){}
   var em=document.getElementById(emailId);
   var d=await rpc('tim_bundle96_job_check96',{p_code:code,p_job:job,p_exclude_email:em?em.value:''});
   if(!d||!d.ok){note.textContent='';return;}
   note.style.color=d.taken?'#be123c':'#047857';
   note.textContent=d.taken?'⚠️ رقم الوظيفة هذا مسجّل لدكتور آخر — لن يُحفظ.':'✅ رقم الوظيفة متاح.';
  },500);
 });
}
function inject(){hook('tg-jobnum','tg-email');hook('tim-gu-jobnum','tim-gu-email');}
new MutationObserver(inject).observe(document.documentElement,{childList:true,subtree:true});
inject();
window.__timCells96={norm:norm};
})();
