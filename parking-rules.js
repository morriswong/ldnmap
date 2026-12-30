// Parking rules for the parking layer: pure functions, no DOM or map.
// Loaded with a plain <script> before app.js, and by tests/parking.test.mjs in Node.
// Rules come from data/parking/rules.json; see data/parking/README.md for the format.
// Rule keys are "<borough id>:<zone>" (e.g. "hf:E") or "<borough id>:<street rule>" ("hf:K-Richford").

var parkingRules = null;

function setParkingRules(rules) { parkingRules = rules; }

// The rule for a key, or null.
function parkingRule(key) {
  return (parkingRules && parkingRules.rules[key]) || null;
}

function hhmmToMinutes(s) {
  var p = s.split(':');
  return Number(p[0]) * 60 + Number(p[1]);
}

// True when `day` (0 = Sun … 6 = Sat) and `minutes` after midnight fall in any period.
// `from` is inclusive and `to` exclusive.
function inPeriods(periods, day, minutes) {
  return (periods || []).some(function(p) {
    return p.days.indexOf(day) !== -1 &&
      minutes >= hhmmToMinutes(p.from) && minutes < hhmmToMinutes(p.to);
  });
}

// A rule's bank holiday policy: its own `bankHolidays`, else its borough's ('free' | 'charged'),
// or null when the council's bank holiday rules aren't in the data.
function bankHolidayPolicy(rule) {
  if (rule.bankHolidays) return rule.bankHolidays;
  var b = parkingRules && parkingRules.boroughs[rule.borough];
  return (b && b.bankHolidays) || null;
}

// Status of a rule at a London day and time: 'ctrl' (pay or permit), 'free', 'permit'
// (permit holders only), or 'unknown' when the council's hours could not be read into
// periods (the card then shows the council's own text instead) or the time falls in the
// rule's `unsure` periods. Unknown keys are 'unknown'.
// `bankHoliday` is false, true, or the holiday's 'MM-DD' (needed for `bankHolidayExcept`).
// On a bank holiday: event-day hours win when it's also an event day (`event.bankHolidayPeriods`, where
// the council gives those days their own); otherwise a 'free'
// policy is free, 'charged' keeps the normal hours (except on `bankHolidayExcept` dates), and
// with no policy in the data anything that would be controlled is 'unknown', never a guess.
function isControlled(ruleKey, day, minutes, eventDay, bankHoliday) {
  var rule = parkingRule(ruleKey);
  if (!rule) return 'unknown';
  var isEvent = eventDay && rule.event;
  var periods = isEvent ? (bankHoliday && rule.event.bankHolidayPeriods) || rule.event.periods : rule.periods;
  if (!periods) return 'unknown';
  var holidayRules = bankHoliday && !isEvent;
  if (holidayRules) {
    var policy = bankHolidayPolicy(rule);
    if (policy === 'free') return 'free';
    if (policy === 'charged' && typeof bankHoliday === 'string' &&
        (rule.bankHolidayExcept || []).indexOf(bankHoliday) !== -1) return 'free';
  }
  if (inPeriods(rule.unsure, day, minutes)) return 'unknown';   // e.g. two zones drawn as one that differ here
  var status;
  if (inPeriods(rule.permit, day, minutes)) status = 'permit';
  else if (!inPeriods(periods, day, minutes)) status = 'free';
  else status = rule.permitOnly ? 'permit' : 'ctrl';
  // No policy, or 'unknown' (a council that varies by zone or day): never guess.
  if (holidayRules && bankHolidayPolicy(rule) !== 'charged' && status !== 'free') return 'unknown';
  return status;
}

// When a rule's status next changes after `day`/`minutes`, within a week: { day, minutes, status,
// inDays (0 = the same day) },
// or null if it never changes. Only the starting day is treated as an event day or bank holiday, unless
// `laterHolidays` says which of the days after it are: laterHolidays[0] is the next day's 'MM-DD', or false.
function nextChange(ruleKey, day, minutes, eventDay, bankHoliday, laterHolidays) {
  var now = isControlled(ruleKey, day, minutes, eventDay, bankHoliday);
  for (var step = 1; step <= 7 * 1440; step++) {
    var t = minutes + step;
    var d = (day + Math.floor(t / 1440)) % 7, m = t % 1440;
    var sameDay = t < 1440;
    var holiday = sameDay ? bankHoliday : (laterHolidays && laterHolidays[Math.floor(t / 1440) - 1]) || false;
    var s = isControlled(ruleKey, d, m, sameDay && eventDay, holiday);
    if (s !== now) return { day: d, minutes: m, status: s, inDays: Math.floor(t / 1440) };
  }
  return null;
}

// A London date as 'YYYY-MM-DD'.
// The formatters are made once: building an Intl.DateTimeFormat is slow (more so on a phone), and
// the map colours every zone through these.
var LONDON_DATE_FMT = new Intl.DateTimeFormat('en-GB', {
  timeZone: 'Europe/London', year: 'numeric', month: '2-digit', day: '2-digit'
});
var LONDON_DAY_TIME_FMT = new Intl.DateTimeFormat('en-GB', {
  timeZone: 'Europe/London', weekday: 'short', hour: '2-digit', minute: '2-digit', hourCycle: 'h23'
});
function londonDate(date) {
  var parts = LONDON_DATE_FMT.formatToParts(date);
  var get = function(type) { return parts.filter(function(p) { return p.type === type; })[0].value; };
  return get('year') + '-' + get('month') + '-' + get('day');
}

// The bank holiday's 'MM-DD' if the London date of `date` is an England and Wales bank holiday
// (rules.json `bankHolidays`), else false.
function bankHolidayOn(date) {
  var iso = londonDate(date);
  var list = (parkingRules && parkingRules.bankHolidays) || [];
  return list.indexOf(iso) !== -1 ? iso.slice(5) : false;
}

