#!/usr/bin/env python3
"""Every street in the ULEZ that no council zone we know of covers, for the iPhone app.

The councils' data (build_parking.py) only has streets inside a parking zone. The app also shows the rest, in thin grey, so
that no street is a blank: it says there's no zone we know of, or that some of that council's zones aren't mapped, and
never that parking is free. Also in: TfL red routes outside the zones, and streets inside a zone that are newer than the
zone's own data.

Writes tools/other_streets.json.gz (in git; build_app_streets.py packs it into the app, the website doesn't use it):

  {"date": when the map of London was made, "x_y": [[borough, name, class, no parking, zone, rule, lines], ...], ...}

"x_y" is a tile as in tile_parking.py, and each street is cut at its edges. No parking is
1 for a TfL red route, 2 for a street OpenStreetMap has as no parking at any time on both sides (double yellow lines), which
is only a few of them, else 0. Zone and rule are "" outside the zones. A line is
[x, y, dx, dy, ...] in units of 0.00001 degree: the first point, then the steps from each to the next.

Run it again whenever zones.geojson changes:

  python3 -m venv v && v/bin/pip install shapely pyproj osmium
  curl -o london.osm.pbf https://download.geofabrik.de/europe/united-kingdom/england/greater-london-latest.osm.pbf
  v/bin/python tools/build_other_streets.py london.osm.pbf      (2 minutes, or one the next time)
"""
import collections
import glob
import gzip
import json
import math
import os
import pickle
import sys

import numpy as np
import osmium
import shapely
from pyproj import Transformer
from shapely.geometry import shape

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from tile_parking import TILE_LAT, TILE_LNG  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
OUT = os.path.join(ROOT, 'tools', 'other_streets.json.gz')
# As in build_parking.py. Motorways, driveways and streets with no cars aren't places to look for parking.
CLS = {'trunk': 1, 'trunk_link': 1, 'primary': 2, 'primary_link': 2, 'secondary': 3, 'secondary_link': 3, 'tertiary': 4,
       'tertiary_link': 4, 'unclassified': 5, 'residential': 5, 'living_street': 5, 'service': 5}
SHORTEST = 12       # metres: anything less is the ragged edge of a zone, not a street
NEAR = 3            # metres: a street this close to one of the councils' pieces is that piece
TO_METRES = Transformer.from_crs(4326, 27700, always_xy=True)
TO_DEGREES = Transformer.from_crs(27700, 4326, always_xy=True)


def move(g, t):
    return shapely.transform(g, lambda a: np.column_stack(t.transform(a[:, 0], a[:, 1])))


def wanted(t):
    hw = t.get('highway')
    if hw not in CLS or t.get('area') == 'yes':
        return False
    if hw == 'service' and (not t.get('name') or t.get('service') not in (None, 'alley')):
        return False
    return t.get('access') not in ('private', 'no') and t.get('motor_vehicle') not in ('private', 'no')


def never(t):
    """No parking at any time on either side. Few streets say; nothing said means nothing."""
    def on(side):
        for s in (side, 'both'):
            if any(k.startswith((f'parking:{s}:restriction:', f'parking:condition:{s}:')) for k in t):
                return False        # only at some times
            v = t.get(f'parking:{s}:restriction') or t.get(f'parking:condition:{s}') or t.get(f'parking:{s}') or t.get(f'parking:lane:{s}')
            if v:
                return v in ('no_parking', 'no_stopping', 'no_standing')
        return False
    return on('left') and on('right')


def read_london(path):
    """(roads, council boundaries, date). Reading takes a minute, so what's found is kept beside the map for next time."""
    kept = path + '.roads.pickle'
    if os.path.exists(kept) and os.path.getmtime(kept) > os.path.getmtime(path):
        with open(kept, 'rb') as f:
            return pickle.load(f)
    ways, councils = [], {}
    fab = osmium.geom.WKBFactory()
    found = (osmium.FileProcessor(path).with_locations().with_areas(osmium.filter.KeyFilter('admin_level'))
             .with_filter(osmium.filter.KeyFilter('highway', 'admin_level')))
    for o in found:
        t = o.tags
        if o.is_way() and len(o.nodes) > 1:
            t = {k: v for k, v in dict(t).items() if k.startswith('parking:') or k in
                 ('highway', 'name', 'ref', 'service', 'access', 'motor_vehicle', 'operator', 'area')}
            if wanted(t):
                ways.append((t, [(n.lon, n.lat) for n in o.nodes if n.location.valid()]))
        elif o.is_area() and t.get('boundary') == 'administrative' and t.get('admin_level') in ('6', '8') and t.get('name'):
            councils[t['name']] = shapely.from_wkb(bytes.fromhex(fab.create_multipolygon(o)))
    with osmium.io.Reader(path) as r:
        date = r.header().get('osmosis_replication_timestamp', '')[:10]
    found = [w for w in ways if len(w[1]) > 1], councils, date
    with open(kept, 'wb') as f:
        pickle.dump(found, f)
    return found


