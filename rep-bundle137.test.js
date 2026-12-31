const fs=require('fs'),assert=require('assert');
const sql=fs.readFileSync('tim_bundle137_memberships.sql','utf8');
const js=fs.readFileSync('tim-fix131.js','utf8');
assert(sql.includes("scope_unassigned"));assert(!sql.includes("coalesce(v_b,'الدفعة 11')"));
assert(sql.includes("tim_google_users")&&sql.includes("tim_students"));
assert(js.includes("scope_unassigned")&&js.includes("نطاقك غير منسوب"));
console.log('bundle137 4/4');
