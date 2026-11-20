// NFR-07 / BT-10 minimal harness: 100 concurrent REST requests for 60 s.
//
// SAFETY — read before running:
//   - BASE_URL is REQUIRED and has no default. Point it ONLY at a disposable
//     backend (test DB, RUN_MIGRATIONS=true, its own container). Never at a
//     deployment that holds real patient data.
//   - Mode A (default) is a read-only, auth-gated GET — safe for any backend
//     with a test user.
//   - Mode B (K6_IS_TEST=true) POSTs /emergency/sos with is_test=true. The
//     backend writes fall_events_test and deliberately sends NO FCM for test
//     trials, so no Guardian device is woken — but the account in the JWT
//     must be in the backend's TEST_SOS_USER_IDS allowlist, and it still
//     writes rows to the target DB.
//
// This file has never been executed: any number in a report must come from an
// actual run recorded in docs/hasil-testing/, never from reading this script.

import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE_URL = __ENV.BASE_URL;
if (!BASE_URL) {
  // No default on purpose: a forgotten variable must fail fast, not fire at
  // whatever host happens to be in a config file.
  throw new Error('BASE_URL is required (e.g. http://127.0.0.1:8080). No default for safety.');
}

const TOKEN = __ENV.K6_TOKEN || '';
if (!TOKEN) {
  throw new Error('K6_TOKEN is required (a backend session JWT for a test account).');
}

const IS_TEST_MODE = (__ENV.K6_IS_TEST || '').toLowerCase() === 'true';
const READ_ENDPOINT = __ENV.K6_READ_ENDPOINT || '/api/v1/pairing/status';

export const options = {
  vus: 100,
  duration: '60s',
  // Keep exactly the percentiles BT-10/NFR-07 reporting needs in the summary
  // JSON (k6 defaults to p(90)/p(95) only).
  summaryTrendStats: ['avg', 'min', 'med', 'p(50)', 'p(95)', 'p(99)', 'max'],
  thresholds: {
    // Suggested BT-10 pass markers, kept as thresholds so a run FAILS
    // loudly instead of silently drifting. Adjust only with Izuku's sign-off
    // recorded next to the result sheet.
    http_req_failed: ['rate<0.01'],
    http_req_duration: ['p(99)<1500'],
  },
};

const params = {
  headers: {
    Authorization: `Bearer ${TOKEN}`,
    'Content-Type': 'application/json',
  },
};

export default function () {
  if (IS_TEST_MODE) {
    const payload = JSON.stringify({
      is_test: true,
      source: 'sos_manual',
      trial_label: `k6-vu-${__VU}-iter-${__ITER}`,
      // GPS-less on purpose: a load test must not fabricate coordinates.
    });
    const res = http.post(`${BASE_URL}/api/v1/emergency/sos`, payload, params);
    check(res, {
      'status 200/201/403 (403 = account not allowlisted — fix TEST_SOS_USER_IDS)':
        [200, 201, 403].includes(res.status),
    });
  } else {
    const res = http.get(`${BASE_URL}${READ_ENDPOINT}`, params);
    check(res, { 'status 200 or 401': [200, 401].includes(res.status) });
  }
  sleep(1);
}

export function handleSummary(data) {
  const dur = data.metrics.http_req_duration.values;
  const failRate = data.metrics.http_req_failed ? data.metrics.http_req_failed.values.rate : 0;
  const line = {
    p50_ms: dur['p(50)'],
    p95_ms: dur['p(95)'],
    p99_ms: dur['p(99)'],
    avg_ms: dur.avg,
    max_ms: dur.max,
    error_rate: failRate,
    http_reqs_total: (data.metrics.http_reqs || { values: { count: 0 } }).values.count,
  };
  console.log(`NFR-07 RESULT ${JSON.stringify(line)}`);
  return {
    [__ENV.K6_SUMMARY_FILE || 'summary.json']: JSON.stringify(data, null, 2),
  };
}
