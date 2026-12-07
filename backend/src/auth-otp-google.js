// Gmail OTP login + Google Sign-In (server-side verification).
// Agent: backend auth (OTP + Google).
//
// ADDITIVE ONLY: this file is new. The coordinator mounts it with:
//
//   const { createOtpGoogleRouter, ensureOtpTables } = require('./src/auth-otp-google');
//   // ... after db.init() in main():
//   await ensureOtpTables();
//   app.use(createOtpGoogleRouter({ db, signToken, publicUser }));
//
// That exposes:
//   POST /auth/otp/request   (public, { email })       -> { ok: true } (OTP emailed)
//   POST /auth/otp/verify    (public, { email, otp })  -> { user, token } (login)
//   POST /auth/google        (public, { idToken })     -> { user, token } (login)
//
// OTP login (passwordless, Gmail):
//   - A random 6-digit OTP is generated with crypto.randomInt (never
//     Math.random) and is valid for 10 minutes. Only its SHA-256 hash is
//     stored in the email_otps table — the plain OTP is never stored or
//     logged, and it is single-use (marked used=1 after a successful
//     verify). Wrong guesses are counted (max 5 per OTP) and all failures
//     return the same generic error so an attacker learns nothing.
//   - Rate limits (in-memory, single instance — like the JWT revocation
//     set in src/auth.js): max 1 OTP per email per 60s, max 5 OTP requests
//     per email per hour. The global /auth rate limit in server.js also
//     applies (30 auth requests per 15 min per IP).
//   - Mail is sent with Nodemailer over Gmail SMTP (smtp.gmail.com:465,
//     secure). Needs GMAIL_USER + GMAIL_APP_PASSWORD (a Google App
//     Password — the user creates it in their own Google account with
//     2-Step Verification; it is never in code, never in git, never in
//     chat). Without them the endpoint answers 503 email_not_configured.
//   - The response is { ok: true } whether or not the email already has
//     an account — no account enumeration.
//   - On verify success the user is found-or-created by email (new users
//     get a username derived from the email local-part and a bcrypt hash
//     of a random secret as password_hash, so password login can never be
//     used for them). The response is exactly like POST /auth/login:
//     { user, token } with the same JWT helper.
//
// Google Sign-In (one tap, no OTP):
//   - The Flutter app signs the user in with Google and sends the ID
//     token to POST /auth/google. The server verifies it against
//     https://oauth2.googleapis.com/tokeninfo (no new auth library):
//     email_verified must be 'true', exp must be in the future, iss must
//     be accounts.google.com (with or without https://), and aud must
//     equal GOOGLE_CLIENT_ID. Without GOOGLE_CLIENT_ID the endpoint
//     answers 503 google_not_configured. All verification failures return
//     the same generic 401 invalid_google_token.
//   - The user is then found-or-created by email exactly like OTP login.
//   - No google_sub / auth_provider column is added: the codebase has no
//     users-table migration for those fields and email is the stable
//     link between Google and Private Insta accounts.
//
// Env (see backend/.env.example):
//   GMAIL_USER, GMAIL_APP_PASSWORD, GOOGLE_CLIENT_ID.
// No live Google/Gmail connection is made by this code unless those env
// vars are set AND a request arrives. Tests mock the mailer and fetch.
const express = require('express');
const crypto = require('crypto');
const bcrypt = require('bcryptjs');

// Nodemailer is a production dependency (see package.json). If it is ever
// missing (e.g. a partial install), the OTP endpoints degrade to
// 503 email_not_configured instead of crashing the server at require time.
let nodemailer = null;
try {
  nodemailer = require('nodemailer');
} catch {
  nodemailer = null;
}

const OTP_LENGTH = 6;
const OTP_TTL_MS = 10 * 60 * 1000; // OTP valid for 10 minutes.
const OTP_MIN_INTERVAL_MS = 60 * 1000; // max 1 OTP per email per 60s.
const OTP_MAX_PER_HOUR = 5; // max 5 OTP requests per email per hour.
const OTP_MAX_ATTEMPTS = 5; // max 5 wrong guesses per OTP.
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;
const GOOGLE_TOKENINFO_URL = 'https://oauth2.googleapis.com/tokeninfo';
const GOOGLE_ISSUERS = ['https://accounts.google.com', 'accounts.google.com'];
const FETCH_TIMEOUT_MS = 10 * 1000;

