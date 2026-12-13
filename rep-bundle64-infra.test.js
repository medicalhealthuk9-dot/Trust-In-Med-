const test=require('node:test');const assert=require('node:assert');const fs=require('fs');
const app=fs.readFileSync(__dirname+'/tim-app.js','utf8');
const idx=fs.readFileSync(__dirname+'/index.html','utf8');
const vercel=fs.readFileSync(__dirname+'/vercel.json','utf8');
let infra='';try{infra=fs.readFileSync(__dirname+'/tim-infra64.js','utf8')}catch(e){}
let sql='';try{sql=fs.readFileSync(__dirname+'/tim_bundle64_infra.sql','utf8')}catch(e){}
test('64 error monitoring SA surface trends alerts',()=>{
 assert.match(infra,/tim64ErrorTrends/);assert.match(infra,/tim64ErrorAlert/);
 assert.match(infra,/tim64_errors_trends/);assert.match(infra,/Super Admin/);
 assert.match(app,/tim64EnsureInfra|tim-infra64/);
 assert.match(sql,/tim64_errors_trends/);assert.match(sql,/coalesce\(v_role,''\)/);
});
test('64 scheduled backup metadata + drill log',()=>{
 assert.match(infra,/tim64BackupDue/);assert.match(infra,/tim64_backup_schedule_set/);
 assert.match(infra,/tim64_backup_snapshot/);assert.match(infra,/تجربة استعادة/);
 assert.match(sql,/tim_backup_schedule64/);assert.match(sql,/tim_backup_snapshots64/);
 assert.match(sql,/pg_cron|لا.*cron|due/i);
});
test('64 performance lazy split + cache',()=>{
 assert.ok(infra.length>2000);assert.doesNotMatch(idx,/tim-infra64\.js/);
 assert.match(vercel,/stale-while-revalidate/);assert.match(idx,/tim-style\.css/);
 assert.doesNotMatch(idx,/<style>/);
});
test('64 style unsafe-inline honest narrowing',()=>{
 // style elements external; attr inline remains labelled (Tailwind runtime + dynamic styles)
 assert.match(vercel,/style-src-elem/);assert.match(infra,/unsafe-inline/);
});
