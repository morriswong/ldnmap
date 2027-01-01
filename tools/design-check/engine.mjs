// What's true: for any place and any quarter of an hour in a week, how much of the street length nearby is
// pay, free, permit only, no parking, hours unknown, or in no zone we know of. Uses the app's own rule file and data.
import fs from 'node:fs'; import vm from 'node:vm'; import zlib from 'node:zlib'; import path from 'node:path';
const ROOT = path.resolve(import.meta.dirname, '../..'), D = path.join(ROOT, 'data/parking');
const json = (f) => JSON.parse(fs.readFileSync(f, 'utf8'));
const js = vm.createContext({}); vm.runInContext(fs.readFileSync(path.join(ROOT, 'parking-rules.js'), 'utf8'), js);
const rules = json(path.join(D, 'rules.json')), bays = json(path.join(ROOT, 'data/bays/index.json'));
Object.assign(rules.rules, bays.rules); js.setParkingRules(rules);
vm.runInContext(fs.readFileSync(path.join(ROOT, 'congestion.js'), 'utf8'), js); js.ccSetZone(json(path.join(ROOT, 'data/ccz.geojson')));
const ulez = json(path.join(ROOT, 'data/ulez.geojson')); const inside = (x, y, g) => (g.type === 'FeatureCollection' ? g.features.some((f) => inside(x, y, f.geometry)) : (g.type === 'MultiPolygon' ? g.coordinates : [g.coordinates]).some((p) => p.reduce((odd, ring) => odd !== ring.reduce((c, a, i) => { const b = ring[(i || ring.length) - 1]; return (a[1] > y) !== (b[1] > y) && x < (b[0] - a[0]) * (y - a[1]) / (b[1] - a[1]) + a[0] ? !c : c; }, false), false)));
export const KINDS = ['pay', 'free', 'permit', 'no', 'unknown', 'none'];
const OF = { ctrl: 0, free: 1, permit: 2, unknown: 4 };
// Event days: hours of their own, or the council's wording mentions them, as the app's BayText.mentionsEventDays reads it.
const says = (t) => /\b(match|event)(es|s|[ -]?days?)?\b/i.test(String(t || '').replace(/\b(match|event) days too\b/gi, ''));
const eventRule = new Set(Object.entries(rules.rules).filter(([, r]) => r.event || [r.hours, r.note, r.name, r.maxStay].some(says)).map(([k]) => k));
const memo = new Map();
/** One rule's whole week, 672 quarter hours from Sunday 00:00. `bh` makes every day a bank holiday. */
function week(key, bh) {
  const k = key + (bh ? '|bh' : ''); let w = memo.get(k); if (w) return w;
  w = new Uint8Array(672);
  for (let q = 0; q < 672; q++) w[q] = OF[js.isControlled(key, Math.floor(q / 96), (q % 96) * 15, false, bh ? '01-01' : false)] ?? 4;
  memo.set(k, w); return w;
}
const MX = 69300, MY = 111300, CELL = 250, grid = new Map(), line = [];          // metres a degree at London's latitude
const ownBays = new Map(), complete = new Set(bays.complete), covered = new Set(Object.entries(bays.covered).flatMap(([b, n]) => n.map((i) => b + ':' + i)));
for (const t of bays.tiles) for (const r of json(path.join(ROOT, 'data/bays', t + '.json'))) {
  if (!r.r || !r.s || !['paid', 'shared', 'permit', 'free', 'limited'].includes(r.k)) continue;
  const k = r.b + '|' + r.s.toLowerCase(); (ownBays.get(k) || ownBays.set(k, new Map()).get(k)).set(r.i, [r.r, r.g[0][0][0] * MX, r.g[0][0][1] * MY]);
}
function add(pts, info) {
  for (let i = 1; i < pts.length; i++) {
    const ax = pts[i - 1][0] * MX, ay = pts[i - 1][1] * MY, bx = pts[i][0] * MX, by = pts[i][1] * MY, n = Math.max(1, Math.ceil(Math.hypot(bx - ax, by - ay) / 60));
    for (let j = 0; j < n; j++) {
      const s = { x: ax + (bx - ax) * (j + .5) / n, y: ay + (by - ay) * (j + .5) / n, m: Math.hypot(bx - ax, by - ay) / n, ...info };
      const k = Math.floor(s.x / CELL) + '_' + Math.floor(s.y / CELL); (grid.get(k) || grid.set(k, []).get(k)).push(s); line.push(s);
    }
  }
}
for (const b of Object.keys(rules.boroughs)) {
  const f = path.join(D, b, 'streets.geojson'); if (!fs.existsSync(f)) continue;
  json(f).features.forEach((x, i) => { const p = x.properties; add(x.geometry.coordinates, { b, name: p.name, rule: p.rule, tfl: !!p.tfl, own: !p.tfl && (complete.has(b) || covered.has(b + ':' + i)) }); });
}
const others = JSON.parse(zlib.gunzipSync(fs.readFileSync(path.join(ROOT, 'tools/other_streets.json.gz')))); delete others.date;
for (const rows of Object.values(others)) for (const [b, name, , ban, zone, rule, lines] of rows) {
  if (ban === 2) continue;                                                        // left off the app's map
  for (const g of lines) { let x = 0, y = 0; const pts = []; for (let i = 0; i < g.length; i += 2) { x += g[i]; y += g[i + 1]; pts.push([x / 1e5, y / 1e5]); } add(pts, { b, name, rule: rule || null, tfl: ban === 1, own: false, none: !rule }); }
}
export const pieces = line;
/** Shares of street length within `r` metres, for every quarter hour: { at(q) -> {pay, free, …}, metres, boroughs, top }. */
export function area(lat, lng, r = 500, bh = false) {
  const X = lng * MX, Y = lat * MY, sum = Array.from({ length: 6 }, () => new Float64Array(672)); let metres = 0, event = 0; const names = new Map(), boroughs = new Map();
  for (let i = Math.floor((X - r) / CELL); i <= Math.floor((X + r) / CELL); i++) for (let j = Math.floor((Y - r) / CELL); j <= Math.floor((Y + r) / CELL); j++) for (const s of grid.get(i + '_' + j) || []) {
    if (Math.hypot(s.x - X, s.y - Y) > r) continue;
    metres += s.m; names.set(s.name, (names.get(s.name) || 0) + s.m); boroughs.set(s.b, (boroughs.get(s.b) || 0) + s.m);
    const all = (k) => { const a = sum[k]; for (let q = 0; q < 672; q++) a[q] += s.m; };
    if (s.tfl) { all(3); continue; }
    if (s.own) {
      const near = [...(ownBays.get(s.b + '|' + (s.name || '').toLowerCase()) || new Map()).values()].filter((b) => Math.hypot(b[1] - s.x, b[2] - s.y) < 900);
      const ws = [...new Set(near.map((b) => b[0]))].map((k) => week(k, bh));
      if (!ws.length) { all(3); continue; }                                       // its bays are all known, and none is for ordinary cars
      for (let q = 0; q < 672; q++) { const has = (k) => ws.some((w) => w[q] === k); sum[has(1) ? 1 : has(0) ? 0 : has(4) ? 4 : 2][q] += s.m; }
      continue;
    }
    if (s.rule && eventRule.has(s.rule)) event += s.m;
    if (s.none || !s.rule) { all(5); continue; }
    const w = week(s.rule, bh); for (let q = 0; q < 672; q++) sum[w[q]][q] += s.m;
  }
  const at = (q) => { q = ((q % 672) + 672) % 672; const o = {}; KINDS.forEach((k, i) => { o[k] = metres ? sum[i][q] / metres : 0; }); return o; };
  const first = (m) => [...m].sort((a, b) => b[1] - a[1]).map((x) => x[0]);
  const charged = (q) => { q = ((q % 672) + 672) % 672; const d = Math.floor(q / 96), m = (q % 96) * 15; return m >= (d % 6 ? 420 : 720) && m < 1080; };
  return { at, metres, event: metres ? event / metres : 0, inCharge: js.ccInZone(lng, lat), charged, london: inside(lng, lat, ulez), boroughs: first(boroughs).map((b) => rules.boroughs[b]?.name || b), top: first(names).filter(Boolean).slice(0, 3) };
}
