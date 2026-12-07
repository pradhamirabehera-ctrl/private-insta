# Gmail OTP Login + Google Sign-In — Setup Guide

This guide sets up **two new ways to log in** to Private Insta, in
addition to the existing username + password login:

1. **Gmail OTP login** — type your Gmail address, get a 6-digit code
   (OTP) by email, type the code, you're in. No password needed.
2. **Google Sign-In** — tap "Continue with Google", pick your Google
   account, you're in with one tap. No OTP, no password.

> **Status: docs only, no live connection yet.** No Google account,
> App Password, or OAuth client exists for this project, and no
> Google/Gmail API has been called from this project. You create the
> credentials yourself by following this guide; the code (backend
> endpoints + Flutter login screens) is already in the repo and waits
> for your credentials.

## What this adds — and does NOT change

**It adds:**
- A **"Gmail OTP"** option on the login screen: email → OTP → login.
- A **"Continue with Google"** button on the login screen: one-tap
  Google login.
- If the email is new, a Private Insta account is created
  automatically for it (username is derived from the email; you can
  change it later in Edit Profile). If the email already belongs to
  an account, you are logged into that account.

**It does NOT change:**
- The existing **username + password login still works exactly as
  before** — demo / demo1234 and alice / alice1234 are unaffected.
- **No password is ever asked for or stored for OTP or Google
  login.** OTP accounts and Google accounts have no Private Insta
  password at all.
- **No Google password is ever seen by Private Insta.** Google
  Sign-In happens on Google's own account screen; Private Insta only
  receives a signed ID token from Google and verifies it on the
  server.

**What you must set up yourself (nothing here is automatic):**
- **Part A (OTP):** a Gmail **App Password** from your own Google
  account — Google only gives this to you, nobody else can create it
  for you.
- **Part B (Google Sign-In):** a **Google Cloud project + OAuth
  client** — again, created in your own Google account.

---

## How it fits together (architecture)

```
Phone (Flutter app)                    Your backend (Railway)              Google
┌──────────────────────┐   OTP:        ┌───────────────────────┐   OTP email
│ Login screen         │   POST        │ POST /auth/otp/request│ ───────────►
│  • Username/password │   /auth/otp/  │  → 6-digit OTP,       │   Gmail SMTP
│  • Gmail OTP         │   request     │  hashed, 10-min       │   (smtp.gmail.com)
│  • Continue with     │ ──────────►   │  expiry, single-use   │
│    Google            │               │                       │
│                      │   OTP:        │ POST /auth/otp/verify│
│  OTP screen          │   POST        │  → checks OTP,        │
│  (6-digit code)      │   /auth/otp/  │  returns JWT          │
│                      │   verify      │                       │
│                      │ ──────────►   │ POST /auth/google     │ ───────────►
│  Google account      │   Google:     │  → verifies the       │   Google token
│  picker (Google's    │   POST        │  ID token with        │   verification
│  own screen)         │   /auth/google│  Google, returns JWT  │
└──────────────────────┘               └───────────────────────┘
```

- **Backend endpoints** (in `backend/`, same Express app):
  | Method | Path | What it does |
  |---|---|---|
  | POST | `/auth/otp/request` | `{ email }` → generates a 6-digit OTP and emails it. Without Gmail credentials configured, returns `503 {"error":"otp_not_configured"}` |
  | POST | `/auth/otp/verify` | `{ email, otp }` → checks the OTP (hashed, single-use, 10-min expiry), logs the user in or creates the account, returns `{ user, token }` (JWT, same as password login) |
  | POST | `/auth/google` | `{ idToken }` → verifies the Google ID token server-side (checks it was issued by Google and that its audience matches `GOOGLE_CLIENT_ID`), logs the user in or creates the account, returns `{ user, token }` |
- **OTP rules:** 6 digits, expires after **10 minutes**, **single-use**
  (a used OTP can never be used again), **1 OTP per minute per
  email**, **5 wrong attempts** lock that email's OTP for a while.
  The OTP is stored **hashed** — never in plain text, never in logs.
