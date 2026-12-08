/* LDN Markets: every London street market on a map, coloured by whether it's open at the time picked.
 * Plain script, no build. The opening logic is in markets-rules.js (tested in Node). */
mapboxgl.accessToken = '__MAPBOX_TOKEN__';
var DATA_V = '__DATA_VERSION__';

var START = { center: [-0.105, 51.515], zoom: window.innerWidth <= 768 ? 10.3 : 11.2 };
var STATE_RANK = { open: 0, later: 1, closed: 2, unknown: 3 };
var COLORS = { open: '#23874f', later: '#d99a00', closed: '#9d978c', unknown: '#6f7c91' };

// What the filter chips mean: a chip matches a market carrying any of its categories.
var CATS = [
  { id: 'all', label: 'All' },
  { id: 'food', label: 'Street food', any: ['streetfood'] },
  { id: 'produce', label: 'Fresh produce', any: ['produce', 'farmers'] },
  { id: 'makers', label: 'Makers & crafts', any: ['makers', 'fashion', 'jewellery', 'fabric'] },
  { id: 'vintage', label: 'Vintage & antiques', any: ['vintage', 'antiques', 'flea'] },
  { id: 'plants', label: 'Plants & flowers', any: ['plants'] },
  { id: 'carboot', label: 'Car boots', any: ['carboot'] },
  { id: 'christmas', label: 'Christmas', any: ['christmas'] },
  { id: 'books', label: 'Books & records', any: ['books', 'music', 'records'] },
  { id: 'night', label: 'Night markets', any: ['night'] },
  { id: 'farmers', label: "Farmers'", any: ['farmers'] },
];
var TAG_NAMES = {
  produce: 'Fresh produce', farmers: "Farmers' market", streetfood: 'Street food', specialty: 'Speciality food',
  general: 'General goods', fashion: 'Clothes', jewellery: 'Jewellery', vintage: 'Vintage', antiques: 'Antiques',
  books: 'Books', music: 'Records & music', fabric: 'Fabric', night: 'Evenings',
  plants: 'Plants & flowers', makers: 'Makers & crafts', flea: 'Flea market', records: 'Records', carboot: 'Car boot sale',
  christmas: 'Christmas market', community: 'Community market', other: 'Market',
};
var MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

var markets = [];          // from data/markets.json
var byId = {};
var when = null;           // null: now; else { day: 0-6 days ahead, min: minutes after midnight }
var cat = 'all';
var query = '';
var openOnly = false;
var selectedId = null;
var me = null;             // [lng, lat] once located
var meMarker = null;

var $ = function(id) { return document.getElementById(id); };
var isPhone = function() { return window.innerWidth <= 768; };

/* ===== TIME ===== */
// The moment for a London calendar day and time.
function londonMoment(day, min) {
  var guess = Date.UTC(day.y, day.mo - 1, day.d, Math.floor(min / 60), min % 60);
  for (var i = 0; i < 2; i++) {   // correct for GMT / BST
    var p = londonParts(new Date(guess)), wall = Date.UTC(p.y, p.mo - 1, p.d, Math.floor(p.min / 60), p.min % 60);
    guess += Date.UTC(day.y, day.mo - 1, day.d, Math.floor(min / 60), min % 60) - wall;
  }
  return new Date(guess);
}
function today() { var p = londonParts(new Date()); return { y: p.y, mo: p.mo, d: p.d, dow: p.dow }; }
function moment() { return when ? londonMoment(addDays(today(), when.day), when.min) : new Date(); }
function whenWord() {
  if (!when) return 'now';
  var d = addDays(today(), when.day);
  return (when.day === 0 ? 'today' : when.day === 1 ? 'tomorrow' : DAY_NAMES_LONG[d.dow]) + ' at ' + fmtTime(when.min);
}
var DAY_NAMES_LONG = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];

/* ===== MAP ===== */
var map = new mapboxgl.Map({
  container: 'map', style: 'mapbox://styles/mapbox/light-v11', center: START.center, zoom: START.zoom,
  minZoom: 8.5, maxBounds: [[-1.2, 51.15], [0.75, 51.85]], attributionControl: true,
});
if (!isPhone()) map.addControl(new mapboxgl.NavigationControl({ showCompass: false }), 'top-right');

