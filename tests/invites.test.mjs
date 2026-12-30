// Tests for CanPark's TestFlight invites: the Worker (invites/src/index.js) and its page (beta.html).
// Run with: npm test. Apple and Turnstile are faked, and the signing key is a throwaway made here.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import worker, { TURNSTILE_ACTION, ascToken, handleInvite, parseInvite, pemToPkcs8 } from '../invites/src/index.js';

const pair = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']);
const PEM = '-----BEGIN PRIVATE KEY-----\n'
  + Buffer.from(await crypto.subtle.exportKey('pkcs8', pair.privateKey)).toString('base64').replace(/(.{64})/g, '$1\n')
  + '\n-----END PRIVATE KEY-----\n';
const ENV = {
  ASC_KEY_ID: 'KEY123', ASC_ISSUER_ID: 'issuer', ASC_PRIVATE_KEY: PEM, ASC_APP_ID: '6853611503',
  BETA_GROUP_NAME: 'Public testers', BETA_TESTER_CAP: '200', TURNSTILE_SECRET: 'ts-secret', TURNSTILE_SITE_KEY: 'ts-site',
  BETA_INVITE_LIMITER: { limit: async () => ({ success: true }) }
};
const GROUPS = [
  { id: 'inside', attributes: { name: 'Public testers', isInternalGroup: true } },
  { id: 'outside', attributes: { name: 'Public testers', isInternalGroup: false } }
];

// Apple and Turnstile. `create` answers a new tester, `known` lists the records a known address has,
// `joins` says which of them the group accepts.
function fake({ turnstile = { success: true, action: TURNSTILE_ACTION }, create = 201, testers = 3, groups = GROUPS, known = ['old'], joins = () => 204 } = {}) {
  const calls = [];
  const f = async (url, init = {}) => {
    const body = typeof init.body === 'string' ? JSON.parse(init.body) : init.body;
    const method = init.method ?? 'GET', path = url.replace('https://api.appstoreconnect.apple.com', '');
    calls.push({ method, path, body, headers: init.headers });
    const reply = (status, data) => new Response(status === 204 ? null : JSON.stringify(data ?? {}), { status });
    if (url.includes('siteverify')) return reply(200, turnstile);
    if (path.includes('/betaGroups?')) return reply(200, { data: groups });
    if (path === '/v1/betaGroups/outside/relationships/betaTesters?limit=200') return reply(200, { data: [], meta: { paging: { total: testers } } });
    if (path === '/v1/betaTesters') return reply(create, { errors: [{ detail: 'sam@example.com' }] });
    if (path.startsWith('/v1/betaTesters?filter')) return reply(200, { data: known.map(id => ({ id })) });
    if (path === '/v1/betaGroups/outside/relationships/betaTesters') return reply(joins(body.data[0].id));
    if (path === '/v1/betaTesterInvitations') return reply(201);
    return reply(404);
  };
  return { f, calls, to: path => calls.filter(c => c.method === 'POST' && c.path === path) };
}
const post = (body, path = '/invite') => new Request('https://invites.test' + path, {
  method: 'POST', headers: { 'cf-connecting-ip': '203.0.113.9' }, body: typeof body === 'string' ? body : JSON.stringify(body)
});
const SAM = { email: ' Sam@Example.com ', token: 'tok' };
const INVITED = { ok: true, result: 'invited' };

test('the address is tidied, and nonsense is refused in plain words', () => {
  assert.deepEqual(parseInvite(JSON.stringify(SAM)), { email: 'sam@example.com', token: 'tok' });
  for (const bad of ['nope', 'null', '[]', '{}', 'x'.repeat(5000)]) assert.ok(parseInvite(bad).error, bad.slice(0, 20));
  for (const email of ['', 'sam', 'a@b', 'a b@c.com', '<a@b.com>', 'a'.repeat(250) + '@x.com', 7]) {
    assert.ok(parseInvite(JSON.stringify({ email, token: 'tok' })).error, String(email).slice(0, 20));
  }
  assert.match(parseInvite(JSON.stringify({ email: 'a@b.com' })).error, /check/);
});

test('Apple’s token is a signed ES256 JWT, 15 minutes long', async () => {
  const [h, p, s] = (await ascToken(ENV, 1800000000)).split('.');
  const read = x => JSON.parse(Buffer.from(x, 'base64url'));
  assert.deepEqual(read(h), { alg: 'ES256', kid: 'KEY123', typ: 'JWT' });
  assert.deepEqual(read(p), { iss: 'issuer', iat: 1800000000, exp: 1800000900, aud: 'appstoreconnect-v1' });
  assert.ok(await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, pair.publicKey, Buffer.from(s, 'base64url'), new TextEncoder().encode(h + '.' + p)));
  assert.deepEqual(pemToPkcs8(PEM.replace(/\n/g, '\\n')), pemToPkcs8(PEM), 'a key pasted with \\n works too');
});

