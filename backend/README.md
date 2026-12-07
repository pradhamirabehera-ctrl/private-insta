# Private Insta — Backend

Instagram-clone backend: Express + JWT auth, posts with image upload, likes, comments.

## Run locally

```bash
cp .env.example .env   # optional; defaults work as-is
npm install
npm start              # http://localhost:3000
```

First run seeds demo users **demo / demo1234** and **alice / alice1234** plus 3 demo posts
(local placeholder images in `uploads/seed-*.jpg`). Seeding only happens when the users table is empty.

## Endpoints

| Method | Path | Auth | Description |
|---|---|---|---|
| GET | `/health` | — | `{ status, db, storage }` |
| POST | `/auth/register` | — | `{ username, email, password, bio?, is_private? }` → `{ user, token }` |
| POST | `/auth/login` | — | `{ username, password }` (username or email) → `{ user, token }` |
| POST | `/auth/logout` | Bearer | Revokes this JWT (in-memory blacklist; use Redis for multi-instance) |
| GET | `/posts` | optional | Feed, newest first; private accounts hidden from non-followers |
| GET | `/posts/:id` | optional | Single post with counts + `liked_by_me` (403 if author is private) |
| POST | `/posts` | Bearer | Multipart `image` + `caption` (max 2200 chars) |
| POST | `/posts/:id/like` | Bearer | Toggle like → `{ post_id, liked, like_count }` |
| DELETE | `/posts/:id/like` | Bearer | Unlike → `{ post_id, liked: false, like_count }` |
| POST | `/posts/:id/comments` | Bearer | `{ text }` (max 1000 chars) |
| GET | `/posts/:id/comments` | — | `{ comments }` (oldest first, with `username`) |
| GET | `/users/:id` | optional | Profile + `post_count`, `like_count`, `follower_count`, `following_count`, `is_following`, `follow_status` (`none`/`pending`/`accepted`), `is_private`, `bio` |
| GET | `/users/me` | Bearer | Current user profile (same payload as `/users/:id`) |
| PATCH | `/users/me` | Bearer | Update own `bio`, `is_private`, `avatar_url` |
| GET | `/users/:id/posts` | optional | That user's posts (403 `This account is private` if private and viewer is not the author or an accepted follower) |
| POST | `/users/:id/follow` | Bearer | Public → `accepted`; private → `pending` follow request |
| POST | `/users/:id/unfollow` | Bearer | Remove follow / pending request |
| GET | `/users/:id/followers` | optional | Accepted followers as `{ users: [...] }` (403 if account is private and viewer is not the owner/an accepted follower) |
| GET | `/users/:id/following` | optional | Accepted following as `{ users: [...] }` (same 403 rule) |
| GET | `/follow-requests` | Bearer | Pending follow requests sent to me (`{ requests: [{ id, requester_id, requester_username, requester_avatar_url }] }`) |
| POST | `/follow-requests/:id/accept` | Bearer | Accept a pending request (`:id` = follows row id) |
| POST | `/follow-requests/:id/reject` | Bearer | Reject a pending request (`:id` = follows row id) |

Auth: `Authorization: Bearer <JWT>` (7-day expiry). Uploaded images are served at `/uploads/<file>`.

Security: passwords are bcrypt-hashed (never plain text); usernames/emails/captions/comments are
validated (`src/validate.js`); rate limiting is in-memory (`src/rateLimit.js`, 300 req/15 min
global, 30 auth attempts/15 min — swap for Redis in multi-instance deploys). Follow requests
live in the `follows` table with `status = 'pending'`/`'accepted'`; the `follow_requests` VIEW
in `src/db.js` exposes pending requests with no second source of truth.

## Phase 3 — Stories, DM real-time chat & notifications

Mounted from `server.js` `main()` via `mountRealtime(app, httpServer)`
(`src/realtime.js`): creates the `stories`, `story_views`,
`conversations`, `messages`, `notifications` and `notification_settings`
tables, mounts the routers, attaches Socket.io to the same HTTP server,
and starts the hourly story-expiry job. Socket.io needs the raw HTTP
server, so the app listens with `http.createServer(app).listen(...)`.

