// Realtime — Socket.io server + wiring for Agent 3 features (Agent 3).
//
// This is the single mount point Agent 2 calls from server.js (see
// MOUNTING.md — server.js itself is NOT edited by Agent 3).
//   const { mountRealtime } = require('./src/realtime');
//   const { io, stop } = await mountRealtime(app, httpServer);
//
// What it does:
//   1. Creates the new tables (stories, story_views, conversations,
//      messages, notifications, notification_settings) via the feature
//      modules — idempotent, safe on an existing database.
//   2. Mounts the REST routers: /stories, /conversations, /notifications.
//   3. Attaches Socket.io to the HTTP server (same port as Express).
//   4. Starts the hourly story-expiry cron (setInterval — no node-cron
//      dependency, no external scheduler).
//
// Socket.io auth: the client sends its JWT as handshake.auth.token
// (verified with the same JWT_SECRET as src/auth.js). Each socket joins
// room `user:<id>` so the server can push to a user anywhere, plus
// `chat:<conversationId>` rooms for per-chat events.
//
// Events (client -> server):
//   join_chat        { conversation_id }              — join a chat room, mark sent->delivered
//   leave_chat       { conversation_id }
//   send_message     { conversation_id?, recipient_id?, text?, media_url?, media_type? }
//   message_read     { conversation_id }
//   typing           { conversation_id, is_typing }
// Events (server -> client):
//   message_received { message, conversation_id }
//   message_sent     { message, conversation_id }     — ack to the sender
//   message_delivered{ conversation_id, message_ids }
//   message_read     { conversation_id, reader_id, message_ids }
//   typing           { conversation_id, user_id, is_typing }
//   new_notification { id, type, actor_username, text, ... }
const jwt = require('jsonwebtoken');
const { Server } = require('socket.io');

const { createStoriesRouter, ensureStoriesTables, purgeExpiredStories } = require('./stories');
const {
  createMessagesRouter, ensureMessageTables, findOrCreateConversation,
  getConversation, insertMessage, markConversationRead, markDelivered, otherUserId,
} = require('./messages');
const {
  createNotificationsRouter, ensureNotificationTables, makeNotifier,
} = require('./notifications');
const { requireAuth, optionalAuth } = require('./auth');
const storage = require('./storage');

const JWT_SECRET = process.env.JWT_SECRET || 'change-me-in-production';
const EXPIRY_JOB_INTERVAL_MS = 60 * 60 * 1000; // 1 hour

async function ensureRealtimeTables(db) {
  await ensureStoriesTables(db);
  await ensureMessageTables(db);
  await ensureNotificationTables(db);
}

/** Start the hourly expiry job. Returns a stop() function. */
function startStoryExpiryJob(db, intervalMs = EXPIRY_JOB_INTERVAL_MS) {
  const run = () => purgeExpiredStories(db, storage.uploadsDir).catch((e) => console.error('[stories] expiry job failed', e));
  const timer = setInterval(run, intervalMs);
  // Run once shortly after startup so a restart cleans up promptly.
  setTimeout(run, 5000);
  return () => { clearInterval(timer); };
}

let ioInstance = null;
const onlineUsers = new Set();

function getIo() { return ioInstance; }

/** Emit to one user wherever they are connected (room `user:<id>`). */
function emitToUser(userId, event, payload) {
  if (ioInstance) ioInstance.to(`user:${userId}`).emit(event, payload);
}