test('a new address joins the external group, not the internal one of the same name', async () => {
  const apple = fake();
  const r = await handleInvite(post(SAM), ENV, apple.f);
  assert.equal(r.status, 200);
  assert.deepEqual(await r.json(), INVITED);
  assert.deepEqual(apple.to('/v1/betaTesters')[0].body.data, {
    type: 'betaTesters', attributes: { email: 'sam@example.com' },
    relationships: { betaGroups: { data: [{ type: 'betaGroups', id: 'outside' }] } }
  });
  assert.ok(apple.calls.some(c => c.path.startsWith('/v1/apps/6853611503/betaGroups')));
});

test('a known address is re-invited, with the same answer as a new one', async () => {
  // Two records for one address (another app on the same Apple team): the second joins.
  const apple = fake({ create: 409, known: ['other-app', 'old'], joins: id => id === 'old' ? 204 : 409 });
  const r = await handleInvite(post(SAM), ENV, apple.f);
  assert.equal(r.status, 200);
  assert.deepEqual(await r.json(), INVITED);
  const sent = apple.to('/v1/betaTesterInvitations');
  assert.equal(sent.length, 1);
  assert.deepEqual(sent[0].body.data.relationships, {
    app: { data: { type: 'apps', id: '6853611503' } }, betaTester: { data: { type: 'betaTesters', id: 'old' } }
  });
  // Even when Apple won't re-invite them: the form never says who is a tester.
  assert.deepEqual(await (await handleInvite(post(SAM), ENV, fake({ create: 409, known: [] }).f)).json(), INVITED);
});

test('a full group takes nobody', async () => {
  const apple = fake({ testers: 200 });
  assert.equal((await (await handleInvite(post(SAM), ENV, apple.f)).json()).result, 'full');
  assert.equal(apple.to('/v1/betaTesters').length, 0);
});

test('Apple isn’t asked without a passed check, or after too many tries', async () => {
  for (const turnstile of [{ success: false }, { success: true, action: 'another-form' }]) {
    const apple = fake({ turnstile });
    assert.equal((await handleInvite(post(SAM), ENV, apple.f)).status, 403);
    assert.equal(apple.calls.length, 1);
  }
  let key;
  const busy = { ...ENV, BETA_INVITE_LIMITER: { limit: async o => { key = o.key; return { success: false }; } } };
  assert.equal((await handleInvite(post(SAM), busy, () => assert.fail('asked'))).status, 429);
  assert.equal(key, 'invite:203.0.113.9');
});

test('closed while any setting is missing, and the page is told so', async () => {
  const config = env => worker.fetch(new Request('https://invites.test/config'), env).then(r => r.json());
  assert.deepEqual(await config(ENV), { open: true, siteKey: 'ts-site' });
  for (const k of Object.keys(ENV).filter(k => k !== 'BETA_TESTER_CAP')) {
    const env = { ...ENV, [k]: undefined };
    assert.deepEqual(await config(env), { open: false, siteKey: null }, k);
    assert.equal((await handleInvite(post(SAM), env, () => assert.fail('asked'))).status, 503, k);
  }
});

test('Apple’s refusals become plain messages, and no address is logged', async t => {
  const logs = [];
  t.mock.method(console, 'log', (...a) => logs.push(a.join(' ')));
  for (const [opts, status] of [[{ create: 422 }, 400], [{ create: 401 }, 502], [{ create: 500 }, 502], [{ groups: [] }, 502], [{ create: 409 }, 200]]) {
    const r = await handleInvite(post(SAM), ENV, fake(opts).f);
    assert.equal(r.status, status, JSON.stringify(opts));
    assert.doesNotMatch(await r.text(), /sam@/i);
  }
  assert.ok(logs.length >= 4);
  assert.doesNotMatch(logs.join('\n'), /sam@|PRIVATE/i);
});

test('the page may call from another site, and other paths are not found', async () => {
  const pre = await worker.fetch(new Request('https://invites.test/invite', { method: 'OPTIONS' }), ENV);
  assert.equal(pre.status, 204);
  assert.equal(pre.headers.get('access-control-allow-headers'), 'content-type');
  assert.equal((await worker.fetch(new Request('https://invites.test/invite'), ENV)).status, 404);
  assert.equal((await worker.fetch(post(SAM, '/other'), ENV)).status, 404);
});

test('beta.html matches the Worker, and is deployed with its icon', () => {
  const read = f => readFileSync(new URL('../' + f, import.meta.url), 'utf8');
  const page = read('beta.html'), deploy = read('.github/workflows/deploy.yml'), config = read('invites/wrangler.jsonc');
  assert.ok(page.includes(`action: '${TURNSTILE_ACTION}'`));
  assert.ok(page.includes(`https://${/"name": "([\w-]+)"/.exec(config)[1]}.morriswch.workers.dev`));
  assert.match(deploy, /cp [^\n]*\bbeta\.html\b[^\n]* site\//);
  assert.match(deploy, /cp [^\n]*\bcanpark-icon\.png\b[^\n]* site\//);
  // .gitignore skips .png files it doesn't name, and the deploy stops on a missing one.
  assert.match(read('.gitignore'), /^!\/canpark-icon\.png$/m);
  assert.ok(read('canpark-icon.png').length > 0);
  assert.doesNotMatch(config, /"namespace_id": "1001"/, 'JTBF’s counter');
});
