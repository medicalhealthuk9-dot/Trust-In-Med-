// Bundle97 — owner: update ONLY inside the app. Student presses
// «تحديث التطبيق» and the new features download: version check
// (no-store) → service-worker update + SKIP_WAITING → clear ALL
// caches → cache-busted reload → verify the new build landed.
// No reinstall, login/session/local data untouched (caches only).
(function(){
'use strict';
var busy=false;
function toast97(msg){try{if(typeof window.showToast==='function')window.showToast(msg,'info');}catch(e){} /*118 always visible own feedback*/
 var d=document.createElement('div');d.textContent=msg;d.setAttribute('role','status');
 d.style.cssText='position:fixed;top:14px;left:50%;transform:translateX(-50%);z-index:99999;background:#0B3558;color:#fff;padding:12px 18px;border-radius:14px;font-weight:800;font-size:14px;max-width:92vw;text-align:center;box-shadow:0 8px 30px rgba(0,0,0,.35)';
 document.body.appendChild(d);setTimeout(function(){d.remove();},6000);}
function clearBanners116(){['tim-update-banner','tim-update-banner-app'].forEach(function(id){var b=document.getElementById(id);if(b)b.classList.add('hidden');});try{localStorage.removeItem('tim-au-target');localStorage.removeItem('tim-au-from');}catch(e){}}
function currentBuild(){var m=document.querySelector('meta[name="tim-build"]');return m?m.getAttribute('content'):'';}
function extractBuild(html){var m=String(html||'').match(/name="tim-build" content="([A-Za-z0-9_-]{6,32})"/)||String(html||'').match(/TIM_BUILD_ID\s*=\s*"([A-Za-z0-9_-]{6,32})"/);return m?m[1]:null;}
function waitWorker(reg){return new Promise(function(res){
 var done=false;function fin(){if(!done){done=true;res();}}
 try{
  if(reg.waiting){reg.waiting.postMessage({type:'SKIP_WAITING'});}
  if(reg.installing){var w=reg.installing;w.addEventListener('statechange',function(){if(w.state==='installed'||w.state==='activated'){try{w.postMessage({type:'SKIP_WAITING'});}catch(e){}fin();}});}
 }catch(e){}
 setTimeout(fin,4000);});}
async function forceUpdate97(){
 if(busy)return;busy=true;
 var btn=document.getElementById('tim97-update-btn');
 if(btn){btn.disabled=true;btn.textContent='⏳ جارٍ التحديث…';btn.style.width='auto';btn.style.padding='0 10px';btn.setAttribute('aria-live','polite');}
 toast97('🔄 جارٍ تنزيل أحدث نسخة من التطبيق…');
 var target=null;
 try{
  var r=await fetch('/?tim97-check='+Date.now(),{cache:'no-store'});
  if(r&&r.ok)target=extractBuild(await r.text());
 }catch(e){}
 try{
  if('serviceWorker' in navigator){
   var reg=await navigator.serviceWorker.getRegistration();
   if(reg){try{await reg.update();}catch(e){}await waitWorker(reg);}
  }
 }catch(e){}
 try{
  if(window.caches&&caches.keys){
   var keys=await caches.keys();
   await Promise.all(keys.map(function(k){return caches.delete(k);}));
  }
 }catch(e){}
 try{
  sessionStorage.setItem('tim97-target',target||'');
  sessionStorage.setItem('tim97-from',currentBuild()||'');
 }catch(e){}
 // Cache-busted navigation: fresh index + fresh feature scripts.
 location.replace('/?tim-updated='+(target||'latest')+'&t='+Date.now());
}
function verify97(){
 try{
  var target=sessionStorage.getItem('tim97-target');
  var from=sessionStorage.getItem('tim97-from');
  if(target===null&&from===null)return;
  sessionStorage.removeItem('tim97-target');sessionStorage.removeItem('tim97-from');
  var now=currentBuild();
  if(target&&now===target){clearBanners116();}if(target&&now===target&&now!==from)toast97('✅ تم تحديث التطبيق إلى أحدث نسخة — الميزات الجديدة جاهزة.');
  else if(target&&now&&now!==target)toast97('⚠️ التحديث لم يصل بعد — اضغط «تحديث التطبيق» مرة أخرى وأنت متصل بالإنترنت.');
  else if(target&&now===target)toast97('✅ تم تحديث التطبيق — هذه أحدث نسخة.'); else toast97('⚠️ تعذّر التحقق من النسخة — تأكد من الاتصال واضغط «تحديث التطبيق» مرة أخرى.');
 }catch(e){}
}
function mount97(){
 /* Bundle106: small update icon in the header beside the \u2713/\u0645\u062a\u0635\u0644 pill, never floating. */
 var old=document.getElementById('tim97-update-btn');
 var actions=document.getElementById('tim80-header-actions');
 var pill=document.getElementById('tim-net-pill');
 if(old&&actions&&old.parentNode===actions)return;
 if(old)old.remove();
 if(!actions)return;
 var b=document.createElement('button');
 b.id='tim97-update-btn';b.type='button';
 b.textContent='\ud83d\udd04';
 b.title='تحديث التطبيق — تنزيل أحدث الميزات داخل التطبيق دون إعادة تثبيت';
 b.setAttribute('aria-label','تحديث التطبيق وتنزيل أحدث الميزات دون إعادة تثبيت');
 b.style.cssText='width:36px;height:36px;flex:none;display:inline-flex;align-items:center;justify-content:center;background:rgba(255,255,255,.12);color:#fff;border:1px solid rgba(255,255,255,.25);border-radius:10px;font-size:16px;cursor:pointer;padding:0';
 b.addEventListener('click',forceUpdate97);
 if(pill&&pill.parentNode===actions)actions.insertBefore(b,pill.nextSibling);
 else actions.appendChild(b);
}
// Existing update banners/buttons use the same forced flow.
document.addEventListener('click',function(e){
 var t=e.target&&e.target.closest?e.target.closest('#tim-update-banner,#tim-update-banner-app,#tim-app-update-btn'):null;
 if(t){e.preventDefault();e.stopPropagation();forceUpdate97();}
},true);
window.timForceUpdate97=forceUpdate97;
async function check116(){try{var r=await fetch('/?tim116-check='+Date.now(),{cache:'no-store'});if(!r||!r.ok)return;var remote=extractBuild(await r.text());if(remote&&remote===currentBuild())clearBanners116();}catch(e){}}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',function(){mount97();verify97();check116();});
else{mount97();verify97();check116();}
})();
