// Cloudflare Pages Function: POST /api/vehicle  {"registration": "AB12 CDE"}
//
// The iPhone app's number plate lookup. DVSA's MOT history service says what the car is and when its
// MOT runs out, and has its last test and any safety recall; DVLA's Vehicle Enquiry Service adds the tax
// and the CO2 that many councils price parking by. Only what the app shows or works out is passed on. The
// plate is never logged or kept, and never in this endpoint's URL.
//
// The keys live in the Pages project's environment variables, never in code: MOT_CLIENT_ID,
// MOT_CLIENT_SECRET, MOT_API_KEY and MOT_TOKEN_URL (DVSA), and DVLA_API_KEY. Either service works
// without the other; with neither, the lookup is off (404).

const DVLA_URL = 'https://driver-vehicle-licensing.api.gov.uk/vehicle-enquiry/v1/vehicles';
const MOT_URL = 'https://history.mot.api.gov.uk/v1/trade/vehicles/registration/';
const MOT_SCOPE = 'https://tapi.dvsa.gov.uk/.default';
const RATE_LIMIT = 10;          // requests...
const RATE_WINDOW_MS = 60000;   // ...per minute, per IP, per isolate: a speed bump, not a hard quota
const hits = new Map();

function json(body, status) {
  return new Response(JSON.stringify(body), {
    status: status || 200,
    headers: { 'content-type': 'application/json', 'cache-control': 'no-store' }
  });
}

function rateLimited(ip, now) {
  if (hits.size > 5000) hits.clear(); // keep memory bounded
  var entry = hits.get(ip);
  if (!entry || now - entry.start >= RATE_WINDOW_MS) hits.set(ip, entry = { start: now, count: 0 });
  entry.count += 1;
  return entry.count > RATE_LIMIT;
}

// "ab12 cde" → "AB12CDE", or null when it can't be a UK plate.
export function plate(text) {
  var p = typeof text === 'string' ? text.toUpperCase().replace(/[\s-]/g, '') : '';
  return /^(?=.*[A-Z])(?=.*\d)[A-Z0-9]{2,7}$/.test(p) ? p : null;
}

// DVSA's hour-long pass, kept while this isolate lives.
var pass = null;

async function motPass(env, get, now) {
  if (pass && pass.until > now) return pass.token;
  var r = await get(env.MOT_TOKEN_URL, {
    method: 'POST',
    body: new URLSearchParams({ grant_type: 'client_credentials', client_id: env.MOT_CLIENT_ID,
      client_secret: env.MOT_CLIENT_SECRET, scope: MOT_SCOPE }),
    signal: AbortSignal.timeout(10000)
  });
  if (!r.ok) throw new Error('DVSA pass HTTP ' + r.status);
  var t = await r.json();
  pass = { token: t.access_token, until: now + (t.expires_in - 120) * 1000 };
  return pass.token;
}

// Each service answers with what it knows, or null when it has no such vehicle.
async function askMOT(registration, env, get, now) {
  var r = await get(MOT_URL + registration, {
    headers: { 'authorization': 'Bearer ' + await motPass(env, get, now), 'x-api-key': env.MOT_API_KEY, 'accept': 'application/json' },
    signal: AbortSignal.timeout(10000)
  });
  if (r.status === 404 || r.status === 400) return null;
  if (r.status === 401) pass = null;
  if (!r.ok) throw new Error('DVSA HTTP ' + r.status);
  var v = await r.json();
  // The latest pass counts; a new car has only the day its first MOT is due.
  var expiry = (v.motTests || []).filter(function (t) { return t.testResult === 'PASSED' && t.expiryDate; })
    .map(function (t) { return t.expiryDate.slice(0, 10).replace(/\./g, '-'); }).sort().pop() || v.motTestDueDate;
  return {
    make: v.make, model: v.model, colour: v.primaryColour,
    year: year(v),
    motStatus: expiry ? (expiry >= londonDay(now) ? 'Valid' : 'Not valid') : undefined, motExpiry: expiry,
    fuel: v.fuelType || undefined, engineSize: whole(v.engineSize) || undefined,
    firstUsed: day(v.firstUsedDate || v.registrationDate),
    recall: recall(v.hasOutstandingRecall), lastTest: lastTest(v.motTests)
  };
}

// The year it was first used, unless it was built well before that, as an import can be: the app's ULEZ estimate has to
// know, as its first use here then says little about its engine.
function year(v) {
  var part = function (text) { return Number(String(text || '').slice(0, 4)) || undefined; };
  var used = part(v.firstUsedDate || v.registrationDate), built = part(v.manufactureDate);
  return used && !(used - built > 1) ? used : built;
}

// '1461' or 1461 → 1461; undefined for anything that isn't a whole number.
function whole(x) { return /^\d+$/.test(String(x)) ? Number(x) : undefined; }

