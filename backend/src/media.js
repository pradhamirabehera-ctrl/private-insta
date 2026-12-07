// Media module (Agent 4) — Reels + server-side image processing.
//
// ADDITIVE ONLY: this file is new. It does not edit server.js, db.js or
// storage.js. The coordinator / Agent 2 mounts it with:
//
//   const { createMediaRouter, ensureReelsTable } = require('./src/media');
//   // ... after db.init() in main():
//   await ensureReelsTable();
//   app.use(createMediaRouter({ db, storage, requireAuth, optionalAuth, validateComment, isIntId }));
//
// That exposes:
//   POST /reels                  (auth, multipart field "video", up to 60 s)
//   GET  /reels                  (public, newest first, with like/comment counts)
//   GET  /reels/:id              (public)
//   POST /reels/:id/like        (auth, toggle — like posts)
//   DELETE /reels/:id/like      (auth, unlike)
//   GET  /reels/:id/comments    (public)
//   POST /reels/:id/comments    (auth)
//   DELETE /reels/:id           (auth, owner only)
//   POST /media/process-image    (auth, multipart field "image", optional
//                                width / quality / filter query params)
//
// Storage: local uploads/ when R2 is not configured, R2 when it is —
// decided by storage.saveFile(), exactly like posts. No external service
// is contacted by this module.
//
// Video compression (FFmpeg, local binary — `ffmpeg` 8.x is installed in
// this environment; nothing is uploaded to a cloud transcoder):
//   ffmpeg -y -i input.mp4 -vf scale='min(720,iw)':-2 \
//     -c:v libx264 -preset veryfast -crf 28 -movflags +faststart \
//     -c:a aac -b:a 128k output.mp4
//   ffprobe -v error -show_entries format=duration -of json input.mp4
//   ffmpeg -y -i input.mp4 -ss 1 -vframes 1 -q:v 3 thumb.jpg   (thumbnail)
// Compression runs only when ffmpeg is present AND MEDIA_COMPRESS is not
// '0'; otherwise the upload is stored as-is and the response notes
// `compressed: false`. Set MEDIA_COMPRESS=0 to skip it deliberately.
//
// Image processing (POST /media/process-image):
//   1. Sharp, if installed (`npm install sharp`) — resize + JPEG encode.
//   2. Else FFmpeg, if present — scale + JPEG encode.
//   3. Else the original bytes are stored unchanged.
// Sharp is NOT a dependency in package.json on purpose: it needs a native
// build and must not break `npm install` for the core backend. The
// `filter` param (grayscale|sepia|vintage|none) is applied server-side
// only when Sharp is available; otherwise it is recorded in the response
// as `filter_applied: false` and the client-side preview (ColorFiltered,
// see app/lib/features/filters/) is the source of truth for the look.
const express = require('express');
const multer = require('multer');
const crypto = require('crypto');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFile } = require('child_process');
const { promisify } = require('util');

const execFileAsync = promisify(execFile);

const MAX_DURATION_SEC = 60;
const MAX_VIDEO_BYTES = 100 * 1024 * 1024; // 100 MB — video, unlike 10 MB images
const MAX_IMAGE_BYTES = 10 * 1024 * 1024;

let _ffmpegCache = null;
/** True when a local `ffmpeg` binary is callable. Cached after first check. */
function ffmpegAvailable() {
  if (_ffmpegCache !== null) return _ffmpegCache;
  try {
    require('child_process').execFileSync('ffmpeg', ['-version'], { stdio: 'ignore', timeout: 5000 });
    _ffmpegCache = true;
  } catch {
    _ffmpegCache = false;
  }
  return _ffmpegCache;
}

function tmpPath(ext) {
  return path.join(os.tmpdir(), `private-insta-${Date.now()}-${crypto.randomBytes(4).toString('hex')}${ext}`);
}

