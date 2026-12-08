# LDN Markets (markets/)

Every London street market on one map, coloured by whether it's open now or at a day and time picked.
Its own Cloudflare Pages site (`ldnmarkets`: `main` → ldnmarkets.pages.dev, `dev` → dev.ldnmarkets.pages.dev),
deployed by `.github/workflows/deploy-markets.yml` for changes under `markets/`. The repo-wide rules in the root
CLAUDE.md hold here too: dev first, the user confirms on a real phone before main; never commit a real Mapbox token
(`__MAPBOX_TOKEN__` in `app.js`, filled in by the deploy); Mapbox GL JS v2.15.0.

- `index.html`, `style.css`, `app.js`: the page. No build step, plain scripts. index.html's head starts the
  `data/markets.json` download before the stylesheets (`window.__markets`). **One question: what's on?** The view is
  `now` / `today` / `weekend` / `day` (Pick a day, `pickDay` days ahead); `slot(m)` says whether a market is on in it
  (`now`, `soon` = later today, `day`, or false) and its time line. Only markets that are on are drawn and listed;
  the rest come back with "Show them too" (`showAll`, grey). The list has two sections (`SECTIONS`), **Fairs &
  pop-ups first, then Regular markets**, by `marketType()` in markets-rules.js (regular = a weekly pattern every
  week; occasional = monthly, set dates or a seasonal range); on the map fairs & pop-ups have an ink ring. Six "what" tabs (`WHAT`; Christmas only in Nov–Dec).
  Phone: the panel is a bottom sheet (`setSheet('low' | 'mid' | 'full')`); computer: a column on the left.
- `markets-rules.js`: the opening logic, London time, no DOM (`marketStatus()` → `open` / `later` / `closed` /
  `unknown`, `nextOpening()`, `statusLine()`, `weekRows()`, `patternNote()`). Tested by `tests/markets.test.mjs`
  (`npm test` here or at the root). `markets/package.json` has no `"type": "module"`, so the tests can `require` it.
- `data/markets.json`: built by `python3 tools/build_markets.py` from the Greater London Authority's street
  markets layer (the data behind maps.london.gov.uk/street-markets). Each market: `days` (`"0"` Sunday … `"6"`,
  `[open, close]` minutes), `weeks` (null, or weeks of the month: 1-4, -1 last, -2 second to last), `months`
  (null or 1-12), `sure`. **Never guess hours:** wording the build can't read ("See website", "Monthly",
  "every 2nd Saturday", or no times) is `sure: false`, shown as "Hours unclear · check the website".
- `data/found.json`: independent and organiser-run markets and fairs (makers, plants, vintage, car boots, Christmas…)
  found by web research on 2026-12-08, kept by hand; the raw research with every source is in `data/research/`. Same
  fields plus `dates` (`{"YYYY-MM-DD": [open, close]}`, `[]` = that day, times not listed), `range` (`[from, to]`
  for the weekly pattern), `approx` (times with a caveat: the card says to check), `src: 'found'`, `source` (the page
  that confirmed it), `checked`, `placed: 'venue'` (pin from the venue's name, not a postcode). Ids are strings
  (`f1`… for found, the GLA's object ids for the rest). Dated fairs go stale: re-check them every few months.
- Look: a printed market programme. Paper and ink, one accent, tomato (`--on`): a solid dot is on, a tomato ring
  is on later today, small grey dots are what isn't on (only with Show them too). The awning stripe across the top
  is the brand. Type: Bricolage Grotesque, served from `fonts/` (latin and latin-ext woff2, OFL; never a font CDN).
- The GLA layer dates from about 2020 and states no licence: the card credits it and says to check the website.