function initSocket(httpServer, db) {
  const io = new Server(httpServer, {
    cors: { origin: '*', methods: ['GET', 'POST'] },
  });
  ioInstance = io;

  // Auth middleware — same JWT as the REST API.
  io.use((socket, next) => {
    const token = socket.handshake.auth?.token || socket.handshake.query?.token;
    if (!token) return next(new Error('Missing token'));
    try {
      socket.user = jwt.verify(token, JWT_SECRET);
      next();
    } catch {
      next(new Error('Invalid or expired token'));
    }
  });

  const notify = makeNotifier(db, emitToUser);

  io.on('connection', (socket) => {
    const me = socket.user.id;
    onlineUsers.add(me);
    socket.join(`user:${me}`);

    socket.on('join_chat', async ({ conversation_id: conversationId } = {}) => {
      const conv = await getConversation(db, conversationId, me).catch(() => null);
      if (!conv) return socket.emit('error', { message: 'Conversation not found' });
      socket.join(`chat:${conv.id}`);
      // Joining means I am online reading: my peer's sent messages are delivered.
      const newlyDelivered = await markDelivered(db, conv.id, me);
      if (newlyDelivered.length > 0) {
        io.to(`chat:${conv.id}`).emit('message_delivered', {
          conversation_id: conv.id, message_ids: newlyDelivered,
        });
      }
    });

    socket.on('leave_chat', ({ conversation_id: conversationId } = {}) => {
      if (conversationId) socket.leave(`chat:${conversationId}`);
    });

    socket.on('send_message', async (payload = {}) => {
      try {
        const { conversation_id: conversationId, recipient_id: recipientId, text = '', media_url: mediaUrl = null, media_type: mediaType = 'text' } = payload;
        let conv = null;
        if (conversationId) {
          conv = await getConversation(db, conversationId, me);
          if (!conv) return socket.emit('error', { message: 'Conversation not found' });
        } else if (recipientId) {
          const recipient = await db.get('SELECT id FROM users WHERE id = ?', [Number(recipientId)]);
          if (!recipient || Number(recipientId) === Number(me)) {
            return socket.emit('error', { message: 'Invalid recipient' });
          }
          conv = await findOrCreateConversation(db, me, recipientId);
        } else {
          return socket.emit('error', { message: 'conversation_id or recipient_id is required' });
        }
        if (!String(text).trim() && !mediaUrl) {
          return socket.emit('error', { message: 'text or media_url is required' });
        }
        const msg = await insertMessage(db, {
          conversationId: conv.id, senderId: me, text: String(text), mediaUrl, mediaType,
        });
        const otherId = otherUserId(conv, me);
        // Delivered immediately if the recipient is online.
        if (onlineUsers.has(otherId)) {
          await db.run("UPDATE messages SET status = 'delivered' WHERE id = ?", [msg.id]);
          msg.status = 'delivered';
          io.to(`chat:${conv.id}`).emit('message_delivered', { conversation_id: conv.id, message_ids: [msg.id] });
        }
        io.to(`chat:${conv.id}`).emit('message_received', { message: msg, conversation_id: conv.id });
        socket.emit('message_sent', { message: msg, conversation_id: conv.id });
        await notify({
          userId: otherId, type: 'dm', actorId: me, actorUsername: socket.user.username,
          text: `${socket.user.username} sent you a message`,
        }).catch(() => {});
      } catch (e) {
        console.error('[socket] send_message failed', e);
        socket.emit('error', { message: 'Failed to send message' });
      }
    });

    socket.on('message_read', async ({ conversation_id: conversationId } = {}) => {
      try {
        const result = await markConversationRead(db, conversationId, me);
        if (result.updated > 0) {
          io.to(`chat:${conversationId}`).emit('message_read', {
            conversation_id: Number(conversationId), reader_id: me, message_ids: result.messageIds,
          });
        }
      } catch (e) { console.error('[socket] message_read failed', e); }
    });

    socket.on('typing', ({ conversation_id: conversationId, is_typing: isTyping } = {}) => {
      if (!conversationId) return;
      socket.to(`chat:${conversationId}`).emit('typing', {
        conversation_id: Number(conversationId), user_id: me, is_typing: Boolean(isTyping),
      });
    });

    socket.on('disconnect', () => {
      onlineUsers.delete(me);
    });
  });

  return io;
}

/**
 * Mount everything Agent 3 owns onto an Express app + HTTP server.
 * Call once from server.js main(), after db.init():
 *   const server = http.createServer(app);
 *   const { io, stop } = await mountRealtime(app, server);
 *   server.listen(PORT, ...);
 * Returns { io, stop } — stop() clears the expiry timer and closes Socket.io.
 */
async function mountRealtime(app, httpServer, opts = {}) {
  const db = require('./db');
  await ensureRealtimeTables(db);
  const notify = makeNotifier(db, emitToUser);
  const emit = (userId, event, payload) => emitToUser(userId, event, payload);

  app.use('/stories', createStoriesRouter({ db, storage, requireAuth, optionalAuth, notify }));
  app.use('/conversations', createMessagesRouter({ db, storage, requireAuth, notify, emitToUser: emit }));
  // /chats is an alias for /conversations (same router, same handlers).
  app.use('/chats', createMessagesRouter({ db, storage, requireAuth, notify, emitToUser: emit }));
  app.use('/notifications', createNotificationsRouter({ db, requireAuth }));

  const io = initSocket(httpServer, db);
  // initSocket creates its own notifier bound to the live io instance;
  // the routers above use `notify` bound to emitToUser, which reads the
  // same ioInstance — both paths emit to `user:<id>`.
  const stopExpiry = opts.disableExpiryJob ? () => {} : startStoryExpiryJob(db, opts.expiryIntervalMs);
  const stop = () => { stopExpiry(); io.close(); ioInstance = null; onlineUsers.clear(); };
  return { io, stop, notify };
}

module.exports = {
  mountRealtime, initSocket, getIo, emitToUser, onlineUsers,
  ensureRealtimeTables, startStoryExpiryJob, EXPIRY_JOB_INTERVAL_MS,
};
