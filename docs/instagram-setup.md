# Instagram Integration — Official Meta API Setup Guide

This guide sets up the **official** Instagram connection for Private Insta.
It uses only Meta's own APIs — **Instagram API with Instagram Login**
(Business Login for Instagram) and the Instagram oEmbed API.

> **Status: docs only, no live connection yet.** No Meta account has been
> created, no App ID or App Secret exists, and no Meta API has been called
> from this project. You create the Meta app yourself by following this
> guide; the code (backend OAuth endpoints + Flutter screens) is already
> in the repo and waits for your credentials.

## What this integration does — and does NOT do

**It does:**
- Let a user connect **their own** Instagram account with official OAuth
  (they sign in on Instagram's own page — Private Insta never sees or
  stores their Instagram password).
- Import **that user's own** Instagram photos/videos into a separate
  "Instagram" tab, and turn a chosen import into a Private Insta post.
- Show a preview of a **public** Instagram post from a pasted URL
  (official oEmbed API).
- Open an Instagram profile in the Instagram app / browser, and share
  to Instagram with Android's native share sheet.

**It does NOT do (by design, and Meta forbids these):**
- No scraping, no automation, no unofficial/private Instagram APIs.
- No full Instagram inside Private Insta, no embedding the Instagram app.
- No Instagram DM reading/sending, no auto-like, auto-comment or
  auto-follow, no viewing other people's stories.
- No fake Instagram login page, no password collection of any kind.
- No copying of Instagram's logo or brand assets.

## The one limitation you must know first

**Only Business or Creator (professional) Instagram accounts can
connect.** This is Meta's rule, not ours. The old Instagram Basic
Display API — the one that used to work for personal accounts — was
switched off by Meta on 4 December 2024 and no longer works at all.

- If your Instagram account is **personal**, switch it to **Creator**
  (free, takes 1 minute) before connecting: in the Instagram app →
  your profile → menu (☰) → **Settings** → **Account type and tools** →
  **Switch to professional account** → choose **Creator**.
- Switching is free and reversible, and your posts and followers stay
  exactly as they are. A Creator account can switch back to personal
  at any time from the same menu.

## How it fits together (architecture)

```
Phone (Flutter app)                      Your backend (Railway)              Meta
┌──────────────────────┐   1. "Connect   ┌───────────────────────┐   3. code → token
│ Instagram Connect    │    Instagram"   │ GET /auth/instagram/  │   (server-side only,
│ screen               │ ──────────────► │   start → authorize   │    app secret never
│                      │                 │   URL (with `state`)  │    leaves the server)
│  (opens Instagram's  │   2. Instagram  └───────────┬───────────┘ ───────────────►
│  login page in the   │      login page              │  GET /auth/instagram/       api.instagram.com
│  system browser /    │      (NOT a WebView)         │    callback                 graph.instagram.com
│  Custom Tab)         │ ◄───────────────────────────┘
│                      │   4. back to app via deep link
│  Connected Accounts  │      privateinsta://instagram-connected
│  settings screen     │   5. app calls the backend, never Meta directly:
│  Instagram tab       │      GET /instagram/me · GET /instagram/media
│  (Imported from      │      POST /instagram/import · POST /instagram/embed
│   Instagram)         │      POST /instagram/disconnect
└──────────────────────┘
```

- **Backend endpoints** (in `backend/`, same Express app as the rest of
  the API):
  | Method | Path | What it does |
  |---|---|---|
  | GET | `/auth/instagram/start` | Builds the Instagram authorize URL with a random `state` (CSRF protection) and sends the user to Instagram |
  | GET | `/auth/instagram/callback` | Receives the `code`, exchanges it server-side for a short-lived token, then a long-lived token, stores it encrypted |
  | GET | `/instagram/me` | Connected Instagram profile + connection status + last sync time |
  | GET | `/instagram/media` | The connected account's own media (photos/videos) |
  | POST | `/instagram/import` | Turn a chosen imported media item into a Private Insta post |
  | POST | `/instagram/disconnect` | Revoke + delete the stored token and connection |
  | POST | `/instagram/embed` | Public post URL → oEmbed preview HTML |
- **Flutter screens** (in `app/lib/`): Instagram Connect Screen,
  Instagram Media Import Screen, Instagram Embed Post Screen,
  Connected Accounts Settings Screen.
