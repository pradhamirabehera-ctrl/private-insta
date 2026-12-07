// Tests for Gmail OTP login + Google Sign-In (src/auth-otp-google.js).
// Plain Node — no test framework (the repo uses none). Run:
//   node test-otp-google.js
// Uses a temp SQLite DB and ephemeral local HTTP servers. It never sends
// real emails and never calls Google live: the mailer is mocked (captures
// the email it would send) and fetch is mocked for tokeninfo.
const fs = require('fs');
const os = require('os');
const path = require('path');
const assert = require('node:assert/strict');

// Env must be set BEFORE requiring the modules (db/auth read it at load).
const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'otp-test-'));
process.env.SQLITE_PATH = path.join(tmpDir, 'test.db');
process.env.JWT_SECRET = 'test-jwt-secret-for-otp-google-tests';
process.env.GMAIL_USER = 'sender@gmail.com';
process.env.GMAIL_APP_PASSWORD = 'fake-app-password';
process.env.GOOGLE_CLIENT_ID = 'test-google-client-id';

const express = require('express');
const db = require('./src/db');
const { signToken } = require('./src/auth');
const {
  createOtpGoogleRouter, ensureOtpTables, hashOtp, otpRequestLog,
} = require('./src/auth-otp-google');

let passed = 0;
let failed = 0;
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

// --- Mocks ------------------------------------------------------------------
// Captured "sent" emails: { from, to, subject, text, html }.
const sentEmails = [];
const mockMailer = {
  sendMail: async (mail) => { sentEmails.push(mail); return { messageId: 'mocked' }; },
};
// Mocked Google tokeninfo: the idToken value selects the canned response.
const nowSec = () => Math.floor(Date.now() / 1000);
function mockFetch(url) {
  const token = new URL(url).searchParams.get('id_token');
  const good = {
    sub: 'google-sub-123', email: 'guser@gmail.com', email_verified: 'true',
    name: 'G User', iss: 'https://accounts.google.com',
    aud: 'test-google-client-id', exp: nowSec() + 3600,
  };
  const variants = {
    'good-token': good,
    'bad-aud': { ...good, aud: 'some-other-client-id' },
    'expired': { ...good, exp: nowSec() - 10 },
    'unverified': { ...good, email_verified: 'false' },
    'bad-iss': { ...good, iss: 'https://evil.example.com' },
    'accounts-google-no-scheme-iss': { ...good, iss: 'accounts.google.com' },
  };
  if (token === 'bad-token') {
    return Promise.resolve({ ok: false, status: 401, json: async () => ({ error: 'invalid_token' }) });
  }
  const body = variants[token];
  if (!body) {
    return Promise.resolve({ ok: false, status: 400, json: async () => ({ error: 'invalid_token' }) });
  }
  return Promise.resolve({ ok: true, status: 200, json: async () => body });
}

function publicUser(u) {
  if (!u) return null;
  return {
    id: u.id, username: u.username, email: u.email,
    bio: u.bio ?? '', avatar_url: u.avatar_url,
    is_private: Boolean(u.is_private), created_at: u.created_at,
  };
}

function codeFromLastEmail() {
  const mail = sentEmails[sentEmails.length - 1];
  assert.ok(mail, 'expected an email to have been sent');
  const m = mail.text.match(/(\d{6})/);
  assert.ok(m, `no 6-digit code in email text: ${mail.text}`);
  return m[1];
}

