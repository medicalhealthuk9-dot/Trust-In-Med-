/* Bundle133 منظّم الكشوف الذكي — Access-like roster organizer,
   more advanced: admin sends a sheet (Excel/CSV/PDF/paste), the
   app understands columns in any order/name, cleans Arabic names
   and digits, sorts, detects every problem BEFORE saving, shows a
   human preview vs the cloud, saves scoped + verified, audits,
   can undo the last import, and generates group sheets.
   No fake success: image OCR is honestly unavailable; student
   save needs SQL #133 and says so until it runs. */
(function(){'use strict';
function bridge(){return window.__tim68Bridge||window.__tim66Bridge||null;}
function role(){var b=bridge();try{return (b&&b.role&&b.role())||'';}catch(e){return '';}}
function creds(){var b=bridge();var personal='',actor='';
  try{personal=b&&b.code?b.code():'';}catch(e){}
  try{actor=b&&b.actorCode?b.actorCode():'';}catch(e){}
  return{p_reg_id:b&&b.reg?b.reg():'',p_code:actor||personal,p_personal:personal||actor};}
function esc(s){return String(s==null?'':s).replace(/[&<>\"']/g,function(x){return{'&':'&amp;','<':'&lt;','>':'&gt;','\"':'&quot;',"'":'&#39;'}[x];});}
function en(){return (document.documentElement.lang||'').toLowerCase().indexOf('en')===0;}
async function rpc(name,args,ms){var b=bridge();if(!b||!b.rpc)return{ok:false,kind:'missing'};
  var r=await b.rpc(name,args||{},ms||20000).catch(function(){return null;});
  if(!r)return{ok:false,kind:'offline'};
  if(r.ok&&r.data&&typeof r.data==='object'&&!Array.isArray(r.data))
    return r.data.ok===true?{ok:true,data:r.data}:{ok:false,error:r.data.error,kind:r.kind,data:r.data};
  return r;}

/* ---------- pure logic (tested) ---------- */
function normDigits(s){return String(s==null?'':s)
  .replace(/[٠-٩]/g,function(d){return '٠١٢٣٤٥٦٧٨٩'.indexOf(d);})
  .replace(/[۰-۹]/g,function(d){return '۰۱۲۳۴۵۶۷۸۹'.indexOf(d);});}
function normAr(s){return normDigits(s).replace(/[أإآٱ]/g,'ا').replace(/ة/g,'ه')
  .replace(/ى/g,'ي').replace(/ؤ/g,'و').replace(/ئ/g,'ي').replace(/ـ/g,'')
  .replace(/[ً-ٰٟ]/g,'').replace(/\s+/g,' ').trim().toLowerCase();}
function cleanName(s){return String(s==null?'':s).replace(/ـ/g,'')
  .replace(/[ً-ٰٟ]/g,'').replace(/\s+/g,' ')
  .replace(/^[\s\-–—_.,:;|/\\]+|[\s\-–—_.,:;|/\\]+$/g,'').trim();}
function normReg(s){return normDigits(s).replace(/[^0-9A-Za-z]/g,'').replace(/^0+(?=\d)/,'');}
function normTheory(s){var t=normAr(s).replace(/نظري|نظريه|مجموعه|theory|group/g,'').trim();
  if(/^(a|ا|أ|الاولى|اولى|1)$/.test(t))return 'A';
  if(/^(b|ب|الثانيه|ثانيه|2)$/.test(t))return 'B';
  if(/^(c|ج|الثالثه|3)$/.test(t))return 'C';
  if(/^(d|د|الرابعه|4)$/.test(t))return 'D';
  return t?t.toUpperCase().slice(0,4):'';}
function normPrac(s){var t=normDigits(s);var m=t.match(/\d{1,2}/);
  return m?String(parseInt(m[0],10)):'';}
function normGender(s){var t=normAr(s);
  if(/^(ذكر|ولد|اولاد|الاولاد|بنين|male|m|boy|boys)$/.test(t))return 'boys';
  if(/^(انثى|بنت|بنات|البنات|female|f|girl|girls)$/.test(t))return 'girls';
  return '';}
function normPresent(s){var t=normAr(s);
  if(/^(حاضر|حضور|✓|✔|1|نعم|yes|present|p)$/.test(t))return 'present';
  if(/^(غائب|غياب|✗|✘|x|0|لا|no|absent|a)$/.test(t))return 'absent';
  return '';}
var HEADERS=[
 ['reg',/رقمالقيد|رقمالطالب|رقمالتسجيل|القيد|reg|studentid|studentnumber|^id$|الكود/],
 ['name',/اسمالطالب|الاسمكاملا|الاسم|name|studentname|اسمالدكتور|الدكتور/],
 ['theory',/النظري|نظري|المجموعهالنظريه|theory|theogroup/],
 ['prac',/العملي|عملي|المجموعهالعمليه|practical|pracgroup|المجموعه/],
 ['gender',/الجنس|النوع|gender|sex/],
 ['phone',/الهاتف|الجوال|الموبايل|رقمالهاتف|phone|mobile|whatsapp|واتساب/],
 ['email',/الايميل|البريد|email|mail/],
 ['subject',/الماده|اسمالماده|subject|course/],
 ['score',/النتيجه|الدرجه|العلامه|المجموع|المعدل|التقدير|result|score|grade|mark|total/],
 ['present',/الحضور|حاضر|الغياب|attendance|present|status|الحاله/],
 ['job',/رقمالوظيفه|الوظيفه|job|staffid/],
 ['division',/القسم|الشعبه|division|section/],
 ['batch',/الدفعه|المستوى|batch|level|year/],
 ['seq',/^م$|التسلسل|الرقمالتسلسلي|^no$|^#$|serial/]
];
function normHead(c){return normAr(c).replace(/[\s_\-()\[\]:.]+/g,'');}
function mapHeaders(row){
  var map={},used={};
  (row||[]).forEach(function(cell,j){
    var h=normHead(cell);if(!h)return;
    for(var i=0;i<HEADERS.length;i++){
      if(used[HEADERS[i][0]])continue;
      if(HEADERS[i][1].test(h)){map[HEADERS[i][0]]=j;used[HEADERS[i][0]]=1;break;}
    }
  });
  return map;
}
function headerScore(row){return Object.keys(mapHeaders(row)).length;}
function splitDelimitedLine(l){
  var out=[],cur='',q=false;
  for(var i=0;i<l.length;i++){var ch=l[i];
    if(ch==='"'){if(q&&l[i+1]==='"'){cur+='"';i++;}else q=!q;continue;}
    if(!q&&(ch===','||ch===';'||ch==='\t'||ch==='|')){out.push(cur.trim());cur='';continue;}
    cur+=ch;}
  out.push(cur.trim());return out;
}
function parseDelimited(text){
  return String(text||'').split(/\r\n|\n|\r/).filter(function(l){return l.trim();})
    .map(splitDelimitedLine);
}
/* Free paste: "27120034 محمد صادق B 17" in any order per line. */
function parsePaste(text){
  var lines=String(text||'').split(/\r\n|\n|\r/).filter(function(l){return l.trim();});
  var delim=lines.filter(function(l){return /[,;\t|]/.test(l);}).length;
  if(delim>=Math.max(1,lines.length/2))return parseDelimited(text);
  return lines.map(function(l){
    var t=normDigits(l).trim();
    var reg=(t.match(/\b\d{5,10}\b/)||[''])[0];
    var rest=t.replace(reg,' ');
    var theory='';var tm=rest.match(/(?:نظري\s*)?\b([AB])\b/i);
    if(tm){theory=tm[1].toUpperCase();rest=rest.replace(tm[0],' ');}
    var prac='';var pm=rest.match(/(?:عملي\s*|مجموعة\s*)?(\d{1,2})\s*$/);
    if(pm&&parseInt(pm[1],10)<=40){prac=pm[1];rest=rest.replace(pm[0],' ');}
    var gender=/بنات|أنثى|انثى/.test(rest)?'بنات':(/أولاد|اولاد|ذكر/.test(rest)?'أولاد':'');
    var name=cleanName(rest.replace(/بنات|أنثى|انثى|أولاد|اولاد|ذكر/g,' '));
    return [reg,name,theory,prac,gender];
  }).concat([[]]).slice(0,lines.length)
    .map(function(r){return r;});
}
function withPasteHeader(rows){
  return [['رقم القيد','الاسم','النظري','العملي','الجنس']].concat(rows);
}
function detectType(map,rows,headerIdx){
  if(map.present!=null)return 'attendance';
  if(map.job!=null&&map.reg==null)return 'doctors';
  if(map.score!=null||map.subject!=null)return 'results';
  /* wide results: reg+name+several numeric columns */
  if(map.reg!=null&&headerIdx>=0){
    var head=rows[headerIdx]||[],numeric=0,extra=0;
    for(var j=0;j<head.length;j++){
      if(j===map.reg||j===map.name||j===map.seq)continue;
      extra++;
      var vals=0,num=0;
      for(var i=headerIdx+1;i<Math.min(rows.length,headerIdx+8);i++){
        var v=String((rows[i]||[])[j]||'').trim();if(!v)continue;vals++;
        if(/^-?\d+(\.\d+)?$/.test(normDigits(v)))num++;
      }
      if(vals&&num/vals>=0.7)numeric++;
    }
    if(extra>=2&&numeric>=2&&map.theory==null&&map.prac==null)return 'results';
  }
  if(map.subject!=null&&map.reg==null)return 'doctors';
  return 'students';
}
function canImport133(r,type){
  if(r==='Super Admin'||r==='Admin')return true;
  if(r==='Representative')return type!=='doctors';
  if(r==='Doctor')return type==='attendance';
  return false;
}
/* organize(rows, opts) opts:{type?,existing:[],scopeBatchId,
   genderConvention:bool, sheetSubject}
   existing rows: {reg_id,name,theo_group,prac_group,gender,batch_id72} */
function organize133(rawRows,opts){
  opts=opts||{};
  var rows=(rawRows||[]).map(function(r){return (Array.isArray(r)?r:[r])
    .map(function(c){return String(c==null?'':c).trim();});})
    .filter(function(r){return r.some(function(c){return c!=='';});});
  var issues=[],out=[];
  if(!rows.length)return{type:opts.type||'students',rows:[],issues:[{row:0,severity:'block',code:'empty',msg:'الكشف فارغ — لا صفوف فيه.'}],stats:{total:0},groupCounts:{}};
  var headerIdx=-1,best=0,map={};
  for(var i=0;i<Math.min(rows.length,8);i++){
    var s=headerScore(rows[i]);
    if(s>best){best=s;headerIdx=i;map=mapHeaders(rows[i]);}
  }
  var hasHeader=best>=2||(best>=1&&(map.reg!=null||map.name!=null));
  if(!hasHeader){headerIdx=-1;map={reg:0,name:1,theory:2,prac:3,gender:4};}
  var type=opts.type||detectType(map,rows,headerIdx);
  var start=hasHeader?headerIdx+1:0;
  var existing={};
  (opts.existing||[]).forEach(function(e){
    var k=normReg(e.reg_id||e.regId);if(!k)return;
    (existing[k]=existing[k]||[]).push(e);
  });
  var seen={},seenExact={};
  var wideCols=null;
  if(type==='results'&&map.subject==null&&map.score==null&&hasHeader){
    wideCols=[];
    (rows[headerIdx]||[]).forEach(function(h,j){
      if(j===map.reg||j===map.name||j===map.seq||!String(h).trim())return;
      wideCols.push({col:j,subject:cleanName(h)});
    });
    if(wideCols.length<2)wideCols=null;
  }
  function cell(row,key){return map[key]!=null?String(row[map[key]]||'').trim():'';}
  for(var ri=start;ri<rows.length;ri++){
    var row=rows[ri],line=ri+1;
    /* repeated header / title rows inside the sheet */
    if(hasHeader&&headerScore(row)>=2&&normHead(row[map.reg||0])===normHead(rows[headerIdx][map.reg||0]))continue;
    var reg=normReg(cell(row,'reg'));
    var name=cleanName(cell(row,'name'));
    var rec={_line:line,reg_id:reg,name:name,
      theory:normTheory(cell(row,'theory')),prac:normPrac(cell(row,'prac')),
      gender:normGender(cell(row,'gender')),
      phone:normDigits(cell(row,'phone')).replace(/[^\d+]/g,''),
      email:cell(row,'email').toLowerCase(),
      subject:cleanName(cell(row,'subject'))||opts.sheetSubject||'',
      score:cell(row,'score'),present:normPresent(cell(row,'present')),
      job:normReg(cell(row,'job')),division:cell(row,'division')};
    if(type==='doctors'&&!rec.subject&&cell(row,'division'))rec.subject=cleanName(cell(row,'division'));
    if(!reg&&!name&&!rec.job){continue;}
    if(type!=='doctors'){
      if(name&&!reg)issues.push({row:line,severity:'block',code:'no_reg',msg:'سطر '+line+': «'+name+'» بلا رقم قيد — لن يُحفظ حتى يُكتب رقمه أو يُستبعد.'});
      if(reg&&!name&&type==='students')issues.push({row:line,severity:'block',code:'no_name',msg:'سطر '+line+': رقم القيد '+reg+' بلا اسم — لن يُحفظ.'});
    }else if(!name){
      issues.push({row:line,severity:'block',code:'no_name',msg:'سطر '+line+': دكتور بلا اسم — لن يُحفظ.'});
    }
    if(rec.email&&!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(rec.email))
      issues.push({row:line,severity:'warn',code:'bad_email',msg:'سطر '+line+': إيميل «'+rec.email+'» شكله غير صحيح — سيُحفظ الكشف بدونه إن أكملت.'});
    if(type==='students'){
      if(rec.prac&&(parseInt(rec.prac,10)<1||parseInt(rec.prac,10)>40))
        issues.push({row:line,severity:'block',code:'bad_prac',msg:'سطر '+line+': مجموعة عملية «'+rec.prac+'» غير موجودة — صحّحها أو استبعد الصف.'});
      if(opts.genderConvention!==false){
        if(rec.theory==='A'&&rec.gender==='boys')issues.push({row:line,severity:'warn',code:'gender_theory',msg:'سطر '+line+': «'+name+'» نظري A (بنات عادة) لكن الجنس أولاد — تأكد قبل الحفظ.'});
        if(rec.theory==='B'&&rec.gender==='girls')issues.push({row:line,severity:'warn',code:'gender_theory',msg:'سطر '+line+': «'+name+'» نظري B (أولاد عادة) لكن الجنس بنات — تأكد قبل الحفظ.'});
        var p=parseInt(rec.prac,10);
        if(p>=1&&p<=9&&rec.gender==='boys')issues.push({row:line,severity:'warn',code:'gender_prac',msg:'سطر '+line+': «'+name+'» عملي '+p+' (بنات عادة) لكن الجنس أولاد — تأكد.'});
        if(p>=10&&p<=19&&rec.gender==='girls')issues.push({row:line,severity:'warn',code:'gender_prac',msg:'سطر '+line+': «'+name+'» عملي '+p+' (أولاد عادة) لكن الجنس بنات — تأكد.'});
      }
      if(!rec.theory&&!rec.prac)issues.push({row:line,severity:'warn',code:'no_group',msg:'سطر '+line+': «'+name+'» بلا مجموعة نظرية ولا عملية — لن يصله جدول مجموعته حتى تُحدد.'});
    }
    if(type==='results'&&!wideCols){
      var sc=normDigits(rec.score).replace('%','').trim();
      var num=parseFloat(sc);
      if(!rec.score)issues.push({row:line,severity:'block',code:'no_score',msg:'سطر '+line+': لا درجة بجانب '+reg+' — لن تُحفظ.'});
      else if(!isNaN(num)&&(num<0||num>100))issues.push({row:line,severity:'block',code:'bad_score',msg:'سطر '+line+': درجة «'+rec.score+'» خارج 0–100 — صحّحها.'});
      rec.scoreNum=isNaN(num)?null:num;
    }
    if(type==='attendance'&&!rec.present)
      issues.push({row:line,severity:'block',code:'no_present',msg:'سطر '+line+': حالة حضور «'+cell(row,'present')+'» غير مفهومة (اكتب حاضر/غائب) — لن تُحفظ.'});
    /* duplicates inside the sheet */
    var key=type==='doctors'?('doc:'+normAr(name)):(reg+(type==='results'?('|'+normAr(rec.subject)):''));
    if(key&&key!=='doc:'){
      var exact=key+'|'+normAr(name)+'|'+rec.theory+'|'+rec.prac+'|'+rec.score+'|'+rec.present;
      if(seenExact[exact]){
        issues.push({row:line,severity:'warn',code:'dup_exact',msg:'سطر '+line+': مكرر تمامًا مع سطر '+seenExact[exact]+' — دُمج في صف واحد.'});
        continue;
      }
      seenExact[exact]=line;
      if(seen[key]){
        var first=seen[key];
        var conflict=normAr(first.name)!==normAr(name)||
          (type==='results'&&String(first.score)!==String(rec.score))||
          (type==='attendance'&&first.present!==rec.present);
        issues.push({row:line,severity:'block',code:'dup_reg',
          msg:'رقم القيد '+reg+' مكرر: سطر '+first._line+' «'+first.name+'» وسطر '+line+' «'+name+'»'+(conflict?' — بيانات متعارضة، اختر صاحب الرقم الصحيح أو استبعد الاثنين.':' — اختر صفًا واحدًا.'),
          reg:reg,lines:[first._line,line]});
        rec._dupBlock=true;first._dupBlock=true;
      }else seen[key]=rec;
    }
    /* compare with cloud roster */
    if(reg&&existing[reg]&&type!=='doctors'){
      var ex=existing[reg];
      if(ex.length>1)issues.push({row:line,severity:'block',code:'dup_cloud',msg:'رقم القيد '+reg+' موجود في السحابة لطالبين مختلفين — يحتاج حسم الإدارة أولًا، لن يُحفظ هذا الصف.',reg:reg});
      else{
        var e=ex[0];
        if(opts.scopeBatchId&&e.batch_id72&&String(e.batch_id72)!==String(opts.scopeBatchId))
          issues.push({row:line,severity:'block',code:'other_scope',msg:'سطر '+line+': رقم القيد '+reg+' مسجل في دفعة/جامعة أخرى — لن يُنقل أو يُكتب فوقه من هذا الكشف.',reg:reg});
        rec._existing=e;
        if(type==='students'){
          var diffs=[];
          if(e.name&&normAr(e.name)!==normAr(name))diffs.push('الاسم: «'+e.name+'» ← «'+name+'»');
          if((e.theo_group||'')&&rec.theory&&e.theo_group!==rec.theory)diffs.push('النظري: '+e.theo_group+' ← '+rec.theory);
          if((e.prac_group||'')&&rec.prac&&String(e.prac_group)!==rec.prac)diffs.push('العملي: '+e.prac_group+' ← '+rec.prac);
          rec._diffs=diffs;
          rec._state=diffs.length?'update':'unchanged';
        }else rec._state='matched';
      }
    }else if(reg&&(type==='results'||type==='attendance')&&opts.existing&&opts.existing.length){
      issues.push({row:line,severity:'block',code:'unmatched',msg:'سطر '+line+': رقم القيد '+reg+' لا يطابق أي طالب في هذا النطاق — لن يُحفظ.',reg:reg});
      rec._state='unmatched';
    }else if(type==='students')rec._state='new';
    if(wideCols&&type==='results'){
      var any=false;
      wideCols.forEach(function(w){
        var v=String(row[w.col]||'').trim();if(!v)return;any=true;
        var r2=Object.assign({},rec,{subject:w.subject,score:v,
          scoreNum:isNaN(parseFloat(normDigits(v)))?null:parseFloat(normDigits(v))});
        if(r2.scoreNum!=null&&(r2.scoreNum<0||r2.scoreNum>100))
          issues.push({row:line,severity:'block',code:'bad_score',msg:'سطر '+line+': درجة «'+v+'» في '+w.subject+' خارج 0–100.'});
        out.push(r2);
      });
      if(!any)issues.push({row:line,severity:'warn',code:'no_score',msg:'سطر '+line+': لا درجات في أي مادة لهذا الطالب.'});
      continue;
    }
    out.push(rec);
  }
  out.sort(function(a,b){
    var ga=(a.theory||'Z')+'-'+String(parseInt(a.prac||'99',10)).padStart(2,'0');
    var gb=(b.theory||'Z')+'-'+String(parseInt(b.prac||'99',10)).padStart(2,'0');
    if(ga!==gb)return ga<gb?-1:1;
    return normAr(a.name)<normAr(b.name)?-1:1;
  });
  var groupCounts={};
  out.forEach(function(r){
    var g=(r.theory?('نظري '+r.theory):'')+(r.prac?(' • عملي '+r.prac):'');
    if(g)groupCounts[g]=(groupCounts[g]||0)+1;
  });
  var inSheet={};out.forEach(function(r){if(r.reg_id)inSheet[r.reg_id]=1;});
  var absent=(opts.existing||[]).filter(function(e){
    return e.reg_id&&!inSheet[normReg(e.reg_id)]&&
      (!opts.scopeBatchId||!e.batch_id72||String(e.batch_id72)===String(opts.scopeBatchId));
  }).length;
  var stats={total:out.length,
    fresh:out.filter(function(r){return r._state==='new';}).length,
    update:out.filter(function(r){return r._state==='update';}).length,
    unchanged:out.filter(function(r){return r._state==='unchanged';}).length,
    matched:out.filter(function(r){return r._state==='matched';}).length,
    absent:absent,
    blocks:issues.filter(function(x){return x.severity==='block';}).length,
    warns:issues.filter(function(x){return x.severity==='warn';}).length};
  return{type:type,rows:out,issues:issues,stats:stats,groupCounts:groupCounts,map:map};
}
function exportCsv133(rows,kind){
  function q(v){v=String(v==null?'':v);return /[",\n]/.test(v)?'"'+v.replace(/"/g,'""')+'"':v;}
  var head,lines;
  if(kind==='attendance-blank'){head=['رقم القيد','الاسم','النظري','العملي','حاضر/غائب','ملاحظة'];
    lines=rows.map(function(r){return[r.reg_id,r.name,r.theory,r.prac,'',''];});}
  else if(kind==='regs'){head=['رقم القيد','الاسم'];lines=rows.map(function(r){return[r.reg_id,r.name];});}
  else{head=['رقم القيد','الاسم','النظري','العملي','الجنس','الهاتف','الإيميل'];
    lines=rows.map(function(r){return[r.reg_id,r.name,r.theory,r.prac,r.gender==='girls'?'بنات':r.gender==='boys'?'أولاد':'',r.phone,r.email];});}
  return '﻿'+[head].concat(lines).map(function(r){return r.map(q).join(',');}).join('\n');
}
window.tim133={organize:organize133,parseDelimited:parseDelimited,parsePaste:parsePaste,
  withPasteHeader:withPasteHeader,canImport:canImport133,exportCsv:exportCsv133,
  normDigits:normDigits,cleanName:cleanName,normTheory:normTheory,normPrac:normPrac};

/* ---------- UI ---------- */
var S={step:1,type:'',result:null,scope:null,existing:null,excluded:{},fileName:'',busy:false,lastImportId:null};
var INP='width:100%;padding:11px;border:1px solid #cbd5e1;border-radius:12px;margin-top:6px;min-height:48px;box-sizing:border-box;font-size:16px;background:#fff;color:#0f172a';
var BTN='min-height:52px;border-radius:14px;background:#5B63F6;color:#fff;font-weight:900;border:0;padding:10px 16px;width:100%;margin-top:10px;cursor:pointer;font-size:15px';
var BTN2='min-height:48px;border-radius:12px;background:#eef0ff;color:#3730a3;font-weight:900;border:1px solid #c7d2fe;padding:8px 12px;cursor:pointer;font-size:13px';
function typeLabel(t){return{students:'كشف طلاب',results:'كشف نتائج',attendance:'كشف حضور',doctors:'كشف دكاترة'}[t]||t;}
function download(name,text){
  var blob=new Blob([text],{type:'text/csv;charset=utf-8'});
  var a=document.createElement('a');a.href=URL.createObjectURL(blob);a.download=name;
  document.body.appendChild(a);a.click();
  setTimeout(function(){URL.revokeObjectURL(a.href);a.remove();},4000);
}
function loadScript(src){return new Promise(function(res,rej){
  var s=document.createElement('script');s.src=src;s.onload=res;s.onerror=rej;
  document.head.appendChild(s);});}
async function readXlsx(buf){
  if(!window.XLSX)await loadScript('https://cdnjs.cloudflare.com/ajax/libs/xlsx/0.18.5/xlsx.full.min.js');
  var wb=window.XLSX.read(buf,{type:'array'}),all=[];
  (wb.SheetNames||[]).forEach(function(sn){
    var rows=window.XLSX.utils.sheet_to_json(wb.Sheets[sn],{header:1,defval:'',raw:false});
    rows.forEach(function(r){all.push(r);});
  });
  return all;
}
async function readPdf(buf){
  if(!window.pdfjsLib){await loadScript('/pdf.min.js');
    if(window.pdfjsLib)window.pdfjsLib.GlobalWorkerOptions.workerSrc='/pdf.worker.min.js';}
  var doc=await window.pdfjsLib.getDocument({data:new Uint8Array(buf)}).promise;
  var lines=[];
  for(var p=1;p<=doc.numPages;p++){
    var tc=await (await doc.getPage(p)).getTextContent(),cur='';
    (tc.items||[]).forEach(function(it){cur+=(it.str||'');
      if(it.hasEOL){lines.push(cur);cur='';}else cur+=' ';});
    if(cur.trim())lines.push(cur);
  }
  return withPasteHeader(parsePaste(lines.join('\n')));
}
async function loadExisting(){
  if(S.existing)return S.existing;
  var c=creds();
  var r=await rpc('tim_list_students_roster',{p_code:c.p_code},15000);
  if(r.ok&&r.data&&Array.isArray(r.data.rows)){S.existing=r.data.rows;return S.existing;}
  S.existing=[];return S.existing;
}
async function loadScopeTree(){
  var c=creds();
  var r=await rpc('tim_bundle131_list131',{p_code:c.p_code},12000);
  if(r.ok)return r.data.universities||[];
  return null;
}
function blockedLines(){
  var set={};
  (S.result?S.result.issues:[]).forEach(function(x){
    if(x.severity==='block'&&x.row)set[x.row]=1;
    if(x.code==='dup_reg'&&x.lines)x.lines.forEach(function(l){set[l]=1;});
  });
  return set;
}
function savableRows(){
  if(!S.result)return[];
  var blocked=blockedLines();
  return S.result.rows.filter(function(r){
    return !S.excluded[r._line]&&!blocked[r._line]&&!r._dupBlock;
  });
}
function render(){
  var box=document.getElementById('tim133-box');if(!box)return;
  var body=box.querySelector('#tim133-body');if(!body)return;
  var steps='<div style="display:flex;gap:6px;margin:10px 0">'+
    ['١ أرسل الكشف','٢ راجع التنظيم والمشاكل','٣ احفظ'].map(function(t,i){
      var on=S.step===i+1;
      return '<span style="flex:1;text-align:center;padding:8px 2px;border-radius:10px;font-weight:900;font-size:12px;background:'+(on?'#5B63F6':'#eef0ff')+';color:'+(on?'#fff':'#3730a3')+'">'+t+'</span>';
    }).join('')+'</div>';
  var html=steps;
  if(S.step===1){
    html+='<div style="font-size:13px;color:#475569">أرسل الكشف كما هو عندك — Excel أو CSV أو PDF أو الصق النص — والتطبيق يفهم الأعمدة مهما اختلف اسمها وترتيبها، وينظّف ويرتّب ويكشف المشاكل قبل أي حفظ. مثل Access لكن أذكى: لا جداول ولا أكواد عليك.</div>'
    +'<label style="font-weight:900;display:block;margin-top:12px">نطاق الكشف (جامعة • كلية • دفعة)</label>'
    +'<select id="tim133-scope" style="'+INP+'"><option value="">جارٍ تحميل النطاقات…</option></select>'
    +'<label style="font-weight:900;display:block;margin-top:12px">ملف الكشف</label>'
    +'<input id="tim133-file" type="file" accept=".xlsx,.xls,.csv,.pdf,.txt" style="'+INP+'">'
    +'<div style="font-size:12px;color:#64748b;margin-top:4px">صورة الكشف؟ قراءة الصور (OCR) غير متاحة بعد بصدق — أرسل الملف الأصلي أو الصق النص بدلًا منها.</div>'
    +'<label style="font-weight:900;display:block;margin-top:12px">أو الصق الكشف نصًا هنا</label>'
    +'<textarea id="tim133-paste" rows="6" placeholder="رقم القيد، الاسم، النظري، العملي&#10;27120034، محمد صادق، B، 17" style="'+INP+'"></textarea>'
    +'<button id="tim133-go" type="button" style="'+BTN+'">نظّم الكشف وراجعه ←</button>'
    +'<div id="tim133-msg" style="margin-top:8px;font-weight:800;font-size:13px"></div>';
  }else if(S.step===2&&S.result){
    var r=S.result,st=r.stats;
    html+='<div style="font-weight:900">فهمت أنه: '+typeLabel(r.type)+(S.fileName?' — من «'+esc(S.fileName)+'»':'')+'</div>'
    +'<label style="font-size:12px;font-weight:800">إن أخطأت، صحّح النوع: <select id="tim133-type" style="min-height:44px;border-radius:10px;border:1px solid #cbd5e1;padding:6px">'
    +['students','results','attendance','doctors'].map(function(t){return '<option value="'+t+'"'+(t===r.type?' selected':'')+'>'+typeLabel(t)+'</option>';}).join('')
    +'</select></label>'
    +'<div style="display:grid;grid-template-columns:repeat(auto-fit,minmax(100px,1fr));gap:8px;margin:12px 0">'
    +[['كل الصفوف',st.total],['جدد',st.fresh],['تحديثات',st.update],['بلا تغيير',st.unchanged+st.matched],
      ['مشاكل تمنع الحفظ',st.blocks],['تنبيهات',st.warns],['في السحابة وغائبون عن الكشف (لن يُحذفوا)',st.absent]]
      .map(function(x){return '<div style="background:#f8fafc;border:1px solid #e2e8f0;border-radius:12px;padding:10px;text-align:center"><div style="font-size:20px;font-weight:900">'+x[1]+'</div><div style="font-size:11px;color:#475569;font-weight:800">'+x[0]+'</div></div>';}).join('')
    +'</div>';
    var gc=Object.keys(r.groupCounts);
    if(gc.length)html+='<div style="font-size:13px;font-weight:800">المجموعات: '+gc.map(function(g){return esc(g)+' ('+r.groupCounts[g]+')';}).join(' • ')+'</div>';
    if(r.issues.length){
      html+='<h3 style="font-weight:900;margin:14px 0 6px">⚠️ المشاكل — كل واحدة بسطرها وخيارها</h3>'
      +r.issues.map(function(x,i){
        var dup=x.code==='dup_reg'&&x.lines;
        return '<div style="border:1px solid '+(x.severity==='block'?'#fecdd3':'#fde68a')+';background:'+(x.severity==='block'?'#fff1f2':'#fffbeb')+';border-radius:12px;padding:10px;margin-top:8px;font-size:13px;font-weight:700">'
        +esc(x.msg)
        +(dup?'<div style="margin-top:8px;display:flex;gap:6px;flex-wrap:wrap">'
          +x.lines.map(function(l){return '<button type="button" data-tim133-keep="'+l+'" data-tim133-drop="'+x.lines.filter(function(y){return y!==l;}).join(',')+'" style="'+BTN2+'">الصحيح هو سطر '+l+'</button>';}).join('')
          +'<button type="button" data-tim133-drop="'+x.lines.join(',')+'" style="'+BTN2+'">استبعد الاثنين</button></div>'
        :(x.row?'<div style="margin-top:8px"><button type="button" data-tim133-drop="'+x.row+'" style="'+BTN2+'">'+(S.excluded[x.row]?'✓ مستبعد — اضغط للإرجاع':'استبعد هذا الصف وأكمل')+'</button></div>':''))
        +'</div>';
      }).join('');
    }else html+='<div style="background:#ecfdf5;border:1px solid #a7f3d0;border-radius:12px;padding:10px;margin-top:12px;font-weight:900">✅ لا مشاكل — الكشف نظيف ومنظّم.</div>';
    var sav=savableRows();
    html+='<h3 style="font-weight:900;margin:14px 0 6px">المعاينة المنظّمة ('+sav.length+' صفًا سيُحفظ)</h3>'
    +'<div style="overflow:auto;max-height:300px;border:1px solid #e2e8f0;border-radius:12px"><table style="width:100%;font-size:12px;border-collapse:collapse">'
    +'<tr style="background:#f1f5f9"><th style="padding:7px">رقم القيد</th><th>الاسم</th><th>نظري</th><th>عملي</th><th>الحالة</th></tr>'
    +sav.slice(0,200).map(function(x){return '<tr style="border-top:1px solid #f1f5f9"><td style="padding:6px">'+esc(x.reg_id||x.job||'')+'</td><td>'+esc(x.name)+'</td><td>'+esc(x.theory)+'</td><td>'+esc(x.prac)+'</td><td>'+esc(x._state==='new'?'جديد':x._state==='update'?'تحديث':'موجود')+(x._diffs&&x._diffs.length?' — '+esc(x._diffs.join('؛ ')):'')+'</td></tr>';}).join('')
    +'</table></div>'
    +(sav.length>200?'<div style="font-size:12px;color:#64748b">تظهر أول 200 في المعاينة، والحفظ يشمل الكل.</div>':'')
    +'<div style="display:flex;gap:8px;flex-wrap:wrap;margin-top:12px">'
    +'<button type="button" data-tim133-export="groups" style="'+BTN2+'">⬇️ كشف المجموعات Excel/CSV</button>'
    +'<button type="button" data-tim133-export="attendance-blank" style="'+BTN2+'">⬇️ كشف حضور فارغ</button>'
    +'<button type="button" data-tim133-export="regs" style="'+BTN2+'">⬇️ أرقام القيد للربط</button></div>'
    +(r.type==='results'?'<label style="font-weight:900;display:block;margin-top:12px">اسم الاختبار<input id="tim133-exam" style="'+INP+'" placeholder="مثال: اختبار منتصف الفصل"></label>':'')
    +(r.type==='attendance'?'<div style="display:grid;grid-template-columns:1fr 1fr;gap:8px"><label style="font-weight:900">المادة<input id="tim133-att-subject" style="'+INP+'"></label><label style="font-weight:900">رقم المحاضرة<input id="tim133-att-lec" style="'+INP+'" placeholder="L1"></label><label style="font-weight:900">النوع<select id="tim133-att-kind" style="'+INP+'"><option value="prac">عملي</option><option value="theo">نظري</option></select></label><label style="font-weight:900">المجموعة<input id="tim133-att-grp" style="'+INP+'"></label></div>':'')
    +'<button id="tim133-save" type="button" style="'+BTN+';background:#059669">💾 احفظ '+sav.length+' صفًا في السحابة وتحقق</button>'
    +'<button id="tim133-back" type="button" style="'+BTN2+';width:100%;margin-top:8px">← كشف آخر</button>'
    +'<div id="tim133-msg" style="margin-top:8px;font-weight:800;font-size:13px"></div>';
  }else if(S.step===3){
    html+='<div id="tim133-done" style="font-weight:900;font-size:15px"></div>'
    +'<div style="display:flex;gap:8px;flex-wrap:wrap;margin-top:12px">'
    +'<button type="button" data-tim133-export="groups" style="'+BTN2+'">⬇️ كشف المجموعات</button>'
    +'<button type="button" data-tim133-export="attendance-blank" style="'+BTN2+'">⬇️ كشف حضور فارغ</button>'
    +(S.lastImportId?'<button id="tim133-undo" type="button" style="'+BTN2+';background:#fff1f2;color:#be123c">↩️ تراجع عن هذا الاستيراد</button>':'')
    +'</div><button id="tim133-again" type="button" style="'+BTN+'">كشف جديد</button>'
    +'<div id="tim133-msg" style="margin-top:8px;font-weight:800;font-size:13px"></div>';
  }
  body.innerHTML=html;
  bind();
  if(S.step===1)fillScopes();
}
function msg(t,bad){var m=document.getElementById('tim133-msg');
  if(m){m.textContent=t;m.style.color=bad?'#be123c':'#047857';}}
async function fillScopes(){
  var sel=document.getElementById('tim133-scope');if(!sel)return;
  var tree=await loadScopeTree();
  if(!document.getElementById('tim133-scope'))return;
  if(!tree||!tree.length){
    sel.innerHTML='<option value="">الدفعة 11 — كلية الطب البشري (النطاق الحالي)</option>';
    S.scope={batchId:null,label:'الدفعة 11'};return;
  }
  var opts=[];
  tree.forEach(function(u){(u.colleges||[]).forEach(function(c){(c.batches||[]).forEach(function(b){
    opts.push({id:b.id,label:u.name+' • '+c.name+' • '+b.name});
  });});});
  sel.innerHTML=opts.map(function(o){return '<option value="'+esc(o.id)+'">'+esc(o.label)+'</option>';}).join('')
    ||'<option value="">لا دفعات بعد — أنشئ جامعة من لوحة الجامعات</option>';
  S.scope={batchId:sel.value||null,label:sel.options[sel.selectedIndex]?sel.options[sel.selectedIndex].text:''};
  sel.onchange=function(){S.scope={batchId:sel.value||null,
    label:sel.options[sel.selectedIndex]?sel.options[sel.selectedIndex].text:''};};
}
async function organizeFromInput(){
  if(S.busy)return;S.busy=true;
  try{
    var file=document.getElementById('tim133-file');
    var paste=document.getElementById('tim133-paste');
    var rows=null;S.fileName='';
    if(file&&file.files&&file.files[0]){
      var f=file.files[0];S.fileName=f.name;
      if(/\.(png|jpe?g|webp|gif)$/i.test(f.name)){
        msg('⚠️ هذه صورة، وقراءة الصور غير متاحة بعد — أرسل ملف Excel/CSV/PDF أو الصق النص، ولن أدّعي قراءة ما لا أقرأه.',true);return;}
      msg('⏳ أقرأ الملف وأنظّمه…');
      if(/\.pdf$/i.test(f.name))rows=await readPdf(await f.arrayBuffer());
      else if(/\.(xlsx|xls)$/i.test(f.name))rows=await readXlsx(await f.arrayBuffer());
      else rows=parseDelimited(await f.text());
    }else if(paste&&paste.value.trim()){
      var p=parsePaste(paste.value);
      rows=/[,;\t|]/.test(paste.value)?p:withPasteHeader(p);
    }else{msg('⚠️ اختر ملفًا أو الصق الكشف أولًا.',true);return;}
    S.rawRows=rows;
    var existing=await loadExisting();
    S.result=organize133(rows,{existing:existing,
      scopeBatchId:S.scope?S.scope.batchId:null});
    if(!canImport133(role(),S.result.type)){
      msg('🔒 صلاحيتك ('+role()+') لا تستورد '+typeLabel(S.result.type)+' — الطالب لا يستورد، والدكتور للحضور فقط، وكشف الدكاترة للأدمن والسوبر أدمن.',true);
      S.result=null;return;
    }
    S.excluded={};S.step=2;render();
  }catch(e){
    msg('⚠️ تعذّرت قراءة الكشف ('+String(e&&e.message||e)+') — جرّب CSV أو الصق النص. لم يُحفظ شيء.',true);
  }finally{S.busy=false;}
}
async function save(){
  if(S.busy||!S.result)return;
  var rows=savableRows();
  if(!rows.length){msg('⚠️ لا صفوف صالحة للحفظ — عالج المشاكل أو استبعدها أولًا.',true);return;}
  S.busy=true;msg('⏳ أحفظ في السحابة ثم أقرأ راجعًا للتحقق…');
  try{
    var c=creds(),type=S.result.type,done='';
    if(type==='students'){
      var r=await rpc('tim_bundle133_import_students',{
        p_code:c.p_code,p_batch_id:S.scope?S.scope.batchId:null,
        p_rows:rows.map(function(x){return{reg_id:x.reg_id,name:x.name,
          theory:x.theory,prac:x.prac,gender:x.gender,phone:x.phone,email:x.email};}),
        p_source:S.fileName||'لصق نص'},60000);
      if(!r.ok){
        msg(r.kind==='missing'
          ?'⚠️ منظّم الكشوف جاهز والمعاينة والتصدير يعملان، لكن حفظ الطلاب ينتظر تحديث الخادم (SQL #133) — لم يُحفظ شيء بعد، ومعاينتك محفوظة هنا.'
          :'⚠️ رفض الخادم الحفظ ('+(r.error||'خطأ')+') — لم يُحفظ شيء.',true);return;
      }
      S.lastImportId=r.data.import_id||null;
      done='✅ حُفظ وتُحقق في السحابة: '+r.data.saved+' طالبًا في '+(S.scope?S.scope.label:'النطاق')
        +' (جدد '+(r.data.fresh||0)+'، تحديث '+(r.data.updated||0)+'). لم يُحذف أي طالب غائب عن الكشف.';
    }else if(type==='results'){
      var exam=(document.getElementById('tim133-exam')||{}).value||'';
      if(!exam.trim()){msg('⚠️ اكتب اسم الاختبار أولًا.',true);return;}
      var rr=await rpc('tim_save_results',{p_code:c.p_code,p_actor_email:'',
        p_rows:rows.map(function(x){return{reg_id:x.reg_id,name:x.name,exam_name:exam.trim(),
          subject:x.subject||'',result:x.score,score:x.scoreNum};})},60000);
      if(!rr.ok||!rr.data||rr.data.verified!==true){
        msg('⚠️ لم يؤكد الخادم حفظ النتائج بإعادة القراءة — لا نعتبرها محفوظة. راجع شاشة النتائج أو أعد المحاولة.',true);return;}
      done='✅ حُفظت '+rows.length+' نتيجة لاختبار «'+exam.trim()+'» وتُحقق منها في السحابة، وكل طالب يرى نتيجته هو فقط.';
    }else if(type==='attendance'){
      var subj=(document.getElementById('tim133-att-subject')||{}).value||'';
      var lec=(document.getElementById('tim133-att-lec')||{}).value||'';
      var kind=(document.getElementById('tim133-att-kind')||{}).value||'prac';
      var grp=(document.getElementById('tim133-att-grp')||{}).value||'';
      if(!subj.trim()||!lec.trim()||!grp.trim()){msg('⚠️ أكمل المادة ورقم المحاضرة والمجموعة أولًا.',true);return;}
      var payload={present:rows.filter(function(x){return x.present==='present';}).map(function(x){return x.reg_id;}),
        absent:rows.filter(function(x){return x.present==='absent';}).map(function(x){return x.reg_id;}),
        date:new Date().toISOString().slice(0,10),source:'roster-organizer133'};
      var fn=role()==='Representative'?'tim_rep_save_attendance':'tim_save_attendance';
      var args={p_subject:subj.trim(),p_kind:kind,p_grp:String(grp).trim(),
        p_lecture_key:lec.trim(),p_payload:payload};
      if(fn==='tim_save_attendance')args.p_code=c.p_code;
      var ar=await rpc(fn,args,30000);
      if(!ar.ok){msg('⚠️ رفض الخادم حفظ الحضور ('+(ar.error||'خطأ')+') — لم يُحفظ شيء.',true);return;}
      done='✅ حُفظ حضور '+subj.trim()+' '+lec.trim()+': حاضر '+payload.present.length+'، غائب '+payload.absent.length+'.';
    }else if(type==='doctors'){
      var ok=0,fail=[];
      for(var i=0;i<rows.length;i++){
        var d=rows[i];
        var dr=await rpc('tim_admin_set_doctor',{p_code:c.p_code,p_name:d.name,
          p_subjects:d.subject?[d.subject]:[],p_division:'both',p_new_code:'',p_active:true},20000);
        if(dr.ok)ok++;else fail.push(d.name);
      }
      if(!ok){msg('⚠️ لم يُحفظ أي دكتور — رفض الخادم ('+fail.join('، ')+').',true);return;}
      done='✅ حُفظ '+ok+' دكتورًا في السحابة'+(fail.length?'، وفشل: '+fail.join('، '):'')+'.';
    }
    S.step=3;render();
    var dEl=document.getElementById('tim133-done');if(dEl)dEl.textContent=done;
  }catch(e){msg('📶 انقطع الاتصال أثناء الحفظ — لم نتأكد، أعد المحاولة والمعاينة محفوظة.',true);}
  finally{S.busy=false;}
}
function bind(){
  var go=document.getElementById('tim133-go');
  if(go)go.onclick=organizeFromInput;
  var back=document.getElementById('tim133-back');
  if(back)back.onclick=function(){S.step=1;render();};
  var again=document.getElementById('tim133-again');
  if(again)again.onclick=function(){S.step=1;S.result=null;S.lastImportId=null;render();};
  var sv=document.getElementById('tim133-save');
  if(sv)sv.onclick=function(){
    if(window.confirm('حفظ '+savableRows().length+' صفًا في '+(S.scope?S.scope.label:'النطاق المختار')+'؟ لن يُحذف أي طالب غائب عن الكشف.'))save();
  };
  var tp=document.getElementById('tim133-type');
  if(tp)tp.onchange=async function(){
    S.result=organize133(S.rawRows,{type:tp.value,existing:await loadExisting(),
      scopeBatchId:S.scope?S.scope.batchId:null});
    S.excluded={};render();
  };
  document.querySelectorAll('[data-tim133-drop]').forEach(function(b){
    b.onclick=function(){
      var lines=b.getAttribute('data-tim133-drop').split(',').map(Number);
      var keep=b.getAttribute('data-tim133-keep');
      lines.forEach(function(l){S.excluded[l]=!S.excluded[l];});
      if(keep&&S.result)S.result.rows.forEach(function(r){
        if(r._line===Number(keep))r._dupBlock=false;});
      render();
    };
  });
  document.querySelectorAll('[data-tim133-export]').forEach(function(b){
    b.onclick=function(){
      var kind=b.getAttribute('data-tim133-export');
      download('trust-in-med-'+kind+'.csv',exportCsv133(savableRows(),kind));
    };
  });
  var undo=document.getElementById('tim133-undo');
  if(undo)undo.onclick=async function(){
    if(!window.confirm('التراجع عن هذا الاستيراد وإرجاع ما كان قبله؟'))return;
    var c=creds();
    var r=await rpc('tim_bundle133_undo_import',{p_code:c.p_code,p_import_id:S.lastImportId},60000);
    msg(r.ok?'↩️ تم التراجع وتُحقق في السحابة.':'⚠️ تعذّر التراجع ('+(r.error||'خطأ')+').',!r.ok);
    if(r.ok)S.lastImportId=null;
  };
}
function open133(){
  var old=document.getElementById('tim133-box');if(old)old.remove();
  S.step=1;S.result=null;S.excluded={};
  var box=document.createElement('div');box.id='tim133-box';
  box.setAttribute('role','dialog');box.setAttribute('aria-label','منظّم الكشوف الذكي');
  box.style.cssText='position:fixed;inset:0;z-index:1450;background:rgba(15,23,42,.65);display:flex;align-items:center;justify-content:center;padding:12px';
  box.innerHTML='<div style="background:#fff;color:#0f172a;border-radius:20px;max-width:640px;width:100%;max-height:94dvh;overflow:auto;padding:18px;text-align:right">'
   +'<div style="display:flex;justify-content:space-between;align-items:center;gap:8px">'
   +'<h2 style="font-size:18px;font-weight:900;margin:0">🗂️ منظّم الكشوف الذكي</h2>'
   +'<button id="tim133-close" type="button" aria-label="إغلاق" style="min-width:44px;min-height:44px;border-radius:12px;border:1px solid #e2e8f0;background:#fff;font-weight:900;cursor:pointer">✖</button></div>'
   +'<div id="tim133-body"></div></div>';
  document.body.appendChild(box);
  box.querySelector('#tim133-close').onclick=function(){box.remove();};
  box.addEventListener('click',function(e){if(e.target===box)box.remove();});
  document.addEventListener('keydown',function esc133(e){
    if(e.key==='Escape'){box.remove();document.removeEventListener('keydown',esc133);}});
  render();
}
window.__tim133={open:open133};
})();
