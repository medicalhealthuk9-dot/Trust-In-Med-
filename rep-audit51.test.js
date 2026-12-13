// Fix 51 — full audit fixes (2026-12-13). Simulation only.
"use strict";
const test=require("node:test"),assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path");
const R=__dirname, html=(fs.readFileSync(path.join(R,"index.html"),"utf8") + (fs.existsSync(path.join(R,"tim-app.js"))?fs.readFileSync(path.join(R,"tim-app.js"),"utf8"):"")),
 sw=fs.readFileSync(path.join(R,"sw.js"),"utf8"),
 sql=fs.existsSync(path.join(R,"tim_audit51_fixes.sql"))?fs.readFileSync(path.join(R,"tim_audit51_fixes.sql"),"utf8"):"",
 vercel=fs.readFileSync(path.join(R,"vercel.json"),"utf8"),
 pkg=JSON.parse(fs.readFileSync(path.join(R,"package.json"),"utf8"));
function fn(n){let i=html.indexOf("function "+n+"(");if(i>=6&&html.slice(i-6,i)==="async ")i-=6;assert.ok(i>=0,n);let d=0,st=false;for(let k=i;k<html.length;k++){if(html[k]==="{"){d++;st=true}else if(html[k]==="}"){d--;if(st&&d===0)return html.slice(i,k+1)}}throw Error(n)}
function sqlFn(n){const i=sql.indexOf("function public."+n+"(");assert.ok(i>=0,"sql "+n);const e=sql.indexOf("\n$$;",i);return sql.slice(i,e)}

