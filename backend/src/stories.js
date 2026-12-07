// Stories — 24-hour disappearing content (Agent 3 / Realtime).
//
// Local-first: stories live in the same SQLite/Postgres database as the
// rest of the app (see src/db.js). No external service is contacted.
// Media is saved through src/storage.js (local uploads/ by default,
// Cloudflare R2 only when R2_* env vars are set).
//
// Expiry: expires_at = created_at + 24h. purgeExpiredStories() deletes
// expired rows (and their local files) — it is run hourly by the cron
// job in src/realtime.js (setInterval) and is exported for tests.
//
// Tables (created by ensureStoriesTables, idempotent — safe to run on
// an existing database):
//   stories(id, user_id, media_url, media_type, caption, expires_at, created_at)
//   story_views(id, story_id, viewer_id, viewed_at, UNIQUE(story_id, viewer_id))
const path = require('path');
const fs = require('fs');
const multer = require('multer');
const { Router } = require('express');

const STORY_TTL_MS = 24 * 60 * 60 * 1000; // 24 hours

async function ensureStoriesTables(db) {
  // One statement per db.run(): SQLite's prepare() only executes the
  // first statement in a multi-statement string (Postgres accepts them
  // all, so splitting keeps both backends identical).
  const statements = db.isPostgres ? [
    `CREATE TABLE IF NOT EXISTS stories (
      id SERIAL PRIMARY KEY,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      media_url TEXT NOT NULL,
      media_type TEXT NOT NULL DEFAULT 'image',
      caption TEXT DEFAULT '',
      expires_at TIMESTAMPTZ NOT NULL,
      created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
    )`,
    `CREATE TABLE IF NOT EXISTS story_views (
      id SERIAL PRIMARY KEY,
      story_id INTEGER NOT NULL REFERENCES stories(id) ON DELETE CASCADE,
      viewer_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      viewed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
      UNIQUE (story_id, viewer_id)
    )`,
    'CREATE INDEX IF NOT EXISTS idx_stories_user ON stories(user_id)',
    'CREATE INDEX IF NOT EXISTS idx_stories_expires ON stories(expires_at)',
  ] : [
    `CREATE TABLE IF NOT EXISTS stories (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      media_url TEXT NOT NULL,
      media_type TEXT NOT NULL DEFAULT 'image',
      caption TEXT DEFAULT '',
      expires_at TEXT NOT NULL,
      created_at TEXT NOT NULL DEFAULT (datetime('now'))
    )`,
    `CREATE TABLE IF NOT EXISTS story_views (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      story_id INTEGER NOT NULL REFERENCES stories(id) ON DELETE CASCADE,
      viewer_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      viewed_at TEXT NOT NULL DEFAULT (datetime('now')),
      UNIQUE (story_id, viewer_id)
    )`,
    'CREATE INDEX IF NOT EXISTS idx_stories_user ON stories(user_id)',
    'CREATE INDEX IF NOT EXISTS idx_stories_expires ON stories(expires_at)',
  ];
  for (const sql of statements) await db.run(sql);
}

/** Delete expired stories and their local files. Returns { deleted }. */
async function purgeExpiredStories(db, uploadsDir) {
  const nowIso = new Date().toISOString();
  const expired = await db.all(
    'SELECT id, media_url FROM stories WHERE expires_at <= ?',
    [nowIso],
  );
  for (const s of expired) {
    // Only delete files we own locally. R2 / absolute URLs are left alone
    // (a production R2 lifecycle rule should clean those up).
    // Never delete a file still referenced by a post or by another
    // (unexpired) story — e.g. seed images shared with demo posts.
    if (uploadsDir && typeof s.media_url === 'string' && s.media_url.startsWith('/uploads/')) {
      const postRef = await db.get('SELECT id FROM posts WHERE image_url = ?', [s.media_url]);
      const otherStory = await db.get(
        'SELECT id FROM stories WHERE media_url = ? AND id != ? AND expires_at > ?',
        [s.media_url, s.id, nowIso],
      );
      if (!postRef && !otherStory) {
        const file = path.join(uploadsDir, path.basename(s.media_url));
        try { fs.unlinkSync(file); } catch { /* already gone — ignore */ }
      }
    }
  }
  if (expired.length > 0) {
    const ids = expired.map((s) => s.id);
    // Delete views first for SQLite builds without ON DELETE CASCADE
    // enforcement in older rows; stories delete cascades in Postgres.
    await db.run(
      `DELETE FROM story_views WHERE story_id IN (${ids.map(() => '?').join(',')})`,
      ids,
    );
    await db.run(
      `DELETE FROM stories WHERE id IN (${ids.map(() => '?').join(',')})`,
      ids,
    );
  }
  if (expired.length > 0) {
    console.log(`[stories] purged ${expired.length} expired stor${expired.length === 1 ? 'y' : 'ies'}`);
  }
  return { deleted: expired.length };
}

