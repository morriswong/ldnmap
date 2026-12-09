import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
const require = createRequire(import.meta.url);
const R = require('../markets-rules.js');
const data = JSON.parse(readFileSync(new URL('../data/markets.json', import.meta.url)));
const byName = n => data.markets.find(m => m.name === n);
// The opening rules, tested on fixed examples (the council street markets they came from are no longer in the data).
const FIX = {
  'Columbia Road Flower Market': { days: { 0: [480, 900] }, weeks: null, months: null, sure: true },
  'Kew Village Market': { days: { 0: [600, 840] }, weeks: [1], months: null, sure: true },              // 1st Sun 10-2
  'New Street Square Market': { days: { 3: [660, 900] }, weeks: [-1], months: null, sure: true },        // last Wed
  'Guildhall Yard Good Food Market': { days: { 4: [660, 900] }, weeks: [-2], months: null, sure: true }, // 2nd to last Thu
  'Hackney Downs Night Market': { days: { 5: [1080, 1380] }, weeks: [2], months: [4, 5, 6, 7, 8, 9], sure: true },
  'Hackney Record Fair': { days: {}, weeks: null, months: null, sure: false },                            // "See Website"
};
const fx = n => ({ name: n, ...FIX[n] });
const at = s => new Date(s);   // ISO with offset

test('Columbia Road: Sundays 8am to 3pm', () => {
  const m = fx('Columbia Road Flower Market');
  assert.equal(R.marketStatus(m, at('2026-12-06T09:00:00Z')).state, 'open');          // Sun 9am GMT
  assert.equal(R.statusLine(R.marketStatus(m, at('2026-12-06T09:00:00Z'))), 'Open until 3pm');
  assert.equal(R.marketStatus(m, at('2026-12-06T07:00:00Z')).state, 'later');
  const st = R.marketStatus(m, at('2026-12-08T12:00:00Z'));                              // Tue
  assert.equal(st.state, 'closed');
  assert.equal(R.statusLine(st), 'Opens Sunday 8am');
  assert.equal(R.statusLine(R.marketStatus(m, at('2026-12-05T12:00:00Z'))), 'Opens tomorrow 8am');
});

test('London summer time: 8am BST is 7am UTC', () => {
  const m = fx('Columbia Road Flower Market');
  assert.equal(R.marketStatus(m, at('2026-06-07T07:30:00Z')).state, 'open');            // Sun 8:30am BST
});

test('monthly: 1st Sunday, last Wednesday, 2nd to last Thursday', () => {
  const kew = fx('Kew Village Market');                                              // 1st Sun 10-2
  assert.equal(R.marketStatus(kew, at('2026-12-06T11:00:00Z')).state, 'open');          // 6 Dec, 1st Sun
  assert.equal(R.marketStatus(kew, at('2026-12-13T11:00:00Z')).state, 'closed');
  assert.equal(R.statusLine(R.marketStatus(kew, at('2026-12-13T11:00:00Z'))), 'Next on Sun 3 Jan');
  const nss = fx('New Street Square Market');                                        // last Wed
  assert.equal(R.marketStatus(nss, at('2026-12-30T12:00:00Z')).state, 'open');
  assert.equal(R.marketStatus(nss, at('2026-12-23T12:00:00Z')).state, 'closed');
  const gy = fx('Guildhall Yard Good Food Market');                                  // 2nd to last Thu
  assert.equal(R.marketStatus(gy, at('2026-12-24T12:00:00Z')).state, 'open');           // Thursdays: 3,10,17,24,31
  assert.equal(R.marketStatus(gy, at('2026-12-17T12:00:00Z')).state, 'closed');
});

test('season: Hackney Downs Night Market runs Apr to Sep only', () => {
  const m = fx('Hackney Downs Night Market');
  assert.equal(R.marketStatus(m, at('2026-06-12T19:00:00Z')).state, 'open');            // 2nd Fri of June, 8pm BST
  const st = R.marketStatus(m, at('2026-12-11T19:00:00Z'));
  assert.equal(st.state, 'closed');
  assert.equal(st.next, null);                                                            // nothing within 70 days
});

test('unclear hours are never guessed', () => {
  for (const m of [fx('Hackney Record Fair')].concat(data.markets.filter(x => !x.sure))) {
    const n = m.name;
    assert.equal(m.sure, false, n);
    assert.equal(R.marketStatus(m, at('2026-12-06T12:00:00Z')).state, 'unknown', n);
  }
});

test('data: every market has a name, a London position and, when sure, some hours', () => {
  assert.ok(data.markets.length >= 200);
  for (const m of data.markets) {
    assert.ok(m.name, 'name');
    assert.ok(m.ll[0] > -0.6 && m.ll[0] < 0.4 && m.ll[1] > 51.2 && m.ll[1] < 51.75, m.name + ' in London');
    if (m.sure) assert.ok(Object.keys(m.days).length || Object.keys(m.dates || {}).length, m.name + ' has days or dates');
    for (const h of Object.values(m.days)) assert.ok(h[0] < h[1] && h[1] <= 1440, m.name);
  }
});

