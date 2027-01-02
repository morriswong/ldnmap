# CanPark work log

Newest first. What was done, what's checked, and what's next.

## 2 January 2027: petrol is a page with a back arrow

State: on `feat/ios-today`, not on TestFlight yet. Build 26 doesn't have it.

Found
- Fuel prices were the home page with its middle swapped, so they kept home's search field, needed a "Back to parking"
  button, and had home's settings under them.

Done
- `FuelPage`, one of the sheet's pages: a back arrow, the fuel as the title and its menu, London's typical price, then the
  stations. No search: moving the map moves the list. Back gives home and the map as they were.
- It opens at half height even from a sheet pulled all the way up, as the prices are on the map.
- With none in view it says "No fuel stations here. Try moving the map." It waits a second, as the map may still be
  on its way to some.
- Home no longer follows the map while it's about fuel. It used to come back with another area's answer for a moment.

Checked
- All 537 tests, 3 of them new. By hand: petrol tile, a station, its X, another fuel, back. Premium diesel at the 16 places
  of `tools/data_levels.sh`; dark, lowest, tallest, the largest text, and Brighton, which has no stations.
- Not checked: a real iPhone, a smaller iPhone, VoiceOver.

## 1 January 2027: the fuel map opens on the nearest stations

State: on `feat/ios-today`, not on TestFlight yet. Build 26 doesn't have it.

Found
- The fuel map kept the parking map's street-level zoom. At 9 of 16 places it said "No fuel stations in view".
- MapKit's `region` and `visibleMapRect` leave out the layout margins. So stations in the top 222 points of the screen had
  no price tag and weren't in the list, at any zoom.

Done
- It opens pulled back to the nearest three stations within 15 km, clear of the sheet and the map buttons. It waits for the
  prices if they're slow, and doesn't move if the map has been touched since.
- "Back to parking" gives back the map as it was. After a search or "Use my location" on the fuel map, it goes to that place.
- Price tags cover the whole screen, and the list is the stations above the half-height sheet, so the two match.

Checked
- All 534 tests, 7 of them new. The 16 places of `tools/data_levels.sh` in light and dark: three stations or more at each.
  In Sutton by hand: petrol tile, back, petrol tile, my location, back.
- Not checked: a real iPhone, a smaller iPhone, VoiceOver, the other fuels by eye.

## 1 January 2027: fuel prices that didn't load

State: build 26 (0.1.0) is uploaded to TestFlight, from `feat/ios-today` at `60090ac`. Build 25 plus this.

Found
- The app asked for prices once and waited up to 65 seconds. On a connection that had gone dead it showed nothing all that
  time, not even the prices saved on the phone, and then an error. The price service did answer, usually in under 2 seconds,
  but some requests from the Mac got no answer at all for 20 seconds around 17:00. That this is what happened on the
  reporter's iPhone is likely, not proven.
- The price service missed a refresh at 16:47 and said so. The app took that as "old prices" and took the petrol price off
  the home page, though the prices were 20 minutes old.

Done
- It asks again after 6 and 15 seconds, each on a connection of its own, and takes the first good answer.
- Saved prices (up to 3 days old) show at once, with "Updating prices..." while newer ones load.
- "These prices may be out of date" only when there's been no refresh for 6 hours.

Checked
- All 527 tests. Against a server that leaves the first two requests unanswered: build 25 fails after 66 seconds, this has all
  706 stations after 16. In the simulator: home, a first-ever open, and opening again.
- Not checked: a real iPhone, or a real bad signal.

## 1 January 2027: build 25, street view with the map under it

State: build 25 (0.1.0) is uploaded to TestFlight, from `feat/ios-today` at `4c36d76`. Build 24 plus this. Apple has
finished processing it.

Done
- Street view is Apple's photo on the top half and the live parking map on the bottom half, like Apple Maps. Move the map or
  tap it, and the photo follows. Two arrows go about 10 m along the street. Dragging the photo turns it.
