import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

/// Thrown for API errors so screens can show a readable message.
class ApiException implements Exception {
  final String message;
  final int? statusCode;

  ApiException(this.message, [this.statusCode]);

  @override
  String toString() => message;
}

/// HTTP client for the Private Insta backend.
///
/// Base URL is configurable at build/run time:
///   flutter run --dart-define API_URL=http://192.168.1.10:3000
/// Default is the Android emulator's alias for the host machine.
/// Physical devices need the machine's LAN IP; web/desktop can use
/// http://localhost:3000. See README.md.
///
/// The JWT is stored in SharedPreferences (key [_tokenKey]) after
/// login/register and sent as `Authorization: Bearer <token>`.
/// A 401 response clears the stored token (session expired).
class ApiClient {
  ApiClient({http.Client? httpClient}) : _http = httpClient ?? http.Client();

  static const String _tokenKey = 'auth_token';
  static const String _userKey = 'auth_user';

  /// Compile-time base URL, overridable with --dart-define API_URL=...
  static const String baseUrl = String.fromEnvironment(
    'API_URL',
    defaultValue: 'http://10.0.2.2:3000',
  );

  final http.Client _http;
  String? _token;

  String get token => _token ?? '';

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _token = prefs.getString(_tokenKey);
  }

  Future<bool> get isLoggedIn async {
    if (_token != null && _token!.isNotEmpty) return true;
    final prefs = await SharedPreferences.getInstance();
    _token = prefs.getString(_tokenKey);
    return _token != null && _token!.isNotEmpty;
  }

  Future<User?> get storedUser async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_userKey);
    if (raw == null) return null;
    try {
      return User.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveSession(String token, User? user) async {
    _token = token;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey, token);
    if (user != null) {
      await prefs.setString(_userKey, jsonEncode(user.toJson()));
    }
  }

  Future<void> logout() async {
    _token = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
    await prefs.remove(_userKey);
  }

  Future<void> _handleUnauthorized() async => logout();

  Map<String, String> _headers({bool json = true}) {
    final headers = <String, String>{};
    if (json) headers['Content-Type'] = 'application/json';
    if (_token != null && _token!.isNotEmpty) {
      headers['Authorization'] = 'Bearer $_token';
    }
    return headers;
  }

  Uri _uri(String path) {
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final clean = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$base$clean');
  }

  /// Unwrap `{data: ...}` / `{posts: [...]}"-style envelopes.
  static dynamic _unwrap(dynamic body, [String? listKey]) {
    if (body is Map<String, dynamic>) {
      if (body.containsKey('data')) return body['data'];
      if (listKey != null && body.containsKey(listKey)) return body[listKey];
    }
    return body;
  }

  static List<T> _parseList<T>(
    dynamic body,
    T Function(Map<String, dynamic>) fromJson, [
    String? listKey,
  ]) {
    final unwrapped = _unwrap(body, listKey);
    if (unwrapped is! List) return <T>[];
    return unwrapped
        .whereType<Map<String, dynamic>>()
        .map(fromJson)
        .toList();
  }

  Never _throwFor(http.Response res) {
    String message = 'Request failed (${res.statusCode})';
    try {
      final body = jsonDecode(res.body);
      if (body is Map<String, dynamic>) {
        final m = body['message'] ?? body['error'];
        if (m is String && m.isNotEmpty) message = m;
      }
    } catch (_) {
      if (res.body.isNotEmpty && res.body.length < 200) message = res.body;
    }
    if (res.statusCode == 401) {
      // Fire-and-forget: the caller surfaces the error; the token is
      // cleared so the next launch goes back to login.
      unawaited(_handleUnauthorized());
    }
    throw ApiException(message, res.statusCode);
  }

  Map<String, dynamic> _decodeObject(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    if (res.body.isEmpty) return <String, dynamic>{};
    final body = jsonDecode(res.body);
    if (body is Map<String, dynamic>) return body;
    return <String, dynamic>{'data': body};
  }

  // ------------------------------------------------------------------
  // Auth
  // ------------------------------------------------------------------

  /// Register a new account. Returns the signed-in user.
  Future<User> register({
    required String username,
    required String email,
    required String password,
  }) async {
    final res = await _http.post(
      _uri('/auth/register'),
      headers: _headers(),
      body: jsonEncode({'username': username, 'email': email, 'password': password}),
    );
    final body = _decodeObject(res);
    final data = _unwrap(body);
    final dataMap = data is Map<String, dynamic> ? data : body;
    final token = (body['token'] ?? dataMap['token']) as String? ?? '';
    final userJson = (body['user'] ?? dataMap['user'] ?? dataMap) as Map<String, dynamic>?;
    final user = userJson != null ? User.fromJson(userJson) : null;
    if (token.isEmpty || user == null) {
      throw ApiException('Unexpected register response from server');
    }
    await _saveSession(token, user);
    return user;
  }

  /// Parse a `{user, token}` auth response and persist the session.
  /// Shared by login/register/OTP/Google so every sign-in stores the
  /// JWT the same way (SharedPreferences, key [_tokenKey]).
  Future<User> _saveAuthResponse(Map<String, dynamic> body) async {
    final data = _unwrap(body);
    final dataMap = data is Map<String, dynamic> ? data : body;
    final token = (body['token'] ?? dataMap['token']) as String? ?? '';
    final userJson = (body['user'] ?? dataMap['user']) as Map<String, dynamic>?;
    final user = userJson != null ? User.fromJson(userJson) : null;
    if (token.isEmpty || user == null) {
      throw ApiException('Unexpected auth response from server');
    }
    // Awaited: callers navigate home right after, so the session must
    // be persisted before returning.
    await _saveSession(token, user);
    return user;
  }

  // ------------------------------------------------------------------
  // Gmail OTP login (passwordless) + Google Sign-In
  //
  // Backend endpoints live in backend/src/auth.js (OTP) and
  // backend/src/google-auth.js (Google ID-token verification).
  // The OTP is emailed by the backend via Gmail SMTP; the app never
  // sees the OTP value except what the user types in. Google sign-in
  // only ever sends the ID token to OUR backend, which verifies it
  // against Google — the app never talks to Google's APIs directly
  // except through the google_sign_in plugin.
  // ------------------------------------------------------------------

  /// Ask the backend to email a 6-digit OTP to [email].
  /// 503 -> Gmail SMTP is not configured on the backend yet.
  /// 429 -> rate limited (too many OTP requests).
  /// 400 -> invalid email address.
  Future<void> requestOtp({required String email}) async {
    final res = await _http.post(
      _uri('/auth/otp/request'),
      headers: _headers(),
      body: jsonEncode({'email': email}),
    );
    _decodeObject(res);
  }

  /// Verify the OTP for [email]. Returns the signed-in user and
  /// persists the JWT exactly like a password login.
  /// 400 -> wrong, expired, or already-used OTP.
  Future<User> verifyOtp({required String email, required String otp}) async {
    final res = await _http.post(
      _uri('/auth/otp/verify'),
      headers: _headers(),
      body: jsonEncode({'email': email, 'otp': otp}),
    );
    return _saveAuthResponse(_decodeObject(res));
  }

  /// Log in with a Google ID token obtained from the google_sign_in
  /// plugin. Returns the signed-in user and persists the JWT exactly
  /// like a password login.
  /// 503 -> Google Sign-In is not configured on the backend yet.
  Future<User> loginWithGoogle({required String idToken}) async {
    final res = await _http.post(
      _uri('/auth/google'),
      headers: _headers(),
      body: jsonEncode({'idToken': idToken}),
    );
    return _saveAuthResponse(_decodeObject(res));
  }

  /// Log in with email (or username) and password. Returns the user.
  Future<User> login({required String emailOrUsername, required String password}) async {
    final isEmail = emailOrUsername.contains('@');
    final res = await _http.post(
      _uri('/auth/login'),
      headers: _headers(),
      body: jsonEncode({
        if (isEmail) 'email': emailOrUsername else 'username': emailOrUsername,
        'password': password,
      }),
    );
    final body = _decodeObject(res);
    final data = _unwrap(body);
    final dataMap = data is Map<String, dynamic> ? data : body;
    final token = (body['token'] ?? dataMap['token']) as String? ?? '';
    final userJson = (body['user'] ?? dataMap['user']) as Map<String, dynamic>?;
    final user = userJson != null ? User.fromJson(userJson) : null;
    if (token.isEmpty || user == null) {
      throw ApiException('Unexpected login response from server');
    }
    await _saveSession(token, user);
    return user;
  }

  // ------------------------------------------------------------------
  // Posts / feed
  // ------------------------------------------------------------------

  Future<List<Post>> getFeed() async {
    final res = await _http.get(_uri('/posts'), headers: _headers(json: false));
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    return _parseList<Post>(jsonDecode(res.body), Post.fromJson, 'posts');
  }

  /// Create a post with an image file and a caption (multipart upload).
  Future<Post> createPost({required File image, required String caption}) async {
    final request = http.MultipartRequest('POST', _uri('/posts'));
    if (_token != null && _token!.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $_token';
    }
    request.fields['caption'] = caption;
    request.files.add(await http.MultipartFile.fromPath('image', image.path));
    final streamed = await request.send();
    final res = await http.Response.fromStream(streamed);
    final body = _decodeObject(res);
    final postJson = (_unwrap(body) ?? body) as Map<String, dynamic>?;
    if (postJson == null || postJson.isEmpty) {
      throw ApiException('Unexpected create-post response from server');
    }
    return Post.fromJson(postJson);
  }

  /// Toggle the like on a post. Returns (liked, likesCount).
  Future<({bool liked, int likesCount})> toggleLike(String postId) async {
    final res = await _http.post(
      _uri('/posts/$postId/like'),
      headers: _headers(),
    );
    final body = _decodeObject(res);
    final data = _unwrap(body);
    if (data is Map<String, dynamic>) {
      final liked = data['liked'] == true || data['isLiked'] == true;
      final count = data['likesCount'] ?? data['likes_count'] ?? data['likes'];
      return (liked: liked, likesCount: count is num ? count.toInt() : 0);
    }
    return (liked: false, likesCount: 0);
  }

  // ------------------------------------------------------------------
  // Comments
  // ------------------------------------------------------------------

  Future<List<Comment>> getComments(String postId) async {
    final res = await _http.get(
      _uri('/posts/$postId/comments'),
      headers: _headers(json: false),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    return _parseList<Comment>(jsonDecode(res.body), Comment.fromJson, 'comments');
  }

  Future<Comment> addComment({required String postId, required String text}) async {
    final res = await _http.post(
      _uri('/posts/$postId/comments'),
      headers: _headers(),
      body: jsonEncode({'text': text}),
    );
    final body = _decodeObject(res);
    final commentJson = (_unwrap(body) ?? body) as Map<String, dynamic>?;
    if (commentJson == null || commentJson.isEmpty) {
      throw ApiException('Unexpected add-comment response from server');
    }
    return Comment.fromJson(commentJson);
  }

  // ------------------------------------------------------------------
  // Users
  // ------------------------------------------------------------------

  Future<User> getUser(String userId) async {
    final res = await _http.get(_uri('/users/$userId'), headers: _headers(json: false));
    final body = _decodeObject(res);
    final userJson = (_unwrap(body) ?? body) as Map<String, dynamic>?;
    if (userJson == null || userJson.isEmpty) {
      throw ApiException('User not found');
    }
    return User.fromJson(userJson);
  }

  /// Current user. Tries GET /users/me, falls back to the stored user.
  Future<User?> getCurrentUser() async {
    try {
      return await getUser('me');
    } on ApiException {
      return storedUser;
    }
  }

  Future<List<Post>> getUserPosts(String userId) async {
    final res = await _http.get(
      _uri('/users/$userId/posts'),
      headers: _headers(json: false),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    return _parseList<Post>(jsonDecode(res.body), Post.fromJson, 'posts');
  }

  // ------------------------------------------------------------------
  // Follow system (Phase 2)
  // ------------------------------------------------------------------

  /// Follow a user. Returns the follow status: 'accepted' (public
  /// account) or 'pending' (private account — follow request sent).
  Future<String> followUser(String userId) async {
    final res = await _http.post(
      _uri('/users/$userId/follow'),
      headers: _headers(),
    );
    final body = _decodeObject(res);
    final data = _unwrap(body);
    final map = data is Map<String, dynamic> ? data : body;
    // Server returns `follow_status` ('accepted' | 'pending' | 'none').
    final status = map['follow_status'] ?? map['status'];
    return status is String ? status : '';
  }

  /// Unfollow a user (also cancels a pending follow request).
  Future<void> unfollowUser(String userId) async {
    final res = await _http.post(
      _uri('/users/$userId/unfollow'),
      headers: _headers(),
    );
    _decodeObject(res);
  }

  Future<List<User>> getFollowers(String userId) async {
    final res = await _http.get(
      _uri('/users/$userId/followers'),
      headers: _headers(json: false),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    // Server returns `{ users: [...] }`; older shape was `{ followers: [...] }`.
    final body = jsonDecode(res.body);
    final listKey = body is Map<String, dynamic> && body.containsKey('users')
        ? 'users'
        : 'followers';
    return _parseList<User>(body, User.fromJson, listKey);
  }

  Future<List<User>> getFollowing(String userId) async {
    final res = await _http.get(
      _uri('/users/$userId/following'),
      headers: _headers(json: false),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    final body = jsonDecode(res.body);
    final listKey = body is Map<String, dynamic> && body.containsKey('users')
        ? 'users'
        : 'following';
    return _parseList<User>(body, User.fromJson, listKey);
  }

  /// Incoming pending follow requests for the signed-in user.
  Future<List<FollowRequest>> getFollowRequests() async {
    final res = await _http.get(
      _uri('/follow-requests'),
      headers: _headers(json: false),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    return _parseList<FollowRequest>(
      jsonDecode(res.body),
      FollowRequest.fromJson,
      'requests',
    );
  }

  Future<void> acceptFollowRequest(String requestId) async {
    final res = await _http.post(
      _uri('/follow-requests/$requestId/accept'),
      headers: _headers(),
    );
    _decodeObject(res);
  }

  Future<void> rejectFollowRequest(String requestId) async {
    final res = await _http.post(
      _uri('/follow-requests/$requestId/reject'),
      headers: _headers(),
    );
    _decodeObject(res);
  }

  /// Update the signed-in user's profile (bio, private flag, avatar URL).
  /// Only the fields passed are sent. Returns the updated user.
  Future<User> updateMe({String? bio, bool? isPrivate, String? avatarUrl}) async {
    final res = await _http.patch(
      _uri('/users/me'),
      headers: _headers(),
      body: jsonEncode({
        if (bio != null) 'bio': bio,
        if (isPrivate != null) 'is_private': isPrivate,
        if (avatarUrl != null) 'avatar_url': avatarUrl,
      }),
    );
    final body = _decodeObject(res);
    final userJson = (_unwrap(body) ?? body) as Map<String, dynamic>?;
    if (userJson == null || userJson.isEmpty) {
      throw ApiException('Unexpected update-profile response from server');
    }
    final updated = User.fromJson(userJson);
    // Keep the locally stored session user in sync.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_userKey, jsonEncode(updated.toJson()));
    return updated;
  }

  /// Resolve an image path/URL from the API to a loadable URL.
  String imageUrl(String? url) => resolveImageUrl(url, baseUrl);

  // ------------------------------------------------------------------
  // Phase 3: Stories / DM / Notifications
  //
  // These return plain decoded JSON (maps/lists) so lib/api.dart does
  // not import the feature layer (which itself imports this file).
  // Typed models + the Socket.io client live in
  // features/chat/realtime_api.dart (RealtimeApi) and
  // features/chat/socket_service.dart — prefer those from screens.
  // ------------------------------------------------------------------

  /// Raw story-feed envelope: `{ groups: [...], stories: [...] }`.
  Future<Map<String, dynamic>> getStoryFeedRaw() async {
    final res = await _http.get(
      _uri('/stories/feed'),
      headers: _headers(json: false),
    );
    return _decodeObject(res);
  }

  /// Upload a story (image or video file). Returns the created story JSON.
  Future<Map<String, dynamic>> createStoryRaw({
    required File media,
    String caption = '',
  }) async {
    final request = http.MultipartRequest('POST', _uri('/stories'));
    if (_token != null && _token!.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $_token';
    }
    request.fields['caption'] = caption;
    request.files.add(await http.MultipartFile.fromPath('media', media.path));
    final streamed = await request.send();
    return _decodeObject(await http.Response.fromStream(streamed));
  }

  /// Mark a story viewed (drives the story-ring state).
  Future<void> viewStory(String storyId) async {
    final res = await _http.post(
      _uri('/stories/$storyId/view'),
      headers: _headers(),
    );
    _decodeObject(res);
  }

  /// Delete your own story.
  Future<void> deleteStory(String storyId) async {
    final res = await _http.delete(
      _uri('/stories/$storyId'),
      headers: _headers(json: false),
    );
    _decodeObject(res);
  }

  /// Chat list (GET /conversations). Each item has `username`,
  /// `last_message` and `unread_count`.
  Future<List<Map<String, dynamic>>> getChats() async {
    final res = await _http.get(
      _uri('/conversations'),
      headers: _headers(json: false),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    return _listOfMaps(jsonDecode(res.body), 'conversations');
  }

  /// Messages in a conversation, oldest first.
  Future<List<Map<String, dynamic>>> getChatMessages(
    String conversationId,
  ) async {
    final res = await _http.get(
      _uri('/conversations/$conversationId/messages'),
      headers: _headers(json: false),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    return _listOfMaps(jsonDecode(res.body), 'messages');
  }

  /// Send a text message. Returns the stored message JSON.
  Future<Map<String, dynamic>> sendChatMessage({
    required String conversationId,
    required String text,
  }) async {
    final res = await _http.post(
      _uri('/conversations/$conversationId/messages'),
      headers: _headers(),
      body: jsonEncode({'text': text}),
    );
    return _decodeObject(res);
  }

  /// Mark the other participant's messages in a conversation as read.
  Future<void> markChatRead(String conversationId) async {
    final res = await _http.post(
      _uri('/conversations/$conversationId/read'),
      headers: _headers(),
    );
    _decodeObject(res);
  }

  /// In-app notifications, newest first.
  Future<List<Map<String, dynamic>>> getNotifications({
    bool unreadOnly = false,
  }) async {
    final res = await _http.get(
      _uri('/notifications${unreadOnly ? '?unread_only=1' : ''}'),
      headers: _headers(json: false),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    return _listOfMaps(jsonDecode(res.body), 'notifications');
  }

  /// Number of unread notifications (for the AppBar badge).
  Future<int> getUnreadNotificationCount() async {
    final res = await _http.get(
      _uri('/notifications/unread-count'),
      headers: _headers(json: false),
    );
    final body = _decodeObject(res);
    final n = body['unread_count'];
    return n is num ? n.toInt() : 0;
  }

  /// Mark one notification read.
  Future<void> markNotificationRead(String id) async {
    final res = await _http.post(
      _uri('/notifications/$id/read'),
      headers: _headers(),
    );
    _decodeObject(res);
  }

  /// Mark all notifications read.
  Future<void> markAllNotificationsRead() async {
    final res = await _http.post(
      _uri('/notifications/read-all'),
      headers: _headers(),
    );
    _decodeObject(res);
  }

  /// Per-type notification settings (`likes`, `comments`, `follows`,
  /// `dm`, `mentions`, `push_enabled`).
  Future<Map<String, dynamic>> getNotificationSettings() async {
    final res = await _http.get(
      _uri('/notifications/settings'),
      headers: _headers(json: false),
    );
    final body = _decodeObject(res);
    final raw = body['settings'];
    return raw is Map<String, dynamic> ? raw : <String, dynamic>{};
  }

  /// Save notification settings (partial map accepted). Returns the
  /// saved settings.
  Future<Map<String, dynamic>> updateNotificationSettings(
    Map<String, dynamic> settings,
  ) async {
    final res = await _http.patch(
      _uri('/notifications/settings'),
      headers: _headers(),
      body: jsonEncode(settings),
    );
    final body = _decodeObject(res);
    final raw = body['settings'];
    return raw is Map<String, dynamic> ? raw : settings;
  }

  // ------------------------------------------------------------------
  // Phase 4: Reels / Filters / Explore
  //
  // Same pattern as Phase 3: plain decoded JSON so lib/api.dart does
  // not import the feature layer. Typed clients live in
  // features/reels/reels_api.dart (ReelsApi) and
  // features/explore/explore_api.dart (ExploreApi) — prefer those from
  // screens. Endpoints live in backend/src/media.js and
  // backend/src/explore.js.
  // ------------------------------------------------------------------

  /// Reels feed, newest first. Each item has `video_url`,
  /// `thumbnail_url`, `caption`, `music`, `duration_sec`, `like_count`,
  /// `comment_count`, `liked_by_me`.
  Future<List<Map<String, dynamic>>> getReelsRaw({int limit = 50}) async {
    final res = await _http.get(
      _uri('/reels?limit=$limit'),
      headers: _headers(json: false),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    return _listOfMaps(jsonDecode(res.body), 'reels');
  }

  /// One reel by id.
  Future<Map<String, dynamic>> getReelRaw(String reelId) async {
    final res = await _http.get(
      _uri('/reels/$reelId'),
      headers: _headers(json: false),
    );
    return _decodeObject(res);
  }

  /// Toggle the like on a reel. Returns `{ reel_id, liked, like_count }`.
  Future<Map<String, dynamic>> toggleReelLikeRaw(String reelId) async {
    final res = await _http.post(
      _uri('/reels/$reelId/like'),
      headers: _headers(),
    );
    return _decodeObject(res);
  }

  /// Comments on a reel, oldest first.
  Future<List<Map<String, dynamic>>> getReelCommentsRaw(String reelId) async {
    final res = await _http.get(
      _uri('/reels/$reelId/comments'),
      headers: _headers(json: false),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    return _listOfMaps(jsonDecode(res.body), 'comments');
  }

  /// Add a comment to a reel. Returns the created comment JSON.
  Future<Map<String, dynamic>> addReelCommentRaw({
    required String reelId,
    required String text,
  }) async {
    final res = await _http.post(
      _uri('/reels/$reelId/comments'),
      headers: _headers(),
      body: jsonEncode({'text': text}),
    );
    return _decodeObject(res);
  }

  /// Delete your own reel.
  Future<void> deleteReelRaw(String reelId) async {
    final res = await _http.delete(
      _uri('/reels/$reelId'),
      headers: _headers(json: false),
    );
    _decodeObject(res);
  }

  /// Explore feed for a tab ('for_you' | 'trending' | 'recent').
  /// Returns `{ tab, posts, reels }`.
  Future<Map<String, dynamic>> getExploreRaw({
    String tab = 'for_you',
    int limit = 50,
  }) async {
    final res = await _http.get(
      _uri('/explore?tab=$tab&limit=$limit'),
      headers: _headers(json: false),
    );
    return _decodeObject(res);
  }

  /// Trending tab via its own path (GET /explore/trending).
  Future<Map<String, dynamic>> getExploreTrendingRaw({int limit = 50}) async {
    final res = await _http.get(
      _uri('/explore/trending?limit=$limit'),
      headers: _headers(json: false),
    );
    return _decodeObject(res);
  }

  /// Recent tab via its own path (GET /explore/recent).
  Future<Map<String, dynamic>> getExploreRecentRaw({int limit = 50}) async {
    final res = await _http.get(
      _uri('/explore/recent?limit=$limit'),
      headers: _headers(json: false),
    );
    return _decodeObject(res);
  }

  /// Search users / posts / hashtags.
  /// Returns `{ q, type, users, posts, hashtags }`.
  Future<Map<String, dynamic>> searchRaw(
    String query, {
    String type = 'all',
  }) async {
    final res = await _http.get(
      _uri('/search?q=${Uri.encodeQueryComponent(query)}&type=$type'),
      headers: _headers(json: false),
    );
    return _decodeObject(res);
  }

  /// Server-side image processing (resize + brightness/contrast/
  /// saturation, named filter only when Sharp is installed).
  /// Returns the stored image URL.
  Future<String> processImageRaw({
    required File image,
    String filter = 'none',
    int brightness = 0,
    int contrast = 100,
    int saturation = 100,
    int width = 1080,
    int quality = 85,
  }) async {
    final uri = _uri('/media/process-image').replace(queryParameters: {
      'filter': filter,
      'brightness': brightness.toString(),
      'contrast': contrast.toString(),
      'saturation': saturation.toString(),
      'width': width.toString(),
      'quality': quality.toString(),
    });
    final request = http.MultipartRequest('POST', uri);
    if (_token != null && _token!.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $_token';
    }
    request.files.add(await http.MultipartFile.fromPath('image', image.path));
    final streamed = await request.send();
    final body = _decodeObject(await http.Response.fromStream(streamed));
    return (body['image_url'] as String?) ?? '';
  }

  // ------------------------------------------------------------------
  // Phase 5: Live streaming / Shopping
  //
  // Same pattern as Phase 3/4: plain decoded JSON so lib/api.dart does
  // not import the feature layer. Typed clients live in
  // features/live/live_api.dart (LiveApi) and
  // features/shop/shop_api.dart (ShopApi) — prefer those from screens.
  // Endpoints live in backend/src/live-shop.js (+ src/agora.js for
  // the Agora RTC token). Agora mode is server-side only: without
  // AGORA_APP_ID / AGORA_APP_CERTIFICATE the server is local-preview
  // (viewer count + comments work, no video) and getLiveTokenRaw
  // returns a 503.
  // ------------------------------------------------------------------

  /// Start a live stream. Returns the stream JSON plus `mode`
  /// ('local' | 'agora'), an `agora` note, and — Agora mode only — a
  /// short-lived publisher `token` (+ `token_expires_at`).
  Future<Map<String, dynamic>> startLiveRaw(String title) async {
    final res = await _http.post(
      _uri('/live/start'),
      headers: _headers(),
      body: jsonEncode({'title': title}),
    );
    return _decodeObject(res);
  }

  /// Currently live streams: `{ streams: [...], mode: 'local'|'agora' }`.
  Future<Map<String, dynamic>> listLiveRaw() async {
    final res = await _http.get(_uri('/live'), headers: _headers(json: false));
    return _decodeObject(res);
  }

  /// One stream (live or ended).
  Future<Map<String, dynamic>> getLiveRaw(String streamId) async {
    final res = await _http.get(
      _uri('/live/$streamId'),
      headers: _headers(json: false),
    );
    return _decodeObject(res);
  }

  /// End your own stream. Returns the ended stream JSON.
  Future<Map<String, dynamic>> endLiveRaw(String streamId) async {
    final res = await _http.post(
      _uri('/live/$streamId/end'),
      headers: _headers(),
    );
    return _decodeObject(res);
  }

  /// Join a live stream as a viewer. Returns `{ stream_id, viewer_count }`.
  Future<Map<String, dynamic>> joinLiveRaw(String streamId) async {
    final res = await _http.post(
      _uri('/live/$streamId/join'),
      headers: _headers(),
    );
    return _decodeObject(res);
  }

  /// Leave a live stream's viewer list.
  Future<Map<String, dynamic>> leaveLiveRaw(String streamId) async {
    final res = await _http.post(
      _uri('/live/$streamId/leave'),
      headers: _headers(),
    );
    return _decodeObject(res);
  }

  /// Viewer count + viewer usernames for a stream.
  Future<Map<String, dynamic>> getLiveViewersRaw(String streamId) async {
    final res = await _http.get(
      _uri('/live/$streamId/viewers'),
      headers: _headers(json: false),
    );
    return _decodeObject(res);
  }

  /// Live comments on a stream, oldest first.
  Future<List<Map<String, dynamic>>> getLiveCommentsRaw(String streamId) async {
    final res = await _http.get(
      _uri('/live/$streamId/comments'),
      headers: _headers(json: false),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    return _listOfMaps(jsonDecode(res.body), 'comments');
  }

  /// Post a live comment. Returns the created comment JSON.
  Future<Map<String, dynamic>> postLiveCommentRaw({
    required String streamId,
    required String text,
  }) async {
    final res = await _http.post(
      _uri('/live/$streamId/comments'),
      headers: _headers(),
      body: jsonEncode({'text': text}),
    );
    return _decodeObject(res);
  }

  /// Agora RTC token for a stream's channel. Agora mode only — in
  /// local-preview mode the server answers 503. Broadcaster gets a
  /// publisher token, other viewers a subscriber token.
  Future<Map<String, dynamic>> getLiveTokenRaw(String streamId) async {
    final res = await _http.get(
      _uri('/live/$streamId/token'),
      headers: _headers(json: false),
    );
    return _decodeObject(res);
  }

  /// Create a product. Returns the created product JSON.
  Future<Map<String, dynamic>> createProductRaw({
    required String name,
    required double price,
    String currency = 'USD',
    String link = '',
    String imageUrl = '',
  }) async {
    final res = await _http.post(
      _uri('/products'),
      headers: _headers(),
      body: jsonEncode({
        'name': name,
        'price': price,
        'currency': currency,
        'link': link,
        'image_url': imageUrl,
      }),
    );
    return _decodeObject(res);
  }

  /// List products (`?user_id=` filters by owner).
  Future<List<Map<String, dynamic>>> listProductsRaw({String? userId}) async {
    final path = userId != null ? '/products?user_id=$userId' : '/products';
    final res = await _http.get(_uri(path), headers: _headers(json: false));
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    return _listOfMaps(jsonDecode(res.body), 'products');
  }

  /// Global shopping feed: `{ products: [...], tagged_posts: [...] }`.
  /// Each tagged post embeds its `tags` (x/y + full product details).
  Future<Map<String, dynamic>> getShopRaw() async {
    final res = await _http.get(_uri('/shop'), headers: _headers(json: false));
    return _decodeObject(res);
  }

  /// A user's shop: `{ user_id, products, tagged_posts }`.
  Future<Map<String, dynamic>> getUserShopRaw(String userId) async {
    final res = await _http.get(
      _uri('/users/$userId/shop'),
      headers: _headers(json: false),
    );
    return _decodeObject(res);
  }

  /// Tag a product on a post at normalised (x, y) — 0..1 from top-left.
  /// Returns the tag JSON with the product embedded. Re-tagging the
  /// same product moves it instead of duplicating it.
  Future<Map<String, dynamic>> tagProductRaw({
    required String postId,
    required String productId,
    required double x,
    required double y,
  }) async {
    final res = await _http.post(
      _uri('/posts/$postId/tags'),
      headers: _headers(),
      body: jsonEncode({
        'product_id': int.tryParse(productId) ?? productId,
        'x': x,
        'y': y,
      }),
    );
    return _decodeObject(res);
  }

  /// Tags on a post, each with full product details.
  Future<List<Map<String, dynamic>>> getPostTagsRaw(String postId) async {
    final res = await _http.get(
      _uri('/posts/$postId/tags'),
      headers: _headers(json: false),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    return _listOfMaps(jsonDecode(res.body), 'tags');
  }

  static List<Map<String, dynamic>> _listOfMaps(dynamic body, String key) {
    final raw = body is Map<String, dynamic> ? (body[key] ?? body['data']) : null;
    if (raw is! List) return <Map<String, dynamic>>[];
    return raw.whereType<Map<String, dynamic>>().toList();
  }
}
