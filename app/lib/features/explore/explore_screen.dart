import 'dart:async';

import 'package:flutter/material.dart';

import '../../api.dart';
import '../../models.dart';
import '../../screens/post_detail_screen.dart';
import '../../screens/profile_screen.dart';
import '../reels/reel.dart';
import '../reels/reels_screen.dart';
import '../filters/filter_preview_screen.dart';
import 'explore_api.dart';

/// Explore / Discover: search + a grid of posts.
///
/// Tabs: For You (likes*2 + comments, newest first), Trending
/// (most-liked first), Recent (newest first) — see backend/src/explore.js.
/// The search field searches users, posts and hashtags; results show
/// users first, then the post grid. Tapping a post opens its detail
/// screen (comments/likes live there).
class ExploreScreen extends StatefulWidget {
  const ExploreScreen({super.key, required this.api});

  final ApiClient api;

  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends State<ExploreScreen> with SingleTickerProviderStateMixin {
  static const _tabs = ['for_you', 'trending', 'recent'];
  static const _tabLabels = ['For You', 'Trending', 'Recent'];

  late final ExploreApi _exploreApi;
  late final TabController _tabController;
  final _searchController = TextEditingController();
  Timer? _searchDebounce;

  List<Post> _posts = [];
  List<Reel> _reels = [];
  List<User> _searchUsers = [];
  List<({String tag, int count})> _searchHashtags = [];
  bool _isLoading = true;
  bool _isSearching = false;
  String? _error;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _exploreApi = ExploreApi(widget.api);
    _tabController = TabController(length: _tabs.length, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) _loadTab();
    });
    _loadTab();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadTab() async {
    if (_query.isNotEmpty) return; // search results stay while typing
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final result = await _exploreApi.getExplore(tab: _tabs[_tabController.index]);
      if (!mounted) return;
      setState(() {
        _posts = result.posts;
        _reels = result.reels;
        _isLoading = false;
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Could not load explore: $e';
          _isLoading = false;
        });
      }
    }
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 400), () => _search(value));
  }

  Future<void> _search(String value) async {
    final q = value.trim();
    if (q.isEmpty) {
      setState(() {
        _query = '';
        _searchUsers = [];
        _searchHashtags = [];
        _isSearching = false;
      });
      await _loadTab();
      return;
    }
    setState(() {
      _query = q;
      _isSearching = true;
      _error = null;
    });
    try {
      final result = await _exploreApi.search(q);
      if (!mounted) return;
      setState(() {
        _posts = result.posts;
        _reels = [];
        _searchUsers = result.users;
        _searchHashtags = result.hashtags;
        _isSearching = false;
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _isSearching = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Search failed: $e';
          _isSearching = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final searching = _query.isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Explore'),
        actions: [
          IconButton(
            icon: const Icon(Icons.movie_outlined),
            tooltip: 'Reels',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => ReelsScreen(api: widget.api)),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.tune),
            tooltip: 'Filters',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => FilterPreviewScreen(api: widget.api)),
            ),
          ),
        ],
        bottom: searching
            ? null
            : TabBar(
                controller: _tabController,
                tabs: _tabLabels.map((label) => Tab(text: label)).toList(),
              ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: _searchController,
              onChanged: _onSearchChanged,
              decoration: InputDecoration(
                hintText: 'Search users, posts, #hashtags',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: searching
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          _search('');
                        },
                      )
                    : null,
                border: const OutlineInputBorder(),
              ),
            ),
          ),
          if (_isLoading || _isSearching)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else if (_error != null)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: searching ? () => _search(_query) : _loadTab,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            )
          else
            Expanded(
              child: RefreshIndicator(
                onRefresh: searching ? () => _search(_query) : _loadTab,
                child: CustomScrollView(
                  slivers: [
                    if (searching && _searchUsers.isNotEmpty)
                      SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final user = _searchUsers[index];
                            return ListTile(
                              leading: CircleAvatar(
                                child: Text(user.username.isNotEmpty ? user.username[0].toUpperCase() : '?'),
                              ),
                              title: Text('@${user.username}'),
                              subtitle: user.bio != null && user.bio!.isNotEmpty ? Text(user.bio!) : null,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => ProfileScreen(
                                    api: widget.api,
                                    userId: user.id,
                                  ),
                                ),
                              ),
                            );
                          },
                          childCount: _searchUsers.length,
                        ),
                      ),
                    if (searching && _searchHashtags.isNotEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          child: Wrap(
                            spacing: 8,
                            children: _searchHashtags
                                .map((h) => ActionChip(
                                      label: Text('#${h.tag} (${h.count})'),
                                      onPressed: () {
                                        _searchController.text = '#${h.tag}';
                                        _search('#${h.tag}');
                                      },
                                    ))
                                .toList(),
                          ),
                        ),
                      ),
                    // Newest reels strip (from GET /explore's `reels`).
                    if (!searching && _reels.isNotEmpty)
                      SliverToBoxAdapter(
                        child: SizedBox(
                          height: 148,
                          child: ListView.builder(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                            itemCount: _reels.length,
                            itemBuilder: (context, index) {
                              final reel = _reels[index];
                              final thumb = reel.thumbnailUrl ?? reel.videoUrl;
                              return Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: GestureDetector(
                                  onTap: () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => ReelsScreen(api: widget.api),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: Image.network(
                                          widget.api.imageUrl(thumb),
                                          width: 72,
                                          height: 108,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) => Container(
                                            width: 72,
                                            height: 108,
                                            color: Theme.of(context).colorScheme.surfaceContainerHighest,
                                            child: const Icon(Icons.movie),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      SizedBox(
                                        width: 72,
                                        child: Text(
                                          '@${reel.username}',
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context).textTheme.bodySmall,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    if (_posts.isEmpty)
                      const SliverFillRemaining(
                        child: Center(child: Text('Nothing here yet.')),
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
                            return GestureDetector(
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => PostDetailScreen(api: widget.api, post: post),
                                ),
                              ),
                              child: Image.network(
                                widget.api.imageUrl(post.imageUrl),
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => const Center(
                                  child: Icon(Icons.broken_image),
                                ),
                              ),
                            );
                          },
                          childCount: _posts.length,
                        ),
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