| Method | Path | Auth | Description |
|---|---|---|---|
| POST | `/stories` | Bearer | Multipart `media` (image/video, ≤50 MB) + `caption`; expires in 24h |
| GET | `/stories/feed` | optional | Unexpired stories grouped by author (`{ groups, stories }`) |
| GET | `/stories/:userId` | optional | Unexpired stories for one user |
| POST | `/stories/:id/view` | Bearer | Mark viewed (drives the ring state) |
| GET | `/stories/:id/viewers` | Bearer (owner) | Who viewed |
| DELETE | `/stories/:id` | Bearer (owner) | Delete |
| POST | `/conversations` | Bearer | `{ recipient_id }` → find or create a 1-1 chat |
| GET | `/conversations` | Bearer | Chat list with `last_message` + `unread_count` |
| GET | `/conversations/:id/messages` | Bearer | Messages, oldest first (`?limit=100`) |
| POST | `/conversations/:id/messages` | Bearer | `{ text }` and/or multipart `media` |
| POST | `/conversations/:id/read` | Bearer | Mark the other user's messages read |
| GET | `/notifications` | Bearer | Newest first; `?unread_only=1`, `?limit=50` |
| GET | `/notifications/unread-count` | Bearer | `{ unread_count }` |
| POST | `/notifications/:id/read` | Bearer | Mark one read |
| POST | `/notifications/read-all` | Bearer | Mark all read |
| GET | `/notifications/settings` | Bearer | Per-type toggles (all on by default) |
| PUT / PATCH | `/notifications/settings` | Bearer | `{ likes, comments, follows, dm, mentions, push_enabled }` |

`/chats`, `/chats/:id/messages` and `/chats/:id/read` are aliases for the
`/conversations` routes. Notifications are created on like, comment,
follow / follow request, follow-request accept, story @mention and DM;
a type disabled in the recipient's settings is suppressed entirely.
Message status is `sent` → `delivered` (recipient online) → `read`.

**Socket.io events** — connect with JWT: `io(baseUrl, { auth: { token } })`.
Client → server: `join_chat`, `leave_chat`, `send_message`,
`message_read`, `typing`. Server → client: `message_received`,
`message_sent`, `message_delivered`, `message_read`, `typing`,
`new_notification`. Rooms: `user:<id>` and `chat:<conversationId>`.

**Story expiry:** `purgeExpiredStories()` deletes stories with
`expires_at <= now` plus their local files; it runs ~5s after startup
and hourly (`setInterval`, no node-cron). Verified on the live DB:
backdating a story's `expires_at` past 24h, then running the purge,
removed the row and its file.

**FCM is a stub, not a connection.** `sendPushNotification()`
(`src/notifications.js`) returns `{ sent: false, reason:
'fcm-not-configured' }` with no FCM env vars, and only logs the payload
when `FCM_SERVER_KEY`/`FIREBASE_PROJECT_ID` are set. `firebase-admin`
is not installed; Firebase is never contacted.

**MongoDB / Redis are not connected.** Messages/notifications live in
SQLite/Postgres; `useMongo()` in `src/messages.js` is the documented
swap point for `MONGO_URL`. Rate limiting and socket presence are
in-memory (`REDIS_URL` reserved for a future swap).

```bash
# Full Phase 3 suite (throwaway DB, port 3101 — 28 checks)
node scripts/test-realtime.js
```

## Phase 4 — Reels, image filters, Explore/Search

Mounted from `server.js` `main()` via `ensureReelsTable()` +
`createMediaRouter({ db, storage, requireAuth, optionalAuth, validateComment, isIntId })`
(`src/media.js`) and `createExploreRouter({ db })` (`src/explore.js`).
Creates the `reels`, `reel_likes` and `reel_comments` tables (idempotent,
SQLite or Postgres). **One statement per `db.run()` call**: SQLite's
`prepare().run()` executes only the first statement of a multi-statement
string — bundling DDL silently drops the rest (the original Agent 4
version never created the reels indexes for this reason).

