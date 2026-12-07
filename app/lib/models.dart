/// Data models for Private Insta.
///
/// The backend may return a bare object/list or wrap it as
/// `{data: ...}`, `{user: ...}`, `{post: ...}` / `{comment: ...}`.
/// The `fromJson` factories here accept the unwrapped object; the
/// unwrapping helpers in [ApiClient] / the screens handle the envelope.
/// Field names are tolerant: several common aliases are accepted.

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

/// Resolve a possibly-relative image path against [baseUrl].
String resolveImageUrl(String? url, String baseUrl) {
  if (url == null || url.isEmpty) return '';
  if (url.startsWith('http://') || url.startsWith('https://')) return url;
  final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
  final path = url.startsWith('/') ? url : '/$url';
  return '$base$path';
}

class User {
  final String id;
  final String username;
  final String? email;
  final String? bio;
  final String? avatarUrl;
  final int followersCount;
  final int followingCount;
  final int postsCount;
  final DateTime? createdAt;

  /// Phase 2: private account flag, and the viewer's relationship to
  /// this user (from GET /users/:id). `followStatus` is
  /// 'none' | 'pending' | 'accepted'.
  final bool isPrivate;
  final bool isFollowing;
  final String followStatus;

  const User({
    required this.id,
    required this.username,
    this.email,
    this.bio,
    this.avatarUrl,
    this.followersCount = 0,
    this.followingCount = 0,
    this.postsCount = 0,
    this.createdAt,
    this.isPrivate = false,
    this.isFollowing = false,
    this.followStatus = 'none',
  });

  factory User.fromJson(Map<String, dynamic> json) {
    final raw = json['user'] is Map<String, dynamic>
        ? json['user'] as Map<String, dynamic>
        : json;
    return User(
      id: _asString(raw['id'] ?? raw['_id']),
      username: _asString(raw['username'] ?? raw['name']),
      email: raw['email'] as String?,
      bio: raw['bio'] as String?,
      avatarUrl: raw['avatarUrl'] as String? ?? raw['avatar_url'] as String? ?? raw['avatar'] as String?,
      followersCount: _asInt(raw['followersCount'] ?? raw['followers_count'] ?? raw['followers']),
      followingCount: _asInt(raw['followingCount'] ?? raw['following_count'] ?? raw['following']),
      postsCount: _asInt(raw['postsCount'] ?? raw['posts_count'] ?? raw['posts']),
      createdAt: raw['createdAt'] == null ? null : DateTime.tryParse(_asString(raw['createdAt'])),
      isPrivate: raw['isPrivate'] == true || raw['is_private'] == true || raw['is_private'] == 1,
      isFollowing: raw['isFollowing'] == true || raw['is_following'] == true,
      followStatus: _asString(raw['followStatus'] ?? raw['follow_status'], 'none'),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        if (email != null) 'email': email,
        if (bio != null) 'bio': bio,
        if (avatarUrl != null) 'avatarUrl': avatarUrl,
      };

  User copyWith({
    String? bio,
    String? avatarUrl,
    int? followersCount,
    int? followingCount,
    int? postsCount,
    bool? isPrivate,
    bool? isFollowing,
    String? followStatus,
  }) {
    return User(
      id: id,
      username: username,
      email: email,
      bio: bio ?? this.bio,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      followersCount: followersCount ?? this.followersCount,
      followingCount: followingCount ?? this.followingCount,
      postsCount: postsCount ?? this.postsCount,
      createdAt: createdAt,
      isPrivate: isPrivate ?? this.isPrivate,
      isFollowing: isFollowing ?? this.isFollowing,
      followStatus: followStatus ?? this.followStatus,
    );
  }
}

/// An incoming follow request (GET /follow-requests).
class FollowRequest {
  final String id;
  final String followerId;
  final User follower;
  final DateTime? createdAt;

  const FollowRequest({
    required this.id,
    required this.followerId,
    required this.follower,
    this.createdAt,
  });

