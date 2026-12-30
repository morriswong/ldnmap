#!/usr/bin/env python3
"""Add today's typical London pump prices to a CSV: python3 tools/fuel_history.py <file.csv>

The website's fuel lookup only knows today's prices, so .github/workflows/fuel-history.yml runs this
once a day and keeps the result on the `fuel-history` branch. One row per London day: the median
price in pence per litre of each fuel, and how many stations it's from. Nothing else is saved.
"""
import csv
import json
import os
import sys
import time
import urllib.request
from datetime import datetime
from zoneinfo import ZoneInfo

URL = 'https://freeparkldn.pages.dev/api/fuel?area=london&fuel='
FUELS = ['E10', 'E5', 'B7_STANDARD', 'B7_PREMIUM']
FIELDS = ['date'] + [f + s for f in FUELS for s in ('', '_stations')]
MIN_STATIONS = 100   # fewer means a broken answer, not London


def check(fuel, d):
    """(median, stations) from the lookup's answer; ValueError when it can't be today's London."""
    price, n = d.get('typical_ppl'), len(d.get('stations') or [])
    if d.get('area') != 'london' or d.get('fuel') != fuel:
        raise ValueError('%s: not a London answer: %s' % (fuel, d.get('error')))
    if d.get('warning'):
        raise ValueError('%s: %s' % (fuel, d['warning']))   # old prices mustn't be filed under today
    if n < MIN_STATIONS or not isinstance(price, (int, float)) or not 80 <= price <= 350:
        raise ValueError('%s: %s from %d stations' % (fuel, price, n))
    return price, n


def with_row(rows, row):
    """The rows with this day's added, or replaced on a second run, oldest first."""
    return sorted([r for r in rows if r['date'] != row['date']] + [row], key=lambda r: r['date'])


def fetch(fuel):
    for attempt in range(3):
        try:
            req = urllib.request.Request(URL + fuel, headers={'User-Agent': 'fuel-history'})
            with urllib.request.urlopen(req, timeout=90) as r:
                return check(fuel, json.load(r))
        except (OSError, ValueError) as e:
            error = e
            if attempt < 2:
                time.sleep(60)
    raise SystemExit('Nothing saved. %s' % error)


def main(path):
    row = {'date': datetime.now(ZoneInfo('Europe/London')).date().isoformat()}
    for fuel in FUELS:
        row[fuel], row[fuel + '_stations'] = fetch(fuel)
    rows = []
    if os.path.exists(path):
        with open(path, newline='') as f:
            rows = list(csv.DictReader(f))
    with open(path, 'w', newline='') as f:
        w = csv.DictWriter(f, FIELDS, lineterminator='\n')
        w.writeheader()
        w.writerows(with_row(rows, row))
    print(row)


if __name__ == '__main__':
    main(sys.argv[1])
