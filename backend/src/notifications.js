// Notifications — in-app notification centre (Agent 3 / Realtime).
//
// Local-first: notifications and per-user settings live in SQLite/Postgres.
// No external service is contacted. Push notifications (FCM) are a stub:
// sendPushNotification() only logs what it *would* send when FCM env vars
// are present, and does nothing otherwise. Firebase is NOT connected and
// firebase-admin is NOT a dependency — wiring real FCM is a future step
// that needs a Firebase project + service-account key from the user.
//
// Types: 'like' | 'comment' | 'follow' | 'dm' | 'mention' | 'story_mention'
// Settings columns map 1:1 to types: likes, comments, follows, dm, mentions.
// When a type is disabled in settings, createNotification() skips it
// entirely (no row, no socket emit, no push attempt).
//
// Tables:
//   notifications(id, user_id, type, actor_id, actor_username, post_id, text, is_read, created_at)
//     is_read is INTEGER 0/1 in both SQLite and Postgres (avoids boolean
//     parameter-casting differences between the two drivers).
//   notification_settings(user_id PK, likes, comments, follows, dm, mentions,
//                         push_enabled, updated_at)
const { Router } = require('express');

const TYPE_TO_SETTING = {
  like: 'likes',
  comment: 'comments',
  follow: 'follows',
  dm: 'dm',
  mention: 'mentions',
  story_mention: 'mentions',
};

async function ensureNotificationTables(db) {
  // One statement per db.run(): SQLite's prepare() only executes the
  // first statement in a multi-statement string.
  const statements = db.isPostgres ? [
    `CREATE TABLE IF NOT EXISTS notifications (
      id SERIAL PRIMARY KEY,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      type TEXT NOT NULL,
      actor_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
      actor_username TEXT DEFAULT '',
      post_id INTEGER,
      text TEXT NOT NULL DEFAULT '',
      is_read INTEGER NOT NULL DEFAULT 0,
      created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
    )`,
    `CREATE TABLE IF NOT EXISTS notification_settings (
      user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
      likes INTEGER NOT NULL DEFAULT 1,
      comments INTEGER NOT NULL DEFAULT 1,
      follows INTEGER NOT NULL DEFAULT 1,
      dm INTEGER NOT NULL DEFAULT 1,
      mentions INTEGER NOT NULL DEFAULT 1,
      push_enabled INTEGER NOT NULL DEFAULT 1,
      updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
    )`,
    'CREATE INDEX IF NOT EXISTS idx_notifications_user ON notifications(user_id)',
    'CREATE INDEX IF NOT EXISTS idx_notifications_created ON notifications(created_at DESC)',
  ] : [
    `CREATE TABLE IF NOT EXISTS notifications (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      type TEXT NOT NULL,
      actor_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
      actor_username TEXT DEFAULT '',
      post_id INTEGER,
      text TEXT NOT NULL DEFAULT '',
      is_read INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL DEFAULT (datetime('now'))
    )`,
    `CREATE TABLE IF NOT EXISTS notification_settings (
      user_id INTEGER PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
      likes INTEGER NOT NULL DEFAULT 1,
      comments INTEGER NOT NULL DEFAULT 1,
      follows INTEGER NOT NULL DEFAULT 1,
      dm INTEGER NOT NULL DEFAULT 1,
      mentions INTEGER NOT NULL DEFAULT 1,
      push_enabled INTEGER NOT NULL DEFAULT 1,
      updated_at TEXT NOT NULL DEFAULT (datetime('now'))
    )`,
    'CREATE INDEX IF NOT EXISTS idx_notifications_user ON notifications(user_id)',
    'CREATE INDEX IF NOT EXISTS idx_notifications_created ON notifications(created_at DESC)',
  ];
  for (const sql of statements) await db.run(sql);
}

function settingsRow(s) {
  if (!s) return { likes: true, comments: true, follows: true, dm: true, mentions: true, push_enabled: true };
  const b = (v) => v === 1 || v === true || v === '1';
  return {
    likes: b(s.likes), comments: b(s.comments), follows: b(s.follows),
    dm: b(s.dm), mentions: b(s.mentions), push_enabled: b(s.push_enabled),
  };
}

async function getSettings(db, userId) {
  const row = await db.get('SELECT * FROM notification_settings WHERE user_id = ?', [userId]);
  return settingsRow(row);
}

/**
 * FCM push stub — intentionally does NOT contact Firebase.
 * If FCM env vars are ever set, this logs the payload that would be sent
 * so the wiring can be verified without a Firebase project. Returns
 * { sent: false, reason } in local mode.
 */
function sendPushNotification(userId, notification) {
  const fcmConfigured = Boolean(process.env.FCM_SERVER_KEY || process.env.FIREBASE_PROJECT_ID);
  if (!fcmConfigured) return { sent: false, reason: 'fcm-not-configured' };
  console.log(`[fcm-stub] would send push to user ${userId}: ${notification.type} — ${notification.text}`);
  return { sent: false, reason: 'fcm-stub-only-no-firebase-admin' };
}

/**
 * Create a notification (respecting the recipient's settings), emit it
 * over Socket.io when `emitToUser` is supplied, and attempt a push via
 * the FCM stub. Returns the notification row, or null when skipped.
 * Signature is (db, emitToUser, fields) so realtime.js can bind emitToUser
 * once and pass the resulting `notify` function to stories/messages.
 */
