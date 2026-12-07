// Instagram integration — Phase 1: official OAuth (Instagram API with
// Instagram Login) + media import + oEmbed. Agent: backend OAuth.
//
// ADDITIVE ONLY: this file is new. The coordinator mounts it with:
//
//   const { createInstagramRouter, ensureInstagramTables } = require('./src/instagram');
//   // ... after db.init() in main():
//   await ensureInstagramTables();
//   app.use(createInstagramRouter({ db, storage, requireAuth, validateCaption }));
//
// That exposes:
//   GET  /auth/instagram/start      (auth)  -> { url }  (Instagram authorize URL)
//   GET  /auth/instagram/callback   (public, Meta redirects here) -> 302 deep link
//   GET  /instagram/me             (auth)  -> connection status
//   GET  /instagram/media          (auth)  -> the connected user's own IG media
//   POST /instagram/import         (auth, { media_id }) -> creates a Private Insta post
//   POST /instagram/disconnect     (auth)  -> deletes the stored connection
//   POST /instagram/embed          (auth, { url }) -> oEmbed HTML for a public post
//
// Official API only (Instagram API with Instagram Login, Graph API v27.0):
//   - No Instagram passwords are ever collected or stored.
//   - No scraping, no unofficial/private APIs, no automation.
//   - Instagram Basic Display API is deprecated and is NOT used.
//   - Only Business/Creator (professional) Instagram accounts can connect;
//     personal accounts have no official media API (Meta's rule, not ours).
//   - Access tokens are AES-256-GCM encrypted before storage. Tokens and
//     app secrets are never logged.
//   - Meta has no token-revoke endpoint for this token type: disconnect
//     deletes our stored copy and the user can also revoke access in
//     Instagram Settings > Apps and websites.
//
// Env (see backend/.env.example):
//   META_APP_ID, META_APP_SECRET, INSTAGRAM_REDIRECT_URI,
//   INSTAGRAM_API_VERSION (default v27.0),
//   FRONTEND_DEEP_LINK (default privateinsta://instagram-connected),
//   INSTAGRAM_TOKEN_KEY (optional 64-hex-char AES key; else derived from JWT_SECRET).
const express = require('express');
const crypto = require('crypto');

const OAUTH_AUTHORIZE_URL = 'https://www.instagram.com/oauth/authorize';
const OAUTH_TOKEN_URL = 'https://api.instagram.com/oauth/access_token';
const SCOPES = ['instagram_business_basic']; // Phase 1: read-only, smallest set.
const STATE_TTL_MS = 10 * 60 * 1000; // OAuth state is valid for 10 minutes.
const TOKEN_REFRESH_MIN_AGE_MS = 24 * 60 * 60 * 1000; // refresh only if >= 24h old.
const LONG_LIVED_TTL_MS = 60 * 24 * 60 * 60 * 1000; // long-lived tokens last 60 days.
const MAX_IMPORT_BYTES = 10 * 1024 * 1024; // same cap as the image upload route.

/** Read config from env on every call so tests can set env after require. */
function config() {
  return {
    appId: (process.env.META_APP_ID || '').trim(),
    appSecret: (process.env.META_APP_SECRET || '').trim(),
    redirectUri: (process.env.INSTAGRAM_REDIRECT_URI || '').trim(),
    apiVersion: (process.env.INSTAGRAM_API_VERSION || 'v27.0').trim() || 'v27.0',
    deepLink: (process.env.FRONTEND_DEEP_LINK || 'privateinsta://instagram-connected').trim()
      || 'privateinsta://instagram-connected',
  };
}

function graphBase() {
  return `https://graph.instagram.com/${config().apiVersion}`;
}

// --- OAuth state (CSRF protection) ------------------------------------------
// In-memory only, like the JWT revocation set in src/auth.js. Single
// instance; for multi-instance deploy, move this to Redis.
const stateStore = new Map(); // state -> { userId, createdAt }
function pruneStates() {
  const now = Date.now();
  for (const [state, entry] of stateStore) {
    if (now - entry.createdAt > STATE_TTL_MS) stateStore.delete(state);
  }
}
function storeState(userId) {
  pruneStates();
  const state = crypto.randomBytes(24).toString('hex');
  stateStore.set(state, { userId, createdAt: Date.now() });
  return state;
}
/** Consume a state value: returns the userId, or null when unknown/expired. */
function consumeState(state) {
  if (!state || typeof state !== 'string') return null;
  const entry = stateStore.get(state);
  stateStore.delete(state);
  if (!entry) return null;
  if (Date.now() - entry.createdAt > STATE_TTL_MS) return null;
  return entry.userId;
}