// Duration + dimensions are probed with ffprobe (local binary):
//   ffprobe -v error -show_entries format=duration:stream=width,height
//     -of json input.mp4
// The 60 s limit is enforced server-side on the PROBED duration (the
// trimmed clip's duration when trim_start/trim_end are given); the
// client's duration_sec field is only a fallback when ffprobe is
// unavailable. Aspect: 9:16 vertical is recommended, not enforced —
// the upload response reports `aspect_ratio` (width/height, e.g. 0.56
// for 9:16) and an `aspect_note` when the clip is landscape, so the
// client can warn instead of rejecting a usable video.
async function probeVideo(buffer) {
  const input = tmpPath('.mp4');
  try {
    fs.writeFileSync(input, buffer);
    const { stdout } = await execFileAsync('ffprobe', [
      '-v', 'error',
      '-show_entries', 'format=duration:stream=width,height,codec_type',
      '-of', 'json', input,
    ], { timeout: 30000 });
    const parsed = JSON.parse(stdout);
    const duration = Number(parsed.format?.duration);
    const videoStream = (parsed.streams || []).find((s) => s.codec_type === 'video');
    return {
      durationSec: Number.isFinite(duration) ? duration : null,
      width: videoStream ? Number(videoStream.width) || null : null,
      height: videoStream ? Number(videoStream.height) || null : null,
    };
  } catch {
    return { durationSec: null, width: null, height: null };
  } finally {
    try { fs.unlinkSync(input); } catch { /* already gone */ }
  }
}

/**
 * Compress a video buffer to <=720px wide H.264/AAC, faststart for
 * progressive playback. Optional trim: { trimStart, trimEnd } in seconds
 * (from the Reels upload screen's trim sliders) is applied with
 * `-ss <start> -t <end-start>` before encoding. The original buffer is
 * returned untouched when compression is disabled or FFmpeg is missing.
 * Returns { buffer, compressed: boolean }.
 */
async function compressVideo(buffer, { trimStart = 0, trimEnd = null } = {}) {
  const start = Math.max(Number(trimStart) || 0, 0);
  const end = trimEnd != null ? Number(trimEnd) : null;
  const trimmed = end != null && end > start;
  if ((process.env.MEDIA_COMPRESS === '0' || !ffmpegAvailable()) && !trimmed) {
    return { buffer, compressed: false };
  }
  if (!ffmpegAvailable()) return { buffer, compressed: false }; // cannot trim without FFmpeg
  const input = tmpPath('.mp4');
  const output = tmpPath('-compressed.mp4');
  try {
    fs.writeFileSync(input, buffer);
    const args = ['-y'];
    if (start > 0) args.push('-ss', String(start));
    args.push('-i', input);
    if (trimmed) args.push('-t', String(end - start));
    args.push(
      '-vf', "scale='min(720,iw)':-2",
      '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '28',
      '-movflags', '+faststart',
      '-c:a', 'aac', '-b:a', '128k',
      output,
    );
    await execFileAsync('ffmpeg', args, { timeout: 120000 });
    const out = fs.readFileSync(output);
    // Never make the file bigger: keep the original if compression grew it.
    return out.length < buffer.length
      ? { buffer: out, compressed: true }
      : { buffer, compressed: false };
  } catch (e) {
    console.error('Video compression failed, storing original:', e.message);
    return { buffer, compressed: false };
  } finally {
    for (const f of [input, output]) { try { fs.unlinkSync(f); } catch { /* ignore */ } }
  }
}

/**
 * Extract a JPEG thumbnail (~1s in, or halfway for clips shorter than
 * 1s — seeking to exactly 1s in a 1s clip yields no frame).
 * Returns a Buffer, or null.
 */
async function makeThumbnail(buffer, durationSec = 0) {
  if (!ffmpegAvailable()) return null;
  const input = tmpPath('.mp4');
  const output = tmpPath('.jpg');
  const ss = durationSec > 1 ? '1' : String(Math.max(durationSec / 2, 0.1));
  try {
    fs.writeFileSync(input, buffer);
    await execFileAsync('ffmpeg', ['-y', '-i', input, '-ss', ss, '-vframes', '1', '-q:v', '3', output],
      { timeout: 30000 });
    return fs.readFileSync(output);
  } catch {
    return null;
  } finally {
    for (const f of [input, output]) { try { fs.unlinkSync(f); } catch { /* ignore */ } }
  }
}

