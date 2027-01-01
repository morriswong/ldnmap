// Second version of the words and day strip. Quarter hours, not hours; five answers, not three; says when it doesn't know.
const DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
export const clock = (q) => { const m = ((q % 96) + 96) % 96 * 15, h = Math.floor(m / 60), x = m % 60; return (h % 12 || 12) + (x ? ':' + String(x).padStart(2, '0') : '') + (h < 12 ? 'am' : 'pm'); };
/** What one moment is called. */
export function name(t) {
  if (t.none + t.unknown >= 0.5) return 'signs';
  if (t.free >= 0.5) return 'free';
  if (t.free >= 0.25 || (t.free >= 0.1 && t.pay < 0.1)) return 'some';
  return t.pay >= 0.1 ? 'pay' : 'permit';
}
const CAUTIOUS = ['free', 'some', 'pay', 'permit', 'signs'];                      // when two blocks join, the later word wins
export default function design(a, q0, bh) {
  const notes = [...(a.event >= 0.1 ? ['event'] : []), ...(a.inCharge && !bh && a.charged(q0) ? ['charge'] : [])];
  if (!a.metres) return { head: a.london ? 'No street parking here' : 'Outside London', sub: a.london ? '' : 'no parking info here yet', state: 'signs', turn: null, blocks: [], ticks: [], notes };
  const cat = (i) => name(a.at(q0 + i)), now = cat(0);
  const all = Array.from({ length: 96 }, (_, i) => cat(i));
  if (now === 'signs' && all.every((c) => c === 'signs')) { const t = a.at(q0); return { head: 'Check the signs', sub: t.none >= t.unknown ? 'no parking zone we know of' : 'hours not known here', state: 'signs', turn: null, blocks: [], ticks: [], notes }; }
  let turn = 1; while (turn < 672 && (cat(turn) === 'free') === (now === 'free')) turn++;
  const q = q0 + turn, day = Math.floor(((q % 672) + 672) % 672 / 96), when = turn >= 672 ? '' : turn < 96 ? clock(q) : DAYS[day] + ' ' + clock(q);
  const head = { free: 'Mostly free', some: 'Some streets free', pay: 'Pay to park', permit: 'Permit holders only', signs: 'Check the signs' }[now];
  const sub = now === 'free' ? (when ? 'until ' + when : 'at any time') : when ? (now === 'permit' ? 'free from ' : 'mostly free from ') + when : 'day and night';
  const runs = []; all.forEach((c, i) => { const l = runs.at(-1); if (l?.c === c) l.n++; else runs.push({ c, n: 1, from: i }); });
  while (runs.length > 5) {                                                        // too many to read: join the shortest to a neighbour, never upwards to "free"
    let k = 0; runs.forEach((r, i) => { if (r.n < runs[k].n) k = i; });
    const j = k === 0 ? 1 : k === runs.length - 1 ? k - 1 : runs[k - 1].n <= runs[k + 1].n ? k - 1 : k + 1, [x, y] = [Math.min(j, k), Math.max(j, k)];
    runs.splice(x, 2, { c: CAUTIOUS[Math.max(CAUTIOUS.indexOf(runs[x].c), CAUTIOUS.indexOf(runs[y].c))], n: runs[x].n + runs[y].n, from: runs[x].from });
    for (let i = 1; i < runs.length; i++) if (runs[i].c === runs[i - 1].c) { runs[i - 1].n += runs[i].n; runs.splice(i--, 1); }
  }
  const ticks = [];
  runs.slice(1).forEach((r, i) => { if (r.c !== 'free' && runs[i].c !== 'free') return; const t = clock(q0 + r.from), x = r.from * 4, l = ticks.at(-1); if (!l || x - l.x >= (t.length + l.t.length) * 4 + 4) ticks.push({ t, x }); });
  return { head, sub, state: now, turn: turn < 672 ? q : null, blocks: runs.map((r) => ({ c: r.c, from: q0 + r.from, to: q0 + r.from + r.n })), ticks, notes };
}
