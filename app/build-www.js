// Copies the website's files into www/, which is what the iPhone/iPad app ships with.
// The app is the same index.html as maxicalendar.com, bundled so it opens with no internet.
const fs = require('fs'), path = require('path');
const root = path.join(__dirname, '..'), out = path.join(__dirname, 'www');
fs.rmSync(out, { recursive: true, force: true });
fs.mkdirSync(path.join(out, 'vendor'), { recursive: true });
const files = ['index.html', 'privacy.html', 'apple-touch-icon.png', 'favicon-48.png', 'favicon-96.png', 'favicon-192.png', 'favicon-512.png', 'favicon.ico'];
for (const f of files) fs.copyFileSync(path.join(root, f), path.join(out, f));
for (const f of fs.readdirSync(path.join(root, 'vendor'))) fs.copyFileSync(path.join(root, 'vendor', f), path.join(out, 'vendor', f));
console.log('www/ ready:', fs.readdirSync(out).join(', '));
