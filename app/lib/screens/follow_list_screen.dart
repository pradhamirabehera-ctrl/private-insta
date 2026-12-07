import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import 'profile_screen.dart';

/// Followers / Following list for a user. Tapping a row opens that
/// user's profile. Phase 2.
class FollowListScreen extends StatefulWidget {
  const FollowListScreen({
    super.key,
    required this.api,
    required this.userId,
    required this.username,
    required this.isFollowers,
  });

  final ApiClient api;
  final String userId;
  final String username;

  /// true = followers, false = following.
  final bool isFollowers;

  @override
  State<FollowListScreen> createState() => _FollowListScreenState();
}

class _FollowListScreenState extends State<FollowListScreen> {
  late Future<List<User>> _listFuture;

  @override
  void initState() {
    super.initState();
    _listFuture = widget.isFollowers
        ? widget.api.getFollowers(widget.userId)
        : widget.api.getFollowing(widget.userId);
  }

  void _openProfile(User user) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ProfileScreen(
          api: widget.api,
          userId: user.id,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.isFollowers ? 'Followers' : 'Following'} — ${widget.username}'),
      ),
      body: FutureBuilder<List<User>>(
        future: _listFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            final message = snapshot.error is ApiException
                ? (snapshot.error as ApiException).message
                : 'Could not load the list.';
            return Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(message, textAlign: TextAlign.center)));
          }
          final users = snapshot.data ?? <User>[];
          if (users.isEmpty) {
            return Center(
              child: Text(widget.isFollowers ? 'No followers yet.' : 'Not following anyone yet.'),
            );
          }
          return ListView.builder(
            itemCount: users.length,
            itemBuilder: (context, index) {
              final user = users[index];
              return ListTile(
                leading: CircleAvatar(
                  backgroundImage: user.avatarUrl != null && user.avatarUrl!.isNotEmpty
                      ? NetworkImage(widget.api.imageUrl(user.avatarUrl))
                      : null,
                  child: user.avatarUrl == null || user.avatarUrl!.isEmpty
                      ? Text(user.username.isNotEmpty ? user.username[0].toUpperCase() : '?')
                      : null,
                ),
                title: Row(
                  children: [
                    Text(user.username, style: const TextStyle(fontWeight: FontWeight.bold)),
                    if (user.isPrivate) ...[
                      const SizedBox(width: 4),
                      const Icon(Icons.lock_outline, size: 14),
                    ],
                  ],
                ),
                subtitle: user.bio != null && user.bio!.isNotEmpty ? Text(user.bio!) : null,
                onTap: () => _openProfile(user),
              );
            },
          );
        },
      ),
    );
  }
}