// The day and minutes after midnight in London for a Date.
function londonDayTime(date) {
  var parts = LONDON_DAY_TIME_FMT.formatToParts(date);
  var get = function(type) { return parts.filter(function(p) { return p.type === type; })[0].value; };
  var day = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'].indexOf(get('weekday'));
  return { day: day, minutes: Number(get('hour')) * 60 + Number(get('minute')) };
}

// Pay-to-park cost in pounds for a stay, at an hourly rate plus any per-hour surcharge.
function parkingCost(perHour, minutes, surcharge, surchargePerHour) {
  var rate = perHour + (surcharge ? surchargePerHour : 0);
  return Math.round(rate * minutes / 60 * 100) / 100;
}

// Minutes for a rule's maxStay text ('4 hours', '90 minutes', '1 hour', '1.5 hours',
// '1 hour 30 minutes', '2 hours (pay and display bays)'), or null when there is none or it can't
// be read as one length. Texts with a choice ('2 or 4 hours') or several clauses
// ('6 hours in …; 2 hours in other bays') are null: never guess which applies.
function maxStayMinutes(text) {
  if (typeof text !== 'string') return null;
  var s = text.replace(/\([^()]*\)/g, ' ').trim().toLowerCase();   // drop '(pay and display bays)'
  var m = /^(\d+(?:\.\d+)?)\s*(hours?|hrs?|h)(?:\s+(\d+)\s*(?:minutes?|mins?|m))?$/.exec(s);
  if (m) {
    var total = Number(m[1]) * 60 + (m[3] ? Number(m[3]) : 0);
    return total > 0 && total === Math.round(total) ? total : null;
  }
  m = /^(\d+)\s*(?:minutes?|mins?|m)$/.exec(s);
  if (m && Number(m[1]) > 0) return Number(m[1]);
  return null;
}

// Minutes after midnight where a rule's status can change: every period edge (normal, event,
// permit, unsure), plus 0. Between two of these the status is constant for a given day.
function ruleChangePoints(rule) {
  var all = (rule.periods || []).concat(rule.permit || [], rule.unsure || [],
    rule.event && rule.event.periods ? rule.event.periods : []);
  var pts = [0];
  all.forEach(function(p) { pts.push(hhmmToMinutes(p.from), hhmmToMinutes(p.to)); });
  pts.sort(function(a, b) { return a - b; });
  return pts.filter(function(v, i) { return v < 1440 && (i === 0 || v !== pts[i - 1]); });
}

// The labels a tariff's options get: 'Band 1 (0 g/km)', 'Electric'.
var TARIFF_FUEL_LABELS = { electric: 'Electric', petrol: 'Petrol', diesel: 'Diesel', other: 'Other' };
function tariffBandLabel(b, i) {
  // '0 g/km (<1)' → '0 g/km'; '>138 g/km, pre-March-2001 and non-Euro-6 diesel' → '>138 g/km'
  var co2 = typeof b.co2 === 'string' ? b.co2.replace(/\([^()]*\)/g, ' ').split(/[,;]/)[0].replace(/\s+/g, ' ').trim() : '';
  var name = b.band != null && b.band !== '' ? 'Band ' + b.band : co2 ? '' : 'Band ' + (i + 1);
  return name && co2 ? name + ' (' + co2 + ')' : name || co2;
}
function tariffRate(x) { return typeof x === 'number' && isFinite(x) && x >= 0; }

// A range tariff over options [{label, perHour}], or null when none has a price.
function tariffOver(basis, options, note, url) {
  options = options.filter(function(o) { return tariffRate(o.perHour); });
  if (!options.length) return null;
  var rates = options.map(function(o) { return o.perHour; });
  var min = Math.min.apply(null, rates), max = Math.max.apply(null, rates);
  return { min: min, max: max, exact: min === max, basis: basis, by: basis === 'fuel' ? 'fuel' : 'emissions',
    bands: options, note: note || null, url: url || null };
}

