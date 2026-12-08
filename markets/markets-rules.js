/* Market opening logic: plain functions, London time, no DOM. Loaded before app.js; tests run it in Node.
 *
 * A market (from data/markets.json) has
 *   days    {"0".."6": [open, close]}  minutes after midnight; "0" is Sunday
 *   weeks   null (every week) or weeks of the month: 1-4, -1 last, -2 second to last
 *   months  null (all year) or 1-12
 *   sure    false: the hours can't be trusted, say "check the website" and never guess
 */
var LONDON_PARTS = new Intl.DateTimeFormat('en-GB', {
  timeZone: 'Europe/London', year: 'numeric', month: 'numeric', day: 'numeric',
  hour: 'numeric', minute: 'numeric', hourCycle: 'h23', weekday: 'short'
});
var WEEKDAY = { Sun: 0, Mon: 1, Tue: 2, Wed: 3, Thu: 4, Fri: 5, Sat: 6 };
var DAY_NAMES = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
var DAY_SHORT = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

// The London calendar day and time of a moment.
function londonParts(date) {
  var p = {};
  LONDON_PARTS.formatToParts(date).forEach(function(x) { p[x.type] = x.value; });
  return { y: +p.year, mo: +p.month, d: +p.day, dow: WEEKDAY[p.weekday], min: (+p.hour) * 60 + (+p.minute) };
}

function daysInMonth(y, mo) { return new Date(Date.UTC(y, mo, 0)).getUTCDate(); }

// A calendar day (y, mo, d) shifted by n days, with its weekday.
function addDays(day, n) {
  var t = new Date(Date.UTC(day.y, day.mo - 1, day.d + n));
  return { y: t.getUTCFullYear(), mo: t.getUTCMonth() + 1, d: t.getUTCDate(), dow: t.getUTCDay() };
}

function dayKey(day) { return day.y + '-' + (day.mo < 10 ? '0' : '') + day.mo + '-' + (day.d < 10 ? '0' : '') + day.d; }

// The opening hours on a calendar day, [open, close], [] when it runs that day at times not listed,
// or null when it doesn't run that day. A dated opening wins; a range limits the weekly pattern.
function hoursOn(m, day) {
  var key = dayKey(day);
  if (m.dates && m.dates[key]) return m.dates[key];
  if (m.range && (key < m.range[0] || key > m.range[1])) return null;
  var h = m.days && m.days[String(day.dow)];
  if (!h) return null;
  if (m.months && m.months.indexOf(day.mo) < 0) return null;
  if (m.weeks) {
    var dim = daysInMonth(day.y, day.mo), nth = Math.ceil(day.d / 7);
    var ok = m.weeks.some(function(w) {
      if (w === -1) return day.d + 7 > dim;
      if (w === -2) return day.d + 14 > dim && day.d + 7 <= dim;
      return w === nth;
    });
    if (!ok) return null;
  }
  return h;
}

// The next opening from a London day and time: { day, open, close, inDays } (open null: times not listed),
// within 70 days, or a dated opening later than that; else null.
function nextOpening(m, day, min) {
  for (var i = 0; i <= 70; i++) {
    var d = i ? addDays(day, i) : day, h = hoursOn(m, d);
    if (h && (i > 0 ? true : h.length && h[0] > min)) return { day: d, open: h.length ? h[0] : null, close: h.length ? h[1] : null, inDays: i };
  }
  var later = Object.keys(m.dates || {}).filter(function(k) { return k > dayKey(addDays(day, 70)); }).sort()[0];
  if (!later) return null;
  var p = later.split('-'), t = new Date(Date.UTC(+p[0], +p[1] - 1, +p[2])), hh = m.dates[later];
  var from = Date.UTC(day.y, day.mo - 1, day.d);
  return { day: { y: +p[0], mo: +p[1], d: +p[2], dow: t.getUTCDay() }, open: hh.length ? hh[0] : null,
    close: hh.length ? hh[1] : null, inDays: Math.round((t - from) / 864e5) };
}

// The last dated opening before a day, as a day, or null.
function lastDate(m, day) {
  var k = Object.keys(m.dates || {}).filter(function(x) { return x < dayKey(day); }).sort().pop();
  if (!k) return null;
  var p = k.split('-');
  return { y: +p[0], mo: +p[1], d: +p[2] };
}

// Whether a market is open at a moment:
//   { state: 'open', close }       open now, until close
//   { state: 'later', open, close } opens later the same day
//   { state: 'closed', next }      not again today (next: nextOpening(), may be null)
//   { state: 'unknown' }           hours can't be read (today: true when it runs today at times not listed)
function marketStatus(m, date) {
  if (!m.sure) return { state: 'unknown' };
  var t = londonParts(date), day = { y: t.y, mo: t.mo, d: t.d, dow: t.dow }, h = hoursOn(m, day);
  if (h && !h.length) return { state: 'unknown', today: true };
  if (h && t.min >= h[0] && t.min < h[1]) return { state: 'open', close: h[1] };
  if (h && t.min < h[0]) return { state: 'later', open: h[0], close: h[1] };
  var next = nextOpening(m, day, t.min);
  return { state: 'closed', next: next, last: next ? null : lastDate(m, day) };
}

