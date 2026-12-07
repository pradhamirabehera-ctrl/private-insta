// QA tests for the Instagram integration (src/instagram.js) — mocked Meta.
//
// Plain Node — no test framework (the repo uses none). Run:
//   node test-instagram-qa.js
//
// This file EXTENDS backend/test-instagram.js (the sibling's 15 tests):
// it does NOT repeat the state-validation / URL-validation / encrypt
// round-trip checks there. Instead it exercises the paths the sibling
// explicitly left untested — the full OAuth callback with a MOCKED
// token exchange, media list, media import and oEmbed — by replacing
// global fetch for Meta hosts only. Localhost calls still use the real
// fetch, so the server under test is real. No live Meta API is ever
// called: every Meta host is intercepted (see MOCK below).
//
// Env must be set BEFORE requiring the modules (db/auth read it at load).
const fs = require('fs');
const os = require('os');
const path = require('path');
const assert = require('node:assert/strict');

const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'ig-qa-'));
process.env.SQLITE_PATH = path.join(tmpDir, 'test.db');
process.env.JWT_SECRET = 'test-jwt-secret-for-instagram-qa';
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
  createInstagramRouter, ensureInstagramTables, encryptToken,
} = require('./src/instagram');

// --- Mocked Meta ------------------------------------------------------------
// Intercepts ONLY Meta hosts (and the fake CDN used for import
// downloads). Everything else (the localhost server under test) goes
// through the real fetch. `calls` records every intercepted request so
// tests can assert a refresh did (or did not) happen.
const realFetch = globalThis.fetch;
const calls = [];
const FAKE_JPEG = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10, 0x4a, 0x46, 0x49, 0x46, 0x00, 0x01, 0xff, 0xd9]);

