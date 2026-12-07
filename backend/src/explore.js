// Explore module (Agent 4) — Explore feed + search.
//
// ADDITIVE ONLY: this file is new. It does not edit server.js, db.js or
// storage.js. The coordinator / Agent 2 mounts it with:
//
//   const { createExploreRouter } = require('./src/explore');
//   app.use(createExploreRouter({ db }));
//
// That exposes:
//   GET /explore?tab=for_you|trending|recent&limit=50
//   GET /explore/trending      (alias for ?tab=trending)
//   GET /explore/recent        (alias for ?tab=recent)
//   GET /search?q=...&type=users|posts|hashtags|all
//
// /explore returns `{ tab, posts, reels }`: `posts` is the tab's post
// grid; `reels` is the newest reels (for the app's Reels strip —
// reels are not ranked by the tab, they are always newest-first).
//
// Algorithm (deliberately simple and explainable; no ML, no external
// service):
//   * Recent   — newest posts first.
//   * Trending — most-liked first, then most-commented, then newest.
//     (likes and comments are the only engagement signals stored.)
//   * For You  — a blend: score = likes*2 + comments, newest first
//     within similar scores. Implemented as
//     ORDER BY (like_count*2 + comment_count) DESC, created_at DESC.
//     It is not personalised per user yet — follow-graph personalisation
//     (boost posts from accounts you follow) is a documented follow-up
//     once the follows table is populated; the endpoint already accepts
//     an optional auth token for that future step.
//
// Search is case-insensitive in both dialects via LOWER(...) LIKE LOWER(?)
// (no ILIKE, which SQLite does not have). Hashtags are extracted from
// post captions in JS with /#([\p{L}\p{N}_]+)/u — no extra table yet;
// a dedicated hashtag index is a follow-up if search volume grows.
const express = require('express');

function postView(p) {
  return {
    id: p.id,
    user_id: p.user_id,
    image_url: p.image_url,
    caption: p.caption,
    created_at: p.created_at,
    author_username: p.author_username,
    author_avatar_url: p.author_avatar_url,
    like_count: Number(p.like_count),
    comment_count: Number(p.comment_count),
  };
}

const POST_SELECT = `
  SELECT p.*, u.username AS author_username, u.avatar_url AS author_avatar_url,
    (SELECT COUNT(*) FROM likes l WHERE l.post_id = p.id) AS like_count,
    (SELECT COUNT(*) FROM comments c WHERE c.post_id = p.id) AS comment_count
  FROM posts p JOIN users u ON u.id = p.user_id`;

function createExploreRouter({ db }) {
  const router = express.Router();

  const orderByFor = (tab) => tab === 'trending'
    ? 'ORDER BY like_count DESC, comment_count DESC, p.created_at DESC, p.id DESC'
    : tab === 'recent'
      ? 'ORDER BY p.created_at DESC, p.id DESC'
      : 'ORDER BY (like_count * 2 + comment_count) DESC, p.created_at DESC, p.id DESC';

  async function exploreTab(req, res, tab) {
    try {
      const limit = Math.min(Math.max(Number(req.query.limit) || 50, 1), 100);
      const posts = await db.all(`${POST_SELECT} ${orderByFor(tab)} LIMIT ${limit}`);
      // Newest reels for the app's Reels strip (same shape as GET /reels).
      let reels = [];
      try {
        reels = await db.all(
          `SELECT r.*, u.username AS author_username, u.avatar_url AS author_avatar_url,
             (SELECT COUNT(*) FROM reel_likes l WHERE l.reel_id = r.id) AS like_count,
             (SELECT COUNT(*) FROM reel_comments c WHERE c.reel_id = r.id) AS comment_count
           FROM reels r JOIN users u ON u.id = r.user_id
           ORDER BY r.created_at DESC, r.id DESC LIMIT 10`);
      } catch (e) {
        // Reels table not created yet (media router not mounted) — posts
        // still work; reels just come back empty.
        reels = [];
      }
      res.json({
        tab,
        posts: posts.map(postView),
        reels: reels.map((r) => ({
          id: r.id, user_id: r.user_id, video_url: r.video_url,
          thumbnail_url: r.thumbnail_url, caption: r.caption, music: r.music,
          duration_sec: Number(r.duration_sec), created_at: r.created_at,
          author_username: r.author_username, author_avatar_url: r.author_avatar_url,
          like_count: Number(r.like_count || 0), comment_count: Number(r.comment_count || 0),
        })),
      });
    } catch (e) {
      console.error(e);
      res.status(500).json({ error: 'Server error' });
    }
  }

  // GET /explore?tab=for_you|trending|recent
  router.get('/explore', async (req, res) => {
    const tab = ['for_you', 'trending', 'recent'].includes(req.query.tab)
      ? req.query.tab
      : 'for_you';
    return exploreTab(req, res, tab);
  });

  // Aliases so clients can use a plain path per tab.
  router.get('/explore/trending', (req, res) => exploreTab(req, res, 'trending'));
  router.get('/explore/recent', (req, res) => exploreTab(req, res, 'recent'));

  // GET /search?q=...&type=users|posts|hashtags|all
  router.get('/search', async (req, res) => {
    try {
      const q = String(req.query.q || '').trim();
      if (!q) return res.status(400).json({ error: 'q query parameter is required' });
      if (q.length > 100) return res.status(400).json({ error: 'q is too long (max 100 characters)' });
      const type = ['users', 'posts', 'hashtags', 'all'].includes(req.query.type)
        ? req.query.type
        : 'all';
      const like = `%${q.toLowerCase()}%`;
      const out = { q, type, users: [], posts: [], hashtags: [] };

      if (type === 'users' || type === 'all') {
        const users = await db.all(
          `SELECT id, username, avatar_url, bio, created_at FROM users
           WHERE LOWER(username) LIKE LOWER(?) ORDER BY username ASC LIMIT 20`, [like]);
        out.users = users.map((u) => ({
          id: u.id, username: u.username, avatar_url: u.avatar_url,
          bio: u.bio, created_at: u.created_at,
        }));
      }
      if (type === 'posts' || type === 'all' || type === 'hashtags') {
        const posts = await db.all(
          `${POST_SELECT} WHERE LOWER(p.caption) LIKE LOWER(?)
           ORDER BY p.created_at DESC, p.id DESC LIMIT 50`, [like]);
        out.posts = posts.map(postView);
      }
      if (type === 'hashtags' || type === 'all') {
        // Hashtag search: match the tag text inside captions, then count
        // how often each tag appears across all captions.
        const tagQuery = q.replace(/^#/, '').toLowerCase();
        const rows = await db.all(
          `SELECT caption FROM posts WHERE LOWER(caption) LIKE LOWER(?)`, [`%#${tagQuery}%`]);
        const counts = new Map();
        const tagRe = /#([\p{L}\p{N}_]+)/gu;
        for (const row of rows) {
          for (const m of String(row.caption || '').matchAll(tagRe)) {
            const tag = m[1].toLowerCase();
            if (tag.includes(tagQuery)) counts.set(tag, (counts.get(tag) || 0) + 1);
          }
        }
        out.hashtags = [...counts.entries()]
          .map(([tag, count]) => ({ tag, count }))
          .sort((a, b) => b.count - a.count)
          .slice(0, 20);
      }
      res.json(out);
    } catch (e) {
      console.error(e);
      res.status(500).json({ error: 'Server error' });
    }
  });

  return router;
}

module.exports = { createExploreRouter };
