// Live streaming + Shopping — Phase 5 (Agent 5).
//
// Additive module: mounted from server.js as `app.use(liveShopRouter)`.
// It creates its own tables (live_streams, live_comments, live_viewers,
// products, product_tags) via db.js, so it works on both SQLite (local
// default) and Postgres (DATABASE_URL) with no other code changes.
//
// LIVE — LOCAL FALLBACK, NO EXTERNAL CONNECTION (unless configured):
//   * By default (no Agora env vars) this is LOCAL-PREVIEW mode: viewer
//     count is a live_viewers table (join/leave), live comments are plain
//     REST rows, and the Flutter room shows a placeholder stage. No Agora
//     / WebRTC connection exists in that mode.
//   * If AGORA_APP_ID and AGORA_APP_CERTIFICATE are set, the server is in
//     AGORA mode: POST /live/start returns a short-lived RTC token for
//     the broadcaster (publisher role) and GET /live/:id/token returns
//     one for a viewer (subscriber role). Tokens are generated locally
//     by backend/src/agora.js (pure-Node AccessToken "006" builder, no
//     Agora SDK / network call); the App Certificate never leaves the
//     server. NOTE: the token builder has NOT been validated against a
//     live Agora account — no Agora credentials exist for this project.
//     Test the first real join after creating a free Agora account.
//   * Viewer count is a live_viewers table (join/leave), not an Agora count.
//   * Live comments are plain REST rows; the Socket.io event name a client
//     should listen for when Socket.io is added is `live_comment`
//     (see README.md). No socket.io dependency is installed, so clients
//     poll GET /live/:id/comments.
// SHOPPING:
//   * Products are user-owned rows; product_tags link a product to a post
//     at a normalised (x, y) position (0..1, from the top-left of the image).
//   * No payment / checkout is implemented — a product link is an external
//     URL shown in the popup. Do not treat `link` as a trusted checkout.

const express = require('express');
const crypto = require('crypto');
const db = require('./db');
const agora = require('./agora');
const { requireAuth } = require('./auth');

const router = express.Router();

// Read once at startup (env vars are process-level config).
const agoraConfigured = agora.isAgoraConfigured();

/** Create Phase 5 tables. Idempotent — safe to call on every start.
 * NOTE: db.run() prepares a SINGLE statement (SQLite DatabaseSync), so a
 * multi-statement string would silently create only the first table.
 * Every statement is therefore run separately, in order. */
async function ensureLiveShopTables() {
  const idType = db.isPostgres ? 'SERIAL PRIMARY KEY' : 'INTEGER PRIMARY KEY AUTOINCREMENT';
  const tsType = db.isPostgres ? 'TIMESTAMPTZ NOT NULL DEFAULT NOW()' : "TEXT NOT NULL DEFAULT (datetime('now'))";
  const statements = [
    `CREATE TABLE IF NOT EXISTS live_streams (
       id ${idType},
       user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
       title TEXT NOT NULL DEFAULT 'Live',
       status TEXT NOT NULL DEFAULT 'live',
       channel_name TEXT NOT NULL,
       started_at ${tsType},
       ended_at ${db.isPostgres ? 'TIMESTAMPTZ' : 'TEXT'}
     )`,
    `CREATE TABLE IF NOT EXISTS live_comments (
       id ${idType},
       stream_id INTEGER NOT NULL REFERENCES live_streams(id) ON DELETE CASCADE,
       user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
       text TEXT NOT NULL,
       created_at ${tsType}
     )`,
    `CREATE TABLE IF NOT EXISTS live_viewers (
       stream_id INTEGER NOT NULL REFERENCES live_streams(id) ON DELETE CASCADE,
       user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
       joined_at ${tsType},
       PRIMARY KEY (stream_id, user_id)
     )`,
    `CREATE TABLE IF NOT EXISTS products (
       id ${idType},
       user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
       name TEXT NOT NULL,
       price REAL NOT NULL DEFAULT 0,
       currency TEXT NOT NULL DEFAULT 'USD',
       link TEXT DEFAULT '',
       image_url TEXT DEFAULT '',
       created_at ${tsType}
     )`,
    `CREATE TABLE IF NOT EXISTS product_tags (
       id ${idType},
       post_id INTEGER NOT NULL REFERENCES posts(id) ON DELETE CASCADE,
       product_id INTEGER NOT NULL REFERENCES products(id) ON DELETE CASCADE,
       x REAL NOT NULL DEFAULT 0.5,
       y REAL NOT NULL DEFAULT 0.5,
       created_at ${tsType},
       UNIQUE (post_id, product_id)
     )`,
    'CREATE INDEX IF NOT EXISTS idx_live_status ON live_streams(status)',
    'CREATE INDEX IF NOT EXISTS idx_live_comments_stream ON live_comments(stream_id)',
    'CREATE INDEX IF NOT EXISTS idx_products_user ON products(user_id)',
    'CREATE INDEX IF NOT EXISTS idx_tags_post ON product_tags(post_id)',
  ];
  for (const sql of statements) await db.run(sql);
}

