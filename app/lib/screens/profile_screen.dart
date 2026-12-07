import 'package:flutter/material.dart';

import '../api.dart';
import '../features/instagram/instagram_api.dart';
import '../features/instagram/instagram_connect_screen.dart';
import '../models.dart';
import 'follow_list_screen.dart';
import 'follow_requests_screen.dart';
import 'login_screen.dart';
import 'post_detail_screen.dart';

/// Profile screen. With no [userId] it shows the signed-in user's own
/// profile (Edit Profile, follow-requests entry, theme toggle); with a
/// [userId] it shows that user's profile with Follow / Following /
/// Requested / Unfollow controls. Phase 2.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.api, this.themeMode, this.userId});

  final ApiClient api;

  /// App-wide theme mode notifier (owned by `main.dart`, persisted with
  /// SharedPreferences). Only used on the own profile; null when pushed
  /// from a list screen (the Appearance section is hidden there).
  final ValueNotifier<ThemeMode>? themeMode;

  /// Null = own profile.
  final String? userId;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  User? _user;
  User? _me;
  List<Post> _posts = <Post>[];
  int _requestCount = 0;
  bool _loading = true;
  String? _error;
  bool _busy = false;

  /// Instagram connection (own profile only, best-effort — a failed
  /// status fetch just leaves the section as "Not connected").
  bool _instagramConnected = false;
  String? _instagramUsername;

  /// Set when GET /users/:id/posts returns 403 (private account, viewer
  /// is not an accepted follower). The grid is replaced with the
  /// "This account is private" message.
  bool _postsForbidden = false;

  bool get _isOwn => _me != null && _user != null && _me!.id == _user!.id;

  /// True when the viewed account is private and the viewer may not see
  /// its posts (not the owner, not an accepted follower).
  bool get _postsHidden =>
      _postsForbidden ||
      (_user != null &&
          _user!.isPrivate &&
          !_isOwn &&
          _user!.followStatus != 'accepted');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _postsForbidden = false;
    });
    try {
      final me = await widget.api.getCurrentUser();
      final user = widget.userId == null
          ? me
          : await widget.api.getUser(widget.userId!);
      if (user == null) throw ApiException('No profile found. Please log in again.');
      // A private account's posts return 403 for non-followers; show the
      // "This account is private" state instead of an error screen.
      List<Post> posts = <Post>[];
      var postsForbidden = false;
      try {
        posts = await widget.api.getUserPosts(user.id);
      } on ApiException catch (e) {
        if (e.statusCode == 403) {
          postsForbidden = true;
        } else {
          rethrow;
        }
      }
      int requestCount = 0;
      var instagramConnected = false;
      String? instagramUsername;
      if (me != null && me.id == user.id) {
        try {
          requestCount = (await widget.api.getFollowRequests()).length;
        } on ApiException {
          requestCount = 0; // requests badge is best-effort
        }
        try {
          final igStatus = await InstagramApi(widget.api).getStatus();
          instagramConnected = igStatus.connected;
          instagramUsername = igStatus.username;
        } on ApiException {
          // Instagram status is best-effort; the section still shows
          // "Not connected" and the Connect screen retries.
        }
      }
      if (!mounted) return;
      setState(() {
        _me = me;
        _user = user;
        _posts = posts;
        _postsForbidden = postsForbidden;
        _requestCount = requestCount;
        _instagramConnected = instagramConnected;
        _instagramUsername = instagramUsername;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load this profile.';
        _loading = false;
      });
    }
  }

  Future<void> _logout() async {
    await widget.api.logout();
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil(
      LoginScreen.routeName,
      (_) => false,
    );
  }

  void _showError(ApiException e) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
  }

  /// Follow / cancel-request / unfollow, with a confirm dialog for the
  /// destructive actions.
  Future<void> _onFollowButton() async {
    final user = _user;
    if (user == null || _busy) return;
    if (user.followStatus == 'accepted' || user.followStatus == 'pending') {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            user.followStatus == 'pending'
                ? 'Cancel follow request?'
                : 'Unfollow ${user.username}?',
          ),
          content: Text(
            user.followStatus == 'pending'
                ? 'Your follow request to ${user.username} will be cancelled.'
                : 'You will no longer see ${user.username}\u2019s posts in your feed.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Keep'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(user.followStatus == 'pending' ? 'Cancel request' : 'Unfollow'),
            ),
          ],
        ),
      );
      if (confirm != true) return;
      setState(() => _busy = true);
      try {
        await widget.api.unfollowUser(user.id);
        await _load();
      } on ApiException catch (e) {
        _showError(e);
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }
    setState(() => _busy = true);
    try {
      final status = await widget.api.followUser(user.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            status == 'pending'
                ? 'Follow request sent to ${user.username}.'
                : 'You are now following ${user.username}.',
          ),
        ),
      );
      await _load();
    } on ApiException catch (e) {
      _showError(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openFollowList(bool followers) async {
    final user = _user;
    if (user == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FollowListScreen(
          api: widget.api,
          userId: user.id,
          username: user.username,
          isFollowers: followers,
        ),
      ),
    );
    await _load(); // counts may have changed while browsing
  }

  Future<void> _openFollowRequests() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => FollowRequestsScreen(api: widget.api)),
    );
    await _load();
  }

  /// Instagram section: opens the Connect screen; refreshes the
  /// status line when returning (user may have connected).
  Future<void> _openInstagram() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => InstagramConnectScreen(api: widget.api)),
    );
    await _load();
  }

  Future<void> _editProfile() async {
    final user = _user;
    if (user == null) return;
    final bioController = TextEditingController(text: user.bio ?? '');
    var isPrivate = user.isPrivate;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Edit profile'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: bioController,
                maxLength: 150,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Bio',
                  hintText: 'Tell people about yourself',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                title: const Text('Private account'),
                subtitle: const Text('Only approved followers can see your posts.'),
                value: isPrivate,
                onChanged: (value) => setDialogState(() => isPrivate = value),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                try {
                  await widget.api.updateMe(
                    bio: bioController.text.trim(),
                    isPrivate: isPrivate,
                  );
                  if (context.mounted) Navigator.of(context).pop(true);
                } on ApiException catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
                  }
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    bioController.dispose();
    if (saved == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final user = _user;
    return Scaffold(
      appBar: AppBar(
        title: Text(_isOwn || widget.userId == null ? 'Profile' : (user?.username ?? 'Profile')),
        actions: [
          if (_isOwn)
            IconButton(
              icon: const Icon(Icons.logout),
              tooltip: 'Log out',
              onPressed: _logout,
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null || user == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error ?? 'No profile found. Please log in again.',
                            textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: _load,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _load,
                  child: CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  CircleAvatar(
                                    radius: 36,
                                    backgroundImage: user.avatarUrl != null &&
                                            user.avatarUrl!.isNotEmpty
                                        ? NetworkImage(widget.api.imageUrl(user.avatarUrl))
                                        : null,
                                    child: user.avatarUrl == null || user.avatarUrl!.isEmpty
                                        ? Text(
                                            user.username.isNotEmpty
                                                ? user.username[0].toUpperCase()
                                                : '?',
                                            style: const TextStyle(fontSize: 28),
                                          )
                                        : null,
                                  ),
                                  const SizedBox(width: 24),
                                  Expanded(
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                      children: [
                                        _Stat(label: 'Posts', value: _posts.length),
                                        _Stat(
                                          label: 'Followers',
                                          value: user.followersCount,
                                          onTap: () => _openFollowList(true),
                                        ),
                                        _Stat(
                                          label: 'Following',
                                          value: user.followingCount,
                                          onTap: () => _openFollowList(false),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Text(
                                    user.username,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(fontWeight: FontWeight.bold),
                                  ),
                                  if (user.isPrivate) ...[
                                    const SizedBox(width: 6),
                                    const Icon(Icons.lock_outline, size: 16),
                                    const SizedBox(width: 2),
                                    const Text('Private',
                                        style: TextStyle(fontStyle: FontStyle.italic)),
                                  ],
                                ],
                              ),
                              if (user.bio != null && user.bio!.isNotEmpty) Text(user.bio!),
                              if (user.email != null && _isOwn) Text(user.email!),
                              const SizedBox(height: 12),
                              // Follow / Following / Requested button, or
                              // Edit Profile on the own profile.
                              SizedBox(
                                width: double.infinity,
                                child: _isOwn
                                    ? OutlinedButton(
                                        onPressed: _editProfile,
                                        child: const Text('Edit Profile'),
                                      )
                                    : user.followStatus == 'accepted'
                                        ? OutlinedButton(
                                            onPressed: _busy ? null : _onFollowButton,
                                            child: const Text('Following'),
                                          )
                                        : user.followStatus == 'pending'
                                            ? OutlinedButton(
                                                onPressed: _busy ? null : _onFollowButton,
                                                child: const Text('Requested'),
                                              )
                                            : FilledButton(
                                                onPressed: _busy ? null : _onFollowButton,
                                                child: const Text('Follow'),
                                              ),
                              ),
                              if (_isOwn) ...[
                                const SizedBox(height: 8),
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: const Icon(Icons.person_add_outlined),
                                  title: const Text('Follow requests'),
                                  trailing: _requestCount > 0
                                      ? CircleAvatar(
                                          radius: 11,
                                          child: Text(
                                            '$_requestCount',
                                            style: const TextStyle(fontSize: 12),
                                          ),
                                        )
                                      : const Icon(Icons.chevron_right),
                                  onTap: _openFollowRequests,
                                ),
                                const SizedBox(height: 8),
                                Text('Connected accounts',
                                    style: Theme.of(context).textTheme.titleMedium),
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: const Icon(Icons.camera_alt_outlined),
                                  title: const Text('Instagram'),
                                  subtitle: Text(
                                    _instagramConnected
                                        ? '@${_instagramUsername ?? ''} • Connected'
                                        : 'Not connected — tap to connect',
                                  ),
                                  trailing: const Icon(Icons.chevron_right),
                                  onTap: _openInstagram,
                                ),
                              ],
                              if (_isOwn && widget.themeMode != null) ...[
                                const SizedBox(height: 16),
                                Text('Appearance',
                                    style: Theme.of(context).textTheme.titleMedium),
                                const SizedBox(height: 8),
                                // Light / Dark / System toggle. Writes to the
                                // app-wide ValueNotifier in main.dart, which
                                // re-themes MaterialApp and persists the choice.
                                ValueListenableBuilder<ThemeMode>(
                                  valueListenable: widget.themeMode!,
                                  builder: (context, mode, _) {
                                    return SegmentedButton<ThemeMode>(
                                      segments: const [
                                        ButtonSegment(
                                          value: ThemeMode.system,
                                          label: Text('System'),
                                          icon: Icon(Icons.brightness_auto),
                                        ),
                                        ButtonSegment(
                                          value: ThemeMode.light,
                                          label: Text('Light'),
                                          icon: Icon(Icons.light_mode),
                                        ),
                                        ButtonSegment(
                                          value: ThemeMode.dark,
                                          label: Text('Dark'),
                                          icon: Icon(Icons.dark_mode),
                                        ),
                                      ],
                                      selected: {mode},
                                      onSelectionChanged: (selection) {
                                        widget.themeMode!.value = selection.first;
                                      },
                                    );
                                  },
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (_postsHidden)
                        const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.all(32),
                            child: Column(
                              children: [
                                Icon(Icons.lock_outline, size: 48),
                                SizedBox(height: 12),
                                Text(
                                  'This account is private.',
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                                SizedBox(height: 4),
                                Text(
                                  'Follow this account to see their posts.',
                                  textAlign: TextAlign.center,
                                ),
                              ],
                            ),
                          ),
                        )
                      else if (_posts.isEmpty)
                        const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.all(32),
                            child: Center(child: Text('No posts yet.')),
                          ),
                        )
                      else
                        SliverGrid(
                          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            crossAxisSpacing: 2,
                            mainAxisSpacing: 2,
                          ),
                          delegate: SliverChildBuilderDelegate(
                            (context, index) {
                              final post = _posts[index];
                              final url = widget.api.imageUrl(post.imageUrl);
                              return GestureDetector(
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        PostDetailScreen(api: widget.api, post: post),
                                  ),
                                ),
                                child: url.isEmpty
                                    ? Container(color: Colors.grey.shade300)
                                    : Image.network(url, fit: BoxFit.cover),
                              );
                            },
                            childCount: _posts.length,
                          ),
                        ),
                    ],
                  ),
                ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, this.onTap});

  final String label;
  final int value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final column = Column(
      children: [
        Text('$value', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        Text(label),
      ],
    );
    if (onTap == null) return column;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: column,
      ),
    );
  }
}
