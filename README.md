# Private Insta

A private Instagram clone: a Flutter app (Android APK) + a Node.js/Express API.
Post photos with captions, like and comment, browse a feed, and view profiles.
Built with free tiers only — no paid services, no external accounts required to
run it locally.

## Features

- **Auth** — register / log in with username + password; JWT (7-day expiry),
  token stored on-device and sent as `Authorization: Bearer <token>`.
- **Feed** — posts newest first, with author, like count, comment count, and
  whether you liked each post.
- **Create post** — pick an image from the gallery/camera, add a caption,
  multipart upload.
- **Likes & comments** — toggle likes; comment threads on each post.
- **Profiles** — avatar, post/follower/following counts, 3-column post grid.
- **Follow & private accounts (Phase 2)** — follow/unfollow, follow
  requests for private accounts (accept/reject), follower/following
  lists, bio + private-account toggle in Edit Profile. A private
  account's posts are visible only to the author and accepted followers;
  everyone else sees "This account is private" in the feed and on the
  profile.
- **Stories (Phase 3)** — 24-hour photo/video stories, story rings
  grouped by author on top of the feed, full-screen viewer with progress
  bars and tap-to-advance, viewed state. Expired stories are deleted
  (row + file) by an hourly in-process job — no external scheduler.
- **DM real-time chat (Phase 3)** — one-to-one chat over Socket.io
  (JWT on the handshake, per-conversation rooms) with sent / delivered /
  read ticks and typing indicators; text + image/video messages, with a
  REST fallback (`/conversations`, aliased as `/chats`).
- **Notifications (Phase 3)** — in-app notification centre with unread
  badge in the Feed AppBar and per-type settings toggles (likes,
  comments, follows, DM, mentions, push) persisted server-side.
  Notifications are created on like, comment, follow, follow-request
  accept, story @mention and DM. Push is a server-side stub only —
  FCM is **not** connected.
- **Reels (Phase 4)** — short vertical videos (≤60 s, 9:16 recommended),
  vertical-swipe viewer with auto-play/loop, upload with trim sliders
  and a music picker (placeholder track names only — no licensed audio),
  likes and comments on reels, delete your own reel. Server-side FFmpeg
  compression + thumbnails when ffmpeg is present, original stored
  otherwise.
- **Image filters (Phase 4)** — Original, Grayscale, Sepia, Vintage,
  Noir, Warm, Cool presets + brightness/contrast/saturation sliders,
  live preview in-app and in the Create Post flow. Server-side processing
  via Sharp (if installed) or FFmpeg; Sharp is not installed locally.
- **Explore / Search (Phase 4)** — For You / Trending / Recent tabs,
  search users, posts and hashtags, newest-reels strip, grid that opens
  post detail and profiles.
