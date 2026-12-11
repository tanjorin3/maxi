// Fetches a calendar feed (Canvas, Google Calendar, Apple/iCloud, Outlook or any .ics link) for maxi,
// because those sites don't let web pages read their feeds directly (CORS).
// Only calendar-shaped links are allowed, and only VCALENDAR text is ever returned, so this isn't an open proxy.
// The link is sent in the request body (not the URL) so private feed tokens stay out of logs.
const dns = require('dns').promises;
const net = require('net');
const MAX = 5 * 1024 * 1024;

// Refuse any address inside a private, local or cloud-internal network, so a link (or a redirect, or a DNS
// name pointed at one) can never make this function read something that isn't on the public internet.
function privateIp(ip) {
  if (net.isIPv4(ip)) {
    const [a, b] = ip.split('.').map(Number);
    return a === 0 || a === 10 || a === 127 || a >= 224 || (a === 100 && b >= 64 && b <= 127) || (a === 169 && b === 254) ||
      (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168) || (a === 192 && b === 0) || (a === 198 && (b === 18 || b === 19));
  }
  const v = ip.toLowerCase();
  if (v.startsWith('::ffff:')) return privateIp(v.slice(7));
  return v === '::' || v === '::1' || /^f[cd]/.test(v) || /^fe[89ab]/.test(v) || v.startsWith('ff');
}
async function publicHost(h) {
  try {
    const all = await dns.lookup(h, { all: true, verbatim: true });
    return all.length > 0 && !all.some((x) => privateIp(x.address));
  } catch (e) { return false; }
}
function safeUrl(raw, base) {
  let u;
  try { u = new URL(raw, base); } catch (e) { return null; }
  if (u.protocol !== 'https:' || u.username || u.password || u.port) return null;
  const h = u.hostname.toLowerCase();
  if (!h.includes('.') || /^[\d.]+$/.test(h) || h.includes(':') || h.startsWith('[') || /(^|\.)(localhost|local|internal|localdomain)$/.test(h)) return null;
  return u;
}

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
    // Follow redirects by hand (at most 5), checking every hop the same way as the first link.
    let r, at = u;
    for (let hop = 0; ; hop++) {
      if (!at || !(await publicHost(at.hostname))) { clearTimeout(timer); return res.status(400).json({ error: 'That is not a calendar link.' }); }
      r = await fetch(at, { signal: ctl.signal, redirect: 'manual', headers: { Accept: 'text/calendar' } });
      if (r.status < 300 || r.status > 399) break;
      if (hop >= 5) { clearTimeout(timer); return res.status(502).json({ error: 'The calendar sent an unexpected answer.' }); }
      at = safeUrl(r.headers.get('location') || '', at);
    }
    clearTimeout(timer);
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
