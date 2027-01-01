// Scores a version of the home screen against real streets. Usage: node check.mjs v1 [--places] [--n=300]
// Each rule is about what goes wrong for a driver, and is worked out from the streets, not from the design's own cut-offs.
import fs from 'node:fs'; import { area, pieces } from './engine.mjs';
const v = process.argv[2] || 'v1', N = Number((process.argv.find((x) => x.startsWith('--n=')) || '--n=300').slice(4));
const RADIUS = Number((process.argv.find((x) => x.startsWith('--r=')) || '--r=500').slice(4)), FAULT = (process.argv.find((x) => x.startsWith('--fault=')) || '').slice(8);
const real = (await import(`./design-${v}.mjs`)).default, here = (f) => new URL(f, import.meta.url);
// Deliberate mistakes, to prove the rules notice them: node check.mjs v2 --fault=late
const FAULTS = {
  late: (d) => ({ ...d, turn: d.turn == null ? null : d.turn + 2 }), fine: (d) => ({ ...d, blocks: d.blocks.map((b) => (b.c === 'pay' ? { ...b, c: 'free' } : b)) }),
  waste: (d) => ({ ...d, blocks: d.blocks.map((b) => (b.c === 'free' ? { ...b, c: 'pay' } : b)) }), silent: (d) => (d.state === 'signs' ? { ...d, state: 'pay' } : d),
  nopay: (d) => ({ ...d, blocks: d.blocks.map((b) => (b.c === 'permit' ? { ...b, c: 'pay' } : b)) }), event: (d) => ({ ...d, notes: [] }), messy: (d) => ({ ...d, sub: d.sub + ' on most streets near here' }),
};
const design = FAULT ? (...x) => FAULTS[FAULT](real(...x)) : real;
const wide = (t, px) => t.length * px;
export const RULES = {
  fine:   ['Says free, but most streets aren’t', (d, T) => T.some((t, i) => d.at(i) === 'free' && t.free < 0.5)],
  waste:  ['Says pay, but a quarter of streets are free', (d, T) => T.some((t, i) => d.at(i) === 'pay' && t.free >= 0.25)],
  nopay:  ['Says pay, but there’s almost nowhere to pay', (d, T) => T.some((t, i) => d.at(i) === 'pay' && t.pay < 0.1)],
  silent: ['Doesn’t admit we don’t know', (d, T, a) => (!a.metres && d.state !== 'signs') || T.some((t, i) => ['pay', 'free', 'some', 'permit'].includes(d.at(i)) && t.none + t.unknown >= 0.5)],
  late:   ['The change time is over 15 minutes out', (d, T, a) => { if (d.turn == null) return false; const ok = (q) => a.at(q).free >= 0.5; return ![-1, 0, 1].some((k) => ok(d.turn + k) !== ok(d.turn + k - 1)); }],
  event:  ['Event-day zone, and it doesn’t say so', (d, T, a) => (a.event >= 0.1 || a.stadium) && !(d.notes || []).includes('event')],
  charge: ['Congestion Charge applies now, and it doesn’t say so', (d, T, a, q, bh) => a.inCharge && !bh && a.charged(q) && !(d.notes || []).includes('charge')],
  messy:  ['Too much to read (blocks, labels or line too long)', (d) => d.blocks.length > 5 || d.ticks.some((t, i) => i && t.x - d.ticks[i - 1].x < (wide(t.t, 8) + wide(d.ticks[i - 1].t, 8)) / 2 + 4) || wide(d.head, 9.4) + 8 + wide(d.sub, 7.7) > 384],
};
function score(list, bh) {
  const miss = Object.fromEntries(Object.keys(RULES).map((k) => [k, 0])); let n = 0, bad = 0; const now = { n: 0, bad: 0 }; const per = [];
  for (const [name, why, type, lat, lng] of list) {
    const a = { ...area(lat, lng, RADIUS, bh), stadium: type === 'event' }, mine = {}; let pb = 0;
    for (let q0 = 0; q0 < 672; q0 += 2) {
      const d = design(a, q0, bh), T = Array.from({ length: 96 }, (_, i) => a.at(q0 + i));
      d.at = (i) => (d.blocks.length ? (d.blocks.find((b) => q0 + i >= b.from && q0 + i < b.to) || {}).c : d.state);
      let any = false; now.n++; if ([0, 1].some((i) => { const t = T[i], c = d.state, x = t.none + t.unknown >= 0.5; return (c === 'free' && t.free < 0.5) || (c === 'pay' && (t.free >= 0.25 || t.pay < 0.1)) || (c !== 'signs' && (x || !a.metres)); })) now.bad++; for (const k in RULES) if (RULES[k][1](d, T, a, q0, bh)) { miss[k]++; mine[k] = (mine[k] || 0) + 1; any = true; }
      n++; if (any) { bad++; pb++; }
    }
    per.push([name, type, 1 - pb / 336, mine]);
  }
  return { n, now: 1 - now.bad / now.n, pass: 1 - bad / n, miss: Object.fromEntries(Object.entries(miss).map(([k, x]) => [k, x / n])), per, clean: per.filter((p) => p[2] >= 0.95).length };
}
// The same random places every time, spread by street length. Those with a zone are scored apart, as that's where people look for parking.
let seed = 20270101; const rnd = () => ((seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648);
const spots = Array.from({ length: N }, () => { const s = pieces[Math.floor(rnd() * pieces.length)]; return [s.name || '?', s.b, 'random', s.y / 111300, s.x / 69300]; });
const named = JSON.parse(fs.readFileSync(here('places.json'))), pc = (x) => (x * 100).toFixed(x && x < 0.1 ? 1 : 0) + '%';
const sets = { 'Places we chose': score(named), 'Random places': score(spots), 'Places we chose, bank holiday': score(named, true) };
console.log(`\nDesign ${v}\n`); const pad = (s, n) => String(s).padEnd(n);
console.log(pad('', 52) + Object.keys(sets).map((k) => k.padStart(31)).join(''));
console.log(pad('Screens with nothing wrong', 52) + Object.values(sets).map((s) => pc(s.pass).padStart(31)).join(''));
console.log(pad('Headline right for this moment', 52) + Object.values(sets).map((s) => pc(s.now).padStart(31)).join(''));
for (const k in RULES) console.log(pad('  ' + RULES[k][0], 52) + Object.values(sets).map((s) => pc(s.miss[k]).padStart(31)).join(''));
console.log(pad('Places right at least 95% of the week', 52) + Object.values(sets).map((s) => `${s.clean} of ${s.per.length}`.padStart(31)).join(''));
console.log('Screens checked: ' + Object.values(sets).reduce((a, s) => a + s.n, 0));
if (process.argv.includes('--places')) for (const [n, , p, m] of sets['Places we chose'].per) console.log(pad(n, 20), pc(p).padStart(5), Object.entries(m).map(([k, x]) => k + ' ' + pc(x / 336)).join(', '));
if (FAULT || RADIUS !== 500) process.exit(0);
const f = here('history.json'), hist = fs.existsSync(f) ? JSON.parse(fs.readFileSync(f)) : [];
const row = { v, date: new Date().toISOString().slice(0, 10), n: N, ...Object.fromEntries(Object.entries(sets).map(([k, s]) => [k, { pass: +s.pass.toFixed(3), now: +s.now.toFixed(3), clean: s.clean, miss: s.miss }])) };
fs.writeFileSync(f, JSON.stringify([...hist.filter((x) => x.v !== v), row], null, 1));
