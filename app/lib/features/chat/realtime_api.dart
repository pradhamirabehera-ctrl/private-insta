// Realtime API + models for Agent 3 features (DM, Stories, Notifications).
//
// Uses the existing ApiClient only for its base URL and JWT token — no
// changes to lib/api.dart were needed. All calls are plain HTTP(S); live
// updates arrive over Socket.io (see socket_service.dart).
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../api.dart';

// ------------------------------------------------------------------
// Models (tolerant parsers, same style as lib/models.dart)
// ------------------------------------------------------------------

int _asInt(dynamic v, [int f = 0]) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? f;
  return f;
}

String _asString(dynamic v, [String f = '']) {
  if (v == null) return f;
  if (v is String) return v;
  return v.toString();
}

class Story {
  final String id;
  final String userId;
  final String username;
  final String? avatarUrl;
  final String mediaUrl;
  final String mediaType; // 'image' | 'video'
  final String caption;
  final DateTime? expiresAt;
  final DateTime? createdAt;
  final bool viewedByMe;

  const Story({
    required this.id,
    required this.userId,
    required this.username,
    this.avatarUrl,
    required this.mediaUrl,
    this.mediaType = 'image',
    this.caption = '',
    this.expiresAt,
    this.createdAt,
    this.viewedByMe = false,
  });

  factory Story.fromJson(Map<String, dynamic> json) => Story(
        id: _asString(json['id'] ?? json['_id']),
        userId: _asString(json['userId'] ?? json['user_id']),
        username: _asString(json['author_username'] ?? json['username']),
        avatarUrl: json['author_avatar_url'] as String? ??
            json['avatar_url'] as String?,
        mediaUrl: _asString(json['mediaUrl'] ?? json['media_url']),
        mediaType: _asString(json['mediaType'] ?? json['media_type'], 'image'),
        caption: _asString(json['caption']),
        expiresAt: json['expires_at'] == null
            ? null
            : DateTime.tryParse(_asString(json['expires_at'])),
        createdAt: json['created_at'] == null
            ? null
            : DateTime.tryParse(_asString(json['created_at'])),
        viewedByMe: json['viewed_by_me'] == true || json['viewedByMe'] == true,
      );
}

class StoryGroup {
  final String userId;
  final String username;
  final String? avatarUrl;
  final bool hasUnviewed;
  final List<Story> stories;

  const StoryGroup({
    required this.userId,
    required this.username,
    this.avatarUrl,
    this.hasUnviewed = false,
    required this.stories,
  });

  factory StoryGroup.fromJson(Map<String, dynamic> json) => StoryGroup(
        userId: _asString(json['userId'] ?? json['user_id']),
        username: _asString(json['username']),
        avatarUrl: json['avatar_url'] as String?,
        hasUnviewed:
            json['has_unviewed'] == true || json['hasUnviewed'] == true,
        stories: (json['stories'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(Story.fromJson)
            .toList(),
      );
}

class Conversation {
  final String id;
  final String userId;
  final String username;
  final String? avatarUrl;
  final String lastMessage;
  final DateTime? lastMessageAt;
  final int unreadCount;

  const Conversation({
    required this.id,
    required this.userId,
    required this.username,
    this.avatarUrl,
    this.lastMessage = '',
    this.lastMessageAt,
    this.unreadCount = 0,
  });

  factory Conversation.fromJson(Map<String, dynamic> json) {
    // POST /conversations returns the raw row plus `other_user: {...}`;
    // GET /conversations returns a flattened row (user_id/username/...).
    final other = json['other_user'] is Map<String, dynamic>
        ? json['other_user'] as Map<String, dynamic>
        : null;
    return Conversation(
      id: _asString(json['id'] ?? json['_id']),
      userId: _asString(json['userId'] ?? json['user_id'] ?? other?['id']),
      username: _asString(json['username'] ?? other?['username']),
      avatarUrl:
          json['avatar_url'] as String? ?? other?['avatar_url'] as String?,
      lastMessage: _asString(json['lastMessage'] ?? json['last_message']),
      lastMessageAt: json['last_message_at'] == null
          ? null
          : DateTime.tryParse(_asString(json['last_message_at'])),
      unreadCount: _asInt(json['unreadCount'] ?? json['unread_count']),
    );
  }
}

class ChatMessage {
  final String id;
  final String conversationId;
  final String senderId;
  final String text;
  final String? mediaUrl;
  final String mediaType; // 'text' | 'image' | 'video'
  final String status; // 'sent' | 'delivered' | 'read'
  final DateTime? createdAt;

  const ChatMessage({
    required this.id,
    required this.conversationId,
    required this.senderId,
    this.text = '',
    this.mediaUrl,
    this.mediaType = 'text',
    this.status = 'sent',
    this.createdAt,
  });

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        id: _asString(json['id'] ?? json['_id']),
        conversationId:
            _asString(json['conversationId'] ?? json['conversation_id']),
        senderId: _asString(json['senderId'] ?? json['sender_id']),
        text: _asString(json['text']),
        mediaUrl: json['mediaUrl'] as String? ?? json['media_url'] as String?,
        mediaType: _asString(json['mediaType'] ?? json['media_type'], 'text'),
        status: _asString(json['status'], 'sent'),
        createdAt: json['created_at'] == null
            ? null
            : DateTime.tryParse(_asString(json['created_at'])),
      );

  ChatMessage copyWith({String? status}) => ChatMessage(
        id: id,
        conversationId: conversationId,
        senderId: senderId,
        text: text,
        mediaUrl: mediaUrl,
        mediaType: mediaType,
        status: status ?? this.status,
        createdAt: createdAt,
      );
}

class AppNotification {
  final String id;
  final String type; // like | comment | follow | dm | mention
  final String actorUsername;
  final String text;
  final String? postId;
  final bool isRead;
  final DateTime? createdAt;

