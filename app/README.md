# Private Insta — Flutter app

Instagram clone (private). Free packages only: `http`, `image_picker`,
`shared_preferences`, `socket_io_client` (Phase 3 realtime),
`video_player` (Phase 4 reels). No external services, no secrets in code.

Launcher icons in `android/app/src/main/res/mipmap-*/ic_launcher.png`
are simple generated placeholders (purple square) — replace with a
proper branded icon before release.

## Prerequisites

- Flutter SDK 3.24+ (Dart 3.5+) — installed in this environment at
  `tools/flutter/bin/flutter`; `flutter pub get` and `flutter analyze`
  have been run (see below). Android SDK install is still in progress,
  so `flutter build apk` has not been run locally yet.
- A running Private Insta backend (see `../backend/` when available).

## Setup

```sh
flutter pub get
```

## Run

```sh
# Android emulator (default API base URL is http://10.0.2.2:3000)
flutter run

# Explicit API URL
flutter run --dart-define API_URL=http://10.0.2.2:3000

# Physical Android device: use your machine's LAN IP, NOT 10.0.2.2
# (10.0.2.2 only works from the Android emulator).
flutter run --dart-define API_URL=http://192.168.1.10:3000

# Web / desktop testing
flutter run -d chrome --dart-define API_URL=http://localhost:3000
```

The API base URL is read in `lib/api.dart` via
`String.fromEnvironment('API_URL', defaultValue: 'http://10.0.2.2:3000')`.
No API URL or token is hard-coded as a secret; the JWT is stored locally
with `shared_preferences` after login and cleared on logout / 401.

## Structure

```
lib/
  main.dart            MaterialApp, theme, auth check, routes
  api.dart             ApiClient (auth, feed, posts, likes, comments, users,
                       + Phase 3 stories/DM/notifications methods)
  models.dart          User, Post, Comment (+ fromJson)
  screens/
    login_screen.dart       Login / sign-up toggle
    home_screen.dart        BottomNavigationBar: Feed, Explore, Reels,
                            Live, Create, Shop, Profile. Owns the shared
                            RealtimeApi + SocketService (one Socket.io
                            connection per session) and passes them to the
                            Feed.
    feed_screen.dart        Post list, StoriesBar on top, chat +
                            notifications (badge) actions in the AppBar
    create_post_screen.dart Image picker + caption + multipart upload;
                            Filters button opens the filter preview and
                            applies the exported image to the post
    post_detail_screen.dart Full post + comments
    profile_screen.dart     Own or another user's profile: Follow /
                            Following / Requested button, tappable
                            follower/following counts, private badge,
                            Edit Profile (bio + private toggle), follow
                            requests entry with badge, post grid, logout
    follow_list_screen.dart Followers / Following list (tap a row to open
                            that profile)
    follow_requests_screen.dart Incoming follow requests: Accept / Reject
  features/
    chat/                   Phase 3: chat list + chat screen (bubbles,
                            sent/delivered/read ticks, typing indicator,
                            image/video send), RealtimeApi (typed client
                            for stories/DM/notifications), SocketService
    stories/                Phase 3: stories bar, story ring, story viewer
                            (progress bars, tap to advance, viewed state)
    notifications/          Phase 3: notification centre + per-type
                            settings toggles
    reels/                  Phase 4: vertical 9:16 reels viewer (auto-play,
                            loop, like + comments, delete own reel),
                            upload screen (pick ≤60 s, preview, trim
                            sliders, caption, music picker with
                            placeholder tracks), ReelsApi typed client
    filters/                Phase 4: filter_math.dart (pure-Dart colour
                            matrices: presets + brightness/contrast/
                            saturation) + filter preview screen with
                            preset thumbnails and sliders; export via
                            POST /media/process-image
    explore/                Phase 4: explore grid with For You / Trending
                            / Recent tabs, search (users/posts/hashtags),
                            newest-reels strip, ExploreApi typed client
    live/                   Phase 5: live list + live screen
    shop/                   Phase 5: shop tab + product screens
```

## Backend contract assumed

The client assumes a JSON REST API under the base URL (no `/api` prefix
hard-coded in the base URL itself — see `ApiClient`):

