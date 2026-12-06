#!/usr/bin/env python3
"""Split each borough's street data into small square tiles, so the page fetches only the area it needs.

Reads data/parking/<borough>/streets.geojson, kerb.geojson and machines.geojson (built by
build_parking.py, which runs this at its end) and writes:

  data/parking/<borough>/t/<x>_<y>.json   one tile: {"s": streets, "k": kerb, "m": machines}
  data/parking/zt/<x>_<y>.json            one chunk of zones.geojson: {"features": [...]}
  data/parking/tiles.json                 {"lng": TILE_LNG, "lat": TILE_LAT, "b": {borough: ["x_y", ...]},
                                           "z": {"x_y": [west, south, east, north], ...}}

A tile is TILE_LNG x TILE_LAT degrees (about 1 km square in London); tile (x, y) covers
lng [x * TILE_LNG, (x + 1) * TILE_LNG) and lat [y * TILE_LAT, (y + 1) * TILE_LAT). A feature goes into
every tile its bounding box touches, with `n`, its index in the borough file, so the page can
drop the copies when it loads neighbouring tiles. The whole-borough files are kept (and still
deployed) as the page's fallback for a borough missing from tiles.json.

The zones are cut too, so the map's first view fetches the few it shows instead of all of London
(about 7% of zones.geojson at the starting view). Each zone is stored once, in the chunk of the
ZONE_LNG x ZONE_LAT square (about 2 km) its label point (lx, ly; a borough outline's box centre) is
in; `z` gives each chunk's box, the union of its zones' boxes, so the chunks a view needs are those
whose box touches it. zones.geojson stays deployed: the page loads it whole when tiles.json has no
`z`, or when a view (zoomed far out) needs many chunks.

  python3 tools/tile_parking.py                    tile every borough with street files
  python3 tools/tile_parking.py --simplify-zones   also simplify zones.geojson (once; see below)

--simplify-zones thins the zone outlines with Douglas-Peucker at ZONE_TOLERANCE degrees (about
2-3 m), roughly halving zones.geojson. build_parking.py simplifies at the same tolerance, so this
is only for a file built before it did; running it again on a simplified file changes little.
No network and no third-party packages.
"""
import glob
import json
import math
import os
import shutil
import sys

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'data', 'parking')
TILE_LNG = 0.015
TILE_LAT = 0.01
ZONE_TOLERANCE = 0.00003
ZONE_LNG = 0.03
ZONE_LAT = 0.02
KINDS = (('s', 'streets'), ('k', 'kerb'), ('m', 'machines'))


def coords_of(g):
    t = g['type']
    if t == 'Point':
        return [g['coordinates']]
    if t in ('LineString', 'MultiPoint'):
        return g['coordinates']
    if t in ('MultiLineString', 'Polygon'):
        return [c for part in g['coordinates'] for c in part]
    if t == 'MultiPolygon':
        return [c for poly in g['coordinates'] for ring in poly for c in ring]
    raise ValueError(t)


def tiles_of(g):
    cs = coords_of(g)
    x0 = math.floor(min(c[0] for c in cs) / TILE_LNG)
    x1 = math.floor(max(c[0] for c in cs) / TILE_LNG)
    y0 = math.floor(min(c[1] for c in cs) / TILE_LAT)
    y1 = math.floor(max(c[1] for c in cs) / TILE_LAT)
    return [f'{x}_{y}' for x in range(x0, x1 + 1) for y in range(y0, y1 + 1)]


def tile_borough(bid):
    folder = os.path.join(OUT, bid)
    tiles = {}
    for key, name in KINDS:
        path = os.path.join(folder, name + '.geojson')
        features = json.load(open(path))['features'] if os.path.exists(path) else []
        for n, f in enumerate(features):
            if not f.get('geometry'):
                continue
            g = dict(f, properties=dict(f['properties'], n=n))
            for t in tiles_of(f['geometry']):
                tiles.setdefault(t, {'s': [], 'k': [], 'm': []})[key].append(g)
    tdir = os.path.join(folder, 't')
    if os.path.isdir(tdir):
        shutil.rmtree(tdir)
    os.makedirs(tdir)
    for t, body in tiles.items():
        with open(os.path.join(tdir, t + '.json'), 'w') as fh:
            json.dump(body, fh, separators=(',', ':'), ensure_ascii=False)
    return sorted(tiles)