| Method | Path | Auth | Description |
|---|---|---|---|
| POST | `/reels` | Bearer | Multipart `video` (≤100 MB) + `caption` (≤500), `music` (≤200), optional `duration_sec`, `trim_start`, `trim_end` |
| GET | `/reels` | optional | Newest first; `?limit=50` (max 100); `like_count`, `comment_count`, `liked_by_me` |
| GET | `/reels/:id` | optional | Single reel with counts |
| POST | `/reels/:id/like` | Bearer | Toggle like → `{ reel_id, liked, like_count }` |
| DELETE | `/reels/:id/like` | Bearer | Unlike |
| GET | `/reels/:id/comments` | — | Oldest first, with `username` |
| POST | `/reels/:id/comments` | Bearer | `{ text }` (max 1000 chars) |
| DELETE | `/reels/:id` | Bearer (owner) | Row + local video/thumbnail files (best-effort) |
| POST | `/media/process-image` | Bearer | Multipart `image` + `?width=&quality=&filter=&brightness=&contrast=&saturation=` → `{ image_url, engine, filter, filter_applied, original_bytes, processed_bytes }` |
| GET | `/explore?tab=for_you\|trending\|recent` | — | `{ tab, posts, reels }`; `?limit=50` (max 100) |
| GET | `/explore/trending` | — | Alias for `?tab=trending` |
| GET | `/explore/recent` | — | Alias for `?tab=recent` |
| GET | `/search?q=&type=users\|posts\|hashtags\|all` | — | Users by username, posts by caption, hashtags from captions; `q` required (≤100 chars) |

**60 s limit — enforced server-side with ffprobe.** Duration is probed
from the uploaded bytes (`ffprobe -show_entries
format=duration:stream=width,height`); the client's `duration_sec` is
only a fallback when ffprobe is unavailable. With `trim_start` /
`trim_end` the limit applies to the trimmed clip. Over 60 s → 400.
**9:16 is recommended, not enforced**: the response reports
`aspect_ratio` and `aspect_note`; landscape clips are accepted.

**FFmpeg — present in this environment (8.1.2).** `compressVideo()`
scales to ≤720 px H.264/AAC (`-crf 28`, `+faststart`, optional trim);
`makeThumbnail()` grabs a JPEG frame at ~1 s. Both run only when a
local `ffmpeg` binary is on PATH and `MEDIA_COMPRESS` is not `0`;
otherwise the original is stored with `compressed: false`. Nothing is
uploaded to a cloud transcoder.

**Image processing — Sharp is NOT installed here** (deliberately not a
dependency: native build must not break `npm install`). Active path is
FFmpeg (`eq=brightness:contrast:saturation` for the sliders); the named
preset (`grayscale|sepia|vintage`) is honoured server-side only with
Sharp, so `filter_applied` is `false` without it and the Flutter
`ColorFiltered` preview is the source of truth for the look. Install
with `npm install sharp` to enable named filters server-side.

**Explore ranking:** Recent = newest first; Trending = most-liked, then
most-commented, then newest; For You = `likes*2 + comments`, newest
first (not personalised yet). Search is case-insensitive
(`LOWER(...) LIKE`); hashtags are extracted from captions at search
time — no hashtag table yet.

```bash
# Phase 4 suite (15 checks against the live :3000 — reel upload incl.
# 61s rejection, trim, like/comment/delete, explore tabs + aliases,
# search, process-image via FFmpeg)
./scripts/test-media.sh
```

## Phase 5 — Live streaming & shopping

Mounted from `server.js` as `app.use(liveShopRouter)` (`src/live-shop.js`).
Creates the `live_streams`, `live_comments`, `live_viewers`, `products`
and `product_tags` tables (idempotent, SQLite or Postgres; one statement
per `db.run()` call, same rule as Phase 4).

