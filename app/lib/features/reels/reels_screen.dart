import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../api.dart';
import 'reel.dart';
import 'reels_api.dart';
import 'reels_upload_screen.dart';

/// Reels feed: full-screen vertical (9:16) videos in a [PageView].
///
/// Auto-play: only the visible page's controller plays; swiping pauses
/// the previous reel and plays the next. Videos loop. Tap toggles
/// play/pause; the speaker button toggles mute. Each page disposes its
/// controller when it leaves the tree, so only a few videos are ever
/// initialised at once.
class ReelsScreen extends StatefulWidget {
  const ReelsScreen({super.key, required this.api});

  final ApiClient api;

  @override
  State<ReelsScreen> createState() => _ReelsScreenState();
}

class _ReelsScreenState extends State<ReelsScreen> {
  late final ReelsApi _reelsApi;
  late Future<List<Reel>> _reelsFuture;
  int _currentPage = 0;

  @override
  void initState() {
    super.initState();
    _reelsApi = ReelsApi(widget.api);
    _reelsFuture = _reelsApi.getReels();
  }

  Future<void> _refresh() async {
    setState(() {
      _currentPage = 0;
      _reelsFuture = _reelsApi.getReels();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Reels'),
        actions: [
          IconButton(
            icon: const Icon(Icons.video_call_outlined),
            tooltip: 'Upload a reel',
            onPressed: () async {
              final uploaded = await Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => ReelsUploadScreen(api: widget.api),
                ),
              );
              if (uploaded == true) _refresh();
            },
          ),
        ],
      ),
      body: FutureBuilder<List<Reel>>(
        future: _reelsFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Could not load reels: ${snapshot.error}'),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _refresh, child: const Text('Retry')),
                ],
              ),
            );
          }
          final reels = snapshot.data ?? <Reel>[];
          if (reels.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('No reels yet. Upload the first one!'),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () async {
                      final uploaded = await Navigator.of(context).push<bool>(
                        MaterialPageRoute(
                          builder: (_) => ReelsUploadScreen(api: widget.api),
                        ),
                      );
                      if (uploaded == true) _refresh();
                    },
                    child: const Text('Upload a reel'),
                  ),
                ],
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: _refresh,
            child: PageView.builder(
              scrollDirection: Axis.vertical,
              itemCount: reels.length,
              onPageChanged: (index) => setState(() => _currentPage = index),
              itemBuilder: (context, index) {
                return _ReelPage(
                  api: widget.api,
                  reel: reels[index],
                  active: index == _currentPage,
                  onDeleted: _refresh,
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class _ReelPage extends StatefulWidget {
  const _ReelPage({
    required this.api,
    required this.reel,
    required this.active,
    this.onDeleted,
  });

  final ApiClient api;
  final Reel reel;
  final bool active;

  /// Called after the owner deletes this reel so the feed reloads.
  final VoidCallback? onDeleted;

  @override
  State<_ReelPage> createState() => _ReelPageState();
}

class _ReelPageState extends State<_ReelPage> {
  VideoPlayerController? _controller;
  late final ReelsApi _reelsApi;
  bool _isPlaying = false;
  bool _isMuted = false;
  String? _error;
  bool _liked = false;
  int _likeCount = 0;
  int _commentCount = 0;
  bool _isOwner = false;

  @override
  void initState() {
    super.initState();
    _reelsApi = ReelsApi(widget.api);
    _liked = widget.reel.likedByMe;
    _likeCount = widget.reel.likeCount;
    _commentCount = widget.reel.commentCount;
    _init();
    _loadOwnership();
  }

  Future<void> _loadOwnership() async {
    final me = await widget.api.storedUser;
    if (mounted && me != null) {
      setState(() => _isOwner = me.id == widget.reel.userId);
    }
  }

  Future<void> _toggleLike() async {
    try {
      final result = await _reelsApi.toggleLike(widget.reel.id);
      if (mounted) {
        setState(() {
          _liked = result.liked;
          _likeCount = result.likeCount;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not like reel: $e')),
        );
      }
    }
  }

  Future<void> _openComments() async {
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _ReelCommentsSheet(api: widget.api, reel: widget.reel),
    );
    if (added == true && mounted) {
      setState(() => _commentCount += 1);
    }
  }

  Future<void> _deleteReel() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete reel?'),
        content: const Text('This will permanently delete your reel.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _reelsApi.deleteReel(widget.reel.id);
      widget.onDeleted?.call();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not delete reel: $e')),
        );
      }
    }
  }

  Future<void> _init() async {
    final url = widget.api.imageUrl(widget.reel.videoUrl);
    final controller = VideoPlayerController.networkUrl(Uri.parse(url));
    _controller = controller;
    try {
      await controller.initialize();
      await controller.setLooping(true);
      await controller.setVolume(1.0);
      if (!mounted) return;
      setState(() {});
      if (widget.active) _play();
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not play this reel: $e');
    }
  }

  @override
  void didUpdateWidget(covariant _ReelPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active) {
      if (widget.active) {
        _play();
      } else {
        _controller?.pause();
        if (mounted) setState(() => _isPlaying = false);
      }
    }
  }

  void _play() {
    _controller?.play();
    if (mounted) setState(() => _isPlaying = true);
  }

  void _togglePlay() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.value.isPlaying) {
      controller.pause();
      setState(() => _isPlaying = false);
    } else {
      _play();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return GestureDetector(
      onTap: _togglePlay,
      child: Container(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_error != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_error!, style: const TextStyle(color: Colors.white)),
                ),
              )
            else if (controller == null || !controller.value.isInitialized)
              const Center(child: CircularProgressIndicator(color: Colors.white))
            else
              Center(
                // 9:16 vertical: fit the video to the screen height and
                // crop the sides, like a reels feed.
                child: AspectRatio(
                  aspectRatio: 9 / 16,
                  child: VideoPlayer(controller),
                ),
              ),
            if (!_isPlaying && controller != null && controller.value.isInitialized)
              const Center(
                child: Icon(Icons.play_circle_outline, size: 72, color: Colors.white70),
              ),
            Positioned(
              right: 12,
              bottom: 96,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: Icon(
                      _liked ? Icons.favorite : Icons.favorite_border,
                      color: _liked ? Colors.red : Colors.white,
                    ),
                    tooltip: 'Like',
                    onPressed: _toggleLike,
                  ),
                  Text(
                    '$_likeCount',
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  IconButton(
                    icon: const Icon(Icons.comment_outlined, color: Colors.white),
                    tooltip: 'Comments',
                    onPressed: _openComments,
                  ),
                  Text(
                    '$_commentCount',
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  IconButton(
                    icon: Icon(
                      _isMuted ? Icons.volume_off : Icons.volume_up,
                      color: Colors.white,
                    ),
                    onPressed: () async {
                      final muted = !_isMuted;
                      await _controller?.setVolume(muted ? 0.0 : 1.0);
                      setState(() => _isMuted = muted);
                    },
                  ),
                  if (_isOwner) ...[
                    const SizedBox(height: 8),
                    IconButton(
                      icon: const Icon(Icons.delete_outline, color: Colors.white),
                      tooltip: 'Delete my reel',
                      onPressed: _deleteReel,
                    ),
                  ],
                ],
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const CircleAvatar(child: Icon(Icons.person)),
                      const SizedBox(width: 8),
                      Text(
                        '@${widget.reel.username}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  if (widget.reel.caption.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(widget.reel.caption, style: const TextStyle(color: Colors.white)),
                  ],
                  if (widget.reel.music.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Icon(Icons.music_note, size: 16, color: Colors.white70),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            widget.reel.music,
                            style: const TextStyle(color: Colors.white70),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bottom sheet for a reel's comments: list + add.
/// Pops `true` when a comment was added (so the page bumps its count).
class _ReelCommentsSheet extends StatefulWidget {
  const _ReelCommentsSheet({required this.api, required this.reel});

  final ApiClient api;
  final Reel reel;

  @override
  State<_ReelCommentsSheet> createState() => _ReelCommentsSheetState();
}

class _ReelCommentsSheetState extends State<_ReelCommentsSheet> {
  late final ReelsApi _reelsApi;
  final _controller = TextEditingController();
  late Future<List<Map<String, dynamic>>> _commentsFuture;
  bool _isPosting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _reelsApi = ReelsApi(widget.api);
    _commentsFuture = _reelsApi.getReelComments(widget.reel.id);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _post() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _isPosting = true;
      _error = null;
    });
    try {
      await _reelsApi.addReelComment(widget.reel.id, text);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not post comment: $e');
    } finally {
      if (mounted) setState(() => _isPosting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        left: 16,
        right: 16,
        top: 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Comments', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          SizedBox(
            height: 280,
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _commentsFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(child: Text('Could not load comments: ${snapshot.error}'));
                }
                final comments = snapshot.data ?? <Map<String, dynamic>>[];
                if (comments.isEmpty) {
                  return const Center(child: Text('No comments yet.'));
                }
                return ListView.builder(
                  itemCount: comments.length,
                  itemBuilder: (context, index) {
                    final c = comments[index];
                    return ListTile(
                      title: Text('@${c['username'] ?? 'unknown'}'),
                      subtitle: Text((c['text'] ?? '').toString()),
                    );
                  },
                );
              },
            ),
          ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  maxLength: 1000,
                  decoration: const InputDecoration(
                    hintText: 'Add a comment…',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _isPosting ? null : _post,
                child: const Text('Post'),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ],
      ),
    );
  }
}
