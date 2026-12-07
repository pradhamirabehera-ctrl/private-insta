# Mounting Agent 3 (Realtime) — wiring note for Agent 2
#
# ✅ APPLIED 2026-12-07 (Phase 3): server.js main() now calls
# mountRealtime(app, httpServer) on an http.createServer(app) instance
# and stores the returned `notify` for like/comment/follow/
# follow-request notifications. Live server on :3000 serves /stories,
# /conversations (+ /chats alias), /notifications and Socket.io.
# The snippet below is kept as the record of what was done.

Agent 3 added these files and did **not** edit `server.js`, `src/auth.js`,
`src/db.js` or `src/storage.js`:

- `src/realtime.js` — Socket.io server + `mountRealtime(app, httpServer)`
- `src/stories.js` — stories REST router + 24h expiry purge
- `src/messages.js` — DM REST router + conversation/message helpers
- `src/notifications.js` — notifications REST router + notifier + FCM stub

## Mount (in `server.js` — Agent 2's file)

Socket.io needs the raw HTTP server, so `app.listen` must become
`http.createServer(app).listen`. Minimal diff in `server.js`:

```js
const http = require('http');
const { mountRealtime } = require('./src/realtime');
// ... existing requires ...

// in main(), after `await db.init();` (alongside ensureLiveShopTables()):
const server = http.createServer(app);
const { io, stop } = await mountRealtime(app, server);
server.listen(PORT, () => {
  console.log(`Private Insta backend listening on http://localhost:${PORT} ...`);
});
```

`mountRealtime` does the rest: creates the new tables, mounts
`/stories`, `/conversations`, `/notifications`, attaches Socket.io,
and starts the hourly story-expiry job. It returns `{ io, stop, notify }`.
Phase 3 also mounted `/chats` as an alias for `/conversations`, added
`PATCH /notifications/settings` as an alias for `PUT`, and wired
`notify` into `server.js` like/comment/follow/follow-request-accept
handlers (module-level `notifyFn`, set in `main()`).

To disable the expiry job (tests): `mountRealtime(app, server, { disableExpiryJob: true })`.

## New REST endpoints

| Method | Path | Auth | Description |
|---|---|---|---|
| POST | `/stories` | Bearer | Multipart `media` (image/video) + `caption`; expires in 24h |
| GET | `/stories/feed` | optional | Unexpired stories grouped by author |
| GET | `/stories/:userId` | optional | Unexpired stories for one user |
| POST | `/stories/:id/view` | Bearer | Mark viewed (drives the ring) |
| GET | `/stories/:id/viewers` | Bearer (owner) | Who viewed |
| DELETE | `/stories/:id` | Bearer (owner) | Delete |
| POST | `/conversations` | Bearer | `{ recipient_id }` → find or create 1-1 chat |
| GET | `/conversations` | Bearer | Chat list, last-message preview + `unread_count` |
| GET | `/conversations/:id/messages` | Bearer | Messages, oldest first |
| POST | `/conversations/:id/messages` | Bearer | `{ text }` and/or multipart `media` |
| POST | `/conversations/:id/read` | Bearer | Mark other's messages read |
| GET | `/notifications` | Bearer | Newest first; `?unread_only=1`, `?limit=50` |
| GET | `/notifications/unread-count` | Bearer | `{ unread_count }` |
| POST | `/notifications/:id/read` | Bearer | Mark one read |
| POST | `/notifications/read-all` | Bearer | Mark all read |
| GET | `/notifications/settings` | Bearer | Per-type toggles |
| PUT | `/notifications/settings` | Bearer | `{ likes, comments, follows, dm, mentions, push_enabled }` |

## Socket.io events

Client connects with JWT: `io(baseUrl, { auth: { token } })`.
Client → server: `join_chat`, `leave_chat`, `send_message`,
`message_read`, `typing`. Server → client: `message_received`,
`message_sent`, `message_delivered`, `message_read`, `typing`,
`new_notification`.

## Local fallbacks / what is NOT connected

- Messages/notifications/stories: SQLite locally, Postgres when
  `DATABASE_URL` is set (same `?` → `$n` translation as `src/db.js`).
  MongoDB is **not** connected — `src/messages.js` has `useMongo()`
  as the documented swap point for `MONGO_URL`.
- Push: `src/notifications.js` `sendPushNotification()` is a stub that
  only logs when FCM env vars are present. Firebase is **not**
  connected and `firebase-admin` is **not** installed.
- No Supabase / Redis / GitHub connections were made.
