# CanPark work log

Newest first. What was done, what's checked, and what's next.

## 30 December 2026: build 15

State: build 15 (0.1.0) is in TestFlight for the Internal group, from `feat/ios-smoother` at `bf1f2b5`.

Done
- How CanPark works: one page, shown once, then from the bottom of the home page.
- "This is home" (`HomeSpot`): no reminders for a car left there, or within 100 m where parking is known to be allowed.
- The red card says when the driver parked and why the time is up.
- A plain silver car stands in until the driver adds theirs.

Checked
- 383 tests pass at `bf1f2b5`.

Not checked
- Nobody has looked at the new screens. `UI_PREVIEW` has `welcome`, `overdue` and `athome` for that.

## 30 December 2026: build 14

State: build 14 (0.1.0) is in TestFlight for the Internal group, from `feat/ios-smoother` at `f2043fb`.

Done
- `feat/ios-smoother`, `feat/ios-app` and `main` combined: the smoother map, parking near a place, prices for the
  driver's car, recalls and MOT details, the ULEZ outline, and Add your car.

Checked
- 377 tests pass at `f2043fb`.

Not checked
- Nobody has looked at the combined app on a screen, or tapped through Add your car from start to finish.

Uploading
- `bundle exec fastlane beta` crashes before the upload without a UTF-8 locale. Set `LANG` and `LC_ALL` to `en_US.UTF-8`.

Not live
- The corrected hours and prices are only in the app. If they go on the website, `parking-rules.js` and
  `data/parking/rules.json` must go together.

## 30 December 2026: car pictures and "Add your car"

State: on `feat/ios-app` when written; now in build 14.

Done
- The number plate lookup runs on the live site (`PlateLookup.url`). Build 13 still calls the dev site.
- My car shows a real photo of the driver's model, cut out, side-on, facing right, painted in the car's colour.
  `Resources/Cars/cars.json` lists them with their credits. Any car without a photo gets the 3D car.
- Photos so far: Mazda 3 hatchback and saloon 2014 to 2018, hatchback 2019 on, 10 colours each.
- The lookup doesn't say hatchback or saloon, so the driver picks when a version comes as both.
- `AddCarPage`: plate, "Is this your car?", dates. Nothing is saved until the last step.

Checked
- 262 tests pass at `45a5ea2`. Each step was looked at in the simulator, light and dark.

Not checked
- Nobody has tapped through the Add your car steps from start to finish. Xcode's UI tests hang here, as its unit tests can.

Next
1. Done: build 14, above.
2. Mazda 3 photos: the 2003 to 2013 cars and the 2019 on saloon. The 2014 to 2018 hatchback photo is the 2014 to 2016
   front, so a 2017 or 2018 one would be better.
3. The same for other common UK cars.
4. Car tax dates start working when DVLA's key arrives and is saved as `DVLA_API_KEY`. Already applied for: don't apply again.

Adding a photo
- Wikimedia Commons, with a licence that allows changes (CC0, CC BY, CC BY-SA), truly side-on: the cut-out is at least
  2.6 times as wide as it is tall. Mirror it if it faces left.
- Red cars repaint best, because the paint separates from wheels and chrome by colour. Silver ones need the windows,
  lights and wheels traced by hand.
- Wikimedia limits requests: one download job at a time, and wait the full `retry-after`.
