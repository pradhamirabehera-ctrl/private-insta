// Chat list — one-to-one DM conversations (Agent 3).
//
// Shows each conversation with the other user's avatar, last-message
// preview and an unread badge. Pull to refresh. "New chat" opens a
// dialog asking for the other user's numeric ID (there is no username
// search endpoint yet — Agent 4 owns Explore/Search).
import 'package:flutter/material.dart';

import '../../api.dart';
import 'chat_screen.dart';
import 'realtime_api.dart';
import 'socket_service.dart';

class ChatListScreen extends StatefulWidget {
  const ChatListScreen(
      {super.key, required this.api, required this.realtime, this.socket});

  final ApiClient api;
  final RealtimeApi realtime;

  /// Shared socket (optional). When provided, incoming messages refresh
  /// the list live; otherwise the list only updates on pull-to-refresh.
  final SocketService? socket;

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen> {
  List<Conversation> _conversations = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
    widget.socket?.onMessageReceived = (_, __) {
      if (mounted) _load();
    };
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.realtime.getConversations();
      if (!mounted) return;
      setState(() {
        _conversations = list;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load chats: $e';
        _loading = false;
      });
    }
  }

  Future<void> _newChat() async {
    final controller = TextEditingController();
    final id = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New chat'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'User ID',
            hintText: 'e.g. 2',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: const Text('Start')),
        ],
      ),
    );
    if (id == null || id.isEmpty || !mounted) return;
    try {
      final conv = await widget.realtime.createConversation(id);
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            api: widget.api,
            realtime: widget.realtime,
            socket: widget.socket,
            conversationId: conv.id,
            otherUsername: conv.username,
            otherAvatarUrl: conv.avatarUrl,
          ),
        ),
      );
      _load();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Messages'),
        actions: [
          IconButton(
              icon: const Icon(Icons.edit_square),
              tooltip: 'New chat',
              onPressed: _newChat)
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? ListView(children: [
                    Padding(
                        padding: const EdgeInsets.all(16), child: Text(_error!))
                  ])
                : _conversations.isEmpty
                    ? ListView(
                        children: const [
                          Padding(
                            padding: EdgeInsets.all(24),
                            child: Text('No chats yet. Tap + to start one.',
                                textAlign: TextAlign.center),
                          ),
                        ],
                      )
                    : ListView.separated(
                        itemCount: _conversations.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, i) {
                          final c = _conversations[i];
                          final avatar = widget.realtime.imageUrl(c.avatarUrl);
                          return ListTile(
                            leading: CircleAvatar(
                              backgroundImage: avatar.isNotEmpty
                                  ? NetworkImage(avatar)
                                  : null,
                              child: avatar.isEmpty
                                  ? Text(c.username.isNotEmpty
                                      ? c.username[0].toUpperCase()
                                      : '?')
                                  : null,
                            ),
                            title: Text(c.username,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600)),
                            subtitle: Text(
                              c.lastMessage.isEmpty
                                  ? 'Say hi 👋'
                                  : c.lastMessage,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: c.unreadCount > 0
                                ? CircleAvatar(
                                    radius: 11,
                                    backgroundColor:
                                        Theme.of(context).colorScheme.primary,
                                    child: Text(
                                      '${c.unreadCount}',
                                      style: const TextStyle(
                                          fontSize: 12, color: Colors.white),
                                    ),
                                  )
                                : null,
                            onTap: () async {
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => ChatScreen(
                                    api: widget.api,
                                    realtime: widget.realtime,
                                    socket: widget.socket,
                                    conversationId: c.id,
                                    otherUsername: c.username,
                                    otherAvatarUrl: c.avatarUrl,
                                  ),
                                ),
                              );
                              _load();
                            },
                          );
                        },
                      ),
      ),
    );
  }
}
