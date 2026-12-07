// Test harness for Agent 3 realtime features (Stories / DM / Notifications).
// Run:  SQLITE_PATH=/tmp/private-insta-realtime-test.db PORT=3101 node scripts/test-realtime.js
// Uses a throwaway SQLite file — never touches backend/data/private-insta.db
// unless SQLITE_PATH is pointed at it. Exits 0 on success, 1 on failure.
// Requires: npm install (socket.io is a runtime dep, socket.io-client a devDep).
process.env.SQLITE_PATH = process.env.SQLITE_PATH || '/tmp/private-insta-realtime-test.db';
process.env.JWT_SECRET = process.env.JWT_SECRET || 'test-secret-realtime';
process.env.PORT = process.env.PORT || '3101';
const fs = require('fs');
try { fs.unlinkSync(process.env.SQLITE_PATH); } catch {}
try { fs.unlinkSync(`${process.env.SQLITE_PATH}-wal`); } catch {}
try { fs.unlinkSync(`${process.env.SQLITE_PATH}-shm`); } catch {}

const http = require('http');
const assert = require('node:assert/strict');

const db = require('../src/db');
const app = require('../server');
const { mountRealtime } = require('../src/realtime');
const { purgeExpiredStories } = require('../src/stories');
const { io: clientIo } = require('socket.io-client');

const PORT = Number(process.env.PORT);
const BASE = `http://127.0.0.1:${PORT}`;

let failures = 0;
function check(name, cond) {
  console.log(`${cond ? 'PASS' : 'FAIL'}  ${name}`);
  if (!cond) failures += 1;
}

async function req(path, { method = 'GET', token, body, form } = {}) {
  const headers = {};
  if (token) headers.Authorization = `Bearer ${token}`;
  let payload;
  if (form) { payload = form; } // undici FormData sets its own content-type
  else if (body !== undefined) { headers['Content-Type'] = 'application/json'; payload = JSON.stringify(body); }
  const res = await fetch(`${BASE}${path}`, { method, headers, body: payload });
  const text = await res.text();
  let json = null;
  try { json = JSON.parse(text); } catch {}
  return { status: res.status, json, text };
}

async function register(username) {
  const r = await req('/auth/register', { method: 'POST', body: { username, email: `${username}@example.com`, password: 'password123' } });
  assert.equal(r.status, 201, `register ${username}: ${r.text}`);
  return r.json;
}

