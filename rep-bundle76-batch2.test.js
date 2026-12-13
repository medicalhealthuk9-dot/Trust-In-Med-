const test=require('node:test');const assert=require('node:assert');const fs=require('fs');
const js=fs.existsSync('tim-batch76.js')?fs.readFileSync('tim-batch76.js','utf8'):'';
const sql=fs.existsSync('tim_bundle76_batch2.sql')?fs.readFileSync('tim_bundle76_batch2.sql','utf8'):'';
const idx=fs.readFileSync('index.html','utf8');
for(const [n,s] of [['refs links','مراجع وكتب وفيديو'],['rating','تقييم المحاضرة'],['qr','حضور QR'],['monthly','تقرير شهري'],['holidays','إجازات رسمية'],['compensation','تعويض محاضرة'],['shared bank','بنك مشترك بإشراف'],['timed anti-cheat','اختبار مؤقت'],['tab switch','تبديل التبويب'],['error analysis','تحليل أخطائي'],['mock','اختبار تجريبي'],['essay rubric','أسئلة مقالية'],['certificate','شهادة'],['honor','لوحة متفوقين'],['dean scheduled','تقرير عمادة مجدول'],['archive','أرشيف سنوات'],['onedrive','OneDrive'],['audit','سجل تدقيق'],['excel import','استيراد طلاب'],['promotion','ترقية دفعة'],['term close','إغلاق فصل'],['support','دعم فني'],['usage','إحصاءات استخدام'],['telegram honest','تيليغرام']])
 test(n,()=>assert.ok(js.includes(s),s));
test('wired',()=>assert.ok(idx.includes('tim-batch76.js')));
test('sql bogus checks',()=>{assert.ok((sql.match(/bogus/g)||[]).length>=8);assert.ok(sql.includes('tim_bundle76_ref_add76'));assert.ok(sql.includes("is distinct from 'super'"));});
test('storage light no base64',()=>assert.ok(!/base64|data:image/.test(js)));
