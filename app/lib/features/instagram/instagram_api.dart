/// Instagram API client (official Instagram API with Instagram Login).
///
/// Talks to the backend's /auth/instagram/* and /instagram/* routes
/// (backend/src/instagram.js) with the same base URL and Bearer token
/// as [ApiClient]. It deliberately does NOT call Meta directly: the
/// app secret and token exchange live server-side only, and no
/// Instagram password is ever collected.
///
/// Endpoints (see the backend contract):
///   GET  /auth/instagram/start  -> { url }  (open in external browser)
///   GET  /instagram/me          -> { connected, username, ... }
///   GET  /instagram/media       -> { data: [...] }
///   POST /instagram/import      -> created Private Insta post
///   POST /instagram/disconnect  -> { ok: true }
///   POST /instagram/embed       -> { html, type }

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../api.dart';
import '../../models.dart';
import 'instagram_models.dart';

class InstagramApi {
  InstagramApi(this._api);

  final ApiClient _api;

  final http.Client _http = http.Client();

  Map<String, String> _headers({bool json = true}) {
    final headers = <String, String>{};
    if (json) headers['Content-Type'] = 'application/json';
    final token = _api.token;
    if (token.isNotEmpty) headers['Authorization'] = 'Bearer $token';
    return headers;
  }

  Uri _uri(String path) {
    final base = ApiClient.baseUrl.endsWith('/')
        ? ApiClient.baseUrl.substring(0, ApiClient.baseUrl.length - 1)
        : ApiClient.baseUrl;
    final clean = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$base$clean');
  }

  Never _throwFor(http.Response res) {
    var message = 'Request failed (${res.statusCode})';
    try {
      final body = jsonDecode(res.body);
      if (body is Map<String, dynamic>) {
        final m = body['message'] ?? body['error'];
        if (m is String && m.isNotEmpty) message = m;
      }
    } catch (_) {
      if (res.body.isNotEmpty && res.body.length < 200) message = res.body;
    }
    throw ApiException(message, res.statusCode);
  }

  Map<String, dynamic> _decode(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    if (res.body.isEmpty) return <String, dynamic>{};
    final body = jsonDecode(res.body);
    return body is Map<String, dynamic> ? body : <String, dynamic>{'data': body};
  }

  /// Connection status of the signed-in user's Instagram account.
  Future<InstagramConnection> getStatus() async {
    final res = await _http.get(
      _uri('/instagram/me'),
      headers: _headers(json: false),
    );
    return InstagramConnection.fromJson(_decode(res));
  }

  /// Official Instagram authorisation URL. Open it in the external
  /// browser / Custom Tab (url_launcher) — never in a WebView, so the
  /// user types their Instagram password only on Instagram's own page.
  Future<String> getStartUrl() async {
    final res = await _http.get(
      _uri('/auth/instagram/start'),
      headers: _headers(json: false),
    );
    final body = _decode(res);
    final url = (body['url'] as String?) ?? '';
    if (url.isEmpty) throw ApiException('Server did not return an Instagram login URL');
    return url;
  }

  /// The connected account's own Instagram media, newest first.
  Future<List<InstagramMedia>> getMedia() async {
    final res = await _http.get(
      _uri('/instagram/media'),
      headers: _headers(json: false),
    );
    final body = _decode(res);
    final raw = body['data'];
    if (raw is! List) return <InstagramMedia>[];
    return raw.whereType<Map<String, dynamic>>().map(InstagramMedia.fromJson).toList();
  }

  /// Import one Instagram media item as a Private Insta post.
  /// Returns the created post.
  Future<Post> importMedia(String mediaId) async {
    final res = await _http.post(
      _uri('/instagram/import'),
      headers: _headers(),
      body: jsonEncode({'media_id': mediaId}),
    );
    return Post.fromJson(_decode(res));
  }

  /// Disconnect the Instagram account: revokes the token server-side
  /// and deletes the stored connection.
  Future<void> disconnect() async {
    final res = await _http.post(
      _uri('/instagram/disconnect'),
      headers: _headers(),
    );
    _decode(res);
  }

  /// Embed HTML for a public Instagram post URL (Meta oEmbed).
  /// Throws [ApiException] for private / missing posts.
  Future<InstagramEmbed> getEmbed(String url) async {
    final res = await _http.post(
      _uri('/instagram/embed'),
      headers: _headers(),
      body: jsonEncode({'url': url}),
    );
    return InstagramEmbed.fromJson(_decode(res));
  }
}
