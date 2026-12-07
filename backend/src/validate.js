// Input validation helpers (Agent 2 — Backend Core API).
// No new dependencies; pure functions returning an error string or null.
const USERNAME_RE = /^[A-Za-z0-9._]{3,30}$/;
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;

function isIntId(v) {
  const n = Number(v);
  return Number.isInteger(n) && n > 0;
}

function validateRegister(body) {
  const { username, email, password } = body || {};
  if (!username || !email || !password) return 'username, email and password are required';
  if (!USERNAME_RE.test(username)) return 'username must be 3-30 chars: letters, digits, _ or .';
  if (!EMAIL_RE.test(email)) return 'email is not valid';
  if (password.length < 6) return 'password must be at least 6 characters';
  if (password.length > 128) return 'password must be at most 128 characters';
  return null;
}

function validateLogin(body) {
  const { username, password } = body || {};
  if (!username || !password) return 'username and password are required';
  return null;
}

function validateCaption(caption) {
  if (caption != null && String(caption).length > 2200) return 'caption must be at most 2200 characters';
  return null;
}

function validateComment(text) {
  if (!text || !String(text).trim()) return 'text is required';
  if (String(text).length > 1000) return 'comment must be at most 1000 characters';
  return null;
}

function validateBio(bio) {
  if (bio != null && String(bio).length > 150) return 'bio must be at most 150 characters';
  return null;
}

module.exports = { isIntId, validateRegister, validateLogin, validateCaption, validateComment, validateBio };
