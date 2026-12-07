import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../api.dart';
import '../features/chat/chat_list_screen.dart';
import '../features/chat/realtime_api.dart';
import '../features/chat/socket_service.dart';
import '../features/notifications/notifications_screen.dart';
import '../features/shop/shop_api.dart';
import '../features/shop/shop_models.dart';
import '../features/stories/stories_bar.dart';
import '../models.dart';
import '../widgets/post_card.dart';
import 'post_detail_screen.dart';
import 'profile_screen.dart';

class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key, required this.api, required this.realtime, this.socket});

  final ApiClient api;

  /// Phase 3 realtime client (stories, DM, notifications).
  final RealtimeApi realtime;

  /// Shared Socket.io connection (owned by HomeScreen). Optional: the
  /// feed still works over REST when it is null / disconnected.
  final SocketService? socket;

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  late Future<List<Post>> _feedFuture;
  int _unreadCount = 0;

  /// Product tags per post id (Phase 5). Loaded after the feed, one
  /// GET /posts/:id/tags per post, best-effort — a failure leaves the
  /// post tag-free rather than breaking the feed.
  Map<String, List<ProductTag>> _tags = {};

  @override
  void initState() {
    super.initState();
    _feedFuture = widget.api.getFeed();
    _loadTagsForFeed();
    _refreshBadge();
    _watchNotifications();
  }

  Future<void> _loadTagsForFeed() async {
    try {
      final posts = await _feedFuture;
      final shop = ShopApi(widget.api);
      final entries = await Future.wait(
        posts.map(
          (p) async => MapEntry(p.id, await shop.getPostTags(p.id)),
        ),
      );
      if (mounted) setState(() => _tags = Map.fromEntries(entries));
    } catch (_) {
      // Tags are best-effort; the feed renders without them.
    }
  }

  /// Live badge updates: a pushed notification bumps the count. The
  /// Notifications screen replaces this handler while it is on top, so
  /// it is re-installed (and the count re-fetched) after returning from
  /// any pushed screen.
  void _watchNotifications() {
    widget.socket?.onNotification = (_) {
      if (mounted) _refreshBadge();
    };
  }

  Future<void> _refreshBadge() async {
    try {
      final count = await widget.realtime.getUnreadCount();
      if (mounted) setState(() => _unreadCount = count);
    } catch (_) {
      // Badge is best-effort; the feed itself is unaffected.
    }
  }

  Future<void> _openChat() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatListScreen(
          api: widget.api,
          realtime: widget.realtime,
          socket: widget.socket,
        ),
      ),
    );
    _watchNotifications();
    _refreshBadge();
  }

  Future<void> _openNotifications() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => NotificationsScreen(
          api: widget.api,
          realtime: widget.realtime,
          socket: widget.socket,
        ),
      ),
    );
    _watchNotifications();
    _refreshBadge();
  }

  Future<void> _refresh() async {
    final posts = await widget.api.getFeed();
    if (mounted) {
      setState(() {
        _feedFuture = Future.value(posts);
        _tags = {};
      });
      await _loadTagsForFeed();
    }
  }

  void _openPost(Post post) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PostDetailScreen(api: widget.api, post: post)),
    );
  }

  void _openProfile(Post post) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProfileScreen(api: widget.api, userId: post.userId),
      ),
    );
  }

  void _updatePost(Post updated) {
    setState(() {
      _feedFuture = _feedFuture.then(
        (posts) => posts.map((p) => p.id == updated.id ? updated : p).toList(),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Private Insta'),
        actions: [
          IconButton(
            icon: const Icon(Icons.chat_bubble_outline),
            tooltip: 'Messages',
            onPressed: _openChat,
          ),
          IconButton(
            icon: Badge(
              label: Text('$_unreadCount'),
              isLabelVisible: _unreadCount > 0,
              child: const Icon(Icons.notifications_outlined),
            ),
            tooltip: 'Notifications',
            onPressed: _openNotifications,
          ),
        ],
      ),
      body: Column(
        children: [
          StoriesBar(api: widget.api, realtime: widget.realtime),
          Expanded(
            child: FutureBuilder<List<Post>>(
              future: _feedFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  // Network failures (offline / unreachable backend)
                  // surface as a plain-language offline message instead
                  // of the generic error; anything else keeps the
                  // server's message (ApiException) or the fallback.
                  final err = snapshot.error;
                  final isOffline = err is SocketException ||
                      err is HttpException ||
                      err is http.ClientException;
                  final message = isOffline
                      ? 'You appear to be offline. Check your connection and try again.'
                      : err is ApiException
                          ? err.message
                          : 'Could not load the feed.';
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isOffline)
                            const Icon(Icons.wifi_off_outlined, size: 48),
                          if (isOffline) const SizedBox(height: 12),
                          Text(message, textAlign: TextAlign.center),
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: () {
                              setState(() => _feedFuture = widget.api.getFeed());
                              _loadTagsForFeed();
                            },
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                final posts = snapshot.data ?? <Post>[];
                if (posts.isEmpty) {
                  return RefreshIndicator(
                    onRefresh: _refresh,
                    child: ListView(
                      children: const [
                        SizedBox(height: 120),
                        Center(child: Text('No posts yet. Be the first to post!')),
                      ],
                    ),
                  );
                }
                return RefreshIndicator(
                  onRefresh: _refresh,
                  child: ListView.builder(
                    itemCount: posts.length,
                    itemBuilder: (context, index) {
                      final post = posts[index];
                      return PostCard(
                        api: widget.api,
                        post: post,
                        tags: _tags[post.id] ?? const <ProductTag>[],
                        onTap: () => _openPost(post),
                        onAuthorTap: () => _openProfile(post),
                        onLikeChanged: _updatePost,
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