- The answer sits on the marker: "Pay until 6pm", "Loading only". Tap it for that street's card. The X goes back to where you
  were. It opens from a new binoculars button on the map, and from the photo on any card.
- Where a council's bays are all in the app and there's none at the marker, it says "No parking bay here", not the street's
  own answer. That answer is for somewhere else on the street; the marker may be at a bus stop. Only Camden and Hackney.
- Everywhere else the app knows only the zone's hours, so the answer is outlined, not filled, and adds "check signs and
  lines". In Newham it had said a solid green "Free" beside double yellow lines.
- With no streets it says "No parking details here", or "Parking didn’t load here" if that's why.
- A picked street with no parking on either side is red. It had gone white.
- A picked street is drawn in its own colours inside the outline. It had gone white.

Watch out
- The photo can be turned only when Apple's view is shown full screen, so it has a window of its own, half as tall
  (`StreetLookPhoto`). Apple doesn't document that: check it on a real iPhone and after each iOS update.
- Apple's own stepping is off. It doesn't say where a step went, so the map couldn't follow.
- `StreetLook.turn` goes up with every move, so a late photo or answer for a spot the map has left is dropped.

Checked
- 523 tests pass. In the simulator: light, dark, no photo, still loading, from the map, a street, a place and a petrol station.
- Every level of data, light and dark, with `tools/data_levels.sh`: Camden, Hackney, Westminster, Hammersmith, Newham,
  Richmond, Lambeth, Barking, Greenwich, Sutton, Hounslow, Barnet and Watford. Moving along: Newham, Barnet, Watford.

Not checked
- A real iPhone, VoiceOver, a smaller iPhone, and a photo or streets that fail to load (only in tests).
- The other 21 boroughs by eye. Their data is of the same kinds.

## 1 January 2027: build 24, the home screen as on the board, home and permit, reset

State: build 24 (0.1.0) is uploaded to TestFlight, from `feat/ios-today` at `7ae9526`. Build 23 plus this. Apple was still
processing it when this was written.

Done
- The map: thick streets you can park on with a £, £0 or ? sign, thin red ones you can't, stations and parks. No zone fills
  under streets, no dashes. The Key button is gone; the welcome card shows the same signs.
- Two map buttons: what the map shows (Parking, Fuel, Satellite, and the two charge zones) and my location.
- "Where do you park at home?" on the home page sets up home and the permit there. After that it says "Parked at home" and
  when the permit ends, in red in its last 30 days. "I don't park at home" stops it asking.
- Your permit's zone is green on the map, in the day's bar and on a street's card.
- The home page's sheet is as tall as what's on it. Reset CanPark, at the end of the settings, clears everything.

Watch out
- Bays all over London share `bay:NN` rules, so a bay your permit covers gets a rule of its own (`bay:NN*`, `PermitCover`).
  Lines never do: a permit doesn't cover a yellow line.
- "B (1)" and "B (2)" are one permit; "B (Inner area)" is another. Camden's map says CAB, its signs CA-B. A test checks that
  every zone covers some bays where bays are known.
- "Parked at home" shows when the phone is within 150 m of home and no car is saved anywhere else.

Checked
- 507 tests pass. In the simulator: light, dark, satellite, the setup, a permit in West Kensington and Hampstead, a timed car, reset.

Not checked
- A real iPhone, VoiceOver, and the largest text on the new setup page. Typing a home address instead of "I'm there now".

Next
- "Park near me" doesn't know about the permit yet: it still leaves out your own permit bays.

## 1 January 2027: build 23, a new home page with the day on a bar

State: build 23 (0.1.0) is uploaded to TestFlight, from `feat/ios-today` at `50cda2f`. Build 22 plus this, without
`feat/ios-fuel-day`. Apple was still processing it when this was written.

Done
- The home page says what parking is like around the middle of the map, and until when: "Pay to park, mostly free from 8pm".
  Tap it for the week and a bar of the day. Dragging along the bar recolours the map. It replaces the "Change" time picker.