/** Build the Instagram authorization URL for a given state value. */
function buildAuthorizeUrl(state) {
  const cfg = config();
  const params = new URLSearchParams({
    client_id: cfg.appId,
    redirect_uri: cfg.redirectUri,
    response_type: 'code',
    scope: SCOPES.join(','),
    state,
  });
  return `${OAUTH_AUTHORIZE_URL}?${params.toString()}`;
}

// --- Token encryption (AES-256-GCM) -----------------------------------------
function tokenKey() {
  const raw = (process.env.INSTAGRAM_TOKEN_KEY || '').trim();
  if (raw) {
    const buf = Buffer.from(raw, 'hex');
    if (buf.length === 32) return buf;
    throw new Error('INSTAGRAM_TOKEN_KEY must be 64 hex characters (32 bytes)');
  }
  // Fallback: derive from JWT_SECRET (same secret that signs our JWTs).
  // Rotating JWT_SECRET also invalidates stored Instagram tokens — by
  // design, they must then be reconnected.
  return crypto.createHash('sha256').update(process.env.JWT_SECRET || 'change-me-in-production').digest();
}
/** Returns "base64(iv):base64(ciphertext):base64(tag)". */
function encryptToken(plaintext) {
  const key = tokenKey();
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv('aes-256-gcm', key, iv);
  const ciphertext = Buffer.concat([cipher.update(plaintext, 'utf8'), cipher.final()]);
  const tag = cipher.getAuthTag();
  return `${iv.toString('base64')}:${ciphertext.toString('base64')}:${tag.toString('base64')}`;
}
function decryptToken(stored) {
  const parts = String(stored || '').split(':');
  if (parts.length !== 3) throw new Error('malformed encrypted token');
  const [iv, ciphertext, tag] = parts.map((p) => Buffer.from(p, 'base64'));
  const decipher = crypto.createDecipheriv('aes-256-gcm', tokenKey(), iv);
  decipher.setAuthTag(tag);
  return Buffer.concat([decipher.update(ciphertext), decipher.final()]).toString('utf8');
}

// --- Meta API helpers (server-side only; never called from the client) ------
async function fetchJson(url, options = {}) {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 15000);
  try {
    const res = await fetch(url, { ...options, signal: controller.signal });
    const text = await res.text();
    let data = null;
    try { data = text ? JSON.parse(text) : null; } catch { /* non-JSON body */ }
    if (!res.ok) {
      // Surface only the upstream error message, never tokens or secrets.
      const msg = data && data.error && typeof data.error.message === 'string'
        ? data.error.message : `Instagram API request failed (HTTP ${res.status})`;
      const err = new Error(msg);
      err.status = res.status;
      throw err;
    }
    return data;
  } finally {
    clearTimeout(timeout);
  }
}

/** Exchange an authorization code for a short-lived (1h) token. */
async function exchangeCodeForShortToken(code) {
  const cfg = config();
  const body = new URLSearchParams({
    client_id: cfg.appId,
    client_secret: cfg.appSecret,
    grant_type: 'authorization_code',
    redirect_uri: cfg.redirectUri,
    code,
  });
  const data = await fetchJson(OAUTH_TOKEN_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: body.toString(),
  });
  if (!data || !data.access_token) throw new Error('Instagram did not return an access token');
  return data; // { access_token, user_id, permissions }
}

/** Exchange a short-lived token for a long-lived (60d) token. */
async function exchangeForLongToken(shortToken) {
  const cfg = config();
  const url = `${graphBase()}/access_token?${new URLSearchParams({
    grant_type: 'ig_exchange_token',
    client_secret: cfg.appSecret,
    access_token: shortToken,
  }).toString()}`;
  const data = await fetchJson(url);
  if (!data || !data.access_token) throw new Error('Instagram did not return a long-lived token');
  return data; // { access_token, token_type, expires_in }
}