def area(g):
    """A valid shape's polygons only: mending one can leave stray lines and points, which can't be cut with."""
    g = shapely.make_valid(g)
    return g if g.geom_type in ('Polygon', 'MultiPolygon') else shapely.union_all(
        [p for p in shapely.get_parts(g) if p.geom_type in ('Polygon', 'MultiPolygon')])


def council_ids(names, rules):
    """OpenStreetMap's name for each council to our id for it."""
    def plain(s):
        for w in ('London Borough of', 'Royal Borough of', 'City of London Corporation'):
            s = s.replace(w, 'London' if 'Corporation' in w else '')
        return ' '.join(s.replace('&', 'and').replace('City of ', '').lower().split())
    ours = {plain(b['name']): k for k, b in rules['boroughs'].items()}
    ids = {}
    for n in names:
        hit = ours.get(plain(n)) or next((k for o, k in ours.items() if plain(n) in o or o in plain(n)), None)
        if hit:
            ids[n] = hit
    missing = set(rules['boroughs']) - set(ids.values())
    assert not missing, f'No boundary found for {missing}'
    return ids


def lines_of(g):
    if g is None or g.is_empty:
        return []
    if g.geom_type == 'LineString':
        return [g]
    return [x for p in getattr(g, 'geoms', []) for x in lines_of(p)]


def cut(line):
    """(tile, piece) for each tile a line (in degrees) runs through."""
    w, s, e, n = line.bounds
    xs = range(math.floor(w / TILE_LNG), math.floor(e / TILE_LNG) + 1)
    ys = range(math.floor(s / TILE_LAT), math.floor(n / TILE_LAT) + 1)
    if len(xs) == len(ys) == 1:
        yield f'{xs[0]}_{ys[0]}', line
        return
    for x in xs:
        for y in ys:
            square = shapely.box(x * TILE_LNG, y * TILE_LAT, (x + 1) * TILE_LNG, (y + 1) * TILE_LAT)
            for piece in lines_of(shapely.intersection(line, square)):
                yield f'{x}_{y}', piece


def packed(line):
    c = np.round(shapely.get_coordinates(line) * 1e5).astype(int)
    steps = np.diff(c, axis=0)
    steps = steps[steps.any(axis=1)]
    return [*c[0].tolist(), *steps.ravel().tolist()] if len(steps) else None


