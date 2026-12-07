// In-app notification centre (Agent 3).
//
// Lists notifications newest-first (unread highlighted), tap to mark
// one read, "Mark all read" button, and a settings section with
// per-type toggles (likes, comments, follows, DM, mentions) plus a
// master push toggle. Push itself is a server-side stub (FCM not
// connected) — these toggles control in-app creation/delivery.
// Live updates arrive via SocketService.onNotification when a socket
// is provided; otherwise pull-to-refresh.
import 'package:flutter/material.dart';

import '../../api.dart';
import '../chat/realtime_api.dart';
import '../chat/socket_service.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen(
      {super.key, required this.api, required this.realtime, this.socket});

  final ApiClient api;
  final RealtimeApi realtime;
  final SocketService? socket;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<AppNotification> _notifications = [];
  NotificationSettings _settings = const NotificationSettings();
  bool _loading = true;
  String? _error;

  static const _typeIcons = {
    'like': Icons.favorite,
    'comment': Icons.comment,
    'follow': Icons.person_add,
    'dm': Icons.message,
    'mention': Icons.alternate_email,
  };

  @override
  void initState() {
    super.initState();
    _load();
    widget.socket?.onNotification = (n) {
      if (mounted) {
        setState(() => _notifications.insert(0, n));
      }
    };
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        widget.realtime.getNotifications(),
        widget.realtime.getNotificationSettings(),
      ]);
      if (!mounted) return;
      setState(() {
        _notifications = results[0] as List<AppNotification>;
        _settings = results[1] as NotificationSettings;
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
        _error = 'Could not load notifications: $e';
        _loading = false;
      });
    }
  }

  Future<void> _markRead(AppNotification n) async {
    if (n.isRead) return;
    try {
      await widget.realtime.markNotificationRead(n.id);
      if (!mounted) return;
      setState(() {
        _notifications = _notifications
            .map((x) => x.id == n.id
                ? AppNotification(
                    id: x.id,
                    type: x.type,
                    actorUsername: x.actorUsername,
                    text: x.text,
                    postId: x.postId,
                    isRead: true,
                    createdAt: x.createdAt)
                : x)
            .toList();
      });
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _markAllRead() async {
    try {
      await widget.realtime.markAllNotificationsRead();
      if (!mounted) return;
      setState(() {
        _notifications = _notifications
            .map((x) => AppNotification(
                id: x.id,
                type: x.type,
                actorUsername: x.actorUsername,
                text: x.text,
                postId: x.postId,
                isRead: true,
                createdAt: x.createdAt))
            .toList();
      });
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  Future<void> _updateSettings(NotificationSettings next) async {
    setState(() => _settings = next); // optimistic
    try {
      final saved = await widget.realtime.updateNotificationSettings(next);
      if (!mounted) return;
      setState(() => _settings = saved);
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
      _load();
    }
  }

  Widget _settingsTile(String label, bool value, ValueChanged<bool> onChanged) {
    return SwitchListTile(
      title: Text(label),
      value: value,
      onChanged: onChanged,
      dense: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          TextButton(
              onPressed: _markAllRead, child: const Text('Mark all read')),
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
                : ListView(
                    children: [
                      ExpansionTile(
                        title: const Text('Notification settings'),
                        children: [
                          _settingsTile(
                              'Likes',
                              _settings.likes,
                              (v) => _updateSettings(
                                  _settings.copyWith(likes: v))),
                          _settingsTile(
                              'Comments',
                              _settings.comments,
                              (v) => _updateSettings(
                                  _settings.copyWith(comments: v))),
                          _settingsTile(
                              'New followers',
                              _settings.follows,
                              (v) => _updateSettings(
                                  _settings.copyWith(follows: v))),
                          _settingsTile(
                              'Direct messages',
                              _settings.dm,
                              (v) =>
                                  _updateSettings(_settings.copyWith(dm: v))),
                          _settingsTile(
                              'Mentions',
                              _settings.mentions,
                              (v) => _updateSettings(
                                  _settings.copyWith(mentions: v))),
                          _settingsTile(
                              'Push notifications',
                              _settings.pushEnabled,
                              (v) => _updateSettings(
                                  _settings.copyWith(pushEnabled: v))),
                          const Padding(
                            padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
                            child: Text(
                              'Push is not connected yet (FCM stub on the server) — these settings control in-app notifications.',
                              style:
                                  TextStyle(fontSize: 12, color: Colors.grey),
                            ),
                          ),
                        ],
                      ),
                      const Divider(height: 1),
                      if (_notifications.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('No notifications yet.',
                              textAlign: TextAlign.center),
                        ),
                      for (final n in _notifications)
                        ListTile(
                          leading: CircleAvatar(
                            child: Icon(
                                _typeIcons[n.type] ?? Icons.notifications,
                                size: 20),
                          ),
                          title: Text(n.text,
                              style: TextStyle(
                                  fontWeight: n.isRead
                                      ? FontWeight.normal
                                      : FontWeight.w600)),
                          subtitle: n.createdAt == null
                              ? null
                              : Text(
                                  '${n.createdAt!.toLocal()}'.substring(0, 16)),
                          tileColor: n.isRead
                              ? null
                              : Theme.of(context)
                                  .colorScheme
                                  .primaryContainer
                                  .withValues(alpha: 0.35),
                          onTap: () => _markRead(n),
                        ),
                    ],
                  ),
      ),
    );
  }
}
