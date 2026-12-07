// Story viewer — full-screen with progress bars (Agent 3).
//
// One progress segment per story in the group. Each image story shows
// for 5 seconds, then advances automatically; tapping the right / left
// third goes next / previous. Opening a story marks it viewed via the
// API (which drives the ring state). Video stories show a still frame
// with a play icon — full video playback is Agent 4's Reels work.
import 'package:flutter/material.dart';

import '../chat/realtime_api.dart';

class StoryViewer extends StatefulWidget {
  const StoryViewer({
    super.key,
    required this.realtime,
    required this.group,
    this.initialIndex = 0,
  });

  final RealtimeApi realtime;
  final StoryGroup group;
  final int initialIndex;

  @override
  State<StoryViewer> createState() => _StoryViewerState();
}

class _StoryViewerState extends State<StoryViewer>
    with SingleTickerProviderStateMixin {
  static const _storyDuration = Duration(seconds: 5);

  late int _index;
  late AnimationController _progress;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex;
    _progress = AnimationController(vsync: this, duration: _storyDuration)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) _next();
      });
    _showCurrent();
  }

  void _showCurrent() {
    final story = widget.group.stories[_index];
    widget.realtime.viewStory(story.id).catchError((_) {});
    _progress.reset();
    _progress.forward();
  }

  void _next() {
    if (_index < widget.group.stories.length - 1) {
      setState(() => _index++);
      _showCurrent();
    } else {
      Navigator.pop(context);
    }
  }

  void _previous() {
    if (_index > 0) {
      setState(() => _index--);
      _showCurrent();
    } else {
      _progress.reset();
      _progress.forward();
    }
  }

  void _onTapDown(TapDownDetails details) {
    final width = MediaQuery.of(context).size.width;
    if (details.globalPosition.dx > width * 2 / 3) {
      _next();
    } else if (details.globalPosition.dx < width / 3) {
      _previous();
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final story = widget.group.stories[_index];
    final mediaUrl = widget.realtime.imageUrl(story.mediaUrl);
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTapDown: _onTapDown,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (mediaUrl.isNotEmpty)
              Image.network(
                mediaUrl,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const Center(
                  child: Text('[story media unavailable]',
                      style: TextStyle(color: Colors.white)),
                ),
              )
            else
              const Center(
                  child: Text('[no media]',
                      style: TextStyle(color: Colors.white))),
            if (story.mediaType == 'video')
              const Center(
                  child: Icon(Icons.play_circle_outline,
                      size: 64, color: Colors.white70)),
            // Progress segments (rebuilt on every animation tick).
            Positioned(
              top: MediaQuery.of(context).padding.top + 8,
              left: 8,
              right: 8,
              child: AnimatedBuilder(
                animation: _progress,
                builder: (context, _) => Row(
                  children: List.generate(widget.group.stories.length, (i) {
                    return Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: i < _index
                                ? 1
                                : i == _index
                                    ? _progress.value
                                    : 0,
                            backgroundColor: Colors.white30,
                            valueColor: const AlwaysStoppedAnimation<Color>(
                                Colors.white),
                            minHeight: 3,
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ),
            ),
            // Header: avatar + username + time left + close.
            Positioned(
              top: MediaQuery.of(context).padding.top + 20,
              left: 12,
              right: 12,
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundImage:
                        story.avatarUrl != null && story.avatarUrl!.isNotEmpty
                            ? NetworkImage(
                                widget.realtime.imageUrl(story.avatarUrl))
                            : null,
                    child: story.avatarUrl == null || story.avatarUrl!.isEmpty
                        ? Text(widget.group.username.isNotEmpty
                            ? widget.group.username[0].toUpperCase()
                            : '?')
                        : null,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.group.username,
                      style: const TextStyle(
                          color: Colors.white, fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (story.expiresAt != null)
                    Text(
                      _timeLeft(story.expiresAt!),
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            // Caption.
            if (story.caption.isNotEmpty)
              Positioned(
                left: 16,
                right: 16,
                bottom: MediaQuery.of(context).padding.bottom + 16,
                child: Text(story.caption,
                    style: const TextStyle(color: Colors.white, fontSize: 16)),
              ),
          ],
        ),
      ),
    );
  }

  String _timeLeft(DateTime expiresAt) {
    final left = expiresAt.difference(DateTime.now());
    if (left.inHours >= 1) return '${left.inHours}h left';
    if (left.inMinutes >= 1) return '${left.inMinutes}m left';
    return 'expiring soon';
  }
}