function makeNotifier(db, emitToUser) {
  return async function notify({ userId, type, actorId = null, actorUsername = '', postId = null, text = '' }) {
    if (!userId) return null;
    if (actorId && Number(actorId) === Number(userId)) return null; // never notify yourself
    const settings = await getSettings(db, userId);
    const column = TYPE_TO_SETTING[type];
    if (column && settings[column] === false) return null; // type disabled
    const r = await db.run(
      'INSERT INTO notifications (user_id, type, actor_id, actor_username, post_id, text) VALUES (?, ?, ?, ?, ?, ?)',
      [userId, type, actorId, actorUsername, postId, text],
    );
    const row = await db.get('SELECT * FROM notifications WHERE id = ?', [r.lastID]);
    const payload = {
      id: row.id, user_id: row.user_id, type: row.type, actor_id: row.actor_id,
      actor_username: row.actor_username, post_id: row.post_id, text: row.text,
      is_read: false, created_at: row.created_at,
    };
    if (emitToUser) emitToUser(userId, 'new_notification', payload);
    if (settings.push_enabled) sendPushNotification(userId, payload);
    return payload;
  };
}

function notificationRow(n) {
  return {
    id: n.id, user_id: n.user_id, type: n.type, actor_id: n.actor_id,
    actor_username: n.actor_username || '', post_id: n.post_id,
    text: n.text || '', is_read: Boolean(n.is_read), created_at: n.created_at,
  };
}

function createNotificationsRouter({ db, requireAuth }) {
  const router = Router();

  // GET /notifications — newest first, ?limit=50, ?unread_only=1
  router.get('/', requireAuth, async (req, res) => {
    try {
      const limit = Math.min(Math.max(Number(req.query.limit) || 50, 1), 100);
      const unreadOnly = req.query.unread_only === '1' || req.query.unread_only === 'true';
      const rows = await db.all(
        `SELECT * FROM notifications WHERE user_id = ? ${unreadOnly ? 'AND is_read = 0' : ''} ORDER BY created_at DESC, id DESC LIMIT ?`,
        [req.user.id, limit],
      );
      res.json({ notifications: rows.map(notificationRow) });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  // GET /notifications/unread-count
  router.get('/unread-count', requireAuth, async (req, res) => {
    try {
      const row = await db.get(
        'SELECT COUNT(*) AS n FROM notifications WHERE user_id = ? AND is_read = 0',
        [req.user.id],
      );
      res.json({ unread_count: Number(row.n) });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  // POST /notifications/:id/read — mark one as read (own notifications only).
  router.post('/:id/read', requireAuth, async (req, res) => {
    try {
      const n = await db.get('SELECT * FROM notifications WHERE id = ?', [Number(req.params.id)]);
      if (!n) return res.status(404).json({ error: 'Notification not found' });
      if (n.user_id !== req.user.id) return res.status(403).json({ error: 'Not your notification' });
      await db.run('UPDATE notifications SET is_read = 1 WHERE id = ?', [n.id]);
      res.json({ read: true });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  // POST /notifications/read-all
  router.post('/read-all', requireAuth, async (req, res) => {
    try {
      await db.run('UPDATE notifications SET is_read = 1 WHERE user_id = ?', [req.user.id]);
      res.json({ read_all: true });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  // GET /notifications/settings
  router.get('/settings', requireAuth, async (req, res) => {
    try {
      res.json({ settings: await getSettings(db, req.user.id) });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  // PUT /notifications/settings — { likes, comments, follows, dm, mentions, push_enabled }
  // PATCH is accepted as an alias (same semantics: partial update).
  async function updateSettings(req, res) {
    try {
      const current = await getSettings(db, req.user.id);
      const next = { ...current };
      for (const key of ['likes', 'comments', 'follows', 'dm', 'mentions', 'push_enabled']) {
        if (req.body[key] !== undefined) next[key] = req.body[key] === true || req.body[key] === 1 || req.body[key] === '1';
      }
      const vals = ['likes', 'comments', 'follows', 'dm', 'mentions', 'push_enabled'].map((k) => (next[k] ? 1 : 0));
      const existing = await db.get('SELECT user_id FROM notification_settings WHERE user_id = ?', [req.user.id]);
      if (existing) {
        await db.run(
          'UPDATE notification_settings SET likes = ?, comments = ?, follows = ?, dm = ?, mentions = ?, push_enabled = ? WHERE user_id = ?',
          [...vals, req.user.id],
        );
      } else {
        await db.run(
          'INSERT INTO notification_settings (user_id, likes, comments, follows, dm, mentions, push_enabled) VALUES (?, ?, ?, ?, ?, ?, ?)',
          [req.user.id, ...vals],
        );
      }
      res.json({ settings: next });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  }

  router.put('/settings', requireAuth, updateSettings);
  router.patch('/settings', requireAuth, updateSettings);

  return router;
}

module.exports = {
  createNotificationsRouter, ensureNotificationTables, makeNotifier,
  getSettings, sendPushNotification, notificationRow, TYPE_TO_SETTING,
};
