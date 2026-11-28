#!/usr/bin/env python3
"""Check Hounslow's zones against the council's interactive CPZ map.

The map answers "which zone is at this point?", so it is asked about points every 60 m along every
OpenStreetMap street in the borough, drawn zone or not (one request at a time, 20 to 40 minutes).
A grid stepped over small zones, and skipping drawn zones hid ones a neighbour's shape had covered.

It reports zones the map has that parking_sources.json doesn't, and street points where the map
names a zone the drawn shapes don't have there. Every answer is saved in the cache
(hounslow-check.jsonl; delete it to ask again).

Run: uv run --with requests --with pyproj --with shapely python tools/hounslow_zones.py
Exits 1 if the map has a zone the sources don't.
"""
import json
import os
import re
import sys
import time

import requests
from pyproj import Transformer
from shapely.geometry import LineString, Point, shape

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build_parking import CACHE, overpass  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
ANSWERS = os.path.join(CACHE, 'hounslow-check.jsonl')
BASE = 'https://hounslow.statmap.co.uk/map/Aurora.svc/'
SCRIPT = '\\Aurora\\Controlled Parking Zones.AuroraScript$'
HTTP = requests.Session()
TO_BNG = Transformer.from_crs(4326, 27700, always_xy=True)
TO_WGS = Transformer.from_crs(27700, 4326, always_xy=True)


def call(path, **params):
    text = HTTP.get(BASE + path, params={**params, 'callback': 'cb'}, timeout=60).text
    return json.loads(text[text.index('(') + 1:text.rindex(')')])


def new_session():
    sid = call('RequestSession', userName='guest', password='', script=SCRIPT)['Session']['SessionId']
    call('OpenScriptMap', sessionId=sid)
    return sid


def street_points():
    """BNG points every 60 m along the borough's streets."""
    ways = overpass('[out:json][timeout:300];area["boundary"="administrative"]["name"="London Borough of Hounslow"]->.b;'
                    'way(area.b)["highway"~"^(trunk|primary|secondary|tertiary|unclassified|residential|living_street)$"];'
                    'out tags geom;', 'hounslow-check-streets.json')
    points = {}
    for way in ways:
        line = LineString([TO_BNG.transform(p['lon'], p['lat']) for p in way['geometry']])
        n = max(1, round(line.length / 60))
        for i in range(n):
            p = line.interpolate((i + 0.5) / n, normalized=True)
            points[(round(p.x / 35), round(p.y / 35))] = (round(p.x), round(p.y))
    return sorted(points.values())


def ask(points):
    """{point: [(name, days, times, code), …]}, from the cache or the council's map."""
    answers = {}
    if os.path.exists(ANSWERS):
        with open(ANSWERS) as f:
            for line in f:
                d = json.loads(line)
                answers[tuple(d['at'])] = d['zones']
    sid = new_session()
    with open(ANSWERS, 'a') as out:
        for at in points:
            if at in answers:
                continue
            for attempt in range(4):
                try:
                    reply = call('GetRecordsByPoint', sessionId=sid, x=at[0], y=at[1], radius=1, scaleDenominator=2000)
                    if not reply.get('Error'):
                        break
                except (requests.RequestException, ValueError):
                    pass
                time.sleep(5 * (attempt + 1))   # sessions time out
                sid = new_session()
            else:
                raise SystemExit('the council map kept failing')
            found = re.findall(r'Name:</b>(.*?)<br>.*?Days:</b>(.*?)<br>.*?Time:</b>(.*?)<br>.*?ID:</b>(.*?)<br>',
                               reply['Html'] or '', re.S)
            answers[at] = [[v.strip() for v in rec] for rec in found]
            out.write(json.dumps({'at': at, 'zones': answers[at]}) + '\n')
            out.flush()
            time.sleep(0.05)
    return answers


def main():
    points = street_points()
    print(f'{len(points)} street points', file=sys.stderr, flush=True)
    answers = ask(points)
    sources = json.load(open(os.path.join(ROOT, 'tools', 'parking_sources.json')))['boroughs']['hounslow']['zones']
    by_name = {z.get('name'): code for code, z in sources.items()}
    geo = json.load(open(os.path.join(ROOT, 'data', 'parking', 'zones.geojson')))['features']
    drawn = {f['properties']['zone']: shape(f['geometry']).buffer(0.0003)   # about 25 m of leeway at edges
             for f in geo if f['properties']['b'] == 'hounslow' and f['properties'].get('zone')}
    unknown, misplaced = {}, {}
    for at, zones in answers.items():
        here = Point(*TO_WGS.transform(*at))
        for name, days, times, code in zones:
            key = code if code in sources else by_name.get(name)
            if key is None:
                unknown.setdefault(code or name, [name, days, times, []])[3].append(at)
            elif not (key in drawn and drawn[key].contains(here)):
                misplaced.setdefault(key, []).append(at)
    print(f'zones on the council map that parking_sources.json lacks: {len(unknown)}')
    for code, (name, days, times, at) in sorted(unknown.items()):
        print(f'  {code} | {name} | {days} | {times} | {len(at)} points, BNG {at[:8]}')
    print(f'zones with street points outside their drawn shape: {len(misplaced)}')
    for code, at in sorted(misplaced.items(), key=lambda kv: -len(kv[1])):
        print(f'  {code} | {len(at)} points, BNG {at[:5]}')
    return 1 if unknown else 0


if __name__ == '__main__':
    sys.exit(main())
