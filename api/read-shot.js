// Reads a schedule screenshot with Claude for maxi on the website (inside Claude, maxi uses Claude directly).
// Only signed-in maxi users can call it: the request must carry their Supabase sign-in token.
// Needs ANTHROPIC_API_KEY set in the Vercel project's environment variables.
const Anthropic = require('@anthropic-ai/sdk');
const AnthropicClient = Anthropic.default || Anthropic;

const SB_URL = 'https://bhuiqfgqppynxzcxmskz.supabase.co';
const SB_KEY = 'sb_publishable_NlvW_u9Ot91Pb71HV7K0aA_9h3h7GVT'; // public key, same as in index.html
const MAX_IMG = 6 * 1024 * 1024; // base64 characters
const TYPES = ['image/jpeg', 'image/png', 'image/webp', 'image/gif'];
const KINDS = {
  work: ['a work schedule', 'shift', 'Barista shift'],
  clin: ['a clinical rotation schedule for a nursing student', 'shift', 'Med-Surg clinical'],
  vol: ['a volunteer shift schedule', 'shift', 'Clinic volunteer'],
  canvas: ['a Canvas LMS calendar, assignment list or course syllabus', 'assignment, quiz, exam and class meeting', 'Care plan #4'],
};
const DAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];

const SCHEMA = {
  type: 'object',
  properties: {
    items: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          date: { type: 'string', description: 'YYYY-MM-DD' },
          start: { type: 'string', description: 'HH:MM, 24-hour' },
          end: { type: 'string', description: 'HH:MM, 24-hour' },
          title: { type: 'string' },
          location: { type: 'string' },
          due: { type: 'boolean' },
        },
        required: ['date', 'start', 'end', 'title', 'location', 'due'],
        additionalProperties: false,
      },
    },
  },
  required: ['items'],
  additionalProperties: false,
};

function prompt(kind, name, today, dm) {
  const [what, things, example] = KINDS[kind];
  const d = new Date(today + 'T12:00:00');
  return `You are reading a screenshot of ${what}. Today is ${DAYS[d.getDay()]} ${today}. Extract every ${things} shown.${name ? ` The schedule may list several people: only include rows for "${name}" (match loosely on first name or initials).` : ''}
Rules: infer the year from today's date (dates within about 6 months of today).${dm ? ' Dates written in numbers are day first (08/12 is 8 December), unless the screenshot itself clearly shows otherwise.' : ''} Use 24-hour HH:MM. If an end time is earlier than the start, the shift runs past midnight; keep the times as shown. ${kind === 'canvas' ? 'For assignments, quizzes and anything that is due, set "due" to true and make end equal to start; if no time is shown use 23:59. For exams with a time, set "due" to true too.' : 'Ignore days off, "OFF", "PTO" and blank cells. Set "due" to false.'}
Title: short, e.g. "${example}"; include the role or unit or course code if shown. Put the store, unit or room in "location" (empty string if none).
If nothing is readable, return an empty items list.`;
}

async function signedInUser(req) {
  const auth = String(req.headers.authorization || '');
  if (!/^Bearer \S+$/.test(auth)) return null;
  const r = await fetch(SB_URL + '/auth/v1/user', { headers: { apikey: SB_KEY, Authorization: auth } });
  if (!r.ok) return null;
  const u = await r.json();
  return u && u.id ? u : null;
}

