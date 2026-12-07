/// Live-streaming models (Phase 5, Agent 5).
///
/// Mirrors the backend's `live_streams` / `live_comments` / `live_viewers`
/// rows (see backend/src/live-shop.js). No video SDK is involved here:
/// the app is a local-preview client until Agora credentials are set
/// (AGORA_APP_ID / AGORA_APP_CERTIFICATE on the server).

int _asInt(dynamic value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

String _asString(dynamic value, [String fallback = '']) {
  if (value == null) return fallback;
  if (value is String) return value;
  return value.toString();
}

class LiveStream {
  final String id;
  final String userId;
  final String username;
  final String title;
  final String status; // 'live' | 'ended'
  final String channelName;
  final int viewerCount;
  final String? startedAt;
  final String? endedAt;

  const LiveStream({
    required this.id,
    required this.userId,
    required this.username,
    required this.title,
    required this.status,
    required this.channelName,
    this.viewerCount = 0,
    this.startedAt,
    this.endedAt,
  });

  bool get isLive => status == 'live';

  factory LiveStream.fromJson(Map<String, dynamic> json) {
    return LiveStream(
      id: _asString(json['id'] ?? json['_id']),
      userId: _asString(json['userId'] ?? json['user_id']),
      username: _asString(json['username'] ?? 'unknown'),
      title: _asString(json['title'], 'Live'),
      status: _asString(json['status'], 'live'),
      channelName: _asString(json['channelName'] ?? json['channel_name']),
      viewerCount: _asInt(json['viewerCount'] ?? json['viewer_count']),
      startedAt: json['startedAt'] as String? ?? json['started_at'] as String?,
      endedAt: json['endedAt'] as String? ?? json['ended_at'] as String?,
    );
  }
}

class LiveComment {
  final String id;
  final String streamId;
  final String userId;
  final String username;
  final String text;
  final String? createdAt;

  const LiveComment({
    required this.id,
    required this.streamId,
    required this.userId,
    required this.username,
    required this.text,
    this.createdAt,
  });

  factory LiveComment.fromJson(Map<String, dynamic> json) {
    return LiveComment(
      id: _asString(json['id'] ?? json['_id']),
      streamId: _asString(json['streamId'] ?? json['stream_id']),
      userId: _asString(json['userId'] ?? json['user_id']),
      username: _asString(json['username'] ?? 'unknown'),
      text: _asString(json['text'] ?? json['content']),
      createdAt: json['createdAt'] as String? ?? json['created_at'] as String?,
    );
  }
}
