#!/usr/bin/env python3
"""What people call each part of London, for the app's home page: data/places.json, as [name, latitude, longitude, weight].

Apple's own answer for a spot in Soho is "City of Westminster". These are OpenStreetMap's named places (ODbL), and the
app says the nearest one's name, by its distance times its weight: a town is known from further off than a hamlet.
Run it again when a name is wrong or missing, having put it right on OpenStreetMap.
"""
import json, pathlib, sys, urllib.parse, urllib.request

OUT = pathlib.Path(__file__).resolve().parent.parent / "data" / "places.json"
QUERY = '[out:json][timeout:50];node["place"~"^(town|suburb|quarter|neighbourhood|village|hamlet)$"]["name"](51.28,-0.52,51.70,0.34);out;'
WEIGHTS = {"town": 0.6, "suburb": 0.7, "village": 0.8, "quarter": 1, "neighbourhood": 1.3, "hamlet": 1.5}
SERVERS = ["https://overpass-api.de/api/interpreter", "https://overpass.kumi.systems/api/interpreter"]


def fetch():
    for url in SERVERS:
        try:
            ask = urllib.request.Request(url, urllib.parse.urlencode({"data": QUERY}).encode(), {"User-Agent": "parking-map-build/1.0"})
            return json.load(urllib.request.urlopen(ask, timeout=60))["elements"]
        except OSError as e:
            print(url, e, file=sys.stderr)
    sys.exit("No server answered, so data/places.json is as it was.")


def main():
    # Estates and blocks are neighbourhoods too on OpenStreetMap, but nobody says they're parking in one.
    skip = ("estate", "court", "house", "gardens estate", "village estate")
    places = sorted({(e["tags"].get("name:en", e["tags"]["name"]), round(e["lat"], 4), round(e["lon"], 4), WEIGHTS[e["tags"]["place"]]) for e in fetch()
                     if not e["tags"]["name"].lower().endswith(skip)})
    if len(places) < 400:
        sys.exit(f"Only {len(places)} places, so something is wrong. data/places.json is as it was.")
    OUT.write_text("[\n" + ",\n".join(json.dumps(p, ensure_ascii=False) for p in places) + "\n]\n")
    print(len(places), "places,", OUT.stat().st_size // 1024, "KB")


if __name__ == "__main__":
    main()
