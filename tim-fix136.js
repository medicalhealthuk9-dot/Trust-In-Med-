/* Bundle136 student entry path (Mohamed): university -> college ->
   batch -> Google. Selection only, never creation (SA-only adding).
   Only September 21 / Human Medicine / Batch 11 is active; every
   other Yemeni university is honestly "قيد التجهيز". Returning
   students and staff code entry are untouched. */
(function(){
"use strict";
var PUB=["جامعة صنعاء","جامعة عدن","جامعة 21 سبتمبر للعلوم الطبية والتطبيقية","جامعة حضرموت","جامعة تعز","جامعة الحديدة","جامعة ذمار","جامعة إب","جامعة عمران","جامعة البيضاء","جامعة حجة","جامعة صعدة","جامعة إقليم سبأ","جامعة سيئون","جامعة أبين","جامعة جبلة للعلوم الطبية والصحية","جامعة شبوة","جامعة لحج","جامعة المهرة"];
var PRIV=["جامعة الأوائل الحديثة","جامعة العلوم والتكنولوجيا","جامعة القرآن الكريم والعلوم الإسلامية","الجامعة اللبنانية الدولية","الجامعة الوطنية","جامعة العلوم الحديثة","الجامعة الإماراتية الدولية","الجامعة اليمنية","جامعة القرآن الكريم والعلوم الأكاديمية","جامعة الأحقاف","جامعة سبأ","جامعة دار السلام الدولية للعلوم والتكنولوجيا","جامعة آزال للعلوم والتكنولوجيا","جامعة الحكمة","جامعة آزال للتنمية البشرية","الجامعة العربية للعلوم والتقنية","جامعة الرازي","جامعة الأندلس للعلوم والتقنية","الجامعة اليمنية الأردنية","جامعة الملكة أروى","جامعة الناصر","جامعة تونتك الدولية للتكنولوجيا","جامعة اليمن والخليج للعلوم والتكنولوجيا","جامعة اليمن","جامعة السعيدة","جامعة القلم للعلوم الإنسانية والتطبيقية","جامعة الإمام الشافعي","جامعة المستقبل","جامعة الحضارة","جامعة الجزيرة","جامعة اقرأ للعلوم والتكنولوجيا","جامعة الاتحاد للعلوم والتكنولوجيا","جامعة المعرفة والعلوم الحديثة","الجامعة الماليزية الدولية","جامعة النخبة الدولية للعلوم والتكنولوجيا","جامعة الوحدة للعلوم والتكنولوجيا","جامعة الأكاديميين العرب للعلوم والتكنولوجيا","جامعة جينيس للعلوم والتكنولوجيا","جامعة ابن النفيس للعلوم الطبية","الأكاديمية اليمنية للدراسات العليا","جامعة الرشيد الذكية","جامعة الإيمان","جامعة الريان","جامعة السعيد","الجامعة البريطانية","جامعة ابن خلدون","جامعة العادل","جامعة العرب","جامعة العطاء للعلوم والتكنولوجيا","جامعة الجند للعلوم والتكنولوجيا","جامعة الرواد","جامعة الجيل الجديد","الجامعة التخصصية الحديثة"];
var ACTIVE_UNI="جامعة 21 سبتمبر للعلوم الطبية والتطبيقية";
function $(id){return document.getElementById(id)}
function esc(s){return String(s).replace(/[&<>"]/g,function(c){return{"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;"}[c]})}
function saved(){try{return JSON.parse(localStorage.getItem("tim136-scope")||"null")}catch(e){return null}}
function store(v){try{localStorage.setItem("tim136-scope",JSON.stringify(v))}catch(e){}window.tim136Scope=v}
function opt(v,label,dis){return '<option value="'+esc(v)+'"'+(dis?" disabled":"")+">"+esc(label)+"</option>"}
function build(){
 var gate=$("prod-access-gate");if(!gate||$("tim136-entry"))return;
 var card=gate.querySelector(".bg-white");if(!card)return;
 var g=$("tim-google-signin-btn"),note=$("tim-google-signin-note");
 var box=document.createElement("div");box.id="tim136-entry";
 box.style.cssText="border:2px solid #5B63F6;border-radius:18px;padding:14px;background:#eef2ff;text-align:right";
 var uniOpts='<option value="">١) اختر جامعتك — Choose your university</option>'
  +'<optgroup label="جامعات حكومية">'+PUB.map(function(u){return opt(u,u+(u===ACTIVE_UNI?" ✓ مفعّلة":" — قيد التجهيز"))}).join("")+"</optgroup>"
  +'<optgroup label="جامعات أهلية">'+PRIV.map(function(u){return opt(u,u+" — قيد التجهيز")}).join("")+"</optgroup>";
 box.innerHTML='<p style="font-weight:900;color:#3730a3;text-align:center">🎓 دخول الطالب: جامعتك ثم كليتك ثم دفعتك</p>'
 +'<label style="display:block;font-weight:800;margin-top:10px">الجامعة<select id="tim136-uni" style="width:100%;padding:12px;border-radius:12px;border:1px solid #c7d2fe;background:#fff;font-size:16px">'+uniOpts+"</select></label>"
 +'<label style="display:block;font-weight:800;margin-top:10px">الكلية<select id="tim136-col" disabled style="width:100%;padding:12px;border-radius:12px;border:1px solid #c7d2fe;background:#fff;font-size:16px"><option value="">٢) اختر الكلية</option></select></label>'
 +'<label style="display:block;font-weight:800;margin-top:10px">الدفعة<select id="tim136-batch" disabled style="width:100%;padding:12px;border-radius:12px;border:1px solid #c7d2fe;background:#fff;font-size:16px"><option value="">٣) اختر دفعتك</option></select></label>'
 +'<p id="tim136-msg" style="font-weight:800;text-align:center;color:#b45309;margin-top:10px"></p>'
 +'<p style="font-size:12px;text-align:center;color:#475569">بعد اختيار الدفعة يظهر تسجيل Google، ويصلك كود تحقق من Google نفسه تدخله للتحقق، ثم يُكوَّن حسابك طالبًا وتربط رقم قيدك مرة واحدة.</p>';
 card.insertBefore(box,g||card.children[1]);
 var uni=$("tim136-uni"),col=$("tim136-col"),bat=$("tim136-batch"),msg=$("tim136-msg");
 function gateGoogle(ok){if(g){g.classList.toggle("hidden",!ok)}if(note){note.classList.toggle("hidden",!ok)}}
 gateGoogle(false);
 uni.onchange=function(){
   col.innerHTML='<option value="">٢) اختر الكلية</option>';bat.innerHTML='<option value="">٣) اختر دفعتك</option>';
   col.disabled=true;bat.disabled=true;gateGoogle(false);
   if(!uni.value){msg.textContent="";return}
   if(uni.value!==ACTIVE_UNI){msg.textContent="⏳ "+uni.value+" قيد التجهيز في Trust in Med — لا دخول لنطاق وهمي. اختر جامعة مفعّلة أو انتظر تفعيل جامعتك.";store({university:uni.value,active:false});return}
   msg.textContent="";col.disabled=false;
   col.innerHTML='<option value="">٢) اختر الكلية</option>'+opt("كلية الطب البشري","كلية الطب البشري ✓ مفعّلة");
 };
 col.onchange=function(){
   bat.innerHTML='<option value="">٣) اختر دفعتك</option>';bat.disabled=true;gateGoogle(false);
   if(!col.value)return;bat.disabled=false;
   for(var i=1;i<=15;i++){bat.innerHTML+=opt("الدفعة "+i,"الدفعة "+i+(i===11?" ✓ مفعّلة":" — قيد التجهيز"));}
 };
 bat.onchange=function(){
   if(!bat.value){gateGoogle(false);return}
   if(bat.value!=="الدفعة 11"){msg.textContent="⏳ "+bat.value+" قيد التجهيز — المفعّلة الآن الدفعة 11 فقط.";gateGoogle(false);store({university:uni.value,college:col.value,batch:bat.value,active:false});return}
   msg.textContent="✅ "+uni.value+" • "+col.value+" • "+bat.value+" — أكمل بتسجيل Google بالأسفل.";
   store({university:uni.value,college:col.value,batch:bat.value,active:true});
   gateGoogle(true);if(g)g.scrollIntoView({behavior:"smooth",block:"center"});
 };
 var s=saved();
 if(s&&s.active){uni.value=s.university;uni.onchange();col.value=s.college;col.onchange();bat.value=s.batch;bat.onchange();}
 cloudLink();
}
function cloudLink(){
 /* After Google sign-in a Supabase session token exists in storage;
    link the chosen scope to that account server-side (JWT email,
    Student only). Honest no-op until SQL136 is run. */
 var s=saved();if(!s||!s.active)return;
 var tok=null;
 try{for(var i=0;i<localStorage.length;i++){var k=localStorage.key(i);
   if(k&&k.indexOf("auth-token")>-1){var v=JSON.parse(localStorage.getItem(k)||"null");
     tok=v&&(v.access_token||(v.currentSession&&v.currentSession.access_token));if(tok)break;}}}catch(e){}
 if(!tok)return;
 fetch("https://jezkxfmrwfebevwrfnal.supabase.co/rest/v1/rpc/tim_bundle136_save_entry_scope",
  {method:"POST",headers:{apikey:"sb_publishable_NMCB9M85WDGMZ_WMv2T5hw_gQrbUkeQ",Authorization:"Bearer "+tok,"Content-Type":"application/json"},
   body:JSON.stringify({p_university:s.university,p_college:s.college,p_batch:s.batch})}).catch(function(){});
}
if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",build);else build();
setTimeout(build,1500);
})();
