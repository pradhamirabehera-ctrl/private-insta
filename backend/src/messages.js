// Direct Messages — one-to-one chat, REST + Socket.io (Agent 3 / Realtime).
//
// Local-first: conversations and messages live in SQLite/Postgres
// (same database as the rest of the app). MongoDB is NOT connected:
// if MONGO_URL is set in future, the message store can be swapped to
// the `conversations` / `messages` collections with the same field names
// (see useMongo() below) — until then every read/write here uses SQLite.
// No external service is contacted by this file.
//
// Tables:
//   conversations(id, user1_id, user2_id, last_message, last_message_at, created_at,
//                 UNIQUE(user1_id, user2_id))   -- user1_id is always the smaller id
//   messages(id, conversation_id, sender_id, text, media_url, media_type, status, created_at)
//     status: 'sent' | 'delivered' | 'read'; media_type: 'text' | 'image' | 'video'
const path = require('path');
const multer = require('multer');
const { Router } = require('express');

/** MongoDB is intentionally not connected. This is the future swap point. */
function useMongo() {
  return Boolean((process.env.MONGO_URL || '').trim());
}

async function ensureMessageTables(db) {
  // One statement per db.run(): SQLite's prepare() only executes the
  // first statement in a multi-statement string.
  const statements = db.isPostgres ? [
    `CREATE TABLE IF NOT EXISTS conversations (
      id SERIAL PRIMARY KEY,
      user1_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      user2_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      last_message TEXT DEFAULT '',
      last_message_at TIMESTAMPTZ,
      created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
      UNIQUE (user1_id, user2_id)
    )`,
    `CREATE TABLE IF NOT EXISTS messages (
      id SERIAL PRIMARY KEY,
      conversation_id INTEGER NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
      sender_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      text TEXT DEFAULT '',
      media_url TEXT,
      media_type TEXT NOT NULL DEFAULT 'text',
      status TEXT NOT NULL DEFAULT 'sent',
      created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
    )`,
    'CREATE INDEX IF NOT EXISTS idx_messages_conversation ON messages(conversation_id)',
    'CREATE INDEX IF NOT EXISTS idx_messages_created ON messages(created_at)',
  ] : [
    `CREATE TABLE IF NOT EXISTS conversations (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      user1_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      user2_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      last_message TEXT DEFAULT '',
      last_message_at TEXT,
      created_at TEXT NOT NULL DEFAULT (datetime('now')),
      UNIQUE (user1_id, user2_id)
    )`,
    `CREATE TABLE IF NOT EXISTS messages (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      conversation_id INTEGER NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
      sender_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      text TEXT DEFAULT '',
      media_url TEXT,
      media_type TEXT NOT NULL DEFAULT 'text',
      status TEXT NOT NULL DEFAULT 'sent',
      created_at TEXT NOT NULL DEFAULT (datetime('now'))
    )`,
    'CREATE INDEX IF NOT EXISTS idx_messages_conversation ON messages(conversation_id)',
    'CREATE INDEX IF NOT EXISTS idx_messages_created ON messages(created_at)',
  ];
  for (const sql of statements) await db.run(sql);
}

function orderedPair(a, b) {
  return Number(a) < Number(b) ? [Number(a), Number(b)] : [Number(b), Number(a)];
}

/** Find the 1-1 conversation between two users, creating it if needed. */
async function findOrCreateConversation(db, userA, userB) {
  const [u1, u2] = orderedPair(userA, userB);
  let conv = await db.get(
    'SELECT * FROM conversations WHERE user1_id = ? AND user2_id = ?',
    [u1, u2],
  );
  if (!conv) {
    const r = await db.run(
      'INSERT INTO conversations (user1_id, user2_id) VALUES (?, ?)',
      [u1, u2],
    );
    conv = await db.get('SELECT * FROM conversations WHERE id = ?', [r.lastID]);
  }
  return conv;
}

async function getConversation(db, conversationId, userId) {
  const conv = await db.get('SELECT * FROM conversations WHERE id = ?', [Number(conversationId)]);
  if (!conv) return null;
  if (conv.user1_id !== Number(userId) && conv.user2_id !== Number(userId)) return null;
  return conv;
}

