/// A short vertical video (Reel). Mirrors the backend `reels` table
/// (see backend/src/media.js): video_url, thumbnail_url, caption, music,
/// duration_sec (<= 60), author.
///
/// Local `_asString` helper is used because the identically-named helpers
/// in models.dart are library-private.

String _asString(dynamic value, [String fallback = '']) {
  if (value == null) return fallback;
  if (value is String) return value;
  return value.toString();
}

class Reel {
  final String id;
  final String userId;
  final String username;
  final String? authorAvatarUrl;
  final String videoUrl;
  final String? thumbnailUrl;
  final String caption;
  final String music;
  final double durationSec;
  final DateTime? createdAt;
  final int likeCount;
  final int commentCount;
  final bool likedByMe;

  const Reel({
    required this.id,
    required this.userId,
    required this.username,
    this.authorAvatarUrl,
    required this.videoUrl,
    this.thumbnailUrl,
    required this.caption,
    required this.music,
    required this.durationSec,
    this.createdAt,
    this.likeCount = 0,
    this.commentCount = 0,
    this.likedByMe = false,
  });

  factory Reel.fromJson(Map<String, dynamic> json) {
    final raw = json['reel'] is Map<String, dynamic>
        ? json['reel'] as Map<String, dynamic>
        : json;
    return Reel(
      id: _asString(raw['id'] ?? raw['_id']),
      userId: _asString(raw['userId'] ?? raw['user_id']),
      username: _asString(raw['username'] ?? raw['author_username'] ?? 'unknown'),
      authorAvatarUrl:
          (raw['authorAvatarUrl'] ?? raw['author_avatar_url']) as String?,
      videoUrl: _asString(raw['videoUrl'] ?? raw['video_url']),
      thumbnailUrl:
          (raw['thumbnailUrl'] ?? raw['thumbnail_url']) as String?,
      caption: _asString(raw['caption']),
      music: _asString(raw['music']),
      durationSec: raw['durationSec'] is num
          ? (raw['durationSec'] as num).toDouble()
          : double.tryParse(_asString(raw['duration_sec'])) ?? 0,
      createdAt: raw['createdAt'] == null
          ? null
          : DateTime.tryParse(_asString(raw['createdAt'])),
      likeCount: raw['like_count'] is num ? (raw['like_count'] as num).toInt() : 0,
      commentCount:
          raw['comment_count'] is num ? (raw['comment_count'] as num).toInt() : 0,
      likedByMe: raw['liked_by_me'] == true,
    );
  }
}
