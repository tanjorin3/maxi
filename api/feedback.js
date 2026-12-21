// Takes a "Send feedback" message from maxi: saves it in Supabase (table feedback, via send_feedback(),
// which also limits each person to 5 an hour and 20 a day), then emails it to the owner through Resend.
// Only signed-in maxi users can send. Needs RESEND_API_KEY and FEEDBACK_TO in the Vercel project's
// environment variables. Without them feedback is still saved; it just isn't emailed.
const SB_URL = 'https://bhuiqfgqppynxzcxmskz.supabase.co';
const SB_KEY = 'sb_publishable_NlvW_u9Ot91Pb71HV7K0aA_9h3h7GVT'; // public key, same as in index.html
const FROM = 'maxi feedback <hello@mail.maxicalendar.com>';
const KINDS = { problem: 'Problem', question: 'Question', comment: 'Comment' };

async function signedInUser(auth) {
  const r = await fetch(SB_URL + '/auth/v1/user', { headers: { apikey: SB_KEY, Authorization: auth } });
  if (!r.ok) return null;
  const u = await r.json();
  return u && u.id ? u : null;
}

const clean = (s, n) => String(s || '').replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/g, '').trim().slice(0, n);

// The iPhone/iPad app (Capacitor) runs the page from capacitor://localhost, so it may call this from there too.
const APP_ORIGIN = 'capacitor://localhost';

module.exports = async (req, res) => {
  res.setHeader('Cache-Control', 'no-store');
  if (req.headers.origin === APP_ORIGIN) {
    res.setHeader('Access-Control-Allow-Origin', APP_ORIGIN);
    res.setHeader('Vary', 'Origin');
    res.setHeader('Access-Control-Allow-Methods', 'POST, OPTIONS');
    res.setHeader('Access-Control-Allow-Headers', 'Authorization, Content-Type');
    res.setHeader('Access-Control-Max-Age', '600');
  }
  if (req.method === 'OPTIONS') return res.status(204).end();
  if (req.method !== 'POST') return res.status(405).json({ error: 'Use POST' });
  const auth = String(req.headers.authorization || '');
  if (!/^Bearer \S+$/.test(auth)) return res.status(401).json({ error: 'sign_in' });
  let user = null;
  try { user = await signedInUser(auth); } catch (e) {}
  if (!user) return res.status(401).json({ error: 'sign_in' });

  let b = req.body;
  if (typeof b === 'string') { try { b = JSON.parse(b || '{}'); } catch (e) { b = {}; } }
  b = b || {};
  const kind = KINDS[b.kind] ? b.kind : 'comment';
  const message = clean(b.message, 4000);
  if (!message) return res.status(400).json({ error: 'empty' });
  const share = b.share !== false;
  // the email comes from the sign-in, never from the page, so nobody can send as someone else
  const email = share ? clean(user.email, 320) : null;
  const device = share ? clean(b.device, 300) : null;
  const version = share ? clean(b.version, 40) : null;

  let saved;
  try {
    const r = await fetch(SB_URL + '/rest/v1/rpc/send_feedback', {
      method: 'POST',
      headers: { apikey: SB_KEY, Authorization: auth, 'Content-Type': 'application/json' },
      body: JSON.stringify({ p_kind: kind, p_message: message, p_email: email, p_device: device, p_version: version }),
    });
    if (!r.ok) throw new Error('rpc ' + r.status);
    saved = await r.json();
  } catch (e) { return res.status(502).json({ error: 'failed' }); }
  if (!saved.ok) return res.status(saved.error === 'limit' ? 429 : 401).json({ error: saved.error || 'failed' });

  let emailed = false;
  const key = process.env.RESEND_API_KEY, to = process.env.FEEDBACK_TO;
  if (key && to) {
    const lines = [
      message, '', '---',
      'Type: ' + KINDS[kind],
      'From: ' + (email || 'not shared'),
      'Device: ' + (device || 'not shared'),
      'Maxi version: ' + (version || 'not shared'),
      'Feedback #' + saved.id + ' (saved in Supabase, table feedback)',
    ];
    try {
      const r = await fetch('https://api.resend.com/emails', {
        method: 'POST',
        headers: { Authorization: 'Bearer ' + key, 'Content-Type': 'application/json', 'Idempotency-Key': 'feedback-' + saved.id },
        body: JSON.stringify({
          from: FROM,
          to: to.split(',').map((s) => s.trim()).filter(Boolean),
          subject: 'Maxi ' + KINDS[kind].toLowerCase() + ': ' + message.replace(/\s+/g, ' ').slice(0, 60),
          text: lines.join('\n'),
          ...(email ? { reply_to: email } : {}),
        }),
      });
      emailed = r.ok;
    } catch (e) {}
  }
  return res.status(200).json({ ok: true, emailed });
};
