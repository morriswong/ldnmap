/* LDN Markets: the map near you (concept A of the design canvas).
 * The map is the page. Only markets that are on in the chosen time get pins; zoomed out they gather into
 * count bubbles. One control (when + what + find, in one sheet) and one card: the nearest market that's on,
 * with arrows to the next. Plain script, no build; the opening logic is in markets-rules.js (tested in Node). */
mapboxgl.accessToken = '__MAPBOX_TOKEN__';
var DATA_V = '__DATA_VERSION__';

var C = { on: '#e0482d', ink: '#1c1814', plate: '#fbf7ef' };
var START = { center: [-0.0995, 51.5205], zoom: window.innerWidth <= 768 ? 13 : 13.2 };
var WHAT = [
  { id: 'all', label: 'Everything' },
  { id: 'food', label: 'Food', any: ['streetfood', 'produce', 'farmers', 'specialty'] },
  { id: 'makers', label: 'Makers & gifts', any: ['makers', 'fashion', 'jewellery', 'fabric', 'christmas'] },
  { id: 'christmas', label: 'Christmas', any: ['christmas'] },
  { id: 'vintage', label: 'Vintage & books', any: ['vintage', 'antiques', 'flea', 'books', 'music', 'records'] },
  { id: 'plants', label: 'Plants', any: ['plants'] },
  { id: 'cultural', label: 'Cultural fairs', any: ['cultural'] },
];
var KIND_WORD = [
  ['Food', ['streetfood', 'produce', 'farmers', 'specialty']], ['makers', ['makers', 'fashion', 'jewellery', 'fabric']],
  ['vintage', ['vintage', 'antiques', 'flea']], ['books & records', ['books', 'music', 'records']], ['plants', ['plants']],
  ['car boot', ['carboot']], ['Christmas', ['christmas']], ['cultural fair', ['cultural']],
];
var TAG_NAMES = {
  produce: 'Fresh produce', farmers: "Farmers' market", streetfood: 'Street food', specialty: 'Speciality food',
  general: 'General goods', fashion: 'Clothes', jewellery: 'Jewellery', vintage: 'Vintage', antiques: 'Antiques',
  books: 'Books', music: 'Records & music', fabric: 'Fabric', night: 'Evenings', plants: 'Plants & flowers',
  makers: 'Makers & crafts', flea: 'Flea market', records: 'Records', carboot: 'Car boot sale',
  christmas: 'Christmas market', cultural: 'Cultural fair', community: 'Community market', other: 'Market',
};
var MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
var DAYS_LONG = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
var DAYS_SHORT = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

var markets = [], byId = {};
var view = 'weekend', pickDay = 1, what = 'all';   // Discover opens on this weekend, when most fairs are on
var MONTH_DAYS = 30;
var onAll = [];            // markets on in the view, all London: [{ m, line }]
var inView = [];           // of those, the ones on the map now, nearest first: [{ m, line, d }]
var selId = null, detailsId = null, cardHidden = false;   // cardHidden: the phone's card is folded away to see the map
var me = null, meMarker = null;
var mode = 'discover', listBack = false;   // mode: the Discover tab (what's on, by day) or the map; listBack: details came from Discover

