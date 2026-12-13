import fs from 'fs';import path from 'path';
const root=path.dirname(new URL(import.meta.url).pathname);
const files=fs.readdirSync(root).filter(f=>/^(index\.html|tim-.*\.js)$/.test(f));
let all='',per={};for(const f of files){per[f]=fs.readFileSync(path.join(root,f),'utf8');all+=per[f]+'\n';}
const btns=[];
for(const f of files){const s=per[f];const re=/<button\b([^>]*)>([\s\S]{0,300}?)<\/button>/g;let m;
while((m=re.exec(s))){const attrs=m[1];const id=(attrs.match(/id=\\?["']([^"'\\]+)/)||[])[1]||'';
const label=m[2].replace(/<[^>]+>/g,' ').replace(/\$\{[^}]*\}/g,'…').replace(/\s+/g,' ').trim().slice(0,80);
const dv=(attrs.match(/data-view=["']([^"']+)/)||[])[1]||'';
const oc=(attrs.match(/onclick=["']([A-Za-z_$][\w$]*)/)||[])[1]||'';
const cls=(attrs.match(/class=\\?["']([^"'\\]*)/)||[])[1]||'';
let handler='none';
if(dv)handler='data-view:'+dv; else if(oc)handler='onclick:'+oc;
else if(id&&all.split(id).length>2)handler='id-ref';
else if((attrs.match(/data-[a-z0-9-]+/g)||[]).some(a=>all.split(a).length>2))handler='data-attr';
else if(cls.split(/\s+/).some(c=>c.length>3&&all.split(c).length>2))handler='class-ref';
btns.push({file:f,id,label,handler,cls:cls.slice(0,60)});}}
const ids={};btns.forEach(b=>{if(b.id)ids[b.id]=(ids[b.id]||0)+1});
const dup=Object.entries(ids).filter(([,n])=>n>1);
const dead=btns.filter(b=>b.handler==='none');
const nolabel=btns.filter(b=>!b.label);
const rpc=[...new Set([...all.matchAll(/tim_[a-z0-9_]+\d*/g)].map(x=>x[0]))];
const listeners=(all.match(/addEventListener\(['"]click/g)||[]).length;
const onclickFns=[...new Set(btns.map(b=>b.handler.startsWith('onclick:')?b.handler.slice(8):'').filter(Boolean))];
const undef=onclickFns.filter(fn=>!new RegExp(`(function ${fn}\\b|window\\.${fn}\\s*=|\\b${fn}\\s*=\\s*(async\\s*)?\\()`).test(all));
console.log(JSON.stringify({buttons:btns.length,listeners,rpcRefs:rpc.length,deadCandidates:dead.length,noLabel:nolabel.length,duplicateIds:dup,undefinedOnclick:undef,dead:dead.slice(0,80),nolabel:nolabel.slice(0,30)},null,1));
fs.writeFileSync(path.join(root,'BUTTON-INVENTORY-81.json'),JSON.stringify({generated:'bundle81',buttons:btns},null,1));