// The hourly price for a rule, or null when the data has none:
// { min, max (null for a 'from' price), exact (min === max and certain),
//   basis: 'zone' | 'flat' | 'bands' | 'fuel' | 'range' | 'from', by: 'emissions' | 'fuel' | words | null (what a
//   range depends on), bands ([{label, perHour}] for bands/fuel, else null), note, url }.
// Precedence: the rule's own price.bands, then its price.perHour (exact unless the borough prices
// by emissions band or fuel, when it's the cheapest band: a 'from' price), then the borough's flat
// rate, its published range (charges.range: basis 'range', or 'from' with no top, `by` its own
// words), its emissions bands, its fuel rates. A range comes first because a borough with both has
// streets its bands or fuel rates leave out (Croydon, Ealing, Kensington & Chelsea). A rule's own
// price.range or price.byFuel (Hackney) is used in place of the borough's prices. 'zone'/'note'
// boroughs without any of these: null.
function ruleTariff(ruleKey) {
  var rule = parkingRule(ruleKey);
  if (!rule) return null;
  var boroughs = (parkingRules && parkingRules.boroughs) || {};
  var borough = boroughs[rule.borough || String(ruleKey).split(':')[0]] || {};
  var c = borough.charges || {};
  var own = rule.price || {};
  var note = own.note || c.note, url = own.url || c.url;
  if (own.byFuel || own.range) c = { byFuel: own.byFuel, range: own.range };
  var bBands = (c.bands || []).filter(function(b) { return b && tariffRate(b.perHour); });
  var bFuel = c.byFuel ? Object.keys(c.byFuel).filter(function(k) { return tariffRate(c.byFuel[k]); }) : [];
  if (own.bands && own.bands.length) {
    var t = tariffOver('bands', own.bands.map(function(b, i) { return { label: tariffBandLabel(b, i), perHour: b.perHour }; }), note, url);
    if (t) return t;
  }
  if (tariffRate(own.perHour)) {
    var from = bBands.length > 0 || bFuel.length > 0;
    return { min: own.perHour, max: from ? null : own.perHour, exact: !from, basis: from ? 'from' : 'zone',
      by: from ? (bBands.length ? 'emissions' : 'fuel') : null, bands: null, note: note || null, url: url || null };
  }
  if (tariffRate(c.perHour) && (c.model === 'flat' || !c.model) && !bBands.length && !bFuel.length) {
    return { min: c.perHour, max: c.perHour, exact: true, basis: 'flat', by: null, bands: null,
      note: note || null, url: url || null };
  }
  // Prices that go by street, with a published lowest (and maybe highest) hourly rate:
  // charges.range { min, max (null: a 'from' price), by (what it depends on, in words) }.
  if (c.range && tariffRate(c.range.min)) {
    var hi = tariffRate(c.range.max) ? c.range.max : null;
    return { min: c.range.min, max: hi, exact: false, basis: hi === null ? 'from' : 'range',
      by: c.range.by || 'location', bands: null, note: note || null, url: url || null };
  }
  if (bBands.length) {
    return tariffOver('bands', bBands.map(function(b, i) { return { label: tariffBandLabel(b, i), perHour: b.perHour }; }), note, url);
  }
  if (bFuel.length) {
    var order = ['electric', 'petrol', 'diesel', 'other'];
    bFuel.sort(function(a, b) { return (order.indexOf(a) + 1 || 99) - (order.indexOf(b) + 1 || 99); });
    return tariffOver('fuel', bFuel.map(function(k) {
      return { label: TARIFF_FUEL_LABELS[k] || k.charAt(0).toUpperCase() + k.slice(1), perHour: c.byFuel[k] };
    }), note, url);
  }
  return null;
}

// ---- The price for one car ----

// Fuel names as DVSA and DVLA write them, in capitals, to the kinds the councils' prices tell apart.
// DVLA's own code list (in its V55 guide) says "Hybrid Electric" is electric and petrol, "Electric
// Diesel" electric and diesel, "Gas Diesel" diesel and gas together, and "Heavy Oil" diesel.
// Any other name is unknown, never a guess.
var CAR_FUELS = {
  'PETROL': 'petrol', 'DIESEL': 'diesel', 'HEAVY OIL': 'diesel',
  'ELECTRIC': 'electric', 'ELECTRICITY': 'electric',
  'FUEL CELL': 'hydrogen', 'FUEL CELLS': 'hydrogen',
  'HYBRID ELECTRIC': 'hybrid', 'HYBRID ELECTRIC CLEAN': 'hybrid',
  'ELECTRIC DIESEL': 'dieselmix', 'GAS DIESEL': 'dieselmix',
  'GAS': 'gas', 'GAS BI FUEL': 'gas', 'LPG': 'gas', 'CNG': 'gas', 'LNG': 'gas'
};

