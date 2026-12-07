import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import 'profile_screen.dart';

/// Incoming pending follow requests for the signed-in user.
/// Accepting lets the requester see the (private) account's posts;
/// rejecting deletes the request. Phase 2.
class FollowRequestsScreen extends StatefulWidget {
  const FollowRequestsScreen({super.key, required this.api});

  final ApiClient api;

  @override
  State<FollowRequestsScreen> createState() => _FollowRequestsScreenState();
}

class _FollowRequestsScreenState extends State<FollowRequestsScreen> {
  late Future<List<FollowRequest>> _requestsFuture;

  @override
  void initState() {
    super.initState();
    _requestsFuture = widget.api.getFollowRequests();
  }

  Future<void> _refresh() async {
    final requests = await widget.api.getFollowRequests();
    if (mounted) setState(() => _requestsFuture = Future.value(requests));
  }

  Future<void> _decide(FollowRequest request, bool accept) async {
    try {
      if (accept) {
        await widget.api.acceptFollowRequest(request.id);
      } else {
        await widget.api.rejectFollowRequest(request.id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            accept
                ? 'Accepted ${request.follower.username}\u2019s follow request.'
                : 'Rejected ${request.follower.username}\u2019s follow request.',
          ),
        ),
      );
      await _refresh();
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Follow requests')),
      body: FutureBuilder<List<FollowRequest>>(
        future: _requestsFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            final message = snapshot.error is ApiException
                ? (snapshot.error as ApiException).message
                : 'Could not load follow requests.';
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(message, textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () => setState(() => _requestsFuture = widget.api.getFollowRequests()),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            );
          }
          final requests = snapshot.data ?? <FollowRequest>[];
          if (requests.isEmpty) {
            return RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                children: const [
                  SizedBox(height: 120),
                  Center(child: Text('No pending follow requests.')),
                ],
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView.builder(
              itemCount: requests.length,
              itemBuilder: (context, index) {
                final request = requests[index];
                final user = request.follower;
                return ListTile(
                  leading: CircleAvatar(
                    backgroundImage: user.avatarUrl != null && user.avatarUrl!.isNotEmpty
                        ? NetworkImage(widget.api.imageUrl(user.avatarUrl))
                        : null,
                    child: user.avatarUrl == null || user.avatarUrl!.isEmpty
                        ? Text(user.username.isNotEmpty ? user.username[0].toUpperCase() : '?')
                        : null,
                  ),
                  title: Text(user.username, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(
                    user.bio != null && user.bio!.isNotEmpty
                        ? user.bio!
                        : 'wants to follow you',
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ProfileScreen(
                        api: widget.api,
                        userId: user.id,
                      ),
                    ),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FilledButton(
                        onPressed: () => _decide(request, true),
                        child: const Text('Accept'),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () => _decide(request, false),
                        child: const Text('Reject'),
                      ),
                    ],
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