/** Refresh a long-lived token (allowed once it is >= 24h old, before expiry). */
async function refreshLongToken(longToken) {
  const url = `${graphBase()}/refresh_access_token?${new URLSearchParams({
    grant_type: 'ig_refresh_token',
    access_token: longToken,
  }).toString()}`;
  const data = await fetchJson(url);
  if (!data || !data.access_token) throw new Error('Instagram did not return a refreshed token');
  return data; // { access_token, token_type, expires_in }
}

async function fetchIgProfile(longToken) {
  return fetchJson(`${graphBase()}/me?${new URLSearchParams({
    fields: 'id,username,account_type',
    access_token: longToken,
  }).toString()}`);
}

async function fetchIgMediaList(longToken) {
  return fetchJson(`${graphBase()}/me/media?${new URLSearchParams({
    fields: 'id,caption,media_type,media_url,thumbnail_url,timestamp,permalink',
    access_token: longToken,
  }).toString()}`);
}

async function fetchIgMediaItem(mediaId, longToken) {
  return fetchJson(`${graphBase()}/${encodeURIComponent(mediaId)}?${new URLSearchParams({
    fields: 'id,caption,media_type,media_url,thumbnail_url,timestamp,permalink,username',
    access_token: longToken,
  }).toString()}`);
}

// --- Storage helpers --------------------------------------------------------
async function getAccount(db, userId) {
  return db.get('SELECT * FROM instagram_accounts WHERE user_id = ?', [userId]);
}

function publicAccount(row) {
  if (!row) return { connected: false };
  return {
    connected: true,
    username: row.username,
    ig_user_id: row.ig_user_id,
    account_type: row.account_type,
    last_synced_at: row.last_synced_at,
    expires_at: row.token_expires_at,
  };
}

/**
 * Refresh the stored token when it is at least 24h old and not yet expired.
 * Returns the (possibly refreshed) { token, row }. Never throws for a
 * refresh failure — the caller keeps using the old token until it expires.
 */
async function refreshIfNeeded(db, row) {
  const expiresAt = row.token_expires_at ? Date.parse(row.token_expires_at) : NaN;
  if (Number.isNaN(expiresAt)) return { token: decryptToken(row.access_token_encrypted), row };
  const issuedAt = expiresAt - LONG_LIVED_TTL_MS;
  const now = Date.now();
  if (now < issuedAt + TOKEN_REFRESH_MIN_AGE_MS || now >= expiresAt) {
    return { token: decryptToken(row.access_token_encrypted), row };
  }
  try {
    const oldToken = decryptToken(row.access_token_encrypted);
    const refreshed = await refreshLongToken(oldToken);
    const newExpiresAt = new Date(Date.now() + (refreshed.expires_in || 60 * 24 * 3600) * 1000).toISOString();
    await db.run(
      `UPDATE instagram_accounts SET access_token_encrypted = ?, token_expires_at = ?,
         updated_at = ? WHERE user_id = ?`,
      [encryptToken(refreshed.access_token), newExpiresAt, new Date().toISOString(), row.user_id],
    );
    const updated = await getAccount(db, row.user_id);
    return { token: refreshed.access_token, row: updated };
  } catch (e) {
    console.error('[instagram] token refresh failed:', e.message);
    return { token: decryptToken(row.access_token_encrypted), row };
  }
}

// --- Embed URL validation ---------------------------------------------------
// Only public post/reel URLs are embeddable: instagram.com/p/<code>/ or
// instagram.com/reel/<code>/ (with or without www.).
function isInstagramPostUrl(raw) {
  try {
    const u = new URL(String(raw || '').trim());
    if (u.protocol !== 'https:') return false;
    if (u.hostname !== 'instagram.com' && u.hostname !== 'www.instagram.com') return false;
    const parts = u.pathname.split('/').filter(Boolean);
    return parts.length >= 2 && (parts[0] === 'p' || parts[0] === 'reel') && Boolean(parts[1]);
  } catch {
    return false;
  }
}

// --- Tables -----------------------------------------------------------------
async function ensureInstagramTables() {
  const db = require('./db');
  const tsType = db.isPostgres ? 'TIMESTAMPTZ' : 'TEXT';
  const tsDefault = db.isPostgres ? ' DEFAULT NOW()' : " DEFAULT (datetime('now'))";
  await db.run(`
    CREATE TABLE IF NOT EXISTS instagram_accounts (
      user_id INTEGER UNIQUE REFERENCES users(id) ON DELETE CASCADE,
      ig_user_id TEXT,
      username TEXT,
      account_type TEXT,
      access_token_encrypted TEXT NOT NULL,
      token_expires_at ${tsType},
      scopes TEXT DEFAULT '',
      last_synced_at ${tsType},
      created_at ${tsType} NOT NULL${tsDefault},
      updated_at ${tsType} NOT NULL${tsDefault}
    )`);
}

