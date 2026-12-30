# Parking data (London boroughs)

Static files for the parking layer. The page fetches `rules.json` and `tiles.json` as it starts
(when the layer is on), the zone chunks (`zt/<x>_<y>.json`) its view touches (`zones.geojson` whole only
as a fallback), and the street tiles (`<borough>/t/<x>_<y>.json`) covering the map's view at
street level, or the walking distance around a place for Park near here. Everything is built by
`tools/build_parking.py` from the sources listed in `tools/parking_sources.json`; it runs
`tools/tile_parking.py` at its end to cut the tiles. The tiles, zone chunks and `tiles.json` are not kept in git:
the deploy cuts them (no network, no packages, a few seconds); run `python3 tools/tile_parking.py` to have
them locally. Every data URL carries `?v=<the data folder's git hash>`
and is cached by browsers for a year, so a data change reaches people with the next deploy.

| File | What it holds |
|---|---|
| `rules.json` | `bankHolidays`: England and Wales bank holidays as ISO dates (gov.uk, OGL; refreshed by `tools/update_bank_holidays.py`). `boroughs`: one entry per borough (name, `bbox`, council URLs, `checked` date, yellow-line wording, charges, optional `bankHolidays` (`"free"` or `"charged"`: what pay and display does on bank holidays; absent = not known) and `maxStayDefault` (the council's default max stay), `zoneCount`, `knownHours`, `detail` when it has street files, `listOnly` when it has no zone boundaries). `rules`: one rule per zone or street rule, keyed `"<borough>:<zone>"` (`hf:E`) or `"<borough>:<street rule>"` (`hf:K-Richford`); a `listOnly` borough's rules have no geometry and are shown as a list |
| `zones.geojson` | Every zone polygon, simplified to about 2-3 m (`ZONE_TOLERANCE` in `tools/tile_parking.py`), so a place right on a boundary can fall in the zone next door. Properties: `b` (borough id), `zone`, `rule`, `lx`/`ly` (a point inside the zone for its label). Boroughs that publish no zone boundaries have one feature with `outline: 1` instead: their borough boundary (London Datastore, OGL) |
| `<borough>/streets.geojson` | Street pieces inside that borough's zones. Properties: `name`, `zone`, `rule`, `tfl` (1 on TfL red routes, where zone rules don't apply), `cls` (1 = main road … 5 = service road) |
| `<borough>/machines.geojson` | Ticket machines from OpenStreetMap: `id`, `zone`, `type` (`Card only`, `Card & cash`, `Unknown`), `pdf` |
| `tiles.json` | The tile grid (`lng`, `lat`: a tile's size in degrees, 0.015 x 0.01, about 1 km square) and, per borough (`b`), the tiles that have data, as `"<x>_<y>"`: tile x, y covers lng `[x*lng, (x+1)*lng)`, lat `[y*lat, (y+1)*lat)`; and `z`, per zone chunk `"<x>_<y>"`, its box `[west, south, east, north]` (its zones' boxes together, rounded outwards) |
| `zt/<x>_<y>.json` | One chunk of `zones.geojson` (`{"features": [...]}`): each zone once, in the chunk of the 0.03 x 0.02 degree square (about 2 km) its label point (`lx`, `ly`; an outline's box centre) is in. The page loads the chunks its view touches; `zones.geojson` is the fallback (no `z`, or zoomed far out) |
| `<borough>/t/<x>_<y>.json` | One tile of a borough's street data: `s` streets, `k` kerb, `m` machines, as in the files below, each with `n` (its index in the borough file). A piece is in every tile its bounding box touches; the page adds it once, by `n`. The page uses tiles; the whole-borough files are its fallback for a borough missing from `tiles.json` |
| `<borough>/kerb.geojson` | Bays and yellow lines where OpenStreetMap has them: `kind` (`bay`, `single_yellow`, `double_yellow`), `side` (`left`, `right`, `both`, relative to the street's drawing direction), `zone` |

## Rules

Days are `0` = Sunday … `6` = Saturday. Times are Europe/London, `from` inclusive and `to`
exclusive. Each rule has:

- `hours`: the council's own wording (shown on the card)
- `periods`: controlled times parsed from it by `tools/parking_hours.py`, or `null` when the wording
  couldn't be read. A `null` rule is shown grey ("hours unknown"), never coloured by a guess.
- optional `unsure` (times shown as unknown, e.g. where two zones drawn as one area differ),
  `maxStay`, `note`, `pdf`/`url`, `permit` (permit-holders-only times), `permitOnly`
  (whole zone), `event` (different `periods`/`maxStay` on event days, and `bankHolidayPeriods` when an event on a bank holiday has its own), `streets` (a street rule:
  the named streets in `zone` follow this rule instead of the zone's), `bankHolidays` (overrides the
  borough's) with `bankHolidayExcept` (`["12-25"]`: month-days that are free even so), `price`
  (this zone's own prices, when they differ from the borough's charges: `{perHour, note, url}` for
  one hourly price, or `{bands: [{band, co2, perHour}], note, url}` when the zone is priced by
  emissions band, as Westminster's parent zones are; `bands` wins over `perHour`) and
  `payCode` (`{provider: "RingGo", code}`: the pay-by-phone location code)

Borough `charges` take one of these shapes: emissions `bands` (`[{band, co2, perHour}]`, with
`dieselPerHour`), `{model: "flat", perHour}`, `{model: "fuel", byFuel: {electric, petrol, diesel, other}}`
(per hour, as RingGo lists them), `{model: "zone"}` (each rule has its own `price`) or `{model: "note"}`
(prices set street by street; only the `note` and link). All can carry `visitorFromPerHour`, `note`,
`url` and `checked` (the date the prices were read). Borough `payProvider` names the pay-by-phone
service (`"RingGo"` or `"PayByPhone"`), and `ringgo` in `parking_sources.json`
(`{slug, locations: {code: lastTariffUpdate}}`) is what `tools/check_parking_sources.py` watches.

On a bank holiday (`isControlled(…, bankHoliday)`, where `bankHoliday` is the date's `'MM-DD'` or
`true`), event-day hours win on an event day; otherwise a `"free"` policy is free, `"charged"` keeps
the normal hours, and with no policy (or `"unknown"`, for a zone whose council says it varies) anything
that would be controlled shows as unknown.

`parking-rules.js` turns these into `'ctrl'`, `'free'`, `'permit'` or `'unknown'`
(`isControlled(ruleKey, day, minutes, eventDay, bankHoliday)`) and finds the next change
(`nextChange`, for the card's "free from 10pm"); `tests/parking.test.mjs` tests it.

### How Park near here lists zones and streets

Park near here lists **zones**, not streets. The named, non-`tfl` pieces in each nearby borough's
`streets.geojson` whose `rule` is their zone's own (`"<borough>:<zone>"`) make one row per zone:
"Zone C · 2 min · £4.20/hr", priced and timed by the zone's rule. Its walk is to the nearest of
those streets, or about a minute when the place is inside the zone's polygon in `zones.geojson`.
A street whose `rule` is a street rule (`hf:H-long`, `hf:K-Richford`: a pay-by-phone strip, a
different max stay) keeps a row of its own, with its zone under its name, so nothing is hidden;
the zone's card lists these streets too. On the map the listed zones' outlines (`zones.geojson`'s
polygons, not the `outline` ones) are drawn in their row's colour and the view fits them; a zone's
card frames that zone and colours its streets.

### How Park near here prices a stay

`ruleTariff(ruleKey)` in `parking-rules.js` finds a rule's hourly price, first match wins:

1. the rule's `price.bands`: a range, lowest to highest band (`basis: "bands"`);
2. the rule's `price.perHour`: exact (`"zone"`), unless the borough prices by emissions `bands` or
   `byFuel`, where the zone's price is its cheapest band, so a `"from"` price with no known top
   (Lambeth, Lewisham);
3. the borough's flat `perHour` (`"flat"`, exact);
4. the borough's emissions `bands` (`"bands"`, a range);
5. the borough's `byFuel` rates (`"fuel"`, a range);
6. none (`model: "note"`, or a `"zone"` borough's rule without a `price`): the price is unknown and
   the zone or street card shows the borough's `note` and links its `url`.

`planStay()` multiplies the stay's paid minutes by the lowest and highest rate (`costMin`, `costMax`;
`costMax` is null for a `"from"` price) and gives an exact `cost` only when there's one price (or
nothing to pay). Diesel surcharges and visitor rates are left out. A rule with no `maxStay` takes
the borough's `maxStayDefault`; a `maxStay` that can't be read as one length is never replaced
by it. The list's **Cheapest** order sorts by `costMin`.

Park near here opens with no stay chosen ("Now · any length"). Then `stayFromNow()` works out how
long you can park from the arrival under each rule, looking a week ahead with the same status
segments as `planStay()`: the stay ends at the first permit-holders-only or unclear time, or when
a paid stretch reaches the max stay (free time in between starts a new stretch). Zones and
streets that are permit-only at the arrival are left out. Each row shows the hourly rate
(`ruleTariff()`: `£2.32/hr`, `£4.78–£10.58/hr`, `from £2.32/hr`, or "Price unknown"), and
**Cheapest** sorts by its lowest rate,
free first. A zone's or street's card prices the time you can stay, up to 24 hours.

### The Congestion Charge

For a place inside the Congestion Charge zone (`data/ccz.geojson`, see `data/README.md`), the
results show the trip's charge above the list (never added to the rows' prices), a tip for an
arrival that makes it free, and, when the trip is charged, one row for the best parking just outside
the charge zone. That row comes from the same street files: the boroughs with a zone within 2.5 km
of the place, the named, non-`tfl` pieces whose nearest point to the place is outside the charge
zone, grouped into zones and odd streets as above, allowed for the plan (no permit-only time, no
over-max stay) and with readable hours. The shortest walk within 25 minutes wins; nothing within
that, no row.

## Coverage

Every London borough (and the City) is in `tools/parking_sources.json`. Where a council publishes zone
boundaries in a machine-readable form they are drawn and coloured. Where it publishes them only as a
map (a PDF or a web map), they are traced from that map and placed by fitting the map's own borough or
ward boundary to the real one; where it publishes a list of streets per zone, each zone is drawn
around those streets in OpenStreetMap. Each such borough's `notes` says which, with the fit's error.
Where a council publishes only a web list of zones and hours, the borough is outlined and the list is
shown; where it publishes neither, the outline carries a note and a link. Hours are never guessed:
times the council's wording doesn't settle are `unsure` (shown as unknown).

### Zones not drawn

A zone the council has must never be left off the map silently. Every zone in
`parking_sources.json` is either drawn or declared in its borough's `notDrawn`, with the reason; the
build stops and the tests fail otherwise, and each declared code must appear in this table.

| Borough | Zones not on the map |
|---|---|
| Bromley | BAR, BB, D, E, F, FV, G, H, K, LB*, LIN, PLD, S, WMR, Z5 |
| Croydon | Station Road Kenley |
| Ealing | MM1 |
| Havering | GP6 |
| Hillingdon | DR, E1, HY3, HY8, N2, R1, RL, RL2, RM4, TC, UK, WD6, WD7, WD8, HY10 |
| Hounslow | TRS |
| Lewisham | MT/E |
| Richmond upon Thames | M3, M4, M5, M8, M9 |
| Wandsworth | A1/A2, A1/A3, A1/A5, AO, D5b |

Barnet publishes no zone boundaries it lets others copy (borough outline only).

Some zones come from somewhere other than the borough's own map: `tools/parking_lists/extra_zones.geojson` holds each one's
shape, hours, source and the date it was read (30 December 2026). It has Sutton's 13 permit parking areas, five newer
Barking & Dagenham areas, Brent BT, Enfield Electric Quarter, Hounslow Gresham Road, Nursery Close and KBR, Croydon
Somerset Gardens, Richmond's Twickenham event zone, and most of Bromley's and Hillingdon's. Those two boroughs' are drawn as
streets: Bromley's are the ones its traffic orders in the London Gazette cover in full, Hillingdon's the ones named in the
schedules it prints with its parking consultations and in its orders. A street known to be covered only in part, a main road in
Hillingdon, or a street given two sets of hours isn't drawn, since the rest of it may have other rules. `only` in the file
names a zone's streets, so the ends of other roads that meet them aren't given its hours. The build says so when a borough's own source
gains one of these, and it can then come out of the file.

A borough whose own list couldn't be checked has `mayLackZones` in `parking_sources.json`, with why (Enfield, Greenwich).
In a borough with that or `notDrawn`, the app says about a street outside every zone that some zones aren't on the map.

Lambeth's zones X and Y start on 29 March 2027 and aren't in yet.

That check can't see a zone nobody recorded. Where zones are traced from a picture or a street list,
compare them with a second source before calling the borough complete: its traffic orders, its permit
pages, or a point lookup. A shape that can't be traced still gets an entry in `zones`. (Hounslow lost
nine zones this way until 2026-11-28.) For Hounslow, `tools/hounslow_zones.py` asks the council's map
which zones exist.

### Zones left with unknown hours

Checked 2026-11-26. These stay grey until a source settles them:

- **Barking & Dagenham C, G (2), I, J:** the council's map data says "8.30am-9pm" with no days, and
  neighbouring town-centre zones differ (Mon–Fri or Mon–Sat). **SSW** (Southwood Primary) has no hours
  in the data. The council's website refuses scripted requests; check in a browser or on the signs.
- **Enfield "Excluded area" polygons:** the map data only cites a traffic order ("See TP …"), which
  wasn't found. They may be outside the zone's controls rather than controlled differently. The
  council's website refuses scripted requests.
- **Barking & Dagenham CH1, CH (3), SGV (2), STR (2):** newer areas on the council's map with no hours in the data (CH1's
  are only a proposal).
- **Bromley PGE, Z1, Z5:** the council's permit page and its traffic orders give different hours.
- **Hillingdon RL2–RL4, N2, RM2:** seasonal hours, or sources that disagree. Orders that give a time but no days are read as every day.
- **Croydon Sanderstead:** Saturday only; the council's table and its pay bays disagree.
- **Hounslow Nursery Close:** the traffic order gives times but no days.
- **Havering HH2, RO4:** no hours found (HH2 is only 362–366 Dagnam Park Drive and 2 North Hill Drive).
- **Wandsworth A1/A5:** the council says "Operational times vary between the two zones, please check
  signs". No geometry.

Event-day-only zones (Enfield, Haringey, Hounslow R, Richmond R) have `periods: []` on purpose.

## Keeping it current

`.github/workflows/parking-watch.yml` runs `tools/check_parking_sources.py` every Monday. It opens a
`parking-data` issue when a MyRingGo location's "Last tariff update" changes (boroughs with a `ringgo`
entry in `parking_sources.json`: `{slug, locations: {code: last update}}`), when a London borough
publishes or changes a parking traffic order in the DfT's D-TRO service (`tools/dtro.py`; boroughs are
matched by their GeoPlace `swaCode`; needs the `DTRO_CLIENT_ID`/`DTRO_CLIENT_SECRET` secrets), or when
the bank holiday list is about to run out. It logs how many orders each borough has in D-TRO, since
councils are still joining. For boroughs not in D-TRO yet it reads parking notices from the councils'
own websites (`tools/council_notices.py`: Richmond, Westminster, Kensington & Chelsea, City of London,
Islington, Brent, Merton, Ealing, Wandsworth). H&F, Camden, Southwark, Barking & Dagenham, Bromley,
Harrow, Havering and Hillingdon refuse scripted requests, as does the London Gazette, so those are
checked by hand (`tools/gazette_watch.md`) and filed with `check_parking_sources.py --gazette`. Islington's
`reviewedNotices` holds the version of its consolidated charged-for parking order last checked. None of this edits
the data. After checking an issue, update `parking_sources.json` and the built files, and the recorded
`ringgo` date. Add new MyRingGo codes with a `null` date and run the script with
`--write --only ringgo` to record their current dates without opening issues.

