/// Live-streaming API client (Phase 5, Agent 5).
///
/// Talks to the backend's /live/* routes (backend/src/live-shop.js) with
/// the same base URL and Bearer token as [ApiClient]. It deliberately does
/// NOT use socket.io: no socket.io client dependency is installed, so live
/// comments / viewer counts are polled (see [LiveRoomScreen]). When
/// Socket.io is added, the server will emit `live_comment` for each new
/// live comment — the REST responses already carry that event name.

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../api.dart';
import 'live_models.dart';

class LiveApi {
  LiveApi(this._api);

  final ApiClient _api;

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
    return Uri.parse('$base$path');
  }

  Never _throwFor(http.Response res) {
    var message = 'Request failed (${res.statusCode})';
    try {
      final body = jsonDecode(res.body);
      if (body is Map<String, dynamic>) {
        final m = body['message'] ?? body['error'];
        if (m is String && m.isNotEmpty) message = m;
      }
    } catch (_) {}
    throw ApiException(message, res.statusCode);
  }

  Map<String, dynamic> _decode(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    if (res.body.isEmpty) return <String, dynamic>{};
    final body = jsonDecode(res.body);
    return body is Map<String, dynamic> ? body : <String, dynamic>{'data': body};
  }

  /// Start a stream. Returns (stream, mode, agoraNote, token).
  /// `mode` is 'local' unless the server has Agora credentials set;
  /// in Agora mode `token` is a short-lived publisher RTC token for
  /// this stream's channel (empty string in local mode).
  Future<({LiveStream stream, String mode, String agoraNote, String token})> startLive(
    String title,
  ) async {
    final res = await _http.post(
      _uri('/live/start'),
      headers: _headers(),
      body: jsonEncode({'title': title}),
    );
    final body = _decode(res);
    final stream = LiveStream.fromJson(body);
    final agora = body['agora'];
    final note = agora is Map<String, dynamic>
        ? (agora['note'] as String? ?? '')
        : '';
    return (
      stream: stream,
      mode: (body['mode'] as String?) ?? 'local',
      agoraNote: note,
      token: (body['token'] as String?) ?? '',
    );
  }

  /// Agora RTC token for a stream's channel (Agora mode only — the
  /// server answers 503 in local-preview mode). The broadcaster gets a
  /// publisher token, other viewers a subscriber token. Returns
  /// (token, channel, role, expiresAt).
  Future<({String token, String channel, String role, int expiresAt})> getToken(
    String streamId,
  ) async {
    final res = await _http.get(
      _uri('/live/$streamId/token'),
      headers: _headers(json: false),
    );
    final body = _decode(res);
    return (
      token: (body['token'] as String?) ?? '',
      channel: (body['channel'] as String?) ?? '',
      role: (body['role'] as String?) ?? '',
      expiresAt: (body['expires_at'] as num?)?.toInt() ?? 0,
    );
  }

  Future<LiveStream> endLive(String streamId) async {
    final res = await _http.post(_uri('/live/$streamId/end'), headers: _headers());
    return LiveStream.fromJson(_decode(res));
  }

  /// Currently live streams. Also returns the server's live mode.
  Future<({List<LiveStream> streams, String mode})> listLive() async {
    final res = await _http.get(_uri('/live'), headers: _headers(json: false));
    final body = _decode(res);
    final raw = body['streams'];
    final streams = raw is List
        ? raw.whereType<Map<String, dynamic>>().map(LiveStream.fromJson).toList()
        : <LiveStream>[];
    return (streams: streams, mode: (body['mode'] as String?) ?? 'local');
  }

  Future<LiveStream> getStream(String streamId) async {
    final res = await _http.get(_uri('/live/$streamId'), headers: _headers(json: false));
    return LiveStream.fromJson(_decode(res));
  }

  Future<int> joinLive(String streamId) async {
    final res = await _http.post(_uri('/live/$streamId/join'), headers: _headers());
    final body = _decode(res);
    return (body['viewer_count'] as num?)?.toInt() ?? 0;
  }

  Future<int> leaveLive(String streamId) async {
    final res = await _http.post(_uri('/live/$streamId/leave'), headers: _headers());
    final body = _decode(res);
    return (body['viewer_count'] as num?)?.toInt() ?? 0;
  }

  Future<List<LiveComment>> getComments(String streamId) async {
    final res = await _http.get(
      _uri('/live/$streamId/comments'),
      headers: _headers(json: false),
    );
    final body = _decode(res);
    final raw = body['comments'];
    if (raw is! List) return <LiveComment>[];
    return raw.whereType<Map<String, dynamic>>().map(LiveComment.fromJson).toList();
  }

  Future<LiveComment> postComment(String streamId, String text) async {
    final res = await _http.post(
      _uri('/live/$streamId/comments'),
      headers: _headers(),
      body: jsonEncode({'text': text}),
    );
    return LiveComment.fromJson(_decode(res));
  }

  final http.Client _http = http.Client();
}
