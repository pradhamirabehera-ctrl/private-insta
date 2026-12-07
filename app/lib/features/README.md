# Agent 4 — Media features (Reels, Filters, Explore)

Owner: Agent 4. Additive only — no core files were rewritten.
`video_player` was added to `app/pubspec.yaml` (official free plugin)
for reel playback.

## Files

| File | What it does |
|---|---|
| `backend/src/media.js` | `POST /reels`, `GET /reels`, `GET /reels/:id`, `POST/DELETE /reels/:id/like`, `GET/POST /reels/:id/comments`, `DELETE /reels/:id`, `POST /media/process-image`; FFmpeg compress/thumbnail/trim; Sharp-or-FFmpeg image processing |
| `backend/src/explore.js` | `GET /explore?tab=for_you\|trending\|recent` (+ `/explore/trending`, `/explore/recent` aliases, reels included in the envelope), `GET /search?q=&type=users\|posts\|hashtags\|all` |
| `app/lib/features/reels/reel.dart` | `Reel` model (incl. `likeCount`, `commentCount`, `likedByMe`) |
| `app/lib/features/reels/reels_api.dart` | `ReelsApi`: get/upload/get-one reel, like toggle/unlike, reel comments, delete reel, `processImage` |
| `app/lib/features/reels/reels_screen.dart` | Vertical auto-play reels feed (9:16, loop, mute) + like/comment counts, comment sheet, delete own reel |
| `app/lib/features/reels/reels_upload_screen.dart` | Pick video, preview, trim sliders, caption + music picker (placeholder tracks) |
| `app/lib/features/filters/filter_math.dart` | Pure-Dart colour matrices (presets + brightness/contrast/saturation) |
| `app/lib/features/filters/filter_preview_screen.dart` | Filter preview + export via `/media/process-image`; accepts an `initialImage` (Create Post flow) and can pop the exported URL back |
| `app/lib/features/explore/explore_api.dart` | `ExploreApi`: explore tabs (+ `getTrending`/`getRecent` path aliases) + search |
| `app/lib/features/explore/explore_screen.dart` | Explore grid, tabs, search (users/posts/#hashtags), reels strip, profile/post navigation |

## Wiring — done in Phase 4 (this phase)

### Backend — in `backend/server.js`, in `main()` after `db.init()`:

```js
const { createMediaRouter, ensureReelsTable } = require('./src/media');
const { createExploreRouter } = require('./src/explore');

// in main(), after await db.init():
await ensureReelsTable();
app.use(createMediaRouter({ db, storage, requireAuth, optionalAuth, validateComment, isIntId }));
app.use(createExploreRouter({ db }));
```

`requireAuth`, `optionalAuth`, `validateComment`, `isIntId`, `db`,
`storage` are already imported in `server.js`. Server was restarted
after mounting (PID 16799, port 3000). No new npm dependencies: FFmpeg
is a system binary (8.1.2 present), Sharp is optional
(`npm install sharp` to enable named filters server-side).

### Flutter — in `app/lib/screens/home_screen.dart`:

Bottom nav now has seven tabs — Feed, Explore, Reels, Live, Create,
Shop, Profile — with `ExploreScreen` and `ReelsScreen` in the pages
list. `FilterPreviewScreen` is reachable from Explore's tune icon and
from Create Post's Filters button (with the picked image preloaded).
`ApiClient` has raw Phase 4 methods (`getReelsRaw`, `getExploreRaw`,
`searchRaw`, `processImageRaw`, …) mirroring the Phase 3 pattern.

## Env vars (all optional, local fallback when unset)

- `MEDIA_COMPRESS=0` — skip FFmpeg video compression (store as-is).
- `R2_*` — unchanged: uploads go to R2 when fully set, else `uploads/`.
- Sharp: install with `npm install sharp` (optional) for named filters.

## Known limits

- Explore "For You" is not personalised per user yet (score =
  likes*2 + comments, newest first); follow-graph boost is a follow-up.
- Named filters (sepia/vintage/…) are applied server-side only when
  Sharp is installed; the Flutter preview always shows the full effect.
- Hashtags are extracted from captions at search time; there is no
  dedicated hashtag table/index yet.
- Reel likes do not create notifications (post likes do, Phase 3) —
  follow-up if wanted.
- The music picker lists placeholder track names only; no audio is
  downloaded, streamed or licensed.

## Bugs fixed in Phase 4 (this phase)

- `ensureReelsTable()` bundled several DDL statements in one
  `db.run()` call — SQLite's `prepare().run()` executes only the first
  statement, so the reels indexes (and, once added, `reel_likes` /
  `reel_comments`) were silently never created. Fixed by running one
  statement per `db.run()` call (same pattern Agent 5 used in
  `live-shop.js`).
