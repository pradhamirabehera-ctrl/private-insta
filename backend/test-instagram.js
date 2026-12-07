// Tests for the Instagram integration (src/instagram.js).
// Plain Node — no test framework (the repo uses none). Run:
//   node test-instagram.js
// Uses a temp SQLite DB and an ephemeral local HTTP server. It never calls
// Meta's live APIs: the OAuth exchange steps are not exercised here (they
// need real Meta credentials); the callback tests only cover state
// validation, which happens before any outbound call.
const fs = require('fs');
const os = require('os');
const path = require('path');
const assert = require('node:assert/strict');

// Env must be set BEFORE requiring the modules (db/auth read it at load).
const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ig-test-'));
process.env.SQLITE_PATH = path.join(tmpDir, 'test.db');
process.env.JWT_SECRET = 'test-jwt-secret-for-instagram-tests';
process.env.META_APP_ID = 'test-meta-app-id';
process.env.META_APP_SECRET = 'test-meta-app-secret';
process.env.INSTAGRAM_REDIRECT_URI = 'https://example-backend.test/auth/instagram/callback';
process.env.INSTAGRAM_API_VERSION = 'v27.0';
process.env.FRONTEND_DEEP_LINK = 'privateinsta://instagram-connected';

const express = require('express');
const db = require('./src/db');
const storage = require('./src/storage');
const { signToken, requireAuth } = require('./src/auth');
const { validateCaption } = require('./src/validate');
const {
  createInstagramRouter, ensureInstagramTables,
  buildAuthorizeUrl, encryptToken, decryptToken, isInstagramPostUrl, stateStore,
} = require('./src/instagram');

let passed = 0;
let failed = 0;
async function test(name, fn) {
  try {
    await fn();
    passed += 1;
    console.log(`ok   ${name}`);
  } catch (e) {
    failed += 1;
    console.error(`FAIL ${name}\n     ${e.message}`);
  }
}

