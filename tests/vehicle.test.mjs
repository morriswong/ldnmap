// Tests for functions/api/vehicle.js. Run with: npm test
// Uses a fake fetch, so no network or DVLA key is needed.
import test from 'node:test';
import assert from 'node:assert/strict';
import { handleVehicle, plate } from '../functions/api/vehicle.js';

const ENV = { DVLA_API_KEY: 'key_test' };
let ips = 0;
const post = (registration, ip) => new Request('https://ldnmap.test/api/vehicle', {
  method: 'POST', body: JSON.stringify({ registration }), headers: { 'cf-connecting-ip': ip || '10.1.0.' + (++ips) }
});
const answer = (body, status = 200) => async () => new Response(JSON.stringify(body), { status });

test('plates are tidied, and nonsense is refused before DVLA is asked', async () => {
  assert.equal(plate(' ab12 cde '), 'AB12CDE');
  assert.equal(plate('A1'), 'A1');
  for (const bad of ['', 'HELLO', '12345', 'AB12 CDEF', 'AB12<DE', null, 7]) assert.equal(plate(bad), null);
  const fetch = () => assert.fail('asked DVLA');
  assert.equal((await handleVehicle(post('HELLO'), ENV, { fetch })).status, 400);
});

test('off without a key', async () => {
  const r = await handleVehicle(post('AB12 CDE'), {});
  assert.equal(r.status, 404);
  assert.equal((await r.json()).off, true);
});

test('sends the key and plate, and passes on only what the app shows', async () => {
  let sent;
  const fetch = async (url, init) => {
    sent = { url, ...init };
    return new Response(JSON.stringify({ registrationNumber: 'AB12CDE', make: 'VOLKSWAGEN', colour: 'BLUE', yearOfManufacture: 2019,
      taxStatus: 'Taxed', taxDueDate: '2027-03-01', motStatus: 'Valid', motExpiryDate: '2027-02-14', dateOfLastV5CIssued: '2020-01-01' }));
  };
  const r = await handleVehicle(post('ab12 cde'), ENV, { fetch });
  assert.deepEqual(await r.json(), { registration: 'AB12CDE', make: 'VOLKSWAGEN', colour: 'BLUE', year: 2019,
    taxStatus: 'Taxed', taxDue: '2027-03-01', motStatus: 'Valid', motExpiry: '2027-02-14' });
  assert.equal(sent.headers['x-api-key'], 'key_test');
  assert.deepEqual(JSON.parse(sent.body), { registrationNumber: 'AB12CDE' });
  assert.ok(!sent.url.includes('AB12CDE'));
});

test('DVLA problems become plain messages, without the key', async () => {
  for (const [status, expected] of [[404, 404], [400, 400], [403, 502], [429, 502], [500, 502]]) {
    const r = await handleVehicle(post('AB12CDE'), ENV, { fetch: answer({ message: 'key_test' }, status) });
    assert.equal(r.status, expected);
    const body = await r.json();
    assert.ok(body.error && !body.off && !JSON.stringify(body).includes('key_test'));
  }
  assert.equal((await handleVehicle(post('AB12CDE'), ENV, { fetch: async () => { throw new Error('down'); } })).status, 502);
});

test('a burst from one address is slowed', async () => {
  let last;
  for (let i = 0; i < 11; i++) last = await handleVehicle(post('AB12CDE', '10.9.9.9'), ENV, { fetch: answer({}) });
  assert.equal(last.status, 429);
});
