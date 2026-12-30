#!/usr/bin/env python3
"""Turn each borough's bays (collected into <folder>/<borough>/bays.geojson + report.json) into the
iPhone app's bay data in data/bays/. No dependencies.

  python3 tools/build_bays.py [~/Documents/ldnmap-bays]

Only council sources whose licence allows reuse (`reuse: "open"` in report.json) are used, and only from
files that passed check.py. Everything left out is printed: no borough goes missing silently.

Output:
  index.json    `rules`: one per borough + kind of rule + hours, in rules.json's form, so parking-rules.js
                works out each bay's status; `sources`: name, licence and date; `covered`: per borough, the
                indexes in its streets.geojson of street pieces that have bays or lines along them;
                `complete`: boroughs whose council data reaches most streets, so a street without bays has none;
                `tiles`: the tiles that exist, on data/parking's grid
  <x>_<y>.json  bays in that tile: see KEYS. A bay is in every tile its box touches, and is told apart by `i`
"""
import collections, json, math, os, re, shutil, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from parking_hours import parse_hours

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
OUT = os.path.join(ROOT, 'data', 'bays')
LNG, LAT = 0.015, 0.01
LINES = {'single_yellow', 'double_yellow', 'red', 'no_stopping'}
KEYS = {'kind': 'k', 'street': 's', 'zone': 'z', 'hours': 'h', 'maxStayMin': 'm', 'noReturnMin': 'nr',
        'price': 'p', 'payCode': 'c', 'text': 't', 'asOf': 'd'}
KX, KY = 69300.0, 111320.0


ZONE_PREFIX = re.compile(r'^zone\s+[A-Z0-9]{1,4}\s+(?=\w)', re.I)
EVENTS = re.compile(r'\s*(?:,|and|&|\+)\s*(?:(?!\d)[\w\'’]+\s+){0,4}(?:events?|match(?:es)?)(?:\s+days?)?\s*$', re.I)


def read_hours(text):
    """(periods or None, has event days). "Zone G Mon-Fri 8.30am-6.30pm and Emirates Stadium events" is
    read as its ordinary hours; the event days' own hours aren't given, so they stay unknown."""
    s = ZONE_PREFIX.sub('', text)
    plain = EVENTS.sub('', s)
    return parse_hours(plain), plain != s


def zone_holidays(rules, borough, zone):
    """A zone's own bank holiday policy, for its pay bays. None: it has none, so the borough's stands. A zone split by
    hours is several rules, "B (1)" and "B (2)", which have to agree, but for any part with no pay bays in it."""
    parts = re.compile(re.escape(zone.replace('-', '')) + r'(?: \(\d+\))?')
    found = {r.get('bankHolidays') for r in rules.values()
             if r['borough'] == borough and zone and not r.get('permitOnly') and parts.fullmatch(r['zone'])}
    return found.pop() if len(found) == 1 else 'unknown' if found else None


def rule_for(borough, kind, hours, holidays=None):
    """The rule for one bay, or None for kinds that are never for ordinary parking. `holidays`: see zone_holidays()."""
    r = {'borough': borough, 'zone': ''}
    if hours:
        r['hours'] = hours
    if kind in ('free', 'limited'):
        # Outside a limited bay's hours the limit doesn't apply, so either way it's free.
        r['periods'] = []
    elif kind in ('paid', 'shared', 'permit', 'single_yellow'):
        r['periods'], events = read_hours(hours) if hours else (None, False)
        if events:
            r['event'] = {'hours': 'Different hours on event days: check the sign', 'periods': None}
        if kind == 'permit':
            r['permitOnly'] = True
        if kind in ('permit', 'single_yellow'):
            # The boroughs' bank holiday policies are about pay and display, not these.
            r['bankHolidays'] = 'unknown'
        elif holidays:
            r['bankHolidays'] = holidays
    else:
        return None
    return r


def parts(g):
    t, c = g['type'], g['coordinates']
    return {'Point': lambda: [[c, c]], 'MultiPoint': lambda: [[p, p] for p in c], 'LineString': lambda: [c],
            'MultiLineString': lambda: c, 'Polygon': lambda: c, 'MultiPolygon': lambda: [r for p in c for r in p]}[t]()


def is_area(g):
    """A shape over 60 m both ways is a zone or an area, not a bay."""
    if 'Polygon' not in g['type']:
        return False
    ps = [q for line in parts(g) for q in line]
    span = lambda i, k: (max(q[i] for q in ps) - min(q[i] for q in ps)) * k
    return min(span(0, KX), span(1, KY)) > 60


def samples(line, step=6):
    for a, b in zip(line, line[1:]):
        n = max(1, int(math.hypot((b[0] - a[0]) * KX, (b[1] - a[1]) * KY) / step))
        for i in range(n + 1):
            yield a[0] + (b[0] - a[0]) * i / n, a[1] + (b[1] - a[1]) * i / n


