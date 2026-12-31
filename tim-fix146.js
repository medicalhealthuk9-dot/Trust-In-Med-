/* Bundle146 owner recovery: forgotten Super Admin code.
   Shows ONLY in a Super Admin session; server requires owner Google
   JWT + live SA device token. Code typed by owner himself, twice,
   eye on each field, never stored/logged client-side. */
(function(){'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function role(){try{return bridge().role()||'';}catch(e){return '';}}
function proof(){try{var b=bridge();return (b&&(b.actorCode&&b.actorCode()||b.code&&b.code()))||'';}catch(e){return '';}}
function en(){return (document.documentElement.lang||'').toLowerCase().indexOf('en')===0;}
function L(a,e){return en()?e:a;}
async function rpc(name,args){var b=bridge();if(!b)return null;
 var r=await b.rpc(name,args||{},15000).catch(function(){return null;});
 return r&&r.ok?r.data:null;}
function field(id,label){return '<label style="display:block;font-weight:800;margin-top:10px">'+label
 +'<span style="display:flex;gap:6px;margin-top:4px"><input id="'+id+'" type="password" autocomplete="new-password" '
 +'style="flex:1;min-height:48px;font-size:16px;border:2px solid #cbd5e1;border-radius:12px;padding:10px">'
 +'<button type="button" data-eye146="'+id+'" aria-label="👁️" style="min-width:48px;min-height:48px;border-radius:12px;border:2px solid #cbd5e1;background:#fff;font-size:20px">👁️</button></span></label>';}
async function open146(){
 if(role()!=='Super Admin')return;
 var old=document.getElementById('tim146-box');if(old)old.remove();
 var box=document.createElement('div');box.id='tim146-box';box.setAttribute('role','dialog');
 box.style.cssText='position:fixed;inset:0;z-index:1480;background:rgba(15,23,42,.65);display:flex;align-items:center;justify-content:center;padding:12px';
 box.innerHTML='<div dir="'+(en()?'ltr':'rtl')+'" style="background:#fff;color:#0f172a;border-radius:20px;max-width:520px;width:100%;max-height:94dvh;overflow:auto;padding:18px">'
 +'<div style="display:flex;justify-content:space-between;align-items:center"><h2 style="margin:0;font-weight:900">🆘 '
 +L('استرداد رمز السوبر أدمن','Super Admin code recovery')+'</h2>'
 +'<button id="tim146-close" type="button" style="min-width:44px;min-height:44px;border-radius:12px;border:2px solid #cbd5e1;background:#fff;font-weight:900">✕ '+L('إغلاق','Close')+'</button></div>'
 +'<div id="tim146-body" style="margin-top:12px">'+L('جارٍ التحقق من هوية المالك…','Verifying owner identity…')+'</div></div>';
 document.body.appendChild(box);
 box.querySelector('#tim146-close').onclick=function(){box.remove();};
 var body=box.querySelector('#tim146-body');
 var chk=await rpc('tim_bundle146_owner_check',{p_device_token:proof()});
 if(!body.isConnected)return;
 if(!chk||!chk.ok){body.innerHTML='<p style="font-weight:800">'
   +L('يلزم تحقق Google ببريد المالك مع جلستك الحالية. سجّل دخول Google بالبريد المعروف ثم عد هنا؛ غير المالك مرفوض من الخادم.',
      'Owner Google verification with your current session is required. Sign in with the known owner email, then return; non-owners are refused by the server.')
   +'</p><button id="tim146-google" type="button" style="min-height:48px;width:100%;border-radius:12px;border:0;background:#5B63F6;color:#fff;font-weight:900">'
   +L('التحقق بحساب Google','Verify with Google')+'</button>';
  body.querySelector('#tim146-google').onclick=function(){
   var g=document.getElementById('tim-google-signin-btn');
   if(g){box.remove();g.click();}else{body.insertAdjacentHTML('beforeend','<p style="font-weight:800">'
    +L('افتح زر دخول Google في صفحة الدخول بنفس بريد المالك، ثم عد للإعدادات.','Use the Google sign-in button with the owner email, then return to Settings.')+'</p>');}};
  return;}
 body.innerHTML='<p style="font-weight:800">'
  +L('تم التحقق أنك المالك. اكتب رمز سوبر أدمن جديدًا بنفسك مرتين؛ الرمز القديم المنسي سيُبطل فورًا.',
     'Owner verified. Type a new Super Admin code yourself twice; the forgotten old code is invalidated at once.')+'</p>'
  +field('tim146-new',L('رمز السوبر أدمن الجديد','New Super Admin code'))
  +field('tim146-confirm',L('تأكيد الرمز الجديد','Confirm new code'))
  +'<p id="tim146-msg" aria-live="polite" style="font-weight:800"></p>'
  +'<button id="tim146-save" type="button" style="min-height:52px;width:100%;border-radius:12px;border:0;background:#b45309;color:#fff;font-weight:900;font-size:16px">'
  +L('حفظ الرمز الجديد وإبطال القديم','Save new code and invalidate old')+'</button>';
 body.querySelectorAll('[data-eye146]').forEach(function(btn){btn.onclick=function(){
  var i=document.getElementById(btn.getAttribute('data-eye146'));
  if(i)i.type=i.type==='password'?'text':'password';};});
 body.querySelector('#tim146-save').onclick=async function(){
  var a=document.getElementById('tim146-new'),c=document.getElementById('tim146-confirm'),
      m=document.getElementById('tim146-msg'),btn=this;
  if(!a.value||a.value!==c.value){m.textContent=L('الرمزان غير متطابقين.','Codes do not match.');return;}
  if(a.value.trim().length<8){m.textContent=L('الرمز قصير؛ 8 أحرف على الأقل.','Too short; at least 8 characters.');return;}
  btn.disabled=true;m.textContent=L('جارٍ الحفظ في السحابة…','Saving to cloud…');
  var r=await rpc('tim_bundle146_owner_reset_super',
    {p_device_token:proof(),p_new_code:a.value,p_confirm:c.value});
  a.value='';c.value='';
  if(r&&r.ok&&r.verified){m.textContent=L('✓ تم. الرمز الجديد يعمل والقديم أُبطل. احفظه عندك ولا ترسله لأحد.',
    '✓ Done. New code works, old code invalidated. Keep it private.');btn.remove();}
  else{btn.disabled=false;m.textContent=L('رفض الخادم الحفظ: ','Server refused: ')
    +((r&&r.error)||L('تعذر الاتصال','connection failed'));}
 };
 var first=document.getElementById('tim146-new');if(first)first.focus();
}
window.tim146OwnerRecovery=open146;
function inject(){
 if(role()!=='Super Admin')return;
 var heads=document.querySelectorAll('h3');
 for(var i=0;i<heads.length;i++){
  if(heads[i].textContent.indexOf('تدوير رموز')>-1||heads[i].textContent.indexOf('Access-code rotation')>-1){
   var card=heads[i].parentElement;
   if(card&&!card.querySelector('#tim146-open')){
    var b=document.createElement('button');b.id='tim146-open';b.type='button';
    b.textContent='🆘 '+L('نسيت رمز السوبر أدمن؟ استرداد المالك','Forgot Super Admin code? Owner recovery');
    b.style.cssText='min-height:48px;width:100%;border-radius:12px;border:2px solid #b45309;background:#fffbeb;color:#92400e;font-weight:900;font-size:15px;margin-top:8px';
    b.onclick=open146;card.appendChild(b);}
   return;}}
}
setInterval(inject,1500);inject();
})();
