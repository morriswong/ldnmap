/* LDN Markets: what's on at London's markets. One question, "what's on?", for now, today, this weekend
 * or a day picked: only markets that are on are drawn and listed; the rest are one link away.
 * Plain script, no build. The opening logic is in markets-rules.js (tested in Node). */
mapboxgl.accessToken = '__MAPBOX_TOKEN__';
var DATA_V = '__DATA_VERSION__';

var START = { center: [-0.105, 51.515], zoom: window.innerWidth <= 768 ? 10.2 : 11.3 };
var C = { on: '#e0482d', ink: '#1c1814', off: '#b3a996', paper: '#f3ece0' };

// The "what" tabs: a tab matches a market carrying any of its categories. Christmas only shows in Nov and Dec.
var WHAT = [
  { id: 'all', label: 'Everything' },
  { id: 'food', label: 'Food', any: ['streetfood', 'produce', 'farmers', 'specialty'] },
  { id: 'makers', label: 'Makers', any: ['makers', 'fashion', 'jewellery', 'fabric'] },
  { id: 'vintage', label: 'Vintage', any: ['vintage', 'antiques', 'flea', 'books', 'music', 'records'] },
  { id: 'plants', label: 'Plants', any: ['plants'] },
  { id: 'carboot', label: 'Car boots', any: ['carboot'] },
  { id: 'christmas', label: 'Christmas', any: ['christmas'], months: [11, 12] },
];
var TAG_NAMES = {
  produce: 'Fresh produce', farmers: "Farmers' market", streetfood: 'Street food', specialty: 'Speciality food',
  general: 'General goods', fashion: 'Clothes', jewellery: 'Jewellery', vintage: 'Vintage', antiques: 'Antiques',
  books: 'Books', music: 'Records & music', fabric: 'Fabric', night: 'Evenings', plants: 'Plants & flowers',
  makers: 'Makers & crafts', flea: 'Flea market', records: 'Records', carboot: 'Car boot sale',
  christmas: 'Christmas market', community: 'Community market', other: 'Market',
};
// The list's two sections: markets that run every week, and everything else.
// Fairs first: they're the ones that won't be there next week.
var SECTIONS = [
  { type: 'occasional', name: 'Fairs & pop-ups', note: 'Monthly, set dates or seasonal' },
  { type: 'regular', name: 'Regular markets', note: 'Every week' },
];
var MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
var DAYS_LONG = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
var DAYS_SHORT = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

var markets = [];          // from data/markets.json
var byId = {};
var view = 'now';          // 'now' | 'today' | 'weekend' | 'day'
var pickDay = 1;           // days ahead, for view 'day'
var daysOpen = false;      // the day picker is showing
var what = 'all';
var query = '';
var showAll = false;       // also list and draw what isn't on
var selectedId = null;
var me = null, meMarker = null;