test("51-sql1 doctor code claim: NULL hash needs proven identity, both overloads",()=>{
 for(const sig of ["tim_doctor_change_own_code(\n  p_name text, p_current text, p_new_hash text)",
                   "tim_doctor_change_own_code(\n  p_name text, p_current text, p_new_hash text, p_new_code text)"])
   assert.ok(sql.includes(sig),sig);
 const body=sql.slice(sql.indexOf("tim_doctor_change_own_code"),sql.indexOf("tim_list_lecture_files"));
 assert.match(body,/code_hash is null/); assert.match(body,/identity_proof_required/);
 assert.match(body,/tim_fix23_actor23\(btrim\(coalesce\(p_current/); assert.match(body,/auth\.jwt\(\)/);
 assert.match(body,/kind.*super.*admin|super.*admin.*kind/s);
});
test("51-sql2 lecture list/get scoped, no email/job leak, no hard delete",()=>{
 for(const n of ["tim_list_lecture_files","tim_get_lecture_file"]){const b=sqlFn(n);
  assert.match(b,/tim_fix23_actor23/); assert.match(b,/doctor-shared/); assert.match(b,/tim_a1_scope_error|tim_audit51_lecture_visible/);
  assert.ok(!b.includes("uploaded_by_email"),n+" email"); assert.ok(!b.includes("uploaded_by_job_number"),n+" job");
  assert.ok(!/delete from public\.tim_lecture_files/.test(b),n+" hard delete");}
});
test("51-sql3 upload: bound assigned+subject never All, shared refused, valid target, stamped",()=>{
 const b=sqlFn("tim_upload_lecture_file");
 assert.match(b,/doctor_card_required|doctor-shared/); assert.match(b,/target_group_required/);
 assert.match(b,/tim_a1_scope_error/); assert.match(b,/p_subject/);
 assert.match(b,/uploaded_by_name, uploaded_by_email, uploaded_by_job_number/);
 assert.ok(sql.includes("tim_upload_lecture_file(\n  p_code text, p_subject text, p_title text, p_doctor text,\n  p_batch text, p_target_date text, p_start_time text, p_file_name text,\n  p_mime text, p_data_base64 text, p_division text, p_target_group text)"),"12-arg wrapper");
});
test("51-sql4 roster overrides staff/bound only, Rep own gender",()=>{
 const b=sqlFn("tim_get_roster_overrides");
 assert.match(b,/tim_fix23_actor23/); assert.match(b,/rep/); assert.match(b,/boys|girls/);
 assert.ok(!/tim_validate_code/.test(b),"shared/student code alone must not pass");
 assert.ok(sql.includes("tim_rep_get_roster_overrides"));
});
test("51-sql5 fx1 unproven hint discloses/stamps nothing",()=>{
 const b=sqlFn("tim_fx1_resolve_actor");
 assert.match(b,/v_hint_proven/); assert.match(b,/auth\.jwt\(\)/);
 assert.match(b,/if v_hint_proven then/);
});
test("51-sql6 replace notice requires can_manage+scope on NEW row",()=>{
 const b=sqlFn("tim_a1_soft_delete_lecture");
 assert.match(b,/p_new_id/); assert.match(b,/tim_a1_can_manage\(v_actor, n\)|tim_a1_can_manage\(v_actor, v_new\)/);
 assert.match(b,/tim_a1_scope_error\(v_actor, v_new_keys/);
 assert.ok(b.indexOf("tim_a1_can_manage")<b.indexOf("tim_a1_notice"),"check before notice");
});
test("51-sql7 B3 email/job identity, unique-name only, clone excludes closed",()=>{
 for(const n of ["tim_b3_doctor_timeline","tim_b3_clone_draft"]){const b=sqlFn(n);
  assert.match(b,/uploaded_by_job_number|saved_by_job|job_number/,n);
  assert.match(b,/v_name_unique|count\(\*\).*doctor/is,n);}
 assert.match(sqlFn("tim_b3_clone_draft"),/tim_fix23_student_gender_scope\(st\.reg_id\) <> ''/);
});
test("51-sql8 B2/B3/B5 feeds exclude soft-deleted/expired",()=>{
 assert.match(sqlFn("tim_b2_rep_today"),/deleted_at is null/);
 assert.match(sqlFn("tim_b2_rep_today"),/48 hours/);
 assert.match(sqlFn("tim_b3_doctor_timeline"),/deleted_at is null/);
 const w=sqlFn("tim_b5_watchtower"); assert.match(w,/deleted_at is null/); assert.match(w,/expires_at > now\(\)/);
});
test("51-sql9 #50 safe casts, error-log shared refused+cap, fav cap 200",()=>{
 const p=sqlFn("tim_c1_prefs_set"); assert.ok(!/::int|::boolean/.test(p.replace(/--.*$/gm,"")),"no throwing casts");
 assert.match(p,/jsonb_typeof/);
 const e=sqlFn("tim_c5_error_log"); assert.match(e,/doctor-shared/); assert.match(e,/count\(\*\)|limit|cap/i);
 assert.match(sqlFn("tim_c3_fav_toggle"),/200/);
});
test("51-sql10 B4 archive delete non-empty email, save cap",()=>{
 const d=sqlFn("tim_b4_archive_delete"); assert.match(d,/created_by_email.*<> ''|btrim\(coalesce\(a\.created_by_email/);
 assert.match(sqlFn("tim_b4_archive_save"),/archive_full|count\(\*\)/);
});
test("51-sql11 a1 helpers revoked + bogus verification",()=>{
 assert.match(sql,/revoke execute on function public\.tim_a1_can_manage\(jsonb, public\.tim_lecture_files\)\s+from public, anon, authenticated/);
 assert.match(sql,/revoke execute on function public\.tim_a1_row_json\(public\.tim_lecture_files\)\s+from public, anon, authenticated/);
 assert.match(sql,/bogus-dummy-code/); assert.match(sql,/null/);
});
test("51-A XSS escapes",()=>{
 assert.ok(html.includes("escapeHtml(_backupAt24")); assert.ok(html.includes("escapeHtml(snap.at"));
 assert.ok(!html.includes('data-timann-del84="${a.id}"')); assert.ok(!html.includes('data-coord-ann-del="${an.id}"'));
 assert.ok(html.includes('data-timann-del84="${escapeHtml(a.id)}"'));
});
test("51-B bundle caches keyed/reset on identity+scope, role switch, logout",()=>{
 assert.match(html,/function timAudit51IdentityKey\(\)/);
 assert.match(html,/function timAudit51ResetBundleCaches\(/);
 for(const s of ["timB1State","timB2State","timB3State","timB4State","timB5State","timCState"])
   assert.ok(fn("timAudit51ResetBundleCaches").includes(s),s);
 assert.match(fn("timGoogleFullSignOut"),/timAudit51ResetBundleCaches/);
 assert.match(fn("renderApp"),/timAudit51IdentityKey|timAudit51CheckIdentity/);
});
test("51-C B4 export only shared/saved success",()=>{
 const b=fn("timB4Export"); assert.match(b,/shared|saved-bridge/); assert.match(b,/started/);
 assert.ok(!/how === "cancelled"[\s\S]{0,200}✅ صُدّرت/.test(b));
});
test("51-D prefs load+apply boot, notif gate, fav cloud reconcile",()=>{
 assert.match(html,/tim_c1_prefs_get/); assert.match(html,/function timC1LoadCloud51/);
 assert.match(fn("timCBind"),/timC1LoadCloud51|timC1Prefs\(\)/);
 assert.match(html,/function timC1NotifAllowed51\(/);
 assert.match(html,/timC1NotifAllowed51\("announcement"\)|timC1NotifAllowed51\('announcement'\)/);
});
test("51-E honest toasts",()=>{
 assert.match(html,/stu-auto-dist-btn[\s\S]{0,900}timStudentsSyncToast/);
 assert.ok(!html.includes('showToast("تمت إضافة المادة.", "success")'));
 assert.match(html,/as-add-form[\s\S]{0,2600}على هذا الجهاز فقط|as-add-form[\s\S]{0,2600}لم يُنشر/);
 assert.match(fn("timLedgerInlineRowActivate"),/timLedgerToastAfterPublish|timLedgerCloudPublishNow/);
 assert.match(html,/function timDpPlanValid51\(/);
 assert.match(fn("bindDoctorPlansCloudEvents"),/timDpPlanValid51|newPlan|beforeIds/);
});
test("51-F divergence button wired",()=>{
 assert.match(html,/function bindDoctorDivergence23\(\)/);
 assert.match(fn("bindDoctorDivergence23"),/timFix23DoctorDivergenceFetch23/);
 assert.match(fn("bindDoctorDivergence23"),/escapeHtml/);
});
test("51-G B3 clone reread+Yemen date, B5 retry, B4 refresh/draft/confirm",()=>{
 assert.match(fn("timB3DraftSave"),/timB3CloneFetch|tim_b3_clone_draft/);
 assert.match(html,/Asia\/Aden/); assert.match(fn("timB3DoctorInner"),/timB3Today51|Asia\/Aden/);
 const m=fn("timB5MarkSeen"); assert.ok(m.indexOf("markedSig = sig")>m.indexOf("timLfRpc"),"sig only after ok");
 assert.match(html,/tim-b4-arch-refresh/); assert.match(html,/archDraft/);
 assert.match(html,/openModal\("🗑️ حذف تقرير|confirm.*archive|حذف التقرير المؤرشف/);
 assert.match(fn("timB4ArchiveInner"),/archFetching|جارٍ/);
});
test("51-H help/search all roles, clickable, recent written, font debounce",()=>{
 assert.match(html,/timC4HelpHtml\(\)/);
 const r=html.slice(html.indexOf("function renderApp()"));
 assert.match(r,/doctor-portal[\s\S]{0,400}timC4HelpHtml/);
 assert.match(fn("timC4HelpHtml"),/data-tim-c4-open/);
 assert.match(html,/tim_c3_recent_v1[\s\S]{0,400}setItem|setItem\("tim_c3_recent_v1"/);
 assert.match(fn("timCBind"),/debounce|setTimeout[\s\S]{0,200}timC1Sync|fontTimer/);
});
test("51-I icons PNG, vercelignore, SW tolerant+ok-only, no-cache",()=>{
 for(const f of ["icon-192.png","icon-512.png"]){const b=fs.readFileSync(path.join(R,f));
  assert.deepEqual([...b.slice(0,8)],[137,80,78,71,13,10,26,10],f);}
 const vi=fs.readFileSync(path.join(R,".vercelignore"),"utf8");
 for(const s of ["*.sql","*.test.js","*.md","TrustInMed.html"])assert.ok(vi.includes(s),s);
 assert.match(sw,/res\.ok/); assert.match(sw,/Promise\.allSettled\(ASSETS|ASSETS\.map/);
 assert.ok(!/c\.addAll\(ASSETS\)/.test(sw));
 assert.match(vercel,/no-cache/); assert.match(vercel,/sw\.js/); assert.match(vercel,/index\.html/);
});
test("51-J SRI eval fail-closed",()=>{
 const b=fn("timA3VerifyTextHash"); assert.ok(!/return null/.test(b)); assert.match(b,/return false/);
 assert.ok(!/!== false\) text = c/.test(html)); assert.ok(!/okCached !== false/.test(html));
 assert.ok(!/okHash === false/.test(html));
});
test("51-W package test + CI + README",()=>{
 assert.match(pkg.scripts.test,/rep-\*\.test\.js/);
 const ci=fs.readFileSync(path.join(R,".github/workflows/test.yml"),"utf8");
 assert.match(ci,/npm test|node --test/); assert.match(ci,/actions\/checkout/);
 const rd=fs.readFileSync(path.join(R,"README.md"),"utf8");
 assert.match(rd,/npm test/); assert.match(rd,/SQL #51|tim_audit51/);
});
test("51 build ids match",()=>{
 const build=html.match(/TIM_BUILD_ID = "([0-9a-f]{12})"/)[1];
 assert.ok(sw.includes("TIM_SW_BUILD = '"+build+"'"));
});