// What councils charge by car beyond what rules.json holds as numbers. Each was read on the council's
// own page (`url`) on `checked`; tests/parking.test.mjs fails if rules.json moves away from these.
//   who: the diesels that pay more: 'all', 'pre2015' (first registered before 2015), 'pre6' (not
//        Euro 6), 'unsure6' (older ones do; the council doesn't say about Euro 6 ones).
//   extra: 'dieselPerHour' (the borough's figure in rules.json) more an hour; times: that multiple.
//   totals: a diesel's whole price, by the standard one. areas: hourly prices per CO2 band, as rows
//        of [standard, diesel], by the rule's own price ('any': wherever it is); only the lowest and
//        highest rows where the council's data doesn't say which one a street has.
//   by: what the price still depends on once the car is known. edges: CO2 figures its bands both claim.
//   columns: 'byFuel' (the rule's or borough's figures in rules.json), or rows of [electric, petrol,
//        diesel, any other] for every rule ('any'); zoneColumns: rows for one zone instead.
//   same: every car pays the same, so a diesel's price is as certain as anyone's.
// A borough that isn't here (Enfield, whose site refuses to be read) never gets an exact diesel price.
var CAR_PRICES = {
  hf: { who: 'all', extra: 'dieselPerHour', edges: [120, 186, 225], checked: '2026-12-30',
    url: 'https://www.lbhf.gov.uk/parking/pay-and-display/parking-zone-times-and-charges' },
  hounslow: { who: 'all', extra: 'dieselPerHour', checked: '2026-12-30',
    url: 'https://forms2.hounslow.gov.uk/info/20011/parking_transport_and_streets/2627/emissions-based_parking_charges/2' },
  newham: { who: 'all', extra: 'dieselPerHour', checked: '2026-12-30',   // engine size counts only when the V5C has no CO2, which we can't tell
    url: 'https://www.newham.gov.uk/parking-permits/find-park-newham/4' },
  westminster: { who: 'pre2015', times: 1.5, checked: '2026-12-30',
    url: 'https://www.westminster.gov.uk/sites/default/files/media/documents/hours-of-control-parking-tariffs-from-march-2026.pdf' },
  lewisham: { who: 'pre6', extra: 'dieselPerHour', checked: '2026-12-30',
    url: 'https://lewisham.gov.uk/myservices/parking/changes-to-pay-and-display-parking',
    areas: { '2.32': [[[1.74, 2.32, 2.78, 3.35, 3.83, 4.64]]], '3.36': [[[2.79, 3.36, 3.83, 4.4, 4.87, 5.69]]] } },
  haringey: { who: 'all', times: 1.3, checked: '2026-12-30', url: 'https://haringey.gov.uk/parking/ringgo-parking-pay-by-phone' },
  southwark: { who: 'unsure6', totals: { '8.6': 13.4, '5.7': 9.2 }, checked: '2026-12-30',   // its permits charge only diesels that fail the ULEZ
    url: 'https://www.southwark.gov.uk/parking-streets-and-transport/parking/places-park/paying-parking' },
  towerhamlets: { who: 'all', totals: { '6.8': 10.2, '6': 9, '5.5': 8.5 }, checked: '2026-12-30',
    url: 'https://www.towerhamlets.gov.uk/lgnl/transport_and_streets/Parking/Parking-charges-2026-to-2027-New.aspx' },
  croydon: { who: 'pre6', topBand: true, by: 'bay type', checked: '2026-12-30',   // those diesels, and cars from before March 2001, are in the top band
    url: 'https://www.croydon.gov.uk/sites/default/files/2026-04/Permit-and-on-street-parking-carparks-2026.pdf',
    areas: { any: [[[1.12, 1.27, 1.5]], [[3.18, 3.61, 4.25]]] } },
  ealing: { who: 'pre6', by: 'street', checked: '2026-12-30', url: 'https://www.ealing.gov.uk/download/downloads/id/16797/parking_tariffs.xlsx',
    areas: { any: [[[1.14, 1.45, 1.8, 2.01], [1.35, 1.68, 2.01, 2.28]], [[2.6, 3.88, 4.11, 4.86], [2.99, 3.74, 4.48, 5.19]]] } },
  // By time of day: before 10am and after 1pm, then the peak between them.
  lambeth: { who: 'all', by: 'time of day', zones: { U: 4.66 }, checked: '2026-12-30',
    url: 'https://www.lambeth.gov.uk/parking/emission-based-parking-charges/street-parking-charges',
    areas: {
      '7.55': [[[7.55, 7.97, 8.38, 8.83, 9.27, 9.74, 10.23, 10.88, 11.75, 12.66, 13.61, 14.62, 15.65],
                [13.21, 13.95, 14.67, 15.44, 16.22, 17.05, 17.9, 19.05, 20.56, 22.16, 23.81, 25.58, 27.39]],
               [[8.3, 8.77, 9.22, 9.71, 10.2, 10.72, 11.25, 11.97, 12.92, 13.93, 14.97, 16.08, 17.22],
                [14.53, 15.34, 16.14, 16.99, 17.84, 18.76, 19.69, 20.95, 22.62, 24.37, 26.2, 28.14, 30.13]]],
      '6.3': [[[6.3, 6.64, 6.99, 7.36, 7.73, 8.13, 8.52, 9.07, 9.78, 10.54, 11.35, 12.17, 13.04],
               [11.02, 11.62, 12.22, 12.88, 13.53, 14.23, 14.91, 15.88, 17.12, 18.45, 19.87, 21.3, 22.82]],
              [[6.93, 7.31, 7.68, 8.09, 8.5, 8.94, 9.37, 9.98, 10.76, 11.59, 12.49, 13.39, 14.34],
               [12.12, 12.79, 13.45, 14.16, 14.88, 15.65, 16.4, 17.46, 18.83, 20.29, 21.85, 23.43, 25.1]]],
      '5.68': [[[5.68, 5.96, 6.25, 6.55, 6.85, 7.17, 7.49, 7.96, 8.53, 9.15, 9.82, 10.49, 11.2],
                [9.94, 10.43, 10.94, 11.46, 11.98, 12.54, 13.1, 13.93, 14.92, 16.02, 17.18, 18.36, 19.61]],
               [[6.25, 6.56, 6.88, 7.2, 7.53, 7.88, 8.24, 8.76, 9.38, 10.07, 10.8, 11.54, 12.32],
                [10.94, 11.48, 12.03, 12.6, 13.18, 13.8, 14.41, 15.33, 16.42, 17.62, 18.9, 20.2, 21.57]]],
      '4.66': [[[4.66, 4.92, 5.19, 5.45, 5.74, 6.03, 6.33, 6.72, 7.27, 7.85, 8.42, 9.05, 9.71],
                [8.16, 8.62, 9.08, 9.55, 10.05, 10.55, 11.08, 11.77, 12.73, 13.73, 14.74, 15.84, 17]],
               [[5.13, 5.42, 5.71, 6, 6.32, 6.63, 6.96, 7.4, 8, 8.63, 9.27, 9.96, 10.68],
                [8.98, 9.48, 9.99, 10.5, 11.05, 11.6, 12.19, 12.94, 14, 15.11, 16.22, 17.43, 18.69]]]
    } },
  // Its page gives £2 in all three price areas for 111–130 g/km, which can only be right in the
  // cheapest, so the top there is the next band's.
  greenwich: { who: 'none', by: 'street', checked: '2026-12-30',
    url: 'https://www.royalgreenwich.gov.uk/parking-transport-and-streets/find-and-pay-parking/check-pay-phone-and-pay-and-display-parking',
    co2: ['0 g/km', '1–50 g/km', '51–75 g/km', '76–90 g/km', '91–100 g/km', '101–110 g/km', '111–130 g/km', '131–150 g/km',
      '151–170 g/km', '171–190 g/km', '191–225 g/km', '226–255 g/km', 'over 255 g/km'],
    areas: { any: [[[1.1, 1.2, 1.4, 1.6, 1.7, 1.9, 2, 2.2, 2.3, 2.5, 2.6, 2.8, 3.1]], [[2.9, 3.3, 3.7, 4.2, 4.6, 5, 5.8, 5.8, 6.2, 6.6, 7.1, 7.5, 8.3]]] } },
  // On top of the zone's own price. Every diesel pays; electric cars pay nothing more. These are 2026's: from
  // 1 January 2027 they are 2.40, 2.95, 4.40 and 7.70 on a base from 4.95, not 4.35 (Gazette notice 5268242), and
  // nothing here holds a start date, so 'from' the 2026 price is what is true on both sides of it.
  islington: { who: 'all', by: 'zone (more in 2027)', checked: '2026-12-30', url: 'https://www.thegazette.co.uk/notice/5268242',
    co2: ['0 g/km (electric only)', '1–185 g/km', '186–225 g/km', '226+ g/km'], onTop: [[0, 2.3, 2.85, 4.26], [7.45, 7.45, 7.45, 7.45]] },
  city: { columns: 'byFuel', hybrids: 'electric', cutoffs: true, checked: '2026-12-30', url: 'https://www.cityoflondon.gov.uk/services/parking/on-street-parking' },
  // Four price areas; only the Basic one's prices are in rules.json's byFuel, and the areas aren't drawn.
  rbkc: { columns: { any: [[1.9, 2.5, 2.9], [5.6, 7.4, 8.4]] }, hybrids: 'petrol', by: 'street', checked: '2026-12-30',
    url: 'https://www.rbkc.gov.uk/parking-permissions/visitor-parking-and-pay-phone/paybyphone' },
  // Each rule has its own byFuel. The streets around Homerton Hospital, in zone N, are cheaper than the rest of it.
  hackney: { columns: 'byFuel', cutoffs: true, by: 'street', zoneColumns: { N: [[2.7, 3.85, 4.9, 5.9], [1.95, 2.5, 3.65, 4.65]] }, checked: '2026-12-30',
    url: 'https://www.hackney.gov.uk/parking-streets-and-transport/where-park/paying-short-stay-parking' },
  bexley: { same: true, checked: '2026-12-30', url: 'https://www.bexley.gov.uk/services/parking-transport-and-streets/parking-bexley/car-parks-and-street-parking' },
  brent: { same: true, checked: '2026-12-30', url: 'https://www.brent.gov.uk/parking-roads-and-travel/parking/where-you-can-park/pay-and-display-parking' },
  bromley: { same: true, checked: '2026-12-30', url: 'https://www.bromley.gov.uk/directory-record/2538/south-street-bromley' },
  harrow: { same: true, checked: '2026-12-30', url: 'https://www.harrow.gov.uk/downloads/file/23743/parking-charges-on-street-pay-and-display-guide.pdf' },
  havering: { same: true, checked: '2026-12-30', url: 'https://www.havering.gov.uk/downloads/file/6565/havering-on-street-and-car-park-charges-locations-and-operating-hours' },
  hillingdon: { same: true, checked: '2026-12-30', url: 'https://pre.hillingdon.gov.uk/parking/street-parking-charges' },
  kingston: { same: true, checked: '2026-12-30', url: 'https://www.kingston.gov.uk/parking/how-to-pay-for-parking/on-street-parking-charges' },
  merton: { same: true, checked: '2026-12-30', url: 'https://www.merton.gov.uk/sites/default/files/2026-03/Parking%20Charges%202026%20-%20On%20Street%20North_0.pdf' },
  richmond: { same: true, checked: '2026-12-30', url: 'https://www2.richmond.gov.uk/docs/PublicNotices/26_113_various_streets.pdf' },
  walthamforest: { same: true, checked: '2026-12-30', url: 'https://www.walthamforest.gov.uk/parking-roads-and-travel/car-parks-and-street-parking/street-and-visitor-parking' },
  wandsworth: { same: true, checked: '2026-12-30', url: 'https://www.wandsworth.gov.uk/parking/parking-bays/paying-to-park/parking-tariffs/' }
};

