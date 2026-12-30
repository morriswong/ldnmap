// Tests for app.js, run in a stand-in browser (tests/helpers/browser-stub.mjs). Run with: npm test
// They cover what the page does to its own state and to the map: which layers are on it, which
// card is showing, and what happens when answers arrive late or out of order.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { loadApp as bootApp, reply, deferred, settle, isochrones } from './helpers/browser-stub.mjs';

// The parking and charge-zone layers are on from the start (see 'layers:' below). Most tests are
// about something else, so they start as someone who switched both off in the Layers sheet would.
const LAYERS_OFF = { 'freepark:layers': JSON.stringify({ parking: false, ccz: false }) };
const loadApp = (o = {}) => bootApp({ ...o, storage: { ...LAYERS_OFF, ...(o.storage || {}) } });

const BIG_BEN = { lng: -0.1246, lat: 51.5007, name: 'Big Ben', address: '', postcode: null };
const NO_STATIONS = [/api\.tfl\.gov\.uk/, () => reply({ stopPoints: [] })];
const STATIONS = [/api\.tfl\.gov\.uk/, () => reply({ stopPoints: [
  { commonName: 'Westminster Underground Station', lat: 51.501, lon: -0.125 }] })];
const ISO = [/isochrone\/v1/, () => reply(isochrones())];
const SQUARE = { type: 'Polygon', coordinates: [[[-0.2, 51.48], [-0.19, 51.48], [-0.19, 51.49], [-0.2, 51.49], [-0.2, 51.48]]] };
const AT_POSTCODE = (lat, lng) => [/api\.postcodes\.io\/postcodes\/[A-Z0-9]+$/, () => reply({ status: 200, result: { latitude: lat, longitude: lng } })];
const POSTCODE = AT_POSTCODE(51.485, -0.195);

// Values made inside the page's own script realm, as plain ones that deepEqual can compare.
const plain = (v) => JSON.parse(JSON.stringify(v));
const isoOnMap = (app) => app.map.layerIds().filter((id) => id.indexOf('iso-') === 0).length;
const tags = (app) => plain(app.isoLayers.map((l) => l.data.properties.tag));

async function travel(app) {
  app.goToPlace({ ...BIG_BEN });
  await settle();
  assert.equal(app.isoLayers.length, 4);
}

