// Takes a Circles report from maxi (a person, or something they shared): saves it in Supabase through
// report_make() (signed-in users only, 30 a day, keeps a copy of what was reported), then emails the owner
// through Resend so it can be looked at within a day. The owner reviews and acts on reports at /stats.
// Needs RESEND_API_KEY and FEEDBACK_TO in Vercel; without them the report is still saved.
const SB_URL = 'https://bhuiqfgqppynxzcxmskz.supabase.co';
const SB_KEY = 'sb_publishable_NlvW_u9Ot91Pb71HV7K0aA_9h3h7GVT'; // public key, same as in index.html
const FROM = 'maxi reports <hello@mail.maxicalendar.com>';
const REASONS = { spam: 'Spam', harassment: 'Bullying or harassment', hate: 'Hate', sexual: 'Sexual content', violence: 'Violence or threats', impersonation: 'Pretending to be someone', other: 'Something else' };
const APP_ORIGIN = 'capacitor://localhost';
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const clean = (s, n) => String(s || '').replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/g, '').trim().slice(0, n);
const id = (v) => (UUID.test(String(v || '')) ? String(v) : null);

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

  let b = req.body;
  if (typeof b === 'string') { try { b = JSON.parse(b || '{}'); } catch (e) { b = {}; } }
  b = b || {};
  const reason = REASONS[b.reason] ? b.reason : 'other';
  const args = { target: id(b.target), sid: id(b.sid), gsid: id(b.gsid), reason, note: clean(b.note, 500) || null };
  if (!args.target && !args.sid && !args.gsid) return res.status(400).json({ error: 'bad' });

  // report_make checks the sign-in itself (it runs as the person sending the report)
  let saved;
  try {
    const r = await fetch(SB_URL + '/rest/v1/rpc/report_make', {
      method: 'POST',
      headers: { apikey: SB_KEY, Authorization: auth, 'Content-Type': 'application/json' },
      body: JSON.stringify(args),
    });
    if (!r.ok) return res.status(r.status === 401 ? 401 : 400).json({ error: (await r.text()).includes('too many') ? 'limit' : 'failed' });
    saved = await r.json();
  } catch (e) { return res.status(502).json({ error: 'failed' }); }

  let emailed = false;
  const key = process.env.RESEND_API_KEY, to = process.env.FEEDBACK_TO;
  if (key && to && saved && saved.id) {
    const lines = [
      'Someone reported ' + (saved.handle ? '@' + saved.handle : 'an account') + ' in Circles.',
      'Reason: ' + REASONS[reason],
      saved.title ? 'Shared item: ' + saved.title : 'About the person (no shared item)',
      args.note ? 'Their note: ' + args.note : '',
      '',
      'Review it and choose Dismiss, Remove item or Ban at https://www.maxicalendar.com/stats#reports',
      'Report #' + saved.id + ' (Supabase table reports)',
    ].filter((l) => l !== null);
    try {
      const r = await fetch('https://api.resend.com/emails', {
        method: 'POST',
        headers: { Authorization: 'Bearer ' + key, 'Content-Type': 'application/json', 'Idempotency-Key': 'report-' + saved.id },
        body: JSON.stringify({
          from: FROM,
          to: to.split(',').map((s) => s.trim()).filter(Boolean),
          subject: 'Maxi report: ' + REASONS[reason] + (saved.handle ? ' (@' + saved.handle + ')' : ''),
          text: lines.join('\n'),
        }),
      });
      emailed = r.ok;
    } catch (e) {}
  }
  return res.status(200).json({ ok: true, id: saved.id, emailed });
};
