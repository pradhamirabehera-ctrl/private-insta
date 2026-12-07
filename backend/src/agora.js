// Agora RTC token generation — Phase 5 (pure Node, no npm dependency).
//
// Implements the Agora RTC AccessToken ("006") algorithm (the same one
// the official agora-access-token SDKs implement) using only Node's
// built-in `crypto`:
//
//   token = "006" + base64(
//     packString(HMAC-SHA256(appCertificate,
//       packString(appId) + packUint32(issueTs) + packUint32(salt)
//       + packUint32(expireTs) + message))
//     + packUint32(crc32(channelName))
//     + packUint32(crc32(uid))
//     + packString(message) )
//
//   message = packString(channelName) + packString(uid)
//             + packMapUint32(privileges)
//
//   privileges: publisher -> {1: kJoinChannel, 2: kPublishAudioStream,
//                             3: kPublishVideoStream, 4: kPublishDataStream}
//               subscriber -> {1: kJoinChannel}
//   (privilege values are the per-privilege expiry timestamps.)
//
// This code path is ACTIVE ONLY when both AGORA_APP_ID and
// AGORA_APP_CERTIFICATE are set (see isAgoraConfigured()). With them
// unset the server stays in local-preview mode and no token is ever
// generated. The App Certificate must NEVER leave the server — the
// Flutter app only ever receives the short-lived token.
//
// IMPORTANT: this token builder has NOT been validated against a live
// Agora account — no Agora credentials exist for this project yet. The
// structure (prefix "006", base64 payload, HMAC) is self-verified by
// `node src/agora.js` (see the self-test at the bottom), but the first
// real join against Agora should be tested after creating a free Agora
// account and setting the env vars. Until then the token endpoint
// returns 503 and the app shows the local-preview banner.

const crypto = require('crypto');

const VERSION = '006';
const PRIVILEGE_JOIN_CHANNEL = 1;
const PRIVILEGE_PUBLISH_AUDIO = 2;
const PRIVILEGE_PUBLISH_VIDEO = 3;
const PRIVILEGE_PUBLISH_DATA = 4;

function isAgoraConfigured() {
  return Boolean(
    (process.env.AGORA_APP_ID || '').trim() &&
    (process.env.AGORA_APP_CERTIFICATE || '').trim(),
  );
}

// --- binary packing (little-endian, as in the Agora SDKs) -----------------

function packUint16(value) {
  const buf = Buffer.alloc(2);
  buf.writeUInt16LE(value & 0xffff, 0);
  return buf;
}

function packUint32(value) {
  const buf = Buffer.alloc(4);
  buf.writeUInt32LE(value >>> 0, 0);
  return buf;
}

function packString(str) {
  // Accept a Buffer as-is (binary, e.g. the HMAC signature); anything
  // else is encoded as UTF-8. NOTE: String(Buffer) would corrupt binary
  // bytes, so never coerce a Buffer through String().
  const body = Buffer.isBuffer(str) ? str : Buffer.from(String(str), 'utf8');
  return Buffer.concat([packUint16(body.length), body]);
}

function packMapUint32(map) {
  const entries = Object.entries(map);
  const parts = [packUint16(entries.length)];
  for (const [key, value] of entries) {
    parts.push(packUint16(Number(key)), packUint32(Number(value)));
  }
  return Buffer.concat(parts);
}

// --- CRC32 (IEEE 802.3, same table the Agora SDKs use) --------------------

const CRC32_TABLE = (() => {
  const table = new Int32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
    table[n] = c;
  }
  return table;
})();

function crc32(str) {
  const buf = Buffer.from(String(str), 'utf8');
  let crc = 0xffffffff;
  for (const byte of buf) crc = CRC32_TABLE[(crc ^ byte) & 0xff] ^ (crc >>> 8);
  return (crc ^ 0xffffffff) >>> 0;
}

// --- token builder ---------------------------------------------------------

/**
 * Build an Agora RTC token for `channelName` / `uid`.
 *
 * @param {string} appId
 * @param {string} appCertificate
 * @param {string} channelName
 * @param {number|string} uid — Agora RTC uid (uint32). Numeric user ids
 *   from this app's `users` table are used as-is.
 * @param {object} [opts]
 * @param {'publisher'|'subscriber'} [opts.role='subscriber']
 * @param {number} [opts.expireSeconds=3600] — token lifetime.
 * @param {object} [opts._fixed] — test-only overrides {issueTs, salt}.
 * @returns {{token: string, expireTs: number, issueTs: number}}
 */
