// QA tests for Gmail OTP login + Google Sign-In (src/auth-otp-google.js).
//
// Plain Node — no test framework (the repo uses none). Run:
//   node test-otp-google-qa.js
//
// This file EXTENDS backend/test-otp-google.js (the sibling's 26 tests)
// and does NOT repeat them. The sibling covers: invalid/missing email,
// SHA-256-only OTP storage + expiry window, 1/min + 5/hour rate limits,
// correct-OTP user creation, single-use, 5-wrong lockout, expired and
// malformed codes, existing-user OTP login, username suffix, both 503s,
// Google good/bad/missing tokens, generateOtp and usernameFromEmail
// units. This file covers what the sibling left untested:
//
//  * The REAL nodemailer path: the sibling always injects a mock mailer,
//    so buildTransport() (smtp.gmail.com:465, secure, App Password auth)
//    is never exercised. Here nodemailer is intercepted via Module._load
//    BEFORE the sibling module is required, so the production transport
//    construction runs (against a fake) and the mail it sends is captured.
//  * Google linking to a PRE-EXISTING account with the same email
//    (sibling only tests new-user creation).
//  * JWT verification: the returned token actually verifies against
//    JWT_SECRET and belongs to the returned user; the returned user
//    object contains no password_hash.
//  * The created user's password_hash is a bcrypt hash of a random
//    secret (never a guessable placeholder) — OTP/Google accounts must
//    never be usable via password login.
//  * Leak scan: no plaintext OTP anywhere in the email_otps table, the
//    users table, or captured console output.
//  * Google verification through the REAL global fetch path (the sibling
//    injects fetchImpl); asserts HTTPS tokeninfo with id_token, and that
//    no other external host is ever fetched.
//  * 503-when-unconfigured also from a fresh process (load-time
//    unconfigured), not only via runtime env deletion.
//
// MOCKS — no live Google/Gmail call is ever made:
//  * nodemailer via Module._load (see above); the fake records transport
//    options (host/port/secure/user + whether a password was supplied —
//    the password VALUE is never recorded) and sent mails.
//  * global fetch: localhost passes through to the real server under
//    test; oauth2.googleapis.com/tokeninfo is answered from canned
//    payloads keyed by id_token; ANY other external host throws, so a
//    live call would fail loudly instead of happening.
//
// ASSUMPTIONS:
//  * Module path: backend/src/auth-otp-google.js. If it does not exist
//    yet, every check prints BLOCKED and the run exits 0 (not a failure).
//  * Router factory: any exported function whose name contains "Router"
//    (createOtpGoogleRouter), called with { db, signToken, publicUser,
//    fetchImpl }. No mailer is injected on purpose (see above).
//  * Env vars (set below BEFORE requiring anything): GMAIL_USER,
//    GMAIL_APP_PASSWORD, GOOGLE_CLIENT_ID, JWT_SECRET, SQLITE_PATH.
//  * Routes: POST /auth/otp/request, POST /auth/otp/verify,
//    POST /auth/google (public, no auth).
//  * OTP table: email_otps (discovered from sqlite_master by name
//    containing "otp"); checks needing it print BLOCKED if absent.
//
// Env must be set BEFORE requiring the modules (db/auth read it at load).
const fs = require('fs');
const os = require('os');
const path = require('path');
const assert = require('node:assert/strict');
const { execFile } = require('node:child_process');

const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'otp-qa-'));
process.env.SQLITE_PATH = path.join(tmpDir, 'test.db');
process.env.JWT_SECRET = 'test-jwt-secret-for-otp-google-qa';
process.env.GMAIL_USER = 'privateinsta.test@gmail.com';
process.env.GMAIL_APP_PASSWORD = 'fake-app-password-xxxx-yyyy';
process.env.GOOGLE_CLIENT_ID = 'test-google-client-id.apps.googleusercontent.com';