function jsonResponse(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

globalThis.fetch = async (url, opts = {}) => {
  const u = new URL(String(url));
  if (u.hostname === '127.0.0.1' || u.hostname === 'localhost') {
    return realFetch(url, opts);
  }
  const method = opts.method || 'GET';
  calls.push({ url: String(url), method });
  const params = u.searchParams;

  // 1. Code exchange: POST api.instagram.com/oauth/access_token
  if (u.hostname === 'api.instagram.com' && u.pathname === '/oauth/access_token') {
    const body = new URLSearchParams(String(opts.body || ''));
    if (body.get('code') === 'BADCODE') {
      return jsonResponse({ error: { message: 'Invalid authorization code', type: 'OAuthException', code: 400 } }, 400);
    }
    if (body.get('client_secret') !== 'test-meta-app-secret') {
      return jsonResponse({ error: { message: 'Invalid client secret' } }, 400);
    }
    return jsonResponse({
      access_token: 'IGQVJmock-short-token',
      user_id: '12345',
      permissions: ['instagram_business_basic'],
    });
  }

  // 2. Short -> long-lived exchange + token refresh (graph.instagram.com).
  if (u.hostname === 'graph.instagram.com' && u.pathname === '/v27.0/access_token') {
    if (params.get('grant_type') === 'ig_exchange_token') {
      return jsonResponse({ access_token: 'IGQVJmock-long-token', token_type: 'bearer', expires_in: 5184000 });
    }
  }
  if (u.hostname === 'graph.instagram.com' && u.pathname === '/v27.0/refresh_access_token') {
    return jsonResponse({ access_token: 'IGQVJmock-refreshed-token', token_type: 'bearer', expires_in: 5184000 });
  }

  // 3. Profile + media reads (graph.instagram.com).
  if (u.hostname === 'graph.instagram.com' && u.pathname === '/v27.0/me') {
    return jsonResponse({ id: '12345', username: 'mockbiz', account_type: 'Business' });
  }
  if (u.hostname === 'graph.instagram.com' && u.pathname === '/v27.0/me/media') {
    return jsonResponse({
      data: [
        { id: 'm1', caption: 'first photo', media_type: 'IMAGE', media_url: 'https://cdn.test/photo1.jpg', thumbnail_url: '', timestamp: '2026-12-01T10:00:00+0000', permalink: 'https://www.instagram.com/p/ABC1/' },
        { id: 'm2', caption: 'a video', media_type: 'VIDEO', media_url: 'https://cdn.test/video2.mp4', thumbnail_url: 'https://cdn.test/thumb2.jpg', timestamp: '2026-12-02T10:00:00+0000', permalink: 'https://www.instagram.com/reel/ABC2/' },
      ],
      paging: {},
    });
  }
  if (u.hostname === 'graph.instagram.com' && u.pathname === '/v27.0/m1') {
    return jsonResponse({ id: 'm1', caption: 'first photo', media_type: 'IMAGE', media_url: 'https://cdn.test/photo1.jpg', thumbnail_url: '', timestamp: '2026-12-01T10:00:00+0000', permalink: 'https://www.instagram.com/p/ABC1/', username: 'mockbiz' });
  }
  if (u.hostname === 'graph.instagram.com' && u.pathname === '/v27.0/m2') {
    return jsonResponse({ id: 'm2', caption: 'a video', media_type: 'VIDEO', media_url: 'https://cdn.test/video2.mp4', thumbnail_url: 'https://cdn.test/thumb2.jpg', timestamp: '2026-12-02T10:00:00+0000', permalink: 'https://www.instagram.com/reel/ABC2/', username: 'mockbiz' });
  }

  // 4. oEmbed (graph.facebook.com) — no token needed since June 2026.
  if (u.hostname === 'graph.facebook.com' && u.pathname === '/v27.0/instagram_oembed') {
    if (String(params.get('url') || '').includes('MISSING')) {
      return jsonResponse({ error: { message: 'The requested media could not be embedded.', code: 24 } }, 400);
    }
    return jsonResponse({
      html: '<blockquote class="instagram-media">mock embed</blockquote>',
      type: 'rich',
      width: 658,
    });
  }

  // 5. Fake CDN for import downloads.
  if (u.hostname === 'cdn.test') {
    return new Response(FAKE_JPEG, { status: 200, headers: { 'Content-Type': 'image/jpeg' } });
  }

  throw new Error(`QA mock: unexpected Meta fetch ${method} ${url} — a live call would have happened`);
};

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
  const r = await db.run(
    "INSERT INTO users (username, email, password_hash) VALUES ('igqa', 'igqa@example.com', 'x')",
  );
  const userId = r.lastID;
  const token = signToken({ id: userId, username: 'igqa' });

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
  const savedFiles = [];
  const trackUpload = (imageUrl) => {
    if (typeof imageUrl === 'string' && imageUrl.startsWith('/uploads/')) {
      savedFiles.push(path.join(__dirname, 'uploads', path.basename(imageUrl)));
    }
  };

  try {
    // 1. Full OAuth callback with mocked exchange -> 302 status=ok,
    //    then /instagram/me reports the mocked connection.
    await test('callback success (mocked exchange) stores connection + 302 status=ok', async () => {
      const start = await (await get('/auth/instagram/start')).json();
      const state = new URL(start.url).searchParams.get('state');
      assert.ok(state, 'start must return a state');
      const res = await get(`/auth/instagram/callback?code=GOODCODE&state=${state}`);
      assert.equal(res.status, 302);
      const loc = new URL(res.headers.get('location'));
      assert.equal(loc.protocol, 'privateinsta:');
      assert.equal(loc.searchParams.get('status'), 'ok');
      const me = await get('/instagram/me');
      assert.equal(me.status, 200);
      const body = await me.json();
      assert.equal(body.connected, true);
      assert.equal(body.username, 'mockbiz');
      assert.equal(body.ig_user_id, '12345');
      assert.equal(body.account_type, 'Business');
      assert.ok(body.expires_at, 'expiry must be reported');
      // The stored token must be the long-lived one, encrypted.
      const row = await db.get('SELECT access_token_encrypted FROM instagram_accounts WHERE user_id = ?', [userId]);
      assert.ok(row, 'account row must exist');
      assert.ok(!row.access_token_encrypted.includes('IGQVJmock-long-token'), 'plaintext token must not be in the DB');
      assert.equal(row.access_token_encrypted.split(':').length, 3, 'iv:ciphertext:tag form');
    });

    // 2. Callback with a failing exchange -> 302 status=error, state consumed.
    await test('callback exchange failure redirects status=error and consumes state', async () => {
      const start = await (await get('/auth/instagram/start')).json();
      const state = new URL(start.url).searchParams.get('state');
      const res = await get(`/auth/instagram/callback?code=BADCODE&state=${state}`);
      assert.equal(res.status, 302);
      const loc = new URL(res.headers.get('location'));
      assert.equal(loc.searchParams.get('status'), 'error');
      assert.equal(loc.searchParams.get('message'), 'instagram_error');
      const again = await get(`/auth/instagram/callback?code=GOODCODE&state=${state}`);
      assert.equal(new URL(again.headers.get('location')).searchParams.get('message'), 'invalid_state');
    });

    // 3. Media list via mocked Graph API; last_synced_at is updated.
    await test('/instagram/media returns mocked media + updates last_synced_at', async () => {
      const before = await db.get('SELECT last_synced_at FROM instagram_accounts WHERE user_id = ?', [userId]);
      const res = await get('/instagram/media');
      assert.equal(res.status, 200);
      const body = await res.json();
      assert.equal(body.data.length, 2);
      assert.equal(body.data[0].id, 'm1');
      assert.equal(body.data[1].media_type, 'VIDEO');
      const after = await db.get('SELECT last_synced_at FROM instagram_accounts WHERE user_id = ?', [userId]);
      assert.ok(after.last_synced_at && after.last_synced_at !== before.last_synced_at, 'last_synced_at must advance');
    });

    // 4a. Token >= 24h old but not expired -> refresh is attempted and stored.
    await test('media refreshes a token older than 24h and stores the new token', async () => {
      await db.run(
        'UPDATE instagram_accounts SET token_expires_at = ? WHERE user_id = ?',
        [new Date(Date.now() + 59 * 24 * 3600 * 1000).toISOString(), userId],
      );
      calls.length = 0;
      const res = await get('/instagram/media');
      assert.equal(res.status, 200);
      assert.ok(calls.some((c) => c.url.includes('/refresh_access_token')), 'refresh_access_token must be called');
      const row = await db.get('SELECT access_token_encrypted FROM instagram_accounts WHERE user_id = ?', [userId]);
      assert.ok(!row.access_token_encrypted.includes('IGQVJmock-refreshed-token'), 'refreshed token must be stored encrypted');
    });

    // 4b. Expired token -> refresh is NOT attempted (old token still used).
    await test('media does not refresh an already-expired token', async () => {
      await db.run(
        'UPDATE instagram_accounts SET token_expires_at = ? WHERE user_id = ?',
        [new Date(Date.now() - 3600 * 1000).toISOString(), userId],
      );
      calls.length = 0;
      const res = await get('/instagram/media');
      assert.equal(res.status, 200);
      assert.ok(!calls.some((c) => c.url.includes('/refresh_access_token')), 'refresh must NOT be called for an expired token');
      // Restore a valid token for the remaining tests.
      await db.run(
        'UPDATE instagram_accounts SET token_expires_at = ? WHERE user_id = ?',
        [new Date(Date.now() + 60 * 24 * 3600 * 1000).toISOString(), userId],
      );
    });

    // 5. Import an IMAGE: mocked download -> 201 post with the IG caption.
    await test('/instagram/import creates a post from mocked IMAGE media', async () => {
      const res = await post('/instagram/import', { media_id: 'm1' });
      assert.equal(res.status, 201, `expected 201, got ${res.status}: ${JSON.stringify(await res.clone().json().catch(() => null))}`);
      const body = await res.json();
      assert.equal(body.caption, 'first photo');
      assert.equal(body.instagram_media_id, 'm1');
      assert.equal(body.instagram_permalink, 'https://www.instagram.com/p/ABC1/');
      assert.ok(body.image_url && body.image_url.startsWith('/uploads/ig-m1-'), 'post image must be a saved upload');
      trackUpload(body.image_url);
      const row = await db.get('SELECT * FROM posts WHERE id = ?', [body.id]);
      assert.ok(row && row.user_id === userId, 'post row must exist for the caller');
    });

    // 6. Import a VIDEO: the thumbnail is used, not the video file.
    await test('/instagram/import uses the thumbnail for VIDEO media', async () => {
      const res = await post('/instagram/import', { media_id: 'm2' });
      assert.equal(res.status, 201);
      const body = await res.json();
      assert.equal(body.instagram_media_id, 'm2');
      assert.ok(body.image_url.startsWith('/uploads/ig-m2-'));
      trackUpload(body.image_url);
    });

    // 7. Import when not connected -> 404.
    await test('/instagram/import returns 404 when not connected', async () => {
      await post('/instagram/disconnect', {});
      const res = await post('/instagram/import', { media_id: 'm1' });
      assert.equal(res.status, 404);
      assert.deepEqual(await res.json(), { error: 'instagram_not_connected' });
    });

    // 8. oEmbed success via mocked graph.facebook.com (no token sent).
    await test('/instagram/embed returns mocked oEmbed HTML without a token', async () => {
      calls.length = 0;
      const res = await post('/instagram/embed', { url: 'https://www.instagram.com/p/ABC1/' });
      assert.equal(res.status, 200);
      const body = await res.json();
      assert.equal(body.type, 'rich');
      assert.match(body.html, /mock embed/);
      const oembedCall = calls.find((c) => c.url.includes('instagram_oembed'));
      assert.ok(oembedCall, 'oEmbed endpoint must be called');
      assert.ok(!oembedCall.url.includes('access_token'), 'oEmbed must be called WITHOUT an access token');
    });

    // 9. oEmbed upstream failure -> 502 embed_failed.
    await test('/instagram/embed surfaces upstream failure as 502 embed_failed', async () => {
      const res = await post('/instagram/embed', { url: 'https://www.instagram.com/p/MISSING1/' });
      assert.equal(res.status, 502);
      assert.equal((await res.json()).error, 'embed_failed');
    });

    // 10. Encryption hygiene: same token encrypts differently each time
    //     (random IV) and no plaintext token ever appears in stored rows.
    await test('encryption uses a random IV and no plaintext token is stored', async () => {
      const a = encryptToken('IGQVJsame-token');
      const b = encryptToken('IGQVJsame-token');
      assert.notEqual(a, b, 'two encryptions of the same token must differ');
      const rows = await db.all('SELECT access_token_encrypted FROM instagram_accounts');
      for (const row of rows) {
        assert.ok(!row.access_token_encrypted.includes('IGQVJ'), 'no plaintext IG token in the DB');
      }
    });

    // 11. Disconnect after a fresh connect -> /me reports not connected.
    await test('disconnect after connect clears the connection', async () => {
      const start = await (await get('/auth/instagram/start')).json();
      const state = new URL(start.url).searchParams.get('state');
      const cb = await get(`/auth/instagram/callback?code=GOODCODE&state=${state}`);
      assert.equal(cb.status, 302);
      assert.equal(new URL(cb.headers.get('location')).searchParams.get('status'), 'ok');
      const before = await (await get('/instagram/me')).json();
      assert.equal(before.connected, true);
      const del = await post('/instagram/disconnect', {});
      assert.equal(del.status, 200);
      assert.deepEqual(await del.json(), { ok: true });
      const after = await (await get('/instagram/me')).json();
      assert.deepEqual(after, { connected: false });
      const row = await db.get('SELECT * FROM instagram_accounts WHERE user_id = ?', [userId]);
      assert.equal(row, null, 'account row must be deleted');
    });
  } finally {
    server.close();
    globalThis.fetch = realFetch;
    for (const f of savedFiles) { try { fs.unlinkSync(f); } catch {} }
    try { fs.rmSync(tmpDir, { recursive: true, force: true }); } catch {}
  }

  console.log(`\n${passed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => {
  console.error('test harness error:', e);
  process.exit(1);
});
