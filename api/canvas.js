// Fetches a calendar feed (Canvas, Google Calendar, Apple/iCloud, Outlook or any .ics link) for maxi,
// because those sites don't let web pages read their feeds directly (CORS).
// Only calendar-shaped links are allowed, and only VCALENDAR text is ever returned, so this isn't an open proxy.
// The link is sent in the request body (not the URL) so private feed tokens stay out of logs.
const MAX = 5 * 1024 * 1024;

function check(raw) {
  let u;
  try { u = new URL(String(raw || '').trim().replace(/^webcals?:\/\//i, 'https://')); } catch (e) { return null; }
  if (u.protocol !== 'https:' || u.username || u.password || u.port) return null;
  const h = u.hostname.toLowerCase();
  // no bare IPs or local names
  if (!h.includes('.') || /^[\d.]+$/.test(h) || h.includes(':') || /(^|\.)(localhost|local|internal|localdomain)$/.test(h)) return null;
  const p = u.pathname;
  if (/^\/feeds\/calendars\/[A-Za-z0-9_-]+\.ics$/.test(p)) return u; // Canvas (*.instructure.com or a school's own domain)
  if (h === 'calendar.google.com' && /^\/calendar\/ical\//.test(p)) return u; // Google Calendar
  if (/(^|\.)icloud\.com$/.test(h) && /^\/published\//.test(p)) return u; // Apple Calendar public link
  if (/\.ics$/i.test(p)) return u; // Outlook and any other .ics link
  return null;
}

module.exports = async (req, res) => {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'POST, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type');
  res.setHeader('Cache-Control', 'no-store');
  if (req.method === 'OPTIONS') return res.status(204).end();
  if (req.method !== 'POST') return res.status(405).json({ error: 'Use POST' });
  let body = req.body;
  if (body && typeof body === 'object' && !Buffer.isBuffer(body)) body = body.url;
  else if (Buffer.isBuffer(body)) body = body.toString('utf8');
  const u = check(body);
  if (!u) return res.status(400).json({ error: 'That is not a calendar link.' });
  try {
    const ctl = new AbortController();
    const timer = setTimeout(() => ctl.abort(), 15000);
    const r = await fetch(u, { signal: ctl.signal, redirect: 'follow', headers: { Accept: 'text/calendar' } });
    clearTimeout(timer);
    if (new URL(r.url).protocol !== 'https:') return res.status(502).json({ error: 'The calendar sent an unexpected answer.' });
    if (!r.ok) return res.status(502).json({ error: 'The calendar answered ' + r.status, status: r.status });
    const len = +r.headers.get('content-length') || 0;
    if (len > MAX) return res.status(413).json({ error: 'That calendar is too big.' });
    const t = await r.text();
    if (t.length > MAX) return res.status(413).json({ error: 'That calendar is too big.' });
    if (!/^\s*BEGIN:VCALENDAR/.test(t)) return res.status(502).json({ error: 'That link did not return a calendar.' });
    res.setHeader('Content-Type', 'text/calendar; charset=utf-8');
    return res.status(200).send(t);
  } catch (e) {
    return res.status(504).json({ error: 'Could not reach that calendar.' });
  }
};