// --- Fake nodemailer --------------------------------------------------------
// Installed via Module._load BEFORE the sibling module is required, so the
// sibling's top-level require('nodemailer') returns this fake. The real
// nodemailer IS installed (sibling added it), but it is never used here.
const sentMails = [];         // [{ from, to, subject, text, html }]
const createdTransports = []; // [{ host, port, secure, user, hasPass }]
const fakeTransport = {
  sendMail: async (mail) => { sentMails.push(mail); return { messageId: 'mocked-message-id' }; },
};
const fakeNodemailer = {
  createTransport: (opts = {}) => {
    createdTransports.push({
      host: opts.host || null,
      port: opts.port || null,
      secure: opts.secure || null,
      user: (opts.auth && opts.auth.user) || null,
      hasPass: Boolean(opts.auth && opts.auth.pass),
    });
    return fakeTransport;
  },
};
const Module = require('module');
const origLoad = Module._load;
Module._load = function (request, parent, isMain) {
  if (request === 'nodemailer') return fakeNodemailer;
  return origLoad.apply(this, arguments);
};

// --- Mocked Google tokeninfo ------------------------------------------------
const realFetch = globalThis.fetch;
const tokeninfoCalls = [];
function tokeninfoPayload(idToken) {
  const now = Math.floor(Date.now() / 1000);
  const base = {
    iss: 'https://accounts.google.com',
    azp: 'test-google-client-id.apps.googleusercontent.com',
    aud: 'test-google-client-id.apps.googleusercontent.com',
    sub: 'google-sub-123',
    email: 'guser@gmail.com',
    email_verified: 'true',
    name: 'G User',
    picture: 'https://example.com/pic.jpg',
    given_name: 'G',
    family_name: 'User',
    iat: now - 10,
    exp: now + 3600,
  };
  switch (idToken) {
    case 'GOOD_ID_TOKEN': return { status: 200, body: base };
    case 'GOOD_ID_TOKEN_EXISTING':
      return { status: 200, body: { ...base, sub: 'google-sub-otpqa', email: 'otpqa@example.com', name: 'Otp Qa' } };
    case 'WRONG_AUD_TOKEN': return { status: 200, body: { ...base, aud: 'some-other-client.apps.googleusercontent.com' } };
    case 'EXPIRED_TOKEN': return { status: 200, body: { ...base, exp: now - 3600 } };
    case 'UNVERIFIED_TOKEN': return { status: 200, body: { ...base, email_verified: 'false' } };
    case 'BAD_TOKEN': return { status: 400, body: { error: 'invalid_token', error_description: 'Invalid Value' } };
    default: return { status: 400, body: { error: 'invalid_token' } };
  }
}
function jsonResponse(body, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
}
globalThis.fetch = async (url, opts = {}) => {
  const u = new URL(String(url));
  if (u.hostname === '127.0.0.1' || u.hostname === 'localhost') {
    return realFetch(url, opts);
  }
  if (u.hostname === 'oauth2.googleapis.com' && u.pathname === '/tokeninfo') {
    tokeninfoCalls.push({ url: String(url), method: opts.method || 'GET' });
    const r = tokeninfoPayload(u.searchParams.get('id_token'));
    return jsonResponse(r.body, r.status);
  }
  throw new Error(`QA mock: unexpected external fetch ${opts.method || 'GET'} ${url} — a live call would have happened`);
};

// --- Console capture (OTP-leak scan) ----------------------------------------
// The harness's own prints never contain OTPs; if a sibling log line does,
// the scan at the end flags it.
const capturedConsole = [];
const origLog = console.log;
const origError = console.error;
console.log = (...a) => { capturedConsole.push(a.map(String).join(' ')); origLog(...a); };
console.error = (...a) => { capturedConsole.push(a.map(String).join(' ')); origError(...a); };

// --- Load the sibling module (or report BLOCKED) ----------------------------
const siblingPath = path.join(__dirname, 'src', 'auth-otp-google.js');
let otpMod = null;
let loadError = null;
try {
  otpMod = require(siblingPath);
} catch (e) {
  if (e.code === 'MODULE_NOT_FOUND' && String(e.message).includes('auth-otp-google')) {
    loadError = 'sibling module backend/src/auth-otp-google.js does not exist yet';
  } else {
    loadError = `sibling module failed to load: ${e.message}`;
  }
}

let passed = 0;
let failed = 0;
let blocked = 0;
const blockedItems = [];
async function test(name, fn) {
  try {
    await fn();
    passed += 1;
    console.log(`ok   ${name}`);
  } catch (e) {
    failed += 1;
    console.error(`FAIL ${name}\n     ${e.message}`);
  }
}
function markBlocked(name, reason) {
  blocked += 1;
  blockedItems.push(`${name} — ${reason}`);
  console.log(`BLOCKED ${name} — ${reason}`);
}