test('times read naturally', () => {
  assert.equal(R.fmtTime(600), '10am');
  assert.equal(R.fmtTime(870), '2:30pm');
  assert.equal(R.fmtTime(720), 'noon');
  assert.equal(R.fmtTime(1440), 'midnight');
});

test('found fairs: dated openings', () => {
  const cf = byName("Crafty Fox Market, King's Cross");                                  // 12-13 Dec 2026 11-5
  assert.equal(cf.src, 'found');
  assert.equal(R.marketStatus(cf, at('2026-12-12T12:00:00Z')).state, 'open');
  assert.equal(R.marketStatus(cf, at('2026-12-14T12:00:00Z')).state, 'closed');
  assert.equal(R.statusLine(R.marketStatus(cf, at('2026-12-08T12:00:00Z'))), 'Opens Saturday 11am');
  const gm = byName('Garden Museum Spring Plant Fair');                                   // 11 Apr 2027, beyond 70 days
  assert.equal(R.statusLine(R.marketStatus(gm, at('2026-12-08T12:00:00Z'))), 'Next on Sun 11 Apr');
  assert.equal(R.marketStatus(gm, at('2027-04-11T10:00:00Z')).state, 'open');           // 11am BST
});

test('found fairs: past dates only, and days with no times', () => {
  const ps = byName('Plant Sale for Wildlife');                                           // last on 10 May 2026
  assert.equal(R.statusLine(R.marketStatus(ps, at('2026-12-08T12:00:00Z'))), 'No dates announced · last on 10 May 2026');
  const rhs = byName('RHS Chelsea Flower Show');                                          // dates, no times
  assert.equal(R.statusLine(R.marketStatus(rhs, at('2026-12-08T12:00:00Z'))), 'Next on Tue 18 May');
  assert.equal(R.statusLine(R.marketStatus(rhs, at('2027-05-19T12:00:00Z'))), 'On today · times not listed');
});

test('found fairs: a weekly pattern limited to a date range', () => {
  const m = data.markets.find(x => x.range && x.name === 'Southbank Centre Winter Market');
  assert.ok(m, 'Southbank Centre Winter Market has a range');
  const before = new Date(Date.UTC(+m.range[0].slice(0, 4), +m.range[0].slice(5, 7) - 1, +m.range[0].slice(8) - 1, 13));
  assert.notEqual(R.marketStatus(m, before).state, 'open');
});

test('data: ids are unique strings, every found market has a source', () => {
  const ids = new Set(data.markets.map(m => m.id));
  assert.equal(ids.size, data.markets.length);
  for (const m of data.markets) {
    assert.equal(typeof m.id, 'string');
    if (m.src === 'found') assert.ok(/^https?:\/\//.test(m.source), m.name + ' source');
    for (const [k, h] of Object.entries(m.dates || {})) {
      assert.match(k, /^\d{4}-\d\d-\d\d$/, m.name);
      if (h.length) assert.ok(h[0] < h[1] && h[1] <= 1440, m.name + ' ' + k);
    }
  }
});

test('regular and occasional markets; the map holds only fairs and pop-ups', () => {
  assert.deepEqual(R.marketType(fx('Columbia Road Flower Market')), { type: 'regular', label: 'Weekly market' });
  assert.deepEqual(R.marketType(fx('Kew Village Market')), { type: 'occasional', label: 'Monthly market' });
  assert.equal(R.marketType(fx('Hackney Record Fair')).type, 'regular');      // a street market, hours unclear
  const t = n => R.marketType(byName(n));
  assert.deepEqual(t("Crafty Fox Market, King's Cross"), { type: 'occasional', label: 'Fair · on set dates' });
  assert.deepEqual(t('Southbank Centre Winter Market'), { type: 'occasional', label: 'Seasonal market' });
  for (const m of data.markets) {
    assert.equal(R.marketType(m).type, 'occasional', m.name + ' is a weekly market');
    assert.equal(m.src, 'found', m.name);
    assert.ok(!m.cats.some(c => c === 'farmers' || c === 'carboot'), m.name + ': no farmers\' markets or car boots');
  }
});

test('app.js never redefines a function from markets-rules.js (both are plain scripts sharing one global scope)', () => {
  const fs = require('fs'), path = require('path'), dir = path.dirname(new URL(import.meta.url).pathname);
  const names = (f) => new Set([...fs.readFileSync(path.join(dir, '..', f), 'utf8').matchAll(/^function (\w+)/gm)].map((m) => m[1]));
  const rules = names('markets-rules.js'), clash = [...names('app.js')].filter((n) => rules.has(n));
  assert.deepEqual(clash, []);
});
