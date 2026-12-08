import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
const require = createRequire(import.meta.url);
const R = require('../markets-rules.js');
const data = JSON.parse(readFileSync(new URL('../data/markets.json', import.meta.url)));
const byName = n => data.markets.find(m => m.name === n);
const at = s => new Date(s);   // ISO with offset

test('Columbia Road: Sundays 8am to 3pm', () => {
  const m = byName('Columbia Road Flower Market');
  assert.equal(R.marketStatus(m, at('2026-12-06T09:00:00Z')).state, 'open');          // Sun 9am GMT
  assert.equal(R.statusLine(R.marketStatus(m, at('2026-12-06T09:00:00Z'))), 'Open until 3pm');
  assert.equal(R.marketStatus(m, at('2026-12-06T07:00:00Z')).state, 'later');
  const st = R.marketStatus(m, at('2026-12-08T12:00:00Z'));                              // Tue
  assert.equal(st.state, 'closed');
  assert.equal(R.statusLine(st), 'Opens Sunday 8am');
  assert.equal(R.statusLine(R.marketStatus(m, at('2026-12-05T12:00:00Z'))), 'Opens tomorrow 8am');
});

test('London summer time: 8am BST is 7am UTC', () => {
  const m = byName('Columbia Road Flower Market');
  assert.equal(R.marketStatus(m, at('2026-06-07T07:30:00Z')).state, 'open');            // Sun 8:30am BST
});

test('monthly: 1st Sunday, last Wednesday, 2nd to last Thursday', () => {
  const kew = byName('Kew Village Market');                                              // 1st Sun 10-2
  assert.equal(R.marketStatus(kew, at('2026-12-06T11:00:00Z')).state, 'open');          // 6 Dec, 1st Sun
  assert.equal(R.marketStatus(kew, at('2026-12-13T11:00:00Z')).state, 'closed');
  assert.equal(R.statusLine(R.marketStatus(kew, at('2026-12-13T11:00:00Z'))), 'Opens Sun 3 Jan');
  const nss = byName('New Street Square Market');                                        // last Wed
  assert.equal(R.marketStatus(nss, at('2026-12-30T12:00:00Z')).state, 'open');
  assert.equal(R.marketStatus(nss, at('2026-12-23T12:00:00Z')).state, 'closed');
  const gy = byName('Guildhall Yard Good Food Market');                                  // 2nd to last Thu
  assert.equal(R.marketStatus(gy, at('2026-12-24T12:00:00Z')).state, 'open');           // Thursdays: 3,10,17,24,31
  assert.equal(R.marketStatus(gy, at('2026-12-17T12:00:00Z')).state, 'closed');
});

test('season: Hackney Downs Night Market runs Apr to Sep only', () => {
  const m = byName('Hackney Downs Night Market');
  assert.equal(R.marketStatus(m, at('2026-06-12T19:00:00Z')).state, 'open');            // 2nd Fri of June, 8pm BST
  const st = R.marketStatus(m, at('2026-12-11T19:00:00Z'));
  assert.equal(st.state, 'closed');
  assert.equal(st.next, null);                                                            // nothing within 70 days
});

test('unclear hours are never guessed', () => {
  for (const n of ['Hackney Record Fair', 'Canopy Market', "Wallington Farmers' Market", 'Atwell Road Market']) {
    const m = byName(n);
    assert.equal(m.sure, false, n);
    assert.equal(R.marketStatus(m, at('2026-12-06T12:00:00Z')).state, 'unknown', n);
  }
});

test('data: every market has a name, a London position and, when sure, some hours', () => {
  assert.ok(data.markets.length >= 250);
  for (const m of data.markets) {
    assert.ok(m.name, 'name');
    assert.ok(m.ll[0] > -0.6 && m.ll[0] < 0.4 && m.ll[1] > 51.2 && m.ll[1] < 51.75, m.name + ' in London');
    if (m.sure) assert.ok(Object.keys(m.days).length, m.name + ' has days');
    for (const h of Object.values(m.days)) assert.ok(h[0] < h[1] && h[1] <= 1440, m.name);
  }
});

test('times read naturally', () => {
  assert.equal(R.fmtTime(600), '10am');
  assert.equal(R.fmtTime(870), '2:30pm');
  assert.equal(R.fmtTime(720), 'noon');
  assert.equal(R.fmtTime(1440), 'midnight');
});