- "Park near me" is inside that tile, and uses the time picked. Away from the phone it's "Park near here".
- Three small tiles: the cheapest petrol within 2 miles, My car's next date or bill, and the Congestion Charge.
- "Near me" shows beside the search box only while the app has no location.
- Place names are ours (`data/places.json`, from OpenStreetMap): Apple calls Soho "City of Westminster".
- Code: `FreePark/Today`. `AreaDay` is the rules, `TodayModel` the place and time, and the rest is what's drawn.

Watch out
- The rules for the words and the bar are also in `tools/design-check/design-v2.mjs`, where they're scored at 32 places. Change
  both, then run `export-app.mjs` again for `AreaDayTests`.
- The hand-ticked "Bank holiday" is gone: each day on the bar is a real date and knows. The match day switch shows only where
  enough streets have event hours. It misses Wembley, as the council doesn't say which streets.
- Closing the Park list goes back to now, as before.

Checked
- 489 tests pass. `AreaDayTests` compares every quarter of an hour of a week at the 32 places with the scored design: no differences.
- In the simulator: eight places on a Thursday afternoon, today (a bank holiday), dark, the largest text, a parked car, a saved
  car, no location, outside London, and every tile.

Not checked
- A real iPhone: above all how smooth dragging is, and VoiceOver on the bar.
- People who haven't seen it before.

## 30 December 2026: build 22, My car puts the dates first

State: build 22 (0.1.0) is in TestFlight for the Internal group, from `feat/ios-car-dates` at `dbf383b`. Build 21 plus this.

Done
- The four yearly dates are at the top of My car, soonest first, with the days left. The next one is shown large.
- "I’ve renewed it" moves a date on a year, with Undo. It shows from 30 days before, and only for dates the driver typed in:
  the lookup sees for itself when an MOT or tax is renewed.
- Reminders about dates have buttons: "I’ve renewed it" (needs the phone unlocked) and "Remind me tomorrow" (9am).
- "I drove through a charge" is now the grey "I owe a charge", so yellow means a date is due.

Watch out
- iOS allows one `UNUserNotificationCenter` delegate. It's `CarReminderPresses` here, and `AlertTaps` in the unfinished
  `feat/ios-fuel-day`. When that is merged, one of them has to handle both.
- A saved car only gets the new buttons on its reminders once they're planned again: at its next daily lookup, or any change.

Checked
- 480 tests pass. In the simulator: light, dark, large text, both reminder buttons with the app closed, and Undo.

Not checked
- A real iPhone.

Uploading
- Build 21's upload took nearly 11 minutes because the internet line was losing 20 to 27% of packets past the router.
- `bundle exec fastlane upload` sends the .ipa already in `build/` again, without rebuilding.

## 30 December 2026: build 21, Waze shows the route first

State: build 21 (0.1.0) is in TestFlight for the Internal group, from `feat/ios-street-photo` at `0a771cd`. Build 20 plus one fix.

Done
- The Waze link no longer has `navigate=yes`, which set off at once. The website's never had it.

Checked
- 468 tests pass.

Not checked
- What Waze shows now, on a real iPhone. Its guide doesn't say, and the simulator can't have Waze.

## 30 December 2026: build 20, short answers and clear directions

State: build 20 (0.1.0) is in TestFlight for the Internal group, from `feat/ios-street-photo` at `b0b76d8`. Has build 18's sharp map too. Skip build 19:
it's the same without that fix.

Done
- Street and place pages: the photo, a short answer with the price and the longest stay, the day as a bar with a pointer at
  now, and the button. No scrolling at the normal text size, on small iPhones too.
- Directions has an arrow beside it for Google Maps, Waze and Apple Maps, the ones that are installed.
- Choosing and driving a route shows only the route. The parking is back on arrival, or on closing the routes, which goes
  back to the page they were asked from. The quickest route is first.
