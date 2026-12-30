# CanPark for iPhone

SwiftUI and MapKit. The parking and Congestion Charge rules are the website's own files
(`../parking-rules.js`, `../congestion.js`), run in JavaScriptCore; `rules.json` and the zones are
bundled from `../data`. Every street tile comes with the app too, in `streets/` (not in git: `test.sh` and fastlane
make it with `../tools/build_app_streets.py`), so the map never waits for a download.

- `python3 ../tools/build_app_streets.py`, then `xcodegen generate`, makes `FreePark.xcodeproj` (not in git) from `project.yml`.
- `./test.sh` builds and runs the tests. Don't use Xcode's test command: it can hang launching the app.
- `bundle exec fastlane beta` builds, signs and uploads to TestFlight. It needs `fastlane/.env`
  (see the top of `fastlane/Fastfile`), which must never be committed: this repo is public.

`Navigation/` holds in-app directions: Apple's routes (MKDirections, so the start and end go to Apple),
with our own following, rerouting and voice, since MapKit has no ready-made guidance.

Rules, zones and streets only change with a new app version: `streets/` has the councils' street tiles and, from
`../tools/other_streets.json.gz`, every other ULEZ street, which `../tools/build_other_streets.py` finds. Rerun that whenever
`../data/parking`'s zones or streets change.
