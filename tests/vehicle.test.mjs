// Tests for functions/api/vehicle.js. Run with: npm test
// Uses a fake fetch, so no network or keys are needed.
import test from 'node:test';
import assert from 'node:assert/strict';
import { handleVehicle, plate } from '../functions/api/vehicle.js';

const ENV = { DVLA_API_KEY: 'key_test' };
let ips = 0;
const post = (registration, ip) => new Request('https://ldnmap.test/api/vehicle', {
  method: 'POST', body: JSON.stringify({ registration }), headers: { 'cf-connecting-ip': ip || '10.1.0.' + (++ips) }
});
const answer = (body, status = 200) => async () => new Response(JSON.stringify(body), { status });

test('plates are tidied, and nonsense is refused before anyone is asked', async () => {
  assert.equal(plate(' ab12 cde '), 'AB12CDE');
  assert.equal(plate('A1'), 'A1');
  for (const bad of ['', 'HELLO', '12345', 'AB12 CDEF', 'AB12<DE', null, 7]) assert.equal(plate(bad), null);
  const fetch = () => assert.fail('asked');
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
  for (const [status, expected] of [[404, 404], [400, 404], [403, 502], [429, 502], [500, 502]]) {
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

// DVSA's side: a pass first, then the car.
const MOT = { MOT_CLIENT_ID: 'id', MOT_CLIENT_SECRET: 'hush', MOT_API_KEY: 'mot_key', MOT_TOKEN_URL: 'https://login.test/token' };
const NOW = Date.parse('2026-12-30T12:00:00Z');
const GOLF = { registration: 'AB12CDE', make: 'VOLKSWAGEN', model: 'GOLF', primaryColour: 'Blue', firstUsedDate: '2019-03-01',
  motTests: [{ testResult: 'FAILED', completedDate: '2026-02-10' }, { testResult: 'PASSED', expiryDate: '2027-02-14' }, { testResult: 'PASSED', expiryDate: '2026-02-14' }] };
const services = (car, status = 200, dvla) => async (url) => {
  if (url === MOT.MOT_TOKEN_URL) return new Response(JSON.stringify({ access_token: 'pass', expires_in: 3600 }));
  if (url.startsWith('https://history.mot')) return new Response(JSON.stringify(car), { status });
  return new Response(JSON.stringify(dvla || {}), { status: dvla ? 200 : 500 });
};
const look = async (env, fetch) => { const r = await handleVehicle(post('AB12CDE'), env, { fetch, now: NOW }); return [r.status, await r.json()]; };
const CAR = { registration: 'AB12CDE', make: 'VOLKSWAGEN', model: 'GOLF', colour: 'Blue', year: 2019, motStatus: 'Valid', motExpiry: '2027-02-14' };

test('the MOT service alone says what the car is and when its MOT runs out', async () => {
  assert.deepEqual(await look(MOT, services(GOLF)), [200, CAR]);
  const old = await look(MOT, services({ ...GOLF, motTests: [{ testResult: 'PASSED', expiryDate: '2026-12-29' }] }));
  assert.equal(old[1].motStatus, 'Not valid');
  const today = await look(MOT, services({ ...GOLF, motTests: [{ testResult: 'PASSED', expiryDate: '2026-12-30' }] }));
  assert.equal(today[1].motStatus, 'Valid');
  const fresh = await look(MOT, services({ make: 'KIA', model: 'NIRO', registrationDate: '2025-06-01', motTestDueDate: '2028-05-31' }));
  assert.deepEqual([fresh[1].motExpiry, fresh[1].year], ['2028-05-31', 2025]);
});

test('both services together: DVLA adds the tax, and either may be down', async () => {
  const both = { ...MOT, ...ENV }, dvla = { make: 'VOLKSWAGEN', colour: 'BLUE', yearOfManufacture: 2019, taxStatus: 'Taxed', taxDueDate: '2027-08-01', motStatus: 'Valid', motExpiryDate: '2027-02-14' };
  assert.deepEqual(await look(both, services(GOLF, 200, dvla)), [200, { ...CAR, colour: 'BLUE', taxStatus: 'Taxed', taxDue: '2027-08-01' }]);
  assert.deepEqual(await look(both, services(GOLF)), [200, CAR]);
  assert.equal((await look(both, services({}, 500, dvla)))[1].taxStatus, 'Taxed');
});

test('MOT service problems are plain too, and never show a key', async () => {
  for (const [status, expected] of [[404, 404], [403, 502], [429, 502], [401, 502]]) {
    const [got, body] = await look(MOT, services({ message: 'mot_key hush pass' }, status));
    assert.equal(got, expected);
    assert.ok(body.error && !body.off && !/mot_key|hush|pass/.test(JSON.stringify(body)));
  }
});
