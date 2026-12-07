# Deploying the Private Insta backend

This guide deploys the Node.js/Express API in `backend/` to a free host so
the Flutter app on a real phone can reach it. The backend itself is never
hosted from this environment — you deploy it yourself, with the steps below.

**No accounts have been created and no credentials are stored in this repo.**
Every secret below is set in the host's dashboard, never committed.

## 0. What you need first

1. The repo pushed to GitHub (see the CI section in `README.md` — the
   GitHub Actions workflow builds the APK from there).
2. A long random `JWT_SECRET` — generate one, e.g.:
   ```bash
   node -e "console.log(require('crypto').randomBytes(32).toString('hex'))"
   ```
   Never reuse the `change-me-in-production` placeholder from
   `backend/.env.example`.
3. (Later, for real use — not required for a first deploy) a Postgres
   connection string (`DATABASE_URL`, e.g. Supabase free tier) and
   Cloudflare R2 credentials (`R2_*`). Without them the deployed backend
   uses SQLite + local uploads, which **do not survive restarts** on free
   hosts (see "Free-tier notes" under Render below).

## 1. Render — primary (free tier)

1. Go to [Render](https://dashboard.render.com) → **New → Web Service** →
   **Build and deploy from a Git repository** → select the repo.
2. Settings:
   | Field | Value |
   |---|---|
   | Root Directory | `backend` |
   | Environment | `Node` |
   | Build Command | `npm install` |
   | Start Command | `npm start` |
   | Instance Type | Free |
3. Under **Environment → Environment Variables**, add:
   | Variable | Value |
   |---|---|
   | `JWT_SECRET` | your long random secret from step 0 |
   | `PORT` | Render sets this automatically — the app reads `process.env.PORT`, so you do not need to set it |
   | `DATABASE_URL` | (later) your Postgres connection string, e.g. Supabase |
   | `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_BUCKET`, `R2_PUBLIC_URL` | (later) Cloudflare R2 — see `README.md` |
   | `AGORA_APP_ID`, `AGORA_APP_CERTIFICATE` | (later, optional) only after creating a free Agora account — see "Live streaming" below |
4. Click **Create Web Service**. The first deploy takes a few minutes.
   Your service URL will be `https://<your-service>.onrender.com`.
5. Verify it:
   ```bash
   curl https://<your-service>.onrender.com/health
   # {"status":"ok","db":"sqlite","storage":"local"}   (before DATABASE_URL/R2 are set)
   # {"status":"ok","db":"postgres","storage":"r2"}   (after they are set)
   ```

**Free-tier notes (Render):**
- The free instance spins down after ~15 minutes of inactivity and takes
  ~30–60s to wake on the next request. The first load being slow is normal.
- Free instances have limited hours/month and **no persistent disk**: the
  SQLite file (`backend/data/`) and local `uploads/` disappear on redeploy
  or restart. For any real use, set `DATABASE_URL` and the `R2_*` variables
  so data survives restarts.
- The demo accounts (`demo/demo1234`, `alice/alice1234`) are seeded on
  first start. Change or remove them before exposing a deployment.

## 2. Railway — alternative

1. [Railway](https://railway.app) → **New Project → Deploy from GitHub
   repo** → select the repo.
2. Set the service's **Root Directory** to `backend` (or add a
   `railway.json`).
3. Add variables: `JWT_SECRET`, plus `DATABASE_URL` / `R2_*` when ready.
   Railway can provision a Postgres add-on in one click — use its
   connection string as `DATABASE_URL`.
4. Deploy. Railway gives you a public domain (`*.up.railway.app`).
5. Verify with `curl https://<your-domain>/health` as above.

## 3. Fly.io — alternative

1. Install the Fly CLI (`flyctl`), then inside `backend/`:
   ```bash
   fly launch        # creates fly.toml; choose an app name, no Postgres yet
   ```
2. Set secrets (never commit them):
   ```bash
   fly secrets set JWT_SECRET=<your-long-random-secret>
   # Later:
   fly secrets set DATABASE_URL=<postgres-url> R2_ACCOUNT_ID=... R2_ACCESS_KEY_ID=... \
     R2_SECRET_ACCESS_KEY=... R2_BUCKET=... R2_PUBLIC_URL=...
   ```
   Fly Postgres is available via `fly postgres create` + `fly postgres attach`.
3. `fly deploy`, then verify `curl https://<your-app>.fly.dev/health`.
   Note: Fly's free allowance is small — check the current free-tier terms
   before relying on it.

## 4. Pointing the Flutter app at the deployed backend

The API URL is baked in at **build time** with `--dart-define`:

```bash
# Local emulator (default — no define needed)
flutter run                                   # API_URL defaults to http://10.0.2.2:3000

# Against a deployed backend (Render example)
flutter run --dart-define API_URL=https://<your-service>.onrender.com
flutter build apk --debug --dart-define API_URL=https://<your-service>.onrender.com

# Physical Android device against a local backend: use your machine's LAN IP
flutter run --dart-define API_URL=http://192.168.1.10:3000
```

For CI builds against a deployed backend, set a repository variable
`API_URL` in GitHub (Settings → Secrets and variables → Actions →
Variables — it is a public URL, not a secret). The workflow in
`.github/workflows/build-apk.yml` passes it through as
`--dart-define API_URL=$API_URL` when it is set, and builds with the
emulator default when it is not.

## 5. Live streaming — going beyond local preview

Live viewer counts and live comments already work against the local
backend (see `backend/src/live-shop.js`). Real video broadcast does not:
it needs an Agora account (free tier) or a WebRTC setup.

To enable Agora later:
1. Create a free account at [Agora](https://www.agora.io/) and a project;
   note its **App ID** and **App Certificate**.
2. Set `AGORA_APP_ID` and `AGORA_APP_CERTIFICATE` as environment
   variables on your host (Render/Railway/Fly.io) or in `backend/.env`
   locally. The server reports `mode: "agora"` on `POST /live/start`
   when both are set.
3. Server-side token generation is **already implemented** in
   `backend/src/agora.js` — a pure-Node implementation of the Agora RTC
   AccessToken ("006") algorithm (HMAC-SHA256, no Agora SDK dependency).
   When both env vars are set, `POST /live/start` returns a short-lived
   publisher token and `GET /live/:id/token` returns a token for the
   caller (publisher for the broadcaster, subscriber for viewers); the
   server reports `mode: "agora"`. The token builder is self-tested
   (`node src/agora.js`) but has **not** yet been validated against a
   live Agora account — no Agora credentials exist for this project, so
   test the first real join after creating the account. The Flutter
   live room is still a placeholder stage — swap it for an Agora video
   view (e.g. `agora_rtc_engine`) before going live with real video.
   Do not put the App Certificate in the app — it must stay server-side.

## 6. Troubleshooting a deploy

| Symptom | Likely cause / fix |
|---|---|
| `/health` returns 502 / service won't start | Check the deploy logs: usually `npm install` failed or `PORT` is not being read. The app reads `process.env.PORT` — do not hard-code 3000 in the host settings. |
| First request is very slow, then fine | Free-tier spin-down (Render). Normal — see §1. |
| Posts/images disappear after a redeploy | Local SQLite/uploads on a host with no persistent disk. Set `DATABASE_URL` + `R2_*`. |
| App shows "Could not load" / connection errors | The APK was built with the wrong `API_URL`. Rebuild with `--dart-define API_URL=<deployed URL>` and confirm the URL with `curl <url>/health`. |
| Login works locally but not on the deploy | `JWT_SECRET` differs between environments, or was not set on the host — tokens signed with one secret cannot be verified with another. Set the same secret on the host and restart. |
