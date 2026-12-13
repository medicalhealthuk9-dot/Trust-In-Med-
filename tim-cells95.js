/* Bundle95 cells11-20: exact unread badge + hide/block */
(function(){'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function role(){var b=bridge();try{return b&&b.role?b.role():'';}catch(e){return '';}}
function kind(){var r=role();return r==='Student'?'student':r==='Doctor'?'doctor':'rep';}
async function rpc(n,a){var b=bridge();if(!b||!b.rpc)return null;var r=await b.rpc(n,a||{},10000).catch(function(){return null;});return r&&r.ok&&r.data?r.data:null;}
function creds(){var b=bridge();var code='';try{code=(b&&b.actorCode&&b.actorCode())||(b&&b.code&&b.code())||'';}catch(e){}return{p_kind:kind(),p_code:code,p_reg_id:(b&&b.reg&&b.reg())||''};}
async function sync(){
 if(!role())return;
 var d=await rpc('tim_bundle95_unread95',creds());
 if(!d||!d.ok)return;
 var total=(d.unread||0)+(d.reports||0);
 ['tim-msg-badge61-student','tim-msg-badge61-doctor','tim-msg-badge61-dash'].forEach(function(id){
  var el=document.getElementById(id);if(!el)return;
  el.textContent=total>99?'99+':String(total);el.classList.toggle('hidden',total===0);
  el.title='رسائل غير مقروءة: '+(d.unread||0)+' · بلاغات مفتوحة: '+(d.reports||0);
 });
 window.__tim95Unread=d;
}
function inject(){
 document.querySelectorAll('[data-fix23-msg-delete],[data-fix12-delete]').forEach(function(btn){
  if(btn.dataset.tim95)return;btn.dataset.tim95='1';
  var id=btn.getAttribute('data-fix23-msg-delete')||btn.getAttribute('data-fix12-delete')||btn.getAttribute('data-msg-delete');
  var h=document.createElement('button');h.type='button';h.textContent='🗑️ حذف من صندوقي';
  h.style.cssText='min-height:44px;margin:4px;border-radius:10px;border:1px solid #cbd5e1;background:#fff;font-weight:800;font-family:inherit;cursor:pointer';
  h.onclick=async function(){var c=creds();c.p_message_id=id;var d=await rpc('tim_bundle95_hide95',c);h.textContent=d&&d.hidden?'✅ حُذفت من صندوقك':'⚠️ ينتظر تحديث الخادم (SQL #79)';if(d&&d.hidden)sync();};
  btn.parentNode.insertBefore(h,btn.nextSibling);
 });
}
setInterval(sync,60000);setTimeout(sync,1200);
new MutationObserver(inject).observe(document.documentElement,{childList:true,subtree:true});
window.__timCells95={sync:sync,block:async function(reg,block){var c=creds();return rpc('tim_bundle95_block95',{p_code:c.p_code,p_reg_id:reg,p_block:block!==false});}};
})();