const SHARP_FILTERS = {
  grayscale: (img) => img.grayscale(),
  sepia: (img) => img.tint({ r: 112, g: 66, b: 20 }).modulate({ saturation: 0.7 }),
  vintage: (img) => img.modulate({ brightness: 1.05, saturation: 0.8 }).tint({ r: 255, g: 240, b: 200 }),
  none: (img) => img,
};

/**
 * Resize/compress an image, applying brightness (-100..100),
 * contrast (0..200, 100 = unchanged) and saturation (0..200).
 * Sharp first (if installed — also honours the named `filter`),
 * FFmpeg second (honours the adjustments via the `eq` filter, but not
 * the named filter), original bytes last.
 * Returns { buffer, engine: 'sharp'|'ffmpeg'|'none', filterApplied }.
 */
async function processImage(buffer, {
  width = 1080, quality = 80, filter = 'none',
  brightness = 0, contrast = 100, saturation = 100,
} = {}) {
  const w = Math.min(Math.max(Number(width) || 1080, 16), 4096);
  const q = Math.min(Math.max(Number(quality) || 80, 10), 100);
  const b = Math.min(Math.max(Number(brightness) || 0, -100), 100) / 100; // -1..1
  const c = Math.min(Math.max(Number(contrast) || 100, 0), 200) / 100;     // 0..2
  const s = Math.min(Math.max(Number(saturation) || 100, 0), 200) / 100;   // 0..2
  try {
    const sharp = require('sharp'); // lazy: optional dependency, may be absent
    let img = sharp(buffer).resize({ width: w, withoutEnlargement: true });
    const apply = SHARP_FILTERS[filter] || SHARP_FILTERS.none;
    img = apply(img);
    // Sharp: modulate brightness/saturation, linear() for contrast
    // (out = in*c + 128*(1-c)).
    img = img.modulate({ brightness: 1 + b, saturation: s }).linear(c, 128 * (1 - c));
    const out = await img.jpeg({ quality: q }).toBuffer();
    return { buffer: out, engine: 'sharp', filterApplied: filter !== 'none' };
  } catch (e) {
    if (e && e.code !== 'MODULE_NOT_FOUND') console.error('Sharp failed, trying FFmpeg:', e.message);
  }
  if (ffmpegAvailable()) {
    const input = tmpPath('.jpg');
    const output = tmpPath('-processed.jpg');
    try {
      fs.writeFileSync(input, buffer);
      // eq=brightness (-1..1) : contrast (0..2) : saturation (0..2)
      const vf = `scale='min(${w},iw)':-2,eq=brightness=${b}:contrast=${c}:saturation=${s}`;
      await execFileAsync('ffmpeg', ['-y', '-i', input, '-vf', vf,
        '-q:v', String(Math.round((100 - q) / 10) + 2), output], { timeout: 30000 });
      return { buffer: fs.readFileSync(output), engine: 'ffmpeg', filterApplied: false };
    } catch (err) {
      console.error('FFmpeg image processing failed, storing original:', err.message);
    } finally {
      for (const f of [input, output]) { try { fs.unlinkSync(f); } catch { /* ignore */ } }
    }
  }
  return { buffer, engine: 'none', filterApplied: false };
}

/** Create the `reels` table if missing (both dialects, like db.js).
 * One statement per db.run(): SQLite's prepare().run() executes only
 * the first statement of a multi-statement string, so bundling
 * CREATE TABLE + CREATE INDEX in one call silently drops the rest
 * (that is why the original Agent 4 version never created the
 * indexes — and why reel_likes/reel_comments must be separate calls). */