// 600 -> "10am", 870 -> "2:30pm", 1440 -> "midnight".
function fmtTime(min) {
  if (min === 1440 || min === 0) return 'midnight';
  if (min === 720) return 'noon';
  var h = Math.floor(min / 60), mm = min % 60, ap = h >= 12 ? 'pm' : 'am';
  h = h % 12 || 12;
  return h + (mm ? ':' + (mm < 10 ? '0' : '') + mm : '') + ap;
}

// One line for a market's state: "Open until 5pm", "Opens at 10am", "Opens Sunday 8am", "Check the website".
var MONTH_SHORT = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
function statusLine(st) {
  if (st.state === 'unknown') return st.today ? 'On today · times not listed' : 'Hours unclear · check the website';
  if (st.state === 'open') return 'Open until ' + fmtTime(st.close);
  if (st.state === 'later') return 'Opens at ' + fmtTime(st.open);
  var n = st.next;
  if (!n) return st.last ? 'No dates announced · last on ' + st.last.d + ' ' + MONTH_SHORT[st.last.mo - 1] + ' ' + st.last.y : 'Closed';
  var at = n.open == null ? '' : ' ' + fmtTime(n.open);
  if (n.inDays === 0) return 'On today' + at;
  if (n.inDays === 1) return 'Opens tomorrow' + at;
  if (n.inDays < 7) return 'Opens ' + DAY_NAMES[n.day.dow] + at;
  return 'Next on ' + DAY_SHORT[n.day.dow] + ' ' + n.day.d + ' ' + MONTH_SHORT[n.day.mo - 1] + (n.inDays > 300 ? ' ' + n.day.y : '');
}

// The coming dated openings, for a card: [{ day, hours: '11am – 5pm' | null }], at most n.
function upcomingDates(m, day, n) {
  var from = dayKey(day);
  return Object.keys(m.dates || {}).filter(function(k) { return k >= from; }).sort().slice(0, n || 6).map(function(k) {
    var p = k.split('-'), t = new Date(Date.UTC(+p[0], +p[1] - 1, +p[2])), h = m.dates[k];
    return { day: { y: +p[0], mo: +p[1], d: +p[2], dow: t.getUTCDay() }, hours: h.length ? fmtTime(h[0]) + ' – ' + fmtTime(h[1]) : null };
  });
}

// The week's hours for a card: [{ dow, name, hours: '8am – 3pm' | null }], Monday first.
function weekRows(m) {
  return [1, 2, 3, 4, 5, 6, 0].map(function(dow) {
    var h = m.days && m.days[String(dow)];
    return { dow: dow, name: DAY_NAMES[dow], hours: h ? fmtTime(h[0]) + ' – ' + fmtTime(h[1]) : null };
  });
}

// "1st Sunday of the month", "Last Wednesday of the month", "Apr – Sep" for a card.
function patternNote(m) {
  var parts = [];
  if (m.weeks) {
    var W = { 1: '1st', 2: '2nd', 3: '3rd', 4: '4th', '-1': 'last', '-2': '2nd to last' };
    var w = m.weeks.map(function(x) { return W[x]; }).join(' and ');
    parts.push(w.charAt(0).toUpperCase() + w.slice(1) + ' week of the month only');
  }
  if (m.months) parts.push(MONTH_SHORT[m.months[0] - 1] + ' – ' + MONTH_SHORT[m.months[m.months.length - 1] - 1] + ' only');
  if (m.range) {
    var a = m.range[0].split('-'), b = m.range[1].split('-');
    parts.push(+a[2] + ' ' + MONTH_SHORT[a[1] - 1] + ' – ' + +b[2] + ' ' + MONTH_SHORT[b[1] - 1] + ' ' + b[0] + ' only');
  }
  return parts.join(' · ');
}

// Regular (runs every week) or occasional (monthly, on set dates, or a seasonal run), with a label for a card.
// A council-listed market with no readable times counts as regular; a found one as occasional.
function marketType(m) {
  var weekly = m.days && Object.keys(m.days).length > 0;
  if (weekly && !m.weeks && !m.range) {
    var n = Object.keys(m.days).length;
    return { type: 'regular', label: n >= 6 ? 'Daily market' : 'Weekly market' };
  }
  if (m.range) return { type: 'occasional', label: 'Seasonal market' };
  if (weekly && m.weeks) return { type: 'occasional', label: 'Monthly market' };
  if (m.dates && Object.keys(m.dates).length) return { type: 'occasional', label: 'Fair · on set dates' };
  return m.src === 'found' ? { type: 'occasional', label: 'Fair or pop-up' } : { type: 'regular', label: 'Street market' };
}

if (typeof module !== 'undefined') module.exports = {
  londonParts: londonParts, hoursOn: hoursOn, nextOpening: nextOpening, marketStatus: marketStatus,
  fmtTime: fmtTime, statusLine: statusLine, upcomingDates: upcomingDates, marketType: marketType, lastDate: lastDate, weekRows: weekRows, patternNote: patternNote, addDays: addDays
};