async function viewerCount(streamId) {
  const row = await db.get(
    'SELECT COUNT(*) AS n FROM live_viewers WHERE stream_id = ?',
    [streamId],
  );
  return Number(row ? row.n : 0);
}

function streamJson(s, viewers) {
  return {
    id: s.id,
    user_id: s.user_id,
    username: s.username,
    title: s.title,
    status: s.status,
    channel_name: s.channel_name,
    viewer_count: viewers,
    started_at: s.started_at,
    ended_at: s.ended_at,
  };
}

// ---------------------------------------------------------------------------
// Live
// ---------------------------------------------------------------------------

// POST /live/start — start a stream. One live stream per user at a time:
// starting again while live returns the existing stream (201-style reuse
// would be confusing, so we return 409 with the existing stream id).
router.post('/live/start', requireAuth, async (req, res) => {
  try {
    const title = String((req.body && req.body.title) || 'Live').slice(0, 120);
    const existing = await db.get(
      "SELECT * FROM live_streams WHERE user_id = ? AND status = 'live' ORDER BY id DESC",
      [req.user.id],
    );
    if (existing) {
      return res.status(409).json({
        error: 'You are already live',
        stream: streamJson(existing, await viewerCount(existing.id)),
      });
    }
    const channel = `live-${req.user.id}-${crypto.randomBytes(4).toString('hex')}`;
    const r = await db.run(
      'INSERT INTO live_streams (user_id, title, channel_name) VALUES (?, ?, ?)',
      [req.user.id, title, channel],
    );
    const stream = await db.get(
      'SELECT s.*, u.username FROM live_streams s JOIN users u ON u.id = s.user_id WHERE s.id = ?',
      [r.lastID],
    );
    // Agora mode: mint a short-lived publisher token for the broadcaster
    // (uid = the user's numeric id). Local mode: no token exists.
    const tokenBuilt = agoraConfigured
      ? agora.buildRtcTokenFromEnv(channel, req.user.id, { role: 'publisher' })
      : null;
    res.status(201).json({
      ...streamJson(stream, 0),
      mode: agoraConfigured ? 'agora' : 'local',
      ...(tokenBuilt
        ? { token: tokenBuilt.token, token_expires_at: tokenBuilt.expireTs }
        : {}),
      agora: agoraConfigured
        ? { configured: true, channel, note: 'Agora App ID is set. Use the returned RTC token (publisher role, 1h) to join this channel from an Agora client. The token builder has not yet been validated against a live Agora account — see README.md.' }
        : { configured: false, note: 'No Agora credentials set (AGORA_APP_ID / AGORA_APP_CERTIFICATE). This is a local-preview stream: viewer count and comments work, real video broadcast needs Agora/WebRTC.' },
    });
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: 'Server error' });
  }
});

// POST /live/:id/end — owner only.
router.post('/live/:id/end', requireAuth, async (req, res) => {
  try {
    const stream = await db.get('SELECT * FROM live_streams WHERE id = ?', [Number(req.params.id)]);
    if (!stream) return res.status(404).json({ error: 'Stream not found' });
    if (stream.user_id !== req.user.id) return res.status(403).json({ error: 'Only the broadcaster can end this stream' });
    if (stream.status !== 'live') return res.status(409).json({ error: 'Stream is not live' });
    await db.run(
      "UPDATE live_streams SET status = 'ended', ended_at = ? WHERE id = ?",
      [new Date().toISOString(), stream.id],
    );
    await db.run('DELETE FROM live_viewers WHERE stream_id = ?', [stream.id]);
    const updated = await db.get(
      'SELECT s.*, u.username FROM live_streams s JOIN users u ON u.id = s.user_id WHERE s.id = ?',
      [stream.id],
    );
    res.json(streamJson(updated, 0));
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: 'Server error' });
  }
});

