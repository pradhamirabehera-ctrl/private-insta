require('dotenv').config();
const express = require('express');
const http = require('http');
const cors = require('cors');
const path = require('path');
const bcrypt = require('bcryptjs');
const multer = require('multer');
const crypto = require('crypto');

const db = require('./src/db');
const storage = require('./src/storage');
const { signToken, requireAuth, optionalAuth, revokeToken } = require('./src/auth');
const { seedIfEmpty } = require('./src/seed');
// Phase 3 (Stories / DM / Notifications) — mounted in main() via
// mountRealtime(); see src/realtime.js and MOUNTING-realtime.md.
const { mountRealtime } = require('./src/realtime');
// Phase 4 (Reels / Filters / Explore) — mounted in main() via
// ensureReelsTable() + createMediaRouter()/createExploreRouter();
// see src/media.js and src/explore.js.
const { createMediaRouter, ensureReelsTable } = require('./src/media');
const { createExploreRouter } = require('./src/explore');
// Phase 5 (Live + Shopping, Agent 5) — additive router; see src/live-shop.js.
const { liveShopRouter, ensureLiveShopTables } = require('./src/live-shop');
// Instagram integration (Phase 1: official OAuth) — additive router;
// see src/instagram.js.
const { createInstagramRouter, ensureInstagramTables } = require('./src/instagram');
// Gmail OTP login + Google Sign-In (server-side ID-token verification) —
// additive router; see src/auth-otp-google.js.
const { createOtpGoogleRouter, ensureOtpTables } = require('./src/auth-otp-google');
const { rateLimit } = require('./src/rateLimit');
const {
  isIntId, validateRegister, validateLogin,
  validateCaption, validateComment, validateBio,
} = require('./src/validate');

const app = express();
const PORT = process.env.PORT || 3000;

// Phase 3 notifier (like/comment/follow/follow-request notifications).
// Set in main() once mountRealtime() returns its `notify` function, which
// is bound to the live Socket.io instance. Until then (and in unit tests
// that never mount realtime) it stays null and notifications are skipped.
let notifyFn = null;
/** Best-effort in-app notification; never fails the request that triggered it. */
async function notifyUser(fields) {
  if (!notifyFn) return;
  try { await notifyFn(fields); } catch (e) { console.error('[notify] failed', e); }
}

app.use(cors());
app.use(express.json({ limit: '1mb' }));
app.use('/uploads', express.static(path.join(__dirname, 'uploads')));
// Phase 5 routes: /live/*, /products, /posts/:id/tags, /users/:id/shop.
app.use(liveShopRouter);

// Rate limiting (in-memory; swap for Redis in multi-instance deploy).
app.use(rateLimit({ windowMs: 15 * 60 * 1000, max: 300 }));
app.use('/auth', rateLimit({ windowMs: 15 * 60 * 1000, max: 30, message: 'Too many auth attempts, try again later' }));

// Uploads: memory storage — storage.saveFile() decides local disk vs R2.
const upload = multer({
  storage: multer.memoryStorage(),
  limits: { fileSize: 10 * 1024 * 1024 }, // 10 MB
  fileFilter: (req, file, cb) => {
    if (file.mimetype.startsWith('image/')) cb(null, true);
    else cb(new Error('Only image files are allowed'));
  },
});

function publicUser(u) {
  if (!u) return null;
  return {
    id: u.id, username: u.username, email: u.email,
    bio: u.bio ?? '', avatar_url: u.avatar_url,
    is_private: Boolean(u.is_private),
    created_at: u.created_at,
  };
}

/** Accepted-follow lookup (null when no follow row exists). */
async function followRow(followerId, followingId) {
  return db.get(
    'SELECT * FROM follows WHERE follower_id = ? AND following_id = ?',
    [followerId, followingId],
  );
}

/**
 * Privacy rule (Phase 2): a private account's posts are visible only to
 * the author and accepted followers; public accounts' posts are visible
 * to everyone (including anonymous viewers).
 */
async function canViewPosts(viewerId, author) {
  if (!author.is_private) return true;
  if (viewerId && viewerId === author.id) return true;
  if (!viewerId) return false;
  const f = await followRow(viewerId, author.id);
  return Boolean(f && f.status === 'accepted');
}