var $ = function(id) { return document.getElementById(id); };
var isPhone = function() { return window.innerWidth <= 768; };
function esc(s) { return String(s).replace(/[&<>"]/g, function(c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]; }); }

/* ===== WHEN ===== */
function today() { var p = londonParts(new Date()); return { y: p.y, mo: p.mo, d: p.d, dow: p.dow, min: p.min }; }
function shortTime(min) { return fmtTime(min).replace(':00', ''); }
function span(h) { return h.length ? shortTime(h[0]) + '–' + shortTime(h[1]) : 'times tbc'; }

// The days the view covers: today; the coming weekend (today too, if it's Saturday or Sunday); a day picked.
function windowDays() {
  var t = today();
  if (view === 'weekend') {
    if (t.dow === 6) return [t, addDays(t, 1)];
    if (t.dow === 0) return [t];
    return [addDays(t, 6 - t.dow), addDays(t, 7 - t.dow)];
  }
  if (view === 'day') return [addDays(t, pickDay)];
  return [t];
}
function dayWord(d, t) {
  var n = Math.round((Date.UTC(d.y, d.mo - 1, d.d) - Date.UTC(t.y, t.mo - 1, t.d)) / 864e5);
  return n === 0 ? 'today' : n === 1 ? 'tomorrow' : DAYS_LONG[d.dow];
}

// Where a market stands in the current view:
//   { on: 'now' | 'soon' | 'day' | false, time: '…', sub: '…', rank }
function slot(m) {
  var t = today();
  if (view === 'now') {
    var st = marketStatus(m, new Date());
    if (st.state === 'open') return { on: 'now', time: 'till ' + shortTime(st.close), rank: 0, st: st };
    if (st.state === 'later') return { on: 'soon', time: 'from ' + shortTime(st.open), rank: 1, st: st };
    return { on: false, time: '', rank: 9, st: st };
  }
  if (!m.sure) return { on: false, rank: 9, st: { state: 'unknown' } };
  var days = windowDays(), hit = [];
  days.forEach(function(d) { var h = hoursOn(m, d); if (h) hit.push({ d: d, h: h }); });
  if (!hit.length) return { on: false, rank: 9, st: marketStatus(m, new Date()) };
  var openNow = view === 'today' && hit[0].h.length && t.min >= hit[0].h[0] && t.min < hit[0].h[1];
  if (days.length > 1) {
    return { on: 'day', rank: 2, time: hit.map(function(x) { return DAYS_SHORT[x.d.dow]; }).join(' & '),
      sub: hit.length === 1 ? span(hit[0].h) : (span(hit[0].h) === span(hit[1].h) ? span(hit[0].h) : 'times vary') };
  }
  return { on: openNow ? 'now' : 'day', rank: openNow ? 0 : 2, time: span(hit[0].h), sub: openNow ? 'open now' : '',
    start: hit[0].h.length ? hit[0].h[0] : 9999 };
}

function headlineWords() {
  var t = today(), d = windowDays();
  if (view === 'now') return 'on now';
  if (view === 'today') return 'on today';
  if (view === 'weekend') return 'on this weekend';
  return 'on ' + dayWord(d[0], t);
}
function sublineText(counts) {
  var t = today(), d = windowDays();
  var fairs = counts.fairs ? ' · ' + counts.fairs + (counts.fairs === 1 ? ' fair or pop-up' : ' fairs & pop-ups') : '';
  if (view === 'now') return (counts.fairs ? counts.fairs + (counts.fairs === 1 ? ' fair or pop-up · ' : ' fairs & pop-ups · ') : '') +
    (counts.soon ? '<span class="ring"></span>' + counts.soon + ' more later today' : 'nothing else later today');
  if (view === 'weekend') return d.map(function(x) { return DAYS_SHORT[x.dow] + ' ' + x.d + ' ' + MONTHS[x.mo - 1]; }).join(' & ') + fairs;
  return DAYS_LONG[d[0].dow] + ' ' + d[0].d + ' ' + MONTHS[d[0].mo - 1] + fairs;
}

function buildWhen() {
  var w = $('when');
  w.innerHTML = '';
  [['now', 'Now'], ['today', 'Today'], ['weekend', 'This weekend']].forEach(function(o) {
    var b = document.createElement('button');
    b.type = 'button'; b.textContent = o[1];
    b.setAttribute('aria-pressed', String(view === o[0]));
    b.onclick = function() { view = o[0]; daysOpen = false; buildWhen(); refresh(); };
    w.appendChild(b);
  });
  var p = document.createElement('button');
  p.type = 'button'; p.className = 'pick';
  p.textContent = view === 'day' ? DAYS_SHORT[addDays(today(), pickDay).dow] + ' ' + addDays(today(), pickDay).d : 'Pick a day';
  p.setAttribute('aria-pressed', String(view === 'day'));
  p.setAttribute('aria-expanded', String(daysOpen));
  p.onclick = function() { daysOpen = !daysOpen; buildWhen(); };
  w.appendChild(p);

  var ds = $('days'), t = today();
  ds.hidden = !daysOpen;
  ds.innerHTML = '';
  if (!daysOpen) return;
  for (var i = 1; i <= 13; i++) (function(i) {
    var d = addDays(t, i), b = document.createElement('button');
    b.type = 'button';
    b.innerHTML = DAYS_SHORT[d.dow] + '<b>' + d.d + '</b>';
    b.setAttribute('aria-pressed', String(view === 'day' && pickDay === i));
    b.setAttribute('aria-label', DAYS_LONG[d.dow] + ' ' + d.d + ' ' + MONTHS[d.mo - 1]);
    b.onclick = function() { view = 'day'; pickDay = i; daysOpen = false; buildWhen(); refresh(); };
    ds.appendChild(b);
  })(i);
}

function buildWhat() {
  var w = $('what'), mo = today().mo;
  w.innerHTML = '';
  WHAT.forEach(function(c) {
    if (c.months && c.months.indexOf(mo) < 0 && what !== c.id) return;
    var b = document.createElement('button');
    b.type = 'button'; b.textContent = c.label;
    b.setAttribute('aria-pressed', String(what === c.id));
    b.onclick = function() { what = c.id; buildWhat(); refresh(); };
    w.appendChild(b);
  });
}

function matches(m) {
  if (what !== 'all') {
    var c = WHAT.filter(function(x) { return x.id === what; })[0];
    if (!c.any.some(function(k) { return m.cats.indexOf(k) >= 0; })) return false;
  }
  if (query) {
    var q = query.toLowerCase(), pc = m.pc.toLowerCase().replace(/\s+/g, '');
    if (m.name.toLowerCase().indexOf(q) < 0 && pc.indexOf(q.replace(/\s+/g, '')) !== 0) return false;
  }
  return true;
}
function kindLabel(m) {
  for (var i = 1; i < WHAT.length; i++) if (WHAT[i].any.some(function(k) { return m.cats.indexOf(k) >= 0; })) return WHAT[i].label;
  return '';
}

/* ===== MAP ===== */
var map = new mapboxgl.Map({
  container: 'map', style: 'mapbox://styles/mapbox/light-v11', center: START.center, zoom: START.zoom,
  minZoom: 8.5, maxBounds: [[-1.2, 51.15], [0.75, 51.85]],
});
if (!isPhone()) map.addControl(new mapboxgl.NavigationControl({ showCompass: false }), 'top-right');

var rowsCache = [];
function featureCollection() {
  return {
    type: 'FeatureCollection',
    features: rowsCache.filter(function(r) { return r.s.on || showAll; }).map(function(r) {
      return { type: 'Feature', geometry: { type: 'Point', coordinates: r.m.ll },
        properties: { id: r.m.id, name: r.m.name, on: r.s.on || 'off', occ: r.t === 'occasional' ? 1 : 0 } };
    }),
  };
}
function addLayers() {
  if (map.getSource('markets')) return;
  map.addSource('markets', { type: 'geojson', data: featureCollection() });
  var R = function(a, b) { return ['interpolate', ['linear'], ['zoom'], 9, a, 15, b]; };
  map.addLayer({ id: 'm-sel', type: 'circle', source: 'markets', filter: ['==', ['get', 'id'], ''],
    paint: { 'circle-radius': R(13, 22), 'circle-color': C.on, 'circle-opacity': .18 } });
  map.addLayer({ id: 'm-dot', type: 'circle', source: 'markets',
    layout: { 'circle-sort-key': ['match', ['get', 'on'], 'off', 0, 'soon', 1, 2] },
    paint: {
      'circle-radius': ['interpolate', ['linear'], ['zoom'], 9, ['match', ['get', 'on'], 'off', 2.5, 5], 15, ['match', ['get', 'on'], 'off', 5, 10]],
      'circle-color': ['match', ['get', 'on'], 'now', C.on, 'day', C.on, 'soon', '#ffffff', C.off],
      'circle-stroke-color': ['case', ['==', ['get', 'occ'], 1], C.ink, ['==', ['get', 'on'], 'soon'], C.on, '#ffffff'],
      'circle-stroke-width': ['case', ['==', ['get', 'on'], 'off'], 0.75, ['==', ['get', 'occ'], 1], 2.5, ['==', ['get', 'on'], 'soon'], 2.5, 1.5],
    } });
  map.addLayer({ id: 'm-label', type: 'symbol', source: 'markets', minzoom: 12.5, filter: ['!=', ['get', 'on'], 'off'],
    layout: { 'text-field': ['get', 'name'], 'text-size': 12.5, 'text-offset': [0, 1.1], 'text-anchor': 'top',
      'text-font': ['DIN Pro Medium', 'Arial Unicode MS Regular'], 'text-max-width': 9 },
    paint: { 'text-color': C.ink, 'text-halo-color': '#ffffff', 'text-halo-width': 1.6 } });
  map.on('click', 'm-dot', function(e) { if (e.features[0]) openCard(e.features[0].properties.id); });
  map.on('mouseenter', 'm-dot', function() { map.getCanvas().style.cursor = 'pointer'; });
  map.on('mouseleave', 'm-dot', function() { map.getCanvas().style.cursor = ''; });
  syncSel();
}
map.on('style.load', addLayers);
function syncMap() { var s = map.getSource('markets'); if (s) s.setData(featureCollection()); }
function syncSel() { if (map.getLayer('m-sel')) map.setFilter('m-sel', ['==', ['get', 'id'], selectedId == null ? '' : selectedId]); }

/* ===== LIST ===== */
function distM(a, b) {
  var k = Math.cos(a[1] * Math.PI / 180), dx = (a[0] - b[0]) * 111320 * k, dy = (a[1] - b[1]) * 110540;
  return Math.sqrt(dx * dx + dy * dy);
}
function fmtDist(m) { return m < 950 ? Math.round(m / 50) * 50 + ' m' : (m / 1609.34).toFixed(m < 16000 ? 1 : 0) + ' mi'; }
function origin() { if (me) return me; var c = map.getCenter(); return [c.lng, c.lat]; }
function area(m) { return (m.pc || '').split(' ')[0]; }

function render() {
  var o = origin();
  rowsCache = markets.filter(matches).map(function(m) { return { m: m, s: slot(m), d: distM(o, m.ll), t: marketType(m).type }; });
  var on = rowsCache.filter(function(r) { return r.s.on; });
  var off = rowsCache.filter(function(r) { return !r.s.on; });
  var counts = {
    main: on.filter(function(r) { return r.s.on !== 'soon'; }).length,
    soon: on.filter(function(r) { return r.s.on === 'soon'; }).length,
    nowOpen: on.filter(function(r) { return r.s.on === 'now'; }).length,
    fairs: on.filter(function(r) { return r.s.on !== 'soon' && r.t === 'occasional'; }).length,
  };
  on.sort(function(a, b) { return (a.s.rank - b.s.rank) || (a.d - b.d); });
  off.sort(function(a, b) { return a.d - b.d; });

  $('headline').innerHTML = '<span class="n">' + counts.main + '</span> ' + headlineWords();
  $('subline').innerHTML = sublineText(counts);

  var ol = $('list');
  ol.innerHTML = '';
  var frag = document.createDocumentFragment(), i = 0;
  SECTIONS.forEach(function(sec) {
    var a = on.filter(function(r) { return r.t === sec.type; }), b = showAll ? off.filter(function(r) { return r.t === sec.type; }) : [];
    if (!a.length && !b.length) return;
    var h = document.createElement('li');
    h.className = 'section section--' + sec.type;
    h.innerHTML = '<span class="section-name">' + sec.name + '</span><span class="section-n">' + a.length + ' ' +
      'on' + '</span><span class="section-note">' + sec.note + '</span>';
    frag.appendChild(h);
    a.concat(b).forEach(function(r) { frag.appendChild(rowEl(r, i++)); });
  });
  ol.appendChild(frag);
  if (!on.length && !showAll) {
    ol.innerHTML = '<li class="empty">' + (query ? 'Nothing called “' + esc(query) + '” is ' + headlineWords() + '.' :
      'Nothing ' + headlineWords() + (what !== 'all' ? ' in ' + WHAT.filter(function(c) { return c.id === what; })[0].label.toLowerCase() : '') +
      '. Try another day, or this weekend.') + '</li>';
  }
  var unclear = off.filter(function(r) { return r.s.st && r.s.st.state === 'unknown'; }).length;
  $('rest').innerHTML = off.length ? (showAll ?
    '<button type="button" onclick="setShowAll(false)">Hide the ' + off.length + ' that aren’t on</button>' :
    off.length + ' more aren’t on' + (view === 'now' ? ' now' : ' then') + (unclear ? ', ' + unclear + ' of them with unclear hours' : '') +
      '. <button type="button" onclick="setShowAll(true)">Show them too</button>') : '';
  syncMap();
}
function setShowAll(v) { showAll = v; render(); }

function rowEl(r, i) {
  var li = document.createElement('li'), b = document.createElement('button');
  b.type = 'button';
  b.className = 'row' + (r.s.on === 'soon' ? ' row--soon' : r.s.on ? '' : ' row--off');
  b.style.setProperty('--i', Math.min(i, 20));
  var time = r.s.on ? r.s.time : (r.s.st ? statusLine(r.s.st).replace(/^Opens /, '').replace(/^Next on /, '') : '');
  if (!r.s.on && r.s.st && r.s.st.state === 'unknown') time = 'hours unclear';
  if (!r.s.on && r.s.st && r.s.st.state === 'closed' && !r.s.st.next) time = 'no dates';
  b.innerHTML = '<span class="row-time"></span><span class="row-name"></span><span class="row-meta"></span>';
  b.querySelector('.row-time').innerHTML = esc(time) + (r.s.sub ? '<small>' + esc(r.s.sub) + '</small>' : '');
  b.querySelector('.row-name').textContent = r.m.name;
  b.querySelector('.row-meta').textContent = [area(r.m), fmtDist(r.d), kindLabel(r.m)].filter(Boolean).join(' · ');
  b.onclick = function() { openCard(r.m.id, true); };
  li.appendChild(b);
  return li;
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
  if (isPhone() && sheet === 'low') setSheet('mid');
  if (fly) map.easeTo({ center: m.ll, zoom: Math.max(map.getZoom(), 14), offset: cardOffset(), duration: 700 });
  try { history.replaceState(null, '', '#m=' + id); } catch (e) {}
}
function cardOffset() { return isPhone() ? [0, -window.innerHeight * 0.25] : [0, 0]; }
function closeCard() {
  selectedId = null;
  syncSel();
  $('card').hidden = true;
  $('list-view').hidden = false;
  try { history.replaceState(null, '', location.pathname + location.search); } catch (e) {}
  render();
}

function renderCard() {
  var m = byId[selectedId], now = new Date(), st = marketStatus(m, now), p = londonParts(now);
  var note = patternNote(m), lat = m.ll[1], lng = m.ll[0], name = encodeURIComponent(m.name);
  var hasWeek = m.sure && Object.keys(m.days).length;
  var week = weekRows(m).map(function(r) {
    return '<tr class="' + (r.hours ? '' : 'is-closed') + (r.dow === p.dow ? ' is-today' : '') + '"><td>' + r.name +
      (r.dow === p.dow ? ' · today' : '') + '</td><td>' + (r.hours || 'Closed') + '</td></tr>';
  }).join('');
  $('card').innerHTML =
    '<button class="card-back" type="button" onclick="closeCard()"><svg viewBox="0 0 24 24"><path d="M15 5l-7 7 7 7"/></svg>What’s on</button>' +
    '<p class="kicker kicker--' + marketType(m).type + '">' + esc(marketType(m).label) + '</p>' +
    '<h2>' + esc(m.name) + '</h2>' +
    '<div class="card-where">' + esc([m.venue, m.pc].filter(Boolean).join(' · ')) + (me ? ' · ' + fmtDist(distM(me, m.ll)) + ' away' : '') + '</div>' +
    '<p class="status status--' + st.state + '"><i></i>' + esc(statusLine(st)) + '</p>' +
    (m.approx ? '<p class="note note--warn">Times are approximate: check the website before going.</p>' : '') +
    datesHtml(m, p) +
    (hasWeek ? '<p class="label">Every week</p><table class="week">' + week + '</table>' + (note ? '<p class="note">' + esc(note) + '</p>' : '') : '') +
    (m.hours ? '<p class="as-written">As listed: ' + esc(m.hours) + '</p>' : '') +
    (m.cats.length ? '<ul class="tags">' + m.cats.map(function(c) { return '<li>' + esc(TAG_NAMES[c] || c) + '</li>'; }).join('') + '</ul>' : '') +
    '<div class="actions">' +
      (m.web ? '<a class="btn btn--main" target="_blank" rel="noopener" href="' + esc(m.web) + '">Website</a>' : '') +
      '<button class="btn" type="button" onclick="shareMarket()" id="share-btn">Share</button>' +
    '</div>' +
    '<p class="label">Get there</p><div class="dirs">' +
      '<a class="btn" target="_blank" rel="noopener" href="https://citymapper.com/directions?endcoord=' + lat + ',' + lng + '&endname=' + name + '">Citymapper</a>' +
      '<a class="btn" target="_blank" rel="noopener" href="https://www.google.com/maps/dir/?api=1&destination=' + lat + ',' + lng + '">Google</a>' +
      '<a class="btn" target="_blank" rel="noopener" href="https://maps.apple.com/?daddr=' + lat + ',' + lng + '&q=' + name + '">Apple</a>' +
    '</div>' + sourceHtml(m);
}

// Coming dated openings (fairs), or the last one when none is announced.
function datesHtml(m, p) {
  if (!m.dates) return '';
  var rows = upcomingDates(m, { y: p.y, mo: p.mo, d: p.d, dow: p.dow }, 6);
  if (!rows.length) {
    var last = lastDate(m, { y: p.y, mo: p.mo, d: p.d });
    return '<p class="note">No dates announced yet' + (last ? '. Last on ' + last.d + ' ' + MONTHS[last.mo - 1] + ' ' + last.y : '') + '.</p>';
  }
  return '<p class="label">Coming dates</p><table class="week">' + rows.map(function(r) {
    return '<tr><td>' + DAYS_SHORT[r.day.dow] + ' ' + r.day.d + ' ' + MONTHS[r.day.mo - 1] + (r.day.y !== p.y ? ' ' + r.day.y : '') +
      '</td><td>' + (r.hours || 'Times not listed') + '</td></tr>';
  }).join('') + '</table>';
}

function sourceHtml(m) {
  if (m.src === 'found') {
    var host = '', seen = (m.checked || '').split('-');
    try { host = new URL(m.source).hostname.replace(/^www\./, ''); } catch (e) {}
    return '<p class="source">From <a href="' + esc(m.source) + '" target="_blank" rel="noopener">' + esc(host || 'its listing') + '</a>' +
      (seen[2] ? ', checked ' + (+seen[2]) + ' ' + MONTHS[+seen[1] - 1] + ' ' + seen[0] : '') +
      (m.placed === 'venue' ? '. The pin is placed from the venue’s name, so it may be a little off' : '') + '. Dates change: check before a special trip.</p>';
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

/* ===== SEARCH, LOCATE ===== */
$('search-btn').addEventListener('click', function() {
  var open = $('search').hidden;
  $('search').hidden = !open;
  this.setAttribute('aria-expanded', String(open));
  if (selectedId != null) closeCard();
  if (open) { if (isPhone()) setSheet('full'); $('q').focus(); }
  else { $('q').value = ''; query = ''; render(); }
});
$('q').addEventListener('input', function() { query = this.value.trim(); render(); });

function locate() {
  if (!navigator.geolocation) return;
  var b = $('locate');
  b.classList.add('is-busy');
  navigator.geolocation.getCurrentPosition(function(pos) {
    b.classList.remove('is-busy');
    me = [pos.coords.longitude, pos.coords.latitude];
    if (!meMarker) { var el = document.createElement('div'); el.className = 'me'; meMarker = new mapboxgl.Marker({ element: el }); }
    meMarker.setLngLat(me).addTo(map);
    map.easeTo({ center: me, zoom: 13.5, offset: isPhone() ? [0, -window.innerHeight * 0.25] : [0, 0] });
    render();
  }, function() { b.classList.remove('is-busy'); }, { enableHighAccuracy: true, timeout: 10000 });
}
$('locate').addEventListener('click', locate);

/* ===== START ===== */
document.addEventListener('keydown', function(e) { if (e.key === 'Escape' && selectedId != null) closeCard(); });
document.addEventListener('gesturestart', function(e) { e.preventDefault(); });
var moveTimer;
map.on('moveend', function() { if (me || selectedId != null) return; clearTimeout(moveTimer); moveTimer = setTimeout(render, 150); });
setInterval(function() { if (selectedId == null) render(); else renderCard(); }, 60000);
buildWhen();
buildWhat();

(window.__markets || fetch('/data/markets.json?v=' + DATA_V)).then(function(r) { return r.json(); }).then(function(d) {
  markets = d.markets;
  markets.forEach(function(m) { byId[m.id] = m; });
  render();
  if (map.isStyleLoaded()) addLayers();
  var h = location.hash.match(/^#m=(\w+)/);
  if (h && byId[h[1]]) openCard(h[1], true);
}).catch(function() { $('list').innerHTML = '<li class="empty">Couldn’t load the markets. Try again in a moment.</li>'; });