/** Privacy: a private account's stories are visible only to the author and accepted followers. */
async function canViewStories(db, viewerId, authorId, authorIsPrivate) {
  if (!authorIsPrivate) return true;
  if (viewerId && Number(viewerId) === Number(authorId)) return true;
  if (!viewerId) return false;
  const f = await db.get(
    'SELECT id FROM follows WHERE follower_id = ? AND following_id = ? AND status = ?',
    [viewerId, authorId, 'accepted'],
  );
  return Boolean(f);
}

function storyRow(s) {
  return {
    id: s.id,
    user_id: s.user_id,
    author_username: s.author_username,
    author_avatar_url: s.author_avatar_url,
    media_url: s.media_url,
    media_type: s.media_type,
    caption: s.caption || '',
    expires_at: s.expires_at,
    created_at: s.created_at,
    viewed_by_me: Boolean(s.viewed_by_me),
  };
}

/**
 * Express router factory. Deps are injected so this file never imports
 * server.js (Agent 2 owns that file) and never opens its own DB connection.
 * @param {object} deps
 * @param {object} deps.db - src/db.js
 * @param {object} deps.storage - src/storage.js (saveFile)
 * @param {Function} deps.requireAuth - src/auth.js
 * @param {Function} deps.optionalAuth - src/auth.js
 * @param {Function} [deps.notify] - (notification) => void, from notifications.js via realtime.js
 */
