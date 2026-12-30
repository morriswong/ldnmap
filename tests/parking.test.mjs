// Tests for parking-rules.js against the real data/parking/rules.json. Run with: npm test
// parking-rules.js is a plain browser script, so it runs in a VM context here.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import vm from 'node:vm';

const root = new URL('../', import.meta.url);
const ctx = { Intl };
vm.createContext(ctx);
vm.runInContext(readFileSync(new URL('parking-rules.js', root), 'utf8'), ctx);
const rules = JSON.parse(readFileSync(new URL('data/parking/rules.json', root), 'utf8'));
const parkingSources = JSON.parse(readFileSync(new URL('tools/parking_sources.json', root), 'utf8')).boroughs;
ctx.setParkingRules(rules);
const { isControlled, londonDayTime, parkingCost, nextChange, bankHolidayOn, londonDate } = ctx;

const SUN = 0, SAT = 6;
const at = (h, m = 0) => h * 60 + m;

test('H&F zone E: Sunday 10:00 is controlled, 23:00 is free', () => {
  assert.equal(isControlled('hf:E', SUN, at(10), false), 'ctrl');
  assert.equal(isControlled('hf:E', SUN, at(23), false), 'free');
});

test('H&F zone H (extended 11 Nov 2026): controlled Mon–Sun 8:30am–10pm', () => {
  assert.equal(isControlled('hf:H', SAT, at(10), false), 'ctrl');
  assert.equal(isControlled('hf:H', SUN, at(21, 59), false), 'ctrl');
  assert.equal(isControlled('hf:H', SUN, at(22), false), 'free');
  assert.equal(isControlled('hf:H', SAT, at(8, 29), false), 'free');
  assert.equal(isControlled('hf:H-long', SUN, at(12), false), 'ctrl');
});

test('H&F zone R roads extended 18 Nov 2026 (hf:R-ext): Sunday 12:00 is controlled, rest of R free', () => {
  assert.equal(isControlled('hf:R-ext', SUN, at(12), false), 'ctrl');
  assert.equal(isControlled('hf:R', SUN, at(12), false), 'free');
});

test('H&F zone T: Sunday 15:00 is free normally and controlled on an event day', () => {
  assert.equal(isControlled('hf:T', SUN, at(15), false), 'free');
  assert.equal(isControlled('hf:T', SUN, at(15), true), 'ctrl');
});

test('H&F zone G: 19:00 is permit holders only every day', () => {
  for (let day = 0; day < 7; day++) assert.equal(isControlled('hf:G', day, at(19), false), 'permit');
});

test('Richford Street (hf:K-Richford): Sunday 19:00 is controlled', () => {
  assert.equal(isControlled('hf:K-Richford', SUN, at(19), false), 'ctrl');
  assert.equal(isControlled('hf:K', SUN, at(19), false), 'free');
});

test('an event-day-only zone (Hounslow R) is free on other days', () => {
  assert.equal(isControlled('hounslow:R', SAT, at(15), false), 'free');
  assert.equal(isControlled('hounslow:R', SAT, at(15), true), 'ctrl');
});

test('from is inclusive, to is exclusive', () => {
  assert.equal(isControlled('hf:E', SUN, at(8, 29), false), 'free');
  assert.equal(isControlled('hf:E', SUN, at(8, 30), false), 'ctrl');
  assert.equal(isControlled('hf:E', SUN, at(22, 59), false), 'ctrl');
  assert.equal(isControlled('hf:G', SUN, at(18, 30), false), 'permit');
  assert.equal(isControlled('hf:G', SUN, at(20), false), 'ctrl');
});

test('permit-only zones and streets', () => {
  assert.equal(isControlled('hf:QQ', SAT, at(10), false), 'permit');
  assert.equal(isControlled('hf:QQ', SUN, at(10), false), 'free');
  assert.equal(isControlled('hf:VV', SAT, at(10), false), 'free');
  assert.equal(isControlled('hf:G-permit', SUN, at(10), false), 'permit');
  assert.equal(isControlled('hf:G-permit', SUN, at(22), false), 'free');
});

