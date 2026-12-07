// Socket.io client for Private Insta realtime features (Agent 3).
//
// Connects with the JWT as handshake auth (same token as the REST API).
// One shared instance per app session: call connect(token) once after
// login, disconnect() on logout. All callbacks are optional and can be
// replaced at any time (screens set them in initState).
//
// Server events handled: message_received, message_sent,
// message_delivered, message_read, typing, new_notification.
// Client events sent: join_chat, leave_chat, send_message,
// message_read, typing.
import 'package:socket_io_client/socket_io_client.dart' as io;

import '../../api.dart';
import 'realtime_api.dart';

class SocketService {
  SocketService();

  io.Socket? _socket;
  bool get isConnected => _socket?.connected ?? false;

  // Callbacks — set by screens. Kept as plain fields so a screen can
  // assign them in initState without a stream subscription to manage.
  void Function(ChatMessage message, String conversationId)? onMessageReceived;
  void Function(ChatMessage message, String conversationId)? onMessageSent;
  void Function(String conversationId, List<String> messageIds)?
      onMessageDelivered;
  void Function(
          String conversationId, String readerId, List<String> messageIds)?
      onMessageRead;
  void Function(String conversationId, String userId, bool isTyping)? onTyping;
  void Function(AppNotification notification)? onNotification;
  void Function(String message)? onError;

  void connect(String token) {
    if (_socket != null) return; // already connected / connecting
    final socket = io.io(
      ApiClient.baseUrl,
      io.OptionBuilder()
          .setTransports(['websocket'])
          .setAuth({'token': token})
          .enableAutoConnect()
          .build(),
    );
    _socket = socket;

    socket.onConnect((_) {});
    socket.onConnectError((err) => onError?.call('Socket connect error: $err'));
    socket.onError((err) => onError?.call('Socket error: $err'));

    socket.on('message_received', (data) {
      if (data is Map<String, dynamic>) {
        final msg = data['message'];
        if (msg is Map<String, dynamic>) {
          onMessageReceived?.call(
            ChatMessage.fromJson(msg),
            (data['conversation_id'] ?? msg['conversation_id'] ?? '')
                .toString(),
          );
        }
      }
    });
    socket.on('message_sent', (data) {
      if (data is Map<String, dynamic>) {
        final msg = data['message'];
        if (msg is Map<String, dynamic>) {
          onMessageSent?.call(
            ChatMessage.fromJson(msg),
            (data['conversation_id'] ?? msg['conversation_id'] ?? '')
                .toString(),
          );
        }
      }
    });
    socket.on('message_delivered', (data) {
      if (data is Map<String, dynamic>) {
        onMessageDelivered?.call(
          (data['conversation_id'] ?? '').toString(),
          _asIdList(data['message_ids']),
        );
      }
    });
    socket.on('message_read', (data) {
      if (data is Map<String, dynamic>) {
        onMessageRead?.call(
          (data['conversation_id'] ?? '').toString(),
          (data['reader_id'] ?? '').toString(),
          _asIdList(data['message_ids']),
        );
      }
    });
    socket.on('typing', (data) {
      if (data is Map<String, dynamic>) {
        onTyping?.call(
          (data['conversation_id'] ?? '').toString(),
          (data['user_id'] ?? '').toString(),
          data['is_typing'] == true,
        );
      }
    });
    socket.on('new_notification', (data) {
      if (data is Map<String, dynamic>) {
        onNotification?.call(AppNotification.fromJson(data));
      }
    });
  }

  static List<String> _asIdList(dynamic v) {
    if (v is List) return v.map((e) => e.toString()).toList();
    return <String>[];
  }

  void joinChat(String conversationId) => _socket?.emit('join_chat',
      {'conversation_id': int.tryParse(conversationId) ?? conversationId});

  void leaveChat(String conversationId) => _socket?.emit('leave_chat',
      {'conversation_id': int.tryParse(conversationId) ?? conversationId});

  /// Send a text (or media-only) message over the socket. The server
  /// replies with `message_sent` and pushes `message_received` to the
  /// other participant. Media files must be uploaded via the REST
  /// endpoint first (RealtimeApi.sendMessage with a File) — the socket
  /// carries the resulting media_url.
  void sendMessage(
      {String? conversationId,
      String? recipientId,
      String text = '',
      String? mediaUrl,
      String mediaType = 'text'}) {
    _socket?.emit('send_message', {
      if (conversationId != null)
        'conversation_id': int.tryParse(conversationId) ?? conversationId,
      if (recipientId != null)
        'recipient_id': int.tryParse(recipientId) ?? recipientId,
      'text': text,
      if (mediaUrl != null) 'media_url': mediaUrl,
      'media_type': mediaType,
    });
  }

  void markRead(String conversationId) => _socket?.emit('message_read',
      {'conversation_id': int.tryParse(conversationId) ?? conversationId});

  void sendTyping(String conversationId, bool isTyping) =>
      _socket?.emit('typing', {
        'conversation_id': int.tryParse(conversationId) ?? conversationId,
        'is_typing': isTyping,
      });

  void disconnect() {
    _socket?.disconnect();
    _socket?.dispose();
    _socket = null;
  }
}
