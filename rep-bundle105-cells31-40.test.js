const test=require('node:test');const assert=require('node:assert');const fs=require('fs');
const app=fs.readFileSync(__dirname+'/tim-app.js','utf8');
const idx=fs.readFileSync(__dirname+'/index.html','utf8');
const sw=fs.readFileSync(__dirname+'/sw.js','utf8');
const cells=fs.existsSync(__dirname+'/tim-cells105.js')?fs.readFileSync(__dirname+'/tim-cells105.js','utf8'):'';
const sql=fs.existsSync(__dirname+'/tim_bundle105_cells.sql')?fs.readFileSync(__dirname+'/tim_bundle105_cells.sql','utf8'):'';
test('31-35 templates Rep=Admin except settings, blank role fail-closed',()=>{
 assert.ok(!/"Representative":\s*\{[^}]*canApprove: false/.test(app),'Rep canApprove true client');
 assert.match(sql,/canApprove.*true|jsonb_set\(perms, '\{canApprove\}', 'true'/s);
 assert.match(sql,/anchor gate60 blank/);
 assert.match(sql,/tim_fix23_template_allows23\('','canAdd'\)/);
});
test('36 assignment panel no email, true text',()=>{
 assert.ok(!app.includes('المادة والنوع والتفعيل للإدارة'));
 assert.match(sql,/doctor_ref/); assert.ok(!/jsonb_build_object\(\s*'email'/.test(sql));
 assert.match(cells,/doctor_ref/);
});
test('37 exam countdown Rep card+server',()=>{
 assert.match(app,/timExamDatesCardHtml\(\) \{[^}]*Representative/s);
 assert.match(sql,/tim_publish_exam_date/); assert.match(sql,/kind.*rep|rep.*exam/i);
});
test('38 ics TZID Aden',()=>{
 assert.match(app,/VTIMEZONE/); assert.match(app,/DTSTART;TZID=Asia\/Aden/); assert.match(app,/DTSTAMP:.*Z|toISOString/);
});
test('39-40 reports cloud card Rep/Admin',()=>{
 assert.match(cells,/tim_bundle105_reports105/); assert.match(cells,/Representative/); assert.match(cells,/Admin/);
 assert.match(sql,/create or replace function public\.tim_bundle105_reports105/);
 assert.match(sql,/forbidden/);
});
test('wiring pre100',()=>{
 assert.match(idx,/tim-cells105\.js\?v=105/); assert.match(sw,/tim-cells105\.js\?v=105/);
 assert.ok(!idx.includes('tim-simple100.js?v=100'));
});