def main():
    rules = json.load(open(os.path.join(ROOT, 'data', 'parking', 'rules.json')))
    ways, councils, date = read_london(sys.argv[1])
    ids = council_ids(councils, rules)
    print(f'{len(ways)} roads, map of {date}')

    ulez = json.load(open(os.path.join(ROOT, 'data', 'ulez.geojson')))
    ulez = area(move(shapely.union_all([area(shape(f['geometry'])) for f in ulez['features']]), TO_METRES))
    shapely.prepare(ulez)
    size = [len(w[1]) for w in ways]
    g = move(shapely.linestrings(np.concatenate([w[1] for w in ways]), indices=np.repeat(np.arange(len(ways)), size)), TO_METRES)
    whole, touching = shapely.contains_properly(ulez, g), shapely.intersects(ulez, g)
    g[touching & ~whole] = shapely.intersection(g[touching & ~whole], ulez)

    zones = [f for f in json.load(open(os.path.join(ROOT, 'data', 'parking', 'zones.geojson')))['features']
             if not f['properties'].get('outline')]
    zone_shapes = np.array([area(move(shape(f['geometry']), TO_METRES)) for f in zones], dtype=object)
    special = {(k.split(':')[0], r['zone'], n): k for k, r in rules['rules'].items() for n in r.get('streets') or []}

    with open(os.path.join(ROOT, 'tools', 'parking_lists', 'extra_zones.geojson')) as f:      # zones that are only these streets
        only = {(p['b'], p['zone']): set(p['only']) for p in (f['properties'] for f in json.load(f)['features']) if p.get('only')}

    known = [shape(f['geometry']) for p in glob.glob(os.path.join(ROOT, 'data', 'parking', '*', 'streets.geojson'))
             for f in json.load(open(p))['features']]
    known = shapely.buffer(move(np.array(known, dtype=object), TO_METRES), NEAR, quad_segs=2)

    names = list(ids)
    borders = move(np.array([councils[n] for n in names], dtype=object), TO_METRES)

    def touching_pairs(shapes, areas):
        """Which areas each shape touches. The areas do the asking: they have far more points, and are only got ready once."""
        found = collections.defaultdict(list)
        for z, a in zip(*shapely.STRtree(shapes).query(areas, predicate='intersects')):
            found[a].append(z)
        return found

    # First what's missing, then everything else about only that.
    missing = []        # (road's number, geometry)
    kept = [i for i in np.flatnonzero(touching) if g[i].length >= SHORTEST]
    by_known = touching_pairs(g[kept], known)
    for a, i in enumerate(kept):
        left = shapely.difference(g[i], shapely.union_all(known[by_known[a]])) if a in by_known else g[i]
        if left.length >= SHORTEST:
            missing.append((i, left))
    print(f'{len(missing)} of {len(kept)} roads are missing, or partly')
    shapes = np.array([m[1] for m in missing], dtype=object)
    by_zone, by_border = touching_pairs(shapes, zone_shapes), touching_pairs(shapes, borders)

    rows = []           # (what it is, line in metres)
    metres = collections.Counter()
    for a, (i, street) in enumerate(missing):
        t, left, parts = ways[i][0], street, []      # parts: (zone's number or None, geometry)
        name, red = t.get('name') or t.get('ref') or '', 1 if t.get('operator') == 'Transport for London' else 2 if never(t) else 0
        for z in by_zone.get(a, []):
            if name not in only.get((zones[z]['properties']['b'], zones[z]['properties']['zone']), {name}):
                continue
            parts.append((z, shapely.intersection(street, zone_shapes[z])))
            left = shapely.difference(left, zone_shapes[z])
        parts.append((None, left))
        for z, part in parts:
            for line in lines_of(shapely.line_merge(part) if part.geom_type == 'MultiLineString' else part):
                if line.length < SHORTEST:
                    continue
                if z is None:
                    zone = rule = ''
                    near_by = by_border.get(a, [])
                    if not near_by:
                        continue
                    middle = line.interpolate(0.5, normalized=True)
                    b = ids[names[min(near_by, key=lambda n: borders[n].distance(middle)) if len(near_by) > 1 else near_by[0]]]
                else:
                    p = zones[z]['properties']
                    b, zone = p['b'], p['zone']
                    rule = special.get((b, zone, name)) or p.get('rule') or ''
                metres[(b, 'red' if red == 1 else 'no parking' if red else 'zone' if rule else 'none')] += line.length
                rows.append(((b, name, CLS[t['highway']], red, zone, rule), line))

    # Pieces of the same street in the same tile are one, so there's less to read and draw.
    tiles = collections.defaultdict(lambda: collections.defaultdict(list))
    drawn = move(shapely.simplify(np.array([r[1] for r in rows], dtype=object), 0.7), TO_DEGREES)
    for (key, _), line in zip(rows, drawn):
        for tile, piece in cut(line):
            flat = packed(piece)
            if flat:
                tiles[tile][key if key[1] else key + (len(tiles[tile]),)].append(flat)

    out = {'date': date}
    for tile in sorted(tiles):
        out[tile] = [[*key[:6], lines] for key, lines in sorted(tiles[tile].items(), key=lambda kv: tuple(map(str, kv[0])))]
    data = json.dumps(out, separators=(',', ':'), ensure_ascii=False).encode()
    with open(OUT, 'wb') as f:
        f.write(gzip.compress(data, 9, mtime=0))
    print(f'{sum(map(len, tiles.values()))} streets in {len(tiles)} tiles, {os.path.getsize(OUT) / 1e6:.1f} MB')
    for kind in ('none', 'red', 'no parking', 'zone'):
        print(kind, round(sum(v for (b, k), v in metres.items() if k == kind) / 1000), 'km')


if __name__ == '__main__':
    main()