test('a place without a postcode opens its travel view', async () => {
  const app = loadApp({ routes: [ISO, STATIONS] });
  await travel(app);
  assert.equal(app.appState, 'travel');
  assert.equal(isoOnMap(app), 8);                      // a fill and a line per contour
  assert.ok(app.map.getLayer('stations-circle'));
  assert.match(app.location.hash, /^#p=51\.50070,-0\.12460&m=walking&q=Big%20Ben$/);
});

test('switching mode twice ends on the last mode, whichever answer comes first', async () => {
  for (const firstToAnswer of ['cycling', 'driving']) {
    const answers = { cycling: deferred(), driving: deferred() };
    const app = loadApp({ routes: [
      [/isochrone\/v1\/mapbox\/cycling/, () => answers.cycling.promise],
      [/isochrone\/v1\/mapbox\/driving-traffic/, () => answers.driving.promise],
      [/isochrone\/v1\/mapbox\/walking/, () => reply(isochrones('walking'))], NO_STATIONS] });
    await travel(app);
    app.pickMode('cycling');
    app.pickMode('driving');
    const order = firstToAnswer === 'cycling' ? ['cycling', 'driving'] : ['driving', 'cycling'];
    for (const m of order) { answers[m].resolve(reply(isochrones(m))); await settle(); }
    assert.equal(app.mode, 'driving');
    assert.deepEqual(tags(app), ['driving', 'driving', 'driving', 'driving'], firstToAnswer + ' answered first');
    assert.equal(isoOnMap(app), 8);
  }
});

test('closing the travel card while it loads leaves nothing behind', async () => {
  const iso = deferred(), tfl = deferred();
  const app = loadApp({ routes: [[/isochrone\/v1/, () => iso.promise], [/api\.tfl\.gov\.uk/, () => tfl.promise]] });
  app.goToPlace({ ...BIG_BEN });
  await settle();
  app.closeTravelCard();
  iso.resolve(reply(isochrones()));
  tfl.resolve(reply({ stopPoints: [{ commonName: 'Westminster', lat: 51.501, lon: -0.125 }] }));
  await settle();
  assert.equal(app.appState, 'idle');
  assert.equal(app.isoLayers.length, 0);
  assert.deepEqual(app.map.layerIds(), []);
  assert.equal(app.location.hash, '');
});

test('station answers for a view since closed are dropped', async () => {
  const tfl = deferred();
  const app = loadApp({ routes: [ISO, [/api\.tfl\.gov\.uk/, () => tfl.promise]] });
  await travel(app);
  app.closeTravelCard();
  tfl.resolve(reply({ stopPoints: [{ commonName: 'Westminster', lat: 51.501, lon: -0.125 }] }));
  await settle();
  assert.equal(app.stationsData, null);
  assert.equal(app.map.getLayer('stations-circle'), undefined);
});

test('a TfL error says so instead of "No nearby stations"', async () => {
  const app = loadApp({ routes: [ISO, [/api\.tfl\.gov\.uk/, () => reply({ message: 'Rate limit' }, 429)]] });
  await travel(app);
  assert.match(app.el('travel-stations').innerHTML, /Couldn’t load stations/);
  assert.equal([...app.storage.keys()].filter((k) => k.indexOf('st:') === 0).length, 0, 'an error is not cached');
});

test('a busy isochrone service is retried, then reported with a retry hint', async () => {
  let calls = 0;
  const app = loadApp({ routes: [[/isochrone\/v1/, () => { calls++; return reply({}, 503); }], NO_STATIONS] });
  app.isoDelay = () => Promise.resolve();              // skip the backoff
  app.goToPlace({ ...BIG_BEN });
  await settle();
  assert.equal(calls, 3);
  assert.equal(app.el('st').textContent, 'Map service is busy · Tap to retry');
  assert.ok(app.el('st').classList.contains('error'));
});

test('search opened from the travel view goes back to it', async () => {
  const app = loadApp({ routes: [ISO, STATIONS] });
  await travel(app);
  app.openSearchOverlay();
  assert.equal(app.appState, 'search');
  app.closeSearchOverlay();
  assert.equal(app.appState, 'travel');
  assert.equal(isoOnMap(app), 8);

  // After the view is closed there is nothing to go back to.
  app.closeTravelCard();
  app.openSearchOverlay();
  app.closeSearchOverlay();
  assert.equal(app.appState, 'idle');
});

test('picking a postcode from the travel view takes the old view off the map', async () => {
  const app = loadApp({ routes: [ISO, STATIONS, POSTCODE] });
  await travel(app);
  app.openSearchOverlay();
  app.overlayInput.value = 'sw6 1aa';
  app.selectSuggestionFromList(0, [{ type: 'postcode', postcode: 'SW6 1AA', name: 'SW6 1AA' }]);
  await settle();
  assert.equal(app.appState, 'modepicker');
  assert.equal(app.lastSearchQuery, 'sw6 1aa');
  assert.deepEqual(plain(app.marker.lngLat), [-0.195, 51.485], 'the pin has moved to the postcode');
  assert.deepEqual(app.map.layerIds(), []);
  app.closePostcodeChip();
  assert.equal(app.appState, 'idle');
  assert.deepEqual(app.map.layerIds(), []);
});

test('the back button on the travel card clears the view and its link', async () => {
  const app = loadApp({ routes: [ISO, STATIONS] });
  await travel(app);
  app.changeMode();
  assert.equal(app.appState, 'search');
  assert.equal(app.location.hash, '');
  assert.equal(app.storage.has('ldnmap:lastView'), false);
  assert.deepEqual(app.map.layerIds(), []);
  app.closeSearchOverlay();
  assert.equal(app.appState, 'idle');
});

test('a bare postcode gets its pin and working buttons from its centre, with no outline', async () => {
  const app = loadApp({ routes: [POSTCODE] });
  app.goToPostcode('SW6 1AA');
  assert.equal(app.el('postcode-cta-btn').disabled, true);
  assert.equal(app.el('postcode-park-btn').disabled, true, 'no point to look up parking for yet');
  await settle();
  assert.equal(app.el('postcode-cta-btn').disabled, false);
  assert.equal(app.el('postcode-park-btn').disabled, false);
  assert.equal(app.el('pc-st').classList.contains('is-loading'), false);
  assert.equal(app.el('pc-st').textContent, '');
  assert.deepEqual([app.pendingPlace.lat, app.pendingPlace.lng], [51.485, -0.195]);
  assert.deepEqual(plain(app.marker.lngLat), [-0.195, 51.485]);
  assert.deepEqual(app.map.layerIds(), []);
  assert.equal(app.fetched.filter((u) => /os\.uk/.test(u)).length, 0, 'nothing is asked of Ordnance Survey');
});

test('a searched place with a postcode needs no lookup and keeps its own point', async () => {
  const app = loadApp();
  app.goToPlace({ name: 'The Office', postcode: 'SW6 1AA', lat: 51.4851, lng: -0.1953 });
  await settle();
  assert.equal(app.el('postcode-cta-btn').disabled, false);
  assert.equal(app.el('postcode-park-btn').disabled, false);
  assert.equal(app.el('pc-st').textContent, '');
  assert.deepEqual([app.pendingPlace.lat, app.pendingPlace.lng], [51.4851, -0.1953]);
  assert.equal(app.fetched.filter((u) => /postcodes\.io|os\.uk/.test(u)).length, 0);
});

test('a postcode that answers after its card closed puts no pin down', async () => {
  const answer = deferred();
  const app = loadApp({ routes: [[/api\.postcodes\.io/, () => answer.promise]] });
  app.goToPostcode('SW6 1AA');
  app.closePostcodeChip();
  answer.resolve(reply({ status: 200, result: { latitude: 51.485, longitude: -0.195 } }));
  await settle();
  assert.equal(app.marker, null);
  assert.equal(app.pendingPlace, null);
});

test('expired station lists and old postcode outlines are cleared at startup', () => {
  const old = JSON.stringify({ ts: Date.now() - 31 * 24 * 60 * 60 * 1000, stations: [] });
  const fresh = JSON.stringify({ ts: Date.now(), stations: [] });
  const app = loadApp({ storage: {
    'pc:SW6 1AA': '{not json', 'pc:E8 4QN': fresh, 'st:51.501,-0.125': old, 'st:51.500,-0.120': fresh,
    'recent_searches': '[]', 'ldnmap:fuelLast': '{"location":"E8","fuel":"E10"}' } });
  assert.deepEqual([...app.storage.keys()].sort(), ['freepark:layers', 'ldnmap:fuelLast', 'recent_searches', 'st:51.500,-0.120']);
});

test('two quick theme toggles put each layer back once and keep them tracked', async () => {
  const app = loadApp({ routes: [ISO, STATIONS] });
  await travel(app);
  app.selectBucket(10);
  app.toggleTheme();
  app.toggleTheme();                                   // the first style never finishes loading
  assert.deepEqual(app.map.layerIds(), []);
  app.map.finishStyle();
  assert.equal(app.isoLayers.length, 4);
  assert.equal(isoOnMap(app), 8);
  assert.ok(app.map.getLayer('stations-circle'));
  assert.equal(app.selectedMin, 10);
  app.closeTravelCard();
  assert.deepEqual(app.map.layerIds(), [], 'nothing is left that the app has lost track of');
});

test('putting the layers back twice on one style is harmless', async () => {
  const app = loadApp({ routes: [ISO, STATIONS, POSTCODE] });
  await travel(app);
  const before = app.map.layerIds().slice().sort();
  app.rehydrateLayers();
  app.rehydrateLayers();
  assert.deepEqual(app.map.layerIds().slice().sort(), before);
  assert.equal(app.isoLayers.length, 4);
});

test('map style: Light and Dark in the Layers sheet, the one showing pressed', () => {
  const app = loadApp();
  const pressed = () => [app.el('layers-light'), app.el('layers-dark')].map((b) => b.getAttribute('aria-pressed'));
  assert.deepEqual(pressed(), ['true', 'false']);
  app.el('layers-light').dispatch('click');            // already light: nothing to do
  assert.equal(app.map.styles.length, 0);
  app.el('layers-dark').dispatch('click');
  assert.equal(app.isDark, true);
  assert.match(app.map.styles[0], /dark-v11$/);
  assert.deepEqual(pressed(), ['false', 'true']);
  app.el('layers-light').dispatch('click');
  assert.equal(app.isDark, false);
  assert.deepEqual(pressed(), ['true', 'false']);
});

test('whenStyleReady runs its work once and leaves no listener behind', () => {
  const app = loadApp();
  const base = { load: app.map.listenerCount('style.load'), idle: app.map.listenerCount('idle') };
  app.map.styleLoaded = false;
  let ran = 0;
  app.whenStyleReady(() => { ran++; });
  assert.equal(ran, 0);
  app.map.fire('idle');                                // idle comes first: the style.load listener must go too
  assert.equal(ran, 1);
  assert.deepEqual({ load: app.map.listenerCount('style.load'), idle: app.map.listenerCount('idle') }, base);
  app.map.fire('style.load');
  app.map.fire('idle');
  assert.equal(ran, 1);
});

const FUEL = (fuel, label) => ({
  location: { query: label, label, latitude: 51.48, longitude: -0.2 }, fuel, radius_miles: 5,
  data_fetched_at: new Date().toISOString(), warning: null,
  stations: [
    { node_id: 'a', name: 'Cheap ' + fuel, brand: 'X', address: '1 Road', postcode: 'SW6 1AA', latitude: 51.49, longitude: -0.19,
      distance_miles: 0.4, fuel, price_ppl: 130.9, price_updated: new Date().toISOString() },
    { node_id: 'b', name: 'Dear ' + fuel, brand: 'Y', address: '2 Road', postcode: 'SW6 2AA', latitude: 51.47, longitude: -0.21,
      distance_miles: 0.9, fuel, price_ppl: 139.9, price_updated: null }]
});
const fuelSummary = (app) => (app.el('fuel-results').querySelectorAll('.fuel-summary-text')[0] || {}).textContent;
const pickFuel = (app, code) => app.el('fuel-types').dispatch('click', { target: { closest: () => ({ dataset: { fuel: code } }) } });

test('fuel: the list, the pins and the cheapest station', async () => {
  const app = loadApp({ routes: [[/\/api\/fuel\?/, () => reply(FUEL('E10', 'SW6'))], [/\/api\/fuel$/, () => reply({ enabled: true })]] });
  await settle();
  assert.equal(app.fuelEnabled, true);
  assert.equal(app.el('postcode-fuel-btn').hidden, false);
  app.openFuel();
  app.fuelInput.value = 'SW6';
  await app.lookupFuel();
  assert.equal(fuelSummary(app), 'E10 petrol within 5 mi of SW6');
  assert.deepEqual(app.map.layerIds(), ['fuel-origin', 'fuel-circle', 'fuel-label']);
  const props = app.fuelData.features.map((f) => f.properties);
  assert.deepEqual(plain(props.map((p) => [p.kind, p.label, p.cheapest || 0])), [['station', '130.9p', 1], ['station', '139.9p', 0], ['origin', '', 0]]);
  assert.equal(app.el('fuel-send').disabled, false);
  assert.equal(JSON.parse(app.storage.get('ldnmap:fuelLast')).fuel, 'E10');
});

test('fuel: the cheapest price is the headline, with the typical price to judge by', async () => {
  const app = loadApp({ routes: [[/\/api\/fuel\?/, () => reply({ ...FUEL('E10', 'SW6'), typical_ppl: 135.9 })]] });
  app.openFuel();
  app.fuelInput.value = 'SW6';
  await app.lookupFuel();
  const text = (cls) => app.el('fuel-results').querySelectorAll(cls).map((e) => e.textContent);
  assert.deepEqual(text('.fuel-best-price'), ['130.9p']);
  assert.deepEqual(text('.fuel-best-where'), ['Cheap E10 · 0.4 mi']);
  assert.deepEqual(text('.fuel-best-typical'), ['Typical here: 135.9p']);
});

test('fuel: all of London, by brand and then every station', async () => {
  const at = (id, brand, price_ppl) => ({ node_id: id, name: id, brand, postcode: 'E1', latitude: 51.5, longitude: -0.1, distance_miles: 3, price_ppl });
  const d = { area: 'london', fuel: 'E10', radius_miles: 19, typical_ppl: 144.9, location: {},
    stations: [at('j1', 'JET', 139.9), at('c1', 'COSTCO WHOLESALE SUNBURY', 141.9), at('j2', 'Jet', 143.9), at('x', 'BEST ONE', 150)] };
  const app = loadApp({ routes: [[/\/api\/fuel\?area=london&fuel=E10$/, () => reply(d)]] });
  app.openLondonFuel();
  await settle();
  const text = (cls) => app.el('fuel-results').querySelectorAll(cls).map((e) => e.textContent);
  assert.equal(fuelSummary(app), 'E10 petrol across London');
  assert.deepEqual(text('.fuel-row-name'), ['Jet', 'Costco', 'Best One']);
  assert.deepEqual(text('.fuel-row-meta'), ['2 stations · typical 141.9p', 'members only · 1 station', '1 station']);
  assert.deepEqual(text('.fuel-best-typical'), ['Typical in London: 144.9p']);
  app.el('fuel-results').querySelectorAll('.fuel-view')[1].dispatch('click');
  assert.deepEqual(text('.fuel-row-name'), ['j1', 'c1', 'j2', 'x']);
});

test('fuel: each borough’s cheapest', async () => {
  const at = (id, borough, price_ppl) => ({ node_id: id, name: id, brand: 'JET', borough, postcode: 'E1', latitude: 51.5, longitude: -0.1, distance_miles: 3, price_ppl });
  const d = { area: 'london', fuel: 'E10', radius_miles: 20, typical_ppl: 144.9, location: {},
    stations: [at('a', 'Hackney', 139.9), at('b', 'Hackney', 141.9), at('c', 'Brent', 142.9), at('d', undefined, 150)] };
  const app = loadApp({ routes: [[/\/api\/fuel\?/, () => reply(d)]] });
  app.openLondonFuel();
  await settle();
  const text = (cls) => app.el('fuel-results').querySelectorAll(cls).map((e) => e.textContent);
  assert.deepEqual(text('.fuel-view'), ['By borough', 'By brand', 'All 4 stations']);
  assert.deepEqual(text('.fuel-row-name'), ['Hackney', 'Brent']);
  assert.deepEqual(text('.fuel-row-meta'), ['a · E1', 'c · E1']);
});

test('fuel: a place is answered for its borough', async () => {
  let d = { ...FUEL('E10', 'SW6'), borough: 'Hackney' };
  const app = loadApp({ routes: [[/\/api\/fuel\?/, () => reply(d)]] });
  app.fuelNear(51.5, -0.06, 'The map’s centre');
  await settle();
  assert.equal(fuelSummary(app), 'E10 petrol in Hackney');
  d = { ...FUEL('E10', 'SW6'), none_in: 'City of London' };
  await app.lookupFuel();
  assert.equal(fuelSummary(app), 'No E10 petrol in City of London. E10 petrol within 5 mi of The map’s centre');
});

test('more tools: travel times and fuel are in the Layers sheet, for the picked place or the map centre', async () => {
  const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
  assert.match(html, /<div class="postcode-cta-btns" hidden>/, 'not on the place card');
  const app = loadApp({ routes: [ISO, STATIONS, [/\/api\/fuel\?/, () => reply(FUEL('E10', 'SW6'))], [/\/api\/fuel$/, () => reply({ enabled: true })]] });
  await settle();
  assert.equal(app.el('layers-fuel').hidden, false, 'fuel shows once the service says it is on');
  app.renderHelperContent();
  assert.doesNotMatch(app.el('overlay-sugg').innerHTML + app.el('overlay-sugg').textContent, /Fuel prices near me/, 'not on the search screen');
  // Nothing picked: the middle of the map.
  app.openLayers();
  assert.equal(app.el('layers-tools-sub').textContent, 'For the middle of the map');
  app.el('layers-fuel').dispatch('click');
  assert.equal(app.el('layers-panel').classList.contains('open'), false);
  assert.ok(app.fuelPanel.classList.contains('open'));
  const c = app.map.getCenter();
  assert.deepEqual(plain(app.fuelPoint), { lat: c.lat, lng: c.lng });
  assert.equal(app.fuelInput.value, 'The map’s centre');
  app.closeFuel();
  app.openLayers();
  app.el('layers-travel').dispatch('click');
  await settle();
  assert.equal(app.appState, 'travel');
  assert.deepEqual(plain(app.lastRunArgs), { lng: c.lng, lat: c.lat, label: 'The map’s centre' });
  // In the travel view the tools are for that place, and Travel times just closes the sheet.
  app.openLayers();
  assert.equal(app.el('layers-tools-sub').textContent, 'For the middle of the map');
  app.el('layers-travel').dispatch('click');
  assert.equal(app.appState, 'travel');
  assert.equal(app.el('layers-panel').classList.contains('open'), false);
});

test('fuel: changing fuel during a lookup ends on the fuel selected', async () => {
  const petrol = deferred();
  const app = loadApp({ routes: [
    [/\/api\/fuel\?.*fuel=E10/, () => petrol.promise],
    [/\/api\/fuel\?.*fuel=B7_STANDARD/, () => reply(FUEL('B7_STANDARD', 'SW6'))]] });
  app.openFuel();
  app.fuelInput.value = 'SW6';
  const first = app.lookupFuel();
  pickFuel(app, 'B7_STANDARD');
  await settle();
  assert.equal(fuelSummary(app), 'Diesel within 5 mi of SW6');
  petrol.resolve(reply(FUEL('E10', 'SW6')));           // the answer to the question no longer being asked
  await first;
  assert.equal(app.fuelType, 'B7_STANDARD');
  assert.equal(fuelSummary(app), 'Diesel within 5 mi of SW6');
  assert.equal(app.fuelStations.a.fuel, 'B7_STANDARD');
  assert.equal(app.el('fuel-send').disabled, false);
});

test('fuel: a point search is named and pinned as the user saw it', async () => {
  const app = loadApp({ routes: [[/\/api\/fuel\?/, () => reply(FUEL('E10', 'SW1A 0AA'))]] });
  app.fuelNear(51.5007, -0.1246, 'Big Ben');
  await settle();
  assert.match(app.fetched.filter((u) => /fuel\?/.test(u))[0], /\?lat=51\.50070&lon=-0\.12460&fuel=E10$/);
  assert.equal(fuelSummary(app), 'E10 petrol within 5 mi of Big Ben');
  const origin = app.fuelData.features.filter((f) => f.properties.kind === 'origin')[0];
  assert.deepEqual(plain(origin.geometry.coordinates), [-0.1246, 51.5007]);
});

test('fuel: a server error is shown, and a later search still works', async () => {
  let fail = true;
  const app = loadApp({ routes: [[/\/api\/fuel\?/, () => (fail ? reply({ error: 'Postcode ZZ1 was not found.' }, 400) : reply(FUEL('E10', 'SW6')))]] });
  app.openFuel();
  app.fuelInput.value = 'ZZ1';
  await app.lookupFuel();
  assert.equal(app.el('fuel-results').textContent, 'Postcode ZZ1 was not found.');
  fail = false;
  await app.lookupFuel();
  assert.equal(fuelSummary(app), 'E10 petrol within 5 mi of SW6');
});

test('copying falls back where the clipboard API is missing or refuses', async () => {
  for (const navigator of [{}, { clipboard: { writeText: () => Promise.reject(new Error('denied')) } }]) {
    const app = loadApp({ navigator });
    app.pendingPlace = { name: 'SW6 1AA', postcode: 'SW6 1AA' };
    app.copyPostcode();
    await settle();
    assert.deepEqual(app.document.copied, ['SW6 1AA']);
    assert.ok(app.el('pc-copy-btn').classList.contains('pc-copy-btn--copied'));
  }
  const written = [];
  const app = loadApp({ routes: [ISO, NO_STATIONS], navigator: { clipboard: { writeText: (t) => { written.push(t); return Promise.resolve(); } } } });
  await travel(app);
  app.shareLink();
  await settle();
  assert.deepEqual(written, ['https://ldnmap.test/#p=51.50070,-0.12460&m=walking&q=Big%20Ben']);
  assert.ok(app.el('share-btn').classList.contains('share-btn--copied'));
});

test('suggestions that arrive after the box is cleared are dropped', async () => {
  const slow = deferred();
  const app = loadApp({ routes: [[/searchbox\/v1\/suggest/, () => slow.promise]] });
  app.openSearchOverlay();
  app.overlayInput.value = 'Hackney';
  app.fetchSuggest('Hackney');
  app.overlayInput.value = '';
  app.overlayInput.dispatch('input');
  slow.resolve(reply({ suggestions: [{ mapbox_id: 'x', name: 'Hackney' }] }));
  await settle();
  assert.deepEqual(plain(app.currentSuggestions), []);
  assert.match(app.el('overlay-sugg').innerHTML, /search-helper/);
});

test('the search screen has the Buy me a coffee link under the examples, and the map has the name', () => {
  const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
  // In the starting view, under the example places: above the keyboard on a phone, until you type.
  const app = loadApp({ routes: [] });
  assert.match(app.SEARCH_HELPER_HTML, /search-helper-chips[^]*<a class="search-tip" href="\/beta">Get the iPhone app<\/a>[^]*<a class="search-tip" href="https:\/\/buymeacoffee\.com\/morriswch" target="_blank" rel="noopener noreferrer">/);
  assert.match(html, /<title>FreePark LDN/);
  assert.match(html, /<button id="brand" class="brand is-open"[^>]*aria-label="FreePark LDN: how it works"/);
  assert.doesNotMatch(html, /id="coffee-btn"/, 'the map shows the name, not the coffee button');
});

test('icons and link previews: real files, named FreePark LDN, and deployed', () => {
  const read = (f) => readFileSync(new URL('../' + f, import.meta.url), 'utf8');
  const html = read('index.html'), deploy = read('.github/workflows/deploy.yml');
  const files = ['favicon.svg', 'favicon.ico', 'apple-touch-icon.png', 'icon-192.png', 'icon-512.png', 'manifest.webmanifest', 'og.png'];
  for (const f of files) {
    assert.ok(readFileSync(new URL('../' + f, import.meta.url)).length > 0, f + ' exists');
    assert.match(deploy, new RegExp('cp [^\\n]*\\b' + f.replace('.', '\\.') + '\\b[^\\n]* site/'), f + ' is copied to the site');
  }
  assert.match(html, /<link rel="apple-touch-icon" href="\/apple-touch-icon\.png">/);
  assert.match(html, /<meta property="og:image" content="https:\/\/freeparkldn\.pages\.dev\/og\.png">/);
  assert.equal(JSON.parse(read('manifest.webmanifest')).name, 'FreePark LDN');
  assert.doesNotMatch(html.slice(0, html.indexOf('</head>')), /ldnmap/i, 'no old name in the head');
});

test('speed: versioned files the browser can keep, data started early, the font in parallel', () => {
  const read = (f) => readFileSync(new URL('../' + f, import.meta.url), 'utf8');
  const html = read('index.html'), deploy = read('.github/workflows/deploy.yml'), headers = read('_headers');
  for (const f of ['style.css', 'parking-rules.js', 'congestion.js', 'app.js']) {
    assert.match(html, new RegExp('"' + f.replace('.', '\\.') + '\\?v=__APP_VERSION__"'), f + ' is versioned');
    assert.match(headers, new RegExp('^/' + f.replace('.', '\\.') + '\n  Cache-Control: public, max-age=31536000, immutable', 'm'), f + ' is kept');
  }
  assert.match(headers, /^\/data\/\*\n  Cache-Control: public, max-age=31536000, immutable/m);
  assert.doesNotMatch(headers, /^\/(index\.html)?\s*$/m, 'index.html is never kept: it names the versions');
  assert.match(read('app.js'), /var DATA_V = '__DATA_VERSION__';/);
  // The deploy fills both placeholders in, and stops if one is left (it would be cached for good).
  assert.match(deploy, /sed -i "s\/__APP_VERSION__\/\$APP_VERSION\/g; s\/__DATA_VERSION__\/\$DATA_VERSION\/g" site\/index\.html site\/app\.js/);
  assert.match(deploy, /grep -l -e __APP_VERSION__ -e __DATA_VERSION__ site\/index\.html site\/app\.js; then echo "version placeholder left"; exit 1/);
  assert.match(deploy, /cp [^\n]*\b_headers\b[^\n]* site\//);
  assert.ok(deploy.indexOf('run: python3 tools/tile_parking.py') !== -1 && deploy.indexOf('run: python3 tools/tile_parking.py') < deploy.indexOf('cp -r data site/data'), 'the tiles are cut before the data is copied');
  // The head starts the data the layers need, by the paths earlyFetch() looks up.
  for (const p of ['/data/parking/rules.json', '/data/parking/tiles.json', '/data/ccz.geojson', '/data/bank-holidays.json']) {
    assert.ok(html.indexOf("get('" + p + "')") !== -1, p + ' started early');
  }
  // Before any stylesheet: an inline script waits for the stylesheets above it.
  assert.ok(html.indexOf("get('/data/parking/rules.json')") < html.indexOf('rel="stylesheet"'), 'the data starts before the stylesheets');
  // The first view's zone chunks too, for the view app.js starts on.
  const start = read('app.js').match(/center: \[(-?[\d.]+), (-?[\d.]+)\],\n  zoom: (\d+),/);
  assert.ok(start, 'app.js starts on a fixed view');
  assert.ok(html.indexOf('var lng = ' + start[1] + ', lat = ' + start[2] + ', zoom = ' + start[3] + ',') !== -1, 'the head looks for the same view');
  assert.ok(html.indexOf("get('/data/parking/zt/' + c + '.json')") !== -1);
  assert.doesNotMatch(read('style.css'), /@import/, 'no font @import holding up the stylesheet');
  // The font is ours: its faces in style.css, copied and kept like the rest. Not preloaded: on a slow
  // connection that held up style.css, and the first paint with it.
  assert.doesNotMatch(html, /fonts\.googleapis|fonts\.gstatic/, 'no trip to Google for the font');
  assert.doesNotMatch(html, /rel="preload"[^>]*fonts/);
  for (const f of ['overpass-v19-latin.woff2', 'overpass-v19-latin-ext.woff2']) {
    assert.ok(readFileSync(new URL('../fonts/' + f, import.meta.url)).length > 10000, f + ' exists');
    assert.ok(read('style.css').indexOf('src: url(/fonts/' + f + ") format('woff2')") !== -1, f + ' has a face');
  }
  assert.match(deploy, /cp -r fonts site\/fonts/);
  assert.match(headers, /^\/fonts\/\*\n  Cache-Control: public, max-age=31536000, immutable/m);
});

test('speed: a picture of the opening view shows first, then makes way for the map', () => {
  const read = (f) => readFileSync(new URL('../' + f, import.meta.url), 'utf8');
  const html = read('index.html'), deploy = read('.github/workflows/deploy.yml');
  // The same view app.js starts on, started before the stylesheets, never for a shared link.
  const start = read('app.js').match(/center: \[(-?[\d.]+), (-?[\d.]+)\],\n  zoom: (\d+),/);
  const url = html.indexOf('/styles/v1/mapbox/streets-v12/static/' + start[1] + ',' + start[2] + ',' + start[3] + ',0/');
  assert.ok(url !== -1, 'the picture is of the start view, in the light style the page starts in');
  assert.match(read('app.js'), /style: buildStyleUrl\(false\),/);
  assert.ok(url < html.indexOf('rel="stylesheet"'), 'its download starts before the stylesheets');
  assert.match(html.slice(html.lastIndexOf('(function', url), url), /if \(location\.hash\) return;/);
  assert.match(html, /access_token=__MAPBOX_TOKEN__/);
  assert.match(deploy, /sed -i 's\/__MAPBOX_TOKEN__\/\$\{\{ secrets\.MAPBOX_TOKEN \}\}\/g' site\/app\.js site\/index\.html/);
  // Mapbox's logo and credit go with it, since the picture has none.
  assert.match(html, /<div id="map-still"[^>]*>\s*<div class="mapboxgl-ctrl-bottom-left">[\s\S]*?mapboxgl-ctrl-logo[\s\S]*?&copy; Mapbox &copy; OpenStreetMap/);
  // Gone once the map has drawn, or when the theme changes.
  let app = loadApp();
  const still = app.el('map-still');
  assert.ok(!still.classList.contains('is-gone'));
  app.map.fire('load');
  assert.ok(still.classList.contains('is-gone'));
  app = loadApp();
  app.toggleTheme();
  assert.ok(app.el('map-still').classList.contains('is-gone'));
});

test('speed: a data file the head already asked for is used once, and fetched again if it failed', async () => {
  const app = loadApp({ routes: [[/rules\.json/, () => reply({ boroughs: {}, rules: {} })]] });
  const early = Promise.resolve(reply({ from: 'early' }));
  app.window.__early = { '/data/parking/rules.json': early, '/data/parking/zones.geojson': Promise.reject(new Error('offline')) };
  app.window.__early['/data/parking/zones.geojson'].catch(() => {});
  const before = app.fetched.length;
  assert.deepEqual(plain(await app.parkingGet('rules.json')), { from: 'early' });
  assert.equal(app.fetched.length, before, 'the early answer, no new request');
  assert.equal(app.window.__early['/data/parking/rules.json'], undefined, 'used once');
  await app.parkingGet('zones.geojson').catch(() => {});
  assert.ok(app.fetched.slice(before).some((u) => /zones\.geojson\?v=/.test(u)), 'a failed early request is made again');
});

test('home screen: the page ends above the home indicator, the strip below in the page colour', () => {
  const css = readFileSync(new URL('../style.css', import.meta.url), 'utf8');
  const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
  const block = css.slice(css.indexOf('/* ===== HOME SCREEN ===== */'), css.indexOf('/* ===== END HOME SCREEN ===== */'));
  assert.match(block, /@media \(display-mode: standalone\) and \(max-width: 768px\)/, 'only from the home screen, on a phone');
  assert.match(block, /body \{ height: calc\(var\(--app-h, 100dvh\) - var\(--home-bar\)\); \}/);
  assert.doesNotMatch(block, /env\(safe-area/, 'env() reads 0 without viewport-fit=cover');
  assert.doesNotMatch(html, /viewport-fit=cover/);
  // The status bar band (theme-color) and the strip below are the light page colour.
  assert.match(html, /<meta name="theme-color" content="#ece9e1" media="\(prefers-color-scheme: light\)">/);
  assert.match(css, /body\.light \{[^}]*--bg: #ece9e1/);
});

test('suggestions answered out of order show the newest query', async () => {
  const first = deferred();
  const app = loadApp({ routes: [
    [/suggest\?q=Hack&/, () => first.promise],
    [/suggest\?q=Hackney&/, () => reply({ suggestions: [{ mapbox_id: 'b', name: 'Hackney' }] })]] });
  app.openSearchOverlay();
  app.fetchSuggest('Hack');
  app.fetchSuggest('Hackney');
  await settle();
  first.resolve(reply({ suggestions: [{ mapbox_id: 'a', name: 'Hackbridge' }] }));
  await settle();
  assert.deepEqual(plain(app.currentSuggestions.map((s) => s.name)), ['Hackney']);
});

const PARKING = [
  [/data\/parking\/rules\.json/, () => reply({ checked: '2026-11-01',
    boroughs: { x: { name: 'Xshire', bbox: [-0.3, 51.4, -0.2, 51.5], zoneCount: 1, knownHours: 1, detail: true } },
    rules: { 'x:A': { borough: 'x', zone: 'A', hours: 'Mon-Fri 9am-5pm', periods: [{ days: [1, 2, 3, 4, 5], from: '09:00', to: '17:00' }] } } })],
  [/data\/parking\/zones\.geojson/, () => reply({ type: 'FeatureCollection', features: [
    { type: 'Feature', properties: { b: 'x', zone: 'A', rule: 'x:A', lx: -0.25, ly: 51.45 }, geometry: SQUARE }] })]
];
test('parking: a card waiting for ticket machines fills in when they load', async () => {
  const machines = deferred();
  const empty = () => reply({ type: 'FeatureCollection', features: [] });
  const app = loadApp({ routes: PARKING.concat([
    [/data\/parking\/x\/streets/, empty],
    [/data\/parking\/x\/kerb/, () => reply({ type: 'FeatureCollection', features: [
      { type: 'Feature', properties: { kind: 'bay', side: 'both', zone: 'A' }, geometry: { type: 'LineString', coordinates: [[-0.25, 51.45], [-0.251, 51.45]] } }] })],
    [/data\/parking\/x\/machines/, () => machines.promise]]) });
  app.map.zoom = 16;
  app.map.center = { lng: -0.25, lat: 51.45 };
  app.toggleParking(true);
  await settle();
  app.setParkingSel({ kind: 'zone', b: 'x', zone: 'A', rule: 'x:A', lngLat: { lng: -0.25, lat: 51.45 } });
  assert.match(app.el('parking-body').textContent, /Ticket machines within 150 mLoading…/);
  machines.resolve(reply({ type: 'FeatureCollection', features: [
    { type: 'Feature', properties: { id: 'M1', zone: 'A', type: 'Card only', pdf: '' }, geometry: { type: 'Point', coordinates: [-0.2501, 51.45] } }] }));
  await settle();
  assert.match(app.el('parking-body').textContent, /M1Card only7 m/);
  assert.deepEqual(plain(app.map.getSource('parking-kerb').def.data.features.map((f) => f.properties.o)), [-1, 1], 'a both-sides kerb is drawn on each side');
  app.toggleParking(false);
  assert.deepEqual(app.map.layerIds(), []);
});

test('street hold: press and hold a parking street for the map apps; a pan, a pinch or a miss does nothing', async () => {
  const app = loadApp({ routes: PARKING });
  app.map.zoom = 16;
  app.map.center = { lng: -0.25, lat: 51.45 };
  app.toggleParking(true);
  await settle();
  const line = { type: 'Feature', properties: { name: 'Alpha Road', zone: 'A', rule: 'x:A' },
    geometry: { type: 'LineString', coordinates: [[-0.2505, 51.4501], [-0.2495, 51.4501]] } };
  const touch = (type, x, y, fingers = 1) => app.map.fire(type, { point: { x, y }, lngLat: { lng: -0.25, lat: 51.45 },
    originalEvent: { touches: Array.from({ length: type === 'touchend' ? 0 : fingers }) } });
  const wait = (ms) => new Promise((r) => setTimeout(r, ms));
  const shown = () => !!(app.holdDest && app.holdMarker && app.holdMarker.added);

  // A miss: no street under the finger.
  app.map.rendered = {};
  touch('touchstart', 640, 400);
  await wait(app.HOLD_MS + 50);
  assert.equal(shown(), false, 'nothing off the streets');

  app.map.rendered = { 'parking-streets': [line] };
  // Lifted early: a tap. Moved: a pan. Two fingers: a pinch.
  touch('touchstart', 640, 400); await wait(100); touch('touchend', 640, 400); await wait(app.HOLD_MS);
  assert.equal(shown(), false, 'a tap');
  touch('touchstart', 640, 400); touch('touchmove', 660, 400); await wait(app.HOLD_MS + 50);
  assert.equal(shown(), false, 'a pan');
  touch('touchstart', 640, 400, 2); await wait(app.HOLD_MS + 50);
  assert.equal(shown(), false, 'a pinch');

  // Held still: the bubble, on the street (snapped onto its line), with the three apps.
  touch('touchstart', 640, 400); touch('touchmove', 643, 402); await wait(app.HOLD_MS + 50);
  assert.equal(shown(), true);
  assert.equal(app.holdDest.name, 'Alpha Road');
  assert.ok(Math.abs(app.holdDest.lat - 51.4501) < 1e-9, 'on the street’s line');
  const links = app.holdBubble.children.filter((c) => c.tagName === 'A');
  assert.deepEqual(links.map((a) => a.getAttribute('aria-label')),
    ['Drive to Alpha Road in Google Maps', 'Drive to Alpha Road in Apple Maps', 'Drive to Alpha Road in Waze']);
  assert.match(links[1].href, /maps\.apple\.com\/\?daddr=51\.450100,-0\.250000&dirflg=d/);

  // The click that ends the hold neither closes it nor opens the street's card; a later tap closes it.
  app.map.fire('click', { point: { x: 640, y: 400 }, lngLat: { lng: -0.25, lat: 51.45 } });
  assert.equal(shown(), true);
  assert.equal(app.parkingSel, null, 'no card from the lifting tap');
  app.holdShownAt = 0;
  app.map.fire('click', { point: { x: 1, y: 1 }, lngLat: { lng: -0.25, lat: 51.45 } });
  assert.equal(shown(), false);

  // A right-click does the same on a computer; turning parking off takes it away; below street level, nothing.
  app.map.fire('contextmenu', { point: { x: 640, y: 400 }, lngLat: { lng: -0.25, lat: 51.45 } });
  assert.equal(shown(), true);
  app.toggleParking(false);
  assert.equal(shown(), false);
  app.toggleParking(true);
  await settle();
  app.map.zoom = 13;
  app.map.fire('contextmenu', { point: { x: 640, y: 400 }, lngLat: { lng: -0.25, lat: 51.45 } });
  assert.equal(shown(), false, 'streets aren’t drawn below street level');
});

test('a shared link restores its view; a bad one does nothing', async () => {
  const app = loadApp({ routes: [ISO, NO_STATIONS], hash: '#p=51.50070,-0.12460&m=cycling&b=15&q=Big%20Ben' });
  await settle();
  assert.equal(app.appState, 'travel');
  assert.equal(app.mode, 'cycling');
  assert.equal(app.selectedMin, 15);
  assert.equal(app.el('st').textContent, 'Big Ben');
  assert.match(app.fetched.filter((u) => /isochrone/.test(u))[0], /mapbox\/cycling\/-0\.1246,51\.5007\?/);

  const bad = loadApp({ routes: [ISO, NO_STATIONS], hash: '#p=abc,def&m=cycling' });
  await settle();
  assert.equal(bad.appState, 'idle');
});

// ---- Park near here ----
// A place at D in zone A of borough x, with streets a known number of metres east of it.
const D = [-0.25, 51.45];
const M_LNG = 1 / (111320 * Math.cos(51.45 * Math.PI / 180)), M_LAT = 1 / 110540;
const at = (east, north = 0) => [D[0] + east * M_LNG, D[1] + north * M_LAT];
const street = (name, rule, east, extra) => ({ type: 'Feature', properties: { name, zone: rule.split(':')[1], rule, cls: 4, ...extra },
  geometry: { type: 'LineString', coordinates: [at(east, -40), at(east, 40)] } });
const ALL_DAY = [{ days: [0, 1, 2, 3, 4, 5, 6], from: '00:00', to: '24:00' }];
const rule = (zone, more) => ({ borough: 'x', zone, name: zone + ' zone', hours: 'Every day, all day', ...more });
const PARK_RULES = { checked: '2026-11-01', bankHolidays: [],
  boroughs: { x: { name: 'Xshire', bbox: [-0.3, 51.4, -0.2, 51.5], zoneCount: 4, knownHours: 3, detail: true } },
  rules: {
    'x:A': rule('A', { name: 'Alpha', periods: ALL_DAY, price: { perHour: 2 }, maxStay: '4 hours', payCode: { provider: 'PayByPhone', code: '1234' } }),
    // An odd street in zone A: its own pay-by-phone strip at a different price.
    'x:A-mkt': rule('A', { name: 'Market Row', streets: ['Market Row'], periods: ALL_DAY, price: { perHour: 3 }, maxStay: '4 hours',
      payCode: { provider: 'PayByPhone', code: '5678' } }),
    'x:B': rule('B', { hours: 'No controls', periods: [] }),
    'x:P': rule('P', { periods: ALL_DAY, permitOnly: true }),
    'x:U': rule('U', { hours: 'Wording the map can’t read' }),
    // For "now": paid 9am–6:30pm (4 hours max), paid evenings by emissions band, permit holders only 6–8pm.
    'x:N': rule('N', { hours: 'Every day 9am–6:30pm', periods: [{ days: [0, 1, 2, 3, 4, 5, 6], from: '09:00', to: '18:30' }],
      price: { perHour: 2.32 }, maxStay: '4 hours' }),
    'x:V': rule('V', { hours: 'Every day 7pm–midnight', periods: [{ days: [0, 1, 2, 3, 4, 5, 6], from: '19:00', to: '24:00' }],
      price: { bands: [{ band: 1, perHour: 4.78 }, { band: 2, perHour: 10.58 }] } }),
    'x:Q': rule('Q', { hours: 'Permit holders only 6pm–8pm', periods: [], permit: [{ days: [0, 1, 2, 3, 4, 5, 6], from: '18:00', to: '20:00' }] }) } };
const SQUARE_AT = (c, r) => ({ type: 'Polygon', coordinates: [[[c[0] - r, c[1] - r], [c[0] + r, c[1] - r], [c[0] + r, c[1] + r], [c[0] - r, c[1] + r], [c[0] - r, c[1] - r]]] });
const PARK_ZONES = { type: 'FeatureCollection', features: [
  { type: 'Feature', properties: { b: 'x', zone: 'A', rule: 'x:A', lx: D[0], ly: D[1] }, geometry: SQUARE_AT(D, 0.001) }] };
const STREETS = [
  street('Alpha Road', 'x:A', 100),
  street('Alpha Road', 'x:A', 400, { cls: 5 }),          // another piece of the same street: one result
  street('Market Row', 'x:A-mkt', 200, { zone: 'A' }),    // its own rule in zone A: a row of its own
  street('Bravo Street', 'x:B', 300),
  street('Unknown Way', 'x:U', 200),
  street('Permit Lane', 'x:P', 50),                       // permit holders only: never listed
  street('Red Route', 'x:A', 30, { tfl: 1 }),             // TfL rules, not the zone's
  street('', 'x:A', 20),                                   // unnamed
  street('Far Avenue', 'x:B', 3000)];                      // well over a 25 min walk
const collection = (features) => () => reply({ type: 'FeatureCollection', features });
// Walking seconds by how far east a point is: the Matrix answer.
const WALK_SECS = { 100: 60, 200: 300, 300: 480, 400: 600 };
function matrixReply(url) {
  const coords = url.split('/walking/')[1].split('?')[0].split(';').map((c) => c.split(',').map(Number));
  return reply({ code: 'Ok', durations: [coords.map((c, i) => (i === 0 ? 0 : WALK_SECS[Math.round((c[0] - D[0]) / M_LNG / 100) * 100]))] });
}
const parkRoutes = (streets, matrix) => [
  [/data\/parking\/rules\.json/, () => reply(PARK_RULES)],
  [/data\/parking\/zones\.geojson/, () => reply(PARK_ZONES)],
  [/data\/parking\/x\/streets/, collection(streets || STREETS)],
  [/data\/parking\/x\/(kerb|machines)/, collection([])],
  [/directions-matrix\/v1\/mapbox\/walking\//, matrix || matrixReply]];
const parkNames = (app) => app.el('park-body').querySelectorAll('.park-name').map((e) => e.textContent);
const parkRows = (app) => app.el('park-body').querySelectorAll('.park-row').map((e) => e.textContent);
const parkTags = (app) => app.el('park-body').querySelectorAll('.park-tag').map((t) => t.textContent);
const parkFreeJump = (app) => (app.el('park-body').querySelectorAll('.park-free-jump')[0] || {}).textContent;
const parkLayers = (app) => app.map.layerIds().filter((id) => id.indexOf('park-results') === 0);
const parkZoneLayers = (app) => app.map.layerIds().filter((id) => id.indexOf('park-zones') === 0);

// Open the view for a place at `where`: it looks up where you can park now straight away.
function openParkNow(app, where) {
  const c = where || D;
  app.pendingPlace = { name: 'The Venue', lat: c[1], lng: c[0], postcode: 'X1 1AA' };
  return app.openParkNear();
}
// Open it and plan 10:00 today for 2 hours, as Change would; the test's parkFind() then overtakes
// the "now" lookup the opening started.
function openPark(app, where) {
  openParkNow(app, where);
  Object.assign(app.parkPlan, { dayIdx: 0, minutes: 600, stay: 120, now: false });
}

// The same streets in tiles, as tools/tile_parking.py writes them: each piece in every tile its
// bounding box touches, numbered `n`. `failOnce` keys answer 500 the first time.
function tileRoutes(streets, failOnce = []) {
  const LNG = 0.015, LAT = 0.01, tiles = {};
  streets.forEach((f, n) => {
    const cs = f.geometry.coordinates, xs = cs.map((c) => Math.floor(c[0] / LNG)), ys = cs.map((c) => Math.floor(c[1] / LAT));
    for (let x = Math.min(...xs); x <= Math.max(...xs); x++) for (let y = Math.min(...ys); y <= Math.max(...ys); y++) {
      (tiles[x + '_' + y] = tiles[x + '_' + y] || { s: [], k: [], m: [] }).s.push({ ...f, properties: { ...f.properties, n } });
    }
  });
  const failed = new Set();
  return { tiles, routes: [
    [/data\/parking\/tiles\.json/, () => reply({ lng: LNG, lat: LAT, b: { x: Object.keys(tiles) } })],
    [/data\/parking\/x\/t\/(-?\d+_-?\d+)\.json/, (url) => {
      const k = url.match(/t\/(-?\d+_-?\d+)\.json/)[1];
      if (failOnce.includes(k) && !failed.has(k)) { failed.add(k); return reply({}, 500); }
      return reply(tiles[k]);
    }]] };
}
const tileOf = (c) => Math.floor(c[0] / 0.015) + '_' + Math.floor(c[1] / 0.01);

test('park near here: streets come from the tiles near the place, never the whole borough', async () => {
  // A street crossing a tile edge (lng -0.24) is in two tiles: it's listed, and loaded, once.
  const edge = { ...street('Edge Road', 'x:A', 0), geometry: { type: 'LineString', coordinates: [at(650), at(740)] } };
  const streets = STREETS.concat([edge]);
  const t = tileRoutes(streets);
  assert.notEqual(tileOf(at(650)), tileOf(at(740)), 'the fixture really crosses a tile edge');
  const app = loadApp({ routes: t.routes.concat(parkRoutes(streets)) });
  await openParkNow(app);
  assert.equal(app.parkView, 'results');
  const tileUrls = app.fetched.filter((u) => /\/x\/t\//.test(u)).map((u) => u.match(/t\/(-?\d+_-?\d+)/)[1]);
  assert.ok(tileUrls.includes(tileOf(D)), 'the place’s tile');
  assert.ok(!tileUrls.includes(tileOf(at(3000))), 'not Far Avenue’s, 3 km away');
  assert.deepEqual(app.fetched.filter((u) => /\/x\/(streets|kerb|machines)\.geojson/.test(u)), [], 'no whole-borough files');
  assert.ok(app.fetched.every((u) => !/\/data\//.test(u) || /\?v=/.test(u)), 'every data URL carries the version');
  assert.equal(app.parkingDetail.x.streets.filter((f) => f.properties.name === 'Edge Road').length, 1);
  assert.equal(app.parkResults.filter((r) => r.name === 'Edge Road' || r.street === 'Edge Road').length <= 1, true);
});

test('parking: tiles load once, and a tile that failed is fetched again next time', async () => {
  const t = tileRoutes(STREETS, [tileOf(D)]);
  const app = loadApp({ routes: t.routes.concat(parkRoutes()) });
  await app.loadParkingData();
  const box = app.parkingBoxAround(D[0], D[1], 100);
  await assert.rejects(app.loadParkingArea('x', box));
  assert.equal(app.parkingDetail.x.tiles[tileOf(D)], undefined, 'not marked as loaded');
  const d = await app.loadParkingArea('x', box);
  assert.equal(d.tiles[tileOf(D)], true);
  assert.ok(d.streets.some((f) => f.properties.name === 'Alpha Road'));
  const before = app.fetched.length;
  await app.loadParkingArea('x', box);
  assert.equal(app.fetched.length, before, 'nothing fetched twice');
  assert.equal(d.pending, 0);
});

// Zones in chunks, as tools/tile_parking.py cuts them: each zone in the ~2 km square of its label,
// tiles.json's `z` giving each chunk's box. `failOnce` keys answer 500 the first time.
function zoneChunkRoutes(features, failOnce = []) {
  const chunks = {}, z = {};
  features.forEach((f) => {
    const k = Math.floor(f.properties.lx / 0.03) + '_' + Math.floor(f.properties.ly / 0.02);
    (chunks[k] = chunks[k] || []).push(f);
    const b = z[k] || [Infinity, Infinity, -Infinity, -Infinity];
    f.geometry.coordinates[0].forEach((c) => { b[0] = Math.min(b[0], c[0]); b[1] = Math.min(b[1], c[1]); b[2] = Math.max(b[2], c[0]); b[3] = Math.max(b[3], c[1]); });
    z[k] = b;
  });
  const failed = new Set();
  return { routes: [
    [/data\/parking\/tiles\.json/, () => reply({ lng: 0.015, lat: 0.01, b: {}, z })],
    [/data\/parking\/zt\/(-?\d+_-?\d+)\.json/, (url) => {
      const k = url.match(/zt\/(-?\d+_-?\d+)\.json/)[1];
      if (failOnce.includes(k) && !failed.has(k)) { failed.add(k); return reply({}, 500); }
      return reply({ features: chunks[k] });
    }]] };
}
const chunkOf = (c) => Math.floor(c[0] / 0.03) + '_' + Math.floor(c[1] / 0.02);
// Zone W by Big Ben (the starting view), zone A at D (10 km away) and zone Z further east.
const BEN = [-0.1246, 51.5007], EAST = [0.2, 51.5];
const ZONE_AT = (zone, c) => ({ type: 'Feature', properties: { b: 'x', zone, rule: 'x:A', lx: c[0], ly: c[1] }, geometry: SQUARE_AT(c, 0.002) });
const CHUNKED = [ZONE_AT('W', BEN), { ...PARK_ZONES.features[0] }, ZONE_AT('Z', EAST)];
const chunksFetched = (app) => app.fetched.filter((u) => /\/zt\//.test(u)).map((u) => u.match(/zt\/(-?\d+_-?\d+)/)[1]);
const zonesOnMap = (app, src = 'parking-zones') => plain(app.map.getSource(src).def.data.features.map((f) => f.properties.zone));
const PARKING_ON = { storage: { 'freepark:layers': JSON.stringify({ parking: true, ccz: false }) } };

test('speed: the first view loads the zone chunks it touches, and more as the map moves', async () => {
  const app = loadApp({ ...PARKING_ON, routes: zoneChunkRoutes(CHUNKED).routes.concat(parkRoutes()) });
  await settle();
  assert.ok(app.map.getLayer('parking-zones-fill'));
  assert.deepEqual(chunksFetched(app), [chunkOf(BEN)]);
  assert.ok(!app.fetched.some((u) => /zones\.geojson/.test(u)), 'never the whole file');
  assert.deepEqual(zonesOnMap(app), ['W']);
  assert.deepEqual(zonesOnMap(app, 'parking-zone-labels'), ['W']);
  // The map moves to D: its chunk joins, once.
  app.map.center = { lng: D[0], lat: D[1] };
  app.map.fire('moveend');
  await settle();
  assert.deepEqual(chunksFetched(app), [chunkOf(BEN), chunkOf(D)]);
  assert.deepEqual(zonesOnMap(app), ['W', 'A']);
  assert.deepEqual(zonesOnMap(app, 'parking-zone-labels'), ['W', 'A']);
  app.map.fire('moveend');
  await settle();
  assert.equal(chunksFetched(app).length, 2, 'nothing fetched twice');
});

test('speed: park near here loads the zone chunks round the place before it looks', async () => {
  const app = loadApp({ routes: zoneChunkRoutes(CHUNKED).routes.concat(parkRoutes()) });
  await openParkNow(app);                              // the map is still on Big Ben, 10 km away
  assert.equal(app.parkView, 'results');
  assert.equal(app.parkInfo.inZone, true, 'zone A, round the place, was there to look in');
  assert.ok(chunksFetched(app).includes(chunkOf(D)));
  assert.ok(!chunksFetched(app).includes(chunkOf(EAST)), 'not zone Z’s, far away');
  assert.ok(!app.fetched.some((u) => /zones\.geojson/.test(u)));
});

test('speed: a zone chunk that failed is fetched again; too many chunks at once load the whole file', async () => {
  const app = loadApp({ routes: zoneChunkRoutes(CHUNKED, [chunkOf(D)]).routes.concat(parkRoutes()) });
  await app.loadParkingData();
  const box = app.parkingBoxAround(D[0], D[1], 100);
  await assert.rejects(app.loadParkingZones(box));
  assert.equal(app.parkingZoneStore.chunks[chunkOf(D)], undefined, 'not marked as loaded');
  await app.loadParkingZones(box);
  assert.deepEqual(plain(app.parkingData.zones.features.map((f) => f.properties.zone)), ['W', 'A']);

  // Zoomed far out (here: any chunk still to come is too many), zones.geojson comes whole, once.
  const far = loadApp({ routes: zoneChunkRoutes(CHUNKED).routes.concat(parkRoutes()) });
  far.ZONE_CHUNKS_MAX = 0;
  await far.loadParkingData();
  assert.deepEqual(chunksFetched(far), []);
  assert.equal(far.fetched.filter((u) => /zones\.geojson/.test(u)).length, 1);
  assert.deepEqual(plain(far.parkingData.zones.features.map((f) => f.properties.zone)), ['A'], 'PARK_ZONES, the whole file here');
  await far.loadParkingZones(far.parkingBoxAround(EAST[0], EAST[1], 100));
  assert.deepEqual(chunksFetched(far), [], 'nothing more once it has them all');
});

test('park near here: the place card has the button, usable once the place has a point', async () => {
  const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
  assert.match(html, /<button class="park-cta" id="postcode-park-btn" type="button" onclick="openParkNear\(\)" disabled>/);
  assert.ok(html.indexOf('id="postcode-park-btn"') < html.indexOf('id="postcode-cta-btn"'), 'above Check Travel Time');
  const app = loadApp({ routes: [POSTCODE].concat(parkRoutes()) });
  app.goToPostcode('SW6 1AA');
  assert.equal(app.el('postcode-park-btn').disabled, true, 'a bare postcode has no point until its lookup answers');
  await settle();
  assert.equal(app.el('postcode-park-btn').disabled, false);
  // Straight to the results for now, with no stay chosen: no plan screen first.
  const found = app.openParkNear();
  assert.equal(app.parkView, 'loading');
  assert.ok(app.el('park-panel').classList.contains('open'));
  await found;
  assert.equal(app.parkView, 'results');
  assert.equal(app.parkPlan.stay, null);
  assert.equal(app.parkPlan.now, true);
  assert.match(app.el('park-body').textContent, /^Now · any lengthChange/);

  // Change opens the plan, with Any as the stay.
  app.el('park-body').querySelectorAll('.park-edit')[0].dispatch('click');
  assert.equal(app.parkView, 'plan');
  assert.match(app.el('park-body').textContent, /ArrivalToday.*Now.*StayAny30m1h2h3h4hAll day/);
  assert.deepEqual(app.el('park-body').querySelectorAll('.park-stays')[0].children.filter((b) => b.getAttribute('aria-pressed') === 'true')
    .map((b) => b.textContent), ['Any']);
  assert.match(app.el('park-body').querySelectorAll('.park-summary-main')[0].textContent, /^Now · any length$/);
  assert.equal(app.el('park-body').querySelectorAll('.park-primary')[0].textContent, 'Find parking');
});

test('park near here: plan, then the zones and odd streets where the whole stay is allowed', async () => {
  const app = loadApp({ routes: parkRoutes() });
  openPark(app);
  app.parkShowPlan();
  assert.match(app.el('park-body').querySelectorAll('.park-summary-main')[0].textContent, /^\w{3} 10:00am – 12:00pm$/);
  await app.parkFind();
  assert.equal(app.parkView, 'results');
  assert.equal(app.el('park-title').textContent, 'Parking near The Venue');
  assert.match(app.el('park-body').textContent, /^\w{3} 10:00am · 2hChange/);
  assert.equal(app.el('park-back').hidden, true, 'Change, not Back, opens the plan');
  // One row per zone, and Market Row (its own rule in zone A) on its own. The Venue is in zone A:
  // about a minute. The rest walk as the Matrix answers (Market Row 5 min, zone B's nearest street
  // 8), not the straight line; unreadable hours last.
  assert.deepEqual(parkNames(app), ['Zone A · Alpha', 'Market Row', 'Zone B · B zone', 'Zone U · U zone']);
  const matrix = app.fetched.filter((u) => /directions-matrix/.test(u));
  assert.equal(matrix.length, 1);
  assert.match(matrix[0], /\/walking\/-0\.250000,51\.450000;[^?]*\?sources=0&annotations=duration&access_token=/);
  assert.equal(matrix[0].split('?')[0].split(';').length, 4, 'the place and the three rows left after planning, not the zone it’s in');
  const rows = parkRows(app);
  assert.match(rows[0], /^1minZone A · AlphaThe Venue is in this zone · Xshire4h max · fits 2h£4\.00paid all stay$/);
  assert.match(rows[1], /^5minMarket RowZone A · Alpha4h max · fits 2h£6\.00paid all stay$/);
  assert.match(rows[2], /^8minNearest freeZone B · B zoneNearest: Bravo Street · XshireFree$/);
  assert.match(rows[3], /Check signs$/);
  assert.match(app.el('park-body').textContent, /not whether a space is free\. Check the signs\.$/);
  assert.equal(app.el('park-body').querySelectorAll('.pk-note').length, 0, 'the place is in a zone');

  // One list, nearest first; how far it is to park for free is a tap away at the top.
  assert.deepEqual(parkTags(app), ['Nearest free']);
  assert.equal(parkFreeJump(app), 'Free parking8 min walk · Zone B · B zone');
  assert.equal(app.el('park-body').querySelectorAll('.park-seg-btn').length, 0, 'no sort buttons');

  // On the map: the results over the parking layer, which this turned on with its panel shut.
  assert.deepEqual(parkLayers(app), ['park-results-casing', 'park-results-line', 'park-results-sel']);
  assert.deepEqual(parkZoneLayers(app), ['park-zones-fill', 'park-zones-line'], 'zone A’s outline (B and U have none in the data)');
  assert.equal(app.map.layerIds().slice(-3).join(), 'park-results-casing,park-results-line,park-results-sel');
  assert.ok(app.map.getLayer('parking-zones-fill'));
  assert.equal(app.el('parking-panel').classList.contains('open'), false);
  const feats = app.map.getSource('park-results').def.data.features;
  assert.deepEqual(plain(feats.map((f) => app.parkResults[f.properties.i].name + ':' + f.properties.kind + ':' + f.properties.state)).sort(),
    ['Market Row:street:paid', 'Zone A:zone:paid', 'Zone A:zone:paid', 'Zone B:zone:free', 'Zone B:zone:free', 'Zone U:zone:unknown']);
  assert.equal(app.map.calls.pop().name, 'fitBounds');

  // A zone's card: its hours and price, its nearest street, and its odd streets.
  const zoneA = app.parkResults.findIndex((r) => r.kind === 'zone' && r.zone === 'A');
  app.parkShowDetail(zoneA);
  let card = app.el('park-body').textContent;
  assert.match(card, /^[A-Z][a-z]{2} 10am£2\.00\/hrtill 12pmTotal£4\.00Zone A · AlphaThe Venue is in this zone, nearest street Alpha RoadXshire · drive there with the bubble on the mapMax stay/, 'the time bar first, then the zone and the walk');
  assert.equal(app.el('park-body').querySelectorAll('.park-bar')[0].attributes['aria-label'], '10am–12pm, 2h at £2.00 an hour: £4.00');
  assert.match(card, /Max stay 4 hours, your 2h fits/);
  assert.match(card, /Controlled Every day, all day/);
  assert.match(card, /PayByPhone 1234/);
  assert.doesNotMatch(card, /Nearest street|Walk/, 'the strip has the street and the walk');
  assert.match(card, /Streets here with their own rules5minMarket RowZone A · Alpha4h max · fits 2h£6\.00paid all stay/);
  assert.equal(app.el('park-body').querySelectorAll('.park-nav-app').length, 0, 'the buttons are on the map, not the card');
  let apps = app.parkDestBubble.querySelectorAll('.park-dest-app');
  assert.match(app.parkDestBubble.textContent, /^Drive here/);
  assert.deepEqual(apps.map((a) => a.title), ['Google Maps', 'Apple Maps', 'Waze']);
  assert.deepEqual(apps.map((a) => a.textContent), ['Google', 'Apple', 'Waze'], 'each button says which app');
  assert.equal(apps[2].attributes['aria-label'], 'Drive to Alpha Road in Waze');
  assert.match(apps[0].href, /^https:\/\/www\.google\.com\/maps\/dir\/\?api=1&destination=51\.450000,-0\.248\d+&travelmode=driving$/, 'to its nearest street');
  assert.match(apps[1].href, /^https:\/\/maps\.apple\.com\/\?daddr=51\.450000,-0\.248\d+&dirflg=d$/);
  assert.match(apps[2].href, /^https:\/\/waze\.com\/ul\?ll=51\.450000,-0\.248\d+$/, 'not navigate=yes: you choose the route');
  assert.ok(apps.every((a) => a.target === '_blank'));
  assert.equal(app.el('park-body').querySelectorAll('.park-primary').length, 0);
  assert.ok(app.parkDestMarker.added, 'a dot with the bubble');
  assert.deepEqual(plain(app.parkDestMarker.lngLat), [app.parkResults[zoneA].point[0], 51.45]);
  assert.equal(app.map.calls.pop().name, 'fitBounds', 'the map frames the zone');

  // An odd street's card, from the zone's sub-list.
  app.el('park-body').querySelectorAll('.park-sublist')[0].querySelectorAll('.park-row')[0].dispatch('click');
  card = app.el('park-body').textContent;
  assert.match(card, /^[A-Z][a-z]{2} 10am£3\.00\/hrtill 12pmTotal£6\.00Market Row5 min walk to The VenueZone A · Alpha · Xshire · drive there with the bubble on the map/);
  assert.match(card, /PayByPhone 5678/);
  assert.doesNotMatch(card, /own rules/);
  apps = app.parkDestBubble.querySelectorAll('.park-dest-app');
  assert.match(apps[0].href, /destination=51\.450000,-0\.247\d+&/);
  assert.match(card, /Market Row5 min walk to The VenueZone A · Alpha · Xshire · drive there with the bubble on the map/);
  const fly = app.map.calls.pop();
  assert.equal(fly.name, 'flyTo');
  assert.equal(fly.options.padding, undefined);
  // Tapping the card's strip brings the spot back into view.
  app.el('park-body').querySelectorAll('.park-nav')[0].dispatch('click');
  const ease = app.map.calls.pop();
  assert.equal(ease.name, 'easeTo');
  assert.deepEqual(plain(ease.options.center), [app.parkDest.lng, app.parkDest.lat]);
  // A press on the bubble stays off the map.
  let stopped = 0;
  app.parkDestBubble.dispatch('click', { stopPropagation() { stopped++; } });
  app.parkDestBubble.dispatch('touchstart', { stopPropagation() { stopped++; } });
  assert.equal(stopped, 2);
  app.parkBack();
  assert.equal(app.parkView, 'results');
  assert.equal(app.parkDestMarker.added, false, 'the dot goes with the card');
  assert.equal(app.parkDest, null);
  app.parkBack();
  assert.equal(app.parkView, 'results', 'nothing behind the list');
  // Change: the plan, its results off the map; Back looks the same plan up again.
  app.el('park-body').querySelectorAll('.park-edit')[0].dispatch('click');
  assert.equal(app.parkView, 'plan');
  assert.deepEqual(parkLayers(app), [], 'results for the old plan come off the map');
  assert.equal(app.el('park-back').hidden, false);
  assert.equal(app.el('park-back').getAttribute('aria-label'), 'Back to results');
  app.parkPlan.stay = 60;                              // changed, then not used
  await app.parkBack();
  assert.equal(app.parkView, 'results');
  assert.equal(app.parkPlan.stay, 120);
  assert.match(app.el('park-body').textContent, /^\w{3} 10:00am · 2hChange/);
  assert.equal(parkLayers(app).length, 3);
});

// With no stay chosen: how long each street allows from now, at the hourly rate.
const NOW_STREETS = [street('Alpha Road', 'x:A', 100), street('Bravo Street', 'x:B', 300), street('Unknown Way', 'x:U', 200),
  street('Permit Lane', 'x:P', 50), street('Nine Road', 'x:N', 400), street('Vesper Way', 'x:V', 650), street('Quay Lane', 'x:Q', 800)];

test('park near here: no stay chosen lists where you can park now, the rate and for how long', async () => {
  const app = loadApp({ routes: parkRoutes(NOW_STREETS) });
  app.parkNowMinutes = () => 17 * 60;                 // 5pm
  await openParkNow(app);
  assert.equal(app.parkView, 'results');
  assert.match(app.el('park-body').textContent, /^Now · any lengthChange/);
  const change = app.el('park-body').querySelectorAll('.park-edit')[0];
  assert.equal(change.textContent, 'Change');
  assert.equal(change.tagName, 'BUTTON');
  // One street per zone here, so one row per zone. Zone P is permit holders only now: gone.
  // Unreadable hours last.
  assert.deepEqual(parkNames(app), ['Zone A · Alpha', 'Zone B · B zone', 'Zone N · N zone', 'Zone V · V zone', 'Zone Q · Q zone', 'Zone U · U zone']);
  const rows = parkRows(app);
  assert.match(rows[0], /^1minZone A · AlphaThe Venue is in this zone · XshireUp to 4h, until 9pm£2\.00\/hr$/);
  assert.match(rows[1], /^8minNearest freeZone B · B zoneNearest: Bravo Street · XshireFree, no time limitFree$/);
  assert.match(rows[2], /^10minZone N · N zoneNearest: Nine Road · XshirePaid until 6:30pm, then free£2\.32\/hr$/);
  assert.match(rows[3], /^11minZone V · V zoneNearest: Vesper Way · XshireFree until 7pm, then paidFreethen £4\.78–£10\.58\/hr$/);
  assert.match(rows[4], /^14minZone Q · Q zoneNearest: Quay Lane · XshireFree until 6pm, then permit holders onlyFree$/);
  assert.match(rows[5], /^5minZone U · U zoneNearest: Unknown Way · XshireHours couldn’t be readCheck signs$/);
  // On the map, each zone's streets in its state now.
  const feats = app.map.getSource('park-results').def.data.features;
  assert.deepEqual(plain(feats.map((f) => app.parkResults[f.properties.i].name + ':' + f.properties.state)).sort(),
    ['Zone A:paid', 'Zone B:free', 'Zone N:paid', 'Zone Q:free', 'Zone U:unknown', 'Zone V:free']);
  // Free now 8 min away: only the first free row is tagged, and it's the shortcut.
  assert.deepEqual(parkTags(app), ['Nearest free']);
  assert.equal(parkFreeJump(app), 'Free parking8 min walk · Zone B · B zone');

  // A zone's card covers the time you can stay (up to 24 hours) and what it costs.
  const card = (name) => {
    app.parkShowDetail(app.parkResults.findIndex((r) => r.name === name));
    return app.el('park-body').textContent;
  };
  const say = () => app.el('park-body').querySelectorAll('.park-bar')[0].attributes['aria-label'];
  let text = card('Zone A');
  assert.match(text, /^Now£2\.00\/hrtill 9pm4h maxleave by 9pmTotal, until 9pm£8\.00Zone A · AlphaThe Venue is in this zone, nearest street (Alpha Road|Abbey Mews)Xshire/);
  assert.equal(say(), '5–9pm, 4h at £2.00 an hour: £8.00; then leave by 9pm: 4h max stay', 'a max stay ends the bar');
  assert.match(text, /Max stay 4 hoursControlled/, 'no stay to fit');
  text = card('Zone B');
  assert.match(text, /^NowFreeZone B · B zone8 min walk to The Venue from Bravo StreetXshire/, 'open-ended: no till');
  assert.doesNotMatch(text, /Total/, 'all free: no total');
  assert.equal(say(), '5–5pm, 24h free');
  text = card('Zone V');
  assert.equal(say(), '5–7pm, 2h free; 7pm–midnight, 5h at £4.78–£10.58 an hour: £23.90–£52.90; midnight–5pm, 17h free');
  assert.match(text, /Total, 24h£23\.90–£52\.90/);
  // Each piece says what and until when; the last goes on past the bar's 24 hours.
  assert.deepEqual(app.el('park-body').querySelectorAll('.park-bar-seg').map((e) => e.textContent),
    ['Freetill 7pm', 'Paidtill midnight', 'Free']);
  assert.match(text, /By emissions band · 5h paid/);
  // Permit holders only from 6pm: the bar ends there and says so, in the permit colour.
  text = card('Zone Q');
  assert.match(text, /^NowFreetill 6pmPermit onlyfrom 6pm/);
  assert.match(say(), /; then permit holders only from 6pm$/);
  const cap = app.el('park-body').querySelectorAll('.park-bar-end')[0];
  assert.equal(cap.style.borderColor, app.PARK_SEG_COLORS.permit);
  assert.equal(card('Zone B').includes('Permit'), false, 'nothing ends an open-ended stay');
  assert.equal(app.el('park-body').querySelectorAll('.park-bar-end').length, 0);
  app.parkBack();
  assert.equal(app.parkView, 'results');
});

test('park near here: late in the evening, times run into tomorrow', async () => {
  const app = loadApp({ routes: parkRoutes(NOW_STREETS) });
  app.parkNowMinutes = () => 22 * 60;                 // 10pm
  await openParkNow(app);
  const line = (name) => app.el('park-body').querySelectorAll('.park-row').filter((r) => r.textContent.indexOf(name) !== -1)[0]
    .descendants().filter((e) => e.classList && e.classList.contains('park-stay'))[0].textContent;
  assert.equal(line('Zone N'), 'Free until 9am tomorrow, then paid until 1pm tomorrow');
  assert.equal(line('Zone V'), 'Paid until midnight, then free');
  assert.equal(line('Zone Q'), 'Free until 6pm tomorrow, then permit holders only');
  assert.equal(line('Zone A'), 'Up to 4h, until 2am tomorrow');
});

test('park near here: Change plans a stay for later; Back returns to the "now" list', async () => {
  const app = loadApp({ routes: parkRoutes(NOW_STREETS) });
  app.parkNowMinutes = () => 17 * 60;
  await openParkNow(app);
  const matrixCalls = () => app.fetched.filter((u) => /directions-matrix/.test(u)).length;
  assert.equal(matrixCalls(), 1);
  app.el('park-body').querySelectorAll('.park-edit')[0].dispatch('click');
  assert.equal(app.parkView, 'plan');
  assert.equal(app.el('park-title').textContent, 'Park near The Venue');
  assert.equal(app.el('park-back').hidden, false);
  assert.deepEqual(parkLayers(app), []);
  await app.parkBack();
  assert.equal(app.parkView, 'results');
  assert.match(app.el('park-body').textContent, /^Now · any lengthChange/);
  assert.equal(parkNames(app).length, 6);
  assert.equal(matrixCalls(), 2, 'looked up again for the time now');

  // Pick 2 hours and find: whole-stay costs, streets the stay fits.
  app.parkShowPlan();
  const chip = app.el('park-body').querySelectorAll('.park-stays')[0].children.filter((b) => b.textContent === '2h')[0];
  chip.dispatch('click');
  assert.match(app.el('park-body').querySelectorAll('.park-summary-main')[0].textContent, /^\w{3} 5:00pm – 7:00pm$/);
  await app.el('park-body').querySelectorAll('.park-primary')[0].dispatch('click');
  await settle();
  assert.equal(app.parkView, 'results');
  assert.match(app.el('park-body').textContent, /^Now · 2hChange/);
  assert.equal(app.el('park-back').hidden, true);
  const rows = parkRows(app);
  assert.match(rows[0], /^1minZone A · AlphaThe Venue is in this zone · Xshire4h max · fits 2h£4\.00paid all stay$/);
  // Zone Q turns permit-only at 6pm, within the stay: gone.
  assert.equal(parkNames(app).indexOf('Zone Q · Q zone'), -1);
  assert.notEqual(parkNames(app).indexOf('Zone V · V zone'), -1);
});

test('park near here: nowhere to park now offers to plan for later', async () => {
  const app = loadApp({ routes: parkRoutes([street('Permit Lane', 'x:P', 50)]) });
  await openParkNow(app);
  assert.match(app.el('park-body').textContent, /Nowhere within a 20 min walk you can park now/);
  const btn = app.el('park-body').querySelectorAll('.park-primary')[0];
  assert.equal(btn.textContent, 'Plan for later');
  btn.dispatch('click');
  assert.equal(app.parkView, 'plan');
});

test('park near here: one list by walk, then price, tagged where it gets cheaper', async () => {
  const paid2h = [{ start: 0, end: 120, status: 'ctrl' }];
  const tariff = (basis, min, max, by) => ({ min, max, exact: min === max, basis, by: by || null, bands: null, note: null, url: null });
  const ok = (segments, paidMin, costMin, costMax, t) => ({ ok: true, status: 'ok', segments, paidMin,
    cost: t && t.exact ? costMin : paidMin ? null : 0, costMin, costMax, tariff: t || null, perHour: t && t.exact ? t.min : null,
    maxStayMin: null, longestPaidMin: paidMin, freeAll: paidMin === 0 });
  const plans = {
    'x:A': ok(paid2h, 120, 4.64, 4.64, tariff('zone', 2.32, 2.32)),
    'x:B': ok([{ start: 0, end: 120, status: 'free' }], 0, 0, 0, null),
    'x:C': ok([{ start: 0, end: 60, status: 'ctrl' }, { start: 60, end: 120, status: 'free' }], 60, null, null, null),
    'x:D': { ok: false, status: 'unknown', segments: [{ start: 0, end: 120, status: 'unknown' }], paidMin: 0, cost: null, costMin: null, costMax: null, tariff: null, perHour: null, maxStayMin: null, longestPaidMin: 0, freeAll: false },
    'x:E': ok([{ start: 0, end: 60, status: 'free' }, { start: 60, end: 120, status: 'ctrl' }], 60, 2, 2, tariff('flat', 2, 2)),
    'x:F': ok(paid2h, 120, 3, 9, tariff('bands', 1.5, 4.5, 'emissions')),
    'x:G': ok(paid2h, 120, 4, null, tariff('from', 2, null, 'emissions')),
    'x:H': ok(paid2h, 120, 6, 12, tariff('fuel', 3, 6, 'fuel')),
    'x:P': { ok: false, status: 'permit', segments: [], paidMin: 0, cost: null, costMin: null, costMax: null, tariff: null, perHour: null, maxStayMin: null, longestPaidMin: 0, freeAll: false },
    'x:M': { ok: false, status: 'maxstay', segments: [], paidMin: 240, cost: 9, costMin: 9, costMax: 9, tariff: tariff('zone', 2, 2), perHour: 2, maxStayMin: 60, longestPaidMin: 240, freeAll: false } };
  const streets = [street('Ash', 'x:A', 100), street('Beech', 'x:B', 500), street('Cedar', 'x:C', 150), street('Dock', 'x:D', 50),
    street('Elm', 'x:E', 400), street('Fir', 'x:F', 250), street('Gorse', 'x:G', 320), street('Holly', 'x:H', 600),
    street('Pine', 'x:P', 60), street('Maple', 'x:M', 70)];
  // No Matrix answer (an error): the straight-line estimates stand.
  const app = loadApp({ routes: parkRoutes(streets, () => reply({ message: 'Not Authorized' }, 401)) });
  app.planStay = (key) => plans[key];
  openPark(app);
  await app.parkFind();
  // One street per zone, so one row per zone; The Venue is in zone A (about a minute).
  assert.deepEqual(parkNames(app), ['Zone A · Alpha', 'Zone C', 'Zone F', 'Zone G', 'Zone E', 'Zone B · B zone', 'Zone H', 'Zone D']);
  assert.deepEqual(plain(app.parkResults.map((r) => r.name + ' ' + r.walk)),
    ['Zone A 1', 'Zone B 9', 'Zone C 3', 'Zone D 1', 'Zone E 7', 'Zone F 5', 'Zone G 6', 'Zone H 10']);
  const rows = parkRows(app);
  assert.match(rows[0], /^1minZone A.*£4\.64paid all stay$/, 'an exact price has no basis line');
  assert.match(rows[1], /^3minZone CNearest: Cedar.*Price unknownpaid 10–11am, free after$/);
  assert.match(rows[2], /^5minZone F.*£3\.00–£9\.00paid all stayby car emissions$/);
  assert.match(rows[3], /^6minZone G.*from £4\.00paid all stayby car emissions$/);
  assert.match(rows[4], /^7minCheaper than anything nearerZone E.*£2\.00free 10–11am, paid after$/);
  assert.match(rows[6], /^10minZone H.*£6\.00–£12\.00paid all stayby fuel type$/);
  assert.match(rows[7], /^1minZone D.*Check signs$/);
  // A range can wrap after its dash rather than squeeze the street name.
  const fir = app.el('park-body').querySelectorAll('.park-amt')[2];
  assert.deepEqual(fir.children.map((c) => c.tagName.toLowerCase()), ['#text', 'wbr', '#text']);
  // Tags only where it certainly gets cheaper: E's £2 is under everything nearer (A £4.64, F from
  // £3, G from £4); F (up to £9) and G (no top) might not be; B is the nearest free.
  assert.deepEqual(parkTags(app), ['Cheaper than anything nearer', 'Nearest free']);
  assert.equal(parkFreeJump(app), 'Free parking9 min walk · Zone B · B zone');
});

// Prices the way the real data holds them: x prices by its rules (a Westminster-style rule with
// its own emission bands, and a 4 hour council default max stay), y by borough emission bands (one
// rule with a 'from' price of its own), z only has a note.
const PRICE_ZONE = (b, east) => ({ type: 'Feature', properties: { b, zone: 'Q', rule: b + ':Q', lx: at(east)[0], ly: D[1] }, geometry: SQUARE_AT(at(east), 0.001) });
const PRICE_NOTE = 'Prices are set street by street (e.g. Agdon Street is £7.30/hour, 2h max). Mon–Fri 10am–1pm adds a peak surcharge in most zones, '
  + 'and diesel cars pay more everywhere. See the council’s list of streets for each tariff.';
const PRICE_RULES = { checked: '2026-11-01', bankHolidays: [],
  boroughs: {
    x: { name: 'Xshire', bbox: [-0.3, 51.4, -0.2, 51.5], zoneCount: 1, knownHours: 1, detail: true, maxStayDefault: '4 hours',
      charges: { model: 'zone', note: 'By parent zone and CO2 band.', url: 'https://x.example/tariffs.pdf' } },
    y: { name: 'Yshire', bbox: [-0.3, 51.4, -0.2, 51.5], zoneCount: 1, knownHours: 1, detail: true,
      charges: { bands: [{ band: 'A', co2: '0 g/km', perHour: 2.5 }, { band: 'B', co2: '1–100 g/km', perHour: 3 }, { band: 'C', co2: '101+ g/km', perHour: 5 }],
        url: 'https://y.example/charges' } },
    z: { name: 'Zshire', bbox: [-0.3, 51.4, -0.2, 51.5], zoneCount: 1, knownHours: 1, detail: true,
      charges: { model: 'note', note: PRICE_NOTE, url: 'https://z.example/parking' } } },
  rules: {
    'x:W': rule('W', { name: 'West End', periods: ALL_DAY, price: { bands: [
      { band: 1, co2: '0–50 g/km', perHour: 4.78 }, { band: 2, co2: '51–100 g/km', perHour: 6 }, { band: 3, co2: '101–150 g/km', perHour: 7.5 },
      { band: 4, co2: '151–200 g/km', perHour: 9 }, { band: 5, co2: 'over 200 g/km', perHour: 10.58 }], url: 'https://x.example/zone-w.pdf' } }),
    'y:F': { ...rule('F', { periods: ALL_DAY, price: { perHour: 2.5 } }), borough: 'y' },
    'y:Y': { ...rule('Y', { periods: ALL_DAY }), borough: 'y' },
    'z:N': { ...rule('N', { periods: ALL_DAY }), borough: 'z' } } };
const priceRoutes = () => [
  [/data\/parking\/rules\.json/, () => reply(PRICE_RULES)],
  [/data\/parking\/zones\.geojson/, () => reply({ type: 'FeatureCollection', features: [PRICE_ZONE('x', 0), PRICE_ZONE('y', 600), PRICE_ZONE('z', -600)] })],
  [/data\/parking\/x\/streets/, collection([street('Wren Street', 'x:W', 100)])],
  [/data\/parking\/y\/streets/, collection([street('Yew Road', 'y:Y', 200), street('Fern Lane', 'y:F', 300)])],
  [/data\/parking\/z\/streets/, collection([street('Nook Street', 'z:N', 150)])],
  [/data\/parking\/[xyz]\/(kerb|machines)/, collection([])],
  [/directions-matrix\/v1\/mapbox\/walking\//, () => reply({ message: 'Not Authorized' }, 401)]];

test('park near here: prices from rule bands, borough bands, a "from" price and a council note', async () => {
  const app = loadApp({ routes: priceRoutes() });
  openPark(app);
  await app.parkFind();
  assert.deepEqual(parkNames(app), ['Zone W · West End', 'Zone N · N zone', 'Zone Y · Y zone', 'Zone F · F zone']);
  const rows = parkRows(app);
  // The rule's own bands: £4.78–£10.58 an hour for 2 hours; no maxStay, so the council's 4 hour default
  assert.match(rows[0], /^2minZone W · West EndNearest: Wren Street · Xshire4h max · fits 2h£9\.56–£21\.16paid all stayby car emissions$/);
  assert.match(rows[1], /^3minZone N · N zoneNearest: Nook Street · ZshirePrice unknownpaid all stay$/);
  assert.match(rows[2], /^4minZone Y.*£5\.00–£10\.00paid all stayby car emissions$/);
  assert.match(rows[3], /^5minZone F.*from £5\.00paid all stayby car emissions$/);
  assert.deepEqual(parkTags(app), [], 'Y tops out at £10, over W’s lowest £9.56: not certainly cheaper');
  assert.match(app.el('park-body').textContent, /Nothing free within a 20 min walk for this stay\./);

  const priceLink = (body) => body.descendants().filter((e) => e.tagName === 'A' && /parking charges/.test(e.textContent))[0];
  const card = (name) => {
    app.parkShowDetail(app.parkResults.findIndex((r) => r.name === name));
    return app.el('park-body');
  };
  // Bands: the paid time at the range, then what each band pays for this stay, and the council's prices.
  let body = card('Zone W');
  let text = body.textContent;
  assert.match(text, /Total£9\.56–£21\.16By emissions/);
  assert.match(text, /By emissions band · 2h paidBand 1 \(0–50 g\/km\)£9\.56Band 2 \(51–100 g\/km\)£12\.00Band 3 \(101–150 g\/km\)£15\.00Band 4 \(151–200 g\/km\)£18\.00Band 5 \(over 200 g\/km\)£21\.16/);
  assert.match(text, /PricesXshire parking charges/);
  assert.match(text, /Max stay 4 hours \(council default\), your 2h fits/);
  assert.equal(priceLink(body).href, 'https://x.example/zone-w.pdf', 'the rule’s own link first');
  // A 'from' price: the cheapest band's cost, said so.
  text = card('Zone F').textContent;
  assert.match(text, /Totalfrom £5\.00from £5\.00: the lowest/);
  assert.match(text, /from £5\.00: the lowest rate published for this zone\. The price depends on your car’s emissions, so yours may be higher\./);
  assert.match(text, /PricesYshire parking charges/);
  assert.doesNotMatch(text, /By emissions band/);
  // Borough bands
  text = card('Zone Y').textContent;
  assert.match(text, /By emissions band · 2h paidBand A \(0 g\/km\)£5\.00Band B \(1–100 g\/km\)£6\.00Band C \(101\+ g\/km\)£10\.00/);
  // No prices in the data: the council's note, cut short, and its link.
  body = card('Zone N');
  text = body.textContent;
  assert.match(text, /^[A-Z][a-z]{2} 10amPaidtill 12pmTotalUnknownPrices are set/);
  assert.match(text, /Prices are set street by street \(e\.g\. Agdon Street is £7\.30\/hour, 2h max\)\. Mon–Fri 10am–1pm adds a peak surcharge in most zones, and diesel cars pay more everywhere\.PricesZshire parking charges/);
  assert.doesNotMatch(text, /list of streets for each tariff/, 'shortened to whole sentences');
  assert.equal(priceLink(body).href, 'https://z.example/parking');
});

test('park near here: with no stay chosen, the hourly rate: a range, a "from" price, or unknown', async () => {
  const app = loadApp({ routes: priceRoutes() });
  app.parkNowMinutes = () => 600;
  await openParkNow(app);
  const rows = parkRows(app);
  // x's 4 hour council default max stay; y has none, so nothing ends a stay there.
  assert.match(rows[0], /^2minZone W · West EndNearest: Wren Street · XshireUp to 4h, until 2pm£4\.78–£10\.58\/hrby car emissions$/);
  assert.match(rows[1], /^3minZone N · N zoneNearest: Nook Street · ZshireNo max stay listedPrice unknown$/);
  assert.match(rows[2], /^4minZone Y.*No max stay listed£2\.50–£5\.00\/hrby car emissions$/);
  assert.match(rows[3], /^5minZone F.*No max stay listedfrom £2\.50\/hrby car emissions$/);
  const wren = app.el('park-body').querySelectorAll('.park-amt')[0];
  assert.deepEqual(wren.children.map((c) => c.tagName.toLowerCase()), ['#text', 'wbr', '#text'], 'a range can wrap after its dash');
  assert.deepEqual(parkTags(app), [], 'Y’s £5.00 top is over W’s £4.78');
  assert.match(app.el('park-body').textContent, /Nothing free within a 20 min walk now\./);
});

test('park near here: a place outside every zone says so, and still lists zones in reach', async () => {
  const app = loadApp({ routes: parkRoutes() });
  openPark(app, at(-250));                                // 250 m west of zone A's square
  await app.parkFind();
  assert.equal(app.parkInfo.inZone, false);
  assert.match(app.el('park-body').querySelectorAll('.pk-note')[0].textContent,
    /^The Venue isn’t in a controlled parking zone: most streets nearby have no parking controls\. Watch for yellow lines and signs\.$/);
  assert.ok(parkNames(app).indexOf('Zone A · Alpha') !== -1);
  const zoneA = app.parkResults.filter((r) => r.name === 'Zone A')[0];
  assert.equal(zoneA.inside, false, 'not in the zone, so a walk to its nearest street');
  assert.ok(zoneA.d > 300 && zoneA.refined, 'walked from Alpha Road, 350 m away');
});

// Zones with outlines: A around the place, B 600 m east. Zone A's streets follow its rule except
// two odd ones: Market Row (its own pay-by-phone price) and Short Street (a 1 hour max stay).
const ZONE_RULES = { ...PARK_RULES, rules: { ...PARK_RULES.rules,
  'x:A-short': rule('A', { name: 'Short Street', streets: ['Short Street'], periods: ALL_DAY, price: { perHour: 2 }, maxStay: '1 hour' }) } };
const ZONE_B = { type: 'Feature', properties: { b: 'x', zone: 'B', rule: 'x:B', lx: at(600)[0], ly: D[1] }, geometry: SQUARE_AT(at(600), 0.002) };
const zoneRoutes = () => [
  [/data\/parking\/rules\.json/, () => reply(ZONE_RULES)],
  [/data\/parking\/zones\.geojson/, () => reply({ type: 'FeatureCollection', features: PARK_ZONES.features.concat([ZONE_B]) })],
  [/data\/parking\/x\/streets/, collection([street('Alpha Road', 'x:A', 100), street('Abbey Mews', 'x:A', 50),
    street('Market Row', 'x:A-mkt', 200, { zone: 'A' }), street('Short Street', 'x:A-short', 300, { zone: 'A' }),
    street('Bravo Street', 'x:B', 600)])],
  [/data\/parking\/x\/(kerb|machines)/, collection([])],
  [/directions-matrix\/v1\/mapbox\/walking\//, matrixReply]];

test('park near here: one row per zone, odd streets on their own, the zones framed and drawn', async () => {
  const app = loadApp({ routes: zoneRoutes() });
  app.parkNowMinutes = () => 17 * 60;                 // 5pm
  await openParkNow(app);
  // Alpha Road and Abbey Mews follow zone A's rule: one row. The odd streets keep rows of their own.
  assert.deepEqual(parkNames(app), ['Zone A · Alpha', 'Market Row', 'Short Street', 'Zone B · B zone']);
  const idx = (name) => app.parkResults.findIndex((r) => r.name === name);
  const zoneA = app.parkResults[idx('Zone A')], zoneB = app.parkResults[idx('Zone B')];
  assert.equal(zoneA.kind, 'zone');
  assert.equal(zoneA.lines.length, 2);
  assert.equal(zoneA.street, 'Abbey Mews', 'its nearest street');
  assert.equal(app.parkResults[idx('Market Row')].kind, 'street');
  const rows = parkRows(app);
  assert.match(rows[0], /^1minZone A · AlphaThe Venue is in this zone · XshireUp to 4h, until 9pm£2\.00\/hr$/);
  assert.match(rows[1], /^5minMarket RowZone A · AlphaUp to 4h, until 9pm£3\.00\/hr$/);
  assert.match(rows[2], /^8minShort StreetZone A · AlphaUp to 1h, until 6pm£2\.00\/hr$/, 'its own max stay, not the zone’s');
  assert.match(rows[3], /^10minNearest freeZone B · B zoneNearest: Bravo Street · XshireFree, no time limitFree$/);
  assert.ok(app.el('park-body').querySelectorAll('.park-row')[0].className.includes('park-row--zone'));
  assert.equal(parkFreeJump(app), 'Free parking10 min walk · Zone B · B zone');

  // The map: each listed zone's outline in its row's state, and only the odd streets drawn until a
  // zone is opened.
  const zoneFeats = app.map.getSource('park-zones').def.data.features;
  assert.deepEqual(plain(zoneFeats.map((f) => app.parkResults[f.properties.i].name + ':' + f.properties.state)), ['Zone A:paid', 'Zone B:free']);
  assert.deepEqual(parkZoneLayers(app), ['park-zones-fill', 'park-zones-line']);
  assert.ok(JSON.stringify(app.map.getPaintProperty('park-zones-line', 'line-color')).includes(app.PARKING_PALETTES.light.ctrl));
  const shown = () => plain(app.map.getLayer('park-results-line').filter);
  assert.deepEqual(shown(), ['any', ['==', ['get', 'kind'], 'street'], ['==', ['get', 'i'], -1]]);

  // Fit to every listed zone (A's square around the place, B's 600 m east) and the odd streets.
  const fit = app.map.calls.filter((c) => c.name === 'fitBounds').pop().bounds;
  const near = (a, b) => Math.abs(a - b) < 1e-9;
  assert.ok(near(fit.w, D[0] - 0.001) && near(fit.e, at(600)[0] + 0.002), 'west of zone A to east of zone B');
  assert.ok(near(fit.s, D[1] - 0.002) && near(fit.n, D[1] + 0.002), 'zone B is the taller');
  assert.deepEqual(plain(app.parkResultsBounds()), [fit.w, fit.s, fit.e, fit.n]);

  // A zone row: the map frames that zone, highlights it and colours its streets.
  app.parkShowDetail(idx('Zone A'));
  let move = app.map.calls.pop();
  assert.equal(move.name, 'fitBounds');
  assert.ok(near(move.bounds.w, D[0] - 0.001) && near(move.bounds.e, D[0] + 0.001), 'zone A alone');
  assert.equal(move.options.maxZoom, 17);
  assert.deepEqual(shown(), ['any', ['==', ['get', 'kind'], 'street'], ['==', ['get', 'i'], idx('Zone A')]]);
  assert.deepEqual(plain(app.map.getLayer('park-results-sel').filter), ['all', ['==', ['get', 'i'], idx('Zone A')], ['==', ['get', 'kind'], 'street']]);
  assert.deepEqual(plain(app.map.getPaintProperty('park-zones-fill', 'fill-opacity')), ['case', ['==', ['get', 'i'], idx('Zone A')], 0.16, 0.03]);
  let text = app.el('park-body').textContent;
  assert.match(text, /^Now£2\.00\/hrtill 9pm4h maxleave by 9pmTotal, until 9pm£8\.00Zone A · AlphaThe Venue is in this zone, nearest street (Alpha Road|Abbey Mews)Xshire/);
  assert.match(text, /Controlled Every day, all day/);
  // Its odd streets, nearest first, each opening its own card.
  assert.deepEqual(app.el('park-body').querySelectorAll('.park-sublist')[0].querySelectorAll('.park-name').map((e) => e.textContent),
    ['Market Row', 'Short Street']);
  // Zone B has none.
  app.parkShowDetail(idx('Zone B'));
  text = app.el('park-body').textContent;
  assert.match(text, /^NowFreeZone B · B zone10 min walk to The Venue from Bravo Street \(estimate\)Xshire/);
  assert.doesNotMatch(text, /own rules/);
  app.parkShowList();
  assert.deepEqual(shown(), ['any', ['==', ['get', 'kind'], 'street'], ['==', ['get', 'i'], -1]]);

  // Tapping a zone on the map opens its row; tapping it again leaves the camera alone.
  const tapZone = (i) => app.map.fireLayer('click', 'park-zones-fill', { point: { x: 1, y: 1 }, features: [{ properties: { i } }] });
  tapZone(idx('Zone B'));
  assert.equal(app.parkView, 'detail');
  assert.equal(app.parkSelIdx, idx('Zone B'));
  const moves = app.map.calls.length;
  tapZone(idx('Zone B'));
  assert.equal(app.map.calls.length, moves);
  // A result street drawn over a zone takes the tap.
  app.map.rendered = { 'park-results-casing': [{ properties: { i: idx('Market Row') } }] };
  tapZone(idx('Zone A'));
  assert.equal(app.parkSelIdx, idx('Zone B'));
  app.map.fireLayer('click', 'park-results-casing', { point: { x: 1, y: 1 }, features: [{ properties: { i: idx('Market Row') } }] });
  assert.equal(app.parkSelIdx, idx('Market Row'));
  assert.match(app.el('park-body').textContent, /Market Row5 min walk to The VenueZone A · Alpha · Xshire/);
  assert.equal(app.map.calls.pop().name, 'flyTo', 'an odd street flies to the street, as before');
  app.map.rendered = {};

  // With zone A's card open, a tap on one of its streets, or anywhere in the zone, moves the spot
  // to drive to (and the dot) onto the nearest of its streets, without leaving the card.
  app.parkShowDetail(idx('Zone A'));
  const za = app.parkResults[idx('Zone A')];
  assert.equal(app.parkDest.name, 'Abbey Mews');
  const other = za.names.findIndex((n) => n !== 'Abbey Mews');
  const end = za.lines[other][za.lines[other].length - 1];
  const before = app.map.calls.length;
  app.map.fireLayer('click', 'park-results-casing', { point: { x: 1, y: 1 }, lngLat: { lng: end[0], lat: end[1] + 0.00001 },
    features: [{ properties: { i: idx('Zone A') } }] });
  assert.equal(app.parkSelIdx, idx('Zone A'));
  assert.equal(app.map.calls.length, before, 'the camera stays put');
  assert.equal(app.parkDest.name, za.names[other]);
  assert.ok(app.parkDest.picked);
  assert.ok(Math.abs(app.parkDest.lng - end[0]) < 1e-9 && Math.abs(app.parkDest.lat - end[1]) < 1e-9, 'snapped onto the street');
  assert.deepEqual(plain(app.parkDestMarker.lngLat), [app.parkDest.lng, app.parkDest.lat]);
  assert.match(app.el('park-body').textContent, new RegExp('Drive to ' + za.names[other] + ', the spot you picked'));
  assert.match(app.parkDestBubble.querySelectorAll('.park-dest-app')[2].href,
    new RegExp('ll=' + end[1].toFixed(6).replace('.', '\\.') + ',' + end[0].toFixed(6).replace('.', '\\.')));
  app.map.rendered = {};
  app.map.fireLayer('click', 'park-zones-fill', { point: { x: 1, y: 1 }, lngLat: { lng: D[0], lat: D[1] }, features: [{ properties: { i: idx('Zone A') } }] });
  assert.equal(app.parkSelIdx, idx('Zone A'));
  assert.equal(app.parkDest.name, 'Abbey Mews', 'a tap in the zone goes to its nearest street');
  // Another zone's card starts again from its nearest street.
  app.parkShowDetail(idx('Zone B'));
  assert.equal(app.parkDest.name, 'Bravo Street');
  assert.equal(app.parkDest.picked, false);

  // A theme switch puts the zones back, in the dark shades, still showing the selection.
  app.parkShowDetail(idx('Zone A'));
  app.toggleTheme();
  app.map.finishStyle();
  assert.deepEqual(parkZoneLayers(app), ['park-zones-fill', 'park-zones-line']);
  assert.equal(app.map.layerIds().slice(-3).join(), 'park-results-casing,park-results-line,park-results-sel');
  assert.ok(JSON.stringify(app.map.getPaintProperty('park-zones-line', 'line-color')).includes(app.PARKING_PALETTES.dark.ctrl));
  assert.deepEqual(shown(), ['any', ['==', ['get', 'kind'], 'street'], ['==', ['get', 'i'], idx('Zone A')]]);
  app.rehydrateLayers();                               // twice on one style is harmless
  assert.deepEqual(parkZoneLayers(app), ['park-zones-fill', 'park-zones-line']);
  app.closeParkNear();
  assert.deepEqual(app.map.layerIds(), []);
  assert.equal(app.parkDestMarker.added, false);
  assert.equal(app.parkZoneData, null);
  assert.equal(app.map.getSource('park-zones'), undefined);
});

test('park near here: the list opens nearest first, with the free shortcut, every time', async () => {
  const app = loadApp({ routes: zoneRoutes() });
  app.parkNowMinutes = () => 17 * 60;                 // 5pm
  const open = () => { app.pendingPlace = { name: 'The Venue', lat: D[1], lng: D[0], postcode: 'X1 1AA' }; return app.openParkNear(); };
  await open();
  const first = parkNames(app);
  assert.equal(first[0], 'Zone A · Alpha', 'the zone the place is in, a minute away');
  assert.match(parkFreeJump(app), /^Free parking\d+ min walk · Zone B · B zone$/);
  // The shortcut opens the free zone's card.
  app.el('park-body').querySelectorAll('.park-free-jump')[0].dispatch('click');
  assert.equal(app.parkView, 'detail');
  assert.equal(app.parkResults[app.parkSelIdx].name, 'Zone B');
  app.closeParkNear();
  await open();
  assert.deepEqual(parkNames(app), first, 'the same order for the next look');
});

test('park near here: nothing fits the stay offers to shorten it', async () => {
  const app = loadApp({ routes: parkRoutes([street('Permit Lane', 'x:P', 50)]) });
  openPark(app);
  await app.parkFind();
  assert.match(app.el('park-body').textContent, /No streets within a 20 min walk allow this stay/);
  app.el('park-body').querySelectorAll('.park-primary')[0].dispatch('click');
  assert.equal(app.parkView, 'plan');
});

test('park near here: a late Matrix answer after closing or editing is dropped', async () => {
  for (const leave of ['close', 'edit', 'new place']) {
    const matrix = deferred();
    const app = loadApp({ routes: parkRoutes(null, () => matrix.promise).concat([ISO, NO_STATIONS]) });
    openPark(app);
    app.parkFind();
    await settle();
    assert.equal(app.parkView, 'loading');
    if (leave === 'close') app.closeParkNear();
    else if (leave === 'edit') app.parkShowPlan();
    else app.goToPlace({ ...BIG_BEN });
    matrix.resolve(matrixReply(app.fetched.filter((u) => /directions-matrix/.test(u))[0]));
    await settle();
    assert.equal(app.parkResults.length, 0, leave);
    assert.deepEqual(parkLayers(app), [], leave);
    assert.equal(app.parkView, leave === 'edit' ? 'plan' : null, leave);
    if (leave !== 'edit') {
      assert.equal(app.parkingOn, false, 'the parking layer it turned on goes too');
      assert.equal(app.map.layerIds().filter((id) => id.indexOf('parking-') === 0).length, 0);
      assert.equal(app.el('park-panel').classList.contains('open'), false);
    }
  }
});

test('park near here: results come back after a theme switch and go when it closes', async () => {
  const app = loadApp({ routes: parkRoutes() });
  openPark(app);
  await app.parkFind();
  app.parkShowDetail(0);
  app.toggleTheme();
  assert.deepEqual(app.map.layerIds(), []);
  app.map.finishStyle();
  assert.equal(app.map.layerIds().slice(-3).join(), 'park-results-casing,park-results-line,park-results-sel');
  assert.ok(app.map.getLayer('parking-zones-fill'));
  app.rehydrateLayers();                               // twice on one style is harmless
  assert.deepEqual(parkLayers(app), ['park-results-casing', 'park-results-line', 'park-results-sel']);
  app.closeParkNear();
  assert.deepEqual(app.map.layerIds(), []);
  assert.equal(app.parkData, null);
});

test('parking colours: red only for red routes, pay is sign blue, each theme its own shades', async () => {
  const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
  const css = readFileSync(new URL('../style.css', import.meta.url), 'utf8');
  const app = loadApp({ routes: parkRoutes() });
  const light = plain(app.PARKING_PALETTES.light), dark = plain(app.PARKING_PALETTES.dark);
  assert.deepEqual(plain(app.PARKING_COLORS), light, 'the page starts light');
  assert.equal(light.ctrl, '#1d4ed8', 'pay to park is the P sign blue');
  for (const p of [light, dark]) {
    assert.equal(new Set(Object.values(p)).size, 5, 'five different colours');
    for (const k of ['ctrl', 'free', 'permit', 'unknown']) assert.doesNotMatch(p[k], /^#(e7|dc|ef|f8|b9|7f)/, k + ' is not red');
  }
  // The legend swatches use the same colours, per theme.
  const vars = (sel) => Object.fromEntries([...css.match(new RegExp(sel + ' \\{ (--pk-[^}]*)\\}'))[1]
    .matchAll(/--pk-(\w+): (#[0-9a-f]+)/g)].map((m) => [m[1], m[2]]));
  assert.deepEqual(vars(':root'), dark);
  assert.deepEqual(vars('body\\.light'), light);
  // The Park near here panel has its own key, outside the body it re-renders.
  assert.match(html, /id="park-legend"[^]*>Pay<[^]*>Free<[^]*>Permit<[^]*>Check signs<[^]*>Red route<[^]*id="park-body"/);   // short, to fit one line on a phone
  app.toggleTheme();
  assert.deepEqual(plain(app.PARKING_COLORS), dark);
  assert.equal(app.PARK_STATE_COLORS.paid, dark.ctrl, 'Park near here follows the theme too');
  assert.equal(app.PARK_SEG_COLORS.permit, dark.permit);
  app.toggleTheme();
  assert.equal(app.PARK_STATE_COLORS.paid, light.ctrl);
});

test('park near here: result streets stand out over a dimmed parking layer, and rows match their lines', async () => {
  const app = loadApp({ routes: parkRoutes() });
  openPark(app);
  await app.parkFind();
  const opacity = () => [app.map.getPaintProperty('parking-streets', 'line-opacity'), app.map.getPaintProperty('parking-zones-line', 'line-opacity')];
  assert.ok(app.parkResults.length);
  assert.deepEqual(opacity(), [0.3, 0.35], 'dimmed under the results');
  const lineColor = () => JSON.stringify(app.map.getPaintProperty('park-results-line', 'line-color'));
  assert.ok(lineColor().includes(app.PARKING_PALETTES.light.ctrl));
  // Each row's edge is its line's colour: a class per state, coloured by style.css.
  const rows = app.el('park-body').querySelectorAll('.park-row');
  assert.equal(rows.length, app.parkResults.length);
  for (const row of rows) assert.match(row.className, /park-row--line park-row--(free|paid|unknown)/);
  // A theme switch puts it all back with the dark shades, still dimmed.
  app.toggleTheme();
  app.map.finishStyle();
  assert.deepEqual(opacity(), [0.3, 0.35]);
  assert.ok(lineColor().includes(app.PARKING_PALETTES.dark.ctrl));
  // Once the results go, the layer is back to full strength.
  app.clearParkResults();
  assert.deepEqual(opacity(), [0.85, 0.8]);
  app.closeParkNear();
});

test('park near here: the parking layer, if it was on, is handed back as it was', async () => {
  const app = loadApp({ routes: parkRoutes() });
  app.toggleParking(true);
  await settle();
  const before = plain(app.parkingWhen);
  openPark(app);
  assert.equal(app.el('parking-panel').classList.contains('open'), false, 'the panels share a spot');
  await app.parkFind();
  assert.equal(app.parkingNow, false, 'coloured for the arrival');
  assert.equal(app.parkingWhen.minutes, 600);
  app.closeParkNear();
  assert.equal(app.parkingOn, true);
  assert.equal(app.parkingNow, true);
  assert.deepEqual(plain(app.parkingWhen), before);
  assert.equal(app.el('parking-panel').classList.contains('open'), false, 'it was shut, so it stays shut');
  assert.ok(app.map.getLayer('parking-zones-fill'));
  assert.deepEqual(parkLayers(app), []);
  // With the parking panel open (the day and time), it comes back open.
  app.el('layers-when').dispatch('click');
  assert.ok(app.el('parking-panel').classList.contains('open'));
  openPark(app);
  assert.equal(app.el('parking-panel').classList.contains('open'), false);
  app.closeParkNear();
  assert.ok(app.el('parking-panel').classList.contains('open'));
  // Switching parking off with the view open turns both off.
  openPark(app);
  await app.parkFind();
  app.toggleParking(false);
  assert.equal(app.parkPlace, null);
  assert.deepEqual(app.map.layerIds(), []);
});

// --- Congestion Charge ---------------------------------------------------------------------
const CCZ_ZONE = JSON.parse(readFileSync(new URL('../data/ccz.geojson', import.meta.url), 'utf8'));
const CCZ_HOLIDAYS = JSON.parse(readFileSync(new URL('../data/bank-holidays.json', import.meta.url), 'utf8'));
const CCZ = [
  [/data\/ccz\.geojson/, () => reply(CCZ_ZONE)],
  [/data\/bank-holidays\.json/, () => reply(CCZ_HOLIDAYS)]
];
const FRI_3PM = Date.UTC(2026, 10, 20, 15, 0);                  // Friday 20 Nov 2026, GMT
const cczLayers = (app) => app.map.layerIds().filter((id) => id.indexOf('ccz-') === 0);
const chipText = (app) => app.el('ccz-chip-status').textContent;
// Each custom map control's button, by id, in the order they were added (the stand-in
// NavigationControl and AttributionControl have no onAdd).
const controlButtons = (app) => app.map.controls.filter((c) => typeof c.control.onAdd === 'function')
  .map((c) => ({ id: c.control.onAdd(app.map).children[0].id, position: c.position }));

// The Layers sheet's switch for the charge zone (the sheet saves what it switches).
const cczSwitch = (app) => app.el('layers-ccz');
const moveTo = (app, lng, lat, zoom) => {
  app.map.center = { lng, lat };
  if (zoom !== undefined) app.map.zoom = zoom;
  app.map.fire('moveend');
};

test('layers: parking and the charge zone are on from the start, coloured for now', async () => {
  const app = bootApp({ routes: [...parkRoutes(), ...CCZ], now: FRI_3PM });
  assert.equal(app.parkingOn, true);
  assert.equal(app.cczOn, true);
  await settle();
  assert.ok(app.map.getLayer('parking-zones-fill'));
  assert.deepEqual(cczLayers(app), ['ccz-fill', 'ccz-line', 'ccz-label']);
  assert.equal(app.el('parking-panel').classList.contains('open'), false, 'no panel: the map is the answer');
  assert.equal(app.el('layers-parking').getAttribute('aria-checked'), 'true');
  assert.equal(app.el('layers-ccz').getAttribute('aria-checked'), 'true');
  assert.equal(app.el('layers-parking-sub').textContent, 'Coloured for now');
  assert.equal(app.el('layers-ccz-sub').textContent, 'Charging now · until 6pm');
  assert.equal(app.el('ccz-chip').classList.contains('open'), false, 'no sign until a place in the zone is picked');
  assert.equal(app.storage.has('freepark:layers'), false, 'nothing saved until the sheet is used');
});

test('guide: the sign shows its name, folds into the P, and a tap on it opens the guide', async () => {
  const app = loadApp({ routes: [] });
  const brand = app.el('brand'), guide = app.el('guide');
  brand.classList.add('is-open');   // as the page starts
  app.openLayers();
  assert.equal(brand.classList.contains('is-seen'), false, 'the ? is yellow until the guide is opened');
  brand.dispatch('click');
  assert.ok(guide.classList.contains('open'));
  assert.ok(brand.classList.contains('is-seen'), 'then grey');
  assert.equal(app.storage.get('freepark:guideSeen'), '1');
  assert.ok(loadApp({ routes: [], storage: { 'freepark:guideSeen': '1' } }).el('brand').classList.contains('is-seen'), 'and stays grey next visit');
  assert.equal(brand.classList.contains('is-open'), false, 'opening the guide folds the sign');
  assert.equal(app.el('layers-panel').classList.contains('open'), false, 'and shuts the layers sheet');
  assert.equal(app.guideStep, 0);
  assert.equal(app.el('guide-back').hidden, true);
  app.el('guide-next').dispatch('click');
  app.el('guide-next').dispatch('click');
  app.el('guide-next').dispatch('click');
  assert.equal(app.guideStep, 3);
  assert.equal(app.el('guide-next').textContent, 'Done');
  assert.equal(app.el('guide-back').hidden, false);
  app.el('guide-back').dispatch('click');
  assert.equal(app.guideStep, 2);
  app.el('guide-next').dispatch('click');
  app.el('guide-next').dispatch('click');   // Done
  assert.equal(guide.classList.contains('open'), false);
  // Again: it starts from the first card, and Escape and the arrow keys work.
  brand.dispatch('click');
  assert.equal(app.guideStep, 0);
  const key = (k) => app.document.listeners.keydown.forEach((l) => l.fn({ key: k, preventDefault() {} }));
  key('ArrowRight');
  assert.equal(app.guideStep, 1);
  key('ArrowLeft'); key('ArrowLeft');
  assert.equal(app.guideStep, 0, 'never before the first card');
  key('Escape');
  assert.equal(guide.classList.contains('open'), false);
  // Picking a place folds the sign straight away (the charge sign may go beside it).
  brand.classList.add('is-open');
  app.goToPlace({ name: 'Bank', lng: -0.0886, lat: 51.5133 });
  assert.equal(brand.classList.contains('is-open'), false);
});

test('layers: the sheet opens from its button, its switches turn the layers off, and that is remembered', async () => {
  const app = bootApp({ routes: [...parkRoutes(), ...CCZ], now: FRI_3PM });
  await settle();
  app.el('layers-fab').dispatch('click');
  assert.ok(app.el('layers-panel').classList.contains('open'));
  assert.equal(app.el('layers-fab').getAttribute('aria-expanded'), 'true');
  app.el('layers-parking').dispatch('click');
  assert.equal(app.parkingOn, false);
  assert.equal(app.map.getLayer('parking-zones-fill'), undefined);
  assert.ok(app.el('layers-panel').classList.contains('is-parking-off'), 'its key and time link go');
  assert.equal(app.el('layers-parking-sub').textContent, 'Off');
  cczSwitch(app).dispatch('click');
  assert.equal(app.cczOn, false);
  assert.deepEqual(cczLayers(app), []);
  assert.equal(app.el('ccz-chip').classList.contains('open'), false);
  assert.deepEqual(JSON.parse(app.storage.get('freepark:layers')), { parking: false, ccz: false });
  app.map.fire('click', { point: { x: 1, y: 1 }, lngLat: { lng: 0, lat: 0 } });   // a tap on the map closes it
  assert.equal(app.el('layers-panel').classList.contains('open'), false);
  assert.equal(app.el('layers-fab').getAttribute('aria-expanded'), 'false');
  // Next time: as left.
  const again = bootApp({ routes: [...parkRoutes(), ...CCZ], now: FRI_3PM, storage: { 'freepark:layers': app.storage.get('freepark:layers') } });
  assert.equal(again.parkingOn, false);
  assert.equal(again.cczOn, false);
  assert.deepEqual(again.fetched.filter((u) => /\/data\//.test(u)), [], 'nothing to fetch for layers that are off');
});

test('layers: Change day and time opens the parking panel; closing it leaves the layer on', async () => {
  const app = bootApp({ routes: [...parkRoutes(), ...CCZ], now: FRI_3PM });
  await settle();
  app.openLayers();
  app.el('layers-when').dispatch('click');
  assert.equal(app.el('layers-panel').classList.contains('open'), false);
  assert.ok(app.el('parking-panel').classList.contains('open'));
  app.parkingDay.value = '6';                                    // Saturday
  app.parkingDay.dispatch('change');
  assert.match(app.el('layers-parking-sub').textContent, /^Coloured for Sat /);
  app.closeParkingCard();
  assert.equal(app.el('parking-panel').classList.contains('open'), false);
  assert.equal(app.parkingOn, true);
  assert.ok(app.map.getLayer('parking-zones-fill'));
});

test('congestion charge sign: shows for a picked place in the zone, not for panning over it or with Park near here', async () => {
  const app = loadApp({ routes: CCZ, now: FRI_3PM });
  app.toggleCcz(true);
  await settle();
  assert.equal(app.el('ccz-chip').classList.contains('open'), false, 'the map is over the zone, but nothing is picked');
  app.goToPlace({ name: 'Bank', lng: -0.0886, lat: 51.5133, postcode: null });
  await settle();
  assert.ok(app.el('ccz-chip').classList.contains('open'));
  assert.equal(chipText(app), 'Congestion Charge applies until 6pm');
  assert.ok(app.el('ccz-chip').classList.contains('is-charging'));
  app.goToPlace({ name: 'Wandsworth', lng: -0.19, lat: 51.46, postcode: null });
  await settle();
  assert.equal(app.el('ccz-chip').classList.contains('open'), false, 'a place outside the zone');
  app.goToPlace({ name: 'Bank', lng: -0.0886, lat: 51.5133, postcode: 'EC2R 8AH' });
  await settle();
  assert.ok(app.el('ccz-chip').classList.contains('open'));
  app.parkPlace = { name: 'Bank', lat: 51.5133, lng: -0.0886 };   // Park near here: its banner says it
  app.cczSyncChip();
  assert.equal(app.el('ccz-chip').classList.contains('open'), false);
  app.parkPlace = null;
  app.cczSyncChip();
  app.closePostcodeChip();
  assert.equal(app.el('ccz-chip').classList.contains('open'), false, 'the place has gone');
  app.goToPlace({ name: 'Bank', lng: -0.0886, lat: 51.5133, postcode: null });
  await settle();
  app.toggleCcz(false);
  assert.equal(app.el('ccz-chip').classList.contains('open'), false);
  assert.equal(app.intervals.size, 0, 'the minute timer stops');
});

test('congestion charge: switched on in the sheet away from the zone, it frames the zone; over it, the view stays', async () => {
  const app = loadApp({ routes: CCZ, now: FRI_3PM, mobile: true });
  const fits = () => app.map.calls.filter((c) => c.name === 'fitBounds');
  cczSwitch(app).dispatch('click');                              // at Westminster
  await settle();
  assert.equal(app.cczOn, true);
  assert.equal(fits().length, 0);
  cczSwitch(app).dispatch('click');                              // off
  moveTo(app, -0.1, 51.37);                                      // Croydon
  app.openLayers();
  cczSwitch(app).dispatch('click');
  await settle();
  assert.equal(fits().length, 1);
  assert.equal(app.el('layers-panel').classList.contains('open'), false, 'the sheet steps aside for the zone');
  cczSwitch(app).dispatch('click');                              // off before it loads again: nothing moves
  cczSwitch(app).dispatch('click');
  cczSwitch(app).dispatch('click');
  await settle();
  assert.equal(fits().length, 1);
});

test('parking: below street level a tap opens the zone card and never moves the map', async () => {
  const app = loadApp({ routes: parkRoutes() });
  app.toggleParking(true);
  await settle();
  app.map.zoom = 12;
  const zone = app.parkingData.zones.features.find((f) => !f.properties.outline);
  app.map.rendered = { 'parking-zones-fill': [zone] };
  const moves = app.map.calls.length;
  app.map.fire('click', { point: { x: 1, y: 1 }, lngLat: { lng: -0.1, lat: 51.5 } });
  assert.equal(app.map.calls.length, moves, 'no flyTo');
  assert.equal(app.parkingSel.kind, 'zone');
  assert.equal(app.parkingSel.zone, zone.properties.zone);
  assert.ok(app.el('parking-panel').classList.contains('open'));
  // With the Layers sheet open, the tap only closes it.
  app.closeParkingCard();
  app.openLayers();
  app.map.fire('click', { point: { x: 1, y: 1 }, lngLat: { lng: -0.1, lat: 51.5 } });
  assert.equal(app.parkingSel, null);
  assert.equal(app.el('layers-panel').classList.contains('open'), false);
});

test('congestion charge chip: free in the evening, and it moves on every minute', async () => {
  const app = loadApp({ routes: CCZ, now: Date.UTC(2026, 10, 20, 20, 0) });   // Fri 8pm
  app.toggleCcz(true);
  await settle();
  assert.equal(chipText(app), 'No Congestion Charge until 12pm tomorrow');
  assert.equal(app.el('ccz-chip').classList.contains('is-charging'), false);
  assert.deepEqual([...app.intervals.values()].map((t) => t.ms), [60000]);
  app.setNow(Date.UTC(2026, 10, 21, 12, 0));                                   // Sat noon
  app.runIntervals();
  assert.equal(chipText(app), 'Congestion Charge applies until 6pm');
  assert.ok(app.el('ccz-chip').classList.contains('is-charging'));
  app.setNow(Date.UTC(2026, 10, 22, 18, 30));                                  // Sun 6:30pm
  app.runIntervals();
  assert.equal(chipText(app), 'No Congestion Charge until 7am tomorrow');
});

test('congestion charge chip: bank holidays come with the zone and give weekend hours', async () => {
  const app = loadApp({ routes: CCZ, now: Date.UTC(2026, 7, 31, 9, 0) });     // 10am BST, Mon 31 Aug
  app.toggleCcz(true);
  assert.equal(chipText(app), 'Congestion Charge applies until 6pm', 'before the list arrives: an ordinary Monday');
  await settle();
  assert.equal(chipText(app), 'No Congestion Charge until 12pm');
});

test('congestion charge: without the zone file the chip says so, and a second try loads it', async () => {
  let ok = false;
  const app = loadApp({ now: FRI_3PM, routes: [
    [/data\/ccz\.geojson/, () => (ok ? reply(CCZ_ZONE) : reply({}, 500))], CCZ[1]] });
  app.toggleCcz(true);
  await settle();
  assert.match(app.el('layers-ccz-sub').textContent, /^Couldn’t load the zone/);
  assert.deepEqual(cczLayers(app), []);
  app.toggleCcz(false);
  ok = true;
  app.toggleCcz(true);
  await settle();
  assert.equal(chipText(app), 'Congestion Charge applies until 6pm');
  assert.deepEqual(cczLayers(app), ['ccz-fill', 'ccz-line', 'ccz-label']);
});

test('congestion charge: the zone comes back after a theme change, in the new theme’s colours', async () => {
  const app = loadApp({ routes: CCZ, now: FRI_3PM });
  app.toggleCcz(true);
  await settle();
  app.toggleTheme();
  assert.deepEqual(cczLayers(app), [], 'the old style took them');
  app.map.finishStyle();
  assert.deepEqual(cczLayers(app), ['ccz-fill', 'ccz-line', 'ccz-label']);
  assert.equal(app.map.getPaintProperty('ccz-line', 'line-color'), app.CCZ_PALETTES.dark.line);
  assert.equal(app.map.getPaintProperty('ccz-fill', 'fill-color'), app.CCZ_PALETTES.dark.fill);
  app.rehydrateLayers();                                        // safe to run twice
  assert.deepEqual(cczLayers(app), ['ccz-fill', 'ccz-line', 'ccz-label']);
  app.toggleTheme();
  app.map.finishStyle();
  assert.equal(app.map.getPaintProperty('ccz-line', 'line-color'), app.CCZ_PALETTES.light.line);
  // Off, it stays off through a style change.
  app.toggleCcz(false);
  app.toggleTheme();
  app.map.finishStyle();
  assert.deepEqual(cczLayers(app), []);
});

test('congestion charge: picking a place in the zone turns it on; outside it doesn’t', async () => {
  const inside = loadApp({ routes: [ISO, NO_STATIONS, ...CCZ], now: FRI_3PM });
  inside.goToPlace({ lng: -0.1281, lat: 51.5080, name: 'Trafalgar Square', address: '', postcode: null });
  await settle();
  assert.equal(inside.cczOn, true);
  assert.ok(inside.el('ccz-chip').classList.contains('open'));
  assert.deepEqual(cczLayers(inside), ['ccz-fill', 'ccz-line', 'ccz-label']);

  const outside = loadApp({ routes: [ISO, NO_STATIONS, ...CCZ], now: FRI_3PM });
  outside.goToPlace({ lng: -0.1426, lat: 51.5392, name: 'Camden Town', address: '', postcode: null });
  await settle();
  assert.equal(outside.cczOn, false);
  assert.deepEqual(cczLayers(outside), []);
});

test('congestion charge: only the newest pick counts while the zone loads', async () => {
  const zone = deferred();
  const app = loadApp({ now: FRI_3PM, routes: [ISO, NO_STATIONS, [/data\/ccz\.geojson/, () => zone.promise], CCZ[1]] });
  app.goToPlace({ lng: -0.1281, lat: 51.5080, name: 'Trafalgar Square', address: '', postcode: null });
  await settle();
  app.goToPlace({ lng: -0.1426, lat: 51.5392, name: 'Camden Town', address: '', postcode: null });
  zone.resolve(reply(CCZ_ZONE));
  await settle();
  assert.equal(app.cczOn, false);
});

test('congestion charge: a postcode in the zone turns it on once its lookup has answered', async () => {
  const app = loadApp({ now: FRI_3PM, routes: [...CCZ, AT_POSTCODE(51.51175, -0.124)] });
  app.goToPostcode('WC2E 9DD');
  assert.equal(app.fetched.filter((u) => /ccz\.geojson/.test(u)).length, 0, 'no coordinates yet');
  await settle();
  assert.equal(app.cczOn, true);
});

test('congestion charge chip: under the sheets and the search screen, clear of the corner buttons on mobile', () => {
  const css = readFileSync(new URL('../style.css', import.meta.url), 'utf8');
  const block = (re) => css.match(re)[1];
  const z = (sel) => Number(block(new RegExp('\\n  ' + sel + ' \\{([^}]*)\\}')).match(/z-index: (\d+)/)[1]);
  assert.ok(z('\\.ccz-chip') < z('\\.fuel-panel'), 'under the fuel / parking / park sheets');
  assert.ok(z('\\.ccz-chip') < z('\\.travel-card, \\.postcode-chip'), 'under the place and travel cards');
  assert.ok(z('\\.ccz-chip') < z('\\.search-overlay'), 'under the search screen');
  // On a phone: in the top row, right of the 32px P square (12–44px), the same height as it; in the
  // travel view, right of the search button and the P (12–100px).
  assert.match(css, /\.ccz-chip, body\[data-state="travel"\] \.ccz-chip \{\s*top: 12px; left: 52px;[^}]*height: 32px;/);
  assert.match(css, /body\[data-state="travel"\] \.ccz-chip \{ left: 108px;/);
});

// --- Park near here and the Congestion Charge ------------------------------------------------
// A place by Liverpool Street, inside the charge zone, whose edge is 400–500 m east of it. Zone A
// is around the place; Inner Lane (zone B, free) is inside the charge zone too. Outside it: Permit
// Close (permit holders only), Unknown Way (hours unknown), Outer Street (zone O, paid) and, too
// far to walk, Far Parade.
const C = [-0.0790, 51.5150];
const C_LNG = 1 / (111320 * Math.cos(C[1] * Math.PI / 180));
const cAt = (east, north = 0) => [C[0] + east * C_LNG, C[1] + north * M_LAT];
const cStreet = (name, rule, east) => ({ type: 'Feature', properties: { name, zone: rule.split(':')[1], rule, cls: 4 },
  geometry: { type: 'LineString', coordinates: [cAt(east, -40), cAt(east, 40)] } });
const CCZ_RULES = { ...PARK_RULES, rules: { ...PARK_RULES.rules,
  'x:O': rule('O', { name: 'Outer', periods: ALL_DAY, price: { perHour: 3 } }) } };
const CCZ_STREETS = [cStreet('Alpha Road', 'x:A', 100), cStreet('Inner Lane', 'x:B', 300), cStreet('Permit Close', 'x:P', 600),
  cStreet('Unknown Way', 'x:U', 650), cStreet('Outer Street', 'x:O', 700), cStreet('Far Parade', 'x:O', 2600)];
const C_WALK_SECS = { 300: 240, 650: 480, 700: 660 };
function cczMatrixReply(url) {
  const coords = url.split('/walking/')[1].split('?')[0].split(';').map((c) => c.split(',').map(Number));
  return reply({ code: 'Ok', durations: [coords.map((c, i) => (i === 0 ? 0 : C_WALK_SECS[Math.round((c[0] - C[0]) / C_LNG / 50) * 50]))] });
}
const cczParkRoutes = (streets) => [...CCZ,
  [/data\/parking\/rules\.json/, () => reply(CCZ_RULES)],
  [/data\/parking\/zones\.geojson/, () => reply({ type: 'FeatureCollection', features: [
    { type: 'Feature', properties: { b: 'x', zone: 'A', rule: 'x:A', lx: C[0], ly: C[1] }, geometry: SQUARE_AT(C, 0.001) }] })],
  [/data\/parking\/x\/streets/, collection(streets || CCZ_STREETS)],
  [/data\/parking\/x\/(kerb|machines)/, collection([])],
  [/directions-matrix\/v1\/mapbox\/walking\//, cczMatrixReply]];
const cczBody = (app) => app.el('park-body');
const cczBanner = (app) => cczBody(app).querySelectorAll('.park-ccz')[0];
const cczQuiet = (app) => cczBody(app).querySelectorAll('.park-ccz-quiet').map((e) => e.textContent);
const cczTip = (app) => cczBody(app).querySelectorAll('.park-ccz-tip')[0];
const cczOutsideRows = (app) => cczBody(app).querySelectorAll('.park-ccz-list').flatMap((l) => l.querySelectorAll('.park-row'));
function openCczPark(app, plan, where) {
  const c = where || C;
  app.pendingPlace = { name: 'The Office', lat: c[1], lng: c[0] };
  const found = app.openParkNear();
  app.parkSort = 'nearest';     // the list opens on Cheapest; these tests read it nearest first
  if (!plan) return found;
  Object.assign(app.parkPlan, plan);
  return app.parkFind();
}

test('park near here, congestion charge: in charging hours, the charge, a tip and parking just outside', async () => {
  const app = loadApp({ routes: cczParkRoutes(), now: FRI_3PM });
  await openCczPark(app);
  assert.equal(app.parkView, 'results');
  // Under the header: the charge for driving in now, said honestly with no stay chosen.
  assert.match(cczBody(app).textContent, /^Now · any lengthChange\+ £18 Congestion Charge today/);
  const banner = cczBanner(app);
  assert.equal(banner.querySelectorAll('.park-ccz-main')[0].textContent, '+ £18 Congestion Charge today');
  assert.equal(banner.querySelectorAll('.park-ccz-why')[0].textContent,
    'For driving in now, in charging hours (until 6pm). Leaving in another day’s charging hours costs £18 more.');
  // The tip: a later arrival only, since with no stay you'd still leave in charging hours.
  const tip = cczTip(app);
  assert.equal(tip.tagName, 'BUTTON');
  assert.equal(tip.textContent, 'Arrive after 6pm and it’s freeIf you leave before 12pm tomorrow. Tap to see parking for 6:00pm');
  // Parking just outside, above the list: Outer Street, not the nearer permit-only or unreadable streets.
  const out = cczOutsideRows(app);
  assert.equal(out.length, 1);
  assert.match(out[0].textContent, /^11minOutside the charge zone · 11 min walk · saves £18Zone O · OuterNearest: Outer Street · Xshire/);
  assert.match(out[0].className, /park-row--ccz/);
  const kids = cczBody(app).children.map((c) => c.className);
  assert.ok(kids.indexOf('park-list park-ccz-list') < kids.indexOf('park-list'), 'above the list');
  const listed = cczBody(app).children.filter((c) => c.className === 'park-list')[0].querySelectorAll('.park-name').map((e) => e.textContent);
  assert.deepEqual(listed, ['Zone A · Alpha', 'Zone B · B zone', 'Zone O · Outer', 'Zone U · U zone'], 'the list is as before');
  const r = app.parkResults.find((x) => x.outside);
  assert.equal(r.street, 'Outer Street');
  assert.equal(r.inside, false);
  assert.equal(app.ccInZone(r.point[0], r.point[1]), false);
  // One Matrix call: the place, the list's three and the outside candidate.
  const matrix = app.fetched.filter((u) => /directions-matrix/.test(u));
  assert.equal(matrix.length, 1);
  assert.equal(matrix[0].split('?')[0].split(';').length, 5);
  assert.equal(r.refined, true);

  // On the map: its street, always shown like an odd street; no outline for its zone.
  const i = app.parkResults.indexOf(r);
  const feats = () => app.map.getSource('park-results').def.data.features.filter((f) => f.properties.i === i);
  assert.deepEqual(plain(feats().map((f) => f.properties)), [{ i, state: 'paid', kind: 'street' }]);
  assert.equal(app.map.getSource('park-zones').def.data.features.filter((f) => f.properties.i === i).length, 0);
  const fit = app.map.calls.filter((c) => c.name === 'fitBounds').pop().bounds;
  assert.ok(fit.e >= r.point[0], 'the results frame it too');

  // Tapping it: its card, and the map frames the walk.
  out[0].dispatch('click');
  assert.equal(app.parkView, 'detail');
  assert.equal(app.parkSelIdx, i);
  const card = cczBody(app).textContent;
  assert.match(card, /Zone O · Outer11 min walk to The Office from Outer StreetXshire · drive there with the bubble on the mapOutside the Congestion Charge zone: saves £18 today/);
  assert.doesNotMatch(card, /own rules/);
  const move = app.map.calls.pop();
  assert.equal(move.name, 'fitBounds');
  assert.ok(move.bounds.w <= C[0] && move.bounds.e >= r.point[0], 'from the place to the street');
  assert.deepEqual(plain(app.map.getLayer('park-results-sel').filter), ['all', ['==', ['get', 'i'], i], ['==', ['get', 'kind'], 'street']]);

  // A theme change puts it all back.
  app.toggleTheme();
  app.map.finishStyle();
  assert.equal(feats().length, 1);
  app.rehydrateLayers();
  assert.equal(feats().length, 1);
  app.parkShowList();
  assert.equal(cczOutsideRows(app).length, 1);
  app.closeParkNear();
  assert.deepEqual(app.map.layerIds().filter((id) => id.indexOf('park') === 0), []);
});

test('park near here, congestion charge: free hours, an uncharged stay, and a place outside the zone', async () => {
  // Friday 7pm, no stay: free to drive in, and says until when.
  let app = loadApp({ routes: cczParkRoutes(), now: Date.UTC(2026, 10, 20, 19, 0) });
  await openCczPark(app);
  assert.equal(cczBanner(app), undefined);
  assert.equal(cczTip(app), undefined);
  assert.equal(cczOutsideRows(app).length, 0);
  assert.deepEqual(cczQuiet(app), ['In the Congestion Charge zone · no charge if you leave before 12pm tomorrow']);
  assert.equal(app.parkResults.filter((r) => r.outside).length, 0);
  // Saturday 1pm for 2 hours: charged, on weekend hours.
  await openCczPark(app, { dayIdx: 1, minutes: 13 * 60, stay: 120, now: false });
  assert.equal(cczBanner(app).querySelectorAll('.park-ccz-main')[0].textContent, '+ £18 Congestion Charge tomorrow');
  assert.equal(cczBanner(app).querySelectorAll('.park-ccz-why')[0].textContent, 'Arriving and leaving in charging hours (12–6pm).');
  assert.equal(cczOutsideRows(app).length, 1);
  // Friday 7pm for 2 hours: nothing to pay.
  await openCczPark(app, { dayIdx: 0, minutes: 19 * 60, stay: 120, now: false });
  assert.deepEqual(cczQuiet(app), ['In the Congestion Charge zone · no charge for this trip']);
  assert.equal(cczBanner(app), undefined);

  // Charged, but nothing outside within the walk: no row.
  app = loadApp({ routes: cczParkRoutes(CCZ_STREETS.filter((f) => f.properties.name !== 'Outer Street')), now: FRI_3PM });
  await openCczPark(app);
  assert.ok(cczBanner(app));
  assert.equal(cczOutsideRows(app).length, 0);
  assert.equal(app.parkResults.filter((r) => r.outside).length, 0);

  // A place outside the zone, in charging hours: nothing about the charge.
  app = loadApp({ routes: cczParkRoutes(), now: FRI_3PM });
  await openCczPark(app, null, cAt(900));
  assert.equal(cczBanner(app), undefined);
  assert.deepEqual(cczQuiet(app), []);
  assert.equal(app.parkInfo.ccz, null);

  // Without the zone file the list works as before.
  app = loadApp({ routes: cczParkRoutes().slice(2), now: FRI_3PM });
  await openCczPark(app);
  assert.equal(app.parkView, 'results');
  assert.equal(app.parkInfo.ccz, null);
  assert.equal(cczBanner(app), undefined);
});

test('park near here, congestion charge: the zone outline shows with the results, chip and C button untouched', async () => {
  const app = loadApp({ routes: cczParkRoutes(), now: FRI_3PM });
  await openCczPark(app);
  await settle();
  assert.equal(app.cczOn, false, 'the C button stays off');
  assert.equal(app.el('ccz-chip').classList.contains('open'), false);
  assert.ok(app.map.getLayer('ccz-line'), 'the outline is drawn');
  assert.ok(app.map.getLayer('ccz-fill'));
  app.closeParkNear();
  assert.equal(app.map.getLayer('ccz-line'), undefined, 'closing takes it away');
  // Outside the zone but with listed streets inside it: the outline shows. Far away: it doesn't.
  await openCczPark(app, null, cAt(900));
  await settle();
  assert.ok(app.parkResults.some((r) => app.ccInZone(r.point[0], r.point[1])));
  assert.ok(app.map.getLayer('ccz-line'));
  await openCczPark(app, null, cAt(8000));
  await settle();
  assert.equal(app.map.getLayer('ccz-line'), undefined);
  // With the C button on, closing keeps it.
  await openCczPark(app);
  await settle();
  app.toggleCcz(true);
  await settle();
  app.closeParkNear();
  assert.ok(app.map.getLayer('ccz-line'));
});

test('park near here, congestion charge: the tip moves the arrival, keeps the stay and looks again', async () => {
  const app = loadApp({ routes: cczParkRoutes(), now: FRI_3PM });
  await openCczPark(app, { dayIdx: 0, minutes: 15 * 60, stay: 120, now: false });
  assert.match(cczBody(app).textContent, /^Fri 3:00pm · 2hChange\+ £18 Congestion Charge today/);
  assert.equal(cczBanner(app).querySelectorAll('.park-ccz-why')[0].textContent, 'Arriving and leaving in charging hours (7am–6pm).');
  const tip = cczTip(app);
  assert.equal(tip.textContent, 'Arrive after 6pm and it’s freeTap to see parking for 6:00pm');
  assert.equal(tip.getAttribute('aria-label'), 'Arrive after 6pm and it’s free. Tap to see parking for 6:00pm');
  const seq = app.parkSeq;
  tip.dispatch('click');
  assert.equal(app.parkView, 'loading', 'the same search as Find parking');
  assert.ok(app.parkSeq > seq, 'a new lookup: an older one is dropped');
  assert.deepEqual(plain(app.parkPlan), { dayIdx: 0, minutes: 18 * 60, stay: 120, now: false });
  await settle();
  assert.equal(app.parkView, 'results');
  assert.match(cczBody(app).textContent, /^Fri 6:00pm · 2hChange/);
  assert.deepEqual(cczQuiet(app), ['In the Congestion Charge zone · no charge for this trip']);
  assert.equal(cczTip(app), undefined);
  assert.equal(cczOutsideRows(app).length, 0);
  assert.equal(app.parkingWhen.minutes, 18 * 60, 'the parking layer follows the new arrival');

  // A late answer for the old plan doesn't win over the tip's.
  const slow = loadApp({ routes: cczParkRoutes(), now: FRI_3PM });
  await openCczPark(slow, { dayIdx: 0, minutes: 15 * 60, stay: 120, now: false });
  cczTip(slow).dispatch('click');
  slow.parkShowPlan();
  await settle();
  assert.equal(slow.parkView, 'plan');
});

test('park near here, congestion charge: the tip never offers a time that has gone', async () => {
  // Friday 8am for an hour is charged. Leaving before 7am means arriving at 5:55am.
  const plan = { dayIdx: 0, minutes: 8 * 60, stay: 60, now: false };
  let app = loadApp({ routes: cczParkRoutes(), now: Date.UTC(2026, 10, 20, 5, 0) });   // 5am: still ahead
  await openCczPark(app, plan);
  assert.equal(cczTip(app).querySelectorAll('.park-ccz-tip-main')[0].textContent, 'Leave before 7am and it’s free');
  cczTip(app).dispatch('click');
  assert.equal(app.parkPlan.minutes, 5 * 60 + 55);
  await settle();
  assert.match(cczBody(app).textContent, /^Fri 5:55am · 1hChange/);
  assert.deepEqual(cczQuiet(app), ['In the Congestion Charge zone · no charge for this trip']);
  app = loadApp({ routes: cczParkRoutes(), now: Date.UTC(2026, 10, 20, 6, 30) });         // 6:30am: gone
  await openCczPark(app, plan);
  assert.equal(cczTip(app).querySelectorAll('.park-ccz-tip-main')[0].textContent, 'Arrive after 6pm and it’s free');
});

/* --- Locate me --- */
const HERE = { lat: 51.4851, lng: -0.1953 };                     // inside SQUARE, off its centre
const geo = (answer) => ({ geolocation: { calls: 0, getCurrentPosition(ok, fail, opts) {
  this.calls++; this.opts = opts;
  if (answer.code) fail(answer); else ok({ coords: { latitude: answer.lat, longitude: answer.lng, accuracy: 20 } });
} } });
const REVERSE = (pc) => [/api\.postcodes\.io\/postcodes\?lon=/, () => reply({ status: 200, result: pc ? [{ postcode: pc }] : null })];

test('locate me: your location opens as the place, on your exact point, with its postcode as the label', async () => {
  const app = loadApp({ routes: [REVERSE('SW6 1AA'), POSTCODE], navigator: geo(HERE) });
  app.el('locate-fab').dispatch('click');
  assert.equal(app.el('locate-fab').getAttribute('aria-busy'), 'true');
  await settle();
  const ask = app.fetched.find((u) => /postcodes\?lon=/.test(u));
  assert.match(ask, /lon=-0\.195300&lat=51\.485100&radius=500&limit=1$/);
  assert.equal(app.locateDot.added, true, 'the blue dot');
  assert.deepEqual(plain(app.locateDot.lngLat), [HERE.lng, HERE.lat]);
  assert.equal(app.el('locate-fab').getAttribute('aria-busy'), 'false');
  assert.equal(app.appState, 'modepicker', 'the postcode card');
  assert.equal(app.el('pc-label').textContent, 'Your location');
  assert.equal(app.el('pc-badge').textContent, 'SW6 1AA');
  await settle();
  // The place stays where you are and the view isn't refitted to it.
  assert.equal(app.pendingPlace.lat, HERE.lat);
  assert.equal(app.pendingPlace.lng, HERE.lng);
  assert.equal(app.el('postcode-park-btn').disabled, false, 'Park near here is ready');
  assert.equal(app.el('postcode-cta-btn').disabled, false);
  const moves = app.map.calls.map((c) => c.name);
  assert.equal(moves.indexOf('fitBounds'), -1, 'no refit to the postcode');
  assert.equal(app.map.calls.find((c) => c.name === 'flyTo').options.zoom, 15);
});

test('locate me: with no postcode nearby, it goes straight to travel times from your location', async () => {
  const app = loadApp({ routes: [REVERSE(null), ISO, NO_STATIONS], navigator: geo(HERE) });
  await app.locateMe();
  await settle();
  assert.equal(app.appState, 'travel');
  assert.equal(app.pendingPlace.name, 'Your location');
  assert.match(app.location.hash, /^#p=51\.48510,-0\.19530&/);
});

test('locate me: a refusal or a failure says so, and nothing moves', async () => {
  for (const [code, text] of [[1, /Allow it in your browser settings/], [3, /Couldn’t find your location/]]) {
    const app = loadApp({ routes: [REVERSE('SW6 1AA')], navigator: geo({ code }) });
    await app.locateMe();
    assert.match(app.el('locate-msg').textContent, text);
    assert.equal(app.el('locate-msg').classList.contains('open'), true);
    assert.equal(app.el('locate-fab').getAttribute('aria-busy'), 'false');
    assert.equal(app.pendingPlace, null);
    assert.equal(app.locateDot, null);
  }
  const bare = loadApp({});
  await bare.locateMe();
  assert.match(bare.el('locate-msg').textContent, /can’t share your location/);
});

test('locate me: with Park near here open, it looks again from where you are', async () => {
  const here = cAt(150);
  const app = loadApp({ routes: [...cczParkRoutes(), REVERSE('EC2V 7AA'), POSTCODE], navigator: geo({ lat: here[1], lng: here[0] }), now: FRI_3PM });
  await openCczPark(app);
  assert.equal(app.parkPlace.name, 'The Office');
  await app.locateMe();
  await settle();
  assert.equal(app.parkPlace.name, 'Your location');
  assert.deepEqual([app.parkPlace.lng, app.parkPlace.lat], here);
  assert.equal(app.parkPanel.classList.contains('open'), true);
  assert.equal(app.parkView, 'results');
});

test('pinching outside the map never zooms the page', () => {
  const app = loadApp({ mobile: true });
  for (const type of ['gesturestart', 'gesturechange', 'gestureend']) {
    const hs = app.document.listeners[type] || [];
    assert.equal(hs.length, 1, type + ' is handled');
    assert.equal(hs[0].opts.passive, false, type + ' can be cancelled');
    let stopped = false;
    hs[0].fn({ preventDefault() { stopped = true; } });
    assert.ok(stopped, type + ' is cancelled');
  }
  const html = readFileSync(new URL('../index.html', import.meta.url), 'utf8');
  assert.match(html, /name="viewport" content="[^"]*maximum-scale=1\.0, user-scalable=no"/);
});

test('parking: the cost calculator offers only stays the max stay allows', async () => {
  const rules = () => reply({ checked: '2026-11-01',
    boroughs: { x: { name: 'Xshire', bbox: [-0.3, 51.4, -0.2, 51.5], zoneCount: 1, knownHours: 1, detail: true,
      charges: { bands: [{ band: 1, perHour: 2 }] } } },
    rules: { 'x:A': { borough: 'x', zone: 'A', hours: 'Every day 9am-5pm', maxStay: '2 hours',
      periods: [{ days: [0, 1, 2, 3, 4, 5, 6], from: '09:00', to: '17:00' }] } } });
  const app = loadApp({ routes: [[/data\/parking\/rules\.json/, rules], PARKING[1],
    [/data\/parking\/x\//, () => reply({ type: 'FeatureCollection', features: [] })]] });
  app.map.center = { lng: -0.25, lat: 51.45 };
  app.toggleParking(true);
  await settle();
  const calc = () => app.el('parking-body').querySelectorAll('.pk-calc')[0];
  const select = () => calc().children[1];
  const offered = () => select().children.map((o) => Number(o.value));
  const chosen = () => select().children.filter((o) => o.selected).map((o) => Number(o.value));
  const cost = () => calc().children[2].textContent;
  const arrive = (minutes) => {
    app.parkingNow = false;
    app.parkingBH = false;
    app.parkingWhen = { day: 4, minutes };
    app.renderParkingBody();
  };
  const open = (extra) => app.setParkingSel(Object.assign(
    { kind: 'zone', b: 'x', zone: 'A', rule: 'x:A', lngLat: { lng: -0.25, lat: 51.45 } }, extra));

  arrive(600);   // 10:00
  assert.deepEqual(offered(), [30, 60, 90, 120, 180, 240], 'no card open: no max stay to apply');
  select().value = '240';
  select().dispatch('change');
  assert.equal(cost(), '£8.00');
  open();
  assert.deepEqual(offered(), [30, 60, 90, 120]);
  assert.deepEqual(chosen(), [120]);
  assert.equal(cost(), '£4.00');
  arrive(900);   // 15:00: 2 hours paid, then free
  assert.deepEqual(offered(), [30, 60, 90, 120, 180, 240]);
  assert.deepEqual(chosen(), [240], 'the choice comes back where it is allowed');
  arrive(600);
  open({ kind: 'street', name: 'Red Route', tfl: true });
  assert.deepEqual(offered(), [30, 60, 90, 120, 180, 240], 'zone rules don’t apply on a red route');
});

test('closed panels are inert: out of the tab order and away from screen readers', () => {
  const app = loadApp({ routes: [] });
  for (const id of ['fuel-panel', 'parking-panel', 'park-panel', 'search-overlay', 'postcode-chip', 'travel-card']) {
    assert.equal(app.el(id).inert, true, id + ' starts closed');
  }
  app.el('fuel-panel').classList.add('open');
  app.el('postcode-chip').classList.add('postcode-chip-active');
  app.document.body.dataset.state = 'travel';
  app.syncPanelsInert();
  assert.equal(app.el('fuel-panel').inert, false);
  assert.equal(app.el('postcode-chip').inert, false);
  assert.equal(app.el('travel-card').inert, false);
  assert.equal(app.el('park-panel').inert, true);
});