// Five Claude reads per person per rolling week, counted in Supabase (table shot_uses, functions shots_left/use_shot).
// Only successful reads are counted.
async function rpc(name, auth) {
  const r = await fetch(SB_URL + '/rest/v1/rpc/' + name, { method: 'POST', headers: { apikey: SB_KEY, Authorization: auth, 'Content-Type': 'application/json' }, body: '{}' });
  if (!r.ok) throw new Error('rpc ' + r.status);
  return r.json();
}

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
  if (!process.env.ANTHROPIC_API_KEY) return res.status(503).json({ error: 'not_set_up' });
  let user = null;
  try { user = await signedInUser(req); } catch (e) {}
  if (!user) return res.status(401).json({ error: 'sign_in' });

  let b = req.body;
  if (typeof b === 'string') { try { b = JSON.parse(b || '{}'); } catch (e) { b = {}; } }
  b = b || {};
  const kind = KINDS[b.kind] ? b.kind : 'work';
  const name = String(b.name || '').slice(0, 60);
  const today = /^\d{4}-\d\d-\d\d$/.test(b.today) ? b.today : new Date().toISOString().slice(0, 10);
  const img = String(b.image || '');
  if (!TYPES.includes(b.media_type) || !img || img.length > MAX_IMG || !/^[A-Za-z0-9+/=]+$/.test(img)) {
    return res.status(400).json({ error: 'bad_image' });
  }

  // Check the weekly limit first, but only count a read once Claude has actually read the screenshot,
  // so a failed read never uses one of the person's 5.
  const auth = String(req.headers.authorization);
  let left;
  try { left = await rpc('shots_left', auth); } catch (e) { console.error('read-shot: shots_left failed', e.message); return res.status(502).json({ error: 'failed' }); }
  if (!(left.left > 0)) return res.status(429).json({ error: 'limit', next: left.next || null });

  const content = [
    { type: 'image', source: { type: 'base64', media_type: b.media_type, data: img } },
    { type: 'text', text: prompt(kind, name, today, b.dm === true) },
  ];
  const client = new AnthropicClient({ maxRetries: 1, timeout: 90 * 1000 });
  const ask = (plain) => plain
    // Plain request: no beta features, in case one of them is what failed.
    ? client.messages.create({ model: 'claude-opus-5-5', max_tokens: 16000, output_config: { effort: 'medium', format: { type: 'json_schema', schema: SCHEMA } }, messages: [{ role: 'user', content }] })
    : client.beta.messages.create({
      model: 'claude-opus-5-5',
      max_tokens: 16000,
      betas: ['server-side-fallback-2026-07-01'],
      fallbacks: 'default',
      output_config: { effort: 'medium', format: { type: 'json_schema', schema: SCHEMA } },
      messages: [{ role: 'user', content }],
    });
  const why = (e) => [e && e.status, e && e.error && e.error.error && e.error.error.type, e && e.message].filter(Boolean).join(' ').slice(0, 300);

  let msg;
  try {
    try { msg = await ask(false); } catch (e) {
      if (e instanceof AnthropicClient.RateLimitError || e instanceof AnthropicClient.AuthenticationError) throw e;
      console.error('read-shot: Claude failed, retrying without beta features:', why(e));
      msg = await ask(true);
    }
  } catch (e) {
    console.error('read-shot: Claude failed:', why(e));
    if (e instanceof AnthropicClient.RateLimitError) return res.status(429).json({ error: 'rate_limited' });
    if (e instanceof AnthropicClient.AuthenticationError || e instanceof AnthropicClient.PermissionDeniedError) return res.status(503).json({ error: 'not_set_up' });
    return res.status(502).json({ error: 'failed' });
  }
  if (msg.stop_reason === 'refusal') { console.error('read-shot: refused'); return res.status(422).json({ error: 'refused' }); }
  // Read the last text block (a fallback can leave an earlier, unfinished one), and pull the JSON out of it.
  const texts = msg.content.filter((c) => c.type === 'text').map((c) => c.text);
  let out = null;
  for (const t of texts.reverse()) {
    try { out = JSON.parse(t); break; } catch (e) {
      const m = String(t).match(/\{[\s\S]*\}/);
      if (m) { try { out = JSON.parse(m[0]); break; } catch (e2) {} }
    }
  }
  if (!out) { console.error('read-shot: unreadable reply, stop_reason', msg.stop_reason); return res.status(502).json({ error: 'unreadable' }); }

  let claim = { left: left.left - 1 };
  try { claim = await rpc('use_shot', auth); } catch (e) { console.error('read-shot: use_shot failed', e.message); }
  return res.status(200).json({ items: Array.isArray(out.items) ? out.items : [], left: claim.left });
};
