// The words and day strip exactly as the concept board has them now (canvas6/logic.js): hour by hour, free / some / pay.
const words = (x) => (x % 12 || 12) + (x < 12 ? 'am' : 'pm');
export default function design(a, q0) {
  const h0 = Math.floor(q0 / 4) * 4, at = (i) => a.at(h0 + i * 4), isFree = (i) => at(i).free >= 0.7, some = at(0).free > 0.1;
  let turn = 1; while (turn < 24 && isFree(turn) === isFree(0)) turn++;
  const clock = (i) => words(((h0 / 4) + i) % 24), when = turn < 24 ? clock(turn) : '';
  const head = isFree(0) ? 'Mostly free' : some ? 'Some streets free' : 'Pay to park';
  const sub = isFree(0) ? (when ? 'until ' + when : 'all day') : when ? 'mostly free from ' + when : '';
  const runs = [];
  for (let i = 0; i < 24; i++) { const c = isFree(i) ? 'free' : at(i).free > 0.1 ? 'some' : 'pay', l = runs.at(-1); if (l?.c === c) l.n++; else runs.push({ c, n: 1, from: i }); }
  for (let i = 1; i < runs.length; i++) if (runs[i].c === 'some' && runs[i].n < 3) { runs[i - 1].n += runs[i].n; runs.splice(i--, 1); }
  return { head, sub, state: isFree(0) ? 'free' : some ? 'some' : 'pay', turn: turn < 24 ? h0 + turn * 4 : null, turnsFree: !isFree(0),
    blocks: runs.map((r) => ({ c: r.c, from: h0 + r.from * 4, to: h0 + (r.from + r.n) * 4 })),
    ticks: runs.slice(1).filter((r, i) => r.c === 'free' || runs[i].c === 'free').map((r) => ({ t: clock(r.from), x: r.from * 16 })) };
}