var $ = function(id) { return document.getElementById(id); };
var isPhone = function() { return window.innerWidth <= 768; };
function esc(s) { return String(s == null ? '' : s).replace(/[&<>"]/g, function(c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]; }); }

/* ===== WHEN ===== */
function today() { var p = londonParts(new Date()); return { y: p.y, mo: p.mo, d: p.d, dow: p.dow, min: p.min }; }
function t12(min) { return fmtTime(min).replace(':00', ''); }
function span(h) { return h.length ? t12(h[0]) + '–' + t12(h[1]) : 'times not listed'; }
function windowDays() {
  var t = today();
  if (view === 'weekend') {
    if (t.dow === 6) return [t, addDays(t, 1)];
    if (t.dow === 0) return [t];
    return [addDays(t, 6 - t.dow), addDays(t, 7 - t.dow)];
  }
  if (view === 'day') return [addDays(t, pickDay)];
  if (view === 'month') { var out = []; for (var i = 0; i < MONTH_DAYS; i++) out.push(addDays(t, i)); return out; }
  return [t];
}
function viewName() {
  if (view === 'month') return 'Next 30 days';
  if (view === 'now') return 'On now';
  if (view === 'today') return 'Today';
  if (view === 'weekend') return 'This weekend';
  var d = addDays(today(), pickDay);
  return pickDay === 1 ? 'Tomorrow' : DAYS_SHORT[d.dow] + ' ' + d.d + ' ' + MONTHS[d.mo - 1];
}

// The days in the view a market is on: [{ d, h }], soonest first (today's dropped once it's over in the 30 days).
function onHits(m) {
  if (!m.sure) return [];
  var t = today(), hit = [];
  windowDays().forEach(function(d) { var h = hoursOn(m, d); if (h) hit.push({ d: d, h: h }); });
  if (view === 'month' && hit.length && hit[0].d.d === t.d && hit[0].d.mo === t.mo && hit[0].h.length && t.min >= hit[0].h[1]) hit.shift();
  return hit;
}
// Whether a market is on in the view, and the line its card shows; null if not on.
function onLine(m, hit) {
  if (view === 'now') {
    var st = marketStatus(m, new Date());
    return st.state === 'open' ? 'Open till ' + t12(st.close) : null;
  }
  var t = today();
  hit = hit || onHits(m);
  if (!hit.length) return null;
  if (view === 'month') return monthLine(hit, t);
  if (view === 'weekend' && windowDays().length > 1) {
    if (hit.length === 2) return span(hit[0].h) === span(hit[1].h) ? 'Sat & Sun ' + span(hit[0].h) : 'Sat ' + span(hit[0].h) + ' · Sun ' + span(hit[1].h);
    return DAYS_LONG[hit[0].d.dow] + ' ' + span(hit[0].h);
  }
  var h = hit[0].h, word = view === 'today' || (view === 'weekend' && hit[0].d.d === t.d) ? 'Today' : DAYS_LONG[hit[0].d.dow];
  var openNow = word === 'Today' && h.length && t.min >= h[0] && t.min < h[1];
  return word + ' ' + span(h) + (openNow ? ' · open now' : '');
}

// The card's line in the 30-day view: the dates it's on, soonest first.
function monthLine(hit, t) {
  var dd = function(d) { return d.d === t.d && d.mo === t.mo ? 'Today' : DAYS_SHORT[d.dow] + ' ' + d.d + ' ' + MONTHS[d.mo - 1]; };
  var first = hit[0];
  if (hit.length === 1) return dd(first.d) + ', ' + span(first.h);
  if (hit.length <= 3) {
    var same = hit.every(function(x) { return span(x.h) === span(first.h); });
    return hit.map(function(x) { return dd(x.d); }).join(' · ') + (same ? ', ' + span(first.h) : '');
  }
  return dd(first.d) + ', ' + span(first.h) + ' · then ' + (hit.length - 1) + ' more days';
}
function matchesWhat(m) {
  if (what === 'all') return true;
  var c = WHAT.filter(function(x) { return x.id === what; })[0];
  return c.any.some(function(k) { return m.cats.indexOf(k) >= 0; });
}

/* ===== WORDS FOR A MARKET ===== */
function kicker(m) {
  var t = marketType(m);
  if (t.type !== 'regular' || !m.days || !Object.keys(m.days).length) return { text: t.label, fair: t.type === 'occasional' };
  var ds = Object.keys(m.days).map(Number).sort(function(a, b) { return ((a + 6) % 7) - ((b + 6) % 7); });
  if (ds.length === 7) return { text: 'Every day' };
  if (ds.length === 6) return { text: 'Every day but ' + DAYS_LONG[[0, 1, 2, 3, 4, 5, 6].filter(function(x) { return ds.indexOf(x) < 0; })[0]] };
  if (ds.join() === '1,2,3,4,5') return { text: 'Every weekday' };
  if (ds.length <= 2) return { text: 'Weekly · ' + ds.map(function(x) { return DAYS_LONG[x] + 's'; }).join(' & ') };
  return { text: ds.length + ' days a week' };
}
function kinds(m) {
  var out = [];
  KIND_WORD.forEach(function(k) { if (k[1].some(function(c) { return m.cats.indexOf(c) >= 0; })) out.push(k[0]); });
  var s = out.slice(0, 3).join(', ');
  return s ? s.charAt(0).toUpperCase() + s.slice(1) : '';
}
function distM(a, b) {
  var k = Math.cos(a[1] * Math.PI / 180), dx = (a[0] - b[0]) * 111320 * k, dy = (a[1] - b[1]) * 110540;
  return Math.sqrt(dx * dx + dy * dy);
}
function away(m) {
  if (!me) return m.pc ? m.pc.split(' ')[0] : '';
  var d = distM(me, m.ll), min = Math.round(d * 1.3 / 80);
  return min <= 45 ? Math.max(1, min) + ' min walk' : (d / 1609.34).toFixed(d < 16000 ? 1 : 0) + ' mi away';
}
function meta(m) { return [away(m), kinds(m)].filter(Boolean).join(' · '); }
function dirUrl(m) { return 'https://www.google.com/maps/dir/?api=1&destination=' + m.ll[1] + ',' + m.ll[0] + '&travelmode=walking'; }

/* ===== MAP ===== */
var map = new mapboxgl.Map({
  container: 'map', style: 'mapbox://styles/mapbox/light-v11', center: START.center, zoom: START.zoom,
  minZoom: 8.5, maxBounds: [[-1.2, 51.15], [0.75, 51.85]],
});
if (!isPhone()) map.addControl(new mapboxgl.NavigationControl({ showCompass: false }), 'top-right');
// On a computer the column covers the left of the map: centre ("nearest") on the part you can see.
function syncPadding() { map.setPadding({ top: 0, bottom: 0, right: 0, left: isPhone() ? 0 : 390 }); }
syncPadding();

function geojson() {
  return { type: 'FeatureCollection', features: onAll.map(function(r) {
    return { type: 'Feature', geometry: { type: 'Point', coordinates: r.m.ll },
      properties: { id: r.m.id, name: r.m.name, occ: marketType(r.m).type === 'occasional' ? 1 : 0 } };
  }) };
}
function addLayers() {
  if (map.getSource('m')) return;
  map.addSource('m', { type: 'geojson', data: geojson(), cluster: true, clusterRadius: 46, clusterMaxZoom: 12 });
  map.addLayer({ id: 'cl', type: 'circle', source: 'm', filter: ['has', 'point_count'], paint: {
    'circle-color': C.on, 'circle-stroke-color': C.plate, 'circle-stroke-width': 3,
    'circle-radius': ['step', ['get', 'point_count'], 16, 6, 20, 15, 25, 40, 31] } });
  map.addLayer({ id: 'cl-n', type: 'symbol', source: 'm', filter: ['has', 'point_count'], layout: {
    'text-field': ['get', 'point_count_abbreviated'], 'text-size': 14, 'text-font': ['DIN Pro Bold', 'Arial Unicode MS Bold'],
    'text-allow-overlap': true }, paint: { 'text-color': '#ffffff' } });
  map.addLayer({ id: 'pin', type: 'circle', source: 'm', filter: ['!', ['has', 'point_count']], paint: {
    'circle-color': C.on, 'circle-radius': ['interpolate', ['linear'], ['zoom'], 11, 5.5, 15, 9],
    'circle-stroke-color': ['case', ['==', ['get', 'occ'], 1], C.ink, C.plate], 'circle-stroke-width': 2.5 } });
  map.addLayer({ id: 'pin-label', type: 'symbol', source: 'm', minzoom: 13.2, filter: ['!', ['has', 'point_count']], layout: {
    'text-field': ['get', 'name'], 'text-size': 12.5, 'text-font': ['DIN Pro Medium', 'Arial Unicode MS Regular'],
    'text-offset': [0, 1.05], 'text-anchor': 'top', 'text-max-width': 9, 'text-optional': true },
    paint: { 'text-color': C.ink, 'text-halo-color': '#ffffff', 'text-halo-width': 1.6 } });
  // The chosen market has its own source, outside the clusters, so it always shows.
  map.addSource('sel', { type: 'geojson', data: selGeojson() });
  map.addLayer({ id: 'pin-sel', type: 'circle', source: 'sel', paint: {
    'circle-color': C.on, 'circle-radius': 13, 'circle-stroke-color': C.ink, 'circle-stroke-width': 3 } });
  map.addLayer({ id: 'pin-sel-label', type: 'symbol', source: 'sel', layout: {
    'text-field': ['get', 'name'], 'text-size': 14, 'text-font': ['DIN Pro Bold', 'Arial Unicode MS Bold'],
    'text-offset': [0, 1.3], 'text-anchor': 'top', 'text-max-width': 10, 'text-allow-overlap': true },
    paint: { 'text-color': C.ink, 'text-halo-color': '#ffffff', 'text-halo-width': 2.2 } });

  map.on('click', 'pin', function(e) { var f = e.features[0]; if (f) select(f.properties.id); });
  map.on('click', 'pin-sel', function(e) { var f = e.features[0]; if (f) openDetails(f.properties.id); });
  map.on('click', 'cl', function(e) {
    var f = e.features[0];
    map.getSource('m').getClusterExpansionZoom(f.properties.cluster_id, function(err, z) {
      if (!err) map.easeTo({ center: f.geometry.coordinates, zoom: z + 0.3 });
    });
  });
  ['pin', 'pin-sel', 'cl'].forEach(function(l) {
    map.on('mouseenter', l, function() { map.getCanvas().style.cursor = 'pointer'; });
    map.on('mouseleave', l, function() { map.getCanvas().style.cursor = ''; });
  });
  syncSel();
}
map.on('style.load', addLayers);
function selGeojson() {
  var m = selId && byId[selId];
  return { type: 'FeatureCollection', features: m ? [{ type: 'Feature', geometry: { type: 'Point', coordinates: m.ll },
    properties: { id: m.id, name: m.name } }] : [] };
}
function syncSel() { var s = map.getSource('sel'); if (s) s.setData(selGeojson()); }

/* ===== WHAT'S ON, AND WHAT'S IN VIEW ===== */
function recompute() {
  onAll = [];
  markets.forEach(function(m) {
    if (!matchesWhat(m)) return;
    var hits = view === 'now' ? null : onHits(m), line = onLine(m, hits);
    if (line) onAll.push({ m: m, line: line, hits: hits });
  });
  var s = map.getSource('m');
  if (s) s.setData(geojson());
  updateInView();
}
function updateInView() {
  var b = map.getBounds(), c = map.getCenter(), ref = me && b.contains(me) ? me : [c.lng, c.lat];
  inView = onAll.filter(function(r) { return b.contains(r.m.ll); })
    .map(function(r) { return { m: r.m, line: r.line, d: distM(ref, r.m.ll) }; })
    .sort(function(a, b) { return a.d - b.d; });
  if (!inView.some(function(r) { return r.m.id === selId; })) selId = inView.length ? inView[0].m.id : null;
  syncSel();
  renderTop();
  renderCard();
  if (mode === 'discover') renderList();
}

/* ===== TOP ===== */
function renderTop() {
  var n = mode === 'discover' ? onAll.length : inView.length, w = mode === 'discover' && view === 'month' && !isPhone() ? 'in the next 30 days' : view === 'month' ? (isPhone() ? 'coming up' : 'coming up in 30 days') : view === 'now' ? 'open now' : view === 'today' ? 'on today' : view === 'weekend' ? 'on this weekend' : 'on ' + viewName();
  $('count').innerHTML = '<b>' + n + '</b> ' + w + (mode === 'discover' ? '' : me ? ' near you' : '');
  Array.prototype.forEach.call(document.querySelectorAll('#modes button, #tabs button'), function(b) { b.setAttribute('aria-pressed', String(b.getAttribute('data-mode') === mode)); });
  $('when-label').textContent = isPhone() ? viewName() : 'Pick a day, type or find a market';
  var row = $('when-row');
  row.innerHTML = '';
  [['month', 'Next 30 days'], ['now', 'On now'], ['weekend', 'This weekend']].forEach(function(o) {
    var b = document.createElement('button');
    b.type = 'button'; b.textContent = o[1];
    b.setAttribute('aria-pressed', String(view === o[0]));
    b.onclick = function() { setView(o[0]); };
    row.appendChild(b);
  });
  if (view === 'day') {
    var d = document.createElement('button');
    d.type = 'button'; d.textContent = viewName(); d.setAttribute('aria-pressed', 'true');
    d.onclick = openSheet;
    row.appendChild(d);
  }
  if (!isPhone()) document.documentElement.style.setProperty('--side-top', ($('top').offsetHeight + 32) + 'px');
}
function setView(v, day) { view = v; if (day) pickDay = day; recompute(); }

/* ===== THE CARD ===== */
function renderCard() {
  var card = $('card');
  card.hidden = !!detailsId || mode === 'discover';
  if (detailsId || mode === 'discover') { $('nearby').hidden = true; $('peek').hidden = true; return; }
  var i = inView.findIndex(function(r) { return r.m.id === selId; });
  var peek = $('peek');
  peek.hidden = true;
  if (cardHidden && isPhone()) {
    card.hidden = true;
    peek.hidden = false;
    peek.innerHTML = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 15l6-6 6 6"/></svg><span>' +
      esc(i < 0 ? 'Show card' : inView[i].m.name) + '</span>';
    return;
  }
  var hideBtn = '<button type="button" class="hide-card" id="hide-card" aria-label="Hide the card"><svg viewBox="0 0 24 24"><path d="M6 9l6 6 6-6"/></svg></button>';
  if (i < 0) {
    var anywhere = onAll.length;
    card.className = 'card empty-card';
    card.innerHTML = '<div class="card-top card-top--end">' + hideBtn + '</div><h2>' + (anywhere ? 'Nothing ' + (view === 'now' ? 'open' : 'on') + ' in this part of the map' : 'Nothing ' + (view === 'now' ? 'open right now' : 'on then') + (what !== 'all' ? ' for this type' : '')) + '</h2>' +
      '<p>' + (anywhere ? anywhere + ' ' + (anywhere === 1 ? 'is' : 'are') + ' on elsewhere in London.' : 'Try another day, or everything.') + '</p>' +
      '<div class="btns">' + (anywhere ? '<button class="btn btn--main" type="button" id="zoom-out">Show them</button>' : '') +
      '<button class="btn" type="button" id="empty-change">Change</button></div>';
    if (anywhere) $('zoom-out').onclick = fitAll;
    $('empty-change').onclick = openSheet;
    wireHide(card);
    $('nearby').hidden = true;
    return;
  }
  var r = inView[i], m = r.m, k = kicker(m), n = inView.length;
  card.className = 'card';
  card.innerHTML =
    '<div class="card-top"><p class="kicker' + (k.fair ? ' kicker--fair' : '') + '">' + esc(k.text) + '</p>' +
      (n > 1 ? '<div class="stepper"><button type="button" id="prev" aria-label="Previous market"><svg viewBox="0 0 24 24"><path d="M15 5l-7 7 7 7"/></svg></button>' +
        '<span>' + (i + 1) + ' of ' + n + '</span>' +
        '<button type="button" id="next" aria-label="Next market"><svg viewBox="0 0 24 24"><path d="M9 5l7 7-7 7"/></svg></button></div>' : '') +
      hideBtn +
    '</div>' +
    '<h2>' + esc(m.name) + '</h2>' +
    '<p class="line">' + esc(r.line) + '</p>' +
    '<p class="meta">' + esc(meta(m)) + '</p>' +
    '<div class="btns"><a class="btn btn--main" href="' + esc(dirUrl(m)) + '" target="_blank" rel="noopener">Go</a>' +
      '<button class="btn" type="button" id="more">Details</button></div>';
  if (n > 1) {
    $('prev').onclick = function() { step(-1); };
    $('next').onclick = function() { step(1); };
  }
  $('more').onclick = function() { openDetails(m.id); };
  wireHide(card);
  renderNearby(i);
}
// Fold the card away (the chevron, or a swipe down on it) to see more of the map; the peek tab or a pin brings it back.
function setCardHidden(h, kb) { cardHidden = h; renderCard(); if (!kb) return; if (!h) { var b = $('hide-card'); if (b) b.focus({ preventScroll: true }); } else $('peek').focus({ preventScroll: true }); }
function wireHide(card) {
  $('hide-card').onclick = function(e) { setCardHidden(true, e.detail === 0); };   // keyboard: keep focus on the toggle
  var y0 = null;
  card.ontouchstart = function(e) { y0 = e.touches.length === 1 ? e.touches[0].clientY : null; };
  card.ontouchend = function(e) {
    if (y0 !== null && e.changedTouches[0].clientY - y0 > 50 && isPhone()) setCardHidden(true);
    y0 = null;
  };
}
$('peek').onclick = function(e) { setCardHidden(false, e.detail === 0); };
function step(dir) {
  var i = inView.findIndex(function(r) { return r.m.id === selId; }), n = inView.length;
  select(inView[(i + dir + n) % n].m.id, true);
}
function select(id, pan) {
  selId = id;
  cardHidden = false;
  syncSel();
  renderCard();
  var m = byId[id];
  if (pan && m && !map.getBounds().contains(m.ll)) map.easeTo({ center: m.ll });
}
function renderNearby(i) {
  var box = $('nearby');
  if (isPhone()) { box.hidden = true; return; }
  var rows = inView.filter(function(r, j) { return j !== i; }).slice(0, 6);
  box.hidden = !rows.length;
  box.innerHTML = rows.map(function(r) {
    return '<button type="button" class="near-row" data-id="' + esc(r.m.id) + '"><b>' + esc(r.m.name) + '</b><span class="t">' +
      esc(r.line) + '</span><span class="d">' + esc(away(r.m)) + '</span></button>';
  }).join('');
  Array.prototype.forEach.call(box.querySelectorAll('.near-row'), function(b) { b.onclick = function() { select(b.getAttribute('data-id')); }; });
}
function fitAll() {
  if (!onAll.length) return;
  var b = new mapboxgl.LngLatBounds();
  onAll.forEach(function(r) { b.extend(r.m.ll); });
  map.fitBounds(b, { padding: isPhone() ? { top: 90, bottom: 260, left: 30, right: 30 } : { top: 60, bottom: 60, left: 60, right: 60 }, maxZoom: 14 });
}

/* ===== DISCOVER: what's on, by day ===== */
// The opening tab: the days (a strip of the next two weeks, bars as tall as the day is busy), the kinds, one fair
// to start with, then every market on in the view under a heading per day. A phone swaps the map for it (a row
// opens the market on the map, Back comes back); a computer puts it in the column, where a row hover marks its pin.
function setMode(m) {
  if (detailsId) { listBack = false; closeDetails(); }
  mode = m;
  document.body.setAttribute('data-mode', m);
  if (m === 'discover') { $('list').scrollTop = 0; $('side').scrollTop = 0; renderList(); }
  renderTop();
  renderCard();
}
function dayNum(d) { return d.y * 10000 + d.mo * 100 + d.d; }
function listGroups() {
  var t = today(), c = map.getCenter(), ref = me || [c.lng, c.lat];
  var rows = onAll.map(function(r) { return { m: r.m, line: r.line, hits: r.hits, d: distM(ref, r.m.ll) }; });
  if (view === 'now') return [{ head: null, title: 'Open now', rows: rows.sort(function(a, b) { return a.d - b.d; }) }];
  var groups = {}, long = [];
  rows.forEach(function(r) {
    if (view === 'month' && r.hits.length > 4) { long.push(r); return; }   // a month-long market would fill every day
    var k = dayNum(r.hits[0].d);
    (groups[k] = groups[k] || { day: r.hits[0].d, rows: [] }).rows.push(r);
  });
  var out = Object.keys(groups).sort().map(function(k) {
    var g = groups[k], d = g.day, isT = dayNum(d) === dayNum(t), isTm = dayNum(d) === dayNum(addDays(t, 1));
    g.rows.sort(function(a, b) { return (a.hits[0].h[0] || 0) - (b.hits[0].h[0] || 0) || a.d - b.d; });
    return { head: d, title: isT ? 'Today' : isTm ? 'Tomorrow' : DAYS_LONG[d.dow], rows: g.rows };
  });
  if (long.length) out.push({ head: null, title: 'On most days', sub: 'Christmas markets and longer runs', rows: long.sort(function(a, b) { return a.d - b.d; }) });
  return out;
}
var STRIP_DAYS = 14;
var TILE_LOOK = ['tile--on', 'tile--ink', 'tile--sand', 'tile--plate'];
function dd(d) { return DAYS_SHORT[d.dow] + ' ' + d.d + ' ' + MONTHS[d.mo - 1]; }
// Whether a market is on in the view, whatever the kind filter: what the kind tiles count.
function onInView(m) {
  if (view === 'now') return marketStatus(m, new Date()).state === 'open';
  return onHits(m).length > 0;
}
function discoverHead() {
  var t = today(), w = windowDays(), kick, title;
  if (view === 'now') { kick = 'Right now'; title = 'Open now'; }
  else if (view === 'month') { kick = 'Next 30 days'; title = w[0].d + ' ' + MONTHS[w[0].mo - 1] + ' – ' + w[w.length - 1].d + ' ' + MONTHS[w[w.length - 1].mo - 1]; }
  else if (view === 'weekend') { kick = 'This weekend'; title = w.length > 1 ? DAYS_SHORT[w[0].dow] + ' ' + w[0].d + ' & ' + DAYS_SHORT[w[1].dow] + ' ' + w[1].d + ' ' + MONTHS[w[1].mo - 1] : dd(w[0]); }
  else { kick = view === 'today' ? 'Today' : pickDay === 1 ? 'Tomorrow' : DAYS_LONG[w[0].dow]; title = dd(w[0]); }
  var n = onAll.length, kindName = what === 'all' ? '' : WHAT.filter(function(x) { return x.id === what; })[0].label;
  var sub = n ? n + (n === 1 ? ' fair or pop-up' : ' fairs and pop-ups') : 'Nothing on';
  if (kindName) sub += ' · ' + kindName;

  // The strip: today and the next 13 days, each bar as tall as the day is busy (for the kind chosen).
  var counts = [], inWin = {};
  if (view !== 'now') w.forEach(function(d) { inWin[dayNum(d)] = 1; });
  for (var i = 0; i < STRIP_DAYS; i++) {
    var d = addDays(t, i), c = 0;
    markets.forEach(function(m) { if (m.sure && matchesWhat(m) && hoursOn(m, d)) c++; });
    counts.push({ d: d, c: c, i: i });
  }
  var max = Math.max.apply(null, counts.map(function(x) { return x.c; }).concat([1]));
  var single = view === 'today' || view === 'day';
  var strip = counts.map(function(x) {
    var on = single && (view === 'today' ? x.i === 0 : x.i === pickDay), lit = inWin[dayNum(x.d)];
    var h = x.c ? Math.max(5, Math.round(x.c / max * 54)) : 3;
    return '<button type="button" class="sday' + (lit ? ' is-in' : '') + (x.c ? '' : ' is-none') + '" data-day="' + x.i + '" aria-pressed="' + on + '" aria-label="' +
      esc((x.i === 0 ? 'Today, ' : x.i === 1 ? 'Tomorrow, ' : '') + DAYS_LONG[x.d.dow] + ' ' + x.d.d + ' ' + MONTHS[x.d.mo - 1] + ': ' + x.c + (x.c === 1 ? ' market' : ' markets')) + '">' +
      '<span class="sday-bar" style="height:' + h + 'px"></span><span class="sday-w">' + (x.i === 0 ? 'Today' : DAYS_SHORT[x.d.dow]) + '</span><b>' + x.d.d + '</b></button>';
  }).join('');
  var whens = [['weekend', 'This weekend'], ['month', 'Next 30 days'], ['now', 'Open now']].map(function(o) {
    return '<button type="button" class="dwhen" data-v="' + o[0] + '" aria-pressed="' + (view === o[0]) + '">' + o[1] + '</button>';
  }).join('');

  // The kinds: how many of each are on in the view; a tap filters Discover and the map alike.
  var kc = {};
  markets.forEach(function(m) {
    if (!m.sure && view !== 'now') return;
    if (!onInView(m)) return;
    WHAT.forEach(function(k) { if (k.any && k.any.some(function(c) { return m.cats.indexOf(c) >= 0; })) kc[k.id] = (kc[k.id] || 0) + 1; });
  });
  var tiles = WHAT.filter(function(k) { return k.id !== 'all' && (kc[k.id] || what === k.id); })
    .sort(function(a, b) { return (kc[b.id] || 0) - (kc[a.id] || 0); })
    .map(function(k, j) {
      return '<button type="button" class="tile ' + TILE_LOOK[j % TILE_LOOK.length] + '" data-w="' + k.id + '" aria-pressed="' + (what === k.id) + '">' +
        '<b>' + (kc[k.id] || 0) + '</b><span>' + esc(k.label) + '</span></button>';
    }).join('');

  // One to start with: the nearest to you, else the first to open, out of the true pop-ups (on 4 days or fewer) if any.
  var pick = null;
  if (onAll.length && view !== 'now') {
    var ref = me || START.center, t30 = today(), rare = onAll.filter(function(r) {   // on 4 days or fewer of the next 30, whatever its pattern
      for (var i = 0, n = 0; i < MONTH_DAYS; i++) if (hoursOn(r.m, addDays(t30, i)) && ++n > 4) return false;
      return true;
    });
    pick = (rare.length ? rare : onAll).slice().sort(function(a, b) {
      if (me) return distM(ref, a.m.ll) - distM(ref, b.m.ll);
      return dayNum(a.hits[0].d) - dayNum(b.hits[0].d) || (b.hits[0].h.length ? 1 : 0) - (a.hits[0].h.length ? 1 : 0) ||
        (a.hits[0].h[0] || 0) - (b.hits[0].h[0] || 0) || distM(ref, a.m.ll) - distM(ref, b.m.ll);
    })[0];
  }
  var pickHtml = pick ? '<article class="dpick"><span class="dpick-awning" aria-hidden="true"></span>' +
    '<p class="kicker">' + (me ? 'Nearest to you' : 'First to open') + '</p>' +
    '<h3><button type="button" class="dpick-name" data-id="' + esc(pick.m.id) + '">' + esc(pick.m.name) + '</button></h3>' +
    '<p class="dpick-line">' + esc(pick.line) + '</p>' +
    '<p class="dpick-meta">' + esc([pick.m.venue || (pick.m.pc || '').split(' ')[0], kinds(pick.m)].filter(Boolean).join(' · ')) + '</p>' +
    '<button type="button" class="dpick-map" data-id="' + esc(pick.m.id) + '">On the map →</button></article>' : '';

  return '<div class="dhead"><span class="awning-mark" aria-hidden="true"></span><span class="dbrand">LDN Markets</span>' +
      '<button type="button" class="dfind" id="dfind" aria-label="Find a market or postcode"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="7"/><path d="M20 20l-4-4"/></svg></button></div>' +
    '<p class="dkick">' + esc(kick) + '</p><h2 class="dtitle">' + esc(title) + '</h2><p class="dsub">' + esc(sub) + '</p>' +
    '<div class="dwhens">' + whens + '</div>' +
    '<div class="strip" role="group" aria-label="Pick a day">' + strip + '</div>' +
    pickHtml +
    (tiles ? '<p class="dlabel">By kind' + (what !== 'all' ? ' <button type="button" class="dclear" data-w="all">Show every kind</button>' : '') + '</p><div class="tiles">' + tiles + '</div>' : '');
}
function renderList() {
  var box = $('list'), groups = listGroups(), i = 0, keepX = box.querySelector('.strip') ? box.querySelector('.strip').scrollLeft : null;
  var head = discoverHead();
  if (!onAll.length) {
    box.innerHTML = head + '<div class="list-empty"><h2>Nothing ' + (view === 'now' ? 'open right now' : 'on then') + (what !== 'all' ? ' of this kind' : '') + '</h2>' +
      '<p>' + (view === 'now' ? 'Most fairs are on at weekends.' : 'Pick another day above, or every kind.') + '</p></div>';
  } else box.innerHTML = head + groups.map(function(g) {
    var head = g.head
      ? '<h3 class="lday"><span class="lday-n">' + g.head.d + '</span><span class="lday-w"><b>' + g.title + '</b>' + MONTHS[g.head.mo - 1] + '</span>' +
        '<span class="lday-c">' + g.rows.length + '</span></h3>'
      : '<h3 class="lday lday--word"><span class="lday-w"><b>' + g.title + '</b>' + (g.sub || '') + '</span><span class="lday-c">' + g.rows.length + '</span></h3>';
    return '<section class="lgroup">' + head + '<ul>' + g.rows.map(function(r) {
      var fair = marketType(r.m).type === 'occasional', h = r.hits && r.hits[0].h;
      var time = view === 'now' ? r.line.replace('Open ', '') : h && h.length ? t12(h[0]) : '';
      var more = r.hits && r.hits.length > 1 && g.head ? (r.hits.length === 2 ? '+ ' + DAYS_SHORT[r.hits[1].d.dow] + ' ' + r.hits[1].d.d : '+ ' + (r.hits.length - 1) + ' more days') : '';
      var sub = [r.m.venue || (r.m.pc || '').split(' ')[0], kinds(r.m)].filter(Boolean).join(' · ');
      return '<li style="--i:' + Math.min(i++, 14) + '"><button type="button" class="lrow' + (r.m.id === selId ? ' is-sel' : '') + '" data-id="' + esc(r.m.id) + '">' +
        '<span class="lrow-t">' + (time ? esc(time) + (h && h.length && view !== 'now' ? '<small>' + esc('to ' + t12(h[1])) + '</small>' : '') : '<small class="tnl">Times not listed</small>') + '</span>' +
        '<span class="lrow-b"><b' + (fair ? ' class="fair"' : '') + '>' + esc(r.m.name) + '</b><span>' + esc(sub) + '</span>' +
          (g.head ? '' : '<em>' + esc(r.line) + '</em>') + (more ? '<em>' + esc(more) + '</em>' : '') + '</span>' +
        '<span class="lrow-d">' + esc(away(r.m)) + '</span></button></li>';
    }).join('') + '</ul></section>';
  }).join('') + '<p class="source list-foot">Dates change: check the website before a special trip.</p>';
  if (keepX != null) box.querySelector('.strip').scrollLeft = keepX;
  wireDiscover(box);
  Array.prototype.forEach.call(box.querySelectorAll('.lrow'), function(b) {
    var id = b.getAttribute('data-id');
    b.onclick = function() {
      if (isPhone()) { listBack = true; setMode('map'); }
      openDetails(id, true);
    };
    b.onmouseenter = function() { if (!isPhone()) { selId = id; syncSel(); } };
  });
}

function openFromDiscover(id) {
  if (isPhone()) { listBack = true; setMode('map'); }
  openDetails(id, true);
}
function wireDiscover(box) {
  $('dfind').onclick = function() { openSheet(); setTimeout(function() { $('q').focus(); }, 50); };
  var all = function(sel, fn) { Array.prototype.forEach.call(box.querySelectorAll(sel), function(b) { b.onclick = function() { fn(b); }; }); };
  var strip = box.querySelector('.strip');
  strip.onwheel = function(e) { if (Math.abs(e.deltaY) > Math.abs(e.deltaX)) { strip.scrollLeft += e.deltaY; e.preventDefault(); } };
  all('.dwhen', function(b) { setView(b.getAttribute('data-v')); });
  all('.sday', function(b) { var i = +b.getAttribute('data-day'); if (i === 0) setView('today'); else setView('day', i); });
  all('.tile, .dclear', function(b) { var w = b.getAttribute('data-w'); what = what === w ? 'all' : w; recompute(); });
  all('.dpick-name', function(b) { openFromDiscover(b.getAttribute('data-id')); });
  all('.dpick-map', function(b) {
    var id = b.getAttribute('data-id'), m = byId[id];
    setMode('map');
    map.easeTo({ center: m.ll, zoom: Math.max(map.getZoom(), 14.5) });
    select(id);
  });
}

/* ===== THE SHEET: when, what, find ===== */
function openSheet() {
  renderSheet();
  $('sheet').hidden = false;
  $('q').value = '';
  $('found').hidden = true;
  $('choose').hidden = false;
}
function closeSheet() { $('sheet').hidden = true; }
function renderSheet() {
  var t = today(), wd = function(d) { return DAYS_SHORT[d.dow] + ' ' + d.d + ' ' + MONTHS[d.mo - 1]; };
  var wk = (function() { var v = view; view = 'weekend'; var d = windowDays(); view = v; return d.map(wd).join(' & '); })();
  var whens = [
    ['month', 'Next 30 days', wd(t) + ' – ' + wd(addDays(t, MONTH_DAYS - 1))],
    ['now', 'On now', DAYS_SHORT[t.dow] + ' ' + fmtTime(t.min)],
    ['today', 'Today', wd(t)],
    ['weekend', 'This weekend', wk],
  ];
  $('whens').innerHTML = whens.map(function(w) {
    return '<button type="button" class="opt" data-v="' + w[0] + '" aria-pressed="' + (view === w[0]) + '"><b>' + w[1] + '</b><span>' + esc(w[2]) + '</span></button>';
  }).join('');
  var days = '';
  for (var i = 1; i <= 13; i++) {
    var d = addDays(t, i);
    days += '<button type="button" class="day" data-d="' + i + '" aria-pressed="' + (view === 'day' && pickDay === i) + '" aria-label="' +
      DAYS_LONG[d.dow] + ' ' + d.d + ' ' + MONTHS[d.mo - 1] + '">' + DAYS_SHORT[d.dow] + '<b>' + d.d + '</b></button>';
  }
  $('days').innerHTML = days;
  $('whats').innerHTML = WHAT.map(function(c) {
    return '<button type="button" class="chip" data-w="' + c.id + '" aria-pressed="' + (what === c.id) + '">' + c.label + '</button>';
  }).join('');
  Array.prototype.forEach.call($('whens').querySelectorAll('.opt'), function(b) { b.onclick = function() { view = b.getAttribute('data-v'); recompute(); renderSheet(); }; });
  Array.prototype.forEach.call($('days').querySelectorAll('.day'), function(b) { b.onclick = function() { view = 'day'; pickDay = +b.getAttribute('data-d'); recompute(); renderSheet(); }; });
  Array.prototype.forEach.call($('whats').querySelectorAll('.chip'), function(b) { b.onclick = function() { what = b.getAttribute('data-w'); recompute(); renderSheet(); }; });
  var n = onAll.length;
  $('show-btn').textContent = n ? 'Show ' + n + (n === 1 ? ' market' : ' markets') : 'Nothing on then: show the map';
}
function find(q) {
  var list = $('found');
  q = q.trim().toLowerCase();
  $('choose').hidden = !!q;
  if (!q) { list.hidden = true; return; }
  var qp = q.replace(/\s+/g, '');
  var hits = markets.filter(function(m) {
    return m.name.toLowerCase().indexOf(q) >= 0 || (m.pc || '').toLowerCase().replace(/\s+/g, '').indexOf(qp) === 0;
  }).slice(0, 8);
  list.hidden = false;
  list.innerHTML = hits.length ? hits.map(function(m) {
    return '<li><button type="button" data-id="' + esc(m.id) + '"><b>' + esc(m.name) + '</b><small>' +
      esc([statusLine(marketStatus(m, new Date())), m.pc].filter(Boolean).join(' · ')) + '</small></button></li>';
  }).join('') : '<li class="note">No market by that name or postcode.</li>';
  Array.prototype.forEach.call(list.querySelectorAll('button'), function(b) {
    b.onclick = function() { closeSheet(); openDetails(b.getAttribute('data-id'), true); };
  });
}

/* ===== DETAILS ===== */
function openDetails(id, fly) {
  var m = byId[id];
  if (!m) return;
  detailsId = id;
  if (onAll.some(function(r) { return r.m.id === id; })) { selId = id; syncSel(); }
  renderDetails();
  $('details').hidden = false;
  $('details-panel').scrollTop = 0;
  renderCard();
  var z = Math.max(map.getZoom(), fly ? 15 : 14);
  map.easeTo({ center: m.ll, zoom: z, offset: isPhone() ? [0, -window.innerHeight * 0.36] : [0, 0], duration: 600 });
  try { history.replaceState(null, '', '#m=' + id); } catch (e) {}
}
function closeDetails() {
  detailsId = null;
  $('details').hidden = true;
  try { history.replaceState(null, '', location.pathname + location.search); } catch (e) {}
  updateInView();
  if (listBack) { listBack = false; setMode('discover'); }
}
function renderDetails() {
  var m = byId[detailsId], now = new Date(), st = marketStatus(m, now), t = today(), k = kicker(m);
  var hToday = m.sure ? hoursOn(m, t) : null;
  var todayWord = hToday ? 'Today ' + span(hToday) : m.sure ? 'Closed today' : '';
  var next = st.state === 'open' && m.sure ? nextOpening(m, t, 1440) : null;
  var hasWeek = m.sure && Object.keys(m.days).length;
  var note = patternNote(m);
  var week = weekRows(m).map(function(r) {
    return '<tr class="' + (r.hours ? '' : 'off') + (r.dow === t.dow ? ' today' : '') + '"><td>' + r.name + '</td><td>' + (r.hours || 'Closed') + '</td></tr>';
  }).join('');
  var dates = '';
  if (m.dates) {
    var up = upcomingDates(m, t, 6);
    if (up.length) dates = '<p class="label">Coming dates</p><table class="week">' + up.map(function(r) {
      return '<tr><td>' + DAYS_SHORT[r.day.dow] + ' ' + r.day.d + ' ' + MONTHS[r.day.mo - 1] + (r.day.y !== t.y ? ' ' + r.day.y : '') + '</td><td>' + (r.hours || 'Times not listed') + '</td></tr>';
    }).join('') + '</table>';
  }
  var near = onAll.filter(function(r) { return r.m.id !== m.id; })
    .map(function(r) { return { m: r.m, line: r.line, d: distM(m.ll, r.m.ll) }; })
    .filter(function(r) { return r.d < 2500; }).sort(function(a, b) { return a.d - b.d; }).slice(0, 3);
  var lat = m.ll[1], lng = m.ll[0], nm = encodeURIComponent(m.name);
  $('details-panel').innerHTML =
    '<button type="button" class="back" id="back"><svg viewBox="0 0 24 24"><path d="M15 5l-7 7 7 7"/></svg>' + (listBack || mode === 'discover' ? 'Back to Discover' : 'Back to the map') + '</button>' +
    '<p class="kicker' + (k.fair ? ' kicker--fair' : '') + '">' + esc(k.text) + '</p>' +
    '<h2>' + esc(m.name) + '</h2>' +
    '<p class="where">' + esc([m.venue, m.pc, me ? away(m) : ''].filter(Boolean).join(' · ')) + '</p>' +
    '<div class="status' + (st.state === 'open' ? '' : ' status--off') + '"><b>' + esc(statusLine(st)) + '</b>' + (todayWord && st.state !== 'unknown' ? '<span>' + esc(todayWord) + '</span>' : '') + '</div>' +
    (next ? '<p class="note">Next: ' + DAYS_LONG[next.day.dow] + ' ' + next.day.d + ' ' + MONTHS[next.day.mo - 1] + (next.open != null ? ', ' + t12(next.open) + '–' + t12(next.close) : '') + '</p>' : '') +
    (m.approx ? '<p class="note note--warn">Times are approximate: check the website before going.</p>' : '') +
    dates +
    (hasWeek ? '<p class="label">Every week</p><table class="week">' + week + '</table>' + (note ? '<p class="note">' + esc(note) + '</p>' : '') : '') +
    (m.cats.length ? '<p class="label">What’s there</p><ul class="tags">' + m.cats.map(function(c) { return '<li>' + esc(TAG_NAMES[c] || c) + '</li>'; }).join('') + '</ul>' : '') +
    '<p class="label">Go there</p><div class="go">' +
      '<a class="btn btn--main" target="_blank" rel="noopener" href="https://citymapper.com/directions?endcoord=' + lat + ',' + lng + '&endname=' + nm + '">Citymapper</a>' +
      '<a class="btn" target="_blank" rel="noopener" href="' + esc(dirUrl(m)) + '">Google</a>' +
      '<a class="btn" target="_blank" rel="noopener" href="https://maps.apple.com/?daddr=' + lat + ',' + lng + '&q=' + nm + '&dirflg=w">Apple</a>' +
    '</div>' +
    '<div class="links">' + (m.web ? '<a href="' + esc(m.web) + '" target="_blank" rel="noopener">Website</a>' : '') + '<button type="button" id="share">Share</button></div>' +
    (near.length ? '<p class="label">Also ' + (view === 'now' ? 'open' : 'on') + ' nearby</p>' + near.map(function(r) {
      return '<button type="button" class="near-row" data-id="' + esc(r.m.id) + '"><b>' + esc(r.m.name) + '</b><span class="t">' +
        esc(r.line) + '</span><span class="d">' + Math.max(1, Math.round(r.d * 1.3 / 80)) + ' min walk</span></button>';
    }).join('') : '') +
    (m.hours ? '<p class="note">As listed: ' + esc(m.hours) + '</p>' : '') +
    sourceHtml(m);
  $('back').onclick = closeDetails;
  $('share').onclick = function() { share(m, this); };
  Array.prototype.forEach.call($('details-panel').querySelectorAll('.near-row'), function(b) { b.onclick = function() { openDetails(b.getAttribute('data-id')); }; });
}
function sourceHtml(m) {
  if (m.src === 'found') {
    var host = '', seen = (m.checked || '').split('-');
    try { host = new URL(m.source).hostname.replace(/^www\./, ''); } catch (e) {}
    return '<p class="source">From <a href="' + esc(m.source) + '" target="_blank" rel="noopener">' + esc(host || 'its listing') + '</a>' +
      (seen[2] ? ', checked ' + (+seen[2]) + ' ' + MONTHS[+seen[1] - 1] + ' ' + seen[0] : '') +
      (m.placed === 'venue' ? '. The pin is placed from the venue’s name, so it may be a little off' : '') + '. Dates change: check before a special trip.</p>';
  }
  return '<p class="source">Dates change: check the website before a special trip.</p>';
}
function share(m, btn) {
  var url = location.origin + location.pathname + '#m=' + m.id;
  if (navigator.share) { navigator.share({ title: m.name, url: url }).catch(function() {}); return; }
  if (navigator.clipboard) navigator.clipboard.writeText(url).then(function() { btn.textContent = 'Link copied'; });
}

/* ===== LOCATE ===== */
function locate() {
  if (!navigator.geolocation) return;
  var b = $('locate');
  b.classList.add('is-busy');
  navigator.geolocation.getCurrentPosition(function(pos) {
    b.classList.remove('is-busy');
    me = [pos.coords.longitude, pos.coords.latitude];
    if (!meMarker) { var el = document.createElement('div'); el.className = 'me'; meMarker = new mapboxgl.Marker({ element: el }); }
    meMarker.setLngLat(me).addTo(map);
    map.easeTo({ center: me, zoom: 14.2, offset: isPhone() ? [0, -90] : [0, 0] });
  }, function() { b.classList.remove('is-busy'); }, { enableHighAccuracy: true, timeout: 10000 });
}

/* ===== START ===== */
$('when-btn').onclick = openSheet;
Array.prototype.forEach.call(document.querySelectorAll('#modes button, #tabs button'), function(b) { b.onclick = function() { setMode(b.getAttribute('data-mode')); }; });
$('sheet-scrim').onclick = closeSheet;
$('show-btn').onclick = function() { closeSheet(); if (!inView.length && onAll.length) fitAll(); };
$('q').addEventListener('input', function() { find(this.value); });
$('locate').onclick = locate;
document.addEventListener('keydown', function(e) {
  if (e.key !== 'Escape') return;
  if (!$('sheet').hidden) closeSheet(); else if (detailsId) closeDetails();
});
document.addEventListener('gesturestart', function(e) { e.preventDefault(); });
var moveTimer;
map.on('moveend', function() { if (detailsId) return; clearTimeout(moveTimer); moveTimer = setTimeout(updateInView, 120); });
window.addEventListener('resize', function() { syncPadding(); renderTop(); renderCard(); });
setInterval(function() { recompute(); if (detailsId) renderDetails(); }, 60000);

(window.__markets || fetch('/data/markets.json?v=' + DATA_V)).then(function(r) { return r.json(); }).then(function(d) {
  markets = d.markets;
  markets.forEach(function(m) { byId[m.id] = m; });
  var go = function() {
    recompute();
    var h = location.hash.match(/^#m=(\w+)/);
    if (h && byId[h[1]]) { if (isPhone()) { listBack = true; setMode('map'); } openDetails(h[1], true); }
  };
  go();
}).catch(function() { $('count').textContent = 'Couldn’t load the markets'; });