// GET /live — currently live streams, newest first.
router.get('/live', async (req, res) => {
  try {
    const rows = await db.all(`
      SELECT s.*, u.username FROM live_streams s JOIN users u ON u.id = s.user_id
      WHERE s.status = 'live' ORDER BY s.started_at DESC, s.id DESC LIMIT 50`);
    const streams = [];
    for (const s of rows) streams.push(streamJson(s, await viewerCount(s.id)));
    res.json({ streams, mode: agoraConfigured ? 'agora' : 'local' });
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: 'Server error' });
  }
});

// GET /live/:id — single stream (live or ended).
router.get('/live/:id', async (req, res) => {
  try {
    const s = await db.get(
      'SELECT s.*, u.username FROM live_streams s JOIN users u ON u.id = s.user_id WHERE s.id = ?',
      [Number(req.params.id)],
    );
    if (!s) return res.status(404).json({ error: 'Stream not found' });
    res.json(streamJson(s, await viewerCount(s.id)));
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: 'Server error' });
  }
});

// GET /live/:id/token — Agora RTC token for this stream's channel.
// Auth required. Broadcaster gets a publisher token, everyone else a
// subscriber token (uid = the caller's numeric user id, 1h expiry).
// 503 in local-preview mode (no AGORA_APP_ID / AGORA_APP_CERTIFICATE).
// 404 for an unknown stream, 409 if the stream has ended.
router.get('/live/:id/token', requireAuth, async (req, res) => {
  try {
    if (!agoraConfigured) {
      return res.status(503).json({
        error: 'Agora is not configured on this server (AGORA_APP_ID / AGORA_APP_CERTIFICATE unset). This stream is local-preview only.',
      });
    }
    const stream = await db.get('SELECT * FROM live_streams WHERE id = ?', [Number(req.params.id)]);
    if (!stream) return res.status(404).json({ error: 'Stream not found' });
    if (stream.status !== 'live') return res.status(409).json({ error: 'Stream is not live' });
    const role = stream.user_id === req.user.id ? 'publisher' : 'subscriber';
    const built = agora.buildRtcTokenFromEnv(stream.channel_name, req.user.id, { role });
    if (!built) return res.status(503).json({ error: 'Agora is not configured on this server' });
    res.json({
      token: built.token,
      channel: stream.channel_name,
      uid: req.user.id,
      role,
      app_id: (process.env.AGORA_APP_ID || '').trim(),
      expires_at: built.expireTs,
    });
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: 'Server error' });
  }
});

// GET /live/:id/viewers — viewer count + viewer usernames.
router.get('/live/:id/viewers', async (req, res) => {
  try {
    const streamId = Number(req.params.id);
    const stream = await db.get('SELECT id FROM live_streams WHERE id = ?', [streamId]);
    if (!stream) return res.status(404).json({ error: 'Stream not found' });
    const viewers = await db.all(`
      SELECT lv.user_id, u.username FROM live_viewers lv
      JOIN users u ON u.id = lv.user_id WHERE lv.stream_id = ? ORDER BY lv.joined_at ASC`, [streamId]);
    res.json({ stream_id: streamId, viewer_count: viewers.length, viewers });
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: 'Server error' });
  }
});

// POST /live/:id/join — register as a viewer (idempotent).
router.post('/live/:id/join', requireAuth, async (req, res) => {
  try {
    const streamId = Number(req.params.id);
    const stream = await db.get('SELECT * FROM live_streams WHERE id = ?', [streamId]);
    if (!stream) return res.status(404).json({ error: 'Stream not found' });
    if (stream.status !== 'live') return res.status(409).json({ error: 'Stream is not live' });
    // Guarded insert (works on both SQLite and Postgres — INSERT OR IGNORE
    // is SQLite-only, so check first instead of relying on it).
    const exists = await db.get('SELECT 1 AS x FROM live_viewers WHERE stream_id = ? AND user_id = ?', [streamId, req.user.id]);
    if (!exists) await db.run('INSERT INTO live_viewers (stream_id, user_id) VALUES (?, ?)', [streamId, req.user.id]);
    res.json({ stream_id: streamId, viewer_count: await viewerCount(streamId) });
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: 'Server error' });
  }
});