def cell(p):
    return int(p[0] * KX // 10), int(p[1] * KY // 10)


def covered(borough, cells):
    """Street pieces with a bay or line within 10-20 m along a fifth of their length, and the share of named streets."""
    path = os.path.join(ROOT, 'data', 'parking', borough, 'streets.geojson')
    if not os.path.exists(path):
        return [], 0
    out, names, hits = [], set(), set()
    for i, f in enumerate(json.load(open(path))['features']):
        ps = [cell(q) for line in parts(f['geometry']) for q in samples(line)]
        hit = sum(any((x + a, y + b) in cells for a in (-1, 0, 1) for b in (-1, 0, 1)) for x, y in ps)
        if hit >= max(1, len(ps) * 0.2):
            out.append(i)
            hits.add(f['properties'].get('name'))
        names.add(f['properties'].get('name'))
    return out, len(hits - {None}) / max(1, len(names - {None}))


def main(folder):
    parking = json.load(open(os.path.join(ROOT, 'data', 'parking', 'rules.json')))
    boroughs = sorted(parking['boroughs'])
    rules, keys, sources, cover, tiles = {}, {}, {}, {}, collections.defaultdict(list)
    unread, n, complete, holidays = collections.Counter(), 0, [], {}
    for b in boroughs:
        d = os.path.join(folder, b)
        try:
            check = json.load(open(os.path.join(d, 'check.json')))
            report = json.load(open(os.path.join(d, 'report.json')))
        except FileNotFoundError:
            print(f'{b}: NOT INCLUDED, no finished data')
            continue
        # OpenStreetMap's parking is mostly private car parks, which would show as street bays.
        is_osm = lambda k, s: 'osm' in k.lower() or 'openstreetmap' in json.dumps(s).lower()
        usable = {k for k, s in report['sources'].items() if s.get('reuse') == 'open' and not is_osm(k, s)}
        path = os.path.join(d, 'bays.geojson')
        feats = json.load(open(path))['features'] if os.path.exists(path) else []
        if not feats or not check['valid']:
            print(f'{b}: NOT INCLUDED, ' + ('no public bay data' if not feats else 'its data failed the check'))
            continue
        if any(f['properties']['src'] in usable and is_area(f['geometry']) for f in feats):
            # The rest of such a layer is slivers of zones, not bays either.
            print(f"{b}: NOT INCLUDED, its council layer is zone shapes, not bays")
            continue
        cells, used, no_loading = set(), 0, 0
        for f in feats:
            p = f['properties']
            if p['src'] not in usable:
                continue
            kind, hours = p['kind'], (p.get('hours') or '').strip()
            if kind == 'other' and re.match(r'(no|prohibition of) loading', p.get('text') or '', re.I):
                no_loading += 1   # a ban on loading, marked on top of a yellow line: not a bay
                continue
            mode = 'free' if kind in ('free', 'limited') else 'pay' if kind in ('paid', 'shared') else kind
            zone = (b, p.get('zone') or '')
            if zone not in holidays:
                holidays[zone] = zone_holidays(parking['rules'], *zone)
            own = holidays[zone] if mode == 'pay' else None
            rule = rule_for(b, kind, hours, own)
            row = {'i': n, 'b': b, 'o': f'{b}/{p["src"]}'}
            row.update({short: p[k] for k, short in KEYS.items() if p.get(k) not in (None, '')})
            if rule is not None:
                # The number is the hours'; a zone's own policy only adds to it, so no other bay's key moves.
                key = keys.setdefault((b, mode, hours), f'bay:{len(keys)}') + (f'-{own}' if own else '')
                rules[key] = rule
                row['r'] = key
                if rule['periods'] is None:
                    unread[(b, hours or 'no hours given')] += 1
            row['g'] = [[[round(x, 6), round(y, 6)] for x, y in (q[:2] for q in line)] for line in parts(f['geometry'])]
            xs = [x for line in row['g'] for x, _ in line]
            ys = [y for line in row['g'] for _, y in line]
            for tx in range(math.floor(min(xs) / LNG), math.floor(max(xs) / LNG) + 1):
                for ty in range(math.floor(min(ys) / LAT), math.floor(max(ys) / LAT) + 1):
                    tiles[f'{tx}_{ty}'].append(row)
            for line in row['g']:
                cells.update(map(cell, samples(line)))
            n += 1
            used += 1
        if not used:
            print(f'{b}: NOT INCLUDED, {len(feats)} found, none of them council bay records we may clearly reuse')
            continue
        pieces, share = covered(b, cells)
        cover[b] = pieces
        if share >= 0.6:
            complete.append(b)
        for k in usable:
            s = report['sources'][k]
            sources[f'{b}/{k}'] = {x: s[x] for x in ('name', 'url', 'publisher', 'licence', 'asOf') if s.get(x)}
        print(f'{b}: {used} bays and lines' + (f' ({len(feats) - used - no_loading} left out: not council records, or reuse not clear)' if used + no_loading < len(feats) else '')
              + (f', {no_loading} loading bans skipped' if no_loading else '') + f', {share:.0%} of named streets')
    shutil.rmtree(OUT, ignore_errors=True)
    os.makedirs(OUT)
    dump = lambda name, x: json.dump(x, open(os.path.join(OUT, name), 'w'), separators=(',', ':'), ensure_ascii=False)
    for t, rows in tiles.items():
        dump(t + '.json', rows)
    dump('index.json', {'lng': LNG, 'lat': LAT, 'rules': rules, 'sources': sources, 'covered': cover, 'complete': complete, 'tiles': sorted(tiles)})
    print(f'\n{n} bays and lines, {len(rules)} rules, {len(tiles)} tiles, {len(cover)} of {len(boroughs)} boroughs')
    if unread:
        print(f'{sum(unread.values())} with hours that could not be read (shown as "check the sign"); most common:')
        for (b, h), c in unread.most_common(15):
            print(f'  {c:6} {b}: {h[:110]}')


if __name__ == '__main__':
    main(os.path.expanduser(sys.argv[1] if len(sys.argv) > 1 else '~/Documents/ldnmap-bays'))