- **Google Sign-In rules:** the app sends only the ID token to the
  backend. The backend verifies it with Google before trusting it.
  The token's audience (`aud`) must match `GOOGLE_CLIENT_ID`, or
  login is rejected.
- **Mail sending:** the backend uses **Nodemailer + Gmail SMTP**
  (`smtp.gmail.com`) with your `GMAIL_USER` + `GMAIL_APP_PASSWORD`.
  Gmail's free limit is roughly **500 emails/day** per account — far
  more than OTP login needs.

---

# PART A — Gmail OTP login

You need: your own Gmail account, and a phone or computer browser.
Time: about 5 minutes.

## A1 — Turn on 2-Step Verification (required first)

An App Password only exists for Google accounts with 2-Step
Verification turned on. Without it, the "App passwords" option does
not appear at all.

1. Open **https://myaccount.google.com/security** in your browser and
   sign in with the Gmail account that will **send** the OTP emails.
   (This can be your own Gmail — e.g. the same one you use for
   GitHub. It does **not** have to be a special account.)
2. Find **2-Step Verification** and tap it.
3. If it is **Off**, tap **Turn on** and follow the steps (Google will
   verify your phone number, usually by SMS code). If it is already
   **On**, skip to A2.

## A2 — Create an App Password (16 digits)

> ⚠️ **This password is the key to your Gmail account's mail
> sending. Treat it like a password: never paste it in chat, never
> screenshot it, never put it in GitHub or any file that gets
> committed.**

1. On the same Security page (**myaccount.google.com/security**), tap
   **2-Step Verification** → scroll down → **App passwords**.
   (Direct link: **https://myaccount.google.com/apppasswords** —
   it redirects to sign-in if you are not signed in.)
2. You may be asked to sign in again — that is normal.
3. Under **"Select app"** choose **Mail**. Under **"Select device"**
   choose anything (e.g. **Other** → type `Private Insta`).
4. Tap **Generate**. Google shows a **16-character password** in four
   groups of four, e.g. `abcd efgh ijkl mnop`.
5. **Copy it immediately.** Google shows it **only once** — if you
   close the page, you must generate a new one.
6. When you paste it into an env var (A3/A4), **remove the spaces**:
   `abcdefghijklmnop`. Spaces in the password are the most common
   reason OTP emails fail to send.

## A3 — Set the variables on Railway (the live backend)

1. Open https://railway.app → your project
   (`respectful-gentleness`) → service **private-insta**.
2. Go to the **Variables** tab → **New Variable** (or Raw Editor).
3. Add these two, one by one:

   | Variable | Value |
   |---|---|
   | `GMAIL_USER` | Your full Gmail address that sends the OTPs (e.g. `pradhamirabehera@gmail.com`) |
   | `GMAIL_APP_PASSWORD` | The 16-digit App Password from A2, **with spaces removed** |

4. Railway redeploys the service automatically when variables change.
   Wait for the deploy to show **Active**, then check
   `https://private-insta-production.up.railway.app/health`.

## A4 — Locally (for development only)

1. In `backend/`, copy `.env.example` to `.env` if you haven't
   already: `cp .env.example .env`.
2. Add the same two lines to `backend/.env`:

   ```
   GMAIL_USER=your_gmail_address@gmail.com
   GMAIL_APP_PASSWORD=your16digitapppassword
   ```

3. Restart the backend (`npm start`).
4. **Never commit `.env`.** It is already in `.gitignore`. Never
   paste the App Password into chat or GitHub.

## A5 — Test OTP login