function otherUserId(conv, me) {
  return conv.user1_id === Number(me) ? conv.user2_id : conv.user1_id;
}

function messageRow(m) {
  return {
    id: m.id,
    conversation_id: m.conversation_id,
    sender_id: m.sender_id,
    text: m.text || '',
    media_url: m.media_url || null,
    media_type: m.media_type || 'text',
    status: m.status || 'sent',
    created_at: m.created_at,
  };
}

/**
 * Insert a message and update the conversation preview.
 * Returns the stored message row. `emit` is an optional
 * (event, payload) => void supplied by realtime.js (Socket.io).
 */
async function insertMessage(db, { conversationId, senderId, text = '', mediaUrl = null, mediaType = 'text', emit }) {
  const r = await db.run(
    'INSERT INTO messages (conversation_id, sender_id, text, media_url, media_type, status) VALUES (?, ?, ?, ?, ?, ?)',
    [conversationId, senderId, text, mediaUrl, mediaType, 'sent'],
  );
  const msg = await db.get('SELECT * FROM messages WHERE id = ?', [r.lastID]);
  const preview = text ? text : (mediaType === 'image' ? '📷 Photo' : mediaType === 'video' ? '🎬 Video' : '');
  await db.run(
    'UPDATE conversations SET last_message = ?, last_message_at = ? WHERE id = ?',
    [preview, msg.created_at, conversationId],
  );
  return messageRow(msg);
}

async function markConversationRead(db, conversationId, readerId) {
  const conv = await getConversation(db, conversationId, readerId);
  if (!conv) return { updated: 0, messageIds: [] };
  const unread = await db.all(
    "SELECT id FROM messages WHERE conversation_id = ? AND sender_id != ? AND status != 'read'",
    [conversationId, readerId],
  );
  if (unread.length === 0) return { updated: 0, messageIds: [] };
  const ids = unread.map((m) => m.id);
  await db.run(
    `UPDATE messages SET status = 'read' WHERE id IN (${ids.map(() => '?').join(',')})`,
    ids,
  );
  return { updated: ids.length, messageIds: ids };
}

async function markDelivered(db, conversationId, recipientId) {
  const sent = await db.all(
    "SELECT id FROM messages WHERE conversation_id = ? AND sender_id != ? AND status = 'sent'",
    [conversationId, recipientId],
  );
  if (sent.length === 0) return [];
  const ids = sent.map((m) => m.id);
  await db.run(
    `UPDATE messages SET status = 'delivered' WHERE id IN (${ids.map(() => '?').join(',')})`,
    ids,
  );
  return ids;
}

/**
 * Express router factory. Deps injected; `notify` and `emitToUser` are
 * wired by realtime.js so REST sends also reach the socket in real time.
 */