async function main() {
  await db.init();
  await ensureOtpTables();
  // Pre-existing user (to test "existing email logs in" and username clashes).
  const existing = await db.run(
    "INSERT INTO users (username, email, password_hash) VALUES ('alice', 'alice@example.com', 'x')",
  );
  const aliceId = existing.lastID;

  const app = express();
  app.use(express.json());
  app.use(createOtpGoogleRouter({ db, signToken, publicUser, mailer: mockMailer, fetchImpl: mockFetch }));
  const server = await new Promise((resolve) => { const s = app.listen(0, () => resolve(s)); });
  const base = `http://127.0.0.1:${server.address().port}`;
  const post = (p, body) => fetch(`${base}${p}`, {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body),
  });
  const postJson = async (p, body) => {
    const res = await post(p, body);
    return { status: res.status, body: await res.json().catch(() => ({})) };
  };

  // 1. OTP request validation.
  await test('otp request rejects an invalid email', async () => {
    const { status, body } = await postJson('/auth/otp/request', { email: 'not-an-email' });
    assert.equal(status, 400);
    assert.equal(body.error, 'invalid_email');
  });

  await test('otp request rejects a missing email', async () => {
    const { status } = await postJson('/auth/otp/request', {});
    assert.equal(status, 400);
  });

  // 2. OTP request success + hash-only storage (no plain OTP in the DB).
  let aliceOtp;
  await test('otp request succeeds and stores only the SHA-256 hash', async () => {
    const before = sentEmails.length;
    const { status, body } = await postJson('/auth/otp/request', { email: 'newuser@gmail.com' });
    assert.equal(status, 200);
    assert.equal(body.ok, true);
    assert.equal(sentEmails.length, before + 1);
    const mail = sentEmails[sentEmails.length - 1];
    assert.equal(mail.to, 'newuser@gmail.com');
    assert.match(mail.subject, /login code/i);
    aliceOtp = codeFromLastEmail();
    const row = await db.get(
      'SELECT * FROM email_otps WHERE email = ? ORDER BY id DESC LIMIT 1', ['newuser@gmail.com'],
    );
    assert.ok(row);
    assert.equal(row.otp_hash, hashOtp(aliceOtp));
    assert.equal(row.used, 0);
    assert.equal(row.attempts, 0);
    // The plain OTP must not appear anywhere in the stored row.
    assert.ok(!JSON.stringify(row).includes(aliceOtp), 'plain OTP leaked into the DB row');
    // Expiry is ~10 minutes out.
    const expiresIn = new Date(row.expires_at).getTime() - Date.now();
    assert.ok(expiresIn > 9 * 60 * 1000 && expiresIn <= 10 * 60 * 1000, `expiry off: ${expiresIn}ms`);
  });

  // 3. Rate limit: second OTP within 60s is rejected.
  await test('otp request rate limit: 1 per email per 60s', async () => {
    const { status, body } = await postJson('/auth/otp/request', { email: 'newuser@gmail.com' });
    assert.equal(status, 429);
    assert.equal(body.error, 'too_many_requests');
  });

  // 4. Rate limit: max 5 requests per email per hour (bypass the 60s rule
  // by resetting the in-memory timer between requests, as the module allows).
  await test('otp request rate limit: max 5 per email per hour', async () => {
    const email = 'hourly@gmail.com';
    for (let i = 0; i < 5; i += 1) {
      const entry = otpRequestLog.get(email);
      if (entry) entry.lastAt = 0;
      const { status } = await postJson('/auth/otp/request', { email });
      assert.equal(status, 200, `request ${i + 1} should succeed`);
    }
    const entry = otpRequestLog.get(email);
    if (entry) entry.lastAt = 0;
    const { status, body } = await postJson('/auth/otp/request', { email });
    assert.equal(status, 429);
    assert.equal(body.error, 'too_many_requests');
  });

  // 5. OTP verify: correct code creates the user and returns { user, token }.
  let newUserId;
  await test('otp verify with the correct code creates a user and returns a token', async () => {
    const { status, body } = await postJson('/auth/otp/verify', { email: 'newuser@gmail.com', otp: aliceOtp });
    assert.equal(status, 200);
    assert.equal(body.user.email, 'newuser@gmail.com');
    assert.equal(body.user.username, 'newuser');
    assert.ok(typeof body.token === 'string' && body.token.length > 20);
    newUserId = body.user.id;
  });

  // 6. OTP is single-use.
  await test('otp verify rejects a reused code', async () => {
    const { status, body } = await postJson('/auth/otp/verify', { email: 'newuser@gmail.com', otp: aliceOtp });
    assert.equal(status, 400);
    assert.equal(body.error, 'invalid_or_expired_otp');
  });

  // 7. Wrong OTPs increment attempts; after 5 wrong guesses the correct
  // code is also rejected.
  await test('otp verify: 5 wrong guesses lock the OTP out', async () => {
    await postJson('/auth/otp/request', { email: 'bob@gmail.com' });
    const correct = codeFromLastEmail();
    assert.notEqual(correct, '000000');
    for (let i = 0; i < 5; i += 1) {
      const { status, body } = await postJson('/auth/otp/verify', { email: 'bob@gmail.com', otp: '000000' });
      assert.equal(status, 400);
      assert.equal(body.error, 'invalid_or_expired_otp');
    }
    const row = await db.get(
      'SELECT * FROM email_otps WHERE email = ? ORDER BY id DESC LIMIT 1', ['bob@gmail.com'],
    );
    assert.equal(row.attempts, 5);
    const { status, body } = await postJson('/auth/otp/verify', { email: 'bob@gmail.com', otp: correct });
    assert.equal(status, 400);
    assert.equal(body.error, 'invalid_or_expired_otp');
  });

  // 8. Expired OTP is rejected.
  await test('otp verify rejects an expired code', async () => {
    const past = new Date(Date.now() - 60 * 1000).toISOString();
    await db.run(
      'INSERT INTO email_otps (email, otp_hash, expires_at, attempts, used) VALUES (?, ?, ?, 0, 0)',
      ['carol@gmail.com', hashOtp('123456'), past],
    );
    const { status, body } = await postJson('/auth/otp/verify', { email: 'carol@gmail.com', otp: '123456' });
    assert.equal(status, 400);
    assert.equal(body.error, 'invalid_or_expired_otp');
  });

  // 9. Malformed OTP is rejected with the generic error.
  await test('otp verify rejects a malformed code', async () => {
    const { status, body } = await postJson('/auth/otp/verify', { email: 'newuser@gmail.com', otp: '123' });
    assert.equal(status, 400);
    assert.equal(body.error, 'invalid_or_expired_otp');
  });

  // 10. Existing email logs in as the existing user (no duplicate account);
  // username clash gets a suffix.
  await test('otp verify for an existing email logs in as that user', async () => {
    await db.run(
      'INSERT INTO email_otps (email, otp_hash, expires_at, attempts, used) VALUES (?, ?, ?, 0, 0)',
      ['alice@example.com', hashOtp('654321'), new Date(Date.now() + 10 * 60 * 1000).toISOString()],
    );
    const { status, body } = await postJson('/auth/otp/verify', { email: 'alice@example.com', otp: '654321' });
    assert.equal(status, 200);
    assert.equal(body.user.id, aliceId);
    assert.equal(body.user.username, 'alice');
  });

  await test('new user whose derived username is taken gets a suffix', async () => {
    await db.run(
      'INSERT INTO email_otps (email, otp_hash, expires_at, attempts, used) VALUES (?, ?, ?, 0, 0)',
      ['alice@example.org', hashOtp('111222'), new Date(Date.now() + 10 * 60 * 1000).toISOString()],
    );
    const { status, body } = await postJson('/auth/otp/verify', { email: 'alice@example.org', otp: '111222' });
    assert.equal(status, 200);
    assert.equal(body.user.username, 'alice-1');
  });

  // 11. Email not configured -> 503 (separate app without a mailer, env unset).
  await test('otp request returns 503 when Gmail is not configured', async () => {
    const app2 = express();
    app2.use(express.json());
    app2.use(createOtpGoogleRouter({ db, signToken, publicUser }));
    const server2 = await new Promise((resolve) => { const s = app2.listen(0, () => resolve(s)); });
    const base2 = `http://127.0.0.1:${server2.address().port}`;
    const savedUser = process.env.GMAIL_USER;
    const savedPass = process.env.GMAIL_APP_PASSWORD;
    delete process.env.GMAIL_USER;
    delete process.env.GMAIL_APP_PASSWORD;
    try {
      const res = await fetch(`${base2}/auth/otp/request`, {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ email: 'unconfigured@gmail.com' }),
      });
      assert.equal(res.status, 503);
      assert.equal((await res.json()).error, 'email_not_configured');
    } finally {
      process.env.GMAIL_USER = savedUser;
      process.env.GMAIL_APP_PASSWORD = savedPass;
      server2.close();
    }
  });

  // 12. Google Sign-In: good token creates/logs in a user.
  let googleUserId;
  await test('google verify accepts a valid ID token and creates a user', async () => {
    const { status, body } = await postJson('/auth/google', { idToken: 'good-token' });
    assert.equal(status, 200);
    assert.equal(body.user.email, 'guser@gmail.com');
    assert.equal(body.user.username, 'guser');
    assert.ok(typeof body.token === 'string' && body.token.length > 20);
    googleUserId = body.user.id;
  });

  await test('google verify with the same token returns the same user', async () => {
    const { status, body } = await postJson('/auth/google', { idToken: 'good-token' });
    assert.equal(status, 200);
    assert.equal(body.user.id, googleUserId);
  });

  await test('google verify accepts accounts.google.com without https scheme', async () => {
    const { status } = await postJson('/auth/google', { idToken: 'accounts-google-no-scheme-iss' });
    assert.equal(status, 200);
  });

  // 13. Google Sign-In: all bad tokens rejected generically.
  const badTokens = [
    ['bad-aud', 'wrong audience'],
    ['expired', 'expired token'],
    ['unverified', 'unverified email'],
    ['bad-iss', 'wrong issuer'],
    ['bad-token', 'tokeninfo non-OK'],
    ['unknown-token', 'unknown token'],
  ];
  for (const [token, label] of badTokens) {
    await test(`google verify rejects ${label}`, async () => {
      const { status, body } = await postJson('/auth/google', { idToken: token });
      assert.equal(status, 401);
      assert.equal(body.error, 'invalid_google_token');
    });
  }

  await test('google verify rejects a missing idToken', async () => {
    const { status } = await postJson('/auth/google', {});
    assert.equal(status, 400);
  });

  await test('google verify returns 503 when GOOGLE_CLIENT_ID is not configured', async () => {
    const saved = process.env.GOOGLE_CLIENT_ID;
    delete process.env.GOOGLE_CLIENT_ID;
    try {
      const { status, body } = await postJson('/auth/google', { idToken: 'good-token' });
      assert.equal(status, 503);
      assert.equal(body.error, 'google_not_configured');
    } finally {
      process.env.GOOGLE_CLIENT_ID = saved;
    }
  });

  // 14. Unit checks: OTP format and hashing.
  await test('generateOtp always returns 6 digits', async () => {
    const { generateOtp } = require('./src/auth-otp-google');
    for (let i = 0; i < 50; i += 1) {
      assert.match(generateOtp(), /^\d{6}$/);
    }
  });

  await test('usernameFromEmail sanitizes the local-part', async () => {
    const { usernameFromEmail } = require('./src/auth-otp-google');
    assert.equal(usernameFromEmail('John.Doe+tag@Example.COM'), 'john.doetag');
    assert.equal(usernameFromEmail('a@b.com'), 'auser');
  });

  server.close();
  console.log(`\n${passed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
