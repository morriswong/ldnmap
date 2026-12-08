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

// The opening hours on a calendar day, [open, close], or null when it doesn't run that day.
function hoursOn(m, day) {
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

// The next opening from a London day and time: { day, open, close, inDays } within 70 days, or null.
function nextOpening(m, day, min) {
  for (var i = 0; i <= 70; i++) {
    var d = i ? addDays(day, i) : day, h = hoursOn(m, d);
    if (h && (i > 0 || h[0] > min)) return { day: d, open: h[0], close: h[1], inDays: i };
  }
  return null;
}

// Whether a market is open at a moment:
//   { state: 'open', close }       open now, until close
//   { state: 'later', open, close } opens later the same day
//   { state: 'closed', next }      not again today (next: nextOpening(), may be null)
//   { state: 'unknown' }           hours can't be read
function marketStatus(m, date) {
  if (!m.sure) return { state: 'unknown' };
  var t = londonParts(date), day = { y: t.y, mo: t.mo, d: t.d, dow: t.dow }, h = hoursOn(m, day);
  if (h && t.min >= h[0] && t.min < h[1]) return { state: 'open', close: h[1] };
  if (h && t.min < h[0]) return { state: 'later', open: h[0], close: h[1] };
  return { state: 'closed', next: nextOpening(m, day, t.min) };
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
function statusLine(st) {
  if (st.state === 'unknown') return 'Hours unclear · check the website';
  if (st.state === 'open') return 'Open until ' + fmtTime(st.close);
  if (st.state === 'later') return 'Opens at ' + fmtTime(st.open);
  var n = st.next;
  if (!n) return 'Closed';
  if (n.inDays === 1) return 'Opens tomorrow ' + fmtTime(n.open);
  if (n.inDays < 7) return 'Opens ' + DAY_NAMES[n.day.dow] + ' ' + fmtTime(n.open);
  return 'Opens ' + DAY_SHORT[n.day.dow] + ' ' + n.day.d + ' ' +
    ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][n.day.mo - 1];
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
  if (m.months) {
    var M = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    parts.push(M[m.months[0] - 1] + ' – ' + M[m.months[m.months.length - 1] - 1] + ' only');
  }
  return parts.join(' · ');
}

if (typeof module !== 'undefined') module.exports = {
  londonParts: londonParts, hoursOn: hoursOn, nextOpening: nextOpening, marketStatus: marketStatus,
  fmtTime: fmtTime, statusLine: statusLine, weekRows: weekRows, patternNote: patternNote, addDays: addDays
};
