// Tests for data/ulez.geojson, the zone the iPhone app draws and checks parking against. Run with: npm test
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const raw = readFileSync(new URL('../data/ulez.geojson', import.meta.url), 'utf8');
const { features } = JSON.parse(raw);
const { type, coordinates } = features[0].geometry;

function inRing(x, y, ring) {
  let inside = false;
  for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    const [ax, ay] = ring[i], [bx, by] = ring[j];
    if ((ay > y) !== (by > y) && x < (bx - ax) * (y - ay) / (by - ay) + ax) inside = !inside;
  }
  return inside;
}
const inZone = (lng, lat) => coordinates.some((p) => inRing(lng, lat, p[0]) && !p.slice(1).some((hole) => inRing(lng, lat, hole)));

test('it is the London-wide zone, not the smaller ones before it', () => {
  const inside = { Soho: [-0.1337, 51.5136], 'Heathrow Terminal 5': [-0.488, 51.472], Kingston: [-0.3007, 51.4123],
    Uxbridge: [-0.4782, 51.546], Romford: [0.1827, 51.5768], 'Biggin Hill': [0.0357, 51.313], Coulsdon: [-0.1387, 51.3205] };
  const outside = { Watford: [-0.3965, 51.6565], Epsom: [-0.2674, 51.336], Dartford: [0.2166, 51.4467],
    Slough: [-0.595, 51.5105], Loughton: [0.0554, 51.6494] };
  for (const [name, at] of Object.entries(inside)) assert.equal(inZone(...at), true, name);
  for (const [name, at] of Object.entries(outside)) assert.equal(inZone(...at), false, name);
});

test('the file is small, and its rings close the right way round', () => {
  assert.ok(raw.length < 80000, raw.length + ' bytes');
  assert.equal(features.length, 1);
  assert.equal(type, 'MultiPolygon');
  for (const poly of coordinates) {
    poly.forEach((ring, i) => {
      assert.ok(ring.length >= 4);
      assert.deepEqual(ring[0], ring.at(-1));
      const area = ring.slice(1).reduce((sum, [x, y], k) => sum + ring[k][0] * y - x * ring[k][1], 0);
      assert.equal(area > 0, i === 0, 'outer rings anticlockwise, holes clockwise');
    });
  }
});
