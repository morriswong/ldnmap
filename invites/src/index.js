// CanPark's TestFlight invites: a Cloudflare Worker, no dependencies.
//
//   GET  /config  → { open, siteKey }: whether invites are open, and the Turnstile key to draw
//   POST /invite  {"email": "…", "token": "<Turnstile>"} → { ok: true, result: "invited" }
//
// Someone types their email on freeparkldn.pages.dev/beta. This adds them to the app's external
// TestFlight group through the App Store Connect API, and Apple emails them the invite. Nothing is
// kept here: Apple holds the tester list, and an address is never logged. Adapted from JTBF's
// betaInvite.ts (jtbf-jobs-api).
//
// Against abuse, since every accepted address makes Apple send an email:
//   - Turnstile, checked here, and tied to this form by its action.
//   - 5 tries a minute per visitor (a Rate Limiting binding, so a Worker: Pages Functions lack it).
//   - A new address and a known one get the same answer, so the form can't tell who is a tester.
//   - BETA_TESTER_CAP: the group stops growing at this size.
//   - Anything missing from the settings means closed (503), never a false "sent".

const ASC = 'https://api.appstoreconnect.apple.com';
const SITEVERIFY = 'https://challenges.cloudflare.com/turnstile/v0/siteverify';
const DEFAULT_CAP = 200;
export const TURNSTILE_ACTION = 'canpark-beta';   // the same in beta.html

const NEEDED = ['ASC_KEY_ID', 'ASC_ISSUER_ID', 'ASC_PRIVATE_KEY', 'ASC_APP_ID', 'BETA_GROUP_NAME',
  'TURNSTILE_SECRET', 'TURNSTILE_SITE_KEY', 'BETA_INVITE_LIMITER'];
const isOpen = env => NEEDED.every(k => env[k]);

const CORS = {
  'access-control-allow-origin': '*',   // Turnstile's tokens only come from the sites its key is for
  'access-control-allow-methods': 'GET, POST, OPTIONS',
  'access-control-allow-headers': 'content-type'
};

function json(body, status) {
  return new Response(JSON.stringify(body), {
    status: status || 200,
    headers: { ...CORS, 'content-type': 'application/json', 'cache-control': 'no-store' }
  });
}

// --- The request --------------------------------------------------------------

