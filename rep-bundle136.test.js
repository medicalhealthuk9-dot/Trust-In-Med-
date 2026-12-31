const fs=require('fs'),assert=require('assert');
const js=fs.readFileSync('tim-fix136.js','utf8'),html=fs.readFileSync('index.html','utf8'),sql=fs.readFileSync('tim_bundle136_entry_scope.sql','utf8');
for(const u of ['جامعة صنعاء','جامعة عدن','جامعة حضرموت','جامعة العلوم والتكنولوجيا','جامعة الأحقاف','جامعة الرازي'])assert.ok(js.includes(u),u);
assert.ok(js.includes('قيد التجهيز')&&js.includes('الدفعة 11')&&js.includes('كلية الطب البشري'));
assert.ok(js.includes('gateGoogle(false)'));
assert.ok(html.includes('tim-fix136.js?v=136')&&html.includes('b136entry001'));
assert.ok(sql.includes("check(role='Student')")&&sql.includes('scope_not_active')&&sql.includes('auth_required'));
console.log('bundle136 6/6');