function featureCollection() {
  var t = moment();
  return {
    type: 'FeatureCollection',
    features: markets.filter(matches).map(function(m) {
      var st = marketStatus(m, t);
      return {
        type: 'Feature', geometry: { type: 'Point', coordinates: m.ll },
        properties: { id: m.id, name: m.name, state: st.state, rank: STATE_RANK[st.state] },
      };
    }),
  };
}

function addLayers() {
  if (map.getSource('markets')) return;
  map.addSource('markets', { type: 'geojson', data: featureCollection() });
  map.addLayer({
    id: 'm-sel', type: 'circle', source: 'markets', filter: ['==', ['get', 'id'], ''],
    paint: { 'circle-radius': ['interpolate', ['linear'], ['zoom'], 9, 11, 15, 17], 'circle-color': '#1f1b16', 'circle-opacity': .16 },
  });
  map.addLayer({
    id: 'm-dot', type: 'circle', source: 'markets',
    layout: { 'circle-sort-key': ['-', 3, ['get', 'rank']] },   // open on top
    paint: {
      'circle-radius': ['interpolate', ['linear'], ['zoom'], 9, ['match', ['get', 'state'], 'open', 5.5, 4], 15, ['match', ['get', 'state'], 'open', 10, 8]],
      'circle-color': ['match', ['get', 'state'], 'open', COLORS.open, 'later', COLORS.later, 'closed', COLORS.closed, '#ffffff'],
      'circle-stroke-color': ['match', ['get', 'state'], 'unknown', COLORS.unknown, '#ffffff'],
      'circle-stroke-width': ['match', ['get', 'state'], 'unknown', 2.5, 1.5],
    },
  });
  map.addLayer({
    id: 'm-label', type: 'symbol', source: 'markets', minzoom: 12.5,
    layout: {
      'text-field': ['get', 'name'], 'text-size': 12.5, 'text-offset': [0, 1.1], 'text-anchor': 'top',
      'text-font': ['DIN Pro Medium', 'Arial Unicode MS Regular'], 'text-max-width': 9,
      'symbol-sort-key': ['get', 'rank'],
    },
    paint: { 'text-color': '#1f1b16', 'text-halo-color': '#ffffff', 'text-halo-width': 1.6 },
  });
  map.on('click', 'm-dot', function(e) { if (e.features[0]) openCard(e.features[0].properties.id); });
  map.on('mouseenter', 'm-dot', function() { map.getCanvas().style.cursor = 'pointer'; });
  map.on('mouseleave', 'm-dot', function() { map.getCanvas().style.cursor = ''; });
  syncSel();
}
map.on('style.load', addLayers);

function syncMap() {
  var src = map.getSource('markets');
  if (src) src.setData(featureCollection());
}
function syncSel() {
  if (map.getLayer('m-sel')) map.setFilter('m-sel', ['==', ['get', 'id'], selectedId == null ? '' : selectedId]);
}

/* ===== FILTERS ===== */
function matches(m) {
  if (cat !== 'all') {
    var c = CATS.filter(function(x) { return x.id === cat; })[0];
    if (!c.any.some(function(k) { return m.cats.indexOf(k) >= 0; })) return false;
  }
  if (query) {
    var q = query.toLowerCase(), pc = m.pc.toLowerCase().replace(/\s+/g, '');
    if (m.name.toLowerCase().indexOf(q) < 0 && pc.indexOf(q.replace(/\s+/g, '')) !== 0) return false;
  }
  return true;
}