// POST /live/:id/leave — remove yourself from viewers.
router.post('/live/:id/leave', requireAuth, async (req, res) => {
  try {
    const streamId = Number(req.params.id);
    await db.run('DELETE FROM live_viewers WHERE stream_id = ? AND user_id = ?', [streamId, req.user.id]);
    res.json({ stream_id: streamId, viewer_count: await viewerCount(streamId) });
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: 'Server error' });
  }
});

// GET /live/:id/comments — newest last (chat order). Poll this from the app.
router.get('/live/:id/comments', async (req, res) => {
  try {
    const streamId = Number(req.params.id);
    const comments = await db.all(`
      SELECT c.*, u.username FROM live_comments c JOIN users u ON u.id = c.user_id
      WHERE c.stream_id = ? ORDER BY c.created_at ASC, c.id ASC LIMIT 200`, [streamId]);
    res.json({ comments });
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: 'Server error' });
  }
});

// POST /live/:id/comments — post a live comment. When Socket.io is added,
// the server should also emit `live_comment` with this row to the stream room.
router.post('/live/:id/comments', requireAuth, async (req, res) => {
  try {
    const streamId = Number(req.params.id);
    const { text } = req.body || {};
    if (!text || !String(text).trim()) return res.status(400).json({ error: 'text is required' });
    const stream = await db.get('SELECT id FROM live_streams WHERE id = ?', [streamId]);
    if (!stream) return res.status(404).json({ error: 'Stream not found' });
    const r = await db.run(
      'INSERT INTO live_comments (stream_id, user_id, text) VALUES (?, ?, ?)',
      [streamId, req.user.id, String(text).slice(0, 500)],
    );
    const comment = await db.get(`
      SELECT c.*, u.username FROM live_comments c JOIN users u ON u.id = c.user_id WHERE c.id = ?`, [r.lastID]);
    res.status(201).json({ ...comment, socket_event: 'live_comment' });
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: 'Server error' });
  }
});

// ---------------------------------------------------------------------------
// Shopping
// ---------------------------------------------------------------------------

// POST /products — create a product (owner = logged-in user).
router.post('/products', requireAuth, async (req, res) => {
  try {
    const { name, price, currency, link, image_url } = req.body || {};
    if (!name || !String(name).trim()) return res.status(400).json({ error: 'name is required' });
    const priceNum = Number(price);
    if (Number.isNaN(priceNum) || priceNum < 0) return res.status(400).json({ error: 'price must be a number >= 0' });
    const r = await db.run(
      'INSERT INTO products (user_id, name, price, currency, link, image_url) VALUES (?, ?, ?, ?, ?, ?)',
      [req.user.id, String(name).slice(0, 200), priceNum, String(currency || 'USD').slice(0, 10), String(link || '').slice(0, 500), String(image_url || '').slice(0, 500)],
    );
    const product = await db.get('SELECT * FROM products WHERE id = ?', [r.lastID]);
    res.status(201).json(product);
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: 'Server error' });
  }
});

// GET /products?user_id= — list products (optionally filtered by owner).
router.get('/products', async (req, res) => {
  try {
    const userId = req.query.user_id ? Number(req.query.user_id) : null;
    const products = userId
      ? await db.all('SELECT * FROM products WHERE user_id = ? ORDER BY created_at DESC, id DESC', [userId])
      : await db.all('SELECT * FROM products ORDER BY created_at DESC, id DESC LIMIT 100');
    res.json({ products });
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: 'Server error' });
  }
});

// GET /shop — global shopping feed: the latest products plus the latest
// posts that have product tags (each with its tags + full product details
// embedded, so the Shopping tab can render a product grid without
// N extra requests). No auth needed; no checkout is involved.
router.get('/shop', async (req, res) => {
  try {
    const products = await db.all(
      'SELECT * FROM products ORDER BY created_at DESC, id DESC LIMIT 50',
    );
    const posts = await db.all(`
      SELECT DISTINCT p.*, u.username FROM posts p
      JOIN users u ON u.id = p.user_id
      JOIN product_tags t ON t.post_id = p.id
      ORDER BY p.created_at DESC, p.id DESC LIMIT 50`);
    const taggedPosts = [];
    for (const p of posts) {
      const tags = await db.all(`
        SELECT t.*, pr.name, pr.price, pr.currency, pr.link, pr.image_url,
               pr.user_id AS product_user_id
        FROM product_tags t JOIN products pr ON pr.id = t.product_id
        WHERE t.post_id = ? ORDER BY t.id ASC`, [p.id]);
      taggedPosts.push({
        ...p,
        tags: tags.map((t) => ({
          id: t.id, post_id: t.post_id, product_id: t.product_id,
          x: Number(t.x), y: Number(t.y),
          product: { id: t.product_id, user_id: t.product_user_id, name: t.name, price: Number(t.price), currency: t.currency, link: t.link, image_url: t.image_url },
        })),
      });
    }
    res.json({ products, tagged_posts: taggedPosts });
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: 'Server error' });
  }
});

