const test=require('node:test'),assert=require('node:assert'),fs=require('fs');
const app=fs.readFileSync(__dirname+'/tim-app.js','utf8'),sw=fs.readFileSync(__dirname+'/sw.js','utf8'),idx=fs.readFileSync(__dirname+'/index.html','utf8');
const rd=p=>fs.existsSync(__dirname+'/'+p)?fs.readFileSync(__dirname+'/'+p,'utf8'):'';
test('67-1 public portal button removed from linked student page',()=>{assert.ok(!app.includes('tim-general-portal-btn'));assert.ok(!app.includes('🌐 البوابة العامة</button>'));});
test('67-2 lecture window 7 days client',()=>{assert.ok(app.includes('7 * 24 * 60 * 60 * 1000')||app.includes('168 * 3600'));assert.ok(!/48 \* (60|3600)/.test(app));assert.ok(app.includes('7 أيام'));});
test('67-3 SQL60 rewrites 48h server fns excl trends + storage guard + push subs',()=>{const s=rd('tim_bundle67_owner.sql');assert.ok(s.includes("interval ''7 days''"));assert.ok(s.includes('tim64_errors_trends'));assert.ok(s.includes('tim_push_subscriptions67'));assert.ok(s.includes('storage'));assert.ok(/bogus/.test(s));});
test('67-4 web push client+sw+api env-gated honest',()=>{assert.ok(sw.includes("addEventListener('push'"));assert.ok(rd('tim-push67.js').includes('pushManager.subscribe'));assert.ok(rd('api/push.js').includes('VAPID_PRIVATE_KEY'));assert.ok(rd('api/push.js').includes('not_configured'));assert.ok(idx.includes('tim-push67.js'));});
test('67-5 dead-8 stay forbidden labelled',()=>{assert.ok(app.includes('ممنوعة قصدًا')||rd('tim-push67.js').includes('ممنوعة قصدًا'));});
test('67-6 build ids agree app/index/sw',()=>{const b=app.match(/TIM_BUILD_ID = "([0-9a-f]{12})"/)[1];assert.ok(idx.includes(b));assert.ok(sw.includes(b));});
