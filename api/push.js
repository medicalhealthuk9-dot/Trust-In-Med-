// Bundle88 Web Push sender. Private VAPID only in Vercel env.
const webpush = require('web-push');
const SB_URL = process.env.SUPABASE_URL || 'https://jezkxfmrwfebevwrfnal.supabase.co';
const SB_KEY = process.env.SUPABASE_ANON_KEY || 'sb_publishable_NMCB9M85WDGMZ_WMv2T5hw_gQrbUkeQ';
module.exports = async (req, res) => {
  const pub = process.env.VAPID_PUBLIC_KEY || '';
  const priv = process.env.VAPID_PRIVATE_KEY || '';
  const subject = process.env.VAPID_SUBJECT || 'mailto:medicalhealthuk9@gmail.com';
  res.setHeader('Cache-Control', 'no-store');
  if (req.method === 'GET') return res.status(200).json({ ok: true, configured: !!(pub && priv), publicKey: pub || null, error: pub && priv ? null : 'not_configured' });
  if (req.method !== 'POST') return res.status(405).json({ ok: false, error: 'method' });
  if (!pub || !priv) return res.status(503).json({ ok: false, error: 'not_configured' });
  const body = typeof req.body === 'string' ? JSON.parse(req.body || '{}') : (req.body || {});
  const code = String(body.code || '');
  if (!code) return res.status(401).json({ ok: false, error: 'auth_required' });
  const rpc = await fetch(SB_URL + '/rest/v1/rpc/tim_bundle94_push_list94', {
    method: 'POST', headers: { apikey: SB_KEY, Authorization: 'Bearer ' + SB_KEY, 'Content-Type': 'application/json' },
    body: JSON.stringify({ p_code: code, p_scope: String(body.scope||'ALL').slice(0,20) })
  });
  const data = await rpc.json().catch(() => null);
  if (!data || !data.ok) return res.status(403).json({ ok: false, error: (data && data.error) || 'forbidden' });
  webpush.setVapidDetails(subject, pub, priv);
  const payload = JSON.stringify({ title: String(body.title || 'Trust in Med').slice(0, 120), body: String(body.body || 'لديك تحديث جديد').slice(0, 300), url: (/^\/(?!\/)|^\.\//.test(String(body.url||'./'))?String(body.url).slice(0,300):'./') });
  let sent = 0, failed = 0;
  await Promise.all((data.items || []).slice(0, 500).map(async (s) => {
    try { await webpush.sendNotification(s.subscription, payload); sent++; } catch (e) { failed++; }
  }));
  return res.status(200).json({ ok: true, sent, failed, total: (data.items || []).length });
};