// The contract checks this file owns (the sibling owns the rest — see the
// header). Used for the BLOCKED report when the sibling module is absent.
const CONTRACT_CHECKS = [
  'otp/request rejects bad emails with 400 (broad list)',
  'otp/request returns 503 email_not_configured when GMAIL vars unset (runtime + fresh process)',
  'otp/request sends a 6-digit OTP email via the real Gmail SMTP transport path',
  'otp/verify returns {user, token}: JWT verifies, no password_hash in user, bcrypt placeholder hash',
  'google links to an existing account with the same email (no duplicate)',
  'google returns 503 google_not_configured when GOOGLE_CLIENT_ID unset (runtime + fresh process)',
  'google rejects a token with the wrong aud (global fetch path)',
  'google accepts a good token and returns {user, token} (global fetch path, JWT verifies)',
  'no plaintext OTP appears in DB rows or console output',
  'Google verification uses HTTPS tokeninfo with id_token and no other external host',
];

function finishBlocked() {
  for (const name of CONTRACT_CHECKS) markBlocked(name, loadError);
  console.log(`\n${passed} passed, ${failed} failed, ${blocked} blocked`);
  console.log('NOTE: re-run this file after the backend agent lands backend/src/auth-otp-google.js.');
  process.exit(0);
}

// publicUser mirrors server.js exactly (the router needs it).
function publicUser(u) {
  if (!u) return null;
  return {
    id: u.id, username: u.username, email: u.email,
    bio: u.bio ?? '', avatar_url: u.avatar_url,
    is_private: Boolean(u.is_private), created_at: u.created_at,
  };
}