// --- Router -----------------------------------------------------------------
function createInstagramRouter({ db, storage, requireAuth, validateCaption }) {
  const router = express.Router();

  // GET /auth/instagram/start — begin the OAuth flow (logged-in user only).
  router.get('/auth/instagram/start', requireAuth, (req, res) => {
    const cfg = config();
    if (!cfg.appId || !cfg.redirectUri) {
      return res.status(503).json({ error: 'instagram_not_configured' });
    }
    const state = storeState(req.user.id);
    res.json({ url: buildAuthorizeUrl(state) });
  });

  // GET /auth/instagram/callback — Meta redirects here with ?code&state.
  // Always ends in a 302 to the app deep link; failures carry a generic
  // status=error&message=... and never leak secrets or upstream detail.
  router.get('/auth/instagram/callback', async (req, res) => {
    const cfg = config();
    const fail = (message) => {
      const link = `${cfg.deepLink}?${new URLSearchParams({ status: 'error', message }).toString()}`;
      return res.redirect(302, link);
    };
    try {
      const userId = consumeState(req.query.state);
      if (!userId) return fail('invalid_state');
      const code = req.query.code;
      if (!code || typeof code !== 'string') return fail('invalid_request');
      if (!cfg.appId || !cfg.appSecret || !cfg.redirectUri) return fail('not_configured');
      const short = await exchangeCodeForShortToken(code);
      const long = await exchangeForLongToken(short.access_token);
      const profile = await fetchIgProfile(long.access_token);
      const expiresAt = new Date(Date.now() + (long.expires_in || 60 * 24 * 3600) * 1000).toISOString();
      const now = new Date().toISOString();
      // Explicit RETURNING user_id: db.run auto-appends RETURNING id on
      // Postgres INSERTs, and this table has no id column.
      await db.run(
        `INSERT INTO instagram_accounts
           (user_id, ig_user_id, username, account_type, access_token_encrypted,
            token_expires_at, scopes, last_synced_at, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(user_id) DO UPDATE SET
           ig_user_id = excluded.ig_user_id,
           username = excluded.username,
           account_type = excluded.account_type,
           access_token_encrypted = excluded.access_token_encrypted,
           token_expires_at = excluded.token_expires_at,
           scopes = excluded.scopes,
           last_synced_at = excluded.last_synced_at,
           updated_at = excluded.updated_at
         RETURNING user_id`,
        [userId, String(profile.id), profile.username || '', profile.account_type || '',
         encryptToken(long.access_token), expiresAt, SCOPES.join(','), now, now, now],
      );
      const link = `${cfg.deepLink}?${new URLSearchParams({ status: 'ok' }).toString()}`;
      return res.redirect(302, link);
    } catch (e) {
      console.error('[instagram] callback failed:', e.message);
      return fail('instagram_error');
    }
  });

  // GET /instagram/me — connection status for the caller.
  router.get('/instagram/me', requireAuth, async (req, res) => {
    try {
      const row = await getAccount(db, req.user.id);
      res.json(publicAccount(row));
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  // GET /instagram/media — the connected user's own Instagram media.
  router.get('/instagram/media', requireAuth, async (req, res) => {
    try {
      const row = await getAccount(db, req.user.id);
      if (!row) return res.status(404).json({ error: 'instagram_not_connected' });
      const { token } = await refreshIfNeeded(db, row);
      const data = await fetchIgMediaList(token);
      await db.run('UPDATE instagram_accounts SET last_synced_at = ? WHERE user_id = ?',
        [new Date().toISOString(), req.user.id]);
      res.json(data);
    } catch (e) {
      console.error('[instagram] media fetch failed:', e.message);
      res.status(502).json({ error: 'instagram_error' });
    }
  });

  // POST /instagram/import — import one of the caller's OWN Instagram media
  // items as a Private Insta post. The Instagram API only ever returns the
  // connected account's own media, so other users' media cannot be imported.
  router.post('/instagram/import', requireAuth, async (req, res) => {
    try {
      const mediaId = req.body && req.body.media_id;
      if (!mediaId || typeof mediaId !== 'string') {
        return res.status(400).json({ error: 'media_id is required' });
      }
      const row = await getAccount(db, req.user.id);
      if (!row) return res.status(404).json({ error: 'instagram_not_connected' });
      const { token } = await refreshIfNeeded(db, row);
      const item = await fetchIgMediaItem(mediaId, token);
      // Posts are image posts: use media_url for photos/carousels, and the
      // thumbnail for videos.
      let imageUrl = null;
      let mimetype = 'image/jpeg';
      if (item.media_type === 'VIDEO') {
        imageUrl = item.thumbnail_url || null;
      } else {
        imageUrl = item.media_url || null;
        if (item.media_url && item.media_url.match(/\.png(\?|$)/i)) mimetype = 'image/png';
        else if (item.media_url && item.media_url.match(/\.webp(\?|$)/i)) mimetype = 'image/webp';
      }
      if (!imageUrl) return res.status(400).json({ error: 'this media has no importable image' });
      const dl = await fetch(imageUrl);
      if (!dl.ok) return res.status(502).json({ error: 'failed to download Instagram media' });
      const contentType = (dl.headers.get('content-type') || '').split(';')[0].trim();
      if (!contentType.startsWith('image/')) {
        return res.status(400).json({ error: 'imported media is not an image' });
      }
      const buffer = Buffer.from(await dl.arrayBuffer());
      if (buffer.length > MAX_IMPORT_BYTES) {
        return res.status(400).json({ error: 'imported image is too large (max 10 MB)' });
      }
      const caption = String(item.caption || '').slice(0, 2200);
      const captionErr = validateCaption ? validateCaption(caption) : null;
      if (captionErr) return res.status(400).json({ error: captionErr });
      const ext = contentType === 'image/png' ? '.png' : contentType === 'image/webp' ? '.webp' : '.jpg';
      const filename = `ig-${item.id}-${Date.now()}-${crypto.randomBytes(6).toString('hex')}${ext}`;
      const savedUrl = await storage.saveFile(buffer, filename, contentType);
      const r = await db.run('INSERT INTO posts (user_id, image_url, caption) VALUES (?, ?, ?)',
        [req.user.id, savedUrl, caption]);
      const post = await db.get('SELECT * FROM posts WHERE id = ?', [r.lastID]);
      res.status(201).json({
        ...post, author_username: req.user.username,
        like_count: 0, comment_count: 0, liked_by_me: false,
        instagram_media_id: item.id, instagram_permalink: item.permalink || null,
      });
    } catch (e) {
      console.error('[instagram] import failed:', e.message);
      res.status(502).json({ error: 'instagram_error' });
    }
  });

  // POST /instagram/disconnect — delete the stored connection.
  // NOTE: Meta provides no revoke endpoint for Instagram Login tokens, so
  // deleting our copy is the revoke. The user can also revoke access in
  // Instagram Settings > Apps and websites, which invalidates the token.
  router.post('/instagram/disconnect', requireAuth, async (req, res) => {
    try {
      await db.run('DELETE FROM instagram_accounts WHERE user_id = ?', [req.user.id]);
      res.json({ ok: true });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  // POST /instagram/embed — oEmbed HTML for a public Instagram post/reel.
  // Since 15 June 2026 Meta's oEmbed endpoints need NO access token.
  router.post('/instagram/embed', requireAuth, async (req, res) => {
    try {
      const url = req.body && req.body.url;
      if (!url || typeof url !== 'string' || !isInstagramPostUrl(url)) {
        return res.status(400).json({ error: 'url must be a public instagram.com/p/ or /reel/ URL' });
      }
      const cfg = config();
      const data = await fetchJson(
        `https://graph.facebook.com/${cfg.apiVersion}/instagram_oembed?${new URLSearchParams({ url: url.trim() }).toString()}`,
      );
      res.json({ html: data.html, type: data.type || 'rich' });
    } catch (e) {
      console.error('[instagram] embed failed:', e.message);
      res.status(502).json({ error: 'embed_failed', message: e.message });
    }
  });

  return router;
}

module.exports = {
  createInstagramRouter,
  ensureInstagramTables,
  buildAuthorizeUrl,
  encryptToken,
  decryptToken,
  isInstagramPostUrl,
  stateStore,
  SCOPES,
};