// GET /users/:id/shop — a user's shop: their products + their posts that
// have product tags (so the Shopping tab can show both).
router.get('/users/:id/shop', async (req, res) => {
  try {
    const userId = Number(req.params.id);
    const user = await db.get('SELECT id FROM users WHERE id = ?', [userId]);
    if (!user) return res.status(404).json({ error: 'User not found' });
    const products = await db.all('SELECT * FROM products WHERE user_id = ? ORDER BY created_at DESC, id DESC', [userId]);
    const taggedPosts = await db.all(`
      SELECT DISTINCT p.id, p.image_url, p.caption FROM posts p
      JOIN product_tags t ON t.post_id = p.id
      JOIN products pr ON pr.id = t.product_id
      WHERE pr.user_id = ? ORDER BY p.created_at DESC, p.id DESC LIMIT 50`, [userId]);
    res.json({ user_id: userId, products, tagged_posts: taggedPosts });
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: 'Server error' });
  }
});

// POST /posts/:id/tags — tag a product on a post at normalised (x, y).
// Only the post owner (or the product owner) may tag; x/y must be 0..1.
router.post('/posts/:id/tags', requireAuth, async (req, res) => {
  try {
    const postId = Number(req.params.id);
    const { product_id, x, y } = req.body || {};
    const productId = Number(product_id);
    if (!productId) return res.status(400).json({ error: 'product_id is required' });
    const post = await db.get('SELECT * FROM posts WHERE id = ?', [postId]);
    if (!post) return res.status(404).json({ error: 'Post not found' });
    const product = await db.get('SELECT * FROM products WHERE id = ?', [productId]);
    if (!product) return res.status(404).json({ error: 'Product not found' });
    if (post.user_id !== req.user.id && product.user_id !== req.user.id) {
      return res.status(403).json({ error: 'Only the post owner or product owner can tag this post' });
    }
    const nx = Math.min(1, Math.max(0, Number(x ?? 0.5)));
    const ny = Math.min(1, Math.max(0, Number(y ?? 0.5)));
    if (Number.isNaN(nx) || Number.isNaN(ny)) return res.status(400).json({ error: 'x and y must be numbers between 0 and 1' });
    const existing = await db.get('SELECT * FROM product_tags WHERE post_id = ? AND product_id = ?', [postId, productId]);
    if (existing) {
      await db.run('UPDATE product_tags SET x = ?, y = ? WHERE id = ?', [nx, ny, existing.id]);
      const updated = await db.get('SELECT * FROM product_tags WHERE id = ?', [existing.id]);
      return res.json({ ...updated, product });
    }
    const r = await db.run(
      'INSERT INTO product_tags (post_id, product_id, x, y) VALUES (?, ?, ?, ?)',
      [postId, productId, nx, ny],
    );
    const tag = await db.get('SELECT * FROM product_tags WHERE id = ?', [r.lastID]);
    res.status(201).json({ ...tag, product });
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: 'Server error' });
  }
});

// GET /posts/:id/tags — tags on a post, each with full product details.
router.get('/posts/:id/tags', async (req, res) => {
  try {
    const postId = Number(req.params.id);
    const tags = await db.all(`
      SELECT t.*, p.name, p.price, p.currency, p.link, p.image_url, p.user_id AS product_user_id
      FROM product_tags t JOIN products p ON p.id = t.product_id
      WHERE t.post_id = ? ORDER BY t.id ASC`, [postId]);
    res.json({
      tags: tags.map((t) => ({
        id: t.id, post_id: t.post_id, product_id: t.product_id, x: Number(t.x), y: Number(t.y),
        product: { id: t.product_id, user_id: t.product_user_id, name: t.name, price: Number(t.price), currency: t.currency, link: t.link, image_url: t.image_url },
      })),
    });
  } catch (e) {
    console.error(e);
    res.status(500).json({ error: 'Server error' });
  }
});

module.exports = { liveShopRouter: router, ensureLiveShopTables, agoraConfigured };