// The CO2 figures a band's text covers as [lowest, highest] whole g/km, or null when it can't be read:
// '0 g/km (<1)', '1–138 g/km', '1 to 75g/km', '>138 g/km, pre-March-2001 …', 'Over 225 g/km', '226+ g/km (or 2501cc+)'.
function co2Range(text) {
  if (typeof text !== 'string') return null;
  var s = text.replace(/\([^()]*\)/g, ' ').split(/[,;]/)[0].trim().toLowerCase();
  var m = /^(over\s+|>\s*)?(\d+)\s*(\+|(?:–|-|to)\s*(\d+))?\s*g\/km$/.exec(s);
  if (!m || (m[1] && m[3])) return null;
  var n = Number(m[2]);
  if (m[1]) return [n + 1, Infinity];
  if (m[3] === '+') return [n, Infinity];
  return [n, m[4] ? Number(m[4]) : n];
}

// co2Range() for a council's bands together, or null when any can't be read. 'Over 226' straight
// after a band that ends at 225 means 226 and over (Hounslow, Islington): nothing else covers 226.
function co2Ranges(texts) {
  var ranges = texts.map(co2Range);
  if (ranges.indexOf(null) !== -1) return null;
  ranges.forEach(function(r, i) {
    if (i && r[1] === Infinity && r[0] === ranges[i - 1][1] + 2) r[0]--;
  });
  return ranges;
}