async function ensureReelsTable() {
  const db = require('./db');
  const idType = db.isPostgres ? 'SERIAL PRIMARY KEY' : 'INTEGER PRIMARY KEY AUTOINCREMENT';
  const tsType = db.isPostgres ? 'TIMESTAMPTZ NOT NULL DEFAULT NOW()' : "TEXT NOT NULL DEFAULT (datetime('now'))";
  const statements = [
    `CREATE TABLE IF NOT EXISTS reels (
      id ${idType},
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      video_url TEXT NOT NULL,
      thumbnail_url TEXT,
      caption TEXT DEFAULT '',
      music TEXT DEFAULT '',
      duration_sec REAL NOT NULL DEFAULT 0,
      created_at ${tsType}
    )`,
    `CREATE INDEX IF NOT EXISTS idx_reels_created ON reels(created_at DESC)`,
    `CREATE INDEX IF NOT EXISTS idx_reels_user ON reels(user_id)`,
    // Reel likes/comments mirror posts (likes/comments tables use a
    // NOT NULL post_id, so reels get their own tables rather than
    // reusing them with a NULL post_id).
    `CREATE TABLE IF NOT EXISTS reel_likes (
      id ${idType},
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      reel_id INTEGER NOT NULL REFERENCES reels(id) ON DELETE CASCADE,
      created_at ${tsType},
      UNIQUE (user_id, reel_id)
    )`,
    `CREATE TABLE IF NOT EXISTS reel_comments (
      id ${idType},
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      reel_id INTEGER NOT NULL REFERENCES reels(id) ON DELETE CASCADE,
      text TEXT NOT NULL,
      created_at ${tsType}
    )`,
    `CREATE INDEX IF NOT EXISTS idx_reel_likes_reel ON reel_likes(reel_id)`,
    `CREATE INDEX IF NOT EXISTS idx_reel_comments_reel ON reel_comments(reel_id)`,
  ];
  for (const sql of statements) await db.run(sql);
}

function reelView(r) {
  return {
    id: r.id,
    user_id: r.user_id,
    video_url: r.video_url,
    thumbnail_url: r.thumbnail_url,
    caption: r.caption,
    music: r.music,
    duration_sec: Number(r.duration_sec),
    created_at: r.created_at,
    author_username: r.author_username,
    author_avatar_url: r.author_avatar_url,
    like_count: Number(r.like_count || 0),
    comment_count: Number(r.comment_count || 0),
    liked_by_me: Boolean(r.liked_by_me),
  };
}

// SELECT fragment shared by GET /reels and GET /reels/:id: counts +
// liked_by_me (0 when anonymous — optionalAuth leaves req.user unset).
const REEL_SELECT = `
  SELECT r.*, u.username AS author_username, u.avatar_url AS author_avatar_url,
    (SELECT COUNT(*) FROM reel_likes l WHERE l.reel_id = r.id) AS like_count,
    (SELECT COUNT(*) FROM reel_comments c WHERE c.reel_id = r.id) AS comment_count,
    EXISTS(SELECT 1 FROM reel_likes l2 WHERE l2.reel_id = r.id AND l2.user_id = ?) AS liked_by_me
  FROM reels r JOIN users u ON u.id = r.user_id`;