  factory FollowRequest.fromJson(Map<String, dynamic> json) {
    // Server shape: { id, requester_id, requester_username,
    // requester_avatar_url, ... }. Older shape nests a `follower` user.
    final followerJson = json['follower'] is Map<String, dynamic>
        ? json['follower'] as Map<String, dynamic>
        : json['requester'] is Map<String, dynamic>
            ? json['requester'] as Map<String, dynamic>
            : <String, dynamic>{
                'id': json['follower_id'] ?? json['requester_id'],
                'username': json['follower_username'] ?? json['requester_username'],
                'avatar_url': json['follower_avatar_url'] ?? json['requester_avatar_url'],
                'bio': json['follower_bio'] ?? json['requester_bio'],
              };
    return FollowRequest(
      id: _asString(json['id']),
      followerId: _asString(json['follower_id'] ?? json['requester_id']),
      follower: User.fromJson(followerJson),
      createdAt: json['createdAt'] == null ? null : DateTime.tryParse(_asString(json['createdAt'])),
    );
  }
}

class Post {
  final String id;
  final String userId;
  final String username;
  final String? authorAvatarUrl;
  final String caption;
  final String imageUrl;
  final int likesCount;
  final int commentsCount;
  final bool likedByMe;
  final DateTime? createdAt;

  const Post({
    required this.id,
    required this.userId,
    required this.username,
    this.authorAvatarUrl,
    required this.caption,
    required this.imageUrl,
    this.likesCount = 0,
    this.commentsCount = 0,
    this.likedByMe = false,
    this.createdAt,
  });

  factory Post.fromJson(Map<String, dynamic> json) {
    final raw = json['post'] is Map<String, dynamic>
        ? json['post'] as Map<String, dynamic>
        : json;
    // Author may be nested (`author: {username, ...}`) or flat.
    final author = raw['author'] is Map<String, dynamic>
        ? raw['author'] as Map<String, dynamic>
        : raw['user'] is Map<String, dynamic>
            ? raw['user'] as Map<String, dynamic>
            : null;
    return Post(
      id: _asString(raw['id'] ?? raw['_id']),
      userId: _asString(raw['userId'] ?? raw['user_id'] ?? author?['id'] ?? author?['_id']),
      username: _asString(
        raw['username'] ?? author?['username'] ?? author?['name'] ?? 'unknown',
      ),
      authorAvatarUrl: (raw['authorAvatarUrl'] ?? author?['avatarUrl'] ?? author?['avatar']) as String?,
      caption: _asString(raw['caption'] ?? raw['text']),
      imageUrl: _asString(raw['imageUrl'] ?? raw['image_url'] ?? raw['image']),
      likesCount: _asInt(raw['likesCount'] ?? raw['likes_count'] ?? raw['likes']),
      commentsCount: _asInt(raw['commentsCount'] ?? raw['comments_count'] ?? raw['comments']),
      likedByMe: raw['likedByMe'] == true || raw['liked'] == true || raw['isLiked'] == true,
      createdAt: raw['createdAt'] == null ? null : DateTime.tryParse(_asString(raw['createdAt'])),
    );
  }

  Post copyWith({int? likesCount, int? commentsCount, bool? likedByMe}) {
    return Post(
      id: id,
      userId: userId,
      username: username,
      authorAvatarUrl: authorAvatarUrl,
      caption: caption,
      imageUrl: imageUrl,
      likesCount: likesCount ?? this.likesCount,
      commentsCount: commentsCount ?? this.commentsCount,
      likedByMe: likedByMe ?? this.likedByMe,
      createdAt: createdAt,
    );
  }
}

class Comment {
  final String id;
  final String postId;
  final String userId;
  final String username;
  final String text;
  final DateTime? createdAt;

  const Comment({
    required this.id,
    required this.postId,
    required this.userId,
    required this.username,
    required this.text,
    this.createdAt,
  });

  factory Comment.fromJson(Map<String, dynamic> json) {
    final raw = json['comment'] is Map<String, dynamic>
        ? json['comment'] as Map<String, dynamic>
        : json;
    final author = raw['author'] is Map<String, dynamic>
        ? raw['author'] as Map<String, dynamic>
        : raw['user'] is Map<String, dynamic>
            ? raw['user'] as Map<String, dynamic>
            : null;
    return Comment(
      id: _asString(raw['id'] ?? raw['_id']),
      postId: _asString(raw['postId'] ?? raw['post_id'] ?? raw['post']),
      userId: _asString(raw['userId'] ?? raw['user_id'] ?? author?['id'] ?? author?['_id']),
      username: _asString(raw['username'] ?? author?['username'] ?? author?['name'] ?? 'unknown'),
      text: _asString(raw['text'] ?? raw['content'] ?? raw['body']),
      createdAt: raw['createdAt'] == null ? null : DateTime.tryParse(_asString(raw['createdAt'])),
    );
  }
}