  const AppNotification({
    required this.id,
    required this.type,
    this.actorUsername = '',
    required this.text,
    this.postId,
    this.isRead = false,
    this.createdAt,
  });

  factory AppNotification.fromJson(Map<String, dynamic> json) =>
      AppNotification(
        id: _asString(json['id'] ?? json['_id']),
        type: _asString(json['type']),
        actorUsername:
            _asString(json['actorUsername'] ?? json['actor_username']),
        text: _asString(json['text'] ?? json['message']),
        postId: json['post_id'] == null ? null : _asString(json['post_id']),
        isRead: json['is_read'] == true ||
            json['isRead'] == true ||
            json['is_read'] == 1,
        createdAt: json['created_at'] == null
            ? null
            : DateTime.tryParse(_asString(json['created_at'])),
      );
}

class NotificationSettings {
  final bool likes;
  final bool comments;
  final bool follows;
  final bool dm;
  final bool mentions;
  final bool pushEnabled;

  const NotificationSettings({
    this.likes = true,
    this.comments = true,
    this.follows = true,
    this.dm = true,
    this.mentions = true,
    this.pushEnabled = true,
  });

  factory NotificationSettings.fromJson(Map<String, dynamic> json) =>
      NotificationSettings(
        likes: json['likes'] != false,
        comments: json['comments'] != false,
        follows: json['follows'] != false,
        dm: json['dm'] != false,
        mentions: json['mentions'] != false,
        pushEnabled:
            json['push_enabled'] != false && json['pushEnabled'] != false,
      );

  Map<String, dynamic> toJson() => {
        'likes': likes,
        'comments': comments,
        'follows': follows,
        'dm': dm,
        'mentions': mentions,
        'push_enabled': pushEnabled,
      };

