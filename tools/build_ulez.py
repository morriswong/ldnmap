#!/usr/bin/env python3
"""Build data/ulez.geojson, London's Ultra Low Emission Zone, from TfL's open data.

Source: the 'Ultra Low Emission Zone' feature service published by Transport for London's own
ArcGIS account (TfL's roads bucket, used for data/ccz.geojson, only has the smaller 2021 zone).
Licence: Open Government Licence v3.0. No dependencies:

    python3 tools/build_ulez.py                  # download from TfL
    python3 tools/build_ulez.py path/to.geojson  # or use a copy already downloaded

The service is asked for British National Grid metres, so the rings are simplified and turned
into WGS84 exactly as the Congestion Charge zone is (see build_ccz.py). The zone is far bigger,
so it's simplified more: good for drawing it and for telling whether a place is in it, but not
for telling which side of a boundary road a car is on.
"""
import json
import os
import sys
import urllib.request

from build_ccz import ROOT, UA, bng_to_wgs84, signed_area, simplify_ring

OUT = os.path.join(ROOT, 'data', 'ulez.geojson')
SERVICE = 'https://services1.arcgis.com/YswvgzOodUvqkoCN/arcgis/rest/services/Ultra_Low_Emission_Zone/FeatureServer/0'
URL = SERVICE + '/query?where=1%3D1&outFields=OBJECTID&outSR=27700&f=geojson'
TOLERANCE_M = 8.0
DECIMALS = 5        # about 1 m
MIN_M2 = 100        # the source has a few slivers left over from drawing, which simplify to nothing


def build(raw):
    if raw.get('exceededTransferLimit') or (raw.get('properties') or {}).get('exceededTransferLimit'):
        raise ValueError('TfL sent only part of the zone')
    polys = []
    for f in raw['features']:
        g = f['geometry']
        for rings in g['coordinates'] if g['type'] == 'MultiPolygon' else [g['coordinates']]:
            area = abs(signed_area(rings[0]))
            if area < MIN_M2:
                print('left out: a sliver of %.1f m2' % area)
                continue
            out = []
            for i, ring in enumerate(rings):
                simple = simplify_ring([tuple(p[:2]) for p in ring], TOLERANCE_M)
                ll = [[round(v, DECIMALS) for v in bng_to_wgs84(e, n)] for e, n in simple]
                # GeoJSON (RFC 7946) wants outer rings anticlockwise and holes clockwise.
                if (signed_area(ring) > 0) != (i == 0):
                    ll.reverse()
                out.append(ll)
            polys.append((area, out))
    polys.sort(key=lambda p: -p[0])
    return {
        'type': 'FeatureCollection',
        'features': [{
            'type': 'Feature',
            'properties': {
                'name': 'Ultra Low Emission Zone',
                'source': 'Transport for London, Ultra Low Emission Zone feature service: ' + SERVICE,
                'licence': 'Open Government Licence v3.0',
            },
            'geometry': {'type': 'MultiPolygon', 'coordinates': [p for _, p in polys]},
        }],
    }


def main():
    if len(sys.argv) > 1:
        with open(sys.argv[1]) as f:
            raw = json.load(f)
    else:
        req = urllib.request.Request(URL, headers={'User-Agent': UA})
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = json.load(r)
    fc = build(raw)
    with open(OUT, 'w') as f:
        json.dump(fc, f, separators=(',', ':'))
        f.write('\n')
    polys = fc['features'][0]['geometry']['coordinates']
    print('%s: %d parts, %d points, %d bytes' % (os.path.relpath(OUT), len(polys), sum(len(r) for p in polys for r in p), os.path.getsize(OUT)))


if __name__ == '__main__':
    main()