/** Shared profile payload: counts + the viewer's follow relationship. */
async function profilePayload(user, viewerId) {
  const counts = await db.get(`
    SELECT (SELECT COUNT(*) FROM posts WHERE user_id = ?) AS post_count,
           (SELECT COUNT(*) FROM likes WHERE user_id = ?) AS like_count,
           (SELECT COUNT(*) FROM follows WHERE following_id = ? AND status = 'accepted') AS follower_count,
           (SELECT COUNT(*) FROM follows WHERE follower_id = ? AND status = 'accepted') AS following_count`,
    [user.id, user.id, user.id, user.id]);
  const payload = {
    ...publicUser(user),
    post_count: Number(counts.post_count),
    like_count: Number(counts.like_count),
    follower_count: Number(counts.follower_count),
    following_count: Number(counts.following_count),
    is_following: false,
    follow_status: 'none', // 'none' | 'pending' | 'accepted'
  };
  if (viewerId && viewerId !== user.id) {
    const f = await followRow(viewerId, user.id);
    if (f) {
      payload.follow_status = f.status;
      payload.is_following = f.status === 'accepted';
    }
  }
  return payload;
}

function postView(p, me) {
  return {
    id: p.id, user_id: p.user_id, image_url: p.image_url, caption: p.caption,
    created_at: p.created_at, author_username: p.author_username,
    author_avatar_url: p.author_avatar_url, like_count: Number(p.like_count),
    comment_count: Number(p.comment_count), liked_by_me: Boolean(p.liked_by_me),
  };
}

async function getPostWithCounts(postId, me) {
  return db.get(`
    SELECT p.*, u.username AS author_username, u.avatar_url AS author_avatar_url,
      (SELECT COUNT(*) FROM likes l WHERE l.post_id = p.id) AS like_count,
      (SELECT COUNT(*) FROM comments c WHERE c.post_id = p.id) AS comment_count,
      EXISTS(SELECT 1 FROM likes l2 WHERE l2.post_id = p.id AND l2.user_id = ?) AS liked_by_me
    FROM posts p JOIN users u ON u.id = p.user_id
    WHERE p.id = ?`, [me, postId]);
}

// --- Health ---
app.get('/health', (req, res) => {
  res.json({ status: 'ok', db: db.isPostgres ? 'postgres' : 'sqlite', storage: storage.useR2 ? 'r2' : 'local' });
});