const EMAIL_RE = /^[^\s@<>()[\]\\,;:"]+@[^\s@<>()[\]\\,;:"]+\.[^\s@<>()[\]\\,;:"]{2,}$/;

// → { email, token }, or { error } in words for the page.
export function parseInvite(text) {
  if (text.length > 4096) return { error: 'That’s too long.' };
  let body = null;
  try { body = JSON.parse(text); } catch (e) { /* answered below */ }
  if (!body || typeof body !== 'object') return { error: 'Send JSON with an email and a token.' };
  const email = typeof body.email === 'string' ? body.email.trim().toLowerCase() : '';
  if (!email) return { error: 'Enter your email address.' };
  if (email.length > 254 || !EMAIL_RE.test(email)) return { error: 'That doesn’t look like an email address.' };
  if (typeof body.token !== 'string' || !body.token || body.token.length > 2048) {
    return { error: 'Please complete the check above the button.' };
  }
  return { email, token: body.token };
}

async function passedTurnstile(f, secret, token, ip) {
  const form = new FormData();
  form.append('secret', secret);
  form.append('response', token);
  if (ip) form.append('remoteip', ip);
  try {
    const out = await (await f(SITEVERIFY, { method: 'POST', body: form })).json();
    return out.success === true && out.action === TURNSTILE_ACTION;
  } catch (err) {
    console.log('invite: Turnstile didn’t answer:', err instanceof Error ? err.message : String(err));
    return false;
  }
}

// --- App Store Connect ----------------------------------------------------------

function b64url(bytes) {
  let s = '';
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}
const b64urlJson = obj => b64url(new TextEncoder().encode(JSON.stringify(obj)));

// The .p8 file's bytes; also takes one pasted with "\n" written out.
export function pemToPkcs8(pem) {
  const body = pem.replace(/\\n/g, '\n').replace(/-----(BEGIN|END) [A-Z ]+-----/g, '').replace(/\s+/g, '');
  return Uint8Array.from(atob(body), c => c.charCodeAt(0));
}

export async function ascToken(env, now = Math.floor(Date.now() / 1000)) {
  const key = await crypto.subtle.importKey('pkcs8', pemToPkcs8(env.ASC_PRIVATE_KEY),
    { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  // Apple refuses a token that lasts over 20 minutes.
  const input = b64urlJson({ alg: 'ES256', kid: env.ASC_KEY_ID, typ: 'JWT' }) + '.'
    + b64urlJson({ iss: env.ASC_ISSUER_ID, iat: now, exp: now + 15 * 60, aud: 'appstoreconnect-v1' });
  const sig = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, new TextEncoder().encode(input));
  return input + '.' + b64url(new Uint8Array(sig));
}

// Apple's failures, by step and status only: its error text repeats the address.
class AppleError extends Error {}

function client(f, token) {
  return async (path, body) => {
    const res = await f(ASC + path, {
      method: body ? 'POST' : 'GET',
      headers: { authorization: 'Bearer ' + token, ...(body && { 'content-type': 'application/json' }) },
      body: body && JSON.stringify(body)
    });
    let data = null;
    try { data = JSON.parse(await res.text()); } catch (e) { /* some answers are empty */ }
    return { status: res.status, data };
  };
}

async function findGroup(asc, env) {
  const r = await asc('/v1/apps/' + encodeURIComponent(env.ASC_APP_ID) + '/betaGroups?limit=200&fields[betaGroups]=name,isInternalGroup');
  if (r.status !== 200) throw new AppleError('list groups: HTTP ' + r.status);
  const group = (r.data?.data ?? []).find(g => g.attributes?.name === env.BETA_GROUP_NAME && g.attributes?.isInternalGroup === false);
  if (!group) throw new AppleError('no external group called ' + env.BETA_GROUP_NAME);
  return group.id;
}

async function testerCount(asc, groupId) {
  const r = await asc('/v1/betaGroups/' + groupId + '/relationships/betaTesters?limit=200');
  if (r.status !== 200) throw new AppleError('count testers: HTTP ' + r.status);
  return r.data?.meta?.paging?.total ?? (r.data?.data ?? []).length;
}

// Apple already has this address: a CanPark tester asking again, or a tester of another app on the
// same Apple team. An address can have several records, so take the first that joins the group.
async function reinvite(asc, appId, groupId, email) {
  const found = await asc('/v1/betaTesters?filter[email]=' + encodeURIComponent(email) + '&limit=10');
  let last = 'lookup HTTP ' + found.status;
  for (const { id } of found.data?.data ?? []) {
    const add = await asc('/v1/betaGroups/' + groupId + '/relationships/betaTesters', { data: [{ type: 'betaTesters', id }] });
    last = 'join group HTTP ' + add.status;
    if (add.status >= 300) continue;
    const sent = await asc('/v1/betaTesterInvitations', { data: { type: 'betaTesterInvitations', relationships: {
      app: { data: { type: 'apps', id: appId } },
      betaTester: { data: { type: 'betaTesters', id } }
    } } });
    console.log('invite: known tester, invitation HTTP ' + sent.status);
    return;
  }
  console.log('invite: known tester not re-invited, ' + last);
}

// --- Routes ---------------------------------------------------------------------

export async function handleInvite(request, env, f = fetch) {
  if (!isOpen(env)) return json({ error: 'Invites aren’t open yet.' }, 503);

  const ip = request.headers.get('cf-connecting-ip');
  const { success } = await env.BETA_INVITE_LIMITER.limit({ key: 'invite:' + (ip || 'unknown') });
  if (!success) return json({ error: 'Too many tries. Wait a minute and try again.' }, 429);

  const { email, token, error } = parseInvite(await request.text());
  if (error) return json({ error }, 400);
  if (!await passedTurnstile(f, env.TURNSTILE_SECRET, token, ip)) {
    return json({ error: 'The check didn’t pass. Reload the page and try again.' }, 403);
  }

  try {
    const asc = client(f, await ascToken(env));
    const groupId = await findGroup(asc, env);
    if (await testerCount(asc, groupId) >= (Number(env.BETA_TESTER_CAP) || DEFAULT_CAP)) {
      return json({ ok: false, result: 'full' });
    }
    const made = await asc('/v1/betaTesters', { data: {
      type: 'betaTesters',
      attributes: { email },
      relationships: { betaGroups: { data: [{ type: 'betaGroups', id: groupId }] } }
    } });
    if (made.status === 400 || made.status === 422) {
      return json({ error: 'Apple didn’t accept that email address. Check it and try again.' }, 400);
    }
    if (made.status === 409) await reinvite(asc, env.ASC_APP_ID, groupId, email);
    else if (made.status !== 201) throw new AppleError('add tester: HTTP ' + made.status);
    return json({ ok: true, result: 'invited' });
  } catch (err) {
    console.log('invite failed:', err instanceof AppleError ? err.message : err?.name);
    return json({ error: 'Couldn’t reach Apple just now. Try again in a few minutes.' }, 502);
  }
}

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: CORS });
    if (pathname === '/config' && request.method === 'GET') {
      const open = isOpen(env);
      return json({ open, siteKey: open ? env.TURNSTILE_SITE_KEY : null });
    }
    if (pathname === '/invite' && request.method === 'POST') return handleInvite(request, env);
    return json({ error: 'Not found.' }, 404);
  }
};