| Method | Path | Auth | Description |
|---|---|---|---|
| POST | `/live/start` | Bearer | Start a stream `{title}`; one live stream per user (second → 409 with the existing stream). Returns `mode` (`local` / `agora`), an `agora` note, and — Agora mode only — a publisher RTC `token` (+ `token_expires_at`) |
| GET | `/live` | — | Currently live streams, newest first; `{ streams, mode }` |
| GET | `/live/:id` | — | Single stream (live or ended); unknown id → 404 |
| POST | `/live/:id/end` | Bearer (owner) | End a stream; non-owner → 403, already ended → 409; clears the viewer list |
| POST | `/live/:id/join` | Bearer | Register as a viewer (idempotent — joining twice stays at 1) |
| POST | `/live/:id/leave` | Bearer | Remove yourself from the viewer list |
| GET | `/live/:id/viewers` | — | `{ stream_id, viewer_count, viewers: [{user_id, username}] }` |
| GET | `/live/:id/comments` | — | Live comments, oldest first (poll this; max 200) |
| POST | `/live/:id/comments` | Bearer | `{ text }` (max 500 chars, empty → 400); response carries `socket_event: "live_comment"` for when Socket.io is wired up |
| GET | `/live/:id/token` | Bearer | Agora RTC token for the stream's channel. Broadcaster → publisher token, others → subscriber (uid = caller id, 1 h expiry). **503 in local-preview mode** (no Agora env vars); 404 unknown stream, 409 ended stream |
| POST | `/products` | Bearer | Create a product `{name, price, currency, link, image_url}`; missing name or negative price → 400 |
| GET | `/products` | — | List products; `?user_id=` filters by owner |
| GET | `/shop` | — | Global shopping feed: `{ products, tagged_posts }`; each tagged post embeds its `tags` (x/y + full product details) |
| POST | `/posts/:id/tags` | Bearer | Tag a product on a post `{product_id, x, y}` — x/y are normalised 0..1 from the top-left and are **clamped** into range, not rejected. Only the post owner or the product owner may tag (others → 403). Re-tagging the same product **moves** it (update, no duplicate row) |
| GET | `/posts/:id/tags` | — | Tags on a post, each with full product details |
| GET | `/users/:id/shop` | — | A user's shop: their products + their posts that have product tags; unknown user → 404 |

**Live is local-preview by default.** Viewer counts and comments are real
and stored in the database, but there is no video broadcast in that mode:
the Flutter live room shows a placeholder stage. **Agora mode activates
only when both `AGORA_APP_ID` and `AGORA_APP_CERTIFICATE` are set.**
Tokens are generated locally by `src/agora.js` — a pure-Node
implementation of the Agora RTC AccessToken ("006") algorithm (HMAC-SHA256
+ CRC32, no Agora SDK, no network call). The App Certificate never
leaves the server; the app only ever receives short-lived tokens.
**The token builder has NOT been validated against a live Agora account**
(no Agora credentials exist for this project): `node src/agora.js` runs
a self-test (prefix, base64 payload, HMAC recomputation, publisher vs
subscriber privileges), and the Phase 5 suite verifies the Agora-mode
branch with fake credentials on a throwaway server — but the first real
join must be tested after creating a free Agora account. Until then the
Flutter app has no Agora video SDK bundled; the live room shows a
"token issued" status note in Agora mode.

**Shopping has no checkout.** A product's `link` is an external URL: the
Flutter popup shows it as selectable text and offers "Open link", which
opens it in the device's external browser (`url_launcher`, http(s) only).
No payment flow exists; never treat `link` as a trusted checkout.

```bash
# Phase 5 suite (21 checks against the live :3000 in local-preview mode:
# start/list/join/viewers/comment/product/tag/shop-feed/end + unauth 401s
# and non-owner 403s; then an Agora-mode branch check on a temp server
# on port 3101 with fake AGORA_* credentials and a throwaway DB)
./scripts/test-live-shop.sh
```

## Switching to Postgres / R2 (config change only — no code changes)

The schema in `src/db.js` is identical for SQLite and Postgres (same table/column names;
`AUTOINCREMENT` ↔ `SERIAL`, `datetime('now')` ↔ `NOW()`). `src/db.js` picks Postgres
when `DATABASE_URL` is set (via `pg`), otherwise local SQLite (Node 24 built-in
`node:sqlite`, `backend/data/private-insta.db`). SQL uses `?` placeholders, translated to `$1…` for Postgres.

`src/storage.js` picks Cloudflare R2 when `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`,
`R2_SECRET_ACCESS_KEY` and `R2_BUCKET` are all set (S3-compatible client, endpoint
`https://<account>.r2.cloudflarestorage.com`); otherwise files go to `uploads/`.
Set `R2_PUBLIC_URL` to the bucket's public base URL.

```bash
# .env for production
DATABASE_URL=postgres://user:pass@host:5432/private_insta
R2_ACCOUNT_ID=...
R2_ACCESS_KEY_ID=...
R2_SECRET_ACCESS_KEY=...
R2_BUCKET=private-insta
R2_PUBLIC_URL=https://pub-....r2.dev
JWT_SECRET=<long random secret>
```

No external service is contacted unless those env vars are set. No real secrets are in this repo — see `.env.example`.