// --- Auth ---
app.post('/auth/register', async (req, res) => {
  try {
    const err = validateRegister(req.body);
    if (err) return res.status(400).json({ error: err });
    const { username, email, password } = req.body;
    const bioErr = validateBio(req.body.bio);
    if (bioErr) return res.status(400).json({ error: bioErr });
    const existing = await db.get('SELECT id FROM users WHERE username = ? OR email = ?', [username, email]);
    if (existing) return res.status(409).json({ error: 'username or email already taken' });
    const hash = await bcrypt.hash(password, 10); // bcrypt, never plain text
    const r = await db.run(
      'INSERT INTO users (username, email, password_hash, bio, is_private) VALUES (?, ?, ?, ?, ?)',
      [username, email, hash, String(req.body.bio || ''), req.body.is_private ? 1 : 0]);
    const user = await db.get('SELECT * FROM users WHERE id = ?', [r.lastID]);
    res.status(201).json({ user: publicUser(user), token: signToken(user) });
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
});

app.post('/auth/login', async (req, res) => {
  try {
    const err = validateLogin(req.body);
    if (err) return res.status(400).json({ error: err });
    const { username, password } = req.body;
    const user = await db.get('SELECT * FROM users WHERE username = ? OR email = ?', [username, username]);
    if (!user) return res.status(401).json({ error: 'Invalid credentials' });
    const ok = await bcrypt.compare(password, user.password_hash);
    if (!ok) return res.status(401).json({ error: 'Invalid credentials' });
    res.json({ user: publicUser(user), token: signToken(user) });
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
});

// JWTs are stateless: logout revokes this token server-side (in-memory set;
// move to Redis for multi-instance) and the client discards it.
app.post('/auth/logout', requireAuth, (req, res) => {
  revokeToken(req.token);
  res.json({ ok: true, message: 'Logged out' });
});

// --- Posts ---
// Feed: newest first, with author, like/comment counts, liked_by_me when authed.
// Private accounts' posts are hidden from non-followers (see canViewPosts).
app.get('/posts', optionalAuth, async (req, res) => {
  try {
    const me = req.user ? req.user.id : 0;
    const posts = await db.all(`
      SELECT p.*, u.username AS author_username, u.avatar_url AS author_avatar_url,
        (SELECT COUNT(*) FROM likes l WHERE l.post_id = p.id) AS like_count,
        (SELECT COUNT(*) FROM comments c WHERE c.post_id = p.id) AS comment_count,
        EXISTS(SELECT 1 FROM likes l2 WHERE l2.post_id = p.id AND l2.user_id = ?) AS liked_by_me
      FROM posts p JOIN users u ON u.id = p.user_id
      WHERE (NOT u.is_private OR u.id = ?
        OR EXISTS(SELECT 1 FROM follows f WHERE f.follower_id = ? AND f.following_id = u.id AND f.status = 'accepted'))
      ORDER BY p.created_at DESC, p.id DESC
      LIMIT 100`, [me, me, me]);
    res.json({ posts: posts.map(p => postView(p, me)) });
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
});

app.get('/posts/:id', optionalAuth, async (req, res) => {
  try {
    if (!isIntId(req.params.id)) return res.status(400).json({ error: 'Invalid post id' });
    const me = req.user ? req.user.id : 0;
    const post = await getPostWithCounts(Number(req.params.id), me);
    if (!post) return res.status(404).json({ error: 'Post not found' });
    const author = await db.get('SELECT * FROM users WHERE id = ?', [post.user_id]);
    if (!(await canViewPosts(me || null, author))) return res.status(403).json({ error: 'This account is private' });
    res.json(postView(post, me));
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
});

app.post('/posts', requireAuth, upload.single('image'), async (req, res) => {
  try {
    if (!req.file) return res.status(400).json({ error: 'image file is required (multipart field "image")' });
    const captionErr = validateCaption(req.body.caption);
    if (captionErr) return res.status(400).json({ error: captionErr });
    const ext = path.extname(req.file.originalname || '').toLowerCase() || '.jpg';
    const filename = `${Date.now()}-${crypto.randomBytes(6).toString('hex')}${ext}`;
    const imageUrl = await storage.saveFile(req.file.buffer, filename, req.file.mimetype);
    const caption = (req.body.caption || '').toString();
    const r = await db.run('INSERT INTO posts (user_id, image_url, caption) VALUES (?, ?, ?)',
      [req.user.id, imageUrl, caption]);
    const post = await db.get('SELECT * FROM posts WHERE id = ?', [r.lastID]);
    res.status(201).json({ ...post, author_username: req.user.username, like_count: 0, comment_count: 0, liked_by_me: false });
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
});

app.post('/posts/:id/like', requireAuth, async (req, res) => {
  try {
    if (!isIntId(req.params.id)) return res.status(400).json({ error: 'Invalid post id' });
    const postId = Number(req.params.id);
    const post = await db.get('SELECT id, user_id FROM posts WHERE id = ?', [postId]);
    if (!post) return res.status(404).json({ error: 'Post not found' });
    const existing = await db.get('SELECT id FROM likes WHERE user_id = ? AND post_id = ?', [req.user.id, postId]);
    let liked;
    if (existing) {
      await db.run('DELETE FROM likes WHERE id = ?', [existing.id]);
      liked = false;
    } else {
      await db.run('INSERT INTO likes (user_id, post_id) VALUES (?, ?)', [req.user.id, postId]);
      liked = true;
      // Phase 3: notify the post owner (skipped for own posts / disabled type).
      await notifyUser({
        userId: post.user_id, type: 'like', actorId: req.user.id,
        actorUsername: req.user.username, postId,
        text: `${req.user.username} liked your post`,
      });
    }
    const row = await db.get('SELECT COUNT(*) AS n FROM likes WHERE post_id = ?', [postId]);
    res.json({ post_id: postId, liked, like_count: Number(row.n) });
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
});

app.delete('/posts/:id/like', requireAuth, async (req, res) => {
  try {
    if (!isIntId(req.params.id)) return res.status(400).json({ error: 'Invalid post id' });
    const postId = Number(req.params.id);
    const post = await db.get('SELECT id FROM posts WHERE id = ?', [postId]);
    if (!post) return res.status(404).json({ error: 'Post not found' });
    await db.run('DELETE FROM likes WHERE user_id = ? AND post_id = ?', [req.user.id, postId]);
    const row = await db.get('SELECT COUNT(*) AS n FROM likes WHERE post_id = ?', [postId]);
    res.json({ post_id: postId, liked: false, like_count: Number(row.n) });
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
});

app.post('/posts/:id/comments', requireAuth, async (req, res) => {
  try {
    if (!isIntId(req.params.id)) return res.status(400).json({ error: 'Invalid post id' });
    const postId = Number(req.params.id);
    const err = validateComment(req.body && req.body.text);
    if (err) return res.status(400).json({ error: err });
    const post = await db.get('SELECT id, user_id FROM posts WHERE id = ?', [postId]);
    if (!post) return res.status(404).json({ error: 'Post not found' });
    const r = await db.run('INSERT INTO comments (user_id, post_id, text) VALUES (?, ?, ?)',
      [req.user.id, postId, String(req.body.text)]);
    const comment = await db.get(`
      SELECT c.*, u.username FROM comments c JOIN users u ON u.id = c.user_id WHERE c.id = ?`, [r.lastID]);
    // Phase 3: notify the post owner.
    await notifyUser({
      userId: post.user_id, type: 'comment', actorId: req.user.id,
      actorUsername: req.user.username, postId,
      text: `${req.user.username} commented on your post`,
    });
    res.status(201).json(comment);
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
});

app.get('/posts/:id/comments', async (req, res) => {
  try {
    if (!isIntId(req.params.id)) return res.status(400).json({ error: 'Invalid post id' });
    const postId = Number(req.params.id);
    const post = await db.get('SELECT id FROM posts WHERE id = ?', [postId]);
    if (!post) return res.status(404).json({ error: 'Post not found' });
    const comments = await db.all(`
      SELECT c.*, u.username FROM comments c JOIN users u ON u.id = c.user_id
      WHERE c.post_id = ? ORDER BY c.created_at ASC, c.id ASC`, [postId]);
    res.json({ comments });
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
});

// --- Users / Follow ---
// NOTE: /users/me must be declared before /users/:id, or Express would
// match "me" as an :id (and isIntId would reject it).
app.get('/users/me', requireAuth, async (req, res) => {
  try {
    const user = await db.get('SELECT * FROM users WHERE id = ?', [req.user.id]);
    if (!user) return res.status(404).json({ error: 'User not found' });
    res.json(await profilePayload(user, req.user.id));
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
});

app.get('/users/:id', optionalAuth, async (req, res) => {
  try {
    if (!isIntId(req.params.id)) return res.status(400).json({ error: 'Invalid user id' });
    const user = await db.get('SELECT * FROM users WHERE id = ?', [Number(req.params.id)]);
    if (!user) return res.status(404).json({ error: 'User not found' });
    res.json(await profilePayload(user, req.user ? req.user.id : null));
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
});

// Update own profile: bio, is_private, avatar_url.
app.patch('/users/me', requireAuth, async (req, res) => {
  try {
    const bioErr = validateBio(req.body.bio);
    if (bioErr) return res.status(400).json({ error: bioErr });
    const sets = [];
    const params = [];
    if (req.body.bio !== undefined) { sets.push('bio = ?'); params.push(String(req.body.bio)); }
    if (req.body.is_private !== undefined) { sets.push('is_private = ?'); params.push(req.body.is_private ? 1 : 0); }
    if (req.body.avatar_url !== undefined) { sets.push('avatar_url = ?'); params.push(String(req.body.avatar_url)); }
    if (!sets.length) return res.status(400).json({ error: 'Nothing to update (bio, is_private, avatar_url)' });
    params.push(req.user.id);
    await db.run(`UPDATE users SET ${sets.join(', ')} WHERE id = ?`, params);
    const user = await db.get('SELECT * FROM users WHERE id = ?', [req.user.id]);
    res.json(await profilePayload(user, req.user.id));
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
});

app.get('/users/:id/posts', optionalAuth, async (req, res) => {
  try {
    if (!isIntId(req.params.id)) return res.status(400).json({ error: 'Invalid user id' });
    const userId = Number(req.params.id);
    const user = await db.get('SELECT * FROM users WHERE id = ?', [userId]);
    if (!user) return res.status(404).json({ error: 'User not found' });
    const me = req.user ? req.user.id : null;
    if (!(await canViewPosts(me, user))) return res.status(403).json({ error: 'This account is private' });
    const meId = me || 0;
    const posts = await db.all(`
      SELECT p.*, u.username AS author_username, u.avatar_url AS author_avatar_url,
        (SELECT COUNT(*) FROM likes l WHERE l.post_id = p.id) AS like_count,
        (SELECT COUNT(*) FROM comments c WHERE c.post_id = p.id) AS comment_count,
        EXISTS(SELECT 1 FROM likes l2 WHERE l2.post_id = p.id AND l2.user_id = ?) AS liked_by_me
      FROM posts p JOIN users u ON u.id = p.user_id
      WHERE p.user_id = ? ORDER BY p.created_at DESC, p.id DESC`, [meId, userId]);
    res.json({ posts: posts.map(p => postView(p, meId)) });
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
});

// Follow: public account -> accepted immediately; private -> pending request.
app.post('/users/:id/follow', requireAuth, async (req, res) => {
  try {
    if (!isIntId(req.params.id)) return res.status(400).json({ error: 'Invalid user id' });
    const targetId = Number(req.params.id);
    if (targetId === req.user.id) return res.status(400).json({ error: 'You cannot follow yourself' });
    const target = await db.get('SELECT * FROM users WHERE id = ?', [targetId]);
    if (!target) return res.status(404).json({ error: 'User not found' });
    const existing = await followRow(req.user.id, targetId);
    if (existing) {
      return res.json({ user_id: targetId, follow_status: existing.status, is_following: existing.status === 'accepted' });
    }
    const status = target.is_private ? 'pending' : 'accepted';
    const r = await db.run('INSERT INTO follows (follower_id, following_id, status) VALUES (?, ?, ?)',
      [req.user.id, targetId, status]);
    // Phase 3: notify the target — a follow request for private accounts,
    // a new-follower notice for public ones.
    await notifyUser({
      userId: targetId, type: 'follow', actorId: req.user.id,
      actorUsername: req.user.username,
      text: status === 'pending'
        ? `${req.user.username} requested to follow you`
        : `${req.user.username} started following you`,
    });
    res.status(201).json({ id: r.lastID, user_id: targetId, follow_status: status, is_following: status === 'accepted' });
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
});

app.post('/users/:id/unfollow', requireAuth, async (req, res) => {
  try {
    if (!isIntId(req.params.id)) return res.status(400).json({ error: 'Invalid user id' });
    const targetId = Number(req.params.id);
    if (targetId === req.user.id) return res.status(400).json({ error: 'You cannot unfollow yourself' });
    await db.run('DELETE FROM follows WHERE follower_id = ? AND following_id = ?', [req.user.id, targetId]);
    res.json({ user_id: targetId, follow_status: 'none', is_following: false });
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
});

async function followList(req, res, column) {
  try {
    if (!isIntId(req.params.id)) return res.status(400).json({ error: 'Invalid user id' });
    const userId = Number(req.params.id);
    const user = await db.get('SELECT * FROM users WHERE id = ?', [userId]);
    if (!user) return res.status(404).json({ error: 'User not found' });
    const me = req.user ? req.user.id : null;
    // Follower/following lists of a private account are only visible to
    // the owner and accepted followers.
    if (user.is_private && me !== userId) {
      const f = me ? await followRow(me, userId) : null;
      if (!f || f.status !== 'accepted') return res.status(403).json({ error: 'This account is private' });
    }
    const other = column === 'follower_id' ? 'following_id' : 'follower_id';
    const rows = await db.all(`
      SELECT u.id, u.username, u.avatar_url, u.bio, u.is_private, u.created_at
      FROM follows f JOIN users u ON u.id = f.${other}
      WHERE f.${column} = ? AND f.status = 'accepted'
      ORDER BY u.username ASC`, [userId]);
    res.json({ users: rows.map(publicUser) });
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
}

app.get('/users/:id/followers', optionalAuth, (req, res) => followList(req, res, 'following_id'));
app.get('/users/:id/following', optionalAuth, (req, res) => followList(req, res, 'follower_id'));

// --- Follow requests (rows in `follows` with status='pending'; see the
// follow_requests VIEW in src/db.js). :id is the follows row id.
app.get('/follow-requests', requireAuth, async (req, res) => {
  try {
    const rows = await db.all(`
      SELECT f.id, f.follower_id AS requester_id, f.following_id AS target_id, f.created_at,
             u.username AS requester_username, u.avatar_url AS requester_avatar_url
      FROM follows f JOIN users u ON u.id = f.follower_id
      WHERE f.following_id = ? AND f.status = 'pending'
      ORDER BY f.created_at ASC, f.id ASC`, [req.user.id]);
    res.json({ requests: rows });
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
});

app.post('/follow-requests/:id/accept', requireAuth, async (req, res) => {
  try {
    if (!isIntId(req.params.id)) return res.status(400).json({ error: 'Invalid request id' });
    const row = await db.get('SELECT * FROM follows WHERE id = ?', [Number(req.params.id)]);
    if (!row) return res.status(404).json({ error: 'Follow request not found' });
    if (row.following_id !== req.user.id) return res.status(403).json({ error: 'Only the account owner can accept this request' });
    if (row.status !== 'pending') return res.status(409).json({ error: `Request is already ${row.status}` });
    await db.run("UPDATE follows SET status = 'accepted' WHERE id = ?", [row.id]);
    // Phase 3: tell the requester their follow request was accepted.
    await notifyUser({
      userId: row.follower_id, type: 'follow', actorId: req.user.id,
      actorUsername: req.user.username,
      text: `${req.user.username} accepted your follow request`,
    });
    res.json({ id: row.id, requester_id: row.follower_id, follow_status: 'accepted', is_following: true });
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
});

app.post('/follow-requests/:id/reject', requireAuth, async (req, res) => {
  try {
    if (!isIntId(req.params.id)) return res.status(400).json({ error: 'Invalid request id' });
    const row = await db.get('SELECT * FROM follows WHERE id = ?', [Number(req.params.id)]);
    if (!row) return res.status(404).json({ error: 'Follow request not found' });
    if (row.following_id !== req.user.id) return res.status(403).json({ error: 'Only the account owner can reject this request' });
    if (row.status !== 'pending') return res.status(409).json({ error: `Request is already ${row.status}` });
    await db.run('DELETE FROM follows WHERE id = ?', [row.id]);
    res.json({ id: row.id, requester_id: row.follower_id, follow_status: 'rejected' });
  } catch (e) { console.error(e); res.status(500).json({ error: 'Server error' }); }
});

// Multer / upload errors
app.use((err, req, res, next) => {
  if (err instanceof multer.MulterError || err.message === 'Only image files are allowed') {
    return res.status(400).json({ error: err.message });
  }
  next(err);
});

async function main() {
  await db.init();
  await ensureLiveShopTables();
  // Instagram integration: creates the instagram_accounts table.
  await ensureInstagramTables();
  // Gmail OTP + Google Sign-In: creates the email_otps table.
  await ensureOtpTables();
  // Phase 4: creates the reels (+ reel_likes/reel_comments) tables and
  // mounts /reels, /media/process-image, /explore, /search.
  await ensureReelsTable();
  // Instagram integration: /auth/instagram/*, /instagram/*.
  app.use(createInstagramRouter({ db, storage, requireAuth, validateCaption }));
  // Gmail OTP login + Google Sign-In: /auth/otp/*, /auth/google.
  app.use(createOtpGoogleRouter({ db, signToken, publicUser }));
  app.use(createMediaRouter({ db, storage, requireAuth, optionalAuth, validateComment, isIntId }));
  app.use(createExploreRouter({ db }));
  // Phase 3: creates stories/messages/notifications tables, mounts
  // /stories, /conversations (+ /chats alias), /notifications, attaches
  // Socket.io to the HTTP server, and starts the hourly story-expiry job.
  const server = http.createServer(app);
  const { notify } = await mountRealtime(app, server);
  notifyFn = notify;
  await seedIfEmpty();
  server.listen(PORT, () => {
    console.log(`Private Insta backend listening on http://localhost:${PORT} (db=${db.isPostgres ? 'postgres' : 'sqlite'}, storage=${storage.useR2 ? 'r2' : 'local'})`);
  });
}
if (require.main === module) main();
module.exports = app;