// What is known of a car, from {fuel, engineSize, firstUsed, co2, euro}: { kind (CAR_FUELS, or null),
// co2 (g/km or null), first ('yyyy-MM' or 'yyyy', or null), euro (the standard's number, or null) }.
// An electric or hydrogen car is 0 g/km whatever the record says; for any other, 0 means not recorded.
function carKnown(car) {
  car = car || {};
  var name = typeof car.fuel === 'string' ? car.fuel.toUpperCase().replace(/[^A-Z]+/g, ' ').trim() : '';
  var kind = Object.prototype.hasOwnProperty.call(CAR_FUELS, name) ? CAR_FUELS[name] : null;
  var co2 = typeof car.co2 === 'number' && car.co2 > 0 && car.co2 === Math.floor(car.co2) ? car.co2 : null;
  if (kind === 'electric' || kind === 'hydrogen') co2 = 0;
  var first = /^\d{4}(-\d\d)?/.exec(typeof car.firstUsed === 'string' ? car.firstUsed : '');
  var euro = /^\s*EURO\s*([1-6]|IV|VI|V|I{1,3})(?![0-9IV])/i.exec(typeof car.euro === 'string' ? car.euro : '');
  var roman = euro ? ['I', 'II', 'III', 'IV', 'V', 'VI'].indexOf(euro[1].toUpperCase()) + 1 : 0;
  return { kind: kind, co2: co2, first: first ? first[0] : null, euro: euro ? roman || Number(euro[1]) : null };
}

// Whether the car was first used before a 'yyyy-MM' month: true, false, or null when not known.
function carBefore(known, month) {
  if (!known.first) return null;
  var year = known.first.slice(0, 4);
  if (year !== month.slice(0, 4)) return year < month.slice(0, 4);
  if (month.slice(5) === '01') return false;
  return known.first.length > 4 ? known.first < month : null;
}

// Whether the car may pay a council's diesel price: [false], [true], or both when it isn't certain.
function carDiesel(known, who) {
  if (who === 'none' || (known.kind && known.kind !== 'diesel' && known.kind !== 'dieselmix')) return [false];
  var pays = true;
  if (who === 'pre2015') pays = carBefore(known, '2015-01');
  else if (who !== 'all') {
    // The rules for Euro 6 were made in 2007: nothing first used before 2008 meets it. Its age alone
    // can't show that a newer one does.
    pays = known.euro !== null ? known.euro < 6 : carBefore(known, '2008-01') || null;
    if (who === 'unsure6' && !pays) pays = null;
  }
  // Councils don't say whether a diesel hybrid counts as a diesel.
  if (pays === null || (pays && known.kind !== 'diesel')) return [false, true];
  return [pays];
}

// The columns of a price table [electric, petrol, diesel, any other] the car may be in.
function carColumns(known, council) {
  var newer = function(col, month) {   // 'Petrol vehicles registered from 2005', else any other
    var old = council.cutoffs ? carBefore(known, month) : false;
    return old === null ? [col, 3] : [old ? 3 : col];
  };
  var petrol = newer(1, '2005-01'), diesel = newer(2, '2015-01');
  var unsure = council.cutoffs ? [3] : [];
  switch (known.kind) {
    case 'electric': case 'hydrogen': return [0];
    case 'petrol': return petrol;
    case 'diesel': return diesel;
    case 'hybrid': return council.hybrids === 'electric' ? [0] : council.hybrids === 'petrol' ? petrol : petrol.concat(unsure);
    case 'dieselmix': return (council.hybrids === 'electric' ? [0] : []).concat(diesel, unsure);
    case 'gas': return petrol.concat(unsure);
  }
  return council.cutoffs ? [0, 1, 2, 3] : [0, 1, 2];
}

// Every hourly price the council's rules allow for the car, as { prices, open, by (what it still
// depends on, in words) }: `open` when there's no known top. Null when they can't be worked out.
function carPrices(rule, council, charges, base, known) {
  var own = rule.price || {}, by = [], prices = [];
  var pence = function(x) { return Math.round(x * 100) / 100; };
  var add = function(p) { if (tariffRate(p)) prices.push(pence(p)); };
  var key = own.perHour != null ? own.perHour : council.zones && council.zones[rule.zone];
  var result = function(open) { return prices.length ? { prices: prices, open: !!open, by: by.join(', ').replace(/, ([^,]*)$/, ' and $1') || null } : null; };

  if (council.columns) {
    var f = own.byFuel || charges.byFuel || {};
    var rows = council.zoneColumns && council.zoneColumns[rule.zone] || council.columns.any || [[f.electric, f.petrol, f.diesel, f.other]];
    var cols = carColumns(known, council);
    rows.forEach(function(row) { cols.forEach(function(c) { add(row[c]); }); });
    if (rows.length > 1) by.push(council.by);
    if (cols.length > 1) by.push(known.kind && known.kind !== 'dieselmix' && !known.first ? 'age' : 'fuel');
    return result();
  }

  var diesel = carDiesel(known, council.who);
  var bands = own.bands || charges.bands;
  var texts = council.co2 || (bands || []).map(function(b) { return b.co2; });
  var ranges = co2Ranges(texts);
  if (!ranges) return null;
  var at = [];   // the bands the car may be in
  ranges.forEach(function(r, i) {
    var electricOnly = /electric only/i.test(texts[i]);
    if (known.co2 === null ? !(electricOnly && known.kind) :
        (known.co2 >= r[0] && known.co2 <= r[1]) || (known.kind === 'hydrogen' && i === 1 && /electric only/i.test(texts[0]))) at.push(i);
    else if ((council.edges || []).indexOf(known.co2) !== -1 && (known.co2 === r[1] + 1 || known.co2 === r[0] - 1)) at.push(i);
  });

  if (council.onTop) {
    diesel.forEach(function(d) { at.forEach(function(i) { add(base.min + council.onTop[d ? 1 : 0][i]); }); });
    if (known.kind === 'gas' || known.kind === 'hydrogen') add(base.min);   // the council names neither
    by.push(council.by);
    return result(true);
  }

  var areas;
  if (council.areas && (council.areas.any || key != null)) areas = council.areas.any || council.areas[key];
  else if (own.bands || (bands && own.perHour == null)) areas = [[bands.map(function(b) { return b.perHour; })]];
  else if (!bands && tariffRate(own.perHour)) { areas = [[[own.perHour]]]; at = [0]; }
  if (!areas || !at.length || (council.totals && !council.totals[own.perHour])) return null;
  var before2001 = council.topBand ? carBefore(known, '2001-03') : false;
  areas.forEach(function(rows) {
    diesel.forEach(function(d) {
      at.forEach(function(i) {
        var top = rows[0].length - 1;
        if (council.topBand) {
          if (!d && (before2001 !== true || known.co2 === 0)) add(rows[0][i]);
          if (d || before2001 || (before2001 === null && known.co2 !== 0)) add(rows[0][top]);
        } else if (!d) add(rows[0][i]);
        else if (rows[1]) add(rows[1][i]);
        else if (council.totals) add(council.totals[own.perHour]);
        else if (council.times) add(Math.round(Math.round(rows[0][i] * 100) * council.times) / 100);
        else if (tariffRate(charges[council.extra])) add(rows[0][i] + charges[council.extra]);
      });
    });
  });
  if (areas.length > 1) by.push(council.by);
  if (at.length > 1) by.push('emissions');
  if (diesel.length > 1) by.push(known.kind === 'diesel' ? (council.who === 'pre2015' ? 'age' : 'Euro standard') : 'fuel');
  return result();
}

