// One-to-one chat screen (Agent 3).
//
// Messages load over REST, then stay live over Socket.io: incoming
// messages append, sent messages update sent → delivered → read, and
// the other user's typing shows as "typing…". Text goes over the
// socket when connected (instant); image/video is uploaded over REST
// (multipart) and then announced over the socket by the server.
// Status ticks: ✓ sent, ✓✓ delivered, ✓✓ (blue) read.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../api.dart';
import 'realtime_api.dart';
import 'socket_service.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.api,
    required this.realtime,
    this.socket,
    required this.conversationId,
    required this.otherUsername,
    this.otherAvatarUrl,
  });

  final ApiClient api;
  final RealtimeApi realtime;
  final SocketService? socket;
  final String conversationId;
  final String otherUsername;
  final String? otherAvatarUrl;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _textController = TextEditingController();
  final _picker = ImagePicker();
  final _scrollController = ScrollController();

  List<ChatMessage> _messages = [];
  bool _loading = true;
  bool _sending = false;
  bool _otherTyping = false;
  String? _error;
  String? _myUserId;
  Timer? _typingTimer;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final me = await widget.api.storedUser;
    _myUserId = me?.id;
    final socket = widget.socket;
    if (socket != null) {
      socket.joinChat(widget.conversationId);
      socket.onMessageReceived = (msg, convId) {
        if (convId == widget.conversationId && mounted) {
          setState(() {
            // The server echoes my own messages to the chat room too:
            // drop the optimistic local placeholder for the same text.
            if (msg.senderId == _myUserId) {
              _messages.removeWhere(
                  (m) => m.id.startsWith('local-') && m.text == msg.text);
            }
            if (!_messages.any((m) => m.id == msg.id)) _messages.add(msg);
          });
          _markRead();
          _scrollToBottom();
        }
      };
      socket.onMessageDelivered = (convId, ids) {
        if (convId == widget.conversationId && mounted) {
          setState(() {
            _messages = _messages
                .map((m) => ids.contains(m.id) && m.status == 'sent'
                    ? m.copyWith(status: 'delivered')
                    : m)
                .toList();
          });
        }
      };
      socket.onMessageRead = (convId, readerId, ids) {
        if (convId == widget.conversationId && mounted) {
          setState(() {
            _messages = _messages
                .map((m) => ids.contains(m.id) ? m.copyWith(status: 'read') : m)
                .toList();
          });
        }
      };
      socket.onTyping = (convId, userId, isTyping) {
        if (convId == widget.conversationId && userId != _myUserId && mounted) {
          setState(() => _otherTyping = isTyping);
        }
      };
    }
    await _load();
    _markRead();
  }

  Future<void> _load() async {
    try {
      final messages = await widget.realtime.getMessages(widget.conversationId);
      if (!mounted) return;
      setState(() {
        _messages = messages;
        _loading = false;
      });
      _scrollToBottom();
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  void _markRead() {
    widget.realtime
        .markConversationRead(widget.conversationId)
        .catchError((_) {});
    widget.socket?.markRead(widget.conversationId);
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _onTextChanged(String value) {
    widget.socket?.sendTyping(widget.conversationId, value.isNotEmpty);
    _typingTimer?.cancel();
    _typingTimer = Timer(const Duration(seconds: 2), () {
      widget.socket?.sendTyping(widget.conversationId, false);
    });
  }

  Future<void> _sendText() async {
    final text = _textController.text.trim();
    if (text.isEmpty || _sending) return;
    _textController.clear();
    widget.socket?.sendTyping(widget.conversationId, false);
    setState(() => _sending = true);
    try {
      // Prefer the socket (instant, live status updates via message_sent).
      // Fall back to REST if the socket is not connected.
      if (widget.socket?.isConnected == true) {
        widget.socket!
            .sendMessage(conversationId: widget.conversationId, text: text);
        // Optimistic placeholder until the server's message_sent ack arrives.
        final me = _myUserId ?? '';
        setState(() {
          _messages.add(ChatMessage(
            id: 'local-${DateTime.now().millisecondsSinceEpoch}',
            conversationId: widget.conversationId,
            senderId: me,
            text: text,
            status: 'sent',
          ));
        });
        _scrollToBottom();
      } else {
        final msg = await widget.realtime
            .sendMessage(conversationId: widget.conversationId, text: text);
        if (!mounted) return;
        setState(() => _messages.add(msg));
        _scrollToBottom();
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendMedia(bool isVideo) async {
    try {
      final picked = isVideo
          ? await _picker.pickVideo(source: ImageSource.gallery)
          : await _picker.pickImage(
              source: ImageSource.gallery, imageQuality: 85);
      if (picked == null || !mounted) return;
      setState(() => _sending = true);
      final msg = await widget.realtime.sendMessage(
        conversationId: widget.conversationId,
        media: File(picked.path),
      );
      if (!mounted) return;
      setState(() => _messages.add(msg));
      _scrollToBottom();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _statusTicks(ChatMessage m) {
    final isRead = m.status == 'read';
    final isDelivered = m.status == 'delivered' || isRead;
    final icon = isDelivered ? Icons.done_all : Icons.done;
    return Icon(
      icon,
      size: 16,
      color: isRead ? Colors.blue : Colors.grey,
    );
  }

  Widget _messageBubble(ChatMessage m) {
    final isMine = m.senderId == _myUserId;
    final colorScheme = Theme.of(context).colorScheme;
    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3, horizontal: 8),
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
        constraints:
            BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.75),
        decoration: BoxDecoration(
          color: isMine
              ? colorScheme.primary
              : colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (m.mediaUrl != null && m.mediaUrl!.isNotEmpty)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.network(
                  widget.realtime.imageUrl(m.mediaUrl),
                  width: 200,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const Text('[media]'),
                ),
              ),
            if (m.text.isNotEmpty)
              Text(
                m.text,
                style: TextStyle(color: isMine ? colorScheme.onPrimary : null),
              ),
            const SizedBox(height: 2),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  m.createdAt == null
                      ? ''
                      : TimeOfDay.fromDateTime(m.createdAt!).format(context),
                  style: TextStyle(
                    fontSize: 11,
                    color: isMine
                        ? colorScheme.onPrimary.withValues(alpha: 0.7)
                        : Colors.grey,
                  ),
                ),
                if (isMine) ...[const SizedBox(width: 4), _statusTicks(m)],
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    widget.socket?.leaveChat(widget.conversationId);
    widget.socket?.sendTyping(widget.conversationId, false);
    _textController.dispose();
    _scrollController.dispose();
    _typingTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final avatar = widget.realtime.imageUrl(widget.otherAvatarUrl);
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            CircleAvatar(
              backgroundImage: avatar.isNotEmpty ? NetworkImage(avatar) : null,
              child: avatar.isEmpty
                  ? Text(widget.otherUsername.isNotEmpty
                      ? widget.otherUsername[0].toUpperCase()
                      : '?')
                  : null,
            ),
            const SizedBox(width: 10),
            Expanded(
                child: Text(widget.otherUsername,
                    overflow: TextOverflow.ellipsis)),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _messages.isEmpty
                    ? const Center(child: Text('No messages yet. Say hi!'))
                    : ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        itemCount: _messages.length,
                        itemBuilder: (context, i) =>
                            _messageBubble(_messages[i]),
                      ),
          ),
          if (_otherTyping)
            const Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: EdgeInsets.only(left: 16, bottom: 4),
                child: Text('typing…',
                    style: TextStyle(
                        fontStyle: FontStyle.italic, color: Colors.grey)),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
              child: Row(
                children: [
                  IconButton(
                      icon: const Icon(Icons.photo),
                      tooltip: 'Send photo',
                      onPressed: _sending ? null : () => _sendMedia(false)),
                  IconButton(
                      icon: const Icon(Icons.videocam),
                      tooltip: 'Send video',
                      onPressed: _sending ? null : () => _sendMedia(true)),
                  Expanded(
                    child: TextField(
                      controller: _textController,
                      onChanged: _onTextChanged,
                      onSubmitted: (_) => _sendText(),
                      decoration: const InputDecoration(
                        hintText: 'Message…',
                        border: OutlineInputBorder(
                            borderRadius:
                                BorderRadius.all(Radius.circular(24))),
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  FilledButton(
                    onPressed: _sending ? null : _sendText,
                    style: FilledButton.styleFrom(
                        shape: const CircleBorder(),
                        padding: const EdgeInsets.all(12)),
                    child: const Icon(Icons.send, size: 20),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