function buildChips() {
  var dc = $('day-chips'), t = today();
  var opts = [{ label: 'Now', day: null }];
  for (var i = 0; i < 7; i++) {
    var d = addDays(t, i);
    opts.push({ label: i === 0 ? 'Today' : i === 1 ? 'Tomorrow' : ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'][d.dow], sub: i > 1 ? String(d.d) : '', day: i });
  }
  dc.innerHTML = '';
  opts.forEach(function(o) {
    var b = document.createElement('button');
    b.type = 'button'; b.className = 'chip';
    b.innerHTML = o.label + (o.sub ? ' <small>' + o.sub + '</small>' : '');
    b.setAttribute('aria-pressed', String(when ? when.day === o.day : o.day === null));
    b.onclick = function() { pickDay(o.day); };
    dc.appendChild(b);
  });
  var cc = $('cat-chips');
  cc.innerHTML = '';
  CATS.forEach(function(c) {
    var b = document.createElement('button');
    b.type = 'button'; b.className = 'chip'; b.textContent = c.label;
    b.setAttribute('aria-pressed', String(cat === c.id));
    b.onclick = function() { cat = c.id; buildChips(); refresh(); };
    cc.appendChild(b);
  });
  $('time-wrap').hidden = !when;
  if (when) $('time-label').textContent = (when.day === 0 ? 'Today' : when.day === 1 ? 'Tomorrow' : DAY_NAMES_LONG[addDays(t, when.day).dow]) + ' at';
  [dc, cc].forEach(function(row) {
    var on = row.querySelector('[aria-pressed="true"]');
    if (on && on.scrollIntoView) on.scrollIntoView({ block: 'nearest', inline: 'nearest' });
  });
}

function buildTimes() {
  var s = $('time');
  for (var h = 6; h <= 23; h++) {
    [0, 30].forEach(function(mm) {
      var o = document.createElement('option');
      o.value = h * 60 + mm; o.textContent = fmtTime(h * 60 + mm);
      s.appendChild(o);
    });
  }
  s.onchange = function() { if (when) { when.min = +s.value; refresh(); } };
}

function pickDay(day) {
  if (day === null) { when = null; }
  else {
    var min = when ? when.min : 11 * 60;
    if (day === 0 && !when) {   // today: the next half hour
      var n = londonParts(new Date()).min;
      min = Math.min(23 * 60, Math.max(6 * 60, Math.ceil((n + 1) / 30) * 30));
    }
    when = { day: day, min: min };
    $('time').value = String(min);
  }
  buildChips();
  refresh();
}

/* ===== LIST ===== */
function distM(a, b) {
  var k = Math.cos(a[1] * Math.PI / 180), dx = (a[0] - b[0]) * 111320 * k, dy = (a[1] - b[1]) * 110540;
  return Math.sqrt(dx * dx + dy * dy);
}
function fmtDist(m) { return m < 950 ? Math.round(m / 50) * 50 + ' m' : (m / 1609.34).toFixed(m < 16000 ? 1 : 0) + ' mi'; }
function origin() { if (me) return me; var c = map.getCenter(); return [c.lng, c.lat]; }

function renderList() {
  var t = moment(), o = origin();
  var rows = markets.filter(matches).map(function(m) {
    return { m: m, st: marketStatus(m, t), d: distM(o, m.ll) };
  });
  var nOpen = rows.filter(function(r) { return r.st.state === 'open'; }).length;
  if (openOnly) rows = rows.filter(function(r) { return r.st.state === 'open'; });
  var dateless = function(r) { return r.st.state === 'closed' && !r.st.next ? 1 : 0; };   // nothing announced: last
  rows.sort(function(a, b) { return (STATE_RANK[a.st.state] - STATE_RANK[b.st.state]) || (dateless(a) - dateless(b)) || (a.d - b.d); });
  var total = markets.filter(matches).length;
  $('count').textContent = nOpen + ' of ' + total + ' open ' + (when ? 'then' : 'now');

  var ul = $('list');
  ul.innerHTML = '';
  if (!rows.length) {
    ul.innerHTML = '<li class="empty">' + (openOnly ? 'Nothing open ' + whenWord() + ' for this search.' : 'No markets match.') + '</li>';
    return;
  }
  var frag = document.createDocumentFragment();
  rows.forEach(function(r) {
    var li = document.createElement('li'), b = document.createElement('button');
    b.type = 'button'; b.className = 'row';
    b.innerHTML = '<span class="dot dot--' + r.st.state + '"></span>' +
      '<span class="row-name"></span><span class="row-dist">' + fmtDist(r.d) + '</span>' +
      '<span class="row-line"><span class="st st--' + r.st.state + '"></span></span>';
    b.querySelector('.row-name').textContent = r.m.name;
    b.querySelector('.st').textContent = statusLine(r.st);
    b.onclick = function() { openCard(r.m.id, true); };
    li.appendChild(b); frag.appendChild(li);
  });
  ul.appendChild(frag);
}

function refresh() {
  renderList();
  syncMap();
  if (selectedId != null) renderCard();
}

/* ===== CARD ===== */
function openCard(id, fly) {
  var m = byId[id];
  if (!m) return;
  selectedId = id;
  syncSel();
  renderCard();
  $('list-view').hidden = true;
  $('card').hidden = false;
  $('card').scrollTop = 0;
  if (isPhone()) setSheet('mid');
  if (fly) map.easeTo({ center: m.ll, zoom: Math.max(map.getZoom(), 14), offset: cardOffset(), duration: 700 });
  try { history.replaceState(null, '', '#m=' + id); } catch (e) {}
}
function cardOffset() {
  if (isPhone()) return [0, -window.innerHeight * 0.42 / 2];
  return [(380 + 16) / 2, 0];
}

function closeCard() {
  selectedId = null;
  syncSel();
  $('card').hidden = true;
  $('list-view').hidden = false;
  try { history.replaceState(null, '', location.pathname + location.search); } catch (e) {}
  renderList();
}

function esc(s) { return String(s).replace(/[&<>"]/g, function(c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]; }); }

function renderCard() {
  var m = byId[selectedId], t = moment(), st = marketStatus(m, t), p = londonParts(t);
  var week = weekRows(m).map(function(r) {
    return '<tr class="' + (r.hours ? '' : 'is-closed') + (r.dow === p.dow ? ' is-today' : '') + '"><td>' + r.name + '</td><td>' +
      (r.hours || 'Closed') + '</td></tr>';
  }).join('');
  var note = patternNote(m);
  var lat = m.ll[1], lng = m.ll[0], name = encodeURIComponent(m.name);
  var html =
    '<div class="card-top"><button class="card-back" type="button" aria-label="Back to the list" onclick="closeCard()">' +
      '<svg viewBox="0 0 24 24"><path d="M15 5l-7 7 7 7"/></svg></button>' +
      '<div><h2>' + esc(m.name) + '</h2>' + (m.pc ? '<div class="card-pc">' + esc(m.pc) + (me ? ' · ' + fmtDist(distM(me, m.ll)) + ' away' : '') + '</div>' : '') + '</div></div>' +
    '<div class="pill"><span class="dot dot--' + st.state + '"></span><span class="st st--' + st.state + '">' +
      esc(statusLine(st)) + '</span></div>' +
    (when ? '<p class="note">For ' + esc(whenWord()) + '</p>' : '') +
    datesHtml(m, p) +
    (m.sure && Object.keys(m.days).length ? '<table class="week">' + week + '</table>' + (note ? '<p class="note">' + esc(note) + '</p>' : '') : '') +
    (m.approx ? '<p class="note note--warn">Times are approximate: check the website before going.</p>' : '') +
    (m.hours ? '<p class="as-written">' + (m.sure ? 'As listed: ' : '<b>As listed:</b> ') + esc(m.hours) + '</p>' : '<p class="as-written">No hours listed.</p>') +
    (m.cats.length ? '<ul class="tags">' + m.cats.map(function(c) { return '<li>' + esc(TAG_NAMES[c] || c) + '</li>'; }).join('') + '</ul>' : '') +
    '<div class="actions">' +
      (m.web ? '<a class="btn btn--main" target="_blank" rel="noopener" href="' + esc(m.web) + '">Website</a>' : '') +
      '<button class="btn" type="button" onclick="shareMarket()" id="share-btn">Share</button>' +
    '</div>' +
    '<p class="dirs-label">Get there</p><div class="dirs">' +
      '<a class="btn" target="_blank" rel="noopener" href="https://citymapper.com/directions?endcoord=' + lat + ',' + lng + '&endname=' + name + '">Citymapper</a>' +
      '<a class="btn" target="_blank" rel="noopener" href="https://www.google.com/maps/dir/?api=1&destination=' + lat + ',' + lng + '">Google</a>' +
      '<a class="btn" target="_blank" rel="noopener" href="https://maps.apple.com/?daddr=' + lat + ',' + lng + '&q=' + name + '">Apple</a>' +
    '</div>' +
    sourceHtml(m);
  $('card').innerHTML = html;
}

// Coming dated openings (fairs), or the last one when none is announced.
function datesHtml(m, p) {
  if (!m.dates) return '';
  var rows = upcomingDates(m, { y: p.y, mo: p.mo, d: p.d, dow: p.dow }, 6);
  if (!rows.length) {
    var last = lastDate(m, { y: p.y, mo: p.mo, d: p.d });
    return '<p class="note">No dates announced yet' + (last ? ' · last on ' + last.d + ' ' + MONTHS[last.mo - 1] + ' ' + last.y : '') + '.</p>';
  }
  return '<p class="dirs-label">Coming dates</p><table class="week">' + rows.map(function(r) {
    return '<tr><td>' + DAY_NAMES_LONG[r.day.dow].slice(0, 3) + ' ' + r.day.d + ' ' + MONTHS[r.day.mo - 1] + (r.day.y !== p.y ? ' ' + r.day.y : '') +
      '</td><td>' + (r.hours || 'Times not listed') + '</td></tr>';
  }).join('') + '</table>';
}

function sourceHtml(m) {
  if (m.src === 'found') {
    var host = '';
    try { host = new URL(m.source).hostname.replace(/^www\./, ''); } catch (e) {}
    var seen = (m.checked || '').split('-');
    return '<p class="source">From <a href="' + esc(m.source) + '" target="_blank" rel="noopener">' + esc(host || 'its listing') + '</a>' +
      (seen[2] ? ', checked ' + (+seen[2]) + ' ' + MONTHS[+seen[1] - 1] + ' ' + seen[0] : '') + (m.placed === 'venue' ? '. The pin is placed from the venue’s name, so it may be a little off' : '') +
      '. Dates change: check before a special trip.</p>';
  }
  return '<p class="source">Times from the <a href="https://maps.london.gov.uk/street-markets/" target="_blank" rel="noopener">Greater London Authority’s market map</a>. Markets change: check the website before a special trip.</p>';
}

function shareMarket() {
  var url = location.origin + location.pathname + '#m=' + selectedId, m = byId[selectedId];
  if (navigator.share) { navigator.share({ title: m.name, url: url }).catch(function() {}); return; }
  if (navigator.clipboard) navigator.clipboard.writeText(url).then(function() { $('share-btn').textContent = 'Link copied'; });
}

/* ===== PHONE SHEET ===== */
var sheet = 'mid';
function setSheet(s) {
  sheet = s;
  var p = $('panel');
  p.classList.toggle('is-full', s === 'full');
  p.classList.toggle('is-low', s === 'low');
  document.body.classList.toggle('sheet-full', s === 'full');
  document.body.classList.toggle('sheet-low', s === 'low');
  $('sheet-handle').setAttribute('aria-label', s === 'full' ? 'Show less' : 'Show more');
}
(function() {
  var h = $('sheet-handle'), y0 = null, ORDER = ['low', 'mid', 'full'];
  h.addEventListener('pointerdown', function(e) { y0 = e.clientY; h.setPointerCapture(e.pointerId); });
  h.addEventListener('pointerup', function(e) {
    if (y0 === null) return;
    var dy = e.clientY - y0, i = ORDER.indexOf(sheet);
    y0 = null;
    if (Math.abs(dy) < 8) setSheet(sheet === 'full' ? 'mid' : ORDER[i + 1]);
    else setSheet(ORDER[Math.max(0, Math.min(2, i + (dy < 0 ? 1 : -1)))]);
  });
})();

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
    map.easeTo({ center: me, zoom: 13.5, offset: isPhone() ? [0, -window.innerHeight * 0.21] : [198, 0] });
    renderList();
  }, function() { b.classList.remove('is-busy'); }, { enableHighAccuracy: true, timeout: 10000 });
}

/* ===== START ===== */
$('q').addEventListener('input', function() { query = this.value.trim(); refresh(); });
$('q').addEventListener('focus', function() { if (isPhone()) setSheet('full'); });
$('open-only').addEventListener('change', function() { openOnly = this.checked; renderList(); });
$('locate').addEventListener('click', locate);
document.addEventListener('keydown', function(e) { if (e.key === 'Escape' && selectedId != null) closeCard(); });
document.addEventListener('gesturestart', function(e) { e.preventDefault(); });
var moveTimer;
map.on('moveend', function() { if (me || selectedId != null) return; clearTimeout(moveTimer); moveTimer = setTimeout(renderList, 150); });
setInterval(function() { if (!when) refresh(); }, 60000);
buildTimes();
buildChips();

(window.__markets || fetch('/data/markets.json?v=' + DATA_V)).then(function(r) { return r.json(); }).then(function(d) {
  markets = d.markets;
  markets.forEach(function(m) { byId[m.id] = m; });
  refresh();
  if (map.isStyleLoaded()) addLayers();
  var h = location.hash.match(/^#m=(\w+)/);
  if (h && byId[h[1]]) openCard(h[1], true);
}).catch(function() { $('list').innerHTML = '<li class="empty">Couldn’t load the markets. Try again in a moment.</li>'; });
