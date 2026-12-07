const jwt = require('jsonwebtoken');

const JWT_SECRET = process.env.JWT_SECRET || 'change-me-in-production';

// In-memory revoked-token set for POST /auth/logout (JWTs are stateless, so
// logout = client discards the token + server refuses it until it expires).
// Single-instance only; for multi-instance deploy, move this to Redis.
const revoked = new Set();
function revokeToken(token) { revoked.add(token); }

function verifyToken(token) {
  if (!token || revoked.has(token)) return null;
  try { return jwt.verify(token, JWT_SECRET); } catch { return null; }
}

function signToken(user) {
  return jwt.sign({ id: user.id, username: user.username }, JWT_SECRET, { expiresIn: '7d' });
}

/** Require a valid Bearer token; sets req.user and req.token. */
function requireAuth(req, res, next) {
  const header = req.headers.authorization || '';
  const token = header.startsWith('Bearer ') ? header.slice(7) : null;
  const user = verifyToken(token);
  if (!user) return res.status(401).json({ error: 'Missing, revoked, invalid or expired token' });
  req.user = user;
  req.token = token;
  next();
}

/** Optional auth: sets req.user when a valid token is present, otherwise continues anon. */
function optionalAuth(req, res, next) {
  const header = req.headers.authorization || '';
  const token = header.startsWith('Bearer ') ? header.slice(7) : null;
  if (token) {
    const user = verifyToken(token);
    if (user) req.user = user;
  }
  next();
}

module.exports = { signToken, requireAuth, optionalAuth, revokeToken };