- **Token storage:** tokens are stored **server-side only**, encrypted
  before they are written to the database (the encryption key lives
  only in the server's environment, never in code). The database is the
  same one the backend already uses — SQLite locally, Postgres via
  `DATABASE_URL` when set. On Railway, **set `DATABASE_URL`** (see
  §6) or a redeploy wipes the SQLite file and every Instagram
  connection with it. The phone stores no Instagram token.
- **API version:** `v27.0` (current stable at time of writing). It is
  pinned in `INSTAGRAM_API_VERSION`; upgrade it deliberately, never by
  accident.

## Part 1 — Create a Meta Developer account and app (phone-friendly)

You can do all of this in your phone's browser. If a button is hard to
find, turn on **"Desktop site"** in the browser menu — the dashboard is
a desktop page squeezed onto a phone screen.

1. Open **https://developers.facebook.com** in your browser.
2. Tap **Log In** (top right) and sign in with your **Facebook**
   account. (A Meta Developer account is tied to a Facebook account;
   there is no separate "Meta Developer" login.)
3. If this is your first time, Meta asks you to **register as a
   developer**: tap **Get Started** / **Create App** and accept the
   developer terms. It may ask for a phone number and/or a payment
   card for verification — this is Meta's own verification, not a
   purchase; no charge is made for a developer account.
4. Tap **My Apps** → **Create App**.
5. When asked for the app type, choose **Business** (sometimes shown as
   "Business" / "Other" — pick **Business**). The Instagram product can
   only be added to a Business-type app.
6. Give the app a name, e.g. **Private Insta**, and (if asked) a
   contact email. Tap **Create App**. You may be asked to complete a
   security check (captcha / code) — do it and continue.
7. You are now in the **App Dashboard**. This is your Meta app's home.

## Part 2 — Add the Instagram product (Instagram Login setup)

1. In the App Dashboard, find **Add Products** / **Add a product** (or
   **Use cases** → **Add**).
2. Find **Instagram** and tap **Set up**. You will be offered API
   setups — choose **"API setup with Instagram Login"** (also called
   Instagram API with Instagram Login / Business Login for Instagram).
   - Do **not** choose the Facebook Login setup — that one needs a
     linked Facebook Page and uses different scopes. We use Instagram
     Login because it needs no Facebook Page.
3. Meta may ask you to connect a business / verify details — fill in
   only what it requires to continue; connecting a business portfolio
   is optional at this stage.
4. After setup, open **Instagram** in the left sidebar → **API setup
   with Instagram Login**. This page is where the Instagram credentials
   live.

## Part 3 — Get the Instagram App ID and App Secret

> ⚠️ **This is the most common mistake. Read carefully.**
>
> There are **two different IDs** in the dashboard:
> - The **Meta App ID** shown at the top of the App Dashboard
>   (Settings → Basic). **Do NOT use this one for Instagram Login.**
> - The **Instagram App ID** shown under **Instagram → API setup
>   with Instagram Login**. **Use this one.**
>
> Mixing them up is the most common first failure — login will fail
> with an "invalid client" error.

1. On the **Instagram → API setup with Instagram Login** page, copy
   the **Instagram App ID**. That is your `META_APP_ID`.
2. On the same page, find **Instagram App Secret** and tap **Show**.
   Copy it. That is your `META_APP_SECRET`.
3. Keep both somewhere safe (a password manager, or your own notes).
   **Never paste them in chat, never post them anywhere, never commit
   them to GitHub.**

## Part 4 — Set the Valid OAuth Redirect URI

Instagram only sends the login result back to a redirect URI that you
have registered **exactly** — one character different and it fails.

1. On the same **Instagram → API setup with Instagram Login** page,
   find **Valid OAuth Redirect URIs** (it may be under **Client OAuth
   settings**).
2. Add exactly this (copy-paste it, do not type it by hand):

   ```
   https://private-insta-production.up.railway.app/auth/instagram/callback
   ```

   - It must start with `https://` (Instagram refuses plain `http`).
   - No trailing slash, no extra path, no typo — it must match
     `INSTAGRAM_REDIRECT_URI` in the backend **character for
     character**.
3. Tap **Save Changes**.
4. For local development only (optional, later): you can add a second
   URI such as `http://localhost:3000/auth/instagram/callback` — but
   Instagram may refuse `http` URIs, so test this only if you need
   local login testing. The Railway URL above is the one that matters.

## Part 5 — Scopes (permissions)

Scopes are what your app is allowed to do with a connected Instagram
account. The user approves them on Instagram's own consent screen.
**We ask for the smallest set possible.**

| Scope | What it allows | Phase |
|---|---|---|
| `instagram_business_basic` | Read the connected account's profile info and its own media. Required for everything — including refreshing tokens. | **Phase 1 — the only scope we request now** |
| `instagram_business_content_publish` | Publish photos/videos to the connected Instagram account. | Phase 4 (later) — needs App Review (see §8) |
| `instagram_business_manage_comments` | Read/reply to comments. | Not requested — we don't need it |
| `instagram_business_manage_messages` | Send/read Instagram DMs. | **Never requested** — DM access is excluded from this integration |

Where scopes are set: the backend sends them in the authorize URL
built by `GET /auth/instagram/start`. You do **not** type them into the
Meta dashboard by hand; the dashboard shows which permissions your app
is asking for when you submit for App Review (§8).

## Part 6 — Set the environment variables

The backend reads these from its environment. The App Secret is a
**secret** — it lives only on the server, never in the app, never in
git.

```
META_APP_ID=your_meta_app_id
META_APP_SECRET=your_meta_app_secret
INSTAGRAM_REDIRECT_URI=https://private-insta-production.up.railway.app/auth/instagram/callback
INSTAGRAM_API_VERSION=v27.0
BACKEND_URL=https://private-insta-production.up.railway.app
FRONTEND_DEEP_LINK=privateinsta://instagram-connected
```

What each value is:

| Variable | Value | Notes |
|---|---|---|
| `META_APP_ID` | The **Instagram App ID** from Part 3 | Not the Meta App ID at the top of the dashboard |
| `META_APP_SECRET` | The **Instagram App Secret** from Part 3 | Secret. Server-side only |
| `INSTAGRAM_REDIRECT_URI` | `https://private-insta-production.up.railway.app/auth/instagram/callback` | Must match Part 4 exactly |
| `INSTAGRAM_API_VERSION` | `v27.0` | Pinned Graph API version |
| `BACKEND_URL` | `https://private-insta-production.up.railway.app` | Public URL of the deployed backend |
| `FRONTEND_DEEP_LINK` | `privateinsta://instagram-connected` | The link Instagram returns to, which re-opens the app after login (wired by the Flutter app's Android intent filter) |

**On Railway (the live backend):**
1. Open https://railway.app → your project (`respectful-gentleness`)
   → service **private-insta**.
2. Go to the **Variables** tab → **New Variable** (or Raw Editor).
3. Add the six variables above, one by one, with your real
   `META_APP_ID` and `META_APP_SECRET`.
4. Railway redeploys the service automatically when variables change.
   Wait for the deploy to show **Active**, then check
   `https://private-insta-production.up.railway.app/health`.

**Locally (for development only):**
1. In `backend/`, copy `.env.example` to `.env` if you haven't already:
   `cp .env.example .env`.
2. Add the same six lines to `backend/.env` with your values.
3. **Never commit `.env`.** It is already in `.gitignore`. Never paste
   real keys into chat or GitHub.

**Also set `DATABASE_URL` on Railway before real use.** Without it the
backend uses SQLite, and Railway wipes the SQLite file on redeploy —
every Instagram connection (and every post/user) would be lost. Use
Supabase free tier: create a project at https://supabase.com →
Project Settings → Database → copy the Postgres connection string →
set it as `DATABASE_URL` on Railway. See `README.md` → "Switching to
Supabase Postgres + R2 later".

## Part 7 — Development / test mode (how testing works before launch)

While your Meta app is in **Development** mode (the default), only
accounts you explicitly add as testers can connect. This is exactly
what you want for testing.

1. In the App Dashboard, go to **Instagram → API setup with Instagram
   Login** and find **Instagram testers** (or App Roles → Testers).
2. Add the Instagram username of the Business/Creator account you want
   to test with (your own account, switched to Creator — see the
   limitation at the top).
3. That account receives an invite: accept it in the Instagram app →
   **Settings → Apps and websites → Tester invites**.
4. Now that account — and only that account — can tap "Connect
   Instagram" in Private Insta and complete the flow.

## Part 8 — Moving to production (App Review + Live mode)

To let **any** Instagram Business/Creator user connect (not just your
testers), the app needs **Advanced Access** for
`instagram_business_basic`, which needs two things:

1. **App Review.** In the App Dashboard → **App Review → Permissions
   and Features**, request Advanced Access for
   `instagram_business_basic`. Meta will ask for:
   - A description of what the app does with the permission.
   - A screencast / screen recording showing the Connect flow and
     what the imported media is used for.
   - A test Instagram Business/Creator account they can use.
   - Your privacy policy URL (you need a public page stating what
     Instagram data you access and why).
   Be honest and minimal: we read only the connected account's own
   profile and media, and only to show/import it at the user's own
   request.
2. **Business Verification.** Meta requires verifying the business
   behind the app before granting Advanced Access. This involves
   submitting business documents/details in the dashboard under
   **Business Settings → Business Verification**. Do this only when
   you are ready to serve real users.
3. **Switch the app to Live.** Once review passes, flip the app from
   **Development** to **Live** (toggle at the top of the App
   Dashboard). Only then can the general public connect.

Until then, keep the app in Development mode and test with your tester
accounts — everything in Phases 1–3 works in Development mode.

**Phase 4 (publishing to Instagram)** needs Advanced Access for
`instagram_business_content_publish` as a separate App Review request.
Do not request it in Phase 1 — request one permission at a time.

## Part 9 — Token lifecycle (what happens over time)

| Step | Lifetime | What happens |
|---|---|---|
| Authorization `code` | 1 hour, single use | Instagram returns it to `/auth/instagram/callback`; the backend exchanges it immediately |
| Short-lived access token | 1 hour | Issued by `POST api.instagram.com/oauth/access_token` (server-side, uses the App Secret) |
| Long-lived access token | 60 days | The backend exchanges the short-lived token for this one and stores it encrypted |
| Refresh | Any time the token is **at least 24 hours old** and **not yet expired** | The backend refreshes it in the background (needs `instagram_business_basic` still granted); the new token lasts another 60 days from refresh |
| Expired | After 60 days without refresh | API calls fail with an auth error; the app shows "Instagram connection expired — reconnect" and the user taps Connect again |
| Revoked / permission removed | Immediately | If the user removes the app in Instagram → Settings → Apps and websites, or taps Disconnect in Private Insta, the token stops working. Disconnect deletes the stored token and the connection row entirely |

The **Connected Accounts** screen shows the connected Instagram
username, connection status, and **last sync time**. If a sync fails
because the token expired, the app says so in plain language instead
of crashing or showing a blank screen.

## Part 10 — Testing checklist

Work through these in order. Tick each one off only when you have seen
it work with your own eyes.

### (a) No Meta credentials configured — graceful "not configured" state

- [ ] Remove (or never set) `META_APP_ID` / `META_APP_SECRET` on the
      backend and restart it.
- [ ] Open Private Insta → Instagram Connect screen.
- [ ] **Expected:** a clear message such as "Instagram is not
      configured yet" (or the Connect button is disabled with an
      explanation) — **not** a crash, a blank screen, or a confusing
      error.
- [ ] `GET /auth/instagram/start` without credentials returns a clean
      error (e.g. `503 {"error":"Instagram is not configured"}`).

### (b) Connect flow with a test Business/Creator account

- [ ] Set the six env vars (§6) on Railway (or in `backend/.env`
      locally) and restart/redeploy the backend.
- [ ] Switch your own Instagram account to Creator (see top of this
      guide) and add it as a tester (§7).
- [ ] In Private Insta, tap **Connect Instagram**.
- [ ] **Expected:** Instagram's own login/consent page opens in the
      system browser (not inside the app, not a WebView). Approve the
      `instagram_business_basic` permission.
- [ ] **Expected:** you are returned to the app (deep link
      `privateinsta://instagram-connected`) and the Connected Accounts
      screen shows your Instagram username, "Connected", and a last
      sync time.
- [ ] **Expected:** `GET /instagram/me` returns your Instagram
      username and account type (`Business` or `Media_Creator`).

### (c) Media import creates a post

- [ ] Open the **Instagram** tab / Media Import screen.
- [ ] **Expected:** your own Instagram photos/videos appear (newest
      first).
- [ ] Select one photo → **Create post** → add a caption → post it.
- [ ] **Expected:** the post appears in the Private Insta feed with
      the imported image, and only that imported media was stored —
      nothing else was copied from Instagram.

### (d) Embed of a public post URL

- [ ] Copy the URL of a **public** Instagram post (e.g.
      `https://www.instagram.com/p/<shortcode>/`).
- [ ] Paste it in the Embed Post screen.
- [ ] **Expected:** the post preview renders (via oEmbed HTML).
- [ ] **Expected:** a private, deleted, or age-restricted post URL
      shows a clear "This post can't be embedded" message instead of
      crashing.

### (e) Disconnect removes the connection

- [ ] In Connected Accounts settings, tap **Disconnect**.
- [ ] **Expected:** the Instagram account disappears from the screen,
      the stored token is deleted server-side, and `GET /instagram/me`
      reports "not connected".
- [ ] **Expected:** tapping Connect again starts a fresh OAuth flow
      (no leftover token is reused).

### (f) Expired-token handling

- [ ] Simulate expiry: either wait for a token to pass 60 days, or
      (quicker) remove the app from the Instagram account's side:
      Instagram app → Settings → Apps and websites → remove
      Private Insta.
- [ ] Open the Instagram tab / trigger a sync.
- [ ] **Expected:** the app shows "Instagram connection expired —
      please reconnect" in plain language, and offers the Connect
      button. No crash, no endless spinner, no silent empty list.

## Part 11 — Troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| "Invalid client" / login fails immediately | You used the **Meta App ID** instead of the **Instagram App ID** (§3). Use the one under Instagram → API setup with Instagram Login |
| `redirect_uri_mismatch` / "URL blocked" | The redirect URI in the dashboard (§4) does not match `INSTAGRAM_REDIRECT_URI` exactly — check `https`, no trailing slash, no typo |
| "This account can't connect" / no media returned | The Instagram account is **personal**. Switch it to Creator (free, § top) and try again |
| Connect works, but only your account can connect | App is still in **Development** mode (§7). Other users need App Review + Live mode (§8) |
| "Instagram is not configured" in the app | `META_APP_ID` / `META_APP_SECRET` are not set on the backend (§6), or the backend wasn't restarted/redeployed after setting them |
| Token expired / sync fails after weeks | Long-lived token passed 60 days without refresh, or the user revoked access in Instagram. Reconnect from the app (§9) |
| Embed shows "can't be embedded" | The post is private, deleted, age-restricted, or the account disabled embedding. Only public posts embed |
| Instagram connections disappear after a Railway redeploy | Backend is on SQLite (no `DATABASE_URL`). Set `DATABASE_URL` to Supabase Postgres (§6) so tokens survive redeploys |
| "Invalid OAuth access token" on API calls | Token was revoked from the Instagram side, or the App Secret changed. Disconnect and reconnect in the app |
| Rate-limit / 429 errors | Meta rate limits apply. The app should back off and retry later; don't hammer the API in a loop |
| Login opens inside the app as a plain web page | The OAuth page must open in the system browser / Custom Tab, never an embedded WebView. Check the Flutter `url_launcher` flow |

## Security notes — read before you ship

- **Never share the App Secret.** Not in chat, not in a screenshot,
  not in GitHub, not in the Flutter app. It lives only in the backend
  environment (Railway Variables / local `.env`).
- **Never ask for or store Instagram passwords.** The OAuth flow
  happens on Instagram's own page; Private Insta never sees a
  password. If you ever see a screen asking for an Instagram password
  inside Private Insta, that is a bug — stop and report it.
- **HTTPS only in production.** The redirect URI is `https://` and all
  token exchanges happen server-side over HTTPS.
- **`state` parameter.** The backend generates a random `state` for
  every login attempt and checks it on callback — this stops CSRF
  (login-request forgery) attacks.
- **Tokens are encrypted at rest** (server-side key, environment only)
  and are never logged, never returned to the client except as needed
  for the flow, and never put in URLs.
- **Disconnect = delete.** Disconnecting revokes and deletes the
  stored token and the connection. There is no "keep the token just in
  case".
- **Minimal scopes.** Phase 1 asks only for
  `instagram_business_basic`. Do not add scopes "just in case" — every
  extra scope is extra App Review work and extra user data.
- **Follow Meta's Platform Terms and the Instagram API rules.** No
  scraping, no automation, no storing media you were not given
  permission for, no using oEmbed output for anything but embedding.
- **Rotate the App Secret if it ever leaks** (dashboard → Instagram
  App Secret → reset), then update the env var on Railway immediately.

## Docs

- [`README.md`](../README.md) — project overview, features, env vars.
- [`deploy.md`](deploy.md) — backend deployment (Render/Railway/Fly.io)
  and pointing the app at the deployed backend.
- [`../backend/README.md`](../backend/README.md) — API endpoint reference.
