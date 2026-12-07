/// Models for the official Instagram integration (Instagram API with
/// Instagram Login — OAuth only, no scraping, no passwords).
///
/// The backend (backend/src/instagram.js) owns the OAuth exchange and
/// encrypted token storage; these models only describe what the API
/// returns to the app. See `instagram_api.dart`.

String _asString(dynamic value, [String fallback = '']) {
  if (value == null) return fallback;
  if (value is String) return value;
  return value.toString();
}

DateTime? _asDateTime(dynamic value) {
  if (value == null) return null;
  if (value is int) {
    // Seconds-since-epoch (Meta-style) or milliseconds.
    return DateTime.fromMillisecondsSinceEpoch(
      value > 10000000000 ? value : value * 1000,
      isUtc: true,
    ).toLocal();
  }
  if (value is String) return DateTime.tryParse(value)?.toLocal();
  return null;
}

/// Result of GET /instagram/me.
///
/// `{connected: false}` when nothing is linked; when connected the
/// server also returns the Instagram username, account type and the
/// token's expiry / last sync time.
class InstagramConnection {
  final bool connected;

  /// Instagram username, e.g. "mybusiness". Null when not connected.
  final String? username;

  /// Instagram user id (ig_user_id). Null when not connected.
  final String? igUserId;

  /// "Business" | "Media_Creator" (Meta's account_type values).
  final String? accountType;

  /// Last successful sync with Instagram. Null when never synced.
  final DateTime? lastSyncedAt;

  /// When the stored long-lived token expires. Null when unknown.
  final DateTime? expiresAt;

  /// True when the token is expired or the permission was revoked —
  /// the UI offers "Reconnect" in that case.
  final bool needsReconnect;

  const InstagramConnection({
    required this.connected,
    this.username,
    this.igUserId,
    this.accountType,
    this.lastSyncedAt,
    this.expiresAt,
    this.needsReconnect = false,
  });

  factory InstagramConnection.fromJson(Map<String, dynamic> json) {
    final connected = json['connected'] == true;
    final error = _asString(json['error']);
    return InstagramConnection(
      connected: connected,
      username: json['username'] as String?,
      igUserId: _asString(json['ig_user_id'] ?? json['igUserId']).isEmpty
          ? null
          : _asString(json['ig_user_id'] ?? json['igUserId']),
      accountType: json['account_type'] as String?,
      lastSyncedAt: _asDateTime(json['last_synced_at'] ?? json['lastSyncedAt']),
      expiresAt: _asDateTime(json['expires_at'] ?? json['expiresAt']),
      // The backend flags expired/revoked tokens explicitly; a
      // non-empty error on a disconnected response means the same.
      needsReconnect:
          json['needs_reconnect'] == true || json['token_expired'] == true || error.isNotEmpty,
    );
  }

  /// True when the token expires within [within] (default 7 days).
  bool get expiresSoon {
    final exp = expiresAt;
    if (exp == null) return false;
    return exp.isBefore(DateTime.now().add(const Duration(days: 7)));
  }
}

/// One media item of the connected Instagram account
/// (GET /instagram/media).
class InstagramMedia {
  final String id;

  /// Caption text, if any.
  final String caption;

  /// "IMAGE" | "VIDEO" | "CAROUSEL_ALBUM".
  final String mediaType;

  /// Direct media URL (image, or video file for VIDEO).
  final String mediaUrl;

  /// Thumbnail URL (videos / albums). Empty for plain images.
  final String thumbnailUrl;

  /// ISO timestamp of the Instagram post.
  final DateTime? timestamp;

  /// Public Instagram permalink, e.g. https://www.instagram.com/p/...
  final String permalink;

  const InstagramMedia({
    required this.id,
    this.caption = '',
    this.mediaType = 'IMAGE',
    this.mediaUrl = '',
    this.thumbnailUrl = '',
    this.timestamp,
    this.permalink = '',
  });

  factory InstagramMedia.fromJson(Map<String, dynamic> json) {
    return InstagramMedia(
      id: _asString(json['id']),
      caption: _asString(json['caption']),
      mediaType: _asString(json['media_type'] ?? json['mediaType'], 'IMAGE'),
      mediaUrl: _asString(json['media_url'] ?? json['mediaUrl']),
      thumbnailUrl: _asString(json['thumbnail_url'] ?? json['thumbnailUrl']),
      timestamp: _asDateTime(json['timestamp']),
      permalink: _asString(json['permalink']),
    );
  }

  /// Best URL for a grid thumbnail: videos/albums have a thumbnail,
  /// plain images only have the media URL.
  String get displayUrl => thumbnailUrl.isNotEmpty ? thumbnailUrl : mediaUrl;

  bool get isVideo => mediaType == 'VIDEO';
  bool get isCarousel => mediaType == 'CAROUSEL_ALBUM';
}

/// Result of POST /instagram/embed: the embed HTML for a public post
/// URL (Meta oEmbed — no access token required since June 2026).
class InstagramEmbed {
  /// Full embed HTML (blockquote + instagram embed script).
  final String html;

  /// oEmbed type, usually "rich".
  final String type;

  const InstagramEmbed({required this.html, this.type = 'rich'});

  factory InstagramEmbed.fromJson(Map<String, dynamic> json) {
    return InstagramEmbed(
      html: _asString(json['html']),
      type: _asString(json['type'], 'rich'),
    );
  }
}