// The hourly price for a rule and one car: ruleTariff()'s answer, plus `forCar`, true when knowing
// the car settled or changed it. `car` is { fuel, engineSize, firstUsed ('yyyy-MM-dd' or 'yyyy-MM'), co2,
// euro } as DVSA or DVLA writes them, any of them missing or null. With no car, or nothing known
// of it that matters here, it is exactly what ruleTariff() returns, with forCar false.
// `exact` only when the council's own page leaves one price for that car; otherwise the range (or
// 'from' price) it leaves. Where a council's diesel rules couldn't be confirmed, a diesel's price
// is a 'from' price. It can be higher than ruleTariff()'s, which leaves out diesel surcharges.
function tariffForCar(ruleKey, car) {
  var base = ruleTariff(ruleKey);
  if (!base) return null;
  base.forCar = false;
  var known = carKnown(car), rule = parkingRule(ruleKey);
  var id = rule.borough || String(ruleKey).split(':')[0];
  var council = CAR_PRICES[id];
  if (council && council.same) return base;
  var charges = ((parkingRules.boroughs || {})[id] || {}).charges || {};
  var diesel = known.kind === 'diesel' || known.kind === 'dieselmix';
  var answer = function(min, max, by, forCar) {
    var exact = min === max;
    return { min: min, max: max, exact: exact, basis: exact ? 'zone' : max === null ? 'from' : 'range', by: exact ? null : by,
      bands: null, note: base.note, url: base.url, forCar: forCar };
  };
  var spread = function(p) { return [Math.min.apply(null, p.prices), p.open ? null : Math.max.apply(null, p.prices)]; };
  var found = council ? carPrices(rule, council, charges, base, known) : null;
  if (!found) {
    return base.exact && diesel ? answer(base.min, null, 'fuel', false) : base;
  }
  var mine = spread(found), any = spread(carPrices(rule, council, charges, base, carKnown(null)));
  if (mine[0] === any[0] && mine[1] === any[1]) {
    // Nothing known that narrows it, but a diesel is never left with a price that ignores what diesels may pay.
    var hides = diesel && base.max !== null && mine[1] > base.max;
    return hides ? answer(mine[0], mine[1], found.by, true) : base;
  }
  if (mine[0] === base.min && mine[1] === base.max && !base.exact) return base;
  return answer(mine[0], mine[1], found.by, true);
}

// The status of a rule from London `day` (0 = Sun … 6 = Sat) at `minutes` after midnight for
// `spanMin` minutes: [{start, end, status}], merged runs of one status, minutes from the start,
// covering 0..spanMin. eventDay/bankHoliday apply to the starting day only (as in nextChange);
// later days are normal days.
function staySegments(ruleKey, day, minutes, spanMin, eventDay, bankHoliday) {
  var rule = parkingRule(ruleKey);
  var points = rule ? ruleChangePoints(rule) : [0];
  var segments = [];
  var t = 0;
  while (t < spanMin) {
    var abs = minutes + t;
    var dayOffset = Math.floor(abs / 1440);
    var d = (day + dayOffset) % 7, m = abs % 1440;
    var first = dayOffset === 0;
    var s = isControlled(ruleKey, d, m, first && eventDay, first && bankHoliday);
    var next = 1440;   // next change point after m on this day
    for (var i = 0; i < points.length; i++) {
      if (points[i] > m) { next = points[i]; break; }
    }
    var end = Math.min(spanMin, t + (next - m));
    var last = segments[segments.length - 1];
    if (last && last.status === s) last.end = end;
    else segments.push({ start: t, end: end, status: s });
    t = end;
  }
  return segments;
}

// A rule's max stay in minutes: its own maxStay when it has one (unreadable stays null: never
// guess), else its borough's maxStayDefault; null for neither or an unknown key.
function ruleMaxStayMin(ruleKey) {
  var rule = parkingRule(ruleKey);
  if (!rule) return null;
  if (rule.maxStay) return maxStayMinutes(rule.maxStay);
  var borough = parkingRules && parkingRules.boroughs ? parkingRules.boroughs[rule.borough || String(ruleKey).split(':')[0]] : null;
  return maxStayMinutes(borough && borough.maxStayDefault);
}