  NotificationSettings copyWith({
    bool? likes,
    bool? comments,
    bool? follows,
    bool? dm,
    bool? mentions,
    bool? pushEnabled,
  }) =>
      NotificationSettings(
        likes: likes ?? this.likes,
        comments: comments ?? this.comments,
        follows: follows ?? this.follows,
        dm: dm ?? this.dm,
        mentions: mentions ?? this.mentions,
        pushEnabled: pushEnabled ?? this.pushEnabled,
      );
}

// ------------------------------------------------------------------
// HTTP client
// ------------------------------------------------------------------

/// REST client for Stories / DM / Notifications. Wraps [ApiClient] for
/// the base URL + JWT; throws [ApiException] on HTTP errors.
class RealtimeApi {
  RealtimeApi(this._api, {http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  final ApiClient _api;
  final http.Client _http;

  Map<String, String> _headers({bool json = true}) {
    final headers = <String, String>{};
    if (json) headers['Content-Type'] = 'application/json';
    if (_api.token.isNotEmpty) {
      headers['Authorization'] = 'Bearer ${_api.token}';
    }
    return headers;
  }

  Uri _uri(String path) {
    final base = ApiClient.baseUrl.endsWith('/')
        ? ApiClient.baseUrl.substring(0, ApiClient.baseUrl.length - 1)
        : ApiClient.baseUrl;
    return Uri.parse('$base$path');
  }

  String imageUrl(String? url) => _api.imageUrl(url);

  Never _throwFor(http.Response res) {
    String message = 'Request failed (${res.statusCode})';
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
    return body is Map<String, dynamic>
        ? body
        : <String, dynamic>{'data': body};
  }

  List<T> _list<T>(Map<String, dynamic> body, String key,
      T Function(Map<String, dynamic>) fromJson) {
    final raw = body[key] ?? body['data'];
    if (raw is! List) return <T>[];
    return raw.whereType<Map<String, dynamic>>().map(fromJson).toList();
  }

  // --- Stories ---
  Future<List<StoryGroup>> getStoryFeed() async {
    final res =
        await _http.get(_uri('/stories/feed'), headers: _headers(json: false));
    final body = _decode(res);
    return _list<StoryGroup>(body, 'groups', StoryGroup.fromJson);
  }

  Future<List<Story>> getUserStories(String userId) async {
    final res = await _http.get(_uri('/stories/$userId'),
        headers: _headers(json: false));
    final body = _decode(res);
    return _list<Story>(body, 'stories', Story.fromJson);
  }

  /// Upload a story (image or video file). Returns the created story.
  Future<Story> createStory({required File media, String caption = ''}) async {
    final request = http.MultipartRequest('POST', _uri('/stories'));
    if (_api.token.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer ${_api.token}';
    }
    request.fields['caption'] = caption;
    request.files.add(await http.MultipartFile.fromPath('media', media.path));
    final streamed = await request.send();
    final res = await http.Response.fromStream(streamed);
    final body = _decode(res);
    return Story.fromJson(body);
  }

  Future<void> viewStory(String storyId) async {
    final res =
        await _http.post(_uri('/stories/$storyId/view'), headers: _headers());
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
  }

  // --- DM ---
  Future<List<Conversation>> getConversations() async {
    final res =
        await _http.get(_uri('/conversations'), headers: _headers(json: false));
    final body = _decode(res);
    return _list<Conversation>(body, 'conversations', Conversation.fromJson);
  }

  Future<Conversation> createConversation(String recipientId) async {
    final res = await _http.post(
      _uri('/conversations'),
      headers: _headers(),
      body: jsonEncode(
          {'recipient_id': int.tryParse(recipientId) ?? recipientId}),
    );
    final body = _decode(res);
    return Conversation.fromJson(body);
  }

  Future<List<ChatMessage>> getMessages(String conversationId,
      {int limit = 100}) async {
    final res = await _http.get(
      _uri('/conversations/$conversationId/messages?limit=$limit'),
      headers: _headers(json: false),
    );
    final body = _decode(res);
    return _list<ChatMessage>(body, 'messages', ChatMessage.fromJson);
  }

  Future<ChatMessage> sendMessage(
      {required String conversationId, String text = '', File? media}) async {
    if (media != null) {
      final request = http.MultipartRequest(
          'POST', _uri('/conversations/$conversationId/messages'));
      if (_api.token.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer ${_api.token}';
      }
      request.fields['text'] = text;
      request.files.add(await http.MultipartFile.fromPath('media', media.path));
      final streamed = await request.send();
      final res = await http.Response.fromStream(streamed);
      return ChatMessage.fromJson(_decode(res));
    }
    final res = await _http.post(
      _uri('/conversations/$conversationId/messages'),
      headers: _headers(),
      body: jsonEncode({'text': text}),
    );
    return ChatMessage.fromJson(_decode(res));
  }

  Future<void> markConversationRead(String conversationId) async {
    final res = await _http.post(_uri('/conversations/$conversationId/read'),
        headers: _headers());
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
  }

  // --- Notifications ---
  Future<List<AppNotification>> getNotifications(
      {bool unreadOnly = false}) async {
    final res = await _http.get(
      _uri('/notifications${unreadOnly ? '?unread_only=1' : ''}'),
      headers: _headers(json: false),
    );
    final body = _decode(res);
    return _list<AppNotification>(
        body, 'notifications', AppNotification.fromJson);
  }

  Future<int> getUnreadCount() async {
    final res = await _http.get(_uri('/notifications/unread-count'),
        headers: _headers(json: false));
    final body = _decode(res);
    final n = body['unread_count'];
    return n is num ? n.toInt() : 0;
  }

  Future<void> markNotificationRead(String id) async {
    final res =
        await _http.post(_uri('/notifications/$id/read'), headers: _headers());
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
  }

  Future<void> markAllNotificationsRead() async {
    final res =
        await _http.post(_uri('/notifications/read-all'), headers: _headers());
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
  }

  Future<NotificationSettings> getNotificationSettings() async {
    final res = await _http.get(_uri('/notifications/settings'),
        headers: _headers(json: false));
    final body = _decode(res);
    final raw = body['settings'];
    return raw is Map<String, dynamic>
        ? NotificationSettings.fromJson(raw)
        : const NotificationSettings();
  }

  Future<NotificationSettings> updateNotificationSettings(
      NotificationSettings settings) async {
    final res = await _http.put(
      _uri('/notifications/settings'),
      headers: _headers(),
      body: jsonEncode(settings.toJson()),
    );
    final body = _decode(res);
    final raw = body['settings'];
    return raw is Map<String, dynamic>
        ? NotificationSettings.fromJson(raw)
        : settings;
  }
}