/** Read config from env on every call so tests can set env after require. */
function config() {
  return {
    gmailUser: (process.env.GMAIL_USER || '').trim(),
    gmailAppPassword: (process.env.GMAIL_APP_PASSWORD || '').trim(),
    googleClientId: (process.env.GOOGLE_CLIENT_ID || '').trim(),
  };
}

function normalizeEmail(raw) {
  return String(raw || '').trim().toLowerCase();
}
function isValidEmail(email) {
  return typeof email === 'string' && email.length <= 254 && EMAIL_RE.test(email);
}

/** 6-digit OTP, crypto-secure. Returns a zero-padded string. */
function generateOtp() {
  return String(crypto.randomInt(0, 1000000)).padStart(OTP_LENGTH, '0');
}
/** SHA-256 hex of the OTP — the only form ever stored. */
function hashOtp(otp) {
  return crypto.createHash('sha256').update(String(otp)).digest('hex');
}
/** Timing-safe comparison of a candidate OTP against a stored hash. */
function otpMatches(candidate, storedHash) {
  const candidateHash = hashOtp(candidate);
  const a = Buffer.from(candidateHash, 'utf8');
  const b = Buffer.from(String(storedHash || ''), 'utf8');
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

// --- OTP request rate limiting (in-memory, per email) -----------------------
const otpRequestLog = new Map(); // email -> { lastAt, windowStart, count }
function checkOtpRateLimit(email) {
  const now = Date.now();
  // Opportunistic prune so the map cannot grow without bound.
  if (otpRequestLog.size > 1000) {
    for (const [key, entry] of otpRequestLog) {
      if (now - entry.windowStart > 60 * 60 * 1000) otpRequestLog.delete(key);
    }
  }
  const entry = otpRequestLog.get(email);
  if (entry) {
    if (now - entry.lastAt < OTP_MIN_INTERVAL_MS) return false;
    if (now - entry.windowStart < 60 * 60 * 1000 && entry.count >= OTP_MAX_PER_HOUR) return false;
    if (now - entry.windowStart >= 60 * 60 * 1000) {
      entry.windowStart = now;
      entry.count = 0;
    }
    entry.lastAt = now;
    entry.count += 1;
  } else {
    otpRequestLog.set(email, { lastAt: now, windowStart: now, count: 1 });
  }
  return true;
}

// --- Mail -------------------------------------------------------------------
function buildTransport() {
  const cfg = config();
  if (!nodemailer || !cfg.gmailUser || !cfg.gmailAppPassword) return null;
  return nodemailer.createTransport({
    host: 'smtp.gmail.com',
    port: 465,
    secure: true,
    auth: { user: cfg.gmailUser, pass: cfg.gmailAppPassword },
  });
}

function otpEmailContent(otp) {
  const text = [
    'Your Private Insta login code is:',
    '',
    `    ${otp}`,
    '',
    'This code is valid for 10 minutes. Never share it with anyone —',
    'Private Insta will never ask you for it.',
    'If you did not request this code, you can safely ignore this email.',
  ].join('\n');
  const html = [
    '<p>Your Private Insta login code is:</p>',
    `<p style="font-size: 32px; font-weight: bold; letter-spacing: 6px;">${otp}</p>`,
    '<p>This code is valid for 10 minutes. Never share it with anyone &mdash;',
    'Private Insta will never ask you for it.</p>',
    '<p>If you did not request this code, you can safely ignore this email.</p>',
  ].join('\n');
  return { text, html };
}

// --- Users: find-or-create by email -----------------------------------------
/** Username from the email local-part: letters/digits/_/. only, 3-30 chars. */
function usernameFromEmail(email) {
  const local = email.split('@')[0] || '';
  let base = local.toLowerCase().replace(/[^a-z0-9._]/g, '').replace(/^\.+|\.+$/g, '').slice(0, 24);
  if (base.length < 3) base = `${base}user`.slice(0, 24);
  if (!base) base = 'user';
  return base;
}

async function findOrCreateUserByEmail(db, email) {
  const existing = await db.get('SELECT * FROM users WHERE email = ?', [email]);
  if (existing) return existing;
  const base = usernameFromEmail(email);
  let username = base;
  for (let i = 1; i <= 20; i += 1) {
    const taken = await db.get('SELECT id FROM users WHERE username = ?', [username]);
    if (!taken) break;
    username = `${base}-${i}`.slice(0, 30);
  }
  if (await db.get('SELECT id FROM users WHERE username = ?', [username])) {
    username = `${base}-${crypto.randomBytes(3).toString('hex')}`.slice(0, 30);
  }
  // Random secret as the password hash: these accounts can only ever log
  // in via OTP or Google, never with a password.
  const randomSecret = crypto.randomBytes(32).toString('hex');
  const passwordHash = await bcrypt.hash(randomSecret, 10);
  const r = await db.run(
    'INSERT INTO users (username, email, password_hash, bio, is_private) VALUES (?, ?, ?, ?, ?)',
    [username, email, passwordHash, '', 0],
  );
  return db.get('SELECT * FROM users WHERE id = ?', [r.lastID]);
}

// --- Google ID-token verification -------------------------------------------
async function verifyGoogleIdToken(idToken, fetchImpl) {
  const cfg = config();
  if (!cfg.googleClientId) {
    const err = new Error('google_not_configured');
    err.code = 'google_not_configured';
    throw err;
  }
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), FETCH_TIMEOUT_MS);
  let res;
  try {
    res = await fetchImpl(
      `${GOOGLE_TOKENINFO_URL}?${new URLSearchParams({ id_token: idToken }).toString()}`,
      { signal: controller.signal },
    );
  } finally {
    clearTimeout(timeout);
  }
  if (!res.ok) {
    const err = new Error('invalid_google_token');
    err.code = 'invalid_google_token';
    throw err;
  }
  const info = await res.json();
  const nowSec = Math.floor(Date.now() / 1000);
  const valid =
    info &&
    typeof info.email === 'string' &&
    info.email_verified === 'true' &&
    GOOGLE_ISSUERS.includes(info.iss) &&
    info.aud === cfg.googleClientId &&
    Number(info.exp) > nowSec;
  if (!valid) {
    const err = new Error('invalid_google_token');
    err.code = 'invalid_google_token';
    throw err;
  }
  return info; // { sub, email, email_verified, name, picture, iss, aud, exp, ... }
}

