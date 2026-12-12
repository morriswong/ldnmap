# LDN Markets (markets/)

London's independent fairs and pop-up markets (like Urban Garden Fair's) on one map, opening on this weekend: a Discover
tab (this weekend, the next 30 days or open now, a strip of days, kinds) and a Map tab. **No council street markets and no weekly markets** (the user's choice, 2026-12-08): only fairs,
pop-ups and seasonal or monthly markets; the tests fail on anything else.
Its own Cloudflare Pages site (`ldnmarkets`: `main` → ldnmarkets.pages.dev, `dev` → dev.ldnmarkets.pages.dev),
deployed by `.github/workflows/deploy-markets.yml` for changes under `markets/`. The repo-wide rules in the root
CLAUDE.md hold here too: dev first, the user confirms on a real phone before main; never commit a real Mapbox token
(`__MAPBOX_TOKEN__` in `app.js`, filled in by the deploy); Mapbox GL JS v2.15.0.

- `index.html`, `style.css`, `app.js`: the page, built from concept A of the design canvas
  (claude.ai/artifact/Wq5ZsRAmwakaPTrqBTDAcJ, page "A, developed"). No build step, plain scripts. index.html's head
  starts `data/markets.json` before the stylesheets (`window.__markets`). **The map is the page.** Only markets on in
  the view get pins (`onAll`, from `onLine(m)`; view `weekend` (the default) / `month` (the next `MONTH_DAYS` = 30 days, card line from `monthLine()`) / `now` / `today` /
  `weekend` / `day` + `pickDay`, filter `what`);
  the source clusters them into count bubbles up to zoom 12. `inView` = those inside the map, nearest first (to you,
  else the map's centre); the card shows one (`selId`) with arrows to the next; a pin tap selects, a tap on the
  selected pin opens details. On a phone the card folds away (its chevron or a swipe down: `cardHidden`) into the
  `#peek` tab; the tab or a pin tap brings it back. **Discover or map** (`mode` `'discover'` (the default) / `'map'`, `setMode()`; `#modes` in the computer's top, `#tabs` along a phone's bottom; `body[data-mode]`). Discover opens on `view` `'weekend'`: `discoverHead()` (the view's title, This weekend / Next 30 days / Open now, a strip of 14 days whose bars are each day's count, one fair to start with (nearest to you, else the first to open of those on 4 days or fewer of the next 30, whatever their pattern, so a month-long Christmas market never leads), and kind tiles that set `what` for both tabs), then the list (`renderList()`,
  `listGroups()`) is every market on in the view across London, under a heading per day (by its first date in the view;
  a market on more than 4 days of the 30 goes under "On most days"), by start time then distance. On a phone it takes the
  screen and a row opens the market on the map (`listBack`: Back returns to the list); on a computer it fills the column
  and a row hover marks its pin. app.js and markets-rules.js share one global scope: a test fails if app.js
  redefines one of its functions. One control: the sheet (`openSheet()`: find, when, day, what). Details: `openDetails()`
  (a sheet over the map on a phone, the left column on a computer). A computer also gets a floating column (count,
  the three time buttons, the card, the nearby list) and map padding on the left so "nearest" is what you see.
  Rules from the canvas: never more than ~10 named pins; one control on the map; tomato means on; fairs & pop-ups
  carry an ink ring and their kind on the card.
- `markets-rules.js`: the opening logic, London time, no DOM (`marketStatus()` → `open` / `later` / `closed` /
  `unknown`, `nextOpening()`, `statusLine()`, `weekRows()`, `patternNote()`). Tested by `tests/markets.test.mjs`
  (`npm test` here or at the root). `markets/package.json` has no `"type": "module"`, so the tests can `require` it.
- `data/markets.json`: built by `python3 tools/build_markets.py` from `data/found.json` alone. `--with-gla` would
  merge in the Greater London Authority's street markets layer (the data behind maps.london.gov.uk/street-markets). Each market: `days` (`"0"` Sunday … `"6"`,
  `[open, close]` minutes), `weeks` (null, or weeks of the month: 1-4, -1 last, -2 second to last), `months`
  (null or 1-12), `sure`. **Never guess hours:** wording the build can't read ("See website", "Monthly",
  "every 2nd Saturday", or no times) is `sure: false`, shown as "Hours unclear · check the website".
- `data/found.json`: independent and organiser-run markets and fairs (makers, plants, vintage, car boots, Christmas…)
  found by web research on 2026-12-08 in three rounds (a second sweep the same day added pop-up, cultural and diaspora fairs like Urban
  Garden Fair's, cat `cultural`, the "Cultural fairs" filter; a third by kind: Asian, South Asian and Middle Eastern, African,
  Caribbean and Latin, makers, plants, food and drink, listings; a fourth, of Eventbrite, on 2026-12-09), kept by hand; weekly markets, farmers' markets and car
  boots were set aside (`data/research/2026-12-08-dropped-weekly.json`); the raw research with every source is in `data/research/`. Same
  fields plus `dates` (`{"YYYY-MM-DD": [open, close]}`, `[]` = that day, times not listed), `range` (`[from, to]`
  for the weekly pattern), `approx` (times with a caveat: the card says to check), `src: 'found'`, `source` (the page
  that confirmed it), `checked`, `placed: 'venue'` (pin from the venue's name, not a postcode). Ids are strings
  (`f1`… for found, the GLA's object ids for the rest). Dated fairs go stale: re-check them every few months.
- Look: paper and ink with one accent, tomato (`--on`): a pin is on; fairs & pop-ups have an ink ring. The awning
  stripe is the brand mark. Type: Bricolage Grotesque, served from `fonts/` (latin and latin-ext woff2, OFL; never a font CDN).