function createStoriesRouter({ db, storage, requireAuth, optionalAuth, notify }) {
  const router = Router();

  const upload = multer({
    storage: multer.memoryStorage(),
    limits: { fileSize: 50 * 1024 * 1024 }, // 50 MB (short video)
    fileFilter: (req, file, cb) => {
      if (file.mimetype.startsWith('image/') || file.mimetype.startsWith('video/')) cb(null, true);
      else cb(new Error('Only image or video files are allowed'));
    },
  });

  // POST /stories — upload a photo/video story. Expires in 24h.
  router.post('/', requireAuth, upload.single('media'), async (req, res) => {
    try {
      let mediaUrl = (req.body.media_url || '').toString().trim();
      let mediaType = (req.body.media_type || '').toString().trim() || 'image';
      if (req.file) {
        const crypto = require('crypto');
        const ext = path.extname(req.file.originalname || '').toLowerCase() || (req.file.mimetype.startsWith('video/') ? '.mp4' : '.jpg');
        const filename = `${Date.now()}-${crypto.randomBytes(6).toString('hex')}${ext}`;
        mediaUrl = await storage.saveFile(req.file.buffer, filename, req.file.mimetype);
        mediaType = req.file.mimetype.startsWith('video/') ? 'video' : 'image';
      }
      if (!mediaUrl) return res.status(400).json({ error: 'media file (multipart field "media") or media_url is required' });
      const caption = (req.body.caption || '').toString();
      const expiresAt = new Date(Date.now() + STORY_TTL_MS).toISOString();
      const r = await db.run(
        'INSERT INTO stories (user_id, media_url, media_type, caption, expires_at) VALUES (?, ?, ?, ?, ?)',
        [req.user.id, mediaUrl, mediaType, caption, expiresAt],
      );
      const story = await db.get('SELECT * FROM stories WHERE id = ?', [r.lastID]);
      // @mentions in the caption notify the mentioned users.
      if (notify) {
        const mentions = [...new Set([...caption.matchAll(/@([A-Za-z0-9_]+)/g)].map((m) => m[1]))];
        for (const username of mentions) {
          const mentioned = await db.get('SELECT id FROM users WHERE username = ?', [username]);
          if (mentioned && mentioned.id !== req.user.id) {
            await notify({
              userId: mentioned.id, type: 'mention', actorId: req.user.id,
              actorUsername: req.user.username,
              text: `${req.user.username} mentioned you in a story`,
            }).catch(() => {});
          }
        }
      }
      res.status(201).json({ ...story, author_username: req.user.username, viewed_by_me: false });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  // GET /stories/feed — unexpired stories, grouped by author (newest author first).
  router.get('/feed', optionalAuth, async (req, res) => {
    try {
      const me = req.user ? req.user.id : 0;
      const nowIso = new Date().toISOString();
      const rows = await db.all(`
        SELECT s.*, u.username AS author_username, u.avatar_url AS author_avatar_url,
               u.is_private AS author_is_private,
               EXISTS(SELECT 1 FROM story_views v WHERE v.story_id = s.id AND v.viewer_id = ?) AS viewed_by_me
        FROM stories s JOIN users u ON u.id = s.user_id
        WHERE s.expires_at > ?
        ORDER BY s.created_at DESC, s.id DESC
        LIMIT 200`, [me, nowIso]);
      // Privacy filter in JS (keeps the SQL portable across SQLite/Postgres).
      const visible = [];
      for (const s of rows) {
        const isPrivate = s.author_is_private === true || s.author_is_private === 1 || s.author_is_private === '1';
        if (await canViewStories(db, req.user ? req.user.id : null, s.user_id, isPrivate)) visible.push(storyRow(s));
      }
      // Group by author, preserving newest-first order.
      const groups = [];
      const byUser = new Map();
      for (const s of visible) {
        if (!byUser.has(s.user_id)) {
          const g = { user_id: s.user_id, username: s.author_username, avatar_url: s.author_avatar_url, has_unviewed: false, stories: [] };
          byUser.set(s.user_id, g);
          groups.push(g);
        }
        const g = byUser.get(s.user_id);
        g.stories.push(s);
        if (!s.viewed_by_me) g.has_unviewed = true;
      }
      res.json({ groups, stories: visible });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  // GET /stories/:userId — unexpired stories for one user.
  router.get('/:userId', optionalAuth, async (req, res) => {
    try {
      const userId = Number(req.params.userId);
      const author = await db.get('SELECT id, username, avatar_url, is_private FROM users WHERE id = ?', [userId]);
      if (!author) return res.status(404).json({ error: 'User not found' });
      const isPrivate = author.is_private === true || author.is_private === 1 || author.is_private === '1';
      if (!await canViewStories(db, req.user ? req.user.id : null, userId, isPrivate)) {
        return res.status(403).json({ error: 'This account is private' });
      }
      const me = req.user ? req.user.id : 0;
      const nowIso = new Date().toISOString();
      const rows = await db.all(`
        SELECT s.*, u.username AS author_username, u.avatar_url AS author_avatar_url,
               EXISTS(SELECT 1 FROM story_views v WHERE v.story_id = s.id AND v.viewer_id = ?) AS viewed_by_me
        FROM stories s JOIN users u ON u.id = s.user_id
        WHERE s.user_id = ? AND s.expires_at > ?
        ORDER BY s.created_at ASC, s.id ASC`, [me, userId, nowIso]);
      res.json({ stories: rows.map(storyRow) });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  // POST /stories/:id/view — mark a story viewed (drives the ring state).
  router.post('/:id/view', requireAuth, async (req, res) => {
    try {
      const story = await db.get('SELECT id FROM stories WHERE id = ?', [Number(req.params.id)]);
      if (!story) return res.status(404).json({ error: 'Story not found' });
      await db.run(
        'INSERT INTO story_views (story_id, viewer_id) VALUES (?, ?) ON CONFLICT DO NOTHING',
        [story.id, req.user.id],
      ).catch(async () => {
        // SQLite < 3.24 / Postgres without the unique index: fall back to a check-then-insert.
        const existing = await db.get(
          'SELECT id FROM story_views WHERE story_id = ? AND viewer_id = ?',
          [story.id, req.user.id],
        );
        if (!existing) await db.run('INSERT INTO story_views (story_id, viewer_id) VALUES (?, ?)', [story.id, req.user.id]);
      });
      res.json({ viewed: true });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  // GET /stories/:id/viewers — who viewed this story (owner only).
  router.get('/:id/viewers', requireAuth, async (req, res) => {
    try {
      const story = await db.get('SELECT * FROM stories WHERE id = ?', [Number(req.params.id)]);
      if (!story) return res.status(404).json({ error: 'Story not found' });
      if (story.user_id !== req.user.id) return res.status(403).json({ error: 'Only the owner can see viewers' });
      const viewers = await db.all(`
        SELECT u.id, u.username, u.avatar_url, v.viewed_at FROM story_views v
        JOIN users u ON u.id = v.viewer_id WHERE v.story_id = ? ORDER BY v.viewed_at DESC`, [story.id]);
      res.json({ viewers });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  // DELETE /stories/:id — owner only.
  router.delete('/:id', requireAuth, async (req, res) => {
    try {
      const story = await db.get('SELECT * FROM stories WHERE id = ?', [Number(req.params.id)]);
      if (!story) return res.status(404).json({ error: 'Story not found' });
      if (story.user_id !== req.user.id) return res.status(403).json({ error: 'Only the owner can delete a story' });
      await db.run('DELETE FROM stories WHERE id = ?', [story.id]);
      res.json({ deleted: true });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  return router;
}

module.exports = { createStoriesRouter, ensureStoriesTables, purgeExpiredStories, STORY_TTL_MS };
