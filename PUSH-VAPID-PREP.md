# Push activation prep (honest)
Generate VAPID pair locally (never commit private key):
`npx web-push generate-vapid-keys`
Set in Vercel env (owner approval): VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY, VAPID_SUBJECT=mailto:...
Then wire sender in api/push.js (currently 501 sender_not_enabled) + test subscribe on device.
Until then button honestly says not configured. No keys generated/stored in repo.
