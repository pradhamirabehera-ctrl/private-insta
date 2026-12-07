import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../api.dart';
import 'reel.dart';

/// HTTP calls for Reels + server-side image processing.
///
/// Kept separate from [ApiClient] (Agent 1's file) so this feature is
/// additive: it only reads [ApiClient.baseUrl] / [ApiClient.token].
/// Endpoints live in backend/src/media.js.
class ReelsApi {
  ReelsApi(this._api);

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

  /// Newest reels first. Returns [] when the backend has none yet.
  Future<List<Reel>> getReels({int limit = 50}) async {
    final res = await http.get(
      _uri('/reels?limit=$limit'),
      headers: _authHeaders,
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException('Could not load reels (${res.statusCode})', res.statusCode);
    }
    final body = jsonDecode(res.body);
    final list = body is Map<String, dynamic> ? body['reels'] : body;
    if (list is! List) return <Reel>[];
    return list.whereType<Map<String, dynamic>>().map(Reel.fromJson).toList();
  }

  /// Upload a reel. [video] must be <= 60 s (the picker caps it, and the
  /// server re-checks with ffprobe). Optional [trimStart]/[trimEnd] in
  /// seconds are applied server-side with FFmpeg before storing.
  Future<Reel> uploadReel({
    required File video,
    required String caption,
    String music = '',
    double? durationSec,
    double? trimStart,
    double? trimEnd,
  }) async {
    final request = http.MultipartRequest('POST', _uri('/reels'));
    request.headers.addAll(_authHeaders);
    request.fields['caption'] = caption;
    request.fields['music'] = music;
    if (durationSec != null) request.fields['duration_sec'] = durationSec.toString();
    if (trimStart != null) request.fields['trim_start'] = trimStart.toString();
    if (trimEnd != null) request.fields['trim_end'] = trimEnd.toString();
    request.files.add(await http.MultipartFile.fromPath('video', video.path));
    final streamed = await request.send();
    final res = await http.Response.fromStream(streamed);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      String message = 'Upload failed (${res.statusCode})';
      try {
        final body = jsonDecode(res.body);
        if (body is Map<String, dynamic> && body['error'] is String) {
          message = body['error'] as String;
        }
      } catch (_) {}
      throw ApiException(message, res.statusCode);
    }
    return Reel.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  /// One reel by id.
  Future<Reel> getReel(String reelId) async {
    final res = await http.get(_uri('/reels/$reelId'), headers: _authHeaders);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException('Could not load reel (${res.statusCode})', res.statusCode);
    }
    return Reel.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  /// Toggle the like on a reel. Returns (liked, likeCount).
  Future<({bool liked, int likeCount})> toggleLike(String reelId) async {
    final res = await http.post(
      _uri('/reels/$reelId/like'),
      headers: _authHeaders,
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException('Could not like reel (${res.statusCode})', res.statusCode);
    }
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return (
      liked: body['liked'] == true,
      likeCount: body['like_count'] is num ? (body['like_count'] as num).toInt() : 0,
    );
  }

  /// Explicit unlike.
  Future<int> unlikeReel(String reelId) async {
    final res = await http.delete(
      _uri('/reels/$reelId/like'),
      headers: _authHeaders,
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException('Could not unlike reel (${res.statusCode})', res.statusCode);
    }
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return body['like_count'] is num ? (body['like_count'] as num).toInt() : 0;
  }

  /// Comments on a reel, oldest first.
  Future<List<Map<String, dynamic>>> getReelComments(String reelId) async {
    final res = await http.get(
      _uri('/reels/$reelId/comments'),
      headers: _authHeaders,
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException('Could not load comments (${res.statusCode})', res.statusCode);
    }
    final body = jsonDecode(res.body);
    final list = body is Map<String, dynamic> ? body['comments'] : body;
    if (list is! List) return <Map<String, dynamic>>[];
    return list.whereType<Map<String, dynamic>>().toList();
  }

  /// Add a comment to a reel. Returns the created comment JSON.
  Future<Map<String, dynamic>> addReelComment(String reelId, String text) async {
    final res = await http.post(
      _uri('/reels/$reelId/comments'),
      headers: {..._authHeaders, 'Content-Type': 'application/json'},
      body: jsonEncode({'text': text}),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      String message = 'Could not comment (${res.statusCode})';
      try {
        final body = jsonDecode(res.body);
        if (body is Map<String, dynamic> && body['error'] is String) {
          message = body['error'] as String;
        }
      } catch (_) {}
      throw ApiException(message, res.statusCode);
    }
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  /// Delete your own reel.
  Future<void> deleteReel(String reelId) async {
    final res = await http.delete(
      _uri('/reels/$reelId'),
      headers: _authHeaders,
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      String message = 'Could not delete reel (${res.statusCode})';
      try {
        final body = jsonDecode(res.body);
        if (body is Map<String, dynamic> && body['error'] is String) {
          message = body['error'] as String;
        }
      } catch (_) {}
      throw ApiException(message, res.statusCode);
    }
  }

  /// Server-side image resize/compress (+ adjustments). Mirrors the
  /// Flutter filter sliders: brightness -100..100, contrast/saturation
  /// 0..200 (100 = unchanged). The named `filter` is applied only when
  /// the backend has Sharp installed; otherwise the preview you see in
  /// FilterPreviewScreen (ColorFiltered) is what you get in-app, and the
  /// stored image keeps the adjustments but not the named filter.
  /// Returns the stored image URL.
  Future<String> processImage({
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
    request.headers.addAll(_authHeaders);
    request.files.add(await http.MultipartFile.fromPath('image', image.path));
    final streamed = await request.send();
    final res = await http.Response.fromStream(streamed);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException('Image processing failed (${res.statusCode})', res.statusCode);
    }
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return body['image_url'] as String? ?? '';
  }
}