// Plan a stay of `stayMin` minutes (1..1440) from London `day` (0 = Sun … 6 = Sat) at `minutes`
// after midnight under rule `ruleKey`. eventDay/bankHoliday apply to the starting day only (as in
// nextChange); a stay past midnight carries on into the next day as a normal day.
// Returns { ok, status: 'ok'|'permit'|'unknown'|'maxstay', segments: [{start, end, status}] (merged,
// minutes from arrival, covering 0..stayMin), paidMin, cost, costMin, costMax, perHour, tariff,
// maxStayMin, longestPaidMin, freeAll }. Precedence: permit > unknown > maxstay > ok.
// Prices come from ruleTariff(): `costMin`/`costMax` are the paid minutes at its lowest and highest
// rate (both 0 with no paid time; costMax null for a 'from' price; both null when any of the stay
// is unknown or there's paid time but no tariff). `cost` is the exact cost: 0 with no paid time,
// else only when the tariff is exact. `perHour` is the exact hourly rate, else null.
// `maxStayMin` is the rule's maxStay, or the borough's maxStayDefault when the rule has none.
// A paid stretch equal to the max stay is allowed.
function planStay(ruleKey, day, minutes, stayMin, eventDay, bankHoliday) {
  var rule = parkingRule(ruleKey);
  stayMin = Math.max(1, Math.min(1440, Math.round(stayMin)));
  var segments = staySegments(ruleKey, day, minutes, stayMin, eventDay, bankHoliday);

  var paidMin = 0, longestPaidMin = 0, hasPermit = false, hasUnknown = false, freeAll = true;
  segments.forEach(function(seg) {
    var len = seg.end - seg.start;
    if (seg.status === 'ctrl') {
      paidMin += len;
      if (len > longestPaidMin) longestPaidMin = len;   // segments are merged, so one run = one segment
    }
    if (seg.status === 'permit') hasPermit = true;
    if (seg.status === 'unknown') hasUnknown = true;
    if (seg.status !== 'free') freeAll = false;
  });

  var tariff = rule ? ruleTariff(ruleKey) : null;
  var maxStayMin = ruleMaxStayMin(ruleKey);
  // Unknown minutes could be paid, so the cost of such a stay is unknown too, never £0.
  var costMin = null, costMax = null, cost = null;
  if (!hasUnknown) {
    if (paidMin === 0) costMin = costMax = cost = 0;
    else if (tariff) {
      costMin = parkingCost(tariff.min, paidMin);
      costMax = tariff.max === null ? null : parkingCost(tariff.max, paidMin);
      if (tariff.exact) cost = costMin;
    }
  }
  var status = hasPermit ? 'permit' : hasUnknown ? 'unknown'
    : maxStayMin !== null && longestPaidMin > maxStayMin ? 'maxstay' : 'ok';
  return {
    ok: status === 'ok', status: status, segments: segments, paidMin: paidMin, cost: cost,
    costMin: costMin, costMax: costMax, tariff: tariff,
    perHour: tariff && tariff.exact ? tariff.min : null, maxStayMin: maxStayMin, longestPaidMin: longestPaidMin, freeAll: freeAll
  };
}

// Whether a stay (arguments as planStay()) keeps every paid stretch within the max stay: free time
// doesn't count. On an event day the rule's event.maxStay applies when it has one. No max stay, or
// one that can't be read, fits any length.
function stayFitsMax(ruleKey, day, minutes, stayMin, eventDay, bankHoliday) {
  var rule = parkingRule(ruleKey);
  var plan = planStay(ruleKey, day, minutes, stayMin, eventDay, bankHoliday);
  var max = eventDay && rule && rule.event && rule.event.maxStay ? maxStayMinutes(rule.event.maxStay) : plan.maxStayMin;
  return max === null || plan.longestPaidMin <= max;
}

// How long you can park from London `day`/`minutes` under a rule, with no stay length chosen,
// looking up to `horizonMin` ahead (default a week). The stay runs while the street is free or
// paid and ends at whichever comes first: permit-holders-only time, time whose hours are unclear,
// or a paid stretch reaching the max stay (ruleMaxStayMin(); a paid run equal to it is allowed,
// and free time in between starts a new run, as in planStay()).
// Returns { ok, now: the status at the start ('free'|'ctrl'|'permit'|'unknown'), segments: the
// stay's runs [{start, end, status}] (free and ctrl only; empty when it can't start), untilMin:
// minutes from the start when you must leave, or null when nothing ends it within the horizon,
// limit: 'maxstay'|'permit'|'unknown'|null (what ends it), maxStayMin, tariff (ruleTariff()),
// perHour (the exact hourly rate, else null) }. `ok` is true when parking is allowed now.
function stayFromNow(ruleKey, day, minutes, eventDay, bankHoliday, horizonMin) {
  var rule = parkingRule(ruleKey);
  horizonMin = Math.max(1, Math.round(horizonMin || 7 * 1440));
  var all = staySegments(ruleKey, day, minutes, horizonMin, eventDay, bankHoliday);
  var maxStayMin = ruleMaxStayMin(ruleKey);
  var segments = [], untilMin = null, limit = null;
  for (var i = 0; i < all.length; i++) {
    var s = all[i];
    if (s.status === 'permit' || s.status === 'unknown') {
      if (i > 0) { untilMin = s.start; limit = s.status; }
      break;
    }
    if (s.status === 'ctrl' && maxStayMin !== null && s.end - s.start > maxStayMin) {
      segments.push({ start: s.start, end: s.start + maxStayMin, status: 'ctrl' });
      untilMin = s.start + maxStayMin;
      limit = 'maxstay';
      break;
    }
    segments.push({ start: s.start, end: s.end, status: s.status });
  }
  var now = all[0].status;
  var tariff = rule ? ruleTariff(ruleKey) : null;
  return {
    ok: now === 'free' || now === 'ctrl', now: now, segments: segments, untilMin: untilMin, limit: limit,
    maxStayMin: maxStayMin, tariff: tariff, perHour: tariff && tariff.exact ? tariff.min : null
  };
}