// '2026.02.10 09:15:00' or '2026-02-10T09:15:00.000Z' → '2026-02-10'
function day(text) {
  var d = String(text || '').slice(0, 10).replace(/\./g, '-');
  return /^\d{4}-\d\d-\d\d$/.test(d) ? d : undefined;
}

// DVSA also answers 'Unknown' and 'Unavailable'. Those aren't a no, so they're left out.
function recall(x) {
  var answer = String(x).toLowerCase();
  return answer === 'yes' || answer === 'true' ? true : answer === 'no' || answer === 'false' ? false : undefined;
}

// The newest test, passed or failed: when, the mileage read, and what the tester advised.
function lastTest(tests) {
  var t = (tests || []).filter(function (t) { return day(t.completedDate) && /^(PASSED|FAILED)$/.test(t.testResult); })
    .sort(function (a, b) { return String(a.completedDate) < String(b.completedDate) ? 1 : -1; })[0];
  if (!t) return undefined;
  var miles = t.odometerResultType === 'NO_ODOMETER' || t.odometerResultType === 'UNREADABLE' ? undefined : whole(t.odometerValue);
  return {
    date: day(t.completedDate), passed: t.testResult === 'PASSED',
    mileage: miles, mileageUnit: miles === undefined ? undefined : String(t.odometerUnit).toLowerCase() === 'km' ? 'km' : 'mi',
    advisories: (t.defects || []).filter(function (d) { return d.type === 'ADVISORY' && d.text; }).map(function (d) { return String(d.text); })
  };
}

async function askDVLA(registration, env, get) {
  var r = await get(DVLA_URL, {
    method: 'POST',
    headers: { 'x-api-key': env.DVLA_API_KEY, 'content-type': 'application/json', 'accept': 'application/json' },
    body: JSON.stringify({ registrationNumber: registration }),
    signal: AbortSignal.timeout(10000)
  });
  if (r.status === 404 || r.status === 400) return null;
  if (!r.ok) throw new Error('DVLA HTTP ' + r.status);
  var v = await r.json();
  return { make: v.make, colour: v.colour, year: v.yearOfManufacture,
    taxStatus: v.taxStatus, taxDue: v.taxDueDate, motStatus: v.motStatus, motExpiry: v.motExpiryDate,
    fuel: v.fuelType || undefined, engineSize: whole(v.engineCapacity) || undefined, co2: whole(v.co2Emissions), euro: v.euroStatus || undefined,
    month: v.monthOfFirstRegistration };
}

// "2026-12-30" in London.
function londonDay(now) { return new Date(now).toLocaleDateString('en-CA', { timeZone: 'Europe/London' }); }

export async function handleVehicle(request, env, deps) {
  var get = (deps && deps.fetch) || fetch, now = (deps && deps.now) || Date.now();
  var asks = [];
  if (env.MOT_API_KEY) asks.push(askMOT);
  if (env.DVLA_API_KEY) asks.push(askDVLA);
  if (!asks.length) return json({ error: 'Not found', off: true }, 404);
  if (rateLimited(request.headers.get('cf-connecting-ip') || 'local', now)) {
    return json({ error: 'Too many lookups. Try again in a minute.' }, 429);
  }
  var body = await request.json().catch(function () { return null; });
  var registration = plate(body && body.registration);
  if (!registration) return json({ error: 'That doesn’t look like a UK number plate.' }, 400);

  var failed = false;
  var answers = await Promise.all(asks.map(function (ask) {
    return ask(registration, env, get, now).catch(function (error) {
      failed = true;
      console.error('Lookup failed:', /^DV[SL]A /.test(error.message) ? error.message : error.name);
      return null;
    });
  }));
  if (!answers.some(Boolean)) {
    return failed ? json({ error: 'The lookup isn’t answering. Try again later.' }, 502)
      : json({ error: 'No vehicle found with that number plate.' }, 404);
  }
  // DVLA is asked last, so where both know something its answer is the one kept.
  var car = { registration: registration };
  answers.forEach(function (a) { for (var k in a) if (a[k] !== undefined) car[k] = a[k]; });
  // But a new MOT reaches DVLA later than DVSA, so for that it's the one that runs out last.
  var mot = asks[0] === askMOT && answers[0];
  if (mot && mot.motExpiry && !(car.motExpiry > mot.motExpiry)) { car.motStatus = mot.motStatus; car.motExpiry = mot.motExpiry; }
  // DVSA knows the day it was first used, DVLA only the month.
  if (!car.firstUsed && /^\d{4}-\d\d$/.test(car.month)) car.firstUsed = car.month;
  delete car.month;
  return json(car);
}

export function onRequestPost(context) {
  return handleVehicle(context.request, context.env);
}