| Method | Path | Notes |
| ------ | ---- | ----- |
| POST | `/auth/register` | `{username, email, password}` → `{token, user}` |
| POST | `/auth/login` | `{email, password}` (or `{username, password}`) → `{token, user}` |
| GET | `/posts` | Feed, newest first |
| POST | `/posts` | Multipart: `image` file + `caption` field |
| POST | `/posts/:id/like` | Toggle like → `{liked, likesCount}` (tolerates other shapes) |
| GET | `/posts/:id/comments` | Comments for a post |
| POST | `/posts/:id/comments` | `{text}` |
| GET | `/users/:id` | Single user (+ `follower_count`, `following_count`, `is_following`, `follow_status`, `is_private`) |
| GET | `/users/:id/posts` | That user's posts (403 `This account is private` for a private account when the viewer is not an accepted follower — the profile screen shows the private-account message) |
| GET | `/users/me` | Current user (used for the Profile tab; falls back to the stored user) |
| PATCH | `/users/me` | Update own `bio`, `is_private`, `avatar_url` |
| POST | `/users/:id/follow` | Follow → `{ follow_status: 'accepted' }` (public) or `{ follow_status: 'pending' }` (private); idempotent; self-follow → 400 |
| POST | `/users/:id/unfollow` | Unfollow / cancel pending request; idempotent |
| GET | `/users/:id/followers` | Accepted followers as `{ users: [...] }` (403 if the account is private and the viewer is not the owner/an accepted follower) |
| GET | `/users/:id/following` | Users this user follows, as `{ users: [...] }` (same 403 rule) |
| GET | `/follow-requests` | Incoming pending requests: `{ requests: [{ id, requester_id, requester_username, requester_avatar_url }] }` |
| POST | `/follow-requests/:id/accept` | Accept a request addressed to you |
| POST | `/follow-requests/:id/reject` | Reject (delete) a request addressed to you |
| POST | `/stories` | Multipart: `media` file (image/video) + `caption`; expires in 24h |
| GET | `/stories/feed` | Unexpired stories grouped by author (`{ groups, stories }`) |
| POST | `/stories/:id/view` | Mark a story viewed (drives the ring state) |
| DELETE | `/stories/:id` | Delete your own story |
| GET | `/conversations` | Chat list (`{ conversations: [...] }` with `last_message`, `unread_count`); `/chats` is an alias |
| POST | `/conversations` | `{ recipient_id }` → find or create a 1-1 chat |
| GET | `/conversations/:id/messages` | Messages, oldest first |
| POST | `/conversations/:id/messages` | `{ text }` and/or multipart `media` |
| POST | `/conversations/:id/read` | Mark the other user's messages read |
| GET | `/notifications` | Newest first (`?unread_only=1`) |
| GET | `/notifications/unread-count` | `{ unread_count }` (Feed AppBar badge) |
| POST | `/notifications/:id/read` | Mark one read |
| POST | `/notifications/read-all` | Mark all read |
| GET | `/notifications/settings` | Per-type toggles |
| PUT / PATCH | `/notifications/settings` | Save `{ likes, comments, follows, dm, mentions, push_enabled }` |
| POST | `/reels` | Multipart: `video` file (≤60 s, 9:16 recommended) + `caption`, `music`, optional `duration_sec`, `trim_start`, `trim_end` |
| GET | `/reels` | Newest reels first (`?limit=50`); each has `like_count`, `comment_count`, `liked_by_me` |
| GET | `/reels/:id` | Single reel |
| POST | `/reels/:id/like` | Toggle like → `{ reel_id, liked, like_count }` |
| DELETE | `/reels/:id/like` | Unlike |
| GET | `/reels/:id/comments` | Comments, oldest first |
| POST | `/reels/:id/comments` | `{ text }` (max 1000 chars) |
| DELETE | `/reels/:id` | Delete your own reel |
| POST | `/media/process-image` | Multipart `image` + `?width=&quality=&filter=&brightness=&contrast=&saturation=` → `{ image_url, engine, filter_applied, ... }`; named filter applied server-side only when Sharp is installed, otherwise FFmpeg adjusts brightness/contrast/saturation only |
| GET | `/explore?tab=for_you\|trending\|recent` | `{ tab, posts, reels }` |
| GET | `/explore/trending` | Alias for `?tab=trending` |
| GET | `/explore/recent` | Alias for `?tab=recent` |
| GET | `/search?q=&type=users\|posts\|hashtags\|all` | Users by username, posts by caption, hashtags from captions |

Phase 3 realtime uses Socket.io: `SocketService` connects once after
login with the JWT as handshake auth (`io(baseUrl, { auth: { token } })`)
and handles `message_received` / `message_sent` / `message_delivered` /
`message_read` / `typing` / `new_notification`. `RealtimeApi` is the
typed client for stories/DM/notifications; `ApiClient` also exposes the
same calls as raw-JSON methods (`getStoryFeedRaw`, `createStoryRaw`,
`viewStory`, `deleteStory`, `getChats`, `getChatMessages`,
`sendChatMessage`, `markChatRead`, `getNotifications`,
`getUnreadNotificationCount`, `markNotificationRead`,
`markAllNotificationsRead`, `getNotificationSettings`,
`updateNotificationSettings`). Push notifications are a server-side stub
only (FCM not connected) — the settings toggles control in-app delivery.

