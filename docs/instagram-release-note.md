# Instagram Integration — Release Note (Private Insta)

Official Instagram integration (Instagram API with Instagram Login, OAuth
only). No scraping, no passwords, no unofficial APIs, no Basic Display API.
Only Business/Creator Instagram accounts can connect — personal accounts
cannot (Meta's rule; they can switch to Creator for free in Instagram
settings).

## What changed in this release

Backend (`backend/`):
- `src/instagram.js` (new) — all 7 endpoints: `GET /auth/instagram/start`,
  `GET /auth/instagram/callback`, `GET /instagram/me`,
  `GET /instagram/media`, `POST /instagram/import`,
  `POST /instagram/disconnect`, `POST /instagram/embed`. Tokens are
  AES-256-GCM encrypted before storage; `instagram_accounts` table works on
  SQLite and Postgres.
- `server.js` — mounts the Instagram router (additive only).
- `test-instagram.js` (new) — 15 backend tests, all passing.
- `.env.example` — Instagram variables added (placeholders only, no values).

Flutter (`app/`):
- `lib/features/instagram/` (new) — `instagram_api.dart`,
  `instagram_connect_screen.dart`, `instagram_media_screen.dart`,
  `instagram_embed_screen.dart`, `instagram_models.dart`,
  `instagram_deep_link.dart`, `instagram_share.dart`.
- `lib/main.dart` — Instagram routes + deep-link listener.
- `lib/screens/profile_screen.dart` — "Instagram" section with connection
  status.
- `android/app/src/main/AndroidManifest.xml` — intent filter for
  `privateinsta://instagram-connected`.
- `android/.../MainActivity.kt` — native share-sheet channel
  (`private_insta/share`).
- `pubspec.yaml` — two new free pub.dev packages: `app_links` (deep link),
  `webview_flutter` (embed preview). No workflow change needed: CI already
  runs `flutter pub get`.

Docs:
- `docs/instagram-setup.md` (new) — full Meta setup guide, testing
  checklist, troubleshooting.
- `README.md` — Instagram section + env-var table.
- `docs/instagram-release-note.md` — this file.

Verified before release: backend tests 15/15 pass; `flutter analyze`
0 errors, 0 warnings (42 info-only findings, same kind as before);
`flutter test` 17/17 pass; server starts and `/health` returns
`{"status":"ok","db":"sqlite","storage":"local"}`; without Meta credentials
the app shows "Instagram not configured" gracefully. No live Meta call has
been made and no Meta account or key exists yet.

## How to push this from your phone (Termux, one command at a time)

You need the clean source zip from Muse first (ask Muse for a fresh link —
the old links expire). Then in Termux, in the `~/private-insta` folder, run
each command ALONE, press Enter, and wait for the prompt to come back
before the next one:

```bash
curl -L -o ~/clean.zip "<paste the fresh zip link here>"
```

```bash
unzip -o ~/clean.zip
```

```bash
git status
```

(Expected: new/modified Instagram files listed.)

```bash
git add .
```

```bash
git commit -m "Add official Instagram integration (OAuth, media import, embed)"
```

```bash
git push origin main
```

(Username: `pradhamirabehera-ctrl`. Password: your GitHub Personal Access
Token with `repo` + `workflow` scopes — typing it shows nothing on screen,
that is normal. Never send the token in chat.)

## New APK build needed after the push

Pushing alone does NOT update the app on your phone. After the push,
GitHub Actions runs "Build APK" automatically (about 6 minutes). Then:
1. Open the run in the Actions tab.
2. Download the `private-insta-debug-apk` artifact (zip), extract it.
3. Tap `app-debug.apk` → **UPDATE** (it updates the app already installed).
4. The new app still talks to the same Railway backend
   (`https://private-insta-production.up.railway.app`) — no backend
   redeploy is needed for this release.

## What YOU still have to do on Meta's side (Muse cannot do this for you)

Follow `docs/instagram-setup.md` step by step. In short:
1. Create a free Meta Developer account at developers.facebook.com.
2. Create a **Business**-type app, add the **Instagram** product with
   "API setup with Instagram Login".
3. Copy the **Instagram App ID** and **Instagram App Secret** from the
   dashboard (the Instagram App ID — not the Meta App ID at the top).
   Never share these in chat.
4. Add this exact Valid OAuth Redirect URI in the Meta dashboard:
   `https://private-insta-production.up.railway.app/auth/instagram/callback`
5. In the Railway dashboard (project → service `private-insta` →
   Variables), set: `META_APP_ID`, `META_APP_SECRET`,
   `INSTAGRAM_REDIRECT_URI` (the same URL as step 4),
   `INSTAGRAM_API_VERSION=v27.0`,
   `BACKEND_URL=https://private-insta-production.up.railway.app`,
   `FRONTEND_DEEP_LINK=privateinsta://instagram-connected`.
   Railway redeploys automatically after you save variables.
6. In the Meta dashboard, add your own Instagram account (it must be a
   Business or Creator account) as a test user, and use it to test the
   "Connect Instagram" button in the app.
7. For real users (not just test users) you later need App Review +
   Business Verification — see `docs/instagram-setup.md` §7–§9.

Until steps 1–6 are done, the Instagram screens in the app will show
"Instagram not configured" — that is expected, not a bug.
