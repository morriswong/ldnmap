// Cloudflare Pages Function: POST /api/vehicle  {"registration": "AB12 CDE"}
//
// The iPhone app's number plate lookup: asks DVLA's Vehicle Enquiry Service and passes on only
// what the app shows. The plate is sent in the body, never the URL, and is neither logged nor kept.
//
// DVLA_API_KEY, the key DVLA issued, lives in the Pages project's environment variables, never in
// code. Without it the lookup is off (404).

const DVLA_URL = 'https://driver-vehicle-licensing.api.gov.uk/vehicle-enquiry/v1/vehicles';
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

export async function handleVehicle(request, env, deps) {
  if (!env.DVLA_API_KEY) return json({ error: 'Not found', off: true }, 404);
  if (rateLimited(request.headers.get('cf-connecting-ip') || 'local', Date.now())) {
    return json({ error: 'Too many lookups. Try again in a minute.' }, 429);
  }
  var body = await request.json().catch(function () { return null; });
  var registration = plate(body && body.registration);
  if (!registration) return json({ error: 'That doesn’t look like a UK number plate.' }, 400);

  try {
    var r = await ((deps && deps.fetch) || fetch)(DVLA_URL, {
      method: 'POST',
      headers: { 'x-api-key': env.DVLA_API_KEY, 'content-type': 'application/json', 'accept': 'application/json' },
      body: JSON.stringify({ registrationNumber: registration }),
      signal: AbortSignal.timeout(10000)
    });
    if (r.status === 404) return json({ error: 'DVLA has no vehicle with that number plate.' }, 404);
    if (r.status === 400) return json({ error: 'That doesn’t look like a UK number plate.' }, 400);
    if (!r.ok) {
      console.error('DVLA HTTP', r.status);
      return json({ error: 'DVLA’s service isn’t answering. Try again later.' }, 502);
    }
    var v = await r.json();
    return json({
      registration: registration, make: v.make, colour: v.colour, year: v.yearOfManufacture,
      taxStatus: v.taxStatus, taxDue: v.taxDueDate, motStatus: v.motStatus, motExpiry: v.motExpiryDate
    });
  } catch (error) {
    console.error('DVLA request failed', error && error.name);
    return json({ error: 'Couldn’t reach DVLA. Try again later.' }, 502);
  }
}

export function onRequestPost(context) {
  return handleVehicle(context.request, context.env);
}
