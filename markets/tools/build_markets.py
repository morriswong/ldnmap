#!/usr/bin/env python3
"""Build data/markets.json: the fairs and pop-ups in data/found.json (the map shows only those).

The Greater London Authority's street markets layer can still be merged in with --with-gla (the
map used it until 2026-12-08; the user wants only independent fairs and pop-ups, not council markets).

Source: the ArcGIS layer behind City Hall's map at https://maps.london.gov.uk/street-markets/
(one point per market, with day-by-day opening times, categories and a website).

For each market we keep its name, postcode, position, the opening hours as written, its
website, its categories and a schedule:

  days    {"0".."6": [open, close]} minutes after midnight, London time; "0" is Sunday (JS getDay)
  weeks   null for every week, else which weeks of the month: 1-4, -1 last, -2 second to last
  months  null for all year, else the months it runs in (1-12)
  dates   (found.json) {"YYYY-MM-DD": [open, close]} dated openings; [] = that day, times not listed
  range   (found.json) [from, to]: the weekly pattern only runs between these dates
  approx  (found.json) the times have a caveat: the card says to check the website
  sure    false when the hours can't be read ("See website", "every 2nd Saturday", "Monthly");
          the app then says "Check the website" and never guesses

Run: python3 tools/build_markets.py                       (found.json only)
     python3 tools/build_markets.py --with-gla [FILE.geojson] (also the council layer, fetched or a saved copy)
"""
import json, re, sys, urllib.request, datetime, os

LAYER = 'https://gis.london.gov.uk/arcgis/rest/services/apps/street_markets_for_web_03/MapServer/0'
OUT = os.path.join(os.path.dirname(__file__), '..', 'data', 'markets.json')
FOUND = os.path.join(os.path.dirname(__file__), '..', 'data', 'found.json')   # independent markets, kept by hand

DAYS = ['sun', 'mon', 'tues', 'weds', 'thurs', 'fri', 'sat']   # index = JS getDay()
NONE = 32503680001000                                         # the layer's "no time" (year 3000)

CATS = [  # layer field -> our category
    ('fresh_produce', 'produce'), ('farmers', 'farmers'), ('hot_food', 'streetfood'),
    ('specialty', 'specialty'), ('general_', 'general'), ('clothingfashion', 'fashion'),
    ('jewellreyaccessories', 'jewellery'), ('vintage1', 'vintage'), ('antiques1', 'antiques'),
    ('books1', 'books'), ('music1', 'music'), ('fabrictextiles', 'fabric'), ('evening_night', 'night'),
]

MONTHS = {m: i + 1 for i, m in enumerate(['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'])}
DAYWORD = {'sun': 0, 'mon': 1, 'tue': 2, 'wed': 3, 'thu': 4, 'fri': 5, 'sat': 6}
ORD = {'1st': 1, 'first': 1, '2nd': 2, 'second': 2, '3rd': 3, 'third': 3, '4th': 4, 'fourth': 4, 'last': -1}


def fetch():
    q = LAYER + '/query?where=1%3D1&outFields=*&outSR=4326&f=geojson'
    with urllib.request.urlopen(q, timeout=60) as r:
        return json.load(r)


def minutes(ms):
    t = datetime.datetime.fromtimestamp(ms / 1000, datetime.timezone.utc)   # stored as wall time in UTC
    return t.hour * 60 + t.minute


def schedule(p):
    days = {}
    for i, d in enumerate(DAYS):
        o, c = p.get(d + '_open'), p.get(d + '_close')
        if o and c and o != NONE and c != NONE:
            om, cm = minutes(o), minutes(c)
            if om == 0 and cm == 0: continue         # 00:00-00:00: the layer's "no times given"
            if cm == 0: cm = 24 * 60                 # closes at midnight
            if cm <= om: cm = 24 * 60                # past midnight: show it open to the end of the day
            days[str(i)] = [om, cm]
    return days


def read_text(text):
    """Weeks of the month, months, and whether the text is clear enough to trust."""
    t = (text or '').lower().replace('–', '-').replace('—', '-')
    weeks, months, sure = None, None, True
    if not t.strip() or 'see website' in t or 'see web' in t:
        return None, None, False
    m = re.search(r'\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\s*-\s*(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)', t)
    if m:
        a, b = MONTHS[m.group(1)], MONTHS[m.group(2)]
        months = [((a - 1 + k) % 12) + 1 for k in range((b - a) % 12 + 1)]
    if re.search(r'2nd\s+last|second\s+to\s+last', t):
        weeks = [-2]
    else:
        found = re.findall(r'\b(1st|first|2nd|second|3rd|third|4th|fourth|last)\b\s*(?:&\s*\w+\s*)?(?:sun|mon|tue|wed|thu|fri|sat|week|of)', t)
        if found:
            weeks = sorted(set(ORD[f] for f in found), key=lambda w: (w < 0, w))
    if re.search(r'every\s+(2nd|4th|second|fourth)', t):
        sure = False                             # every 2nd Saturday: of the month, or fortnightly?
    if weeks is None and re.search(r'month|monthly|fortnight|every other|alternate|every \d(st|nd|rd|th)|every 2nd|every 4th', t):
        sure = False                             # monthly, but not which week
    if 'every other' in t or 'alternate' in t:
        sure = False
    return weeks, months, sure


def build(src):
    out, skipped = [], []
    for f in src['features']:
        p, g = f['properties'], f.get('geometry')
        name = (p.get('market_name') or '').strip()
        if not g or not name:
            skipped.append((name or '?', 'no position' if not g else 'no name'))
            continue
        lng, lat = g['coordinates'][:2]
        text = (p.get('opening_hours') or '').strip()
        days = schedule(p)
        weeks, months, sure = read_text(text)
        if not days: sure = False
        web = (p.get('website') or '').strip()
        if web in ('0', 'nan'): web = ''
        if web and not web.startswith('http'): web = 'https://' + web
        out.append({
            'id': str(p['objectid']), 'src': 'gla', 'name': name, 'pc': (p.get('post_code') or '').strip(),
            'll': [round(lng, 6), round(lat, 6)], 'hours': text, 'web': web,
            'cats': [c for k, c in CATS if str(p.get(k)) == '1'],
            'days': days, 'weeks': weeks, 'months': months, 'sure': sure,
        })
    out.sort(key=lambda m: m['name'].lower())
    return out, skipped


if __name__ == '__main__':
    args = sys.argv[1:]
    markets, skipped = [], []
    if '--with-gla' in args:
        args.remove('--with-gla')
        markets, skipped = build(json.load(open(args[0])) if args else fetch())
    found = json.load(open(FOUND))['markets'] if os.path.exists(FOUND) else []
    markets = sorted(markets + found, key=lambda m: m['name'].lower())
    with open(OUT, 'w') as fh:
        json.dump({'source': 'LDN Markets: independent fairs and pop-ups found by web research (see each source)',
                   'built': datetime.date.today().isoformat(), 'markets': markets}, fh, separators=(',', ':'), ensure_ascii=False)
    print(f'{len(markets)} markets written ({len(found)} from found.json), {sum(1 for m in markets if not m["sure"])} with hours to check, '
          f'{sum(1 for m in markets if m["weeks"])} monthly, {len(skipped)} skipped')
    for s in skipped: print('  skipped:', *s)