function buildRtcToken(appId, appCertificate, channelName, uid, opts = {}) {
  const role = opts.role === 'publisher' ? 'publisher' : 'subscriber';
  const expireSeconds = Number(opts.expireSeconds) > 0 ? Number(opts.expireSeconds) : 3600;
  const issueTs = opts._fixed && opts._fixed.issueTs
    ? opts._fixed.issueTs
    : Math.floor(Date.now() / 1000);
  const salt = opts._fixed && typeof opts._fixed.salt === 'number'
    ? opts._fixed.salt
    : crypto.randomInt(1, 0xffffffff);
  const expireTs = issueTs + expireSeconds;
  const uidStr = String(uid);

  const privileges = { [PRIVILEGE_JOIN_CHANNEL]: expireTs };
  if (role === 'publisher') {
    privileges[PRIVILEGE_PUBLISH_AUDIO] = expireTs;
    privileges[PRIVILEGE_PUBLISH_VIDEO] = expireTs;
    privileges[PRIVILEGE_PUBLISH_DATA] = expireTs;
  }

  const message = Buffer.concat([
    packString(channelName),
    packString(uidStr),
    packMapUint32(privileges),
  ]);

  const toSign = Buffer.concat([
    packString(appId),
    packUint32(issueTs),
    packUint32(salt),
    packUint32(expireTs),
    message,
  ]);
  const signature = crypto
    .createHmac('sha256', Buffer.from(String(appCertificate), 'utf8'))
    .update(toSign)
    .digest();

  const content = Buffer.concat([
    packString(signature),
    packUint32(crc32(channelName)),
    packUint32(crc32(uidStr)),
    packString(message),
  ]);

  return {
    token: VERSION + content.toString('base64'),
    expireTs,
    issueTs,
  };
}

/** Convenience wrapper using the process env vars. Returns null when
 * Agora is not configured (local-preview mode). */
function buildRtcTokenFromEnv(channelName, uid, opts = {}) {
  if (!isAgoraConfigured()) return null;
  return buildRtcToken(
    process.env.AGORA_APP_ID.trim(),
    process.env.AGORA_APP_CERTIFICATE.trim(),
    channelName,
    uid,
    opts,
  );
}

module.exports = {
  VERSION,
  isAgoraConfigured,
  buildRtcToken,
  buildRtcTokenFromEnv,
  crc32,
  // Exported for the self-test / unit checks only.
  _packString: packString,
  _packUint32: packUint32,
};

// --- self-test: `node src/agora.js` ---------------------------------------
// Verifies structure without any Agora account: prefix, base64 payload,
// signature length, CRC fields, and an independent HMAC recomputation.
if (require.main === module) {
  const appId = '970CA35de60c44645bbae8a215061b33';
  const appCert = '5CFd2fd1755d40ecb72977518be15d3';
  const channel = 'test-channel';
  const uid = 2882341273;
  const fixed = { issueTs: 1700000000, salt: 123456789 };
  const { token, expireTs } = buildRtcToken(appId, appCert, channel, uid, {
    role: 'publisher',
    expireSeconds: 3600,
    _fixed: fixed,
  });
  const assert = require('assert');
  assert.strictEqual(token.slice(0, 3), '006', 'token must start with 006');
  assert.strictEqual(expireTs, fixed.issueTs + 3600);
  const content = Buffer.from(token.slice(3), 'base64');
  // content = packString(32-byte sig) + uint32 crcChannel + uint32 crcUid
  //           + packString(message)
  const sigLen = content.readUInt16LE(0);
  assert.strictEqual(sigLen, 32, 'HMAC-SHA256 signature is 32 bytes');
  const signature = content.subarray(2, 2 + sigLen);
  const crcChannel = content.readUInt32LE(2 + sigLen);
  const crcUid = content.readUInt32LE(2 + sigLen + 4);
  assert.strictEqual(crcChannel, crc32(channel));
  assert.strictEqual(crcUid, crc32(String(uid)));
  const msgLen = content.readUInt16LE(2 + sigLen + 8);
  const message = content.subarray(2 + sigLen + 8 + 2, 2 + sigLen + 8 + 2 + msgLen);
  // Independent HMAC recomputation over the signed value.
  const expectedSig = crypto.createHmac('sha256', Buffer.from(appCert, 'utf8'))
    .update(Buffer.concat([
      packString(appId),
      packUint32(fixed.issueTs),
      packUint32(fixed.salt),
      packUint32(expireTs),
      message,
    ]))
    .digest();
  assert.ok(signature.equals(expectedSig), 'signature must match recomputed HMAC');
  // Message must decode to channel + uid + 4 publisher privileges.
  const chLen = message.readUInt16LE(0);
  assert.strictEqual(message.subarray(2, 2 + chLen).toString('utf8'), channel);
  const uidOff = 2 + chLen;
  const uidLen = message.readUInt16LE(uidOff);
  assert.strictEqual(
    message.subarray(uidOff + 2, uidOff + 2 + uidLen).toString('utf8'),
    String(uid),
  );
  const privCount = message.readUInt16LE(uidOff + 2 + uidLen);
  assert.strictEqual(privCount, 4, 'publisher token carries 4 privileges');
  // Determinism with fixed inputs + role difference.
  const again = buildRtcToken(appId, appCert, channel, uid, {
    role: 'publisher', expireSeconds: 3600, _fixed: fixed,
  }).token;
  assert.strictEqual(again, token, 'fixed inputs must give a fixed token');
  const sub = buildRtcToken(appId, appCert, channel, uid, {
    role: 'subscriber', expireSeconds: 3600, _fixed: fixed,
  }).token;
  assert.notStrictEqual(sub, token, 'subscriber token must differ');
  console.log('agora.js self-test OK');
  console.log('sample publisher token:', token);
  console.log('(NOT validated against a live Agora account — no credentials exist.)');
}