1. Open Private Insta → login screen → **Gmail OTP** (or "Login with
   Gmail OTP").
2. Type your Gmail address → tap **Send OTP**.
3. **Expected:** "OTP sent" appears, and the email arrives within a
   minute or two. **Check the Spam folder too** — the first OTP email
   often lands in spam; mark it "Not spam" so later ones arrive in
   the inbox.
4. Type the 6-digit code → tap **Verify**.
5. **Expected:** you are logged in and land on the feed. If the email
   was new, a new account was created for it.

## A6 — If the App Password leaks, revoke it

- If you ever pasted the App Password in chat, a screenshot, or
  GitHub: go back to **myaccount.google.com/apppasswords**, tap
  **Revoke** next to `Private Insta`, generate a **new** App
  Password, and update the Railway variable (A3) immediately. The old
  one stops working the moment you revoke it.
- An App Password only lets an app **send mail as you** — it is not
  your Google account password, and it cannot be used to sign in to
  your Google account. Still, revoke a leaked one at once.

---

# PART B — Google Sign-In ("Continue with Google")

You need: the same Google account, and a phone or computer browser.
Time: about 10–15 minutes. The steps are all in Google's own
consoles — Private Insta never sees your Google credentials.

## B1 — Create a Google Cloud project

1. Open **https://console.cloud.google.com** in your browser and sign
   in with your Google account.
2. Tap the project picker (top bar) → **New Project**.
3. Project name: e.g. **Private Insta**. Tap **Create**. Wait for the
   project to be created and selected (the top bar shows its name).

## B2 — Set up the OAuth consent screen

Google shows users this screen the first time they sign in ("Private
Insta wants to access your Google account").

1. In the Cloud Console, go to **APIs & Services → OAuth consent
   screen** (left menu).
2. User type: choose **External** (your app is not a Google Workspace
   organisation). Tap **Create**.
3. Fill in:
   - **App name:** `Private Insta`
   - **User support email:** your Gmail address
   - **Developer contact information:** your Gmail address
   - Leave the rest empty for now (app logo, homepage, privacy
     policy links are only needed for full verification later).
4. Tap **Save and Continue** through Scopes and Test users (no scopes
   and no test users needed for basic sign-in). On the summary page,
   tap **Back to Dashboard**.
5. **Testing mode is fine for now.** While the app is in "Testing"
   mode, only Google accounts you add under **Test users** can sign
   in. Add your own Gmail under **OAuth consent screen → Test users**
   so you can test immediately. (Publishing the app for everyone
   needs Google verification — only do that when you are ready for
   real users.)

## B3 — Create the Android OAuth client ID (+ SHA-1 fingerprint)

Google identifies your app by its **package name + SHA-1
fingerprint** of the signing key. If either is wrong, sign-in fails.

1. In the Cloud Console, go to **APIs & Services → Credentials**.
2. Tap **+ Create Credentials → OAuth client ID**.
3. Application type: choose **Android**.
4. Fill in:
   - **Name:** e.g. `Private Insta Android`
   - **Package name:** exactly `com.privateinsta.app`
   - **SHA-1 certificate fingerprint:** see below — paste the SHA-1
     of the key that signed the APK you are testing.
5. Tap **Create**. Copy the **Client ID** that appears (it looks like
   `123456789012-abcdefghijklmnopqrstuvwxyz123456.apps.googleusercontent.com`).
   Keep it — you need it in B5.

### Getting the SHA-1 (debug keystore, on your computer)

On the machine where you build the APK, run:

```bash
keytool -list -v -keystore ~/.android/debug.keystore \
  -alias androiddebugkey -storepass android -keypass android
```

(On Windows, the keystore is at
`%USERPROFILE%\.android\debug.keystore`.)

Copy the **SHA1** line (20 pairs of hex characters, e.g.
`AA:BB:CC:...`). Paste it into the OAuth client form.

> ⚠️ **Which key signed your APK matters.**
> - A **debug APK built on your own machine** uses that machine's
>   debug keystore — register **that** SHA-1.
> - A **debug APK built by GitHub Actions** is signed with a fresh
>   debug keystore generated on the CI machine, so **its SHA-1 is
>   different every run** — Google Sign-In will fail on CI-built
>   debug APKs unless you register that run's SHA-1. For testing
>   Google Sign-In, **use a debug APK built on your own machine**
>   (whose SHA-1 you registered), or build a signed release APK (see
>   below).
> - A **release APK** uses your release keystore — its SHA-1 is
>   different again. Create a **second OAuth client** (or add the
>   fingerprint) with the release keystore's SHA-1 before shipping a
>   release build. (Release keystore setup: see the commented-out
>   release job in `.github/workflows/build-apk.yml`.)

## B4 — Download `google-services.json` and place it in the app

The Flutter app needs this file so Google's sign-in library knows
which project and client to use. **It contains your OAuth client ID
— never commit it to GitHub.**

1. Open **https://console.firebase.google.com** (Firebase uses the
   same Google Cloud project) and select your **Private Insta**
   project. (If Firebase asks you to "Add Firebase to your Google
   Cloud project", accept it — it does not change anything else.)
2. **Project settings** (gear icon) → **Your apps** → **Add app →
   Android**.
3. Android package name: exactly `com.privateinsta.app`. SHA-1: the
   same SHA-1 from B3. Tap **Register app**.
4. Tap **Download google-services.json**.
5. Place the file at:

   ```
   app/android/app/google-services.json
   ```

   (Same folder as the `src/` folder of the Android app — **not**
   inside `src/`, not at the project root.)
6. **Check `.gitignore` before you push.** At the time of writing,
   the repo's `.gitignore` does **not** yet exclude this file. Add
   this line to the root `.gitignore` before pushing anything:

   ```
   app/android/app/google-services.json
   ```

   If you push without it, the file goes to GitHub and anyone can
   see your client ID. (A leaked client ID alone cannot sign in as
   you, but it lets others impersonate your app's sign-in screen —
   revoke and recreate the OAuth client if it leaks.)

## B5 — Set `GOOGLE_CLIENT_ID` on Railway

1. In the Cloud Console, go to **APIs & Services → Credentials** and
   find your OAuth client (the Android one from B3).
2. Copy its **Client ID**.
3. On Railway (same as A3: project → service **private-insta** →
   **Variables**), add:

   | Variable | Value |
   |---|---|
   | `GOOGLE_CLIENT_ID` | The OAuth Client ID from B3 (the `....apps.googleusercontent.com` string) |

4. Wait for the redeploy to show **Active**.
5. Locally, add the same line to `backend/.env` (never commit it).

## B6 — Test Google Sign-In

1. Install an APK that was built **with** `google-services.json` in
   place (B4) **and** signed with the key whose SHA-1 you registered
   (B3) — see the warning in B3 about CI-built debug APKs.
2. Open Private Insta → login screen → **Continue with Google**.
3. **Expected:** Google's account picker appears. Pick your Google
   account (add it under Test users in B2 first if the consent
   screen is still in Testing mode).
4. **Expected:** you are logged in and land on the feed — no OTP, no
   password. If the email was new, a new account was created for it.

---

## Environment variables (all three)

| Variable | Value | Notes |
|---|---|---|
| `GMAIL_USER` | Your full Gmail address | The account that **sends** OTP emails |
| `GMAIL_APP_PASSWORD` | 16-digit App Password, spaces removed | Secret. Server-side only, never in git/chat/screenshots |
| `GOOGLE_CLIENT_ID` | OAuth Client ID (`....apps.googleusercontent.com`) | From B3/B5. The backend rejects Google tokens whose audience doesn't match this |

Set them on Railway (service → Variables) for the live backend, and
in `backend/.env` for local development. The backend reads them from
the environment — **no real values belong in `.env.example` or in
git.**

---

## Testing checklist

Work through these in order. Tick each one off only when you have
seen it work with your own eyes.

### (a) No env vars set — graceful "not configured" state

- [ ] Remove (or never set) `GMAIL_USER` / `GMAIL_APP_PASSWORD` on
      the backend and restart it.
- [ ] Open Private Insta → login screen → **Gmail OTP**.
- [ ] Type an email → tap **Send OTP**.
- [ ] **Expected:** a clear message such as "OTP login is not set up
      yet" — **not** a crash, a blank screen, or a confusing error.
- [ ] `POST /auth/otp/request` without credentials returns a clean
      error (e.g. `503 {"error":"otp_not_configured"}`).

### (b) OTP request — email arrives (inbox + spam)

- [ ] Set `GMAIL_USER` / `GMAIL_APP_PASSWORD` (A3) and redeploy.
- [ ] Request an OTP for your own Gmail.
- [ ] **Expected:** the email arrives within 1–2 minutes. **Check
      Spam** — the first OTP often lands there; mark it "Not spam".
- [ ] **Expected:** the email contains a 6-digit code and nothing
      else sensitive (no password, no link that logs you in by
      itself).

### (c) Wrong OTP — error

- [ ] Request an OTP, then type a **wrong** 6-digit code.
- [ ] **Expected:** a clear "Incorrect code" error, and you stay on
      the OTP screen. No login happens.
- [ ] **Expected:** after 5 wrong attempts, further attempts are
      blocked for a while (rate limit).

### (d) Expired OTP (10 min) — error

- [ ] Request an OTP, then **wait more than 10 minutes** before
      typing it (or request a new OTP, which replaces the old one).
- [ ] **Expected:** "This code has expired — request a new one".
- [ ] **Expected:** requesting a new OTP works, and only the newest
      code is valid.

### (e) Correct OTP — login + new account is created

- [ ] Request an OTP for a Gmail address that has **no** Private
      Insta account yet.
- [ ] Type the correct code.
- [ ] **Expected:** you are logged in, land on the feed, and a new
      account exists for that email (check Profile — the username is
      derived from the email and can be changed in Edit Profile).
- [ ] **Expected:** logging out and logging in again with the same
      email + a fresh OTP logs into the **same** account (no
      duplicate account is created).

### (f) Same OTP twice — rejected (single-use)

- [ ] Log in with a correct OTP, log out, then try the **same** OTP
      again for the same email.
- [ ] **Expected:** rejected — "This code has already been used" (or
      similar). Every OTP works **once only**. Request a new OTP to
      log in again.

### (g) Google button without setup — clear message, no crash

- [ ] Remove (or never set) `GOOGLE_CLIENT_ID` and make sure
      `google-services.json` is **not** in the app build.
- [ ] Open Private Insta → login screen → tap **Continue with
      Google**.
- [ ] **Expected:** a clear message such as "Google Sign-In is not
      set up yet" — **not** a crash, a freeze, or a blank screen.

### (h) Google setup complete — one-tap login

- [ ] Complete B1–B5 (project, consent screen, OAuth client with the
      right SHA-1, `google-services.json` in place,
      `GOOGLE_CLIENT_ID` on Railway).
- [ ] Install the APK built with that `google-services.json` and
      signed with the registered key (see the B3 warning about
      CI-built debug APKs).
- [ ] Tap **Continue with Google** → pick your Google account.
- [ ] **Expected:** you are logged in immediately, no OTP, no
      password — and the account's email matches the Google account
      you picked.

---

## Troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| OTP email never arrives (not even in Spam) | `GMAIL_USER` / `GMAIL_APP_PASSWORD` wrong or not set on Railway (§A3), or the backend wasn't redeployed after setting them. Check the Railway deploy logs for a mail error. Also check Gmail's sending limit (~500/day) isn't hit |
| OTP email is in Spam | Gmail doesn't trust the sender yet. Open it, tap **"Report not spam"** / "Not spam". Later OTPs should land in the inbox. Using your own long-standing Gmail as the sender helps |
| "Username and password not accepted" in backend logs | The **App Password has spaces** in it (§A2 step 6) — remove all spaces. Or you used your **normal Google password** instead of the App Password — only the 16-digit App Password works for SMTP |
| "App passwords" option does not appear | **2-Step Verification is Off** (§A1). Turn it on first — Google only shows App passwords after that. If it still doesn't appear, sign out and sign in again, or open https://myaccount.google.com/apppasswords directly |
| "OTP login is not set up yet" / 503 `otp_not_configured` | `GMAIL_USER` / `GMAIL_APP_PASSWORD` are not set on the backend (§A3/A4), or the backend wasn't restarted/redeployed after setting them |
| "This code has expired" straight away | The OTP is older than 10 minutes, or a newer OTP was requested (only the newest is valid). Request a fresh OTP |
| "Incorrect code" even though the code looks right | You typed the code from an **older** email — Gmail sometimes shows an old OTP email first. Use the code from the **newest** email. Also check you typed the email address correctly when requesting it |
| Too many OTP requests blocked | Rate limit: 1 OTP per minute per email, 5 wrong attempts lock the email for a while. Wait a few minutes and try once, carefully |
| `google-services.json` missing / build error about it | The file is not at `app/android/app/google-services.json` (§B4). It must be in the app **before** `flutter build apk` runs — the CI build cannot download it for you |
| Google Sign-In fails immediately ("Something went wrong", error 10) | **SHA-1 mismatch** (§B3): the APK was signed with a key whose SHA-1 is not registered on the OAuth client. Re-check with `keytool`, add the right SHA-1 in the Cloud Console, and rebuild. Error 10 (`DEVELOPER_ERROR`) is almost always this |
| Google Sign-In fails on a CI-built debug APK but works locally | **Expected** (§B3 warning): CI generates a fresh debug keystore every run, so its SHA-1 is never the registered one. Test Google Sign-In with a debug APK built on your own machine, or use a signed release APK |
| Backend rejects the Google token ("Invalid audience" / `aud` error) | **`GOOGLE_CLIENT_ID` mismatch** (§B5): the value on Railway does not match the OAuth client the app used. Copy the Client ID again from Cloud Console → Credentials and update the Railway variable, then redeploy |
| Google account picker shows "This app isn't verified" | The OAuth consent screen is in Testing mode and the account isn't a test user (§B2 step 5), or the app hasn't been verified by Google. Add the account under **Test users** to continue testing; full verification is only needed for public launch |
| OTP login works but password login broke | It shouldn't — the two are independent. If password login fails, check the backend is running and `JWT_SECRET` is set; OTP code does not touch the password flow |

---

## Security notes — read before you ship

- **Never share the App Password or the Client ID as if they were
  harmless.** The App Password can send mail as you; the Client ID
  identifies your app to Google. Neither belongs in chat, screenshots,
  GitHub, or any committed file. `google-services.json` is covered by
  the `.gitignore` line in B4 — verify it is there **before** pushing.
- **Never ask for or store Google passwords.** Google Sign-In happens
  on Google's own screen; Private Insta never sees a Google password.
  If you ever see a screen asking for a Google password inside
  Private Insta, that is a bug — stop and report it.
- **OTPs are hashed, single-use, and short-lived** (10 minutes).
  They are never logged, never returned by the API, and never put in
  URLs. A used or expired OTP is dead — there is no way to reuse it.
- **Google ID tokens are verified server-side** (issuer + audience),
  never trusted from the client alone. The app sends the token; the
  backend checks it with Google before creating a session.
- **HTTPS only in production.** OTP emails and Google tokens travel
  over HTTPS between the app and the Railway backend; SMTP to Gmail
  uses TLS.
- **Rotate credentials if they ever leak.** App Password: revoke at
  myaccount.google.com/apppasswords and generate a new one (§A6).
  OAuth client: delete it in Cloud Console → Credentials and create a
  new one, then update `GOOGLE_CLIENT_ID` and `google-services.json`.
- **Demo accounts stay password-only.** `demo/demo1234` and
  `alice/alice1234` are local-development accounts; OTP and Google
  login create/attach to email-based accounts and do not affect them.
  Remove or change the demo accounts before exposing a deployment.

## Docs

- [`README.md`](../README.md) — project overview, features, env vars.
- [`deploy.md`](deploy.md) — backend deployment (Render/Railway/Fly.io)
  and pointing the app at the deployed backend.
- [`instagram-setup.md`](instagram-setup.md) — official Instagram
  integration: Meta app setup, OAuth, scopes, App Review.
- [`../backend/README.md`](../backend/README.md) — API endpoint reference.