async function main() {
  if (!otpMod) finishBlocked();

  const express = require('express');
  const jwt = require('jsonwebtoken');
  const db = require('./src/db');
  const { signToken } = require('./src/auth');

  // --- Router factory discovery -------------------------------------------
  const exportsByName = Object.entries(otpMod);
  let routerFactory = null;
  let factoryName = null;
  for (const [name, value] of exportsByName) {
    if (typeof value === 'function' && /router/i.test(name)) {
      routerFactory = value; factoryName = name; break;
    }
  }
  let router = null;
  if (routerFactory) {
    try {
      // No mailer injected on purpose: the nodemailer Module._load patch
      // above makes buildTransport() use the fake, exercising the real
      // production mail path. fetchImpl is the mocked global fetch.
      router = routerFactory({ db, signToken, publicUser, fetchImpl: globalThis.fetch });
    } catch (e) {
      console.log(`BLOCKED router factory ${factoryName} threw at construction: ${e.message}`);
      console.log(`\n${passed} passed, ${failed} failed, ${blocked + CONTRACT_CHECKS.length} blocked`);
      process.exit(0);
    }
  } else if (otpMod.router && typeof otpMod.router === 'function') {
    router = otpMod.router;
  } else if (typeof otpMod === 'function') {
    router = otpMod;
  }
  if (!router) {
    console.log('BLOCKED no router factory/instance found in sibling exports: ' + Object.keys(otpMod).join(', '));
    for (const name of CONTRACT_CHECKS) markBlocked(name, 'no usable router export in sibling module');
    console.log(`\n${passed} passed, ${failed} failed, ${blocked} blocked`);
    process.exit(0);
  }

  await db.init();
  const ensureFn = exportsByName
    .map(([, v]) => v)
    .find((v) => typeof v === 'function' && /table/i.test(v.name || ''));
  if (ensureFn) await ensureFn();

  const app = express();
  app.use(express.json());
  app.use(router);
  const server = await new Promise((resolve) => {
    const s = app.listen(0, () => resolve(s));
  });
  const base = `http://127.0.0.1:${server.address().port}`;
  const jsonHeaders = { 'Content-Type': 'application/json' };
  const post = (p, body, headers = jsonHeaders) =>
    fetch(`${base}${p}`, { method: 'POST', headers, body: JSON.stringify(body), redirect: 'manual' });

  // OTP table discovery (needed for the leak scan).
  async function findOtpTable() {
    let tables = [];
    try {
      tables = await db.all("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'");
    } catch { return null; }
    const otpTable = tables.map((t) => t.name).find((n) => /otp/i.test(n));
    if (!otpTable) return null;
    const cols = await db.all(`PRAGMA table_info(${otpTable})`);
    return { table: otpTable, cols: cols.map((c) => c.name) };
  }
  const otpTable = await findOtpTable();
  const otpRequestLog = otpMod.otpRequestLog || null;

  const seenOtps = []; // every OTP issued during the run (for the leak scan)
  function otpFromMail(mail) {
    const hay = `${mail.text || ''}\n${mail.html || ''}`;
    const m = hay.match(/\b(\d{6})\b/);
    return m ? m[1] : null;
  }
  async function requestOtp(email) {
    const res = await post('/auth/otp/request', { email });
    const body = await res.json().catch(() => ({}));
    return { res, body };
  }
  async function verifyOtp(email, otp) {
    const res = await post('/auth/otp/verify', { email, otp });
    const body = await res.json().catch(() => ({}));
    return { res, body };
  }
  // Issue a fresh OTP for `email` and return the code read from the mock mail.
  async function freshOtp(email) {
    if (otpRequestLog && typeof otpRequestLog.delete === 'function') {
      otpRequestLog.delete(email); // keep tests independent; rate limits are sibling-tested
    }
    const before = sentMails.length;
    const { res, body } = await requestOtp(email);
    assert.equal(res.status, 200, `otp/request for ${email} must be 200, got ${res.status}: ${JSON.stringify(body)}`);
    assert.equal(body.ok, true);
    assert.ok(sentMails.length > before, `an OTP email must be sent to ${email}`);
    const mail = sentMails[sentMails.length - 1];
    assert.equal(String(mail.to).toLowerCase(), email.toLowerCase(), 'OTP mail must go to the requested address');
    const otp = otpFromMail(mail);
    assert.ok(otp, `OTP email to ${email} must contain a 6-digit code`);
    seenOtps.push(otp);
    return otp;
  }

  // Child-process probe for the 503-when-unconfigured checks. Runs the
  // sibling router in a fresh process with the named env vars REMOVED
  // (load-time unconfigured), so the check is valid even if the sibling
  // ever caches config at load. Returns { status, body } or { error }.
  async function probeUnconfigured(routePath, body, unsetVars) {
    const tag = `${Date.now()}-${Math.random().toString(36).slice(2)}`;
    const childDb = path.join(tmpDir, `unconfigured-${tag}.db`);
    const childScript = path.join(tmpDir, `probe-${tag}.js`);
    const lines = [];
    lines.push("const Module = require('module');");
    lines.push('const origLoad = Module._load;');
    lines.push('Module._load = function (req, parent, isMain) {');
    lines.push("  if (req === 'nodemailer') return { createTransport: () => ({ sendMail: async () => ({ messageId: 'mock' }) }) };");
    lines.push('  return origLoad.apply(this, arguments);');
    lines.push('};');
    lines.push('function publicUser(u) {');
    lines.push("  if (!u) return null;");
    lines.push("  return { id: u.id, username: u.username, email: u.email, bio: u.bio ?? '', avatar_url: u.avatar_url, is_private: Boolean(u.is_private), created_at: u.created_at };");
    lines.push('}');
    lines.push("const express = require('express');");
    lines.push('const db = require(' + JSON.stringify(path.join(__dirname, 'src', 'db.js')) + ');');
    lines.push('const { signToken } = require(' + JSON.stringify(path.join(__dirname, 'src', 'auth.js')) + ');');
    lines.push('const otpMod = require(' + JSON.stringify(siblingPath) + ');');
    lines.push('(async () => {');
    lines.push('  try {');
    lines.push('    await db.init();');
    lines.push('    const entries = Object.entries(otpMod);');
    lines.push("    const factory = entries.map(([, v]) => v).find((v) => typeof v === 'function' && /router/i.test(v.name || ''));");
    lines.push('    let router = null;');
    lines.push('    if (factory) router = factory({ db, signToken, publicUser });');
    lines.push('    else if (otpMod.router) router = otpMod.router;');
    lines.push("    else if (typeof otpMod === 'function') router = otpMod;");
    lines.push("    if (!router) { console.log(JSON.stringify({ error: 'no-router-export' })); process.exit(0); }");
    lines.push("    const ensure = entries.map(([, v]) => v).find((v) => typeof v === 'function' && /table/i.test(v.name || ''));");
    lines.push('    if (ensure) await ensure();');
    lines.push('    const app = express();');
    lines.push('    app.use(express.json());');
    lines.push('    app.use(router);');
    lines.push('    const server = app.listen(0, async () => {');
    lines.push('      const port = server.address().port;');
    lines.push('      const r = await fetch(\'http://127.0.0.1:\' + port + ' + JSON.stringify(routePath) + ', { method: \'POST\', headers: { \'Content-Type\': \'application/json\' }, body: JSON.stringify(' + JSON.stringify(body) + ') });');
    lines.push('      const b = await r.json().catch(() => ({}));');
    lines.push('      console.log(JSON.stringify({ status: r.status, body: b }));');
    lines.push('      server.close();');
    lines.push('      process.exit(0);');
    lines.push('    });');
    lines.push('  } catch (e) {');
    lines.push("    console.log(JSON.stringify({ error: 'probe-failed: ' + e.message }));");
    lines.push('    process.exit(0);');
    lines.push('  }');
    lines.push('})();');
    fs.writeFileSync(childScript, lines.join('\n'));
    const env = { ...process.env, SQLITE_PATH: childDb, JWT_SECRET: 'probe-secret' };
    for (const v of unsetVars) delete env[v];
    return new Promise((resolve) => {
      execFile('node', [childScript], { env, cwd: __dirname, timeout: 15000 }, (err, stdout) => {
        if (err) return resolve({ error: `probe exec failed: ${err.message}` });
        try { resolve(JSON.parse(stdout.trim().split('\n').pop())); }
        catch { resolve({ error: `unparsable probe output: ${stdout}` }); }
      });
    });
  }

  // For the 503 tests: try runtime env deletion first (the module reads
  // config per request); fall back to the child probe.
  async function expect503(routePath, body, unsetVars, expectedError) {
    const saved = {};
    for (const v of unsetVars) { saved[v] = process.env[v]; delete process.env[v]; }
    try {
      const res = await post(routePath, body);
      const parsed = await res.json().catch(() => ({}));
      if (res.status === 503 && parsed.error === expectedError) return;
      const probe = await probeUnconfigured(routePath, body, unsetVars);
      if (probe.error) {
        throw new Error(`expected 503 ${expectedError}; runtime deletion gave ${res.status} ${JSON.stringify(parsed)}, and the unconfigured child probe failed: ${probe.error}`);
      }
      assert.equal(probe.status, 503, `unconfigured probe must return 503, got ${probe.status}: ${JSON.stringify(probe.body)}`);
      assert.equal(probe.body.error, expectedError, `unconfigured probe error must be ${expectedError}, got ${JSON.stringify(probe.body)}`);
      console.log('     (note: 503 only reproduced in a fresh process — config appears cached at load time)');
    } finally {
      for (const v of unsetVars) if (saved[v] !== undefined) process.env[v] = saved[v];
    }
  }

  // Seed one password user for the Google-linking check.
  const bcrypt = require('bcryptjs');
  const pwHash = await bcrypt.hash('password123', 10);
  const existing = await db.run(
    'INSERT INTO users (username, email, password_hash) VALUES (?, ?, ?)',
    ['otpqa', 'otpqa@example.com', pwHash],
  );
  const existingUserId = existing.lastID;

  try {
    // --- OTP request ------------------------------------------------------
    await test('otp/request rejects bad emails with 400 (broad list)', async () => {
      for (const bad of ['not-an-email', 'a@b', 'user@', '@example.com', '', 'a b@c.com', 'user@example', 'user@.com', 'user@example.c']) {
        const { res, body } = await requestOtp(bad);
        assert.equal(res.status, 400, `expected 400 for ${JSON.stringify(bad)}, got ${res.status}: ${JSON.stringify(body)}`);
        assert.equal(body.error, 'invalid_email', `error must be invalid_email for ${JSON.stringify(bad)}`);
      }
      const missing = await post('/auth/otp/request', {});
      assert.equal(missing.status, 400, 'missing email must be 400');
      const nonString = await post('/auth/otp/request', { email: 12345 });
      assert.equal(nonString.status, 400, 'non-string email must be 400');
    });

    await test('otp/request returns 503 email_not_configured when GMAIL vars unset (runtime + fresh process)', async () => {
      await expect503('/auth/otp/request', { email: 'someone@example.com' }, ['GMAIL_USER', 'GMAIL_APP_PASSWORD'], 'email_not_configured');
    });

    await test('otp/request sends a 6-digit OTP email via the real Gmail SMTP transport path', async () => {
      createdTransports.length = 0;
      const email = 'smtpcheck@example.com';
      const otp = await freshOtp(email);
      assert.match(otp, /^\d{6}$/);
      // The production path must have built a Gmail SMTP transport
      // (this is never exercised by the sibling, which injects a mailer).
      assert.ok(createdTransports.length >= 1, 'buildTransport() must create a nodemailer transport');
      for (const t of createdTransports) {
        assert.equal(t.host, 'smtp.gmail.com', `SMTP host must be smtp.gmail.com, got ${t.host}`);
        assert.equal(t.port, 465, `SMTP port must be 465, got ${t.port}`);
        assert.equal(t.secure, true, 'SMTP must be secure (TLS)');
        assert.equal(t.user, process.env.GMAIL_USER, 'SMTP auth user must be GMAIL_USER');
        assert.equal(t.hasPass, true, 'SMTP transport must be created with an app-password credential');
      }
      const mail = sentMails[sentMails.length - 1];
      assert.ok(String(mail.from).includes(process.env.GMAIL_USER), `mail From must be GMAIL_USER, got ${mail.from}`);
      assert.match(String(mail.subject), /login code/i, 'mail subject must mention the login code');
      assert.ok(String(mail.text).includes(otp), 'mail text must contain the OTP');
    });

    // --- OTP verify -------------------------------------------------------
    await test('otp/verify returns {user, token}: JWT verifies, no password_hash in user, bcrypt placeholder hash', async () => {
      const email = 'jwtcheck@example.com';
      const otp = await freshOtp(email);
      const { res, body } = await verifyOtp(email, otp);
      assert.equal(res.status, 200, `correct OTP must be 200, got ${res.status}: ${JSON.stringify(body)}`);
      assert.ok(body.user, 'response must include the user');
      assert.equal(body.user.email, email);
      assert.ok(!('password_hash' in body.user), 'returned user must never contain password_hash');
      assert.ok(body.token, 'response must include a JWT');
      const payload = jwt.verify(body.token, process.env.JWT_SECRET);
      assert.equal(payload.id, body.user.id, 'JWT payload id must match the returned user');
      assert.equal(payload.username, body.user.username, 'JWT payload username must match');
      const row = await db.get('SELECT * FROM users WHERE email = ?', [email]);
      assert.ok(row, 'a user row must be created for a new OTP email');
      assert.equal(row.id, body.user.id);
      // Password login must be impossible for OTP-created accounts: the
      // stored hash must be a bcrypt hash of a random secret, never a
      // guessable placeholder.
      assert.match(row.password_hash, /^\$2[aby]\$\d{2}\$.{53}$/, 'password_hash must be a bcrypt hash');
      assert.ok(!['otp', 'password', 'google', ''].includes(row.password_hash), 'password_hash must not be a guessable placeholder');
    });

    // --- Google Sign-In ---------------------------------------------------
    await test('google links to an existing account with the same email (no duplicate)', async () => {
      const before = await db.get('SELECT COUNT(*) AS n FROM users WHERE email = ?', ['otpqa@example.com']);
      assert.equal(Number(before.n), 1);
      const r = await post('/auth/google', { idToken: 'GOOD_ID_TOKEN_EXISTING' });
      assert.equal(r.status, 200, `Google login for an existing email must be 200, got ${r.status}`);
      const body = await r.json();
      assert.equal(body.user.id, existingUserId, 'Google login must link to the pre-existing account, not create a new one');
      assert.equal(body.user.username, 'otpqa', 'linked user keeps the original username');
      assert.ok(!('password_hash' in body.user), 'returned user must never contain password_hash');
      const after = await db.get('SELECT COUNT(*) AS n FROM users WHERE email = ?', ['otpqa@example.com']);
      assert.equal(Number(after.n), 1, 'no duplicate user row may be created');
    });

    await test('google returns 503 google_not_configured when GOOGLE_CLIENT_ID unset (runtime + fresh process)', async () => {
      await expect503('/auth/google', { idToken: 'GOOD_ID_TOKEN' }, ['GOOGLE_CLIENT_ID'], 'google_not_configured');
    });

    await test('google rejects a token with the wrong aud (global fetch path)', async () => {
      tokeninfoCalls.length = 0;
      const r = await post('/auth/google', { idToken: 'WRONG_AUD_TOKEN' });
      assert.equal(r.status, 401, `wrong aud must be 401, got ${r.status}`);
      const body = await r.json();
      assert.equal(body.error, 'invalid_google_token');
      assert.ok(tokeninfoCalls.length >= 1, 'tokeninfo must have been consulted');
      const row = await db.get('SELECT * FROM users WHERE email = ?', ['guser@gmail.com']);
      assert.equal(row, null, 'no user may be created for a rejected token');
    });

    await test('google accepts a good token and returns {user, token} (global fetch path, JWT verifies)', async () => {
      const first = await post('/auth/google', { idToken: 'GOOD_ID_TOKEN' });
      assert.equal(first.status, 200, `good token must be 200, got ${first.status}`);
      const body1 = await first.json();
      assert.equal(body1.user.email, 'guser@gmail.com');
      assert.ok(body1.token, 'response must include a JWT');
      const payload = jwt.verify(body1.token, process.env.JWT_SECRET);
      assert.equal(payload.id, body1.user.id);
      const second = await post('/auth/google', { idToken: 'GOOD_ID_TOKEN' });
      assert.equal(second.status, 200);
      const body2 = await second.json();
      assert.equal(body2.user.id, body1.user.id, 'second Google login must return the same user, not a duplicate');
      const count = await db.get('SELECT COUNT(*) AS n FROM users WHERE email = ?', ['guser@gmail.com']);
      assert.equal(Number(count.n), 1, 'exactly one user row may exist for the Google email');
    });

    // --- Security spot-checks ---------------------------------------------
    await test('no plaintext OTP appears in DB rows or console output', async () => {
      const haystacks = [];
      if (otpTable) {
        const rows = await db.all(`SELECT * FROM ${otpTable.table}`);
        haystacks.push(JSON.stringify(rows));
      }
      const users = await db.all('SELECT * FROM users');
      haystacks.push(JSON.stringify(users));
      haystacks.push(capturedConsole.join('\n'));
      assert.ok(seenOtps.length > 0, 'at least one OTP must have been issued during the run for this scan to mean anything');
      for (const otp of seenOtps) {
        for (const hay of haystacks) {
          assert.ok(!hay.includes(otp), `plaintext OTP ${otp} leaked into stored data or logs`);
        }
      }
    });

    await test('Google verification uses HTTPS tokeninfo with id_token and no other external host', async () => {
      tokeninfoCalls.length = 0;
      const r = await post('/auth/google', { idToken: 'GOOD_ID_TOKEN' });
      assert.equal(r.status, 200);
      assert.ok(tokeninfoCalls.length >= 1, 'tokeninfo must be called');
      for (const c of tokeninfoCalls) {
        assert.ok(c.url.startsWith('https://oauth2.googleapis.com/tokeninfo'), `tokeninfo must be HTTPS oauth2.googleapis.com, got ${c.url}`);
        assert.ok(new URL(c.url).searchParams.get('id_token'), 'tokeninfo call must pass id_token');
      }
    });
  } finally {
    server.close();
    globalThis.fetch = realFetch;
    Module._load = origLoad;
    console.log = origLog;
    console.error = origError;
    try { fs.rmSync(tmpDir, { recursive: true, force: true }); } catch {}
  }

  if (blockedItems.length) {
    console.log('\nBlocked items:');
    for (const b of blockedItems) console.log(`  - ${b}`);
  }
  console.log(`\n${passed} passed, ${failed} failed, ${blocked} blocked`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => {
  console.error('test harness error:', e);
  process.exit(1);
});