// --- Tables -----------------------------------------------------------------
async function ensureOtpTables() {
  const db = require('./db');
  const tsType = db.isPostgres ? 'TIMESTAMPTZ' : 'TEXT';
  const tsDefault = db.isPostgres ? ' DEFAULT NOW()' : " DEFAULT (datetime('now'))";
  const idType = db.isPostgres ? 'SERIAL PRIMARY KEY' : 'INTEGER PRIMARY KEY AUTOINCREMENT';
  await db.run(`
    CREATE TABLE IF NOT EXISTS email_otps (
      id ${idType},
      email TEXT NOT NULL,
      otp_hash TEXT NOT NULL,
      expires_at ${tsType} NOT NULL,
      attempts INTEGER NOT NULL DEFAULT 0,
      used INTEGER NOT NULL DEFAULT 0,
      created_at ${tsType} NOT NULL${tsDefault}
    )`);
  await db.run('CREATE INDEX IF NOT EXISTS idx_email_otps_email ON email_otps(email)');
}

// --- Router -----------------------------------------------------------------
function createOtpGoogleRouter({ db, signToken, publicUser, mailer, fetchImpl }) {
  const router = express.Router();
  const sendMail = mailer || null; // injected in tests; otherwise nodemailer
  const doFetch = fetchImpl || fetch;

  // POST /auth/otp/request — email a 6-digit login code.
  // Always { ok: true } on success, whether or not the email has an
  // account (no account enumeration). The plain OTP is never stored/logged.
  router.post('/auth/otp/request', async (req, res) => {
    try {
      const email = normalizeEmail(req.body && req.body.email);
      if (!isValidEmail(email)) return res.status(400).json({ error: 'invalid_email' });
      if (!checkOtpRateLimit(email)) {
        return res.status(429).json({ error: 'too_many_requests' });
      }
      const transport = sendMail ? null : buildTransport();
      if (!sendMail && !transport) {
        return res.status(503).json({ error: 'email_not_configured' });
      }
      const otp = generateOtp();
      const expiresAt = new Date(Date.now() + OTP_TTL_MS).toISOString();
      const row = await db.run(
        'INSERT INTO email_otps (email, otp_hash, expires_at, attempts, used) VALUES (?, ?, ?, 0, 0)',
        [email, hashOtp(otp), expiresAt],
      );
      const cfg = config();
      const { text, html } = otpEmailContent(otp);
      try {
        if (sendMail) {
          await sendMail.sendMail({
            from: `"Private Insta" <${cfg.gmailUser || 'private-insta@example.com'}>`,
            to: email,
            subject: 'Your Private Insta login code',
            text,
            html,
          });
        } else {
          await transport.sendMail({
            from: `"Private Insta" <${cfg.gmailUser}>`,
            to: email,
            subject: 'Your Private Insta login code',
            text,
            html,
          });
        }
      } catch (e) {
        // The OTP can never be delivered: remove it so a stale code cannot
        // linger, and report a generic failure (no reason leaked).
        await db.run('DELETE FROM email_otps WHERE id = ?', [row.lastID]);
        console.error('[otp] email send failed:', e.message);
        return res.status(502).json({ error: 'email_send_failed' });
      }
      res.json({ ok: true });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  // POST /auth/otp/verify — check the code, log the user in (or create
  // their account). Every failure is the same generic 400.
  router.post('/auth/otp/verify', async (req, res) => {
    try {
      const email = normalizeEmail(req.body && req.body.email);
      const otp = req.body && req.body.otp !== undefined ? String(req.body.otp) : '';
      if (!isValidEmail(email)) return res.status(400).json({ error: 'invalid_email' });
      const generic = () => res.status(400).json({ error: 'invalid_or_expired_otp' });
      if (!/^\d{6}$/.test(otp)) return generic();
      const row = await db.get(
        'SELECT * FROM email_otps WHERE email = ? ORDER BY created_at DESC, id DESC LIMIT 1',
        [email],
      );
      if (!row) return generic();
      if (row.used) return generic();
      if (Number.isNaN(new Date(row.expires_at).getTime()) || new Date(row.expires_at).getTime() <= Date.now()) {
        return generic();
      }
      if ((row.attempts || 0) >= OTP_MAX_ATTEMPTS) return generic();
      if (!otpMatches(otp, row.otp_hash)) {
        await db.run('UPDATE email_otps SET attempts = attempts + 1 WHERE id = ?', [row.id]);
        return generic();
      }
      await db.run('UPDATE email_otps SET used = 1 WHERE id = ?', [row.id]);
      const user = await findOrCreateUserByEmail(db, email);
      res.json({ user: publicUser(user), token: signToken(user) });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  // POST /auth/google — verify a Google ID token server-side, then log the
  // user in (or create their account). Same { user, token } as /auth/login.
  router.post('/auth/google', async (req, res) => {
    try {
      const idToken = req.body && req.body.idToken;
      if (!idToken || typeof idToken !== 'string') {
        return res.status(400).json({ error: 'idToken is required' });
      }
      let info;
      try {
        info = await verifyGoogleIdToken(idToken, doFetch);
      } catch (e) {
        if (e.code === 'google_not_configured') {
          return res.status(503).json({ error: 'google_not_configured' });
        }
        return res.status(401).json({ error: 'invalid_google_token' });
      }
      const email = normalizeEmail(info.email);
      if (!isValidEmail(email)) return res.status(401).json({ error: 'invalid_google_token' });
      const user = await findOrCreateUserByEmail(db, email);
      res.json({ user: publicUser(user), token: signToken(user) });
    } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
  });

  return router;
}

module.exports = {
  createOtpGoogleRouter,
  ensureOtpTables,
  generateOtp,
  hashOtp,
  otpMatches,
  normalizeEmail,
  isValidEmail,
  usernameFromEmail,
  findOrCreateUserByEmail,
  verifyGoogleIdToken,
  otpRequestLog,
};