// Wording that's only about permits: nothing in it to pay for, and no bay anyone may use.
function saysPermitsOnly(rule) {
  const text = [rule.hours, rule.note].join(' ').replace(/no pay and display/i, '');
  return /permit|resident/i.test(text) && !/\bpa(y|id)\b|shared|dual|voucher|ringgo|exempt|some (parking )?bays|free \(time/i.test(text);
}

test('a rule worded for permit holders only never says pay to park', () => {
  assert.ok(saysPermitsOnly({ hours: 'Residents only bays: 8am to 10am Monday to Friday inclusive.' }));
  assert.ok(saysPermitsOnly({ hours: 'Mon–Sat 9am–5pm. No pay and display: permit and visitor permit holders only.' }));
  assert.ok(!saysPermitsOnly({ hours: 'Shared use pay and display and permit bays: Monday to Saturday 8.30am to 6.30pm' }));

  const known = {
    'bromley:A': 'about how permits are sold', 'bromley:B': 'about the council’s permit table', 'bromley:C': 'about the council’s permit table',
    'hf:G': 'permit holders only for part of the day, which its `permit` periods have', 'hf:R-ext': 'says who else can park here',
    'hounslow:CM-late': 'about other bays', 'wandsworth:B': 'about Battersea Park and one mews',
    'wandsworth:W1a': 'one street’s hours, shown as unknown', 'wandsworth:W4': 'its weekend hour, which its `permit` periods have',
    // The resident bays' hours, beside the paid-for bays' that these rules follow.
    'camden:CAC': 'resident bays', 'camden:CAF (1)': 'resident bays',
    ...Object.fromEntries(['A1', 'A2', 'A4', 'B5', 'B7', 'C/B1', 'C1', 'C2', 'E1', 'F1', 'G1'].map((z) => ['westminster:' + z, 'resident bays']))
  };
  const said = Object.keys(rules.rules).filter((k) => saysPermitsOnly(rules.rules[k]));
  assert.ok(said.length > 60, 'found ' + said.length);
  assert.deepEqual(Object.keys(known).filter((k) => !said.includes(k)), [], 'no longer exceptions: take them off the list');
  for (const key of said.filter((k) => !known[k])) {
    for (let day = 0; day < 7; day++) for (let m = 0; m < 1440; m += 30) for (const event of [false, true]) {
      assert.notEqual(isControlled(key, day, m, event), 'ctrl', `${key}: ${rules.rules[key].hours}`);
    }
  }
  assert.equal(isControlled('havering:GP3', MON, at(12)), 'permit');
  assert.equal(isControlled('croydon:Coulsdon Residents', MON, at(11, 30)), 'permit');
  assert.equal(isControlled('croydon:Coulsdon Residents', MON, at(12)), 'free');
  // Beside them, a zone with bays anyone can pay for.
  assert.equal(isControlled('havering:EP1', MON, at(12)), 'ctrl');
});

test('permit-only zones: the sources agree, so the next build keeps them', () => {
  for (const [key, r] of Object.entries(rules.rules)) {
    const from = parkingSources[r.borough];
    const z = r.streets ? (from.specialStreets || {})[key.slice(r.borough.length + 1)] : (from.zones || {})[r.zone];
    if (z && 'permitOnly' in z) assert.equal(!!r.permitOnly, z.permitOnly, key);
    if (z && z.bankHolidays) assert.equal(r.bankHolidays, z.bankHolidays, key);
  }
});

test('the Crown Estate’s private roads (camden:CAG (2)) are never free, up to midnight and past it', () => {
  for (let day = 0; day < 7; day++) for (let m = 0; m < 1440; m++) assert.equal(isControlled('camden:CAG (2)', day, m), 'permit', day + ' ' + m);
  assert.equal(nextChange('camden:CAG (2)', MON, at(12)), null);
});

test('missing rules and rules without readable hours are unknown, never free', () => {
  assert.equal(isControlled('nope:Z', SUN, at(10), false), 'unknown');
  ctx.setParkingRules({ rules: { 'x:A': { hours: 'See signs', periods: null } } });
  assert.equal(isControlled('x:A', SUN, at(10), false), 'unknown');
  ctx.setParkingRules(rules);
});

test('every rule in the data is well formed', () => {
  const keys = Object.keys(rules.rules);
  assert.ok(keys.length > 31, 'expected zones from more than one borough');
  for (const key of keys) {
    const r = rules.rules[key];
    assert.match(key, /^[a-z]+:.+$/, key);
    assert.ok(rules.boroughs[r.borough], key + ' names an unknown borough');
    assert.equal(typeof r.hours, 'string', key + ' has no hours text');
    for (const p of (r.periods || []).concat(r.permit || [], r.unsure || [], r.event ? r.event.periods : [])) {
      assert.ok(p.days.every((d) => d >= 0 && d <= 6), key);
      assert.match(p.from, /^\d\d:\d\d$/, key);
      assert.match(p.to, /^\d\d:\d\d$/, key);
      assert.ok(ctx.hhmmToMinutes(p.from) < ctx.hhmmToMinutes(p.to), key + ' period ends before it starts');
    }
  }
});

test('the map files agree with the rules', () => {
  const zones = JSON.parse(readFileSync(new URL('data/parking/zones.geojson', root), 'utf8')).features;
  const drawn = new Set();
  for (const f of zones) {
    const p = f.properties;
    assert.ok(rules.boroughs[p.b], 'zone in unknown borough ' + p.b);
    if (p.outline) continue;
    assert.ok(rules.rules[p.rule], 'zone without a rule: ' + p.rule);
    assert.ok(isFinite(p.lx) && isFinite(p.ly), p.rule + ' has no label point');
    drawn.add(p.b);
  }
  for (const [id, b] of Object.entries(rules.boroughs)) {
    assert.equal(b.bbox.length, 4, id);
    assert.equal(drawn.has(id), !b.listOnly, id + ': listOnly means no zones are drawn');
    for (const name of ['streets', 'kerb', 'machines']) {
      assert.equal(existsSync(new URL('data/parking/' + id + '/' + name + '.geojson', root)), !!b.detail, id + '/' + name);
    }
  }
});

test('a start time with no am/pm shares the end time’s when that runs forwards', () => {
  // "1 - 2pm" and "2 - 4pm" are afternoon hours, not controls from 1am or 2am.
  const MON = 1;
  for (const key of ['enfield:Bush Hill Park', 'enfield:Oakwood', 'haringey:Bruce Grove West', 'harrow:BG', 'harrow:HA']) {
    assert.equal(isControlled(key, MON, at(9), false), 'free', key + ' at 9am');
    assert.equal(isControlled(key, MON, at(14, 30), false), key === 'enfield:Bush Hill Park' ? 'free' : 'ctrl', key + ' at 2:30pm');
  }
  assert.equal(isControlled('enfield:Bush Hill Park', MON, at(13, 30), false), 'ctrl');
  assert.equal(isControlled('enfield:Enfield College (Part time)', MON, at(11), false), 'ctrl');
  assert.equal(isControlled('enfield:Enfield College (Part time)', MON, at(13), false), 'free');
});

test('unsure periods are unknown, the rest of the week keeps its status', () => {
  ctx.setParkingRules({ rules: { 'x:B': { hours: 'Mon-Sat 9am-7pm', periods: [{ days: [1, 2, 3, 4, 5, 6], from: '09:00', to: '19:00' }],
    unsure: [{ days: [0], from: '09:00', to: '13:30' }] } } });
  assert.equal(isControlled('x:B', SAT, at(10), false), 'ctrl');
  assert.equal(isControlled('x:B', SUN, at(10), false), 'unknown');
  assert.equal(isControlled('x:B', SUN, at(15), false), 'free');
  ctx.setParkingRules(rules);
});

test('London time follows British Summer Time', () => {
  assert.deepEqual({ ...londonDayTime(new Date('2026-07-05T09:30:00Z')) }, { day: SUN, minutes: at(10, 30) });
  assert.deepEqual({ ...londonDayTime(new Date('2026-12-05T23:59:00Z')) }, { day: SAT, minutes: at(23, 59) });
});

test('cost adds the surcharge per hour', () => {
  assert.equal(parkingCost(4.5, 90, false, 1), 6.75);
  assert.equal(parkingCost(4.5, 90, true, 1), 8.25);
});

const MON = 1, FRI = 5;

test('bank holiday list covers this year and next', () => {
  assert.ok(rules.bankHolidays.includes('2026-12-25'));
  assert.ok(rules.bankHolidays.some((d) => d.startsWith('2027-')));
  assert.equal(bankHolidayOn(new Date('2026-12-25T12:00:00Z')), '12-25');
  assert.equal(bankHolidayOn(new Date('2026-12-23T12:00:00Z')), false);
  assert.equal(londonDate(new Date('2026-06-30T23:30:00Z')), '2026-07-01');   // BST
});

test('H&F bank holidays: most zones free, zone G charged except Christmas Day', () => {
  // 2026-12-25 is a Friday; 2026-12-28 (Monday) is the Boxing Day substitute.
  assert.equal(isControlled('hf:H', FRI, at(12), false, '12-25'), 'free');
  assert.equal(isControlled('hf:H', FRI, at(12), false, false), 'ctrl');
  assert.equal(isControlled('hf:G', MON, at(12), false, '12-28'), 'ctrl');
  assert.equal(isControlled('hf:G', FRI, at(12), false, '12-25'), 'free');
  assert.equal(isControlled('hf:G', FRI, at(19), false, '12-28'), 'permit');
  assert.equal(isControlled('hf:G-permit', MON, at(12), false, true), 'permit');
});

test('bank holiday on an event day uses event hours (hf:T)', () => {
  assert.equal(isControlled('hf:T', MON, at(15), true, '12-28'), 'ctrl');
  assert.equal(isControlled('hf:T', MON, at(15), false, '12-28'), 'free');
});

test('a borough with no bank holiday rules is unknown on a bank holiday, never a guess', () => {
  const key = Object.keys(rules.rules).find((k) => {
    const r = rules.rules[k];
    return !rules.boroughs[r.borough].bankHolidays && !r.bankHolidays && r.periods &&
      r.periods.some((p) => p.days.includes(MON) && p.from <= '12:00' && p.to > '12:00');
  });
  assert.ok(key, 'found a rule controlled on Monday noon');
  assert.equal(isControlled(key, MON, at(12), false, false), 'ctrl');
  assert.equal(isControlled(key, MON, at(12), false, '12-28'), 'unknown');
  assert.equal(isControlled(key, MON, at(3), false, '12-28'), 'free');   // outside its hours anyway
});

test('a borough’s free bank holidays only cover permit-only zones where the council says so', () => {
  // Kingston: “free in shared use, resident and paid-for parking bays”. Richmond: each zone’s own hours say so. Waltham Forest:
  // “Enforcement in permit parking bays will be suspended”. Wandsworth: marked bays are free without a ticket or a permit.
  // Hillingdon: permit holders only bays “are not operational on bank holidays”, except zones RL to RL4 (`charged`).
  const sayPermitBays = ['hillingdon', 'kingston', 'richmond', 'walthamforest', 'wandsworth'];
  const guessed = Object.keys(rules.rules).filter((k) => {
    const r = rules.rules[k];
    return r.permitOnly && !r.bankHolidays && rules.boroughs[r.borough].bankHolidays === 'free' && !sayPermitBays.includes(r.borough);
  });
  assert.deepEqual(guessed, [], 'find what the council says about permit bays, or give the rule bankHolidays: "unknown"');
  for (const key of ['hf:QQ', 'hf:VV', 'southwark:Clink St', 'camden:CAG (2)']) {
    assert.equal(isControlled(key, MON, at(12), false, false), 'permit', key);
    assert.equal(isControlled(key, MON, at(12), false, '12-28'), 'unknown', key);
  }
  assert.equal(isControlled('kingston:DB', FRI, at(12), false, '01-01'), 'free');
});

test('nextChange: zone H is free from 10pm, then pay to park from 8:30am', () => {
  assert.deepEqual({ ...nextChange('hf:H', SAT, at(15), false, false) }, { day: SAT, minutes: at(22), status: 'free', inDays: 0 });
  assert.deepEqual({ ...nextChange('hf:H', SAT, at(23), false, false) }, { day: SUN, minutes: at(8, 30), status: 'ctrl', inDays: 1 });
  // zone I (Mon–Fri 9–5) on Saturday: next paid time is Monday 9am
  assert.deepEqual({ ...nextChange('hf:I', SAT, at(10), false, false) }, { day: MON, minutes: at(9), status: 'ctrl', inDays: 2 });
  // a bank holiday only counts for the starting day
  assert.deepEqual({ ...nextChange('hf:H', FRI, at(12), false, '12-25') }, { day: SAT, minutes: at(8, 30), status: 'ctrl', inDays: 1 });
});

test('nextChange: the days after can be bank holidays too, when it’s told', () => {
  // New Year's Eve 2026 is a Thursday. Zone H is free on New Year's Day, so it's pay to park again from Saturday.
  const THURS = 4, later = ['01-01', false, false, false, false, false, false];
  assert.deepEqual({ ...nextChange('hf:H', THURS, at(22, 30), false, false, later) }, { day: SAT, minutes: at(8, 30), status: 'ctrl', inDays: 2 });
  // hf:G is charged on bank holidays, and Redbridge doesn't say.
  assert.deepEqual({ ...nextChange('hf:G', THURS, at(22, 30), false, false, later) }, { day: FRI, minutes: at(9), status: 'ctrl', inDays: 1 });
  assert.equal(nextChange('redbridge:7KSA', THURS, at(23), false, false, later).status, 'unknown');
  // Without them it's the website's answer, as before.
  for (const none of [undefined, [], [false, false, false, false, false, false, false]]) {
    assert.deepEqual({ ...nextChange('hf:H', THURS, at(22, 30), false, false, none) }, { day: FRI, minutes: at(8, 30), status: 'ctrl', inDays: 1 });
  }
  for (const key of Object.keys(rules.rules).filter((k) => k.startsWith('hf:'))) {
    assert.deepEqual({ ...nextChange(key, THURS, at(20), false, false, []) }, { ...nextChange(key, THURS, at(20), false, false) }, key);
  }
});

test('bank holidays: unknown policy never guesses, exceptions are free', () => {
  // Brent varies by zone and has no borough policy: a controlled time is unknown, but a charged zone keeps its hours.
  assert.equal(isControlled('brent:E', 1, at(12), false, '05-25'), isControlled('brent:E', 1, at(12), false, false));
  // Greenwich's charged zones are free on Christmas Day, Boxing Day and New Year's Day only.
  const g = Object.keys(rules.rules).find(k => k.startsWith('greenwich:') && rules.rules[k].bankHolidays === 'charged');
  assert.ok(g);
  assert.equal(isControlled(g, 5, at(12), false, '12-26'), 'free');
  // Havering is charged on bank holidays except Christmas Day.
  const h = Object.keys(rules.rules).find(k => k.startsWith('havering:') && rules.rules[k].periods && rules.rules[k].periods.length);
  assert.equal(isControlled(h, 4, at(12), false, '12-25'), 'free');
});

test('H&F zone D (East) streets are Mon–Fri 9am–5pm, the rest of zone D every day', () => {
  assert.equal(isControlled('hf:D-east', SAT, at(12), false), 'free');
  assert.equal(isControlled('hf:D', SAT, at(12), false), 'ctrl');
});

test('event-day-only zones: free normally, controlled on event days', () => {
  assert.equal(isControlled('richmond:R', SAT, at(15), false), 'free');
  assert.equal(isControlled('richmond:R', SAT, at(15), true), 'permit');   // its bays are all for permits
});

test('Croydon N2 and West Thornton charge on Sundays 8am–8pm; other zones stay Mon–Sat', () => {
  assert.equal(isControlled('croydon:N2', SUN, at(12), false), 'ctrl');
  assert.equal(isControlled('croydon:West Thornton', SUN, at(19, 59), false), 'ctrl');
  assert.equal(isControlled('croydon:West Thornton', SUN, at(20), false), 'free');
  assert.equal(isControlled('croydon:N1', SUN, at(12), false), 'free');
});

test('Haringey: free on a bank holiday that is not an event day, event hours on event days', () => {
  for (const z of ['Bruce Castle', 'Tower Gardens', 'Finsbury Park', 'White Hart Lane']) {
    assert.equal(isControlled('haringey:' + z, 1, at(12), false, '05-25'), 'free', z);
  }
  // Bruce Castle: Mon–Sat 8am–6.30pm normally, until 8pm on a Saturday event day
  assert.equal(isControlled('haringey:Bruce Castle', SAT, at(19), false), 'free');
  assert.equal(isControlled('haringey:Bruce Castle', SAT, at(19), true), 'ctrl');
  // Walpole Road sub-zone of Tower Gardens: Sunday 1pm–10pm
  assert.equal(isControlled('haringey:TG-walpole', SUN, at(21), false), 'ctrl');
  assert.equal(isControlled('haringey:Tower Gardens', SUN, at(21), false), 'free');
  assert.equal(isControlled('haringey:TG-walpole', 1, at(14), false, '05-25'), 'unknown');
});

test('Haringey: an event on a weekday bank holiday has the bank holiday event hours, noon to 8pm', () => {
  for (const z of ['Tottenham Hale North Event Day', 'Tottenham Event Day', 'Tower Gardens Event Day']) {
    const key = 'haringey:' + z;
    assert.match(rules.rules[key].event.hours, /bank holiday/i, key);
    assert.equal(isControlled(key, MON, at(12), true, '12-28'), 'ctrl', key);
    assert.equal(isControlled(key, MON, at(19, 59), true, '12-28'), 'ctrl', key);
    assert.equal(isControlled(key, MON, at(20), true, '12-28'), 'free', key);
    assert.equal(isControlled(key, MON, at(12), true, false), 'free', key + ': an ordinary weekday event starts at 5pm');
    assert.equal(isControlled(key, MON, at(12), false, '12-28'), 'free', key);
  }
});

test('Richmond prices follow the July 2026 rise', () => {
  assert.equal(rules.rules['richmond:A1'].price.perHour, 4.7);
  assert.equal(rules.rules['richmond:D'].price.perHour, 2.8);
  assert.equal(rules.rules['richmond:N'].price.perHour, 1.95);
});

// ---- Park near here: planStay / maxStayMinutes ----

const { planStay, maxStayMinutes, ruleTariff } = ctx;
const THU = 4;
const plain = (x) => JSON.parse(JSON.stringify(x));   // VM-context objects → this realm, for deepEqual
const seg = (start, end, status) => ({ start, end, status });

test('maxStayMinutes reads one length and never guesses', () => {
  assert.equal(maxStayMinutes('4 hours'), 240);
  assert.equal(maxStayMinutes('1 hour'), 60);
  assert.equal(maxStayMinutes('90 minutes'), 90);
  assert.equal(maxStayMinutes('12 hours'), 720);
  assert.equal(maxStayMinutes('1.5 hours'), 90);
  assert.equal(maxStayMinutes('1 hour 30 minutes'), 90);
  assert.equal(maxStayMinutes('2 hours (pay and display bays)'), 120);
  assert.equal(maxStayMinutes('2 hours (visitors)'), 120);
  assert.equal(maxStayMinutes(' 4 Hours '), 240);
  for (const bad of [undefined, null, '', 'See signs', '2 or 4 hours', '1, 2 or 4 hours', '0 hours',
    '6 hours in the new pay and display bays on parts of these roads; 2 hours in other bays', 'hours', 42]) {
    assert.equal(maxStayMinutes(bad), null, String(bad));
  }
});

test('every maxStay in the data is either read or deliberately null', () => {
  for (const [key, r] of Object.entries(rules.rules)) {
    if (!r.maxStay) continue;
    const m = maxStayMinutes(r.maxStay);
    assert.ok(m === null || (Number.isInteger(m) && m > 0 && m <= 1440), key + ': ' + r.maxStay);
    if (/^\d+ (hours?|minutes)$/.test(r.maxStay)) assert.ok(m > 0, key + ' should read ' + r.maxStay);
  }
});

test('planStay: Lewisham E Thursday 17:00 for 3 hours pays until 19:00', () => {
  const p = planStay('lewisham:E', THU, at(17), 180, false, false);
  assert.equal(p.ok, true);
  assert.equal(p.status, 'ok');
  assert.deepEqual(plain(p.segments), [seg(0, 120, 'ctrl'), seg(120, 180, 'free')]);
  assert.equal(p.paidMin, 120);
  // Lewisham prices by emissions band: E's £2.32 is its cheapest band, so a 'from' price.
  assert.equal(p.cost, null);
  assert.equal(p.costMin, 4.64);
  assert.equal(p.costMax, null);
  assert.equal(p.perHour, null);
  assert.equal(p.tariff.basis, 'from');
  assert.equal(p.tariff.min, 2.32);
  assert.equal(p.maxStayMin, 240);
  assert.equal(p.longestPaidMin, 120);
  assert.equal(p.freeAll, false);
  assert.equal(planStay('lewisham:L', THU, at(17), 180, false, false).costMin, 6.72);
});

test('planStay: Saturday in Lewisham E is free all stay', () => {
  const p = planStay('lewisham:E', SAT, at(10), 300, false, false);
  assert.equal(p.status, 'ok');
  assert.equal(p.freeAll, true);
  assert.equal(p.paidMin, 0);
  assert.equal(p.cost, 0);
  assert.equal(p.costMin, 0);
  assert.equal(p.costMax, 0, 'nothing to pay is exact, whatever the tariff');
  assert.deepEqual(plain(p.segments), [seg(0, 300, 'free')]);
});

test('planStay: a paid stretch over the max stay is excluded, exactly the max stay is fine', () => {
  const p = planStay('lewisham:E', THU, at(10), 300, false, false);
  assert.equal(p.status, 'maxstay');
  assert.equal(p.ok, false);
  assert.equal(p.longestPaidMin, 300);
  assert.equal(p.costMin, 11.6);   // still priced, so the UI can say why
  assert.equal(planStay('lewisham:E', THU, at(10), 240, false, false).status, 'ok');
  // 16:00 + 5h: only 3h of it is paid, so within the 4h max
  assert.equal(planStay('lewisham:E', THU, at(16), 300, false, false).status, 'ok');
});

test('planStay: permit-holders-only time excludes the stay', () => {
  const qq = planStay('hf:QQ', SAT, at(10), 60, false, false);
  assert.equal(qq.status, 'permit');
  assert.equal(qq.ok, false);
  assert.deepEqual(plain(qq.segments), [seg(0, 60, 'permit')]);
  // hf:G: permit only 18:30–20:00, then pay again until 22:00
  const g = planStay('hf:G', SUN, at(18), 180, false, false);
  assert.deepEqual(plain(g.segments), [seg(0, 30, 'ctrl'), seg(30, 120, 'permit'), seg(120, 180, 'ctrl')]);
  assert.equal(g.status, 'permit');
  // permit beats maxstay (G's max stay is 2 hours; 15:00–18:30 is 3.5h paid)
  assert.equal(planStay('hf:G', SUN, at(15), 240, false, false).status, 'permit');
});

test('planStay: unreadable hours and unknown keys are unknown, never ok', () => {
  const nope = planStay('nope:Z', SUN, at(10), 60, false, false);
  assert.equal(nope.status, 'unknown');
  assert.equal(nope.ok, false);
  assert.deepEqual(plain(nope.segments), [seg(0, 60, 'unknown')]);
  assert.equal(nope.perHour, null);
  assert.equal(nope.maxStayMin, null);
  ctx.setParkingRules({ boroughs: {}, rules: {
    'x:A': { hours: 'See signs', periods: null, maxStay: '1 hour' },
    'x:B': { hours: 'Mon-Sat 9am-7pm', periods: [{ days: [1, 2, 3, 4, 5, 6], from: '09:00', to: '19:00' }],
      unsure: [{ days: [0], from: '09:00', to: '13:30' }], maxStay: '1 hour', price: { perHour: 2 } },
    'x:C': { hours: 'Permit holders 9-5', periods: [{ days: [0, 1, 2, 3, 4, 5, 6], from: '09:00', to: '17:00' }],
      unsure: [{ days: [0, 1, 2, 3, 4, 5, 6], from: '17:00', to: '18:00' }], permitOnly: true },
  } });
  try {
    assert.equal(planStay('x:A', SUN, at(10), 60, false, false).status, 'unknown');
    // unknown beats maxstay: Sat 16:00 → Sun 11:00 has 3h paid (> 1h max) and Sunday-morning unknown
    const b = planStay('x:B', SAT, at(16), 19 * 60, false, false);
    assert.equal(b.status, 'unknown');
    assert.equal(b.longestPaidMin, 180);
    assert.deepEqual(plain(b.segments), [seg(0, 180, 'ctrl'), seg(180, 1020, 'free'), seg(1020, 1140, 'unknown')]);
    // permit beats unknown
    assert.equal(planStay('x:C', MON, at(16), 120, false, false).status, 'permit');
  } finally {
    ctx.setParkingRules(rules);
  }
});

test('planStay: a borough priced by emissions band gives a range for the paid time', () => {
  // hf:H: every day 8:30am–10pm, max stay 2 hours, no price of its own; H&F bands £2.80–£7.00.
  // Saturday 21:00 for 12 hours crosses midnight.
  const p = planStay('hf:H', SAT, at(21), 720, false, false);
  assert.equal(p.status, 'ok');
  assert.deepEqual(plain(p.segments), [seg(0, 60, 'ctrl'), seg(60, 690, 'free'), seg(690, 720, 'ctrl')]);
  assert.equal(p.paidMin, 90);
  assert.equal(p.longestPaidMin, 60);
  assert.equal(p.perHour, null);
  assert.equal(p.cost, null, 'not exact: it depends on the car');
  assert.equal(p.costMin, 4.2);
  assert.equal(p.costMax, 10.5);
  assert.equal(p.tariff.basis, 'bands');
});

test('planStay: paid time with no price in the data has null costs but is still ok', () => {
  // Camden sets prices street by street and its figures couldn't be read: only a note and a link.
  const p = planStay('camden:CAB', THU, at(10), 60, false, false);
  assert.equal(p.status, 'ok');
  assert.equal(p.paidMin, 60);
  assert.equal(p.tariff, null);
  assert.equal(p.perHour, null);
  assert.equal(p.cost, null);
  assert.equal(p.costMin, null);
  assert.equal(p.costMax, null);
  // Islington publishes only its lowest street rate: a 'from' cost
  const i = planStay('islington:A', THU, at(10), 60, false, false);
  assert.equal(i.costMin, 4.35);
  assert.equal(i.costMax, null);
  assert.equal(i.cost, null);
  // Hours that can't be read: no cost at all, never £0
  const u = planStay('nope:Z', SUN, at(10), 60, false, false);
  assert.equal(u.costMin, null);
  assert.equal(u.costMax, null);
});

test('planStay: crossing midnight continues into the next day, and Saturday wraps to Sunday', () => {
  // Lewisham E Friday 18:00 for 24h: 1h paid Friday, Saturday free
  const p = planStay('lewisham:E', FRI, at(18), 1440, false, false);
  assert.deepEqual(plain(p.segments), [seg(0, 60, 'ctrl'), seg(60, 1440, 'free')]);
  assert.equal(p.costMin, 2.32);
  // Sunday 22:00 for 12h: Monday 09:00–10:00 is paid
  const q = planStay('lewisham:E', SUN, at(22), 720, false, false);
  assert.deepEqual(plain(q.segments), [seg(0, 660, 'free'), seg(660, 720, 'ctrl')]);
  // A 24-hour zone merges across midnight into one paid run
  ctx.setParkingRules({ boroughs: {}, rules: { 'x:D': { hours: '24h', maxStay: '4 hours',
    periods: [{ days: [0, 1, 2, 3, 4, 5, 6], from: '00:00', to: '24:00' }] } } });
  try {
    const d = planStay('x:D', SAT, at(22), 240, false, false);
    assert.deepEqual(plain(d.segments), [seg(0, 240, 'ctrl')]);
    assert.equal(d.longestPaidMin, 240);
    assert.equal(d.status, 'ok');
    assert.equal(planStay('x:D', SAT, at(22), 241, false, false).status, 'maxstay');
  } finally {
    ctx.setParkingRules(rules);
  }
});

test('planStay: bank holiday and event day apply to the starting day only', () => {
  // hf:H on Christmas Day (Friday) is free; Saturday 08:30 is paid again
  const p = planStay('hf:H', FRI, at(21), 720, false, '12-25');
  assert.deepEqual(plain(p.segments), [seg(0, 690, 'free'), seg(690, 720, 'ctrl')]);
  // hf:T: Sunday 15:00 is paid on an event day only
  assert.equal(planStay('hf:T', SUN, at(15), 60, true, false).paidMin, 60);
  assert.equal(planStay('hf:T', SUN, at(15), 60, false, false).paidMin, 0);
});

// ---- Prices: ruleTariff and planStay's costs ----

test('ruleTariff: each way the data prices a rule', () => {
  // model 'zone': the rule's own price is exact
  assert.deepEqual(plain(ruleTariff('kingston:A/A1 (1)')), { min: 3.3, max: 3.3, exact: true, basis: 'zone', by: null,
    bands: null, note: rules.boroughs.kingston.charges.note, url: rules.boroughs.kingston.charges.url || null });
  // model 'flat': the borough's one rate, in every zone
  const w = plain(ruleTariff('wandsworth:A1'));
  assert.equal(w.basis, 'flat');
  assert.equal(w.exact, true);
  assert.equal(w.min, 3.7);
  assert.equal(w.max, 3.7);
  // emissions bands: the range of the borough's bands, labelled for a table
  const c = plain(ruleTariff('hounslow:AC'));
  assert.equal(c.basis, 'bands');
  assert.equal(c.by, 'emissions');
  assert.equal(c.exact, false);
  assert.equal(c.min, 1.6);
  assert.equal(c.max, 4);
  assert.deepEqual(c.bands.map((b) => b.perHour), rules.boroughs.hounslow.charges.bands.map((b) => b.perHour));
  assert.equal(c.url, rules.boroughs.hounslow.charges.url);
  assert.deepEqual(rules.boroughs.croydon.charges.bands.map(ctx.tariffBandLabel), ['Band 1 (0 g/km)', 'Band 2 (1–138 g/km)', 'Band 3 (>138 g/km)']);
  // by fuel type
  const city = plain(ruleTariff('city:City'));
  assert.equal(city.basis, 'fuel');
  assert.equal(city.by, 'fuel');
  assert.equal(city.min, 5);
  assert.equal(city.max, 10);
  assert.deepEqual(city.bands.map((b) => b.label), ['Electric', 'Petrol', 'Diesel', 'Other']);
  // model 'note' (prices street by street): its published range when it has one, else none
  const isl = plain(ruleTariff('islington:A'));
  assert.equal(isl.basis, 'from');
  assert.equal(isl.min, 4.35);
  assert.equal(isl.max, null);
  assert.equal(isl.exact, false);
  assert.equal(isl.by, 'zone and fuel (from £4.95 in 2027)');
  const gre = plain(ruleTariff(Object.keys(rules.rules).find((k) => k.startsWith('greenwich:'))));
  assert.equal(gre.basis, 'range');
  assert.equal(gre.min, 1.1);
  assert.equal(gre.max, 8.3);
  assert.equal(gre.exact, false);
  assert.equal(ruleTariff('camden:CAB'), null);
  assert.equal(ruleTariff('nope:Z'), null);
});

test('ruleTariff: a rule price in a borough priced by band is a "from" price (Lambeth, Lewisham)', () => {
  for (const [key, min] of [['lambeth:A', 5.68], ['lewisham:E', 2.32]]) {
    const t = plain(ruleTariff(key));
    assert.equal(t.basis, 'from', key);
    assert.equal(t.min, min, key);
    assert.equal(t.max, null, key);
    assert.equal(t.exact, false, key);
    assert.equal(t.by, 'emissions', key);
    assert.equal(t.bands, null, key);
  }
  const p = planStay('lambeth:A', THU, at(10), 120, false, false);
  assert.equal(p.costMin, 11.36);
  assert.equal(p.costMax, null);
  assert.equal(p.cost, null);
});

test('ruleTariff: a borough’s range covers its dearer streets, not just the bands or fuel prices beside it', () => {
  for (const [id, min, max, by] of [['croydon', 1.12, 4.25, 'bay type and emissions'], ['ealing', 1.14, 5.19, 'street and emissions'], ['rbkc', 1.9, 8.4, 'street and fuel']]) {
    const keys = Object.keys(rules.rules).filter((k) => k.startsWith(id + ':'));
    assert.ok(keys.length > 5, id);
    for (const key of keys) {
      const t = plain(ruleTariff(key));
      assert.deepEqual([t.min, t.max, t.exact, t.basis, t.by, t.bands], [min, max, false, 'range', by, null], key);
    }
  }
});

test('ruleTariff: Hackney’s price goes by the car, so the petrol one is never everybody’s', () => {
  const a = plain(ruleTariff('hackney:A'));
  assert.deepEqual(a, { min: 4.65, max: 7.9, exact: false, basis: 'fuel', by: 'fuel', bands: [{ label: 'Electric', perHour: 4.65 },
    { label: 'Petrol', perHour: 5.7 }, { label: 'Diesel', perHour: 6.75 }, { label: 'Other', perHour: 7.9 }],
  note: rules.boroughs.hackney.charges.note, url: rules.boroughs.hackney.charges.url });
  const want = { 'B (1)': [4.65, 7.9], C: [3.65, 6.75], G2: [3.65, 6.75], K: [2.7, 5.9], Y: [2.7, 5.9], N: [1.95, 5.9] };
  for (const [z, range] of Object.entries(want)) assert.deepEqual([ruleTariff('hackney:' + z).min, ruleTariff('hackney:' + z).max], range, z);
  for (const key of Object.keys(rules.rules).filter((k) => k.startsWith('hackney:'))) {
    const t = ruleTariff(key);
    assert.ok(!t || !t.exact, key);
    assert.deepEqual(rules.rules[key].price, parkingSources.hackney.zones[key.split(':')[1]]?.price, key + ': the next build must keep this');
  }
  const p = planStay('hackney:A', THU, at(10), 120, false, false);
  assert.deepEqual([p.costMin, p.costMax, p.cost], [9.3, 15.8, null]);
});

test('Islington: its price is true before and after it goes up on 1 January 2027', () => {
  const t = plain(ruleTariff('islington:R'));
  assert.deepEqual([t.min, t.max], [4.35, null]);   // zone R in 2026; £4.95 from January
  assert.match(t.by, /from £4\.95 in 2027/);
  assert.match(t.note, /^From 1 January 2027 the base price is £4\.95–£8\.30 an hour by zone; until then it is £4\.35–£7\.30\. /);
  const { charges } = rules.boroughs.islington;
  // single figures shown with no date
  assert.equal(charges.dieselPerHour, undefined);
  assert.equal(charges.visitorFromPerHour, undefined);
});

test('the borough prices are the same in the sources, so the next build keeps them', () => {
  for (const [id, b] of Object.entries(rules.boroughs)) assert.deepEqual(b.charges, parkingSources[id].charges, id);
});

test('every rule in a borough with prices gets a tariff', () => {
  for (const [key, r] of Object.entries(rules.rules)) {
    const c = (rules.boroughs[r.borough] || {}).charges || {};
    const priced = c.model === 'flat' || (c.bands && c.bands.length) || c.byFuel || (c.range && c.range.min > 0) || (r.price && (r.price.perHour != null || (r.price.bands || []).length));
    const t = ruleTariff(key);
    if (!priced) continue;
    assert.ok(t, key + ' has prices but no tariff');
    assert.ok(t.min > 0 && (t.max === null || t.max >= t.min), key);
    assert.equal(t.exact, t.max === t.min, key);
  }
});

test('ruleTariff and planStay: a rule with its own emission bands (Westminster-style)', () => {
  const band = (b, perHour) => ({ band: b, co2: b === 1 ? '0–50 g/km' : 'over ' + b * 50 + ' g/km', perHour });
  ctx.setParkingRules({ boroughs: {
    w: { name: 'W', maxStayDefault: '4 hours', charges: { model: 'zone', note: 'By parent zone and CO2 band.', url: 'https://w.example/tariffs' } },
    v: { name: 'V', charges: { bands: [band(1, 1), band(2, 2)], url: 'https://v.example' } } },
  rules: {
    'w:G': { borough: 'w', zone: 'G', hours: 'Mon-Sat 8:30am-6:30pm', periods: [{ days: [1, 2, 3, 4, 5, 6], from: '08:30', to: '18:30' }],
      price: { bands: [band(1, 4.78), band(2, 6.2), band(3, 8.1), band(4, 9.5), band(5, 10.58)], note: 'Zone G', url: 'https://w.example/g.pdf' } },
    'w:D': { borough: 'w', zone: 'D', hours: 'Mon-Sat 8:30am-6:30pm', periods: [{ days: [1, 2, 3, 4, 5, 6], from: '08:30', to: '18:30' }],
      maxStay: '2 or 4 hours', price: { bands: [band(1, 2.2), band(2, 4.88)] } },
    'w:Z': { borough: 'w', zone: 'Z', hours: 'Mon-Sat 8:30am-6:30pm', periods: [{ days: [1, 2, 3, 4, 5, 6], from: '08:30', to: '18:30' }] },
    // the rule's own bands win over the borough's
    'v:A': { borough: 'v', zone: 'A', hours: 'x', periods: [{ days: [1, 2, 3, 4, 5, 6], from: '08:30', to: '18:30' }],
      price: { bands: [band(1, 3), band(2, 5)] } },
    'v:B': { borough: 'v', zone: 'B', hours: 'x', periods: [{ days: [1, 2, 3, 4, 5, 6], from: '08:30', to: '18:30' }] } } });
  try {
    const g = plain(ruleTariff('w:G'));
    assert.equal(g.basis, 'bands');
    assert.equal(g.min, 4.78);
    assert.equal(g.max, 10.58);
    assert.equal(g.exact, false);
    assert.equal(g.note, 'Zone G');
    assert.equal(g.url, 'https://w.example/g.pdf');
    assert.deepEqual(g.bands[0], { label: 'Band 1 (0–50 g/km)', perHour: 4.78 });
    assert.equal(g.bands.length, 5);
    assert.equal(plain(ruleTariff('w:D')).url, 'https://w.example/tariffs', 'the borough link when the rule has none');
    assert.equal(ruleTariff('w:Z'), null, "a 'zone' borough's rule with no price of its own");
    assert.deepEqual(plain(ruleTariff('v:A')).bands.map((b) => b.perHour), [3, 5]);
    assert.deepEqual(plain(ruleTariff('v:B')).bands.map((b) => b.perHour), [1, 2]);

    // 2 hours from Thursday 10:00 in zone G
    const p = planStay('w:G', THU, at(10), 120, false, false);
    assert.equal(p.status, 'ok');
    assert.equal(p.costMin, 9.56);
    assert.equal(p.costMax, 21.16);
    assert.equal(p.cost, null);
    assert.equal(p.perHour, null);
    // No maxStay of its own: the borough's 4 hour default applies
    assert.equal(p.maxStayMin, 240);
    assert.equal(planStay('w:G', THU, at(10), 300, false, false).status, 'maxstay');
    assert.equal(planStay('w:Z', THU, at(10), 300, false, false).status, 'maxstay');
    // A maxStay it can't read stays unknown, never the borough default
    assert.equal(planStay('w:D', THU, at(10), 300, false, false).maxStayMin, null);
    assert.equal(planStay('w:D', THU, at(10), 300, false, false).status, 'ok');
    // A borough with no default and a rule with no maxStay: no limit
    assert.equal(planStay('v:A', THU, at(10), 120, false, false).maxStayMin, null);
    // Nothing paid: exact £0 whatever the bands
    const sun = planStay('w:G', SUN, at(10), 120, false, false);
    assert.deepEqual([sun.cost, sun.costMin, sun.costMax], [0, 0, 0]);
  } finally {
    ctx.setParkingRules(rules);
  }
});

test('planStay: max stay falls back to the borough default (Lewisham)', () => {
  const noOwn = Object.keys(rules.rules).filter((k) => k.startsWith('lewisham:') && !rules.rules[k].maxStay && rules.rules[k].periods);
  assert.ok(noOwn.length > 0);
  for (const key of noOwn) assert.equal(planStay(key, THU, at(10), 60, false, false).maxStayMin, 240, key);
});

test('planStay agrees with isControlled minute by minute', () => {
  const keys = Object.keys(rules.rules);
  const starts = [[MON, at(0)], [THU, at(8, 45)], [FRI, at(17, 59)], [SAT, at(23, 30)], [SUN, at(12, 1)]];
  for (let i = 0; i < keys.length; i += 20) {
    const key = keys[i];
    for (const [day, minutes] of starts) {
      const p = planStay(key, day, minutes, 1440, false, false);
      const segs = plain(p.segments);
      assert.equal(segs[0].start, 0);
      assert.equal(segs[segs.length - 1].end, 1440);
      for (const s of segs) {
        for (let t = s.start; t < s.end; t += 1) {
          const abs = minutes + t;
          const want = isControlled(key, (day + Math.floor(abs / 1440)) % 7, abs % 1440, false, false);
          if (want !== s.status) assert.fail(`${key} day ${day} ${minutes}+${t}: ${s.status} ≠ ${want}`);
        }
      }
      for (let j = 1; j < segs.length; j++) {
        assert.equal(segs[j].start, segs[j - 1].end, key);
        assert.notEqual(segs[j].status, segs[j - 1].status, key + ' segments are merged');
      }
    }
  }
});

test('planStay is fast enough to plan hundreds of streets', () => {
  const keys = Object.keys(rules.rules).slice(0, 500);
  const t0 = performance.now();
  for (const key of keys) planStay(key, THU, at(8), 1440, false, false);
  const ms = performance.now() - t0;
  assert.ok(ms < 200, `500 × 24h plans took ${ms.toFixed(1)}ms`);
});

// ---- Park near here with no stay chosen: stayFromNow ----

test('stayFromNow: paid now, then free, then a paid stretch that hits the max stay', () => {
  const { stayFromNow } = ctx;
  // Lewisham E (Mon–Fri 9am–7pm, 4 hours max): Thursday 17:00 pays until 19:00, is free overnight,
  // and from Friday 9:00 can stay 4 more hours: leave by Friday 13:00.
  const p = stayFromNow('lewisham:E', THU, at(17), false, false);
  assert.equal(p.ok, true);
  assert.equal(p.now, 'ctrl');
  assert.deepEqual(plain(p.segments), [seg(0, 120, 'ctrl'), seg(120, 960, 'free'), seg(960, 1200, 'ctrl')]);
  assert.equal(p.untilMin, 1200);
  assert.equal(p.limit, 'maxstay');
  assert.equal(p.maxStayMin, 240);
  assert.equal(p.tariff.basis, 'from');
  assert.equal(p.tariff.min, 2.32);
  assert.equal(p.perHour, null);
  // Thursday 10:00: 9 hours of paid time left today, so the max stay ends it.
  const q = stayFromNow('lewisham:E', THU, at(10), false, false);
  assert.deepEqual(plain(q.segments), [seg(0, 240, 'ctrl')]);
  assert.equal(q.untilMin, 240);
  assert.equal(q.limit, 'maxstay');
});

test('stayFromNow: free now until the controls start, over the weekend', () => {
  const { stayFromNow } = ctx;
  // Saturday 10:00 in Lewisham E: free until Monday 9:00 (47 hours), then 4 hours paid.
  const p = stayFromNow('lewisham:E', SAT, at(10), false, false);
  assert.equal(p.now, 'free');
  assert.deepEqual(plain(p.segments), [seg(0, 2820, 'free'), seg(2820, 3060, 'ctrl')]);
  assert.equal(p.untilMin, 3060);
  // A shorter horizon sees only the free part, and nothing that ends it.
  const day = stayFromNow('lewisham:E', SAT, at(10), false, false, 1440);
  assert.deepEqual(plain(day.segments), [seg(0, 1440, 'free')]);
  assert.equal(day.untilMin, null);
  assert.equal(day.limit, null);
});

test('stayFromNow: permit-holders-only time ends the stay, or stops it starting', () => {
  const { stayFromNow } = ctx;
  // hf:G: paid 9am–10pm with 2 hours max, permit holders only 6:30–8pm. Sunday 17:00: 90 min paid.
  const g = stayFromNow('hf:G', SUN, at(17), false, false);
  assert.equal(g.ok, true);
  assert.deepEqual(plain(g.segments), [seg(0, 90, 'ctrl')]);
  assert.equal(g.untilMin, 90);
  assert.equal(g.limit, 'permit');
  const now = stayFromNow('hf:G', SUN, at(19), false, false);
  assert.equal(now.ok, false);
  assert.equal(now.now, 'permit');
  assert.deepEqual(plain(now.segments), []);
  assert.equal(now.untilMin, null);
  // hf:QQ is permit holders only Mon–Sat 9am–5pm: Saturday 18:00 is free until Monday 9:00.
  const qq = stayFromNow('hf:QQ', SAT, at(18), false, false);
  assert.deepEqual(plain(qq.segments), [seg(0, 2340, 'free')]);
  assert.equal(qq.untilMin, 2340);
  assert.equal(qq.limit, 'permit');
  assert.equal(stayFromNow('hf:QQ', SAT, at(10), false, false).ok, false);
});

test('stayFromNow: unclear hours stop it starting or end it; no controls have no limit', () => {
  const { stayFromNow } = ctx;
  const nope = stayFromNow('nope:Z', SUN, at(10), false, false);
  assert.equal(nope.ok, false);
  assert.equal(nope.now, 'unknown');
  assert.deepEqual(plain(nope.segments), []);
  ctx.setParkingRules({ boroughs: {}, rules: {
    'x:B': { hours: 'Mon-Sat 9am-7pm', periods: [{ days: [1, 2, 3, 4, 5, 6], from: '09:00', to: '19:00' }],
      unsure: [{ days: [0], from: '09:00', to: '13:30' }], maxStay: '1 hour', price: { perHour: 2 } },
    'x:D': { hours: '24h', maxStay: '4 hours', periods: [{ days: [0, 1, 2, 3, 4, 5, 6], from: '00:00', to: '24:00' }] },
    'x:E': { hours: '24h', periods: [{ days: [0, 1, 2, 3, 4, 5, 6], from: '00:00', to: '24:00' }], price: { perHour: 3 } },
    'x:F': { hours: 'No controls', periods: [] } } });
  try {
    // Saturday 18:30: 30 min paid, free from 7pm, then Sunday morning's hours are unclear.
    const b = stayFromNow('x:B', SAT, at(18, 30), false, false);
    assert.deepEqual(plain(b.segments), [seg(0, 30, 'ctrl'), seg(30, 870, 'free')]);
    assert.equal(b.untilMin, 870);
    assert.equal(b.limit, 'unknown');
    assert.equal(b.perHour, 2);
    // Paid round the clock: the max stay across midnight, or no limit without one.
    const d = stayFromNow('x:D', SAT, at(22), false, false);
    assert.deepEqual(plain(d.segments), [seg(0, 240, 'ctrl')]);
    assert.equal(d.limit, 'maxstay');
    const e = stayFromNow('x:E', SAT, at(22), false, false);
    assert.deepEqual(plain(e.segments), [seg(0, 7 * 1440, 'ctrl')]);
    assert.equal(e.untilMin, null);
    assert.equal(e.limit, null);
    const f = stayFromNow('x:F', SAT, at(22), false, false);
    assert.equal(f.now, 'free');
    assert.deepEqual(plain(f.segments), [seg(0, 7 * 1440, 'free')]);
    assert.equal(f.untilMin, null);
  } finally {
    ctx.setParkingRules(rules);
  }
});

test('stayFromNow: a bank holiday applies to the starting day only', () => {
  const { stayFromNow } = ctx;
  // hf:H on Christmas Day (a Friday) is free; Saturday 8:30am is paid again, 2 hours max.
  const p = stayFromNow('hf:H', FRI, at(21), false, '12-25');
  assert.deepEqual(plain(p.segments), [seg(0, 690, 'free'), seg(690, 810, 'ctrl')]);
  assert.equal(p.untilMin, 810);
  assert.equal(p.limit, 'maxstay');
});

// ---- The cost calculator's stays: stayFitsMax ----

test('stayFitsMax: only a paid stretch counts against the max stay', () => {
  const { stayFitsMax } = ctx;
  const THURSDAY = 4;
  // Lewisham E: 4 hours max, controlled until 19:00 on a Thursday.
  assert.equal(stayFitsMax('lewisham:E', THURSDAY, at(10), 240, false, false), true);
  assert.equal(stayFitsMax('lewisham:E', THURSDAY, at(10), 241, false, false), false);
  assert.equal(stayFitsMax('lewisham:E', THURSDAY, at(17), 600, false, false), true, '2h paid, then free');
  assert.equal(stayFitsMax('lewisham:E', SAT, at(10), 600, false, false), true, 'free all day');
});

test('stayFitsMax: an event day uses the rule’s event max stay', () => {
  const { stayFitsMax } = ctx;
  // H&F X: 8 hours normally, 1 hour on event days (Mon–Sun 9am–9:30pm).
  assert.equal(stayFitsMax('hf:X', SAT, at(12), 120, false, false), true);
  assert.equal(stayFitsMax('hf:X', SAT, at(12), 60, true, false), true);
  assert.equal(stayFitsMax('hf:X', SAT, at(12), 90, true, false), false);
  assert.equal(stayFitsMax('hf:X', SAT, at(21), 240, true, false), true, '30m paid, then free');
});

test('no zone is left off the map without saying so', () => {
  const sources = JSON.parse(readFileSync(new URL('tools/parking_sources.json', root), 'utf8')).boroughs;
  const readme = readFileSync(new URL('data/parking/README.md', root), 'utf8');
  const zones = JSON.parse(readFileSync(new URL('data/parking/zones.geojson', root), 'utf8')).features;
  const drawn = new Set(zones.filter((f) => f.properties.zone).map((f) => `${f.properties.b}:${f.properties.zone}`));
  for (const [bid, b] of Object.entries(sources)) {
    if (b.boundaryOnly) continue;
    const missing = Object.keys(b.zones || {}).filter((z) => !drawn.has(`${bid}:${z}`)).sort();
    const declared = Object.keys(b.notDrawn || {}).sort();
    assert.deepEqual(declared, missing, `${bid}: notDrawn must list exactly the undrawn zones`);
    for (const [code, why] of Object.entries(b.notDrawn || {})) assert.ok(why, `${bid}:${code} needs a reason`);
    if (declared.length) assert.ok(readme.includes(`| ${b.name} | ${Object.keys(b.notDrawn).join(', ')} |`), `${bid}: README table out of date`);
    if (b.partial) assert.ok(declared.length, `${bid} is partial but names no undrawn zone`);
  }
});

test('Hounslow: the zones once missing are drawn, with the later hours on Paxton Road', () => {
  const zones = JSON.parse(readFileSync(new URL('data/parking/zones.geojson', root), 'utf8')).features;
  const have = new Set(zones.filter((f) => f.properties.b === 'hounslow').map((f) => f.properties.zone));
  for (const z of ['BP', 'CC', 'CM', 'EC', 'EC1', 'CH', 'HW', 'OSR', 'NFTE']) assert.ok(have.has(z), z);
  const streets = JSON.parse(readFileSync(new URL('data/parking/hounslow/streets.geojson', root), 'utf8')).features;
  for (const name of ['Paxton Road', 'Short Road', 'Sutherland Road']) {
    assert.ok(streets.some((f) => f.properties.name === name && f.properties.rule === 'hounslow:CM-late'), name);
  }
  assert.equal(isControlled('hounslow:CM-late', SUN, at(19), false), 'ctrl');
  assert.equal(isControlled('hounslow:CM', SUN, at(19), false), 'free');
  assert.equal(isControlled('hounslow:CC', MON, at(17), false), 'ctrl');
  assert.equal(isControlled('hounslow:CC', SAT, at(17), false), 'free');
});

// ---- Hours that were only in a note, or applied on the wrong days ----

const ALL_DAYS = [0, 1, 2, 3, 4, 5, 6];

test('Hackney: Saturday mornings are controlled in B (2), E (2), F and M', () => {
  for (const z of ['B (2)', 'E (2)', 'F', 'M']) {
    const key = 'hackney:' + z;
    assert.equal(isControlled(key, SAT, at(8, 29), false), 'free', key);
    assert.equal(isControlled(key, SAT, at(8, 30), false), 'ctrl', key);
    assert.equal(isControlled(key, SAT, at(13, 29), false), 'ctrl', key);
    assert.equal(isControlled(key, SAT, at(13, 30), false), 'free', key);
    assert.equal(isControlled(key, MON, at(18, 29), false), 'ctrl', key);
    assert.equal(isControlled(key, SUN, at(10), false), 'free', key);
    assert.match(rules.rules[key].hours, /Sat 8\.30am-1\.30pm/);
  }
  // The council's map data splits its lines with <br>; the build keeps the ones that start with a day as hours.
  const cfg = parkingSources.hackney.hoursFromData;
  let text = 'Mon-Fri 8.30am-6.30pm<br>Sat 8.30am-1.30pm<br>Emirates Stadium events';
  for (const [pat, repl] of cfg.replace) text = text.replace(new RegExp(pat, 'g'), repl);
  assert.equal(text.split(cfg.noteAfter)[0], rules.rules['hackney:M'].hours);
});

test('Hackney: event days use the council’s event hours', () => {
  // [zone, Mon–Fri, Saturday, Sunday]: [from, to] on an event day, and whether the zone is controlled at 8pm Monday otherwise
  const wk = [at(8, 30), at(20, 30)];
  for (const [z, ...hours] of [['G', wk, [at(12), at(16, 30)], [at(12), at(16, 30)]], ['G2', wk, [at(8, 30), at(18, 30)], [at(12), at(16, 30)]],
    ['M', wk, [at(8, 30), at(16, 30)], [at(12), at(16, 30)]], ['K', wk, [at(12), at(18)], [at(12), at(18)]],
    ['N', [at(7, 30), at(20, 30)], [at(12), at(18)], [at(12), at(18)]], ['Q', wk, [at(12), at(18)], [at(12), at(18)]]]) {
    const key = 'hackney:' + z;
    [[MON, FRI], [SAT], [SUN]].forEach((days, i) => {
      for (const day of days) {
        const [from, to] = hours[i];
        assert.deepEqual([from - 1, from, to - 1, to].map((m) => isControlled(key, day, m, true)), ['free', 'ctrl', 'ctrl', 'free'], `${key} ${day}`);
      }
    });
    // Not an event day: evenings and Sundays are free
    assert.equal(isControlled(key, MON, at(20), false), 'free', key);
    assert.equal(isControlled(key, SUN, at(13), false), 'free', key);
    // An event day never frees a time the zone is normally controlled, but for weekends' own hours
    for (let m = 0; m < 1440; m += 30) if (isControlled(key, MON, m, false) === 'ctrl') assert.equal(isControlled(key, MON, m, true), 'ctrl', key);
    const r = rules.rules[key], zone = parkingSources.hackney.zones[z];
    assert.match(r.note, /^Event days are /);
    assert.deepEqual([r.event, r.note], [zone.event, zone.note], key + ': the next build must keep this');
  }
});

test('a street with longer hours than its zone shows as unknown, never free (Priory Gardens, Garratt Lane, Barmouth and Replingham Roads)', () => {
  for (const [key, day, m, normal] of [['haringey:Highgate Station A', SAT, at(12), at(11)],
    ['wandsworth:W3a', MON, at(14), at(11)], ['wandsworth:S2', MON, at(10), at(14)], ['wandsworth:L1', SAT, at(12), at(12)], ['wandsworth:L2a', SAT, at(15, 59), at(12)]]) {
    assert.equal(isControlled(key, day, m, false), 'unknown', key);
    assert.ok(['ctrl', 'permit'].includes(isControlled(key, MON, normal, false)), key);
    assert.equal(isControlled(key, SUN, at(12), false), 'free', key);
    const z = parkingSources[key.split(':')[0]].zones[key.split(':')[1]];
    assert.deepEqual([rules.rules[key].unsure, rules.rules[key].note], [z.unsure, z.note], key + ': the next build must keep this');
  }
});

test('Alma Terrace has its own hours, so the zone around it is certain', () => {
  const streets = JSON.parse(readFileSync(new URL('data/parking/wandsworth/streets.geojson', root), 'utf8')).features;
  const alma = streets.filter((f) => f.properties.name === 'Alma Terrace' && f.properties.zone === 'D5a');
  assert.ok(alma.length && alma.every((f) => f.properties.rule === 'wandsworth:D5a-alma'));
  assert.equal(isControlled('wandsworth:D5a-alma', SAT, at(12), false), 'ctrl');
  assert.equal(isControlled('wandsworth:D5a', SAT, at(12), false), 'free');
  assert.equal(isControlled('wandsworth:D5a', MON, at(10, 30), false), 'permit');
});

test('zones drawn as a list of streets: no other road has their hours, and doubtful hours are unknown', () => {
  const extra = JSON.parse(readFileSync(new URL('tools/parking_lists/extra_zones.geojson', root), 'utf8')).features.map((f) => f.properties);
  assert.ok(extra.length > 100);
  for (const b of new Set(extra.map((p) => p.b))) {
    const only = Object.fromEntries(extra.filter((p) => p.b === b && p.only).map((p) => [p.zone, new Set(p.only)]));
    for (const f of JSON.parse(readFileSync(new URL(`data/parking/${b}/streets.geojson`, root), 'utf8')).features) {
      const names = only[f.properties.zone];
      if (names) assert.ok(names.has(f.properties.name), `${b}:${f.properties.zone} ${f.properties.name}`);
    }
  }
  for (const p of extra) assert.ok(p.source && p.read && rules.rules[`${p.b}:${p.zone}`], `${p.b}:${p.zone}`);
  for (const key of ['bromley:PGE', 'bromley:Z1', 'hillingdon:RL4', 'hillingdon:RM2', 'bd:CH (3)']) {
    for (const day of ALL_DAYS) assert.equal(isControlled(key, day, at(12), false), 'unknown', key);
  }
  assert.equal(isControlled('bromley:BEC', SUN, at(23, 59), false), 'ctrl');
  assert.equal(isControlled('hillingdon:E', MON, at(12), false, '12-28'), 'free');
});

test('RBKC zone 8: weekend event hours apply on event days only', () => {
  const key = 'rbkc:8';
  assert.equal(isControlled(key, SUN, at(12), false), 'free');
  assert.equal(isControlled(key, SAT, at(18, 29), false), 'ctrl');
  assert.equal(isControlled(key, SAT, at(18, 30), false), 'free');
  assert.equal(isControlled(key, MON, at(21, 59), false), 'ctrl');
  for (const day of ALL_DAYS) {
    assert.equal(isControlled(key, day, at(8, 29), true), 'free');
    assert.equal(isControlled(key, day, at(8, 30), true), 'ctrl');
    assert.equal(isControlled(key, day, at(21, 59), true), 'ctrl');
    assert.equal(isControlled(key, day, at(22), true), 'free');
  }
  const z = parkingSources.rbkc.zones['8'], r = rules.rules[key];
  for (const f of ['hours', 'periods', 'event', 'note']) assert.deepEqual(r[f], z[f], f + ': the next build must keep this');
});

// The weekly hours a text gives, as [{ said, days, from, to }]; `days` is empty when it names none.
function saidHours(text) {
  const names = ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat'], day = '(' + names.join('|') + ')[a-z]*';
  const t = text.toLowerCase().replace(/[–—]/g, '-').replace(/(\d)\.(\d\d)/g, '$1:$2')
    .replace(/12 ?(noon|midday)|\bnoon\b|\bmidday\b/g, '12pm').replace(/\bmidnight\b/g, '24:00');
  const out = [];
  for (const clause of t.split(/;|\.(?:\s|$)/)) {
    const marks = [], spans = [];
    for (const m of clause.matchAll(new RegExp(`\\b${day}(?:\\s*(?:-|to)\\s*${day})?\\b|every ?day|daily|\\bweekends?\\b`, 'g'))) {
      let days = m[0].startsWith('weekend') ? [0, 6] : ALL_DAYS;
      if (m[1]) {
        days = [names.indexOf(m[1])];
        if (m[2]) for (let d = days[0]; d !== names.indexOf(m[2]);) days.push(d = (d + 1) % 7);
      }
      marks.push({ at: m.index, days });
    }
    const time = '(\\d{1,2})(?::?(\\d\\d))?\\s*(am|pm)?';
    for (const m of clause.matchAll(new RegExp(`(?<![\\d:])${time}\\s*(?:-|to|and|until)\\s*${time}(?![\\d:])`, 'g'))) {
      if (!m[3] && !m[6] && !(m[2] && m[5])) continue;   // '30-78 Great Chertsey Road'
      const mins = (h, min, ap) => (ap ? (h % 12) + (ap === 'pm' ? 12 : 0) : +h) * 60 + +(min || 0);
      const from = mins(m[1], m[2], m[3] || (m[6] && 'am')), to = mins(m[4], m[5], m[6]) || 1440;
      spans.push({ said: m[0].trim(), at: m.index, from, to });
    }
    // Days written before a time belong to it; otherwise the days after it do.
    const before = spans.length && marks.length && marks[0].at < spans[0].at;
    spans.forEach((s, i) => {
      const lo = before ? (i ? spans[i - 1].at : -1) : s.at, hi = before ? s.at : i + 1 < spans.length ? spans[i + 1].at : Infinity;
      const own = marks.filter((m) => m.at > lo && m.at < hi);
      out.push({ said: s.said, from: s.from, to: s.to, days: [...new Set((own.length ? own : marks).flatMap((m) => m.days))] });
    });
  }
  return out;
}

// The hours in a rule's note that none of its periods (normal, permit, unknown or event) cover.
function hoursOnlyInNote(rule) {
  const mins = (s) => +s.slice(0, 2) * 60 + +s.slice(3);
  const periods = [].concat(rule.periods || [], rule.permit || [], rule.unsure || [], rule.event ? rule.event.periods : []);
  const covers = (s) => (day) => {
    for (let m = s.from; m < s.to; m += 15) if (!periods.some((p) => p.days.includes(day) && mins(p.from) <= m && m < mins(p.to))) return false;
    return true;
  };
  return saidHours(rule.note || '').filter((s) => (s.days.length ? !s.days.every(covers(s)) : !ALL_DAYS.some(covers(s)))).map((s) => s.said);
}

test('no rule keeps weekly hours only in its note', () => {
  // The check itself: it finds what was wrong, and is content once it's fixed.
  const weekdays = [{ days: [1, 2, 3, 4, 5], from: '08:30', to: '18:30' }], sat = { days: [6], from: '08:30', to: '13:30' };
  assert.deepEqual(hoursOnlyInNote({ note: 'Sat 8.30am-1.30pm.', periods: weekdays }), ['8:30am-1:30pm']);
  assert.deepEqual(hoursOnlyInNote({ note: 'Sat 8.30am-1.30pm.', periods: weekdays.concat(sat) }), []);
  assert.deepEqual(hoursOnlyInNote({ note: 'Resident bays: 0830 - 1830 Mon - Fri.', periods: weekdays }), []);
  assert.equal(hoursOnlyInNote({ note: '1pm to 4pm on Saturdays is shown as unknown.', periods: weekdays.concat(sat) }).length, 1);

  const known = {
    // August bank holiday weekend only (Notting Hill Carnival); periods can't hold a date.
    'brent:KC': 'carnival', 'brent:KG': 'carnival', 'brent:KQ': 'carnival', 'brent:KR_1': 'carnival', 'brent:KR_2': 'carnival',
    // Longer hours for resident bays only; these rules follow the paid-for bays.
    'camden:CAF (1)': 'resident bays', 'westminster:A2': 'resident bays', 'westminster:B5': 'resident bays',
    'westminster:C/B1': 'resident bays', 'westminster:C1': 'resident bays', 'westminster:C2': 'resident bays',
    'hf:R': 'single yellow lines, not bays; the roads it names are hf:R-ext',
    'hounslow:CM': 'the roads it means are hounslow:CM-late',
    'wandsworth:L2b': 'about Garratt Lane, which has no street in L2b',
    'lewisham:S': 'about how the council’s table reads; the periods are right'
  };
  const found = Object.keys(rules.rules).filter((k) => hoursOnlyInNote(rules.rules[k]).length);
  assert.deepEqual(found.filter((k) => !known[k]).map((k) => `${k}: ${rules.rules[k].note}`), [], 'add these hours to the rule’s periods (or unsure)');
  assert.deepEqual(Object.keys(known).filter((k) => !found.includes(k)), [], 'no longer exceptions: take them off the list');
});

// ---- The price for one car: tariffForCar ----

const { tariffForCar, co2Range, co2Ranges, CAR_PRICES, CAR_FUELS } = ctx;
const carFor = (key, car) => plain(tariffForCar(key, car));
const PETROL = { fuel: 'Petrol', firstUsed: '2016-05-01' };
const DIESEL_OLD = { fuel: 'DIESEL', firstUsed: '2012-05', euro: 'Euro 5' };
const DIESEL_NEW = { fuel: 'Diesel', firstUsed: '2018-05-01', euro: 'EURO 6 AD' };
const EV = { fuel: 'Electric', firstUsed: '2022-01-01' };
const co2 = (car, n) => ({ ...car, co2: n });
// [min, max] of the answer, which must say `exact` just when they're equal
const pricesOf = (key, car) => {
  const t = carFor(key, car);
  assert.equal(t.exact, t.min === t.max, key);
  return t.exact ? t.min : [t.min, t.max];
};
const priced = Object.keys(rules.rules).filter((k) => ruleTariff(k));

test('every CO2 band in the data can be read, with no gap or unknown overlap', () => {
  const sets = [];
  for (const [id, b] of Object.entries(rules.boroughs)) if (b.charges && b.charges.bands) sets.push([id, b.charges.bands.map((x) => x.co2)]);
  for (const [k, r] of Object.entries(rules.rules)) if (r.price && r.price.bands) sets.push([k, r.price.bands.map((x) => x.co2)]);
  for (const [id, c] of Object.entries(CAR_PRICES)) if (c.co2) sets.push([id, plain(c.co2)]);
  assert.ok(sets.length > 8);
  for (const [name, texts] of sets) {
    for (const t of texts) assert.ok(co2Range(t), `${name}: can't read ${t}`);
    const ranges = plain(co2Ranges(texts).map((r) => [r[0], r[1] === Infinity ? 'up' : r[1]]));
    assert.equal(ranges[0][0], 0, name);
    assert.equal(ranges.at(-1)[1], 'up', name);
    const both = (CAR_PRICES[name.split(':')[0]] || {}).edges || [];
    for (let i = 1; i < ranges.length; i++) {
      const end = ranges[i - 1][1], start = ranges[i][0];
      if (start === end + 1) continue;
      for (let n = Math.min(start, end + 1); n <= Math.max(start - 1, end); n++) assert.ok(plain(both).includes(n), `${name}: ${n} g/km (${texts[i - 1]} / ${texts[i]})`);
    }
  }
  assert.equal(co2Range('Band 4'), null);
  assert.equal(co2Range(undefined), null);
});

test('tariffForCar: with no car, or nothing known of it, it is ruleTariff', () => {
  for (const key of Object.keys(rules.rules)) {
    const base = plain(ruleTariff(key));
    const want = base && { ...base, forCar: false };
    for (const car of [undefined, null, {}, { fuel: null, engineSize: null, firstUsed: null, co2: null, euro: null }, { fuel: 'Steam' },
      { fuel: 'Other', engineSize: 1998 }, { fuel: 'constructor' }, { fuel: 7, co2: '120', firstUsed: 'unknown', euro: 'n/a' }, { engineSize: 998 }]) {
      assert.deepEqual(plain(tariffForCar(key, car)), want, key + ' ' + JSON.stringify(car));
    }
  }
  assert.equal(tariffForCar('nope:Z', PETROL), null);
  assert.equal(tariffForCar('camden:CAB', PETROL), null);
});

test('tariffForCar: petrol, diesel and electric cars in every borough that prices by car', () => {
  // key, petrol, petrol 120 g/km, old diesel, old diesel 120, Euro 6 diesel, Euro 6 diesel 120, electric
  for (const [key, ...want] of [
    ['hf:A', [2.8, 7], [4, 4.5], [3.8, 8], [5, 5.5], [3.8, 8], [5, 5.5], 2.8],
    ['hounslow:AC', [1.6, 4], 3.4, [2, 4.4], 3.8, [2, 4.4], 3.8, 1.6],
    ['newham:B (1)', [2, 5.6], 3.8, [3, 6.6], 4.8, [3, 6.6], 4.8, 2],
    ['westminster:A1', [3.29, 7.28], 5.35, [4.94, 10.92], 8.03, [3.29, 7.28], 5.35, 3.29],
    ['lewisham:C', [2.32, 4.64], 2.78, [4.94, 7.26], 5.4, [2.32, 4.64], 2.78, 1.74],
    ['lewisham:B1/B2', [3.36, 5.69], 3.83, [5.98, 8.31], 6.45, [3.36, 5.69], 3.83, 2.79],
    ['haringey:Alexandra Palace', 2.6, 2.6, 3.38, 3.38, 3.38, 3.38, 2.6],
    ['southwark:C1', 8.6, 8.6, 13.4, 13.4, [8.6, 13.4], [8.6, 13.4], 8.6],
    ['southwark:B', 5.7, 5.7, 9.2, 9.2, [5.7, 9.2], [5.7, 9.2], 5.7],
    ['towerhamlets:A1', 6.8, 6.8, 10.2, 10.2, 10.2, 10.2, 6.8],
    ['croydon:Centre', [1.12, 4.25], [1.27, 3.61], [1.5, 4.25], [1.5, 4.25], [1.12, 4.25], [1.27, 3.61], [1.12, 3.18]],
    ['ealing:A', [1.14, 4.86], [1.45, 3.88], [1.35, 5.19], [1.68, 3.74], [1.14, 4.86], [1.45, 3.88], [1.14, 2.6]],
    ['lambeth:A', [5.68, 12.32], [7.49, 8.24], [9.94, 21.57], [13.1, 14.41], [9.94, 21.57], [13.1, 14.41], [5.68, 6.25]],
    ['greenwich:AH', [1.1, 8.3], [2, 5.8], [1.1, 8.3], [2, 5.8], [1.1, 8.3], [2, 5.8], [1.1, 2.9]],
    ['islington:A', [6.65, null], [6.65, null], [11.8, null], [11.8, null], [11.8, null], [11.8, null], [4.35, null]],
    ['city:City', 7.2, 7.2, 10, 10, 7.2, 7.2, 5],
    ['rbkc:1', [2.5, 7.4], [2.5, 7.4], [2.9, 8.4], [2.9, 8.4], [2.9, 8.4], [2.9, 8.4], [1.9, 5.6]],
    ['hackney:A', 5.7, 5.7, 7.9, 7.9, 6.75, 6.75, 4.65],
    ['hackney:N', [2.5, 3.85], [2.5, 3.85], [4.65, 5.9], [4.65, 5.9], [3.65, 4.9], [3.65, 4.9], [1.95, 2.7]],
    // Its page couldn't be read: a diesel's price is the least it can be
    ['enfield:Arnos Grove', 3.3, 3.3, [3.3, null], [3.3, null], [3.3, null], [3.3, null], 3.3]
  ]) {
    const cars = [PETROL, co2(PETROL, 120), DIESEL_OLD, co2(DIESEL_OLD, 120), DIESEL_NEW, co2(DIESEL_NEW, 120), EV];
    assert.deepEqual(cars.map((c) => pricesOf(key, c)), want, key);
  }
  // One price for every car, confirmed on the council's page
  for (const key of priced.filter((k) => (CAR_PRICES[k.split(':')[0]] || {}).same)) {
    for (const car of [PETROL, co2(DIESEL_OLD, 200), EV]) assert.deepEqual(carFor(key, car), { ...plain(ruleTariff(key)), forCar: false }, key);
  }
});

test('tariffForCar: band edges', () => {
  const at120 = (key, n) => pricesOf(key, co2(PETROL, n));
  assert.deepEqual([1, 90, 91, 150, 151, 255, 256, 900].map((n) => at120('westminster:A1', n)), [3.9, 3.9, 5.35, 5.35, 6.01, 6.01, 7.28, 7.28]);
  // Hounslow's 'over 226' follows a band that ends at 225: 226 is in the top band
  assert.equal(at120('hounslow:AC', 226), at120('hounslow:AC', 300));
  assert.ok(at120('hounslow:AC', 225) < at120('hounslow:AC', 226));
  // H&F's page puts these three figures in two bands each
  for (const n of [120, 186, 225]) assert.ok(Array.isArray(at120('hf:A', n)), String(n));
  for (const n of [119, 121, 185, 187, 224, 226]) assert.ok(!Array.isArray(at120('hf:A', n)), String(n));
});

test('tariffForCar: partial facts', () => {
  // an electric car is 0 g/km with no figure, or whatever the record says; a petrol car's 0 is a blank
  assert.equal(pricesOf('hf:A', { fuel: 'ELECTRICITY', co2: 50 }), 2.8);
  assert.deepEqual(pricesOf('westminster:A1', { fuel: 'PETROL', co2: 0 }), [3.29, 7.28]);
  // a hybrid isn't electric
  assert.deepEqual(pricesOf('westminster:A1', { fuel: 'HYBRID ELECTRIC' }), [3.29, 7.28]);
  assert.equal(pricesOf('westminster:A1', { fuel: 'Hybrid Electric (Clean)', co2: 40 }), 3.9);
  // a diesel of unknown age may be one that pays half as much again
  assert.deepEqual(pricesOf('westminster:A1', { fuel: 'Diesel', co2: 120 }), [5.35, 8.03]);
  assert.deepEqual(pricesOf('westminster:A1', { fuel: 'Diesel', co2: 120, firstUsed: '2015' }), 5.35);
  assert.deepEqual(pricesOf('westminster:A1', { fuel: 'Diesel', co2: 120, firstUsed: '2014-12' }), 8.03);
  // emissions without the fuel: it may be a diesel
  assert.deepEqual(pricesOf('hounslow:AC', { co2: 120 }), [3.4, 3.8]);
  // the age of a petrol car, in the City
  assert.deepEqual(['2004-12', '2005-01', undefined].map((firstUsed) => pricesOf('city:City', { fuel: 'Petrol', firstUsed })), [10, 7.2, [7.2, 10]]);
  assert.deepEqual(['2014-12', '2015-01', undefined].map((firstUsed) => pricesOf('city:City', { fuel: 'Diesel', firstUsed })), [10, 7.2, [7.2, 10]]);
  // Euro standards as DVLA writes them; age alone can't show a diesel is Euro 6, but can show it isn't
  const lew = (o) => pricesOf('lewisham:C', { fuel: 'Diesel', co2: 120, ...o });
  for (const euro of ['Euro 6', 'EURO 6 AD', 'euro 6d', 'Euro VI']) assert.equal(lew({ euro }), 2.78, euro);
  for (const euro of ['Euro 5', 'EURO 4', 'Euro V']) assert.equal(lew({ euro }), 5.4, euro);
  assert.deepEqual(lew({ firstUsed: '2020-01' }), [2.78, 5.4]);
  assert.equal(lew({ firstUsed: '2007-12' }), 5.4);
  // no engine-size price is ever used
  assert.deepEqual(carFor('newham:B (1)', { ...PETROL, engineSize: 998 }), carFor('newham:B (1)', PETROL));
});

test('tariffForCar: the fuel names DVSA and DVLA use', () => {
  const kinds = { Diesel: 'diesel', 'HEAVY OIL': 'diesel', PETROL: 'petrol', Electric: 'electric', ELECTRICITY: 'electric', 'Fuel cells': 'hydrogen',
    'Electric Diesel': 'dieselmix', 'Gas Diesel': 'dieselmix', 'Hybrid Electric (Clean)': 'hybrid', 'HYBRID ELECTRIC': 'hybrid',
    Gas: 'gas', 'Gas Bi-Fuel': 'gas', LPG: 'gas', CNG: 'gas', LNG: 'gas', Steam: null, Other: null, '': null };
  for (const [fuel, kind] of Object.entries(kinds)) for (const f of [fuel, fuel.toUpperCase(), fuel.toLowerCase()]) assert.equal(ctx.carKnown({ fuel: f }).kind, kind, f);
  assert.equal(CAR_FUELS.STEAM, undefined);
  // a diesel hybrid is neither an electric car nor certainly a diesel
  assert.deepEqual(pricesOf('towerhamlets:A1', { fuel: 'Electric Diesel' }), [6.8, 10.2]);
  assert.deepEqual(pricesOf('rbkc:1', { fuel: 'Electric Diesel' }), [2.9, 8.4]);
});

test('tariffForCar: never surer than the facts, in any rule', () => {
  const fuels = [undefined, 'Petrol', 'Diesel', 'Electric', 'Hybrid Electric', 'Electric Diesel', 'Gas', 'Fuel cells'];
  const full = [];
  for (const fuel of fuels) for (const n of [undefined, 1, 95, 120, 139, 226]) {
    if (n && /^(Electric|Fuel cells)$/.test(fuel)) continue;   // always 0
    for (const [firstUsed, euro] of [['1999-01', undefined], ['2004-06', 'Euro 3'], ['2012-05', 'Euro 5'], ['2018-05', 'Euro 6'], [undefined, undefined]]) full.push({ fuel, co2: n, firstUsed, euro });
  }
  const top = (t) => (t.max === null ? Infinity : t.max);
  const seen = new Set();
  for (const key of priced) {
    const r = rules.rules[key], id = r.borough;
    if ((CAR_PRICES[id] || {}).same) continue;
    const sig = JSON.stringify([id, r.price, ['U', 'N'].includes(r.zone) && r.zone]);
    if (seen.has(sig)) continue;   // priced just as one already checked
    seen.add(sig);
    for (const car of full) {
      const t = tariffForCar(key, car), say = key + ' ' + JSON.stringify(car);
      assert.ok(t.min > 0 && top(t) >= t.min, say);
      assert.equal(t.exact, t.min === t.max, say);
      assert.ok(t.exact || t.by, say);
      assert.equal(typeof t.forCar, 'boolean', say);
      if (!t.forCar) continue;
      // Taking a fact away may only widen the answer
      for (const f of ['fuel', 'co2', 'firstUsed', 'euro']) {
        if (car[f] === undefined) continue;
        const less = tariffForCar(key, { ...car, [f]: undefined });
        if (!less.forCar) continue;
        assert.ok(less.min <= t.min && top(less) >= top(t), `${say} without ${f}: ${less.min}-${less.max}, with: ${t.min}-${t.max}`);
      }
    }
    // A diesel is never given one certain price unless the council's page settles it
    if (!CAR_PRICES[id]) assert.equal(tariffForCar(key, DIESEL_NEW).exact, false, key);
  }
});

test('CAR_PRICES: each entry has its source, and still matches rules.json', () => {
  for (const [id, c] of Object.entries(CAR_PRICES)) {
    assert.ok(rules.boroughs[id], id);
    assert.match(c.url, /^https:\/\/[^ ]+$/, id);
    assert.match(c.checked, /^\d{4}-\d\d-\d\d$/, id);
    const charges = rules.boroughs[id].charges || {};
    if (c.extra) assert.ok(charges[c.extra] > 0, id + ': ' + c.extra);
    if (c.same) assert.ok(!charges.bands && !charges.byFuel && !charges.dieselPerHour, id + ' prices by car after all');
    const own = [...new Set(priced.filter((k) => k.startsWith(id + ':') && (rules.rules[k].price || {}).perHour != null).map((k) => String(rules.rules[k].price.perHour)))];
    const table = c.totals || (c.areas && !c.areas.any && c.areas);
    if (table) for (const p of own) assert.ok(table[p], `${id}: no car prices for a rule at £${p}`);
    const bands = c.co2 || (charges.bands || []).map((b) => b.co2);
    for (const rows of Object.values(c.areas || {})) for (const area of rows) for (const row of area) assert.equal(row.length, bands.length, id);
  }
  const col = (id) => rules.boroughs[id].charges.bands.map((b) => b.perHour);
  assert.deepEqual(plain(CAR_PRICES.lewisham.areas['2.32'][0][0]), col('lewisham'));
  assert.deepEqual(plain(CAR_PRICES.rbkc.columns.any[0]), ['electric', 'petrol', 'diesel'].map((f) => rules.boroughs.rbkc.charges.byFuel[f]));
  // With no car set, the price is everything a car might pay, in the boroughs whose data holds it all
  for (const key of priced.filter((k) => /^(croydon|ealing|greenwich|rbkc|hackney|city):/.test(k))) {
    const t = ruleTariff(key), r = rules.rules[key], c = CAR_PRICES[r.borough];
    const all = plain(ctx.carPrices(r, c, rules.boroughs[r.borough].charges, t, ctx.carKnown(null))).prices;
    assert.deepEqual([t.min, t.max], [Math.min(...all), Math.max(...all)], key);
  }
});

// ---- The bays the app shows, whose hours are rules of their own (tools/build_bays.py) ----

const bayFile = (name) => JSON.parse(readFileSync(new URL(`data/bays/${name}.json`, root), 'utf8'));
const bayIndex = bayFile('index');
const bays = bayIndex.tiles.flatMap(bayFile);

test('every bay’s rule is in the index', () => {
  assert.deepEqual([...new Set(bays.filter((b) => b.r && !bayIndex.rules[b.r]).map((b) => b.r))], []);
});

test('a Hackney pay bay’s bank holidays are its zone’s: unknown where the zone’s are', () => {
  const borough = rules.boroughs.hackney.bankHolidays, unknown = new Set();
  for (const bay of bays) {
    if (bay.b !== 'hackney' || !['paid', 'shared'].includes(bay.k) || !bay.z) continue;
    const parts = Object.values(rules.rules).filter((r) => r.borough === 'hackney' && !r.permitOnly && r.zone.replace(/ \(\d+\)$/, '') === bay.z);
    if (!parts.length) continue;
    const zone = [...new Set(parts.map((r) => r.bankHolidays || borough))];
    assert.equal(bayIndex.rules[bay.r].bankHolidays || borough, zone.length === 1 ? zone[0] : 'unknown', `${bay.s}, zone ${bay.z}`);
    if (bayIndex.rules[bay.r].bankHolidays === 'unknown') unknown.add(bay.i);
  }
  assert.equal(unknown.size, 306);
});

test('bay hours in two parts of the day are both on the same days', () => {
  ctx.setParkingRules({ ...rules, rules: bayIndex.rules });
  try {
    const key = Object.keys(bayIndex.rules).find((k) => bayIndex.rules[k].hours === 'mon-fri 10:00 - 16:00 & 19:00 - 23:00, sat & sun 09:30-23:00');
    const WED = 3;
    assert.equal(isControlled(key, WED, at(20)), 'ctrl');
    assert.equal(isControlled(key, WED, at(17)), 'free');
    assert.equal(isControlled(key, SAT, at(17)), 'ctrl');
    assert.equal(isControlled(key, SUN, at(9)), 'free');
  } finally {
    ctx.setParkingRules(rules);
  }
});
