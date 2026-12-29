# CanPark for iPhone

SwiftUI and MapKit. The parking and Congestion Charge rules are the website's own files
(`../parking-rules.js`, `../congestion.js`), run in JavaScriptCore; `rules.json` and the zones are
bundled from `../data`. Street tiles come from the live site and are cached on the phone.

- `xcodegen generate` makes `FreePark.xcodeproj` (not in git) from `project.yml`.
- `./test.sh` builds and runs the tests. Don't use Xcode's test command: it can hang launching the app.
- `bundle exec fastlane beta` builds, signs and uploads to TestFlight. It needs `fastlane/.env`
  (see the top of `fastlane/Fastfile`), which must never be committed: this repo is public.

`Navigation/` holds in-app directions: Apple's routes (MKDirections, so the start and end go to Apple),
with our own following, rerouting and voice, since MapKit has no ready-made guidance.

Rules and zones only change with a new app version; street tiles refresh every few days.
