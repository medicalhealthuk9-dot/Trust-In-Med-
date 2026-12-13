// Bundle 67 Web Push config/send endpoint (Vercel Function).
// Activation: set VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY, VAPID_SUBJECT
// in Vercel env (never in repo). Until then: honest not_configured.
// Sending uses web-push protocol via fetch + VAPID JWT is delegated
// to a future sender once keys exist; config endpoint is live now.
module.exports = async (req, res) => {
  const pub = process.env.VAPID_PUBLIC_KEY || '';
  const priv = process.env.VAPID_PRIVATE_KEY || '';
  res.setHeader('Cache-Control', 'no-store');
  if (req.method === 'GET') {
    return res.status(200).json({ ok: true, configured: !!(pub && priv), publicKey: pub || null, error: pub && priv ? null : 'not_configured' });
  }
  if (!pub || !priv) return res.status(503).json({ ok: false, error: 'not_configured' });
  return res.status(501).json({ ok: false, error: 'sender_not_enabled' });
};
