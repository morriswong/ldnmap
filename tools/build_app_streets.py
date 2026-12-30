#!/usr/bin/env python3
"""Pack the street tiles into the iPhone app, so its map never waits for a download.

Writes ios/streets/ (not in git; ios/test.sh and fastlane run this before building):

  tiles.z                 tile_parking.py's index, compressed
  <borough>_<x>_<y>.z     one tile, byte for byte what the website serves, compressed
  o_<x>_<y>.z             the same tile's streets outside the councils' data (other_streets.json.gz), one to a row:
                          [borough, name, class, no parking, zone, rule, its council has unmapped zones, lines]

Compressed as raw deflate, which is what Apple's `.zlib` reads. About 6 MB in all. Does nothing when the street
data hasn't changed since the last time.

  python3 tools/build_app_streets.py [--force]
"""
import glob
import gzip
import hashlib
import json
import os
import shutil
import sys
import zlib

import tile_parking

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
PARKING = os.path.join(ROOT, 'data', 'parking')
OUT = os.path.join(ROOT, 'ios', 'streets')
OTHERS = os.path.join(ROOT, 'tools', 'other_streets.json.gz')
SOURCES = os.path.join(ROOT, 'tools', 'parking_sources.json')


def pack(data):
    c = zlib.compressobj(9, zlib.DEFLATED, -15)
    return c.compress(data) + c.flush()


def fingerprint():
    """What the tiles are made from: the borough files and the code that cuts them."""
    h = hashlib.sha256()
    files = [p for kind in ('streets', 'kerb', 'machines') for p in glob.glob(os.path.join(PARKING, '*', kind + '.geojson'))]
    for path in sorted(files) + [os.path.join(PARKING, 'zones.geojson'), OTHERS, SOURCES, tile_parking.__file__, os.path.abspath(__file__)]:
        h.update(os.path.relpath(path, ROOT).encode())
        with open(path, 'rb') as f:
            h.update(f.read())
    return h.hexdigest()


def partly_mapped():
    """Boroughs with zones that aren't on the map: a street outside the ones that are could be in one of them."""
    with open(SOURCES) as f:
        found = {b for b, s in json.load(f)['boroughs'].items() if s.get('notDrawn') or s.get('mayLackZones')}
    with open(os.path.join(PARKING, 'zones.geojson')) as f:
        return found | {z['properties']['b'] for z in json.load(f)['features'] if z['properties'].get('outline')}


def main():
    mark = os.path.join(OUT, 'source.txt')
    now = fingerprint()
    if '--force' not in sys.argv and os.path.exists(mark) and open(mark).read() == now:
        print('App streets: already up to date')
        return
    tile_parking.main([])
    with open(os.path.join(PARKING, 'tiles.json'), 'rb') as f:
        index = f.read()
    # Made beside the old one and swapped in whole, so a run that stops halfway can't leave half of London out.
    new = OUT + '.new'
    shutil.rmtree(new, ignore_errors=True)
    os.makedirs(new)
    count = size = 0

    def write(name, data):
        nonlocal size
        packed = pack(data)
        size += len(packed)
        with open(os.path.join(new, name + '.z'), 'wb') as f:
            f.write(packed)

    write('tiles', index)
    for borough, keys in json.loads(index)['b'].items():
        for key in keys:
            with open(os.path.join(PARKING, borough, 't', key + '.json'), 'rb') as f:
                write(f'{borough}_{key}', f.read())
            count += 1
    partly = partly_mapped()
    with gzip.open(OTHERS) as f:
        others = json.load(f)
    others.pop('date')
    for key, rows in others.items():
        rows = [[*row[:6], int(row[0] in partly), row[6]] for row in rows]
        write(f'o_{key}', json.dumps(rows, separators=(',', ':'), ensure_ascii=False).encode())
    with open(os.path.join(new, 'source.txt'), 'w') as f:
        f.write(now)
    shutil.rmtree(OUT, ignore_errors=True)
    os.rename(new, OUT)
    print(f'App streets: {count} council tiles and {len(others)} of other streets, {size / 1e6:.1f} MB')


if __name__ == '__main__':
    main()