Tapping a post author's name/avatar in the feed or post detail opens
their profile, where the Follow button lives. Private accounts show a
lock badge and "This account is private" instead of the post grid until
you follow them and are accepted.

Responses may be a bare object/list or wrapped as `{data: ...}` /
`{user: ...}` / `{post: ...}` — the models and client unwrap the common
wrappings. If the backend's field names differ, adjust `lib/models.dart`
and the endpoint paths in `lib/api.dart` in one place.

Image URLs returned as relative paths (e.g. `/uploads/abc.jpg`) are
resolved against the API base URL; absolute URLs are used as-is.

## Phase 4 — Reels, filters, Explore (app side)

- **Reels tab** (bottom nav): vertical PageView, 9:16, auto-play + loop,
  tap to pause, mute toggle, like button + count, comments bottom sheet,
  delete button on your own reels. Upload screen: pick a video (picker
  caps at 60 s), preview, trim with a RangeSlider, caption, and a music
  picker offering bundled/free placeholder track names only — no audio
  is downloaded or licensed.
- **Filters**: `features/filters/filter_math.dart` is pure Dart
  (presets Original / Grayscale / Sepia / Vintage / Noir / Warm / Cool
  + brightness/contrast/saturation sliders, applied with
  `ColorFiltered`). The preview screen exports through
  `POST /media/process-image`; the Create Post screen has a Filters
  button that opens the preview with the picked image and applies the
  exported image to the post.
- **Explore tab** (bottom nav): For You / Trending / Recent tabs, search
  bar (users, posts, `#hashtags`), newest-reels strip, post grid → post
  detail, user rows → profile, hashtag chips re-run the search.
- `ApiClient` exposes the same Phase 4 calls as raw-JSON methods
  (`getReelsRaw`, `getReelRaw`, `toggleReelLikeRaw`,
  `getReelCommentsRaw`, `addReelCommentRaw`, `deleteReelRaw`,
  `getExploreRaw`, `getExploreTrendingRaw`, `getExploreRecentRaw`,
  `searchRaw`, `processImageRaw`); screens prefer the typed
  `ReelsApi` / `ExploreApi` clients.

```sh
../tools/flutter/bin/flutter test    # filter_math: 11 tests pass
../tools/flutter/bin/flutter analyze # 0 errors, 0 warnings (31 info-level
                                     # notes, pre-existing: material.dart
                                     # deprecation in Flutter 3.50 + dangling
                                     # doc comments across the whole app)
```

## Phase 5 — Live streaming & shopping (app side)

- **Live tab** (bottom nav): live list (`LiveListScreen`) + Go Live
  dialog (title) → live room (`LiveRoomScreen`) with viewer-count chip,
  live comments (polled every 5 s), comment composer, and End Stream for
  the broadcaster. Viewers join/leave automatically on entering/leaving
  the room. **Local-preview mode by default**: the room shows a
  placeholder stage (no video SDK is bundled) and a banner explaining
  that real video needs Agora credentials on the server. In Agora mode
  the server returns a short-lived RTC token (`POST /live/start` for the
  broadcaster, `GET /live/:id/token` for viewers — see `LiveApi.getToken`);
  the room shows a "token issued" status note for it. Viewer counts and
  comments are real in both modes.
- **Shop tab** (bottom nav): your products (Add Product form: name,
  price, optional link), your tagged posts, and the global **Shop feed**
  (all tagged posts, from `GET /shop`) — tapping a feed post opens its
  detail screen with tag dots.
- **Product tags**: Create Post has a "Tag products" mode — tap the image
  to place a tag, pick one of your products, and the tag is applied
  (`POST /posts/:id/tags`, x/y normalised 0..1) after the post uploads.
  Tag dots render on the Feed and on Post detail (`PostCard` +
  `TaggedPostImage`, tags loaded via `ShopApi.getPostTags`); tapping a
  dot opens the product popup (name, price, link) with an "Open link"
  button that opens the URL in the external browser (`url_launcher`,
  http(s) only). No checkout exists in the app.
- `ApiClient` exposes the same Phase 5 calls as raw-JSON methods
  (`startLiveRaw`, `listLiveRaw`, `getLiveRaw`, `endLiveRaw`,
  `joinLiveRaw`, `leaveLiveRaw`, `getLiveViewersRaw`,
  `getLiveCommentsRaw`, `postLiveCommentRaw`, `getLiveTokenRaw`,
  `createProductRaw`, `listProductsRaw`, `getShopRaw`, `getUserShopRaw`,
  `tagProductRaw`, `getPostTagsRaw`); screens prefer the typed
  `LiveApi` / `ShopApi` clients.