# Douglas-Peucker on one ring, in degrees scaled so a degree of longitude counts as much as it
# measures in London. Keeps the first and last point; a ring never drops below 4 points.
def simplify_ring(ring, tol):
    if len(ring) <= 4:
        return ring
    kx = math.cos(math.radians(51.5))
    keep = [False] * len(ring)
    keep[0] = keep[-1] = True
    stack = [(0, len(ring) - 1)]
    while stack:
        a, b = stack.pop()
        ax, ay = ring[a][0] * kx, ring[a][1]
        bx, by = ring[b][0] * kx, ring[b][1]
        dx, dy = bx - ax, by - ay
        L = dx * dx + dy * dy
        best, idx = -1.0, -1
        for i in range(a + 1, b):
            px, py = ring[i][0] * kx - ax, ring[i][1] - ay
            t = max(0.0, min(1.0, (px * dx + py * dy) / L)) if L else 0.0
            d = math.hypot(px - t * dx, py - t * dy)
            if d > best:
                best, idx = d, i
        if best > tol:
            keep[idx] = True
            stack.append((a, idx))
            stack.append((idx, b))
    out = [c for c, k in zip(ring, keep) if k]
    return out if len(out) >= 4 else ring


def simplify_zones():
    path = os.path.join(OUT, 'zones.geojson')
    data = json.load(open(path))
    before = after = 0
    for f in data['features']:
        g = f['geometry']
        polys = [g['coordinates']] if g['type'] == 'Polygon' else g['coordinates']
        for poly in polys:
            for i, ring in enumerate(poly):
                before += len(ring)
                poly[i] = simplify_ring(ring, ZONE_TOLERANCE)
                after += len(poly[i])
    with open(path, 'w') as fh:
        json.dump(data, fh, separators=(',', ':'), ensure_ascii=False)
    print(f'zones.geojson: {before} points -> {after}')


def chunk_zones():
    data = json.load(open(os.path.join(OUT, 'zones.geojson')))
    chunks, boxes = {}, {}
    for f in data['features']:
        cs = coords_of(f['geometry'])
        bb = [min(c[0] for c in cs), min(c[1] for c in cs), max(c[0] for c in cs), max(c[1] for c in cs)]
        p = f['properties']
        x = p['lx'] if 'lx' in p else (bb[0] + bb[2]) / 2
        y = p['ly'] if 'ly' in p else (bb[1] + bb[3]) / 2
        k = f'{math.floor(x / ZONE_LNG)}_{math.floor(y / ZONE_LAT)}'
        chunks.setdefault(k, []).append(f)
        b = boxes.setdefault(k, list(bb))
        boxes[k] = [min(b[0], bb[0]), min(b[1], bb[1]), max(b[2], bb[2]), max(b[3], bb[3])]
    zdir = os.path.join(OUT, 'zt')
    if os.path.isdir(zdir):
        shutil.rmtree(zdir)
    os.makedirs(zdir)
    for k, features in chunks.items():
        with open(os.path.join(zdir, k + '.json'), 'w') as fh:
            json.dump({'features': features}, fh, separators=(',', ':'), ensure_ascii=False)
    # Rounded outwards, so a chunk's box never cuts off the edge of one of its zones.
    return {k: [math.floor(b[0] * 1e5) / 1e5, math.floor(b[1] * 1e5) / 1e5,
                math.ceil(b[2] * 1e5) / 1e5, math.ceil(b[3] * 1e5) / 1e5] for k, b in sorted(boxes.items())}


def main(argv):
    if '--simplify-zones' in argv:
        simplify_zones()
    zones = chunk_zones()
    index = {}
    for folder in sorted(glob.glob(os.path.join(OUT, '*', 'streets.geojson'))):
        bid = os.path.basename(os.path.dirname(folder))
        index[bid] = tile_borough(bid)
    with open(os.path.join(OUT, 'tiles.json'), 'w') as fh:
        json.dump({'lng': TILE_LNG, 'lat': TILE_LAT, 'b': index, 'z': zones}, fh, separators=(',', ':'))
    print(f'{len(index)} boroughs, {sum(len(v) for v in index.values())} tiles, {len(zones)} zone chunks')


if __name__ == '__main__':
    main(sys.argv[1:])