function createMediaRouter({ db, storage, requireAuth, optionalAuth, validateComment, isIntId }) {
  // Mounted by the coordinator with the Phase 1/2 helpers; fall back to
  // permissive defaults only so the router still works standalone in tests.
  const auth = optionalAuth || ((req, res, next) => next());
  const checkId = isIntId || ((v) => Number.isInteger(Number(v)) && Number(v) > 0);
  const checkComment = validateComment || ((t) => (!t || !String(t).trim() ? 'text is required' : null));
  const router = express.Router();

  const videoUpload = multer({
    storage: multer.memoryStorage(),
    limits: { fileSize: MAX_VIDEO_BYTES },
    fileFilter: (req, file, cb) => {
      // Some clients (curl, older pickers) send application/octet-stream,
      // so also accept by extension as a fallback.
      const ext = path.extname(file.originalname || '').toLowerCase();
      if (file.mimetype.startsWith('video/') || ['.mp4', '.mov', '.webm', '.mkv', '.m4v'].includes(ext)) cb(null, true);
      else cb(new Error('Only video files are allowed'));
    },
  });

  const imageUpload = multer({
    storage: multer.memoryStorage(),
    limits: { fileSize: MAX_IMAGE_BYTES },
    fileFilter: (req, file, cb) => {
      const ext = path.extname(file.originalname || '').toLowerCase();
      if (file.mimetype.startsWith('image/') || ['.jpg', '.jpeg', '.png', '.webp', '.gif'].includes(ext)) cb(null, true);
      else cb(new Error('Only image files are allowed'));
    },
  });

  // POST /reels — upload a short vertical video (<=60 s, 9:16 recommended).
  // Optional fields: caption, music, duration_sec, trim_start, trim_end
  // (seconds — trims the clip server-side with FFmpeg before storing).
  router.post('/reels', requireAuth, videoUpload.single('video'), async (req, res) => {
    try {
      if (!req.file) return res.status(400).json({ error: 'video file is required (multipart field "video")' });
      const clientDuration = Number(req.body.duration_sec);
      // Duration is probed server-side with ffprobe when available; the
      // client-supplied duration_sec is only a fallback (a client can lie
      // about it, ffprobe cannot).
      const probed = ffmpegAvailable() ? await probeVideo(req.file.buffer) : { durationSec: null, width: null, height: null };
      const trimStart = Math.max(Number(req.body.trim_start) || 0, 0);
      const trimEndRaw = Number(req.body.trim_end);
      const trimEnd = Number.isFinite(trimEndRaw) && trimEndRaw > trimStart ? trimEndRaw : null;
      const fullDuration = probed.durationSec ?? (Number.isFinite(clientDuration) ? clientDuration : 0);
      // The stored clip is the trimmed range, so the 60 s limit applies to it.
      const duration = trimEnd != null ? Math.min(fullDuration - trimStart, trimEnd - trimStart) : fullDuration;
      if (duration > MAX_DURATION_SEC) {
        return res.status(400).json({ error: `Reels are limited to ${MAX_DURATION_SEC} seconds (got ${duration.toFixed(1)}s)` });
      }
      if (trimEnd != null && duration <= 0) {
        return res.status(400).json({ error: 'Invalid trim range' });
      }
      // 9:16 vertical is recommended, not enforced: report the aspect so
      // the client can warn on landscape clips instead of rejecting them.
      const aspectRatio = probed.width && probed.height
        ? Math.round((probed.width / probed.height) * 100) / 100
        : null;
      const aspectNote = aspectRatio == null ? null
        : aspectRatio <= 1 ? 'vertical (9:16 recommended)'
        : 'landscape — 9:16 vertical recommended for reels';
      const { buffer, compressed } = await compressVideo(req.file.buffer, { trimStart, trimEnd });
      const ext = path.extname(req.file.originalname || '').toLowerCase() || '.mp4';
      const filename = `${Date.now()}-${crypto.randomBytes(6).toString('hex')}${ext}`;
      const videoUrl = await storage.saveFile(buffer, filename, 'video/mp4');
      let thumbnailUrl = null;
      const thumb = await makeThumbnail(buffer, duration);
      if (thumb) {
        const thumbName = filename.replace(/\.[^.]+$/, '-thumb.jpg');
        thumbnailUrl = await storage.saveFile(thumb, thumbName, 'image/jpeg');
      }
      const caption = String(req.body.caption || '').slice(0, 500);
      const music = String(req.body.music || '').slice(0, 200);
      const r = await db.run(
        'INSERT INTO reels (user_id, video_url, thumbnail_url, caption, music, duration_sec) VALUES (?, ?, ?, ?, ?, ?)',
        [req.user.id, videoUrl, thumbnailUrl, caption, music, duration]
      );
      const reel = await db.get(
        `${REEL_SELECT} WHERE r.id = ?`, [req.user.id, r.lastID]);
      res.status(201).json({
        ...reelView(reel),
        compressed,
        duration_source: probed.durationSec != null ? 'ffprobe' : 'client',
        aspect_ratio: aspectRatio,
        aspect_note: aspectNote,
      });
    } catch (e) {
      console.error(e);
      res.status(500).json({ error: 'Server error' });
    }
  });

  // GET /reels — newest first, with author. ?limit= (default 50, max 100)
  router.get('/reels', auth, async (req, res) => {
    try {
      const me = req.user ? req.user.id : 0;
      const limit = Math.min(Math.max(Number(req.query.limit) || 50, 1), 100);
      const reels = await db.all(
        `${REEL_SELECT} ORDER BY r.created_at DESC, r.id DESC LIMIT ${limit}`, [me]);
      res.json({ reels: reels.map(reelView) });
    } catch (e) {
      console.error(e);
      res.status(500).json({ error: 'Server error' });
    }
  });

  router.get('/reels/:id', auth, async (req, res) => {
    try {
      if (!checkId(req.params.id)) return res.status(400).json({ error: 'Invalid reel id' });
      const me = req.user ? req.user.id : 0;
      const reel = await db.get(`${REEL_SELECT} WHERE r.id = ?`, [me, Number(req.params.id)]);
      if (!reel) return res.status(404).json({ error: 'Reel not found' });
      res.json(reelView(reel));
    } catch (e) {
      console.error(e);
      res.status(500).json({ error: 'Server error' });
    }
  });

  // POST /reels/:id/like — toggle, mirroring POST /posts/:id/like.
  router.post('/reels/:id/like', requireAuth, async (req, res) => {
    try {
      if (!checkId(req.params.id)) return res.status(400).json({ error: 'Invalid reel id' });
      const reelId = Number(req.params.id);
      const reel = await db.get('SELECT id, user_id FROM reels WHERE id = ?', [reelId]);
      if (!reel) return res.status(404).json({ error: 'Reel not found' });
      const existing = await db.get('SELECT id FROM reel_likes WHERE user_id = ? AND reel_id = ?', [req.user.id, reelId]);
      let liked;
      if (existing) {
        await db.run('DELETE FROM reel_likes WHERE id = ?', [existing.id]);
        liked = false;
      } else {
        await db.run('INSERT INTO reel_likes (user_id, reel_id) VALUES (?, ?)', [req.user.id, reelId]);
        liked = true;
      }
      const row = await db.get('SELECT COUNT(*) AS n FROM reel_likes WHERE reel_id = ?', [reelId]);
      res.json({ reel_id: reelId, liked, like_count: Number(row.n) });
    } catch (e) {
      console.error(e);
      res.status(500).json({ error: 'Server error' });
    }
  });

  // DELETE /reels/:id/like — explicit unlike.
  router.delete('/reels/:id/like', requireAuth, async (req, res) => {
    try {
      if (!checkId(req.params.id)) return res.status(400).json({ error: 'Invalid reel id' });
      const reelId = Number(req.params.id);
      const reel = await db.get('SELECT id FROM reels WHERE id = ?', [reelId]);
      if (!reel) return res.status(404).json({ error: 'Reel not found' });
      await db.run('DELETE FROM reel_likes WHERE user_id = ? AND reel_id = ?', [req.user.id, reelId]);
      const row = await db.get('SELECT COUNT(*) AS n FROM reel_likes WHERE reel_id = ?', [reelId]);
      res.json({ reel_id: reelId, liked: false, like_count: Number(row.n) });
    } catch (e) {
      console.error(e);
      res.status(500).json({ error: 'Server error' });
    }
  });

  // GET /reels/:id/comments — oldest first, mirroring posts.
  router.get('/reels/:id/comments', async (req, res) => {
    try {
      if (!checkId(req.params.id)) return res.status(400).json({ error: 'Invalid reel id' });
      const reelId = Number(req.params.id);
      const reel = await db.get('SELECT id FROM reels WHERE id = ?', [reelId]);
      if (!reel) return res.status(404).json({ error: 'Reel not found' });
      const comments = await db.all(`
        SELECT c.*, u.username FROM reel_comments c JOIN users u ON u.id = c.user_id
        WHERE c.reel_id = ? ORDER BY c.created_at ASC, c.id ASC`, [reelId]);
      res.json({ comments });
    } catch (e) {
      console.error(e);
      res.status(500).json({ error: 'Server error' });
    }
  });

  // POST /reels/:id/comments — same validation as post comments.
  router.post('/reels/:id/comments', requireAuth, async (req, res) => {
    try {
      if (!checkId(req.params.id)) return res.status(400).json({ error: 'Invalid reel id' });
      const reelId = Number(req.params.id);
      const err = checkComment(req.body && req.body.text);
      if (err) return res.status(400).json({ error: err });
      const reel = await db.get('SELECT id FROM reels WHERE id = ?', [reelId]);
      if (!reel) return res.status(404).json({ error: 'Reel not found' });
      const r = await db.run('INSERT INTO reel_comments (user_id, reel_id, text) VALUES (?, ?, ?)',
        [req.user.id, reelId, String(req.body.text)]);
      const comment = await db.get(`
        SELECT c.*, u.username FROM reel_comments c JOIN users u ON u.id = c.user_id WHERE c.id = ?`, [r.lastID]);
      res.status(201).json(comment);
    } catch (e) {
      console.error(e);
      res.status(500).json({ error: 'Server error' });
    }
  });

  // DELETE /reels/:id — owner only. Likes/comments cascade via FK;
  // the stored video/thumbnail files are removed best-effort when local.
  router.delete('/reels/:id', requireAuth, async (req, res) => {
    try {
      if (!checkId(req.params.id)) return res.status(400).json({ error: 'Invalid reel id' });
      const reelId = Number(req.params.id);
      const reel = await db.get('SELECT * FROM reels WHERE id = ?', [reelId]);
      if (!reel) return res.status(404).json({ error: 'Reel not found' });
      if (reel.user_id !== req.user.id) return res.status(403).json({ error: 'Only the reel owner can delete it' });
      await db.run('DELETE FROM reels WHERE id = ?', [reelId]);
      for (const url of [reel.video_url, reel.thumbnail_url]) {
        if (url && url.startsWith('/uploads/')) {
          try { fs.unlinkSync(path.join(storage.uploadsDir, path.basename(url))); } catch { /* R2 or already gone */ }
        }
      }
      res.json({ id: reelId, deleted: true });
    } catch (e) {
      console.error(e);
      res.status(500).json({ error: 'Server error' });
    }
  });

  // POST /media/process-image — resize/compress (+ adjustments).
  // Query: ?width=1080&quality=80&filter=grayscale|sepia|vintage|none
  //        &brightness=-100..100&contrast=0..200&saturation=0..200
  // (brightness/contrast/saturation mirror the Flutter filter sliders;
  // the named filter is applied only when Sharp is installed.)
  router.post('/media/process-image', requireAuth, imageUpload.single('image'), async (req, res) => {
    try {
      if (!req.file) return res.status(400).json({ error: 'image file is required (multipart field "image")' });
      const { buffer, engine, filterApplied } = await processImage(req.file.buffer, {
        width: req.query.width, quality: req.query.quality, filter: req.query.filter,
        brightness: req.query.brightness, contrast: req.query.contrast,
        saturation: req.query.saturation,
      });
      const ext = '.jpg';
      const filename = `${Date.now()}-${crypto.randomBytes(6).toString('hex')}${ext}`;
      const imageUrl = await storage.saveFile(buffer, filename, 'image/jpeg');
      res.status(201).json({
        image_url: imageUrl,
        engine,
        filter: req.query.filter || 'none',
        filter_applied: filterApplied,
        original_bytes: req.file.buffer.length,
        processed_bytes: buffer.length,
      });
    } catch (e) {
      console.error(e);
      res.status(500).json({ error: 'Server error' });
    }
  });

  return router;
}

module.exports = {
  createMediaRouter, ensureReelsTable, compressVideo, makeThumbnail,
  processImage, ffmpegAvailable, MAX_DURATION_SEC, MAX_VIDEO_BYTES,
};