## Sources and gaps

Per borough, `tools/parking_sources.json` records the polygon service and the council page the
hours were copied from (verbatim) with the date they were checked. In general:

- **Zones** come from each council's own GIS service or open-data download. Their attribute hours
  are often stale, so hours come from the council's current web page instead.
- **Hours** are the council's wording, parsed by `tools/parking_hours.py` (run it to self-test).
  Anything it can't read stays `null`, and the build log lists those zones.
- **Streets and red routes:** OpenStreetMap highways clipped to each zone; red routes are ways with
  `operator=Transport for London`.
- **Ticket machines:** OpenStreetMap `vending=parking_tickets`. OSM has only a small fraction of
  machines and rarely records the payment type.
- **Kerbs:** OpenStreetMap `parking:*` street parking tags, on only a few percent of streets. A blank
  kerb means "not mapped", never "unrestricted". Red route kerbs are left out.

Data: London borough councils (per-borough licences in `parking_sources.json`); © OpenStreetMap
contributors (ODbL).

## Rebuilding

```bash
python3 -m venv /tmp/pv && /tmp/pv/bin/pip install shapely pyproj pyshp
/tmp/pv/bin/python tools/build_parking.py            # every borough
/tmp/pv/bin/python tools/build_parking.py hf camden  # some boroughs; the rest are kept
```

Downloads are cached in `/tmp/ldnmap-parking-cache` (set `PARKING_CACHE` to change that); delete
the cache to fetch fresh data.

Bexley's and Ealing's street lists come from `tools/parking_lists/`. To refresh them from the
councils' pages before rebuilding, run:

```bash
python3 tools/fetch_bexley_streets.py
python3 tools/fetch_ealing_streets.py
```
