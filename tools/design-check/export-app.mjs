// Writes what this version of the design says at every place in places.json, for the app's tests to match:
// node export-app.mjs > ../../ios/FreeParkTests/Today/design-v2.json
import fs from 'node:fs'; import { area } from './engine.mjs'; import design, { name } from './design-v2.mjs';
const places = JSON.parse(fs.readFileSync(new URL('places.json', import.meta.url), 'utf8')), LETTER = { free: 'f', some: 's', pay: 'p', permit: 'r', signs: '?' };
// The app says midnight, not 12am, and words a change at midnight so it can't be read as the other end of the day.
const DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const own = (t) => { const s = t.replace(/\b12am\b/, 'midnight'), m = s.match(/^(.*) (Sun|Mon|Tue|Wed|Thu|Fri|Sat) midnight$/); return (m ? (m[1] === 'until' ? 'until the end of ' + DAYS[(DAYS.indexOf(m[2]) + 6) % 7] : m[1] + ' ' + m[2]) : s).replace(/^./, (c) => c.toUpperCase()); };
const out = places.map(([place, , , lat, lng]) => {
  const a = area(lat, lng);
  return { place, lat, lng, event: a.event >= 0.1, charge: a.inCharge, london: a.london, week: a.metres ? Array.from({ length: 672 }, (_, q) => LETTER[name(a.at(q))]).join('') : '',
    // Thursday 2:30pm, Friday 7:15pm, Saturday 11am and Sunday midnight.
    says: [442, 557, 620, 0].map((q) => { const d = design(a, q, false); return { q, head: d.head, sub: own(d.sub), blocks: d.blocks.map((b) => [LETTER[b.c], b.to - b.from]), ticks: d.ticks.map((t) => [t.x / 4, t.t === '12am' ? 'midnight' : t.t]) }; }) };
});
console.log('[\n' + out.map((o) => JSON.stringify(o)).join(',\n') + '\n]');