- Permit-only streets offer "Park near here" instead of directions.
- ULEZ and Congestion Charge notes on these pages show once the sheet is pulled all the way up.
- "I parked here" is gone for now, from the app, Siri, the welcome cards and the widgets. A car that's already saved stays.

Checked
- 468 tests pass. Every screen looked at in the simulator, light and dark, large text, and an iPhone 12 mini and SE.
- Tapped through: directions, close, start, end, arrive, done, and the arrow into Apple Maps.

Not checked
- A real iPhone. The arrow with Google Maps and Waze, as the simulator can't have them.

Next
- A way to save where the car is, as its own flow.

## 30 December 2026: build 18, no more blurry map

State: build 18 (0.1.0) is in TestFlight for the Internal group, from `fix/ios-zone-outlines` at `ee8c2ed`. Has build 17's
street photo too.

Done
- Zooming in fast from far out no longer leaves the map blurry or bare. MapKit was stroking every zone of one colour as a
  single path, which took many seconds on a far-out tile, and streets waited behind it. `ZoneRenderer` draws zones one by one,
  with a line width that suits the tile's own zoom.

Checked
- 444 tests pass. A far-out tile takes about 0.02 s in the simulator. Zones look as before at three zooms.
- The same fast zoom on an iPhone 17 Pro simulator, twice on this code: streets back in under a second.

- On a real iPhone, build 18: the map is sharp after the fast zoom.

Not checked
- Once, in an earlier run, the map stayed bare for 1.4 s and then flashed blue for 0.4 s. It looks like the street lines, drawn
  on a far-out tile. It didn't come back in six more tries. Subclassing `MKMultiPolylineRenderer` to skip those tiles isn't the
  way: overriding `draw` makes streets almost twice as thick.

## 30 December 2026: build 17, street view on top

State: build 17 (0.1.0) is in TestFlight for the Internal group, from `feat/ios-street-photo` at `79e3ace`.

Done
- Apple's street photo sits on top of the answer on the street, place and fuel station pages, so it shows without scrolling.
- A tap opens it full screen, where you can look around, with the answer and the page's buttons under it.
- No photo there: only the answer, as before. Didn't load: "Try again".
- The two buttons are side by side, and one above the other at large text sizes.
- The photo is 100 points high on the parking pages. Shorter, and Apple leaves its Maps mark off it.

Checked
- 440 tests pass. All three pages, dark mode, large text, no photo and a failed load, looked at on an iPhone 17 simulator.

Not checked
- A real iPhone, iOS 17 (it opens without the growing animation), and small phones, where the buttons may need a scroll.

## 30 December 2026: build 16

State: build 16 (0.1.0) is in TestFlight for the Internal group, from `feat/ios-smoother` at `f8be0f8`.

Done
- Every ordinary ULEZ street is on the map. Where no council zone covers one, it's thin and grey and says "Check the
  signs", never "Free". Streets known to have no parking on either side are left out.
- 107 more zones (1,272 now), mostly Hillingdon and Bromley. Anything unclear shows as unknown.
- The street data comes with the app, so the map doesn't wait for a download.
- Welcome cards: location, whether you're at home with the car, saving a spot, finding a space.
- "Remind me to move" is off until the driver turns it on. Cars saved by older builds go quiet too.
- Fixes from a full review: hours, bank holidays, alerts, search and directions.

Checked
- 435 tests pass at `f8be0f8`. The uploaded app has all 2,448 street files in it.
- Timings in the simulator, `9cee2af` to `f8be0f8`: rules start 38.9 to 25.7 ms; zones load 56.8 to 36.1 ms; Soho's
  streets 12.3 ms from a saved download to 10.8 ms from the app (242 ms when they had to be downloaded).

Not checked
- Nobody has looked at any screen in this build.
- How smoothly the map moves with the grey streets on it. The timings don't cover drawing, and an iPhone is slower.
- The new zones' hours come from council documents. None has been compared with the signs on the street.

Next
- `ios/README.md` says how to rebuild the street files. Do it whenever zones or streets change.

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
