// Sends one Circles notification to a person's iPhone and iPad through Apple (APNs).
// The database calls this (push_post() in supabase/push.sql) with only a random one-time id. push_claim() trades it for the
// text and the devices, once, so nobody else can send or read anything here. Needs these in the Vercel project's environment
// variables: APNS_KEY (all the text of the .p8 file), APNS_KEY_ID and APNS_TEAM_ID. Without them nothing is sent.
const http2 = require('http2');
const crypto = require('crypto');
const SB_URL = 'https://bhuiqfgqppynxzcxmskz.supabase.co';
const SB_KEY = 'sb_publishable_NlvW_u9Ot91Pb71HV7K0aA_9h3h7GVT'; // public key, same as in index.html
const APP_ID = 'com.maxicalendar.app';
const HOST = process.env.APNS_HOST || 'https://api.push.apple.com'; // TestFlight and the App Store both use this one

const rpc = (fn, body) => fetch(SB_URL + '/rest/v1/rpc/' + fn, {
  method: 'POST', headers: { apikey: SB_KEY, 'Content-Type': 'application/json' }, body: JSON.stringify(body),
});

// The key may be pasted with real line breaks, with "\n" written out, or on one line.
function readKey(raw) {
  const body = String(raw).replace(/\\n/g, '\n').replace(/-----[^-]+-----/g, '').replace(/[\s"]+/g, '');
  return crypto.createPrivateKey({ key: Buffer.from(body, 'base64'), format: 'der', type: 'pkcs8' });
}
let pass = null, passAt = 0; // Apple wants the same pass reused for 20 to 60 minutes
function bearer() {
  if (pass && Date.now() - passAt < 40 * 6e4) return pass;
  const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const iat = Math.floor(Date.now() / 1000);
  const head = b64({ alg: 'ES256', kid: process.env.APNS_KEY_ID.trim() }) + '.' + b64({ iss: process.env.APNS_TEAM_ID.trim(), iat });
  const sig = crypto.sign('sha256', Buffer.from(head), { key: readKey(process.env.APNS_KEY), dsaEncoding: 'ieee-p1363' });
  passAt = Date.now();
  return (pass = head + '.' + sig.toString('base64url'));
}

function sendOne(client, token, payload, auth, same) {
  return new Promise((done) => {
    const q = client.request({
      ':method': 'POST', ':path': '/3/device/' + token, authorization: 'bearer ' + auth,
      'apns-topic': APP_ID, 'apns-push-type': 'alert', 'apns-priority': '10',
      'apns-expiration': String(Math.floor(Date.now() / 1000) + 86400), 'content-type': 'application/json',
      ...(same ? { 'apns-collapse-id': same } : {}), // replaces the earlier one on the phone instead of stacking up
    });
    let status = 0, text = '';
    q.setEncoding('utf8');
    q.setTimeout(8000, () => q.close());
    q.on('response', (h) => { status = h[':status']; });
    q.on('data', (d) => { text += d; });
    q.on('error', () => {});
    q.on('close', () => { let reason = ''; try { reason = JSON.parse(text).reason || ''; } catch (e) {} done({ token, status, reason }); });
    q.end(payload);
  });
}

module.exports = async (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  if (req.method !== 'POST') return res.status(405).json({ error: 'Use POST' });
  let b = req.body;
  if (typeof b === 'string') { try { b = JSON.parse(b || '{}'); } catch (e) { b = {}; } }
  const id = String((b && b.id) || '');
  if (!/^[0-9a-f-]{36}$/.test(id)) return res.status(400).json({ error: 'bad id' });
  if (!process.env.APNS_KEY || !process.env.APNS_KEY_ID || !process.env.APNS_TEAM_ID) return res.status(503).json({ error: 'not set up' });

  let auth;
  try { auth = bearer(); } catch (e) { console.error('push: APNS_KEY could not be read'); return res.status(503).json({ error: 'bad key' }); }
  let job = null;
  try { const r = await rpc('push_claim', { qid: id }); if (r.ok) job = await r.json(); } catch (e) {}
  if (!job || !Array.isArray(job.tokens)) return res.status(404).json({ error: 'nothing to send' });

  const data = job.data || {};
  const payload = (badge) => JSON.stringify({
    aps: { alert: { title: job.title || 'Maxi', body: job.body || '' }, ...(data.q ? {} : { sound: 'default' }), ...(badge ? { badge: job.badge } : {}), 'thread-id': 'circles-' + (data.id || 'friends') },
    go: data.go, id: data.id, day: data.day || undefined,
  });
  const client = http2.connect(HOST);
  client.on('error', () => {});
  const out = await Promise.all(job.tokens.map((t) => sendOne(client, t, payload(Number.isInteger(job.badge) && (job.btokens || []).includes(t)), auth, data.c && String(data.c).slice(0, 64))));
  client.close();
  const gone = out.filter((r) => r.status === 410 || r.reason === 'BadDeviceToken' || r.reason === 'DeviceTokenNotForTopic').map((r) => r.token);
  if (gone.length) { try { await rpc('push_gone', { qid: id, t: gone }); } catch (e) {} }
  const bad = out.filter((r) => r.status !== 200);
  if (bad.length) console.error('push: ' + bad.map((r) => r.status + ' ' + r.reason).join(', ')); // never the text or the device
  if (bad.some((r) => r.reason === 'ExpiredProviderToken' || r.reason === 'InvalidProviderToken')) pass = null;
  return res.status(200).json({ sent: out.length - bad.length, failed: bad.length });
};
