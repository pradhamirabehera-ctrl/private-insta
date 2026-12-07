import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../api.dart';
import '../../models.dart';
import '../reels/reel.dart';

/// HTTP calls for Explore + Search. Kept separate from [ApiClient]
/// (Agent 1's file) so this feature is additive: it only reads
/// [ApiClient.baseUrl] / [ApiClient.token]. Endpoints live in
/// backend/src/explore.js.
class ExploreApi {
  ExploreApi(this._api);

  final ApiClient _api;

  Uri _uri(String path) {
    final base = ApiClient.baseUrl.endsWith('/')
        ? ApiClient.baseUrl.substring(0, ApiClient.baseUrl.length - 1)
        : ApiClient.baseUrl;
    return Uri.parse('$base$path');
  }

  Map<String, String> get _authHeaders {
    final token = _api.token;
    return {
      if (token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  /// Explore feed for a tab: 'for_you' | 'trending' | 'recent'.
  /// Returns the tab's posts plus the newest reels (for the Reels strip).
  Future<({List<Post> posts, List<Reel> reels})> getExplore({
    String tab = 'for_you',
    int limit = 50,
  }) async {
    final res = await http.get(
      _uri('/explore?tab=$tab&limit=$limit'),
      headers: _authHeaders,
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException('Could not load explore (${res.statusCode})', res.statusCode);
    }
    return _parseExplore(res.body);
  }

  /// Trending tab via its own path (GET /explore/trending).
  Future<({List<Post> posts, List<Reel> reels})> getTrending({int limit = 50}) async {
    return _getExplorePath('/explore/trending', limit);
  }

  /// Recent tab via its own path (GET /explore/recent).
  Future<({List<Post> posts, List<Reel> reels})> getRecent({int limit = 50}) async {
    return _getExplorePath('/explore/recent', limit);
  }

  Future<({List<Post> posts, List<Reel> reels})> _getExplorePath(
    String path,
    int limit,
  ) async {
    final res = await http.get(
      _uri('$path?limit=$limit'),
      headers: _authHeaders,
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException('Could not load explore (${res.statusCode})', res.statusCode);
    }
    return _parseExplore(res.body);
  }

  ({List<Post> posts, List<Reel> reels}) _parseExplore(String bodyJson) {
    final body = jsonDecode(bodyJson);
    if (body is! Map<String, dynamic>) return (posts: <Post>[], reels: <Reel>[]);
    final posts = (body['posts'] as List? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(Post.fromJson)
        .toList();
    final reels = (body['reels'] as List? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(Reel.fromJson)
        .toList();
    return (posts: posts, reels: reels);
  }

  /// Search users / posts / hashtags. [type] is one of
  /// 'users' | 'posts' | 'hashtags' | 'all'.
  Future<({List<User> users, List<Post> posts, List<({String tag, int count})> hashtags})> search(
    String query, {
    String type = 'all',
  }) async {
    final res = await http.get(
      _uri('/search?q=${Uri.encodeQueryComponent(query)}&type=$type'),
      headers: _authHeaders,
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      String message = 'Search failed (${res.statusCode})';
      try {
        final body = jsonDecode(res.body);
        if (body is Map<String, dynamic> && body['error'] is String) {
          message = body['error'] as String;
        }
      } catch (_) {}
      throw ApiException(message, res.statusCode);
    }
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final users = (body['users'] as List? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(User.fromJson)
        .toList();
    final posts = (body['posts'] as List? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(Post.fromJson)
        .toList();
    final hashtags = (body['hashtags'] as List? ?? [])
        .whereType<Map<String, dynamic>>()
        .map((h) => (
              tag: (h['tag'] ?? '').toString(),
              count: h['count'] is num ? (h['count'] as num).toInt() : 0,
            ))
        .toList();
    return (users: users, posts: posts, hashtags: hashtags);
  }
}