async function main() {
  await db.init();
  const server = http.createServer(app);
  const { stop } = await mountRealtime(app, server);
  await new Promise((resolve) => server.listen(PORT, resolve));
  console.log(`test server on ${BASE} (db=${db.isPostgres ? 'postgres' : 'sqlite'})`);

  try {
    // --- Auth ---
    const alice = await register('alice_rt');
    const bob = await register('bob_rt');
    check('register returns token', Boolean(alice.token && bob.token));

    // --- Stories: create via multipart (seed image as the story media) ---
    const form = new FormData();
    form.append('media', new Blob([fs.readFileSync(`${__dirname}/../uploads/seed-1.jpg`)], { type: 'image/jpeg' }), 'story.jpg');
    form.append('caption', 'Hello @bob_rt');
    const storyRes = await req('/stories', { method: 'POST', token: alice.token, form });
    check('POST /stories 201', storyRes.status === 201);
    const story = storyRes.json || {};
    check('story expires ~24h ahead', Date.parse(story.expires_at) - Date.now() > 23 * 3600 * 1000);

    const feed = await req('/stories/feed', { token: bob.token });
    check('GET /stories/feed contains story', feed.status === 200 && (feed.json.stories || []).some((s) => s.id === story.id));
    // The @bob_rt mention is verified by the GET /notifications check below.

    const view = await req(`/stories/${story.id}/view`, { method: 'POST', token: bob.token });
    check('POST /stories/:id/view 200', view.status === 200 && view.json.viewed === true);
    const viewers = await req(`/stories/${story.id}/viewers`, { token: alice.token });
    check('GET /stories/:id/viewers lists bob', viewers.status === 200 && viewers.json.viewers.some((v) => v.username === 'bob_rt'));

    // --- Stories: expiry purge ---
    // Use a dedicated throwaway file (never a seed image — purge deletes
    // unreferenced local files, and seed images are shared with posts).
    const expiredFile = `${__dirname}/../uploads/test-expired-story.jpg`;
    fs.writeFileSync(expiredFile, fs.readFileSync(`${__dirname}/../uploads/seed-1.jpg`));
    await db.run(
      "INSERT INTO stories (user_id, media_url, media_type, caption, expires_at) VALUES (?, ?, 'image', 'old', ?)",
      [alice.user.id, '/uploads/test-expired-story.jpg', new Date(Date.now() - 1000).toISOString()],
    );
    const purged = await purgeExpiredStories(db, require('../src/storage').uploadsDir);
    check('purgeExpiredStories deletes 1 expired story', purged.deleted === 1);
    check('purge deletes the expired story file', !fs.existsSync(expiredFile));
    check('purge leaves seed images alone', fs.existsSync(`${__dirname}/../uploads/seed-2.jpg`));
    const feed2 = await req('/stories/feed', { token: bob.token });
    check('expired story gone from feed', !(feed2.json.stories || []).some((s) => s.caption === 'old'));

    // --- Notifications: mention + settings ---
    const notifs = await req('/notifications', { token: bob.token });
    check('GET /notifications has mention', notifs.status === 200 && notifs.json.notifications.some((n) => n.type === 'mention'));
    const unread = await req('/notifications/unread-count', { token: bob.token });
    check('unread-count >= 1', unread.json.unread_count >= 1);
    const settings = await req('/notifications/settings', { token: bob.token });
    check('GET /notifications/settings defaults all on', settings.json.settings.likes === true && settings.json.settings.dm === true);
    const n0 = notifs.json.notifications[0];
    const readOne = await req(`/notifications/${n0.id}/read`, { method: 'POST', token: bob.token });
    check('POST /notifications/:id/read 200', readOne.status === 200);

    // --- DM REST ---
    const convRes = await req('/conversations', { method: 'POST', token: alice.token, body: { recipient_id: bob.user.id } });
    check('POST /conversations 201', convRes.status === 201);
    const conv = convRes.json;
    const msgRes = await req(`/conversations/${conv.id}/messages`, { method: 'POST', token: alice.token, body: { text: 'hi bob (rest)' } });
    check('POST /conversations/:id/messages 201', msgRes.status === 201 && msgRes.json.status === 'sent');
    const list = await req('/conversations', { token: bob.token });
    check('chat list shows preview + unread=1', list.json.conversations.some((c) => c.id === conv.id && c.unread_count === 1 && c.last_message === 'hi bob (rest)'));
    const dmNotif = await req('/notifications', { token: bob.token });
    check('DM created a dm notification', dmNotif.json.notifications.some((n) => n.type === 'dm'));

    // Disable dm notifications, then send again — no new dm notification should appear.
    await req('/notifications/settings', { method: 'PUT', token: bob.token, body: { dm: false } });
    await req(`/conversations/${conv.id}/messages`, { method: 'POST', token: alice.token, body: { text: 'second (dm off)' } });
    const allNotif = await req('/notifications?limit=100', { token: bob.token });
    check('exactly 1 dm notification total after suppression', allNotif.json.notifications.filter((n) => n.type === 'dm').length === 1);
    await req('/notifications/settings', { method: 'PUT', token: bob.token, body: { dm: true } });

    // --- Socket.io: connect, join, send, delivered, read, typing ---
    const socketFor = (token) => clientIo(BASE, { auth: { token }, reconnection: false, transports: ['websocket'] });
    const aliceSock = socketFor(alice.token);
    const bobSock = socketFor(bob.token);
    await Promise.all([
      new Promise((res, rej) => { aliceSock.on('connect', res); aliceSock.on('connect_error', rej); }),
      new Promise((res, rej) => { bobSock.on('connect', res); bobSock.on('connect_error', rej); }),
    ]);
    check('both sockets connect with JWT', aliceSock.connected && bobSock.connected);

    const bobReceived = new Promise((res) => bobSock.once('message_received', res));
    const aliceSent = new Promise((res) => aliceSock.once('message_sent', res));
    aliceSock.emit('join_chat', { conversation_id: conv.id });
    bobSock.emit('join_chat', { conversation_id: conv.id });
    await new Promise((r) => setTimeout(r, 200));
    aliceSock.emit('send_message', { conversation_id: conv.id, text: 'hi bob (socket)' });
    const [received, sent] = await Promise.all([bobReceived, aliceSent]);
    check('socket message_received reaches bob', received.message.text === 'hi bob (socket)');
    check('socket message_sent ack to alice', sent.message.text === 'hi bob (socket)');
    // Recipient was online in the chat, so it should be delivered immediately.
    const stored = await db.get('SELECT status FROM messages WHERE text = ?', ['hi bob (socket)']);
    check("socket message status is 'delivered' when recipient online", stored.status === 'delivered');

    const readEvt = new Promise((res) => aliceSock.once('message_read', res));
    bobSock.emit('message_read', { conversation_id: conv.id });
    const readPayload = await readEvt;
    check('message_read event reaches sender', readPayload.reader_id === bob.user.id && readPayload.message_ids.length >= 1);
    const stored2 = await db.get('SELECT status FROM messages WHERE text = ?', ['hi bob (socket)']);
    check("message status is 'read' after message_read", stored2.status === 'read');

    const typingEvt = new Promise((res) => bobSock.once('typing', res));
    aliceSock.emit('typing', { conversation_id: conv.id, is_typing: true });
    const typingPayload = await typingEvt;
    check('typing event reaches other participant', typingPayload.is_typing === true && typingPayload.user_id === alice.user.id);

    const notifEvt = new Promise((res) => bobSock.once('new_notification', res));
    // Trigger a notification via a like is Agent 2's code path; use a DM from a fresh socket instead:
    // (dm notifications are emitted on socket send_message — bob already read, so send another)
    aliceSock.emit('send_message', { conversation_id: conv.id, text: 'ping for notif' });
    const notifPayload = await Promise.race([
      notifEvt,
      new Promise((res) => setTimeout(() => res(null), 3000)),
    ]);
    check('new_notification pushed over socket on DM', Boolean(notifPayload && notifPayload.type === 'dm'));

    aliceSock.disconnect();
    bobSock.disconnect();

    // --- Socket auth failure ---
    const badSock = clientIo(BASE, { auth: { token: 'bad' }, reconnection: false, transports: ['websocket'] });
    const badErr = await new Promise((res) => { badSock.on('connect_error', (e) => res(e.message)); badSock.on('connect', () => res(null)); });
    check('socket rejects bad JWT', typeof badErr === 'string' && badErr.length > 0);
    badSock.disconnect();
  } finally {
    stop();
    await new Promise((resolve) => server.close(resolve));
  }

  console.log(failures === 0 ? 'ALL REALTIME TESTS PASSED' : `${failures} TEST(S) FAILED`);
  process.exit(failures === 0 ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
