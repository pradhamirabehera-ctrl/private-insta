// Tiny in-memory rate limiter (Agent 2 — Backend Core API).
// No new dependency: per-key sliding window. For a multi-instance deploy,
// replace with Redis (REDIS_URL) — same middleware signature.
// Limits are generous for local dev; tighten in production via env.
const windows = new Map(); // key -> { count, resetAt }

function rateLimit({ windowMs, max, message }) {
  return (req, res, next) => {
    const key = `${req.ip || 'unknown'}:${req.baseUrl || ''}${req.path}`;
    const now = Date.now();
    let w = windows.get(key);
    if (!w || now > w.resetAt) {
      w = { count: 0, resetAt: now + windowMs };
      windows.set(key, w);
    }
    w.count += 1;
    if (w.count > max) {
      const retryAfter = Math.ceil((w.resetAt - now) / 1000);
      res.set('Retry-After', String(retryAfter));
      return res.status(429).json({ error: message || 'Too many requests, try again later' });
    }
    next();
  };
}

// Prune stale windows every 5 minutes so the map does not grow forever.
setInterval(() => {
  const now = Date.now();
  for (const [k, w] of windows) if (now > w.resetAt) windows.delete(k);
}, 5 * 60 * 1000).unref();

module.exports = { rateLimit };
