# data/

Static data the page fetches. The parking layer's files are in `parking/` (see its README).

## ccz.geojson: the Congestion Charge zone

The London Congestion Charge zone as one GeoJSON Feature (a MultiPolygon in WGS84: the zone and
a 2,700 m² strip by Green Park, near Hyde Park Corner, that the source keeps as a separate shape), about 7 KB.

- **Source:** Transport for London, roads open data,
  `https://s3-eu-west-1.amazonaws.com/roads.data.tfl.gov.uk/boundaries/CC_Boundary_20211026_Shape%20Files.zip`
  (listed at <https://roads.data.tfl.gov.uk/>, `boundaries/` folder). Its metadata says the boundary
  was last updated 20 May 2018; the zone hasn't changed since.
- **Licence:** TfL open data terms, which use the Open Government Licence v2.0. Attribution:
  "Powered by TfL Open Data" (shown on the map with the layer). The boundary contains OS data
  © Crown copyright and database rights.
- **Fetched:** 20 November 2026.
- **Built by:** `python3 tools/build_ccz.py` (no dependencies). It reads the shapefile (British
  National Grid), simplifies each ring with Douglas–Peucker at 2 m, and converts to WGS84 with the
  OS's Helmert transform, which is good to a few metres. Checked against TfL's own WGS84 copy of the
  same boundary (`boundaries/ccz.json`, 2019): every vertex within about 2 m.

The zone's rules (hours, prices, the Christmas break) are in `congestion.js`.

## places.json: what people call each part of London

- **Used by:** the app's home page (`PlaceNames.swift`), as `[name, latitude, longitude, weight]`. The website doesn't use it.
- **Source:** OpenStreetMap's named places, © OpenStreetMap contributors (ODbL).
- **Built by:** `python3 tools/build_places.py` (no dependencies). Checked at the 32 places in `tools/design-check/places.json`.

## ulez.geojson: the Ultra Low Emission Zone

London's ULEZ, as it has been since 29 August 2023, as one GeoJSON Feature (a MultiPolygon in WGS84), about
48 KB. Only the iPhone app uses it: it draws the zone and says whether a parking place is in it.

- **Source:** the "Ultra Low Emission Zone" feature service from Transport for London's own ArcGIS account,
  `https://services1.arcgis.com/YswvgzOodUvqkoCN/arcgis/rest/services/Ultra_Low_Emission_Zone/FeatureServer/0`
- **Licence:** Open Government Licence v3.0
- **Built by:** `python3 tools/build_ulez.py` (no dependencies), which simplifies each ring at 8 m. Checked on
  30 December 2026 against TfL's Low Emission Zone boundary, which covers the same area: 5,999 of 6,000 random
  points in and around London gave the same answer. It can't tell which side of a boundary road a car is on.

## bank-holidays.json

England and Wales bank holidays (`dates`, `YYYY-MM-DD`), used by the Congestion Charge's weekend
hours. Source: <https://www.gov.uk/bank-holidays.json> (Open Government Licence). The same list is
in `parking/rules.json`; `python3 tools/update_bank_holidays.py` refreshes both.