function createMessagesRouter({ db, storage, requireAuth, notify, emitToUser }) {
  const router = Router();

  const upload = multer({
    storage: multer.memoryStorage(),
    limits: { fileSize: 50 * 1024 * 1024 },
    fileFilter: (req, file, cb) => {
      if (file.mimetype.startsWith('image/') || file.mimetype.startsWith('video/')) cb(null, true);
      else cb(new Error('Only image or video files are allowed'));
    },
  });

  // POST /conversations — find or create a 1-1 conversation.
  router.post('/', requireAuth, async (req, res) => {
    try {
      const recipientId = Number(req.body.recipient_id ?? req.body.user_id ?? req.body.other_user_id);
      if (!recipientId || recipientId === req.user.id) {
        return res.status(400).json({ error: 'recipient_id is required and must be another user' });
      }
      const recipient = await db.get('SELECT id, username, avatar_url FROM users WHERE id = ?', [recipientId]);
      if (!recipient) return res.status(404).json({ error: 'User not found' });
      const conv = await findOrCreateConversation(db, req.user.id, recipientId);
      res.status(201).json({ ...conv, other_user: recipient });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  // GET /conversations — chat list with last-message preview + unread count.
  router.get('/', requireAuth, async (req, res) => {
    try {
      const me = req.user.id;
      const rows = await db.all(`
        SELECT c.*, u.id AS other_id, u.username AS other_username, u.avatar_url AS other_avatar_url,
          (SELECT COUNT(*) FROM messages m WHERE m.conversation_id = c.id AND m.sender_id != ? AND m.status != 'read') AS unread_count
        FROM conversations c
        JOIN users u ON u.id = CASE WHEN c.user1_id = ? THEN c.user2_id ELSE c.user1_id END
        WHERE c.user1_id = ? OR c.user2_id = ?
        ORDER BY COALESCE(c.last_message_at, c.created_at) DESC, c.id DESC`,
        [me, me, me, me]);
      res.json({
        conversations: rows.map((c) => ({
          id: c.id,
          user_id: c.other_id,
          username: c.other_username,
          avatar_url: c.other_avatar_url,
          last_message: c.last_message || '',
          last_message_at: c.last_message_at,
          unread_count: Number(c.unread_count),
          created_at: c.created_at,
        })),
      });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  // GET /conversations/:id/messages — oldest first (chat order), ?limit=100.
  router.get('/:id/messages', requireAuth, async (req, res) => {
    try {
      const conv = await getConversation(db, req.params.id, req.user.id);
      if (!conv) return res.status(404).json({ error: 'Conversation not found' });
      const limit = Math.min(Math.max(Number(req.query.limit) || 100, 1), 200);
      const rows = await db.all(
        'SELECT * FROM messages WHERE conversation_id = ? ORDER BY created_at ASC, id ASC LIMIT ?',
        [conv.id, limit],
      );
      res.json({ messages: rows.map(messageRow) });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  // POST /conversations/:id/messages — send text and/or an image/video file.
  router.post('/:id/messages', requireAuth, upload.single('media'), async (req, res) => {
    try {
      const conv = await getConversation(db, req.params.id, req.user.id);
      if (!conv) return res.status(404).json({ error: 'Conversation not found' });
      const text = (req.body.text || '').toString();
      let mediaUrl = (req.body.media_url || '').toString().trim() || null;
      let mediaType = (req.body.media_type || '').toString().trim() || 'text';
      if (req.file) {
        const crypto = require('crypto');
        const ext = path.extname(req.file.originalname || '').toLowerCase() || (req.file.mimetype.startsWith('video/') ? '.mp4' : '.jpg');
        const filename = `${Date.now()}-${crypto.randomBytes(6).toString('hex')}${ext}`;
        mediaUrl = await storage.saveFile(req.file.buffer, filename, req.file.mimetype);
        mediaType = req.file.mimetype.startsWith('video/') ? 'video' : 'image';
      }
      if (!text.trim() && !mediaUrl) return res.status(400).json({ error: 'text or a media file is required' });
      const msg = await insertMessage(db, {
        conversationId: conv.id, senderId: req.user.id, text, mediaUrl, mediaType,
      });
      const otherId = otherUserId(conv, req.user.id);
      if (emitToUser) emitToUser(otherId, 'message_received', { message: msg, conversation_id: conv.id });
      if (notify) {
        await notify({
          userId: otherId, type: 'dm', actorId: req.user.id, actorUsername: req.user.username,
          text: `${req.user.username} sent you a message`,
        }).catch(() => {});
      }
      res.status(201).json(msg);
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  // POST /conversations/:id/read — mark the other user's messages read.
  router.post('/:id/read', requireAuth, async (req, res) => {
    try {
      const conv = await getConversation(db, req.params.id, req.user.id);
      if (!conv) return res.status(404).json({ error: 'Conversation not found' });
      const result = await markConversationRead(db, conv.id, req.user.id);
      if (result.updated > 0 && emitToUser) {
        emitToUser(otherUserId(conv, req.user.id), 'message_read', {
          conversation_id: conv.id, reader_id: req.user.id, message_ids: result.messageIds,
        });
      }
      res.json({ read: result.updated });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  return router;
}

module.exports = {
  createMessagesRouter, ensureMessageTables, findOrCreateConversation,
  getConversation, insertMessage, markConversationRead, markDelivered,
  otherUserId, messageRow, useMongo,
};
