// The places a version still gets wrong, and what it says there.
import { area, pieces } from './engine.mjs'; import design, { name } from './design-v2.mjs';
let seed = 20270101; const rnd = () => ((seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648);
const seen = {}; for (let i = 0; i < 300; i++) { const s = pieces[Math.floor(rnd() * pieces.length)], a = area(s.y / 111300, s.x / 69300); for (let q = 0; q < 672; q += 2) { const d = design(a, q); const bad = d.blocks.some((b) => { for (let k = b.from; k < b.to; k++) if (b.c === 'pay' && a.at(k).free >= 0.25) return true; }); if (bad) (seen[s.b + ' ' + s.name] ||= []).push(q); } const d = design(a, 4 * 96 + 56); seen._heads ||= {}; seen._heads[d.head] = (seen._heads[d.head] || 0) + 1; }
console.log(Object.entries(seen).map(([k, v]) => k + ': ' + (Array.isArray(v) ? v.length : JSON.stringify(v))).join('\n'));