async function main() {
  await db.init();
  await ensureInstagramTables();
  // One test user; requireAuth only needs a valid JWT for the id.
  const r = await db.run(
    "INSERT INTO users (username, email, password_hash) VALUES ('igtester', 'igtester@example.com', 'x')",
  );
  const userId = r.lastID;
  const token = signToken({ id: userId, username: 'igtester' });

  const app = express();
  app.use(express.json());
  app.use(createInstagramRouter({ db, storage, requireAuth, validateCaption }));
  const server = await new Promise((resolve) => {
    const s = app.listen(0, () => resolve(s));
  });
  const base = `http://127.0.0.1:${server.address().port}`;
  const authHeaders = { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' };
  const get = (p, headers = authHeaders) => fetch(`${base}${p}`, { headers, redirect: 'manual' });
  const post = (p, body, headers = authHeaders) =>
    fetch(`${base}${p}`, { method: 'POST', headers, body: JSON.stringify(body), redirect: 'manual' });

  // 1. Authorize URL building + state storage.
  await test('start returns an Instagram authorize URL with state + basic scope', async () => {
    const res = await get('/auth/instagram/start');
    assert.equal(res.status, 200);
    const body = await res.json();
    const url = new URL(body.url);
    assert.equal(`${url.origin}${url.pathname}`, 'https://www.instagram.com/oauth/authorize');
    assert.equal(url.searchParams.get('client_id'), 'test-meta-app-id');
    assert.equal(url.searchParams.get('redirect_uri'), 'https://example-backend.test/auth/instagram/callback');
    assert.equal(url.searchParams.get('response_type'), 'code');
    assert.equal(url.searchParams.get('scope'), 'instagram_business_basic');
    const state = url.searchParams.get('state');
    assert.match(state, /^[0-9a-f]{48}$/);
    assert.ok(stateStore.has(state), 'state must be stored server-side');
  });

  // 2. buildAuthorizeUrl is deterministic for a given state (unit-level).
  await test('buildAuthorizeUrl includes all required params', async () => {
    const url = new URL(buildAuthorizeUrl('statetest123'));
    assert.equal(url.searchParams.get('state'), 'statetest123');
    assert.equal(url.searchParams.get('scope'), 'instagram_business_basic');
  });

  // 3. Callback rejects a bad state — before any Meta call.
  await test('callback rejects an unknown state with an error deep link', async () => {
    const res = await get('/auth/instagram/callback?code=fakecode&state=nosuchstate');
    assert.equal(res.status, 302);
    const loc = new URL(res.headers.get('location'));
    // For a custom scheme, the deep-link host is the first path segment.
    assert.equal(loc.protocol, 'privateinsta:');
    assert.equal(loc.hostname, 'instagram-connected');
    assert.equal(loc.searchParams.get('status'), 'error');
    assert.equal(loc.searchParams.get('message'), 'invalid_state');
  });

  // 4. Callback rejects a missing state.
  await test('callback rejects a missing state', async () => {
    const res = await get('/auth/instagram/callback?code=fakecode');
    assert.equal(res.status, 302);
    const loc = new URL(res.headers.get('location'));
    assert.equal(loc.searchParams.get('status'), 'error');
    assert.equal(loc.searchParams.get('message'), 'invalid_state');
  });

  // 5. A valid state is single-use: first use fails on missing code, second
  // use fails on state — proving consumption without calling Meta.
  await test('callback consumes a valid state exactly once', async () => {
    const start = await (await get('/auth/instagram/start')).json();
    const state = new URL(start.url).searchParams.get('state');
    const first = await get(`/auth/instagram/callback?state=${state}`);
    assert.equal(first.status, 302);
    assert.equal(new URL(first.headers.get('location')).searchParams.get('message'), 'invalid_request');
    const second = await get(`/auth/instagram/callback?code=x&state=${state}`);
    assert.equal(new URL(second.headers.get('location')).searchParams.get('message'), 'invalid_state');
  });

  // 6. /start returns 503 when Instagram is not configured.
  await test('start returns 503 instagram_not_configured without META_APP_ID', async () => {
    const saved = process.env.META_APP_ID;
    delete process.env.META_APP_ID;
    try {
      const res = await get('/auth/instagram/start');
      assert.equal(res.status, 503);
      assert.deepEqual(await res.json(), { error: 'instagram_not_configured' });
    } finally {
      process.env.META_APP_ID = saved;
    }
  });

  // 7. /instagram/me returns connected:false when no row exists.
  await test('/instagram/me returns connected:false with no stored account', async () => {
    const res = await get('/instagram/me');
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { connected: false });
  });

  // 8. Protected routes require auth.
  await test('instagram routes reject missing auth with 401', async () => {
    const res = await get('/instagram/me', {});
    assert.equal(res.status, 401);
  });

  // 9. /instagram/media returns 404 when not connected.
  await test('/instagram/media returns 404 instagram_not_connected', async () => {
    const res = await get('/instagram/media');
    assert.equal(res.status, 404);
    assert.deepEqual(await res.json(), { error: 'instagram_not_connected' });
  });

  // 10. Disconnect is idempotent and returns ok.
  await test('/instagram/disconnect returns ok with no stored account', async () => {
    const res = await post('/instagram/disconnect', {});
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { ok: true });
  });

  // 11. Embed rejects non-Instagram URLs (no outbound call is made).
  await test('embed rejects non-Instagram URLs', async () => {
    for (const url of [
      'https://example.com/p/abc123/',
      'https://instagram.com/someuser',
      'https://www.instagram.com/p/',
      'http://www.instagram.com/p/abc123/',
      'not a url',
      '',
    ]) {
      const res = await post('/instagram/embed', { url });
      assert.equal(res.status, 400, `expected 400 for ${JSON.stringify(url)}`);
      assert.match((await res.json()).error, /instagram\.com\/p\/ or \/reel\//);
    }
  });

  // 12. Embed URL validator (unit-level).
  await test('isInstagramPostUrl accepts only https instagram.com /p/ and /reel/ URLs', async () => {
    assert.equal(isInstagramPostUrl('https://www.instagram.com/p/C123abc/'), true);
    assert.equal(isInstagramPostUrl('https://instagram.com/reel/C123abc/?x=1'), true);
    assert.equal(isInstagramPostUrl('https://www.instagram.com/stories/x/1'), false);
    assert.equal(isInstagramPostUrl('https://evil-instagram.com/p/abc/'), false);
    assert.equal(isInstagramPostUrl('https://www.instagram.com/p/abc/?utm_source=x'), true);
  });

  // 13. Token encrypt/decrypt round-trip.
  await test('token encrypt/decrypt round-trips and uses iv:ciphertext:tag form', async () => {
    const stored = encryptToken('IGQVJtest-long-lived-token-123');
    const parts = stored.split(':');
    assert.equal(parts.length, 3);
    for (const p of parts) assert.doesNotThrow(() => Buffer.from(p, 'base64'));
    assert.equal(decryptToken(stored), 'IGQVJtest-long-lived-token-123');
    assert.notEqual(stored, 'IGQVJtest-long-lived-token-123');
  });

  // 14. Tampered ciphertext fails to decrypt (GCM auth tag).
  await test('decryptToken rejects a tampered token', async () => {
    const stored = encryptToken('abc');
    const parts = stored.split(':');
    parts[1] = Buffer.from('tampered').toString('base64');
    assert.throws(() => decryptToken(parts.join(':')));
    assert.throws(() => decryptToken('not-a-token'));
  });

  // 15. A stored row round-trips through /instagram/me (no Meta call).
  await test('/instagram/me returns stored connection details', async () => {
    const now = new Date().toISOString();
    await db.run(
      `INSERT INTO instagram_accounts
         (user_id, ig_user_id, username, account_type, access_token_encrypted,
          token_expires_at, scopes, last_synced_at, created_at, updated_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      [userId, '987654321', 'igtester_ig', 'Business', encryptToken('tok'),
       new Date(Date.now() + 60 * 24 * 3600 * 1000).toISOString(),
       'instagram_business_basic', now, now, now],
    );
    const res = await get('/instagram/me');
    assert.equal(res.status, 200);
    const body = await res.json();
    assert.equal(body.connected, true);
    assert.equal(body.username, 'igtester_ig');
    assert.equal(body.ig_user_id, '987654321');
    assert.equal(body.account_type, 'Business');
    assert.equal(body.last_synced_at, now);
    assert.ok(body.expires_at);
    // Disconnect removes it again.
    const del = await post('/instagram/disconnect', {});
    assert.deepEqual(await del.json(), { ok: true });
    assert.deepEqual(await (await get('/instagram/me')).json(), { connected: false });
  });

  server.close();
  console.log(`\n${passed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => {
  console.error('test harness error:', e);
  process.exit(1);
});