- **Live (Phase 5)** — Go Live, live list, viewer count, live comments
  (polled; Socket.io `live_comment` event name is reserved for when
  Socket.io is added). **Local preview only**: real video broadcast needs
  Agora credentials — see [Live streaming & shopping](#live-streaming--shopping-phase-5).
- **Shopping (Phase 5)** — create products (name, price, link), tag them
  on posts at (x, y), tap a tag dot to open the product popup, and a
  Shopping tab on the profile navigation. No checkout is implemented.
- **Instagram integration (official Meta API, add-on)** — connect your
  own Instagram account with official OAuth (Instagram API with
  Instagram Login), import your own media, embed public posts, open
  profiles, share via the native share sheet. See
  [Instagram integration](#instagram-integration-official-meta-api).
- **Gmail OTP + Google Sign-In (add-on)** — log in with a 6-digit OTP
  emailed to your Gmail address (no password), or one-tap "Continue
  with Google". Username + password login still works unchanged. See
  [Gmail OTP + Google Sign-In](#gmail-otp--google-sign-in).
- **Phase 6 — Polish & deploy (final)** — Material 3 light/dark verified
  (System default + Profile toggle, persisted); feed shows a
  plain-language offline error state ("You appear to be offline…") with
  Retry when the backend is unreachable; all list endpoints are
  `LIMIT`-capped server-side and images load with placeholders/error
  states. Full regression re-run 2026-12-07: backend suites 17 + 28 +
  15 + 20 checks all passing, `flutter analyze` 0 errors / 0 warnings,
  `flutter test` 11/11. See [Phase 6](#phase-6--polish--deploy-final).
- **Material Design 3, Light + Dark** — seeded `ColorScheme` in both themes,
  `useMaterial3: true`, and a **Light / Dark / System** toggle in
  Profile → Appearance, persisted on-device with SharedPreferences
  (defaults to System).
- **Offline-friendly local dev** — SQLite + local file uploads out of the box;
  swap to Postgres + Cloudflare R2 later with env vars only (no code change).

## Instagram integration (official Meta API)

Connect your own Instagram account to Private Insta using **only
Meta's official APIs** — Instagram API with Instagram Login (OAuth)
and the Instagram oEmbed API. Full step-by-step setup guide:
**[`docs/instagram-setup.md`](docs/instagram-setup.md)**.

**Features:**
- **Connect Instagram** — official OAuth in the system browser (never
  a WebView, never a password inside Private Insta), with Disconnect
  that revokes and deletes the stored token.
- **Import own media** — your own Instagram photos/videos in a
  separate "Instagram" tab; pick one and create a Private Insta post.
- **Public post embed** — paste a public Instagram post URL, see the
  official oEmbed preview.
- **Open Instagram profile** — deep link / external browser.
- **Share to Instagram** — Android native share sheet (direct
  publishing is a later phase needing App Review).
- **Sync status** — connected username, connection status, last sync
  time, graceful handling of expired tokens.

**Honest limitation (Meta's rule, not ours): only Business or Creator
(professional) Instagram accounts can connect.** Personal accounts
cannot use the official API at all — the old Instagram Basic Display
API was switched off on 4 December 2024. A personal account can switch
to Creator for free in Instagram settings (Settings → Account type and
tools → Switch to professional account → Creator). Until the Meta app
passes App Review and goes Live, only tester accounts added in the
Meta dashboard can connect (Development mode).

**Status:** the backend OAuth endpoints and Flutter screens are in
this repo, but **no Meta account has been created and no credentials
exist yet** — the app shows "Instagram is not configured" until you
follow `docs/instagram-setup.md` and set the `META_*` /
`INSTAGRAM_*` variables. No scraping, no unofficial APIs, no password
collection, ever.

## Gmail OTP + Google Sign-In

Log in without a password, two ways — the username + password login
still works exactly as before. Full step-by-step setup guide:
**[`docs/otp-google-login-setup.md`](docs/otp-google-login-setup.md)**.

**Features:**
- **Gmail OTP login** — type your Gmail address, get a 6-digit code
  by email, type the code, you're in. The OTP is hashed, single-use,
  and expires after 10 minutes (1 OTP per minute per email, 5 wrong
  attempts lock the email for a while).
- **Google Sign-In** — "Continue with Google", pick your Google
  account, one-tap login. The app only receives a signed ID token
  from Google; the backend verifies it server-side before trusting
  it.
- **Auto account creation** — if the email is new, a Private Insta
  account is created for it automatically (username derived from the
  email, changeable in Edit Profile). If the email already belongs to
  an account, you log into that account.

**Setup requirements (honest — these need your own Google account):**
- **OTP:** a Gmail **App Password** (16 digits) from your own Google
  account — Google only gives it to you after 2-Step Verification is
  turned on. Set as `GMAIL_USER` + `GMAIL_APP_PASSWORD` on Railway
  (or in `backend/.env` locally). Without them the app shows "OTP
  login is not set up yet" and `POST /auth/otp/request` returns 503.
- **Google Sign-In:** a **Google Cloud project + Android OAuth
  client** (package `com.privateinsta.app` + SHA-1 fingerprint),
  `google-services.json` placed at
  `app/android/app/google-services.json` (**never committed — add it
  to `.gitignore`**), and the OAuth Client ID set as
  `GOOGLE_CLIENT_ID` on Railway. Without them the Google button shows
  a clear "not set up" message instead of crashing.

**Status:** the backend endpoints (`POST /auth/otp/request`,
`POST /auth/otp/verify`, `POST /auth/google`) and the Flutter login
screens are in this repo, but **no Gmail App Password and no Google
OAuth client exist yet** — nothing is connected until you follow
`docs/otp-google-login-setup.md`. No Google password is ever seen or
stored by Private Insta.

## Architecture

```
┌──────────────────────┐   HTTPS/HTTP JSON    ┌───────────────────────┐
│  Flutter app (app/)  │ ───────────────────► │  Express API          │
│  Android / iOS / web │   Bearer JWT auth    │  (backend/)           │
│  Material 3, M3      │   Multipart uploads  │  Node.js, no build    │
│  Light + Dark themes │ ◄─────────────────── │  step                 │
└──────────────────────┘   posts, likes,      └──────┬────────────────┘
    --dart-define                   comments              │
    API_URL=<base>                        ┌───────────────┴───────────────┐
                                          │                               │
                                   Local (default)              Production (env)
                                   ──────────────               ───────────────
                                   SQLite                       Postgres via
                                   backend/data/                Supabase
                                   private-insta.db             (DATABASE_URL)
                                          │                               │
                                   Local uploads/               Cloudflare R2
                                   uploads/                     (R2_* vars,
                                                                S3-compatible)
```

- **Same schema, two databases.** `backend/src/db.js` picks Postgres (via
  `pg`) when `DATABASE_URL` is set, otherwise the Node 24 built-in
  `node:sqlite` database. Same tables/columns; `?` placeholders are
  translated to `$1…` for Postgres.
- **Same storage interface, two backends.** `backend/src/storage.js` picks
  Cloudflare R2 (S3-compatible client) when `R2_ACCOUNT_ID`,
  `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY` and `R2_BUCKET` are all set;
  otherwise files go to `backend/uploads/` and are served at `/uploads/<file>`.
- **No external service is contacted unless those env vars are set.**

## Project structure

```
private-insta/
├── README.md                      ← this file
├── docs/deploy.md                 ← backend deploy guide (Render/Railway/Fly.io)
├── docs/instagram-setup.md        ← official Instagram API setup guide (Meta app, OAuth, scopes, App Review)
├── docs/otp-google-login-setup.md ← Gmail OTP + Google Sign-In setup guide (App Password, OAuth client, SHA-1, google-services.json)
├── .gitignore                     ← .env, node_modules, data, build outputs, tools/
├── .github/workflows/build-apk.yml← CI: debug APK on push/PR/manual run
├── app/                           ← Flutter app (Android APK)
│   ├── lib/
│   │   ├── main.dart              ← MaterialApp, themes, themeMode, auth gate
│   │   ├── api.dart               ← ApiClient (auth, feed, posts, likes, ...,
│   │   │                            + Phase 3 stories/DM/notifications methods)
│   │   ├── models.dart            ← User, Post, Comment
│   │   ├── screens/               ← login, home, feed, create, detail, profile,
│   │   │                            follow list, follow requests
│   │   ├── features/chat/         ← Phase 3: chat list + chat screen,
│   │   │                            RealtimeApi, SocketService
│   │   ├── features/stories/      ← Phase 3: stories bar, ring, viewer
│   │   ├── features/notifications/← Phase 3: notification centre + settings
│   │   ├── features/reels/        ← Phase 4: reels viewer, upload, API client
│   │   ├── features/explore/      ← Phase 4: explore tabs + search
│   │   ├── features/filters/      ← Phase 4: filter math + preview screen
│   │   ├── features/live/         ← Phase 5: live list + live room (viewer count, comments)
│   │   ├── features/shop/         ← Phase 5: shop tab, product popup, tagged-post image
│   │   ├── features/README.md     ← wiring notes for the feature routers/screens
│   │   └── widgets/               ← post_card
│   ├── test/filter_math_test.dart ← 11 unit tests (filter matrices)
│   ├── analysis_options.yaml
│   ├── android/                   ← applicationId com.privateinsta.app
│   ├── pubspec.yaml               ← http, image_picker, shared_preferences,
│   │                                socket_io_client, video_player
│   └── README.md                  ← app-only setup/run notes
├── backend/                       ← Express API
│   ├── server.js                  ← routes, auth, uploads; mounts Phase 3
│   │                                realtime + Phase 5 live-shop in main()
│   ├── src/
│   │   ├── db.js                  ← SQLite ↔ Postgres switch
│   │   ├── realtime.js            ← Phase 3: Socket.io server, mountRealtime(),
│   │   │                            hourly story-expiry job
│   │   ├── stories.js             ← Phase 3: /stories router + purgeExpiredStories()
│   │   ├── messages.js            ← Phase 3: /conversations (+ /chats alias) router
│   │   ├── notifications.js       ← Phase 3: /notifications router, notifier, FCM stub
│   │   ├── media.js               ← Phase 4: /reels, /media/process-image (FFmpeg)
│   │   ├── explore.js             ← Phase 4: /explore, /search routers
│   │   ├── live-shop.js           ← Phase 5: /live/* (+ /live/:id/token), /shop, /products, /posts/:id/tags, /users/:id/shop
│   │   ├── agora.js               ← Phase 5: pure-Node Agora RTC token builder (AccessToken "006")
│   │   ├── storage.js             ← local uploads ↔ R2 switch
│   │   ├── auth.js                ← JWT sign/verify
│   │   ├── rateLimit.js           ← in-memory sliding-window rate limiter
│   │   ├── validate.js            ← request validation helpers
│   │   └── seed.js                ← demo users + posts
│   ├── scripts/                   ← test-api.sh, test-realtime.js, test-media.sh,
│   │                                test-live-shop.sh, make-seed-images.py
│   ├── MOUNTING-realtime.md       ← Phase 3 mounting notes
│   ├── .env.example               ← placeholder env vars (commit this)
│   ├── .gitignore                 ← node_modules, data, .env, uploads
│   ├── package.json               ← express, bcryptjs, jsonwebtoken, pg, ...
│   └── README.md                  ← API reference + Postgres/R2 switch guide
└── tools/                         ← local Flutter SDK / JDK installs (git-ignored)
```

## Prerequisites

| Piece | Version | Notes |
|---|---|---|
| Node.js | 20+ (24 recommended) | Backend uses Node 24's built-in `node:sqlite`; no native build tools needed |
| npm | ships with Node | `npm install` in `backend/` |
| Flutter SDK | 3.50.2 verified locally (Dart 3.14.2) | See `app/README.md`; install per <https://docs.flutter.dev/get-started/install> |
| JDK | 17 | Required by the Android Gradle build (CI installs Temurin 17) |
| Android SDK | via Android Studio / `cmdline-tools` | Needed for `flutter build apk` and emulators |

## Environment variables

All variables live in `backend/.env` (copied from `backend/.env.example`).
**Every value in `.env.example` is a placeholder — no real secrets are in
this repo.** See [Security](#security).

| Variable | Required | Default / example | Purpose |
|---|---|---|---|
| `PORT` | No | `3000` | Port the API listens on |
| `JWT_SECRET` | Yes in production | `<redacted>` | Secret used to sign JWTs. Set a long random value on any deployed server |
| `DATABASE_URL` | No | *(empty)* | Empty = local SQLite (`backend/data/private-insta.db`). Set to a Postgres URL (e.g. `postgres://user:pass@host:5432/private_insta`) to use Postgres instead |
| `R2_ACCOUNT_ID` | No | *(empty)* | Cloudflare R2 account ID |
| `R2_ACCESS_KEY_ID` | No | *(empty)* | R2 API token access key |
| `R2_SECRET_ACCESS_KEY` | No | *(empty)* | R2 API token secret key |
| `R2_BUCKET` | No | *(empty)* | R2 bucket name (e.g. `private-insta`) |
| `R2_PUBLIC_URL` | No | *(empty)* | Public base URL for the bucket (e.g. `https://pub-<id>.r2.dev` or your custom domain) |
| `AGORA_APP_ID` | No | *(empty)* | Agora App ID — live streaming only. Empty = local-preview live mode |
| `AGORA_APP_CERTIFICATE` | No | *(empty)* | Agora App Certificate — server-side only, never put it in the app. Empty = local-preview live mode |
| `MONGO_URL` | No | *(empty)* | Optional future message/notification store. Empty = SQLite (local) — MongoDB is **not** connected |
| `REDIS_URL` | No | *(empty)* | Optional future rate-limit / presence store. Empty = in-memory fallback — Redis is **not** connected |
| `FCM_SERVER_KEY` / `FIREBASE_PROJECT_ID` | No | *(empty)* | Push notifications. Empty = no push attempted; even when set, the server only **logs** the payload (stub in `src/notifications.js`) — Firebase is **not** connected |
| `META_APP_ID` | No | *(empty)* | Instagram App ID from Meta dashboard (Instagram → API setup with Instagram Login — **not** the Meta App ID). Empty = Instagram shows "not configured" |
| `META_APP_SECRET` | No | *(empty)* | Instagram App Secret. Server-side only, never in the app or git |
| `INSTAGRAM_REDIRECT_URI` | No | `https://private-insta-production.up.railway.app/auth/instagram/callback` | OAuth redirect URI — must match the one registered in the Meta dashboard exactly |
| `INSTAGRAM_API_VERSION` | No | `v27.0` | Pinned Instagram/Graph API version |
| `BACKEND_URL` | No | `https://private-insta-production.up.railway.app` | Public URL of the deployed backend (used in the OAuth flow) |
| `FRONTEND_DEEP_LINK` | No | `privateinsta://instagram-connected` | Deep link that re-opens the app after Instagram login |
| `GMAIL_USER` | No | *(empty)* | Gmail address that **sends** OTP emails (via Gmail SMTP). Empty = OTP login shows "not set up yet" (`503 otp_not_configured`) |
| `GMAIL_APP_PASSWORD` | No | *(empty)* | 16-digit Gmail App Password (2-Step Verification required to create one), **spaces removed**. Secret — server-side only, never in git/chat |
| `GOOGLE_CLIENT_ID` | No | *(empty)* | Google OAuth Client ID (`....apps.googleusercontent.com`) from Google Cloud Console. Empty = Google Sign-In shows "not set up yet". The backend rejects Google ID tokens whose audience doesn't match this |

See [`docs/otp-google-login-setup.md`](docs/otp-google-login-setup.md) for the full
Gmail OTP + Google Sign-In setup guide.

See [`docs/instagram-setup.md`](docs/instagram-setup.md) for the full
Instagram setup guide.

R2 is used only when **all four** of `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`,
`R2_SECRET_ACCESS_KEY` and `R2_BUCKET` are set; otherwise uploads stay local.

## Run locally

### 1. Backend

```bash
cd backend
cp .env.example .env   # optional; defaults work as-is for local dev
npm install
npm start              # http://localhost:3000
```

First run seeds demo users **demo / demo1234** and **alice / alice1234** plus
3 demo posts (local placeholder images in `uploads/seed-*.jpg`). Seeding only
happens when the users table is empty. Check it works:

```bash
curl http://localhost:3000/health
# {"status":"ok","db":"sqlite","storage":"local"}
```

Full endpoint list: see [`backend/README.md`](backend/README.md).

### 2. Flutter app

```bash
cd app
flutter pub get
flutter run                                   # Android emulator
```

The API base URL is a compile-time define, default `http://10.0.2.2:3000`
(the emulator's alias for the host machine's localhost):

```bash
# Explicit API URL (emulator)
flutter run --dart-define API_URL=http://10.0.2.2:3000

# Physical Android device: use your machine's LAN IP, NOT 10.0.2.2
flutter run --dart-define API_URL=http://192.168.1.10:3000

# Web / desktop testing
flutter run -d chrome --dart-define API_URL=http://localhost:3000
```

Log in with **demo / demo1234** (or **alice / alice1234**). The JWT is stored
locally with SharedPreferences after login and cleared on logout / 401.
Switch Light / Dark / System in **Profile → Appearance**; the choice is
remembered across restarts.

## Phase 2 — Follow system & private accounts

Backend (`backend/src/db.js`): `users` has `bio` and `is_private`
(0/1, default 0); a `follows` table holds `follower_id`, `following_id`,
`status` (`pending` | `accepted`) with `UNIQUE (follower_id, following_id)`.
A migration in `src/db.js` adds the columns to databases created before
Phase 2; pending requests are also exposed as a `follow_requests` view
(no second source of truth). No new env vars, no credentials needed —
everything runs on the local SQLite / local-upload fallback.

New endpoints (full table: [`backend/README.md`](backend/README.md)):

| Method | Path | Notes |
|---|---|---|
| GET | `/users/me` | Current user profile (same payload as `/users/:id`) |
| PATCH | `/users/me` | Update own `bio` (≤150 chars), `is_private`, `avatar_url` |
| POST | `/users/:id/follow` | Public → `accepted` at once; private → `pending` request. Idempotent; self-follow → 400 |
| POST | `/users/:id/unfollow` | Unfollow / cancel a pending request. Idempotent |
| GET | `/users/:id/followers` | Accepted followers as `{ users: [...] }` |
| GET | `/users/:id/following` | Users this user follows as `{ users: [...] }` |
| GET | `/follow-requests` | Incoming pending requests for the signed-in user |
| POST | `/follow-requests/:id/accept` | Accept a request (`:id` = follows row id) |
| POST | `/follow-requests/:id/reject` | Reject (delete) a request |

`GET /users/:id` now also returns `follower_count`, `following_count`,
`is_following`, `follow_status` (`none`/`pending`/`accepted`), and
`is_private`.

**Privacy rules:**
- A private account's posts are hidden from the feed (`GET /posts`) and
  from `GET /users/:id/posts` for everyone except the author and accepted
  followers. `GET /users/:id/posts` and `GET /posts/:id` answer
  `403 {"error":"This account is private"}` for other viewers.
- Follower/following lists of a private account return 403 for anyone
  except the owner and accepted followers.
- Accepting/rejecting a request is restricted to the account owner
  (403 otherwise); accepting an already-decided request returns 409.

Flutter (`app/`): the Profile screen now opens any user (tap an author's
name/avatar in the feed or post detail) with a Follow / Following /
Requested button (confirm dialog for unfollow / cancel-request), tappable
follower/following counts opening list screens, a private-account lock
badge, and Edit Profile (bio + private toggle) on your own profile.
Profile → **Follow requests** shows a badge count and the accept/reject
screen. `ApiClient` has `followUser`, `unfollowUser`, `getFollowers`,
`getFollowing`, `getFollowRequests`, `acceptFollowRequest`,
`rejectFollowRequest`, and `updateMe`.

**How to test** (backend running on `http://localhost:3000`):

```bash
# Log in as demo and alice, keep the tokens
DTOKEN=$(curl -s -X POST localhost:3000/auth/login -H 'Content-Type: application/json' \
  -d '{"username":"demo","password":"demo1234"}' | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')
ATOKEN=$(curl -s -X POST localhost:3000/auth/login -H 'Content-Type: application/json' \
  -d '{"username":"alice","password":"alice1234"}' | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')

# Make alice private, then her posts are hidden from demo (403) and from the feed
curl -s -X PATCH localhost:3000/users/me -H "Authorization: Bearer $ATOKEN" \
  -H 'Content-Type: application/json' -d '{"is_private":true}'
curl -s -w ' [%{http_code}]\n' localhost:3000/users/2/posts -H "Authorization: Bearer $DTOKEN"
# -> {"error":"This account is private"} [403]

# Demo follows alice -> pending; alice accepts -> posts visible
curl -s -X POST localhost:3000/users/2/follow -H "Authorization: Bearer $DTOKEN"
curl -s localhost:3000/follow-requests -H "Authorization: Bearer $ATOKEN"
# -> {"requests":[{"id":<n>,"requester_id":1,...}]}
curl -s -X POST localhost:3000/follow-requests/<n>/accept -H "Authorization: Bearer $ATOKEN"
curl -s localhost:3000/users/2/posts -H "Authorization: Bearer $DTOKEN"  # 2 posts now

# Edge cases: follow self -> 400; duplicate follow -> 200, same status;
# unfollow -> posts hidden again; accept a foreign request -> 403.
```

## Phase 3 — Stories, DM real-time chat & notifications

Backend (`backend/src/stories.js`, `messages.js`, `notifications.js`,
`realtime.js`), mounted from `server.js` `main()` via
`mountRealtime(app, httpServer)` — Socket.io needs the raw HTTP server,
so the app listens with `http.createServer(app).listen(...)`, not
`app.listen(...)`. The mount creates the `stories`, `story_views`,
`conversations`, `messages`, `notifications` and
`notification_settings` tables (idempotent, SQLite or Postgres), mounts
the routers, attaches Socket.io, and starts the story-expiry job.

| Method | Path | Auth | Notes |
|---|---|---|---|
| POST | `/stories` | Bearer | Multipart `media` (image/video, ≤50 MB) + `caption`; `expires_at` = now + 24h. @mentions in the caption notify the mentioned users |
| GET | `/stories/feed` | optional | Unexpired stories grouped by author (`{ groups, stories }`); private accounts visible only to author + accepted followers |
| GET | `/stories/:userId` | optional | Unexpired stories for one user |
| POST | `/stories/:id/view` | Bearer | Mark viewed (drives the ring state) |
| GET | `/stories/:id/viewers` | Bearer (owner) | Who viewed |
| DELETE | `/stories/:id` | Bearer (owner) | Delete |
| POST | `/conversations` | Bearer | `{ recipient_id }` → find or create a 1-1 chat |
| GET | `/conversations` | Bearer | Chat list: other user, `last_message`, `unread_count` |
| GET | `/conversations/:id/messages` | Bearer | Messages, oldest first (`?limit=100`) |
| POST | `/conversations/:id/messages` | Bearer | `{ text }` and/or multipart `media` |
| POST | `/conversations/:id/read` | Bearer | Mark the other user's messages read |
| GET | `/notifications` | Bearer | Newest first; `?unread_only=1`, `?limit=50` |
| GET | `/notifications/unread-count` | Bearer | `{ unread_count }` (Feed AppBar badge) |
| POST | `/notifications/:id/read` | Bearer | Mark one read |
| POST | `/notifications/read-all` | Bearer | Mark all read |
| GET | `/notifications/settings` | Bearer | Per-type toggles (all on by default) |
| PUT / PATCH | `/notifications/settings` | Bearer | `{ likes, comments, follows, dm, mentions, push_enabled }` (partial) |

`/chats`, `/chats/:id/messages`, `/chats/:id/read` are aliases for the
`/conversations` routes (same handlers).

**Notifications are created on:** like, comment, follow (public) /
follow request (private), follow-request accept, story @mention, and DM.
A disabled type in the recipient's settings suppresses the notification
entirely (no row, no socket emit, no push attempt). Self-actions never
notify.

**Socket.io events** — client connects with `io(baseUrl, { auth: { token } })`
(JWT verified with the same `JWT_SECRET`; missing/bad token → connect
error). Client → server: `join_chat`, `leave_chat`, `send_message`
(`conversation_id` or `recipient_id` + `text`/`media_url`), `message_read`,
`typing`. Server → client: `message_received`, `message_sent` (ack),
`message_delivered`, `message_read`, `typing`, `new_notification`.
Each socket joins room `user:<id>` (push target) and `chat:<conversationId>`
while in a chat. A message is marked `delivered` when the recipient is
online, `read` on `message_read` / REST read.

**Story expiry:** `expires_at = created_at + 24h`.
`purgeExpiredStories()` (in `src/stories.js`) deletes expired rows **and
their local files** (R2 URLs are left alone — a production R2 lifecycle
rule should clean those). It runs once ~5s after startup and then hourly
via `setInterval` in `src/realtime.js` — no extra service, no node-cron
dependency. Verified 2026-12-07 on the live DB: a story backdated past
expiry was purged (row + file gone, feed empty).

**FCM push is a stub, not a connection.** `sendPushNotification()` in
`src/notifications.js` returns `{ sent: false, reason: 'fcm-not-configured' }`
when no FCM env vars are set, and only logs the payload that *would* be
sent when they are set. `firebase-admin` is not installed and Firebase
is not contacted. The in-app toggles (including `push_enabled`) control
in-app creation/delivery today.

**MongoDB / Redis are not connected.** Messages and notifications live in
SQLite (or Postgres via `DATABASE_URL`); `useMongo()` in `src/messages.js`
is the documented swap point for `MONGO_URL`. Rate limiting and socket
presence are in-memory; `REDIS_URL` is reserved for a future swap.

Flutter (`app/`): `features/stories/` (StoriesBar on top of the Feed,
StoryRing gradient for unviewed, StoryViewer with 5s progress segments
and tap left/right to move), `features/chat/` (ChatListScreen with unread
badges, ChatScreen with bubbles + ✓/✓✓/✓✓-blue ticks + typing indicator,
image/video send via `image_picker`, `RealtimeApi` typed client,
`SocketService` with one shared connection owned by HomeScreen),
`features/notifications/` (centre + settings toggles, badge count in the
Feed AppBar). `ApiClient` also has raw Phase 3 methods (`getStoryFeedRaw`,
`createStoryRaw`, `viewStory`, `deleteStory`, `getChats`,
`getChatMessages`, `sendChatMessage`, `markChatRead`, `getNotifications`,
`getUnreadNotificationCount`, `markNotificationRead`,
`markAllNotificationsRead`, `getNotificationSettings`,
`updateNotificationSettings`).

**How to test** (backend on `http://localhost:3000`):

```bash
cd backend
node scripts/test-realtime.js   # 28 checks on a throwaway DB (port 3101): stories,
                                # expiry purge, notifications + settings suppression,
                                # DM REST, socket send/delivered/read/typing,
                                # new_notification push, bad-JWT rejection
./scripts/test-api.sh           # core API smoke tests against :3000
```

## Phase 4 — Reels, image filters, Explore/Search

Backend (`backend/src/media.js`, `explore.js`), mounted from `server.js`
`main()` via `ensureReelsTable()` + `createMediaRouter({ db, storage,
requireAuth, optionalAuth, validateComment, isIntId })` and
`createExploreRouter({ db })`. The mount creates the `reels`,
`reel_likes` and `reel_comments` tables (idempotent, SQLite or
Postgres). Reels live in their own like/comment tables because the
posts `likes`/`comments` tables have a NOT NULL `post_id`.

| Method | Path | Auth | Notes |
|---|---|---|---|
| POST | `/reels` | Bearer | Multipart `video` (≤100 MB) + `caption` (≤500), `music` (≤200), optional `duration_sec`, `trim_start`, `trim_end` (seconds) |
| GET | `/reels` | optional | Newest first; `?limit=50` (max 100); each reel has `like_count`, `comment_count`, `liked_by_me` |
| GET | `/reels/:id` | optional | Single reel with counts |
| POST | `/reels/:id/like` | Bearer | Toggle like → `{ reel_id, liked, like_count }` |
| DELETE | `/reels/:id/like` | Bearer | Unlike |
| GET | `/reels/:id/comments` | — | Oldest first, with `username` |
| POST | `/reels/:id/comments` | Bearer | `{ text }` (max 1000 chars, same validation as post comments) |
| DELETE | `/reels/:id` | Bearer (owner) | Deletes the row (likes/comments cascade) + local video/thumbnail files best-effort |
| POST | `/media/process-image` | Bearer | Multipart `image` + `?width=&quality=&filter=&brightness=&contrast=&saturation=` → `{ image_url, engine, filter, filter_applied, original_bytes, processed_bytes }` |
| GET | `/explore?tab=for_you\|trending\|recent` | — | `{ tab, posts, reels }`; `?limit=50` (max 100) |
| GET | `/explore/trending` | — | Alias for `?tab=trending` |
| GET | `/explore/recent` | — | Alias for `?tab=recent` |
| GET | `/search?q=&type=users\|posts\|hashtags\|all` | — | Users by username, posts by caption, hashtags counted from captions; `q` required (≤100 chars) |

**60 s / 9:16 rules.** The 60 s limit is enforced server-side on the
duration **probed with ffprobe** (`format=duration`); the client's
`duration_sec` field is only a fallback when ffprobe is unavailable
(a client can lie about it, ffprobe cannot). When `trim_start`/
`trim_end` are given, the limit applies to the trimmed clip. A clip
over 60 s is rejected with 400 (`Reels are limited to 60 seconds (got
61.0s)`). 9:16 is recommended, not enforced: the upload response
reports `aspect_ratio` (width/height, e.g. `0.56` for 9:16) and an
`aspect_note` (`vertical (9:16 recommended)` or `landscape — 9:16
vertical recommended for reels`); landscape clips are accepted. The
app caps picking at 60 s (`maxDuration`) and shows trim sliders.

**FFmpeg (present in this environment: ffmpeg/ffprobe 8.1.2).**
`compressVideo()` in `src/media.js` scales to ≤720 px wide H.264/AAC
(`-crf 28`, `+faststart`) and applies trims; it runs only when a local
`ffmpeg` binary is on PATH and `MEDIA_COMPRESS` is not `0` — otherwise
the original is stored and the response says `compressed: false`.
Thumbnails are a JPEG frame at ~1 s (`makeThumbnail()`). No video is
ever sent to a cloud transcoder. Set `MEDIA_COMPRESS=0` to skip
compression deliberately.

**Image filters.** Presets: Original, Grayscale, Sepia, Vintage, Noir,
Warm, Cool + brightness (-100..100), contrast (0..200), saturation
(0..200) sliders. The Flutter preview is always client-side
(`ColorFiltered` + `buildFilterMatrix()` in
`app/lib/features/filters/filter_math.dart`, pure Dart). Server-side,
`POST /media/process-image` applies the adjustments with **Sharp if
installed** (also honours the named preset), else **FFmpeg `eq` filter**
(adjustments only — `filter_applied: false`), else stores the original
unchanged. **Sharp is NOT installed in this environment and is NOT a
dependency** (native build must not break `npm install`); the active
path here is FFmpeg, verified by the test script (`engine: "ffmpeg"`).

**Explore ranking.** Recent = newest first. Trending = most-liked,
then most-commented, then newest. For You = score `likes*2 + comments`,
newest first within similar scores — not personalised per user yet
(follow-graph boost is a follow-up). `/explore` also returns the 10
newest reels for the app's Reels strip. Search is case-insensitive
(`LOWER(...) LIKE` in both dialects); hashtags are extracted from
captions at search time with `/#([\p{L}\p{N}_]+)/u` — no hashtag table
yet.

**Music picker is placeholder names only.** The upload screen offers a
small list of bundled/free placeholder track names (e.g. "Sunny Days —
Free Beat") stored as the reel's `music` label. No audio is downloaded,
streamed or licensed.

Flutter (`app/`): `features/reels/` (`ReelsScreen` — vertical PageView,
9:16, auto-play/loop, tap to pause, mute, like + comment counts,
delete-own-reel; `ReelsUploadScreen` — pick (≤60 s), preview, trim
RangeSlider, caption, music picker; `ReelsApi` typed client),
`features/filters/` (`filter_math.dart` + `FilterPreviewScreen` with
preset thumbnails + sliders, wired into Create Post via a Filters
button that exports through `/media/process-image` and applies the
result to the post), `features/explore/` (`ExploreScreen` — For You /
Trending / Recent tabs, search bar, user results open the profile,
hashtag chips re-run the search, post grid opens post detail, Reels
strip on top; `ExploreApi` typed client). Home navigation has seven
tabs: Feed, Explore, Reels, Live, Create, Shop, Profile. `ApiClient`
also has raw Phase 4 methods (`getReelsRaw`, `getReelRaw`,
`toggleReelLikeRaw`, `getReelCommentsRaw`, `addReelCommentRaw`,
`deleteReelRaw`, `getExploreRaw`, `getExploreTrendingRaw`,
`getExploreRecentRaw`, `searchRaw`, `processImageRaw`).

**How to test** (backend on `http://localhost:3000`):

```bash
cd backend
./scripts/test-media.sh   # 15 checks: 401 unauth, 61s rejection, 2s 9:16 upload
                          # (ffprobe duration, aspect 0.56, thumbnail), landscape
                          # aspect note, trim 0.5–1.5s, feed + single reel + 404,
                          # like toggle/unlike/comments (+ empty 400), delete
                          # 403 non-owner / 200 owner / 404 after, explore tabs
                          # + aliases, search users/posts/hashtags (+ missing q
                          # 400), process-image via FFmpeg
./scripts/test-api.sh     # core API regression suite still passes
cd ../app
../tools/flutter/bin/flutter test    # filter_math: 11 tests (4 original + 7 new)
../tools/flutter/bin/flutter analyze # 0 errors, 0 warnings (31 info-level
                                     # deprecations, pre-existing across the app)
```

## Building the APK

**Reality note:** a compiled `.apk` binary cannot be handed over directly
from this environment — you build it yourself, locally or in CI, with the
commands below. The build needs the Flutter SDK + JDK 17 + Android SDK
(see Prerequisites).

```bash
cd app
flutter pub get

# Debug APK (unsigned, for testing — what CI builds)
flutter build apk --debug

# Release APK (needs signing config for store distribution; see the
# commented-out release job in .github/workflows/build-apk.yml)
flutter build apk --release
```

The APK lands at:

```
app/build/app/outputs/flutter-apk/app-debug.apk      # debug
app/build/app/outputs/flutter-apk/app-release.apk    # release
```

Install it on a connected device/emulator with
`flutter install` or `adb install app/build/app/outputs/flutter-apk/app-debug.apk`.

## CI — GitHub Actions

Workflow: [`.github/workflows/build-apk.yml`](.github/workflows/build-apk.yml)

- **Triggers:** push to `main`, pull requests against `main`, and manual
  `workflow_dispatch` (Actions tab → Build APK → Run workflow).
- **Steps:** checkout → setup JDK 17 (Temurin) → setup Flutter stable
  (`subosito/flutter-action`, cached) → `flutter pub get` →
  `flutter analyze` → `flutter build apk --debug` → upload the APK as an
  artifact (`private-insta-debug-apk`, 7-day retention).
- **Get the APK:** open the workflow run in the Actions tab → Artifacts →
  download `private-insta-debug-apk` (a zip containing `app-debug.apk`).
- **No secrets needed** for the debug build. A release build job is included
  commented-out; it needs a signing keystore stored as GitHub secrets
  (`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`,
  `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`) — see the comments in the
  workflow file.

## Deploying the backend

### Render (free tier) — primary

1. Push this repo to GitHub (the repo is not pushed yet — see
   [What is NOT yet connected](#what-is-not-yet-connected)).
2. In [Render](https://dashboard.render.com) → **New → Web Service** →
   **Build and deploy from a Git repository** → select the repo.
3. Settings:
   - **Root Directory:** `backend`
   - **Environment:** `Node`
   - **Build Command:** `npm install`
   - **Start Command:** `npm start`
   - **Instance Type:** Free
4. Under **Environment → Environment Variables**, add:
   - `JWT_SECRET` — a long random string (generate one; never reuse the
     placeholder from `.env.example`).
   - `PORT` — Render sets this automatically; the app reads `process.env.PORT`.
   - Later, when ready: `DATABASE_URL` (Render Postgres or Supabase) and the
     `R2_*` variables (see below).
5. **Create Web Service.** First deploy takes a few minutes; the service URL
   will be `https://<your-service>.onrender.com`.
6. Verify: `curl https://<your-service>.onrender.com/health` →
   `{"status":"ok",...}`.

**Free-tier notes:** the free instance spins down after ~15 minutes of
inactivity and takes ~30–60s to wake on the next request (first load will be
slow — that is normal). Free instances also have limited hours/month and no
persistent disk, so **do not rely on local SQLite or `uploads/` on Render**:
the database file and uploaded images disappear on redeploy/restart. For any
real use, set `DATABASE_URL` (Postgres) and the `R2_*` variables so data
survives restarts.

### Railway (alternative)

1. **New Project → Deploy from GitHub repo** → select the repo.
2. Set the service's **Root Directory** to `backend` (or use a `railway.json`).
3. Add variables `JWT_SECRET`, plus `DATABASE_URL`/`R2_*` when ready.
   Railway can provision a Postgres add-on in one click; use its connection
   string as `DATABASE_URL`.
4. Deploy; Railway gives you a public domain (`*.up.railway.app`).

### Fly.io (alternative)

1. `fly launch` inside `backend/` (creates `fly.toml`; set the app name).
2. `fly secrets set JWT_SECRET=<long-random-value>` (and `DATABASE_URL` /
   `R2_*` when ready). Fly Postgres is available via `fly postgres create`
   + `fly postgres attach`.
3. `fly deploy`. Note: Fly's free allowance is small — check current free-tier
   terms before relying on it.

### Pointing the Flutter app at the deployed backend

The API URL is baked in at build time with `--dart-define`:

```bash
# Against a deployed backend (Render example)
flutter run --dart-define API_URL=https://<your-render-url>
flutter build apk --debug --dart-define API_URL=https://<your-render-url>

# Local emulator default (no define needed)
flutter run   # API_URL defaults to http://10.0.2.2:3000
```

For CI builds against a deployed backend, pass the same
`--dart-define API_URL=...` flag in the workflow's build step (it can be a
repository variable — it is a public URL, not a secret).

## Switching to Supabase Postgres + R2 later

No code change is needed — only environment variables:

1. **Supabase:** create a free project at <https://supabase.com> → Project
   Settings → Database → copy the Postgres connection string
   (`postgres://postgres.<ref>:<password>@<host>:5432/postgres`) → set it as
   `DATABASE_URL`. The app creates the same tables on first start.
2. **Cloudflare R2:** create a free bucket + an API token with Object Read &
   Write → set `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`,
   `R2_SECRET_ACCESS_KEY`, `R2_BUCKET`, and `R2_PUBLIC_URL` (enable public
   access / a `r2.dev` subdomain for the bucket, or a custom domain).
3. Restart the backend and check `/health` — it reports which database and
   storage are active, e.g. `{"status":"ok","db":"postgres","storage":"r2"}`.
4. Rebuild the Flutter app with `--dart-define API_URL=<deployed URL>` if
   the backend moved.

To switch back to local dev, just unset `DATABASE_URL` and the `R2_*`
variables (empty values in `.env`).

## Live streaming & shopping (Phase 5)

Backend routes live in `backend/src/live-shop.js` (tables `live_streams`,
`live_comments`, `live_viewers`, `products`, `product_tags` — created
automatically on start, SQLite or Postgres). Flutter UI lives in
`app/lib/features/live/` and `app/lib/features/shop/`, wired into the
bottom navigation as **Live** and **Shop** tabs.

| Endpoint | Method | Auth | What it does |
|---|---|---|---|
| `/live/start` | POST | Yes | Start a stream (`{title}`); one live stream per user; returns `mode` (`local` / `agora`), an `agora` note, and — Agora mode only — a publisher RTC `token` |
| `/live` | GET | No | Currently live streams, newest first |
| `/live/:id` | GET | No | Single stream (live or ended) |
| `/live/:id/token` | GET | Yes | Agora RTC token for the stream's channel (broadcaster = publisher, others = subscriber); 503 in local-preview mode |
| `/live/:id/end` | POST | Yes (owner) | End a stream |
| `/live/:id/join` | POST | Yes | Register as a viewer (idempotent) |
| `/live/:id/leave` | POST | Yes | Leave the viewer list |
| `/live/:id/viewers` | GET | No | Viewer count + viewer usernames |
| `/live/:id/comments` | GET | No | Live comments, oldest first (poll this) |
| `/live/:id/comments` | POST | Yes | Post a live comment (response carries `socket_event: "live_comment"`) |
| `/products` | POST | Yes | Create a product (`{name, price, currency, link, image_url}`) |
| `/products` | GET | No | List products (`?user_id=` filters by owner) |
| `/shop` | GET | No | Global shopping feed: latest products + latest tagged posts (each with tags + product details embedded) |
| `/posts/:id/tags` | POST | Yes | Tag a product on a post (`{product_id, x, y}` — x/y are 0..1, clamped into range; post owner or product owner only; re-tagging moves the tag) |
| `/posts/:id/tags` | GET | No | Tags on a post, each with full product details |
| `/users/:id/shop` | GET | No | A user's shop: their products + their tagged posts |

**Live is local-preview by default.** Viewer counts and comments are real
and stored in the database, but there is no video broadcast: the Flutter
live room shows a placeholder stage. **Agora mode activates only when
both `AGORA_APP_ID` and `AGORA_APP_CERTIFICATE` are set on the server.**
Tokens are generated locally by `backend/src/agora.js` (pure-Node Agora
RTC AccessToken "006" builder — HMAC-SHA256 + CRC32, no Agora SDK, no
network call); `POST /live/start` returns a publisher token and
`GET /live/:id/token` a publisher/subscriber token (1 h expiry). The App
Certificate never leaves the server. **The token builder has NOT been
validated against a live Agora account** — no Agora credentials exist
yet; its structure is self-tested (`node backend/src/agora.js`) and the
Agora-mode branch is exercised with fake credentials in the Phase 5
suite. The Flutter app has no Agora video SDK bundled yet, so the room
shows a "token issued" status note in Agora mode instead of video — see
[`docs/deploy.md`](docs/deploy.md) §5. Never put the App Certificate in
the app.

**Shopping has no checkout.** Create products from the Shop tab, then tag
them on a post from Create Post (tap the image to place a tag, pick a
product). Tag dots render on the Feed and on Post detail; tapping a dot
opens the product popup (name, price, link) with an "Open link" button
that opens the URL in the device's external browser (`url_launcher`,
http(s) only). The Shop tab shows your products, your tagged posts, and
the global Shop feed (`GET /shop`).

Tested locally (2026-12-07, SQLite, live port 3000 + a throwaway
Agora-mode server on port 3101): `./backend/scripts/test-live-shop.sh`
— 20 checks, all passing (re-verified in Phase 6): start → list → join (idempotent) → viewers →
comment → create product → tag post (clamp, re-tag moves, outsider 403)
→ list tags → shop feed → end → list (empty), plus unauth 401s,
non-owner end 403, and the Agora branch (mode=agora, `006` publisher
token from start and from `GET /live/:id/token`). The test server was
stopped afterwards and the main backend on port 3000 was left running.

## Phase 6 — Polish & deploy (final)

Final phase, completed 2026-12-07. No new features were added; the work
was verification, one small offline polish, docs, and the APK/CI check.

**Polish (verified, not rewritten).**
- Material 3 light/dark: `useMaterial3: true` in both `theme` and
  `darkTheme` (`app/lib/main.dart`, seeded `ColorScheme`, System default),
  with a Light / Dark / System toggle in Profile → Appearance persisted
  via SharedPreferences.
- Offline handling: `ApiClient` throws `ApiException` with the server's
  message (or a fallback) and the feed already had an error state with
  Retry + an empty state + pull-to-refresh. Phase 6 added the missing
  piece: network failures (`SocketException` / `HttpException` /
  `http.ClientException`) now show a plain-language offline message —
  "You appear to be offline. Check your connection and try again." —
  with a wifi-off icon, in `app/lib/screens/feed_screen.dart`. No cached
  feed is kept (the feed is live from the API); on failure it shows the
  error state, never a stale list presented as fresh.
- Performance: every list endpoint is `LIMIT`-capped server-side
  (feed 100, reels/explore/notifications 50 default / 100 max, search
  20/50, live comments 200, messages 100 default / 200 max); images use
  `Image.network` with `loadingBuilder` placeholders and `errorBuilder`
  fallbacks (`app/lib/widgets/post_card.dart`). No `cached_network_image`
  dependency is bundled — images are not disk-cached; that is a known,
  acceptable gap for a local-dev build, not a regression.

**Regression (all re-run 2026-12-07 against the local backend,
SQLite + local storage, after a restart to clear the in-memory
rate-limiter windows — new PID 21481).**

| Suite | Result |
|---|---|
| `backend/scripts/test-api.sh` | **17/17 checks passed** (health, validation, register/login, feed, create post, like/unlike, comments, private follow flow, logout revocation, invalid id) |
| `backend/scripts/test-realtime.js` | **28/28 PASS** (stories, DM REST + Socket.io, notifications) |
| `backend/scripts/test-media.sh` | **15/15 checks passed** (reels incl. 60 s limit + trim, explore tabs, search, image processing) |
| `backend/scripts/test-live-shop.sh` | **20/20 checks passed** (local-preview live + shop, plus the Agora-mode branch on a throwaway server with fake credentials) |
| `flutter analyze` | **0 errors, 0 warnings** (31 info-level lints only — the Flutter 3.50 analyzer flagging `material.dart` itself in every file, plus one dangling doc comment) |
| `flutter test` | **11/11 passed** (`app/test/filter_math_test.dart`) |

One test-run note: the first `test-api.sh` run failed at the second
check with HTTP 429 — the long-running server's in-memory auth rate
limiter (30 auth attempts / 15 min) was already exhausted by the day's
earlier test runs. Restarting the backend (old PID 18856 → new PID
21481) cleared the in-memory windows; SQLite data was untouched and
the suite then passed 17/17. The script must also be run from the repo
root, not `backend/` (its seed-image path is `backend/uploads/…`).

**APK + CI.** `.github/workflows/build-apk.yml` is verified correct and
free-tier friendly: `ubuntu-latest`, JDK 17 (Temurin), Flutter stable,
`flutter pub get` → `flutter analyze` → `flutter build apk --debug`
(with `--dart-define API_URL` from the repo variable when set), APK
uploaded as an artifact (7-day retention); the release job stays
commented out until a signing keystore exists as GitHub secrets. **One
local build was attempted 2026-12-07 and it failed, as expected:** the
Gradle wrapper cannot download the Gradle 8.4 distribution in this
sandbox — `javax.net.ssl.SSLException: Unsupported or unrecognized SSL
message` at `org.gradle.wrapper.Download.downloadInternal`, i.e. Java
networking is blocked here. **No APK was produced locally** (no
`app/build/app/outputs/flutter-apk/` exists). The GitHub Actions path
is the working route to a debug APK; it was not retried locally.

**Docs.** Fixed the stale line in `docs/deploy.md` §5: server-side
Agora token generation is implemented (`backend/src/agora.js`), not a
to-do. This README was finalised for Phase 6: complete Phase 1–6
summary, structure tree verified against disk, full env-var table,
Render (primary) + Railway/Fly.io deploy guide, Supabase Postgres +
R2 switch, and the "not yet connected" list below.

## Security

- **Passwords are never stored in plain text.** Registration and seeding hash
  passwords with `bcryptjs` (`bcrypt.hash(password, 10)`) and only the hash
  is stored in the `password_hash` column; login uses `bcrypt.compare`.
  `bcryptjs` is the pure-JavaScript implementation of the bcrypt algorithm —
  it was chosen because native `bcrypt` fails to build in this environment
  (no compiler toolchain); the algorithm and the stored hashes are the same,
  only the implementation is JS instead of a native binding.
- **JWT secret comes from the environment only** (`process.env.JWT_SECRET`).
  A short dev-only placeholder fallback exists in `src/auth.js` for local
  development — always set a real, long random `JWT_SECRET` on any deployed
  server.
- **`.env` is never committed.** `backend/.env.example` contains placeholders
  only; `backend/.gitignore` and the root `.gitignore` exclude `.env` /
  `.env.*` (except `.env.example`), `backend/data/` (the SQLite file),
  `node_modules/`, `app/build/`, and `tools/`. **Do not create a real
  `backend/.env` with production credentials in this repo.**
- **Demo accounts** (`demo/demo1234`, `alice/alice1234`) exist only for local
  development. Change or remove them before exposing a deployment.
- Uploaded files are served from `/uploads/`; keep upload sizes sane and
  never trust client-supplied filenames (the server generates its own).

## What is NOT yet connected

- **No Supabase project, R2 bucket, or GitHub repo has been created**, and no
  credentials have been provided. The backend runs fully locally on SQLite +
  local uploads until you set `DATABASE_URL` / `R2_*`.
- **Instagram / Meta is not connected.** No Meta Developer app exists,
  no Instagram App ID/Secret has been provided, and no Meta API has been
  called. The OAuth endpoints and Flutter screens are in the repo, but the
  app reports "Instagram is not configured" until you follow
  [`docs/instagram-setup.md`](docs/instagram-setup.md). Only Business /
  Creator Instagram accounts can connect (Meta's rule); personal accounts
  cannot use the official API.
- **Agora, FCM, MongoDB and Redis are all stubbed / not connected.**
  Agora: no account or credentials exist; the server-side RTC token
  builder (`backend/src/agora.js`) is implemented but **not validated
  against a live Agora account**, and the Flutter app has no Agora video
  SDK bundled — live is local-preview only. FCM: no Firebase project;
  even with `FCM_SERVER_KEY` set the server only logs the push payload
  (stub in `src/notifications.js`). MongoDB (`MONGO_URL`) and Redis
  (`REDIS_URL`): no instances exist and setting the vars does **not**
  connect anything — they are documented swap points only; messages /
  notifications stay in SQLite/Postgres and rate limiting / presence
  stay in-memory.
- **Sharp is not installed** (optional, for server-side named image
  filters). Image processing falls back to the local FFmpeg binary
  (ffmpeg/ffprobe 8.1.2 present in this environment); no cloud service
  is involved either way.
- **No accounts, keys, or secrets are stored in this repo** — only
  placeholders in `backend/.env.example`.
- **Flutter / Android SDK / JDK are installed** in this environment
  (`tools/` — Flutter 3.50.2, Dart 3.14.2, JDK 17, Android cmdline-tools,
  verified 2026-12-07). `flutter pub get`, `flutter analyze` and
  `flutter test` have been run locally: **0 errors, 0 warnings** across
  the whole app (only info-level notes — a `material.dart` deprecation
  warning from the Flutter 3.50 SDK that affects every file, and
  dangling doc comments). `flutter test` passes 11/11. `flutter build apk
  --debug` was attempted once locally in Phase 6 (2026-12-07) and
  **failed as expected**: the Gradle wrapper cannot download the Gradle
  8.4 distribution in this sandbox (`javax.net.ssl.SSLException:
  Unsupported or unrecognized SSL message` — Java networking is blocked
  here), so **no APK exists locally**. The GitHub Actions workflow
  (`.github/workflows/build-apk.yml`) is the working route to a debug
  APK once the repo is on GitHub.
  The main backend on port 3000 is running the merged `server.js`
  (Phase 3 realtime mounted: `/stories`, `/conversations` + `/chats`,
  `/notifications`, Socket.io, hourly story expiry; plus the Phase 5
  `/live` and shopping routes).
- Launcher icons (`android/app/src/main/res/mipmap-*/ic_launcher.png`) are
  simple generated placeholders — replace with a proper branded icon before
  release.

## Docs

- [`app/README.md`](app/README.md) — Flutter app setup, API URL options,
  project layout, backend contract.
- [`backend/README.md`](backend/README.md) — API endpoint reference and the
  Postgres/R2 switch guide.
- [`docs/deploy.md`](docs/deploy.md) — backend deployment: Render (free,
  primary), Railway, Fly.io, pointing the app at the deployed URL, live
  streaming beyond local preview, deploy troubleshooting.
- [`docs/instagram-setup.md`](docs/instagram-setup.md) — official
  Instagram integration: Meta app setup, OAuth, scopes, App Review,
  env vars, token lifecycle, testing checklist, troubleshooting.
- [`docs/otp-google-login-setup.md`](docs/otp-google-login-setup.md) — Gmail
  OTP + Google Sign-In: Gmail App Password, Google Cloud OAuth client,
  SHA-1 fingerprint, google-services.json, env vars, testing checklist,
  troubleshooting.
