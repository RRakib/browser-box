// Login check for the browser box.
// Reads session cookies in the running Chrome (no page visits, so no activity the
// sites could flag) and sends an ntfy alert when a site has logged out or Chrome is down.
//
//   node check-logins.mjs            run once (exit 0 ok, 1 logged out, 2 Chrome down)
//   node check-logins.mjs --daemon   run every day at CHECK_AT (HH:MM, in TZ)
//   add --no-push to print without sending an alert
//
// Settings (environment):
//   LOGIN_CHECKS  Name=domain:cookie pairs, comma separated, e.g.
//                 "X=x.com:auth_token,Facebook=facebook.com:c_user,LinkedIn=linkedin.com:li_at"
//                 Empty: only checks that Chrome is up.
//   CHECK_AT      daily time, default 18:00; "off" disables the daily run
//   TZ            time zone for CHECK_AT, e.g. Asia/Kuala_Lumpur
//   NTFY_URL      e.g. https://ntfy.sh/my-secret-topic (empty: log only)
//   NTFY_TOKEN    optional access token for a protected ntfy server
//   BOX_NAME      label used in alert titles
//   SCREEN_URL    link opened when the alert is tapped (set by the entrypoint)
import { createRequire } from 'node:module';

const require = createRequire('/opt/box/app/package.json');
const { chromium } = require('playwright-core');

const CDP = process.env.CDP_URL || 'http://127.0.0.1:9222';
const NAME = process.env.BOX_NAME ? `Browser box ${process.env.BOX_NAME}` : 'Browser box';
const args = new Set(process.argv.slice(2));

export function parseChecks(spec = '') {
  return spec.split(',').map(s => s.trim()).filter(Boolean).map(item => {
    const m = item.match(/^([^=]+)=([^:]+):(.+)$/);
    if (!m) throw new Error(`LOGIN_CHECKS entry "${item}" should look like Name=domain:cookie`);
    return { name: m[1].trim(), domain: m[2].trim().replace(/^\./, ''), cookie: m[3].trim() };
  });
}

async function notify(title, message) {
  console.log(`[login-check] ${title}: ${message}`);
  const url = process.env.NTFY_URL;
  if (!url || args.has('--no-push')) return;
  const headers = { Title: title, Priority: 'high', Tags: 'warning' };
  if (process.env.SCREEN_URL) headers.Click = process.env.SCREEN_URL;
  if (process.env.NTFY_TOKEN) headers.Authorization = `Bearer ${process.env.NTFY_TOKEN}`;
  try {
    const res = await fetch(url, { method: 'POST', body: message, headers });
    if (!res.ok) console.error(`[login-check] ntfy answered ${res.status}`);
  } catch (e) {
    console.error('[login-check] ntfy push failed:', e.message);
  }
}

export async function checkOnce() {
  const checks = parseChecks(process.env.LOGIN_CHECKS);
  let browser;
  try {
    browser = await chromium.connectOverCDP(CDP, { timeout: 20000 });
  } catch {
    await notify(`${NAME}: Chrome is down`, 'Chrome is not answering. Restart the box (container or pod).');
    return 2;
  }
  try {
    const context = browser.contexts()[0];
    const cookies = context ? await context.cookies() : [];
    const now = Date.now() / 1000;
    const missing = [];
    for (const c of checks) {
      const hit = cookies.find(k => k.name === c.cookie &&
        (k.domain.replace(/^\./, '') === c.domain || k.domain.endsWith('.' + c.domain)));
      const ok = !!(hit && hit.value && (hit.expires === -1 || hit.expires > now));
      console.log(`[login-check] ${c.name}: ${ok ? 'logged in' : 'NOT logged in'}`);
      if (!ok) missing.push(c.name);
    }
    if (!checks.length) console.log('[login-check] Chrome is up (no LOGIN_CHECKS set)');
    if (missing.length) {
      await notify(`${NAME}: login needed`,
        `${missing.join(', ')} ${missing.length > 1 ? 'are' : 'is'} logged out. Open the remote screen and log in again.`);
      return 1;
    }
    return 0;
  } finally {
    // For a CDP connection this only disconnects; Chrome keeps running for the agents.
    await browser.close().catch(() => {});
  }
}

function localHHMM() {
  return new Intl.DateTimeFormat('en-GB', { hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).format(new Date());
}
function localDay() {
  return new Intl.DateTimeFormat('en-CA').format(new Date());
}

async function daemon() {
  const at = (process.env.CHECK_AT || '18:00').trim();
  if (at.toLowerCase() === 'off') {
    console.log('[login-check] daily check disabled (CHECK_AT=off)');
    await new Promise(() => {});
  }
  if (!/^([01]\d|2[0-3]):[0-5]\d$/.test(at)) throw new Error(`CHECK_AT "${at}" should be HH:MM`);
  parseChecks(process.env.LOGIN_CHECKS); // fail fast on a bad spec
  console.log(`[login-check] daily at ${at} (${process.env.TZ || 'UTC'})`);
  let lastRun = '';
  for (;;) {
    if (localHHMM() === at && lastRun !== localDay()) {
      lastRun = localDay();
      try { await checkOnce(); } catch (e) { await notify(`${NAME}: login check failed`, String(e?.message || e)); }
    }
    await new Promise(r => setTimeout(r, 20000));
  }
}

if (import.meta.url === `file://${process.argv[1]}`) {
  if (args.has('--daemon')) {
    daemon().catch(e => { console.error('[login-check]', e.message); process.exit(3); });
  } else {
    checkOnce().then(code => process.exit(code))
      .catch(async e => { await notify(`${NAME}: login check failed`, String(e?.message || e)); process.exit(3); });
  }
}
