// Stories bar — horizontal strip shown above the feed (Agent 3).
//
// First item is "Your story" (add button → pick image/video → upload).
// Then one ring per user with unexpired stories; tapping a ring opens
// the StoryViewer. Pull the feed via RealtimeApi.getStoryFeed().
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../api.dart';
import '../chat/realtime_api.dart';
import 'story_ring.dart';
import 'story_viewer.dart';

class StoriesBar extends StatefulWidget {
  const StoriesBar({super.key, required this.api, required this.realtime});

  final ApiClient api;
  final RealtimeApi realtime;

  @override
  State<StoriesBar> createState() => _StoriesBarState();
}

class _StoriesBarState extends State<StoriesBar> {
  final _picker = ImagePicker();
  List<StoryGroup> _groups = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final groups = await widget.realtime.getStoryFeed();
      if (!mounted) return;
      setState(() {
        _groups = groups;
        _loading = false;
        _error = null;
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
        _error = 'Could not load stories: $e';
        _loading = false;
      });
    }
  }

  Future<void> _addStory() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Photo from gallery'),
              onTap: () => Navigator.pop(context, 'photo_gallery'),
            ),
            ListTile(
              leading: const Icon(Icons.videocam),
              title: const Text('Video from gallery'),
              onTap: () => Navigator.pop(context, 'video_gallery'),
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(context, 'photo_camera'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    try {
      final XFile? picked;
      switch (choice) {
        case 'video_gallery':
          picked = await _picker.pickVideo(source: ImageSource.gallery);
          break;
        case 'photo_camera':
          picked = await _picker.pickImage(
              source: ImageSource.camera, imageQuality: 85);
          break;
        case 'photo_gallery':
        default:
          picked = await _picker.pickImage(
              source: ImageSource.gallery, imageQuality: 85);
          break;
      }
      if (picked == null || !mounted) return;
      await widget.realtime.createStory(media: File(picked.path));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Story posted — it disappears in 24 hours')),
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
    if (_loading) {
      return const SizedBox(
          height: 96, child: Center(child: CircularProgressIndicator()));
    }
    if (_error != null) {
      return SizedBox(
        height: 96,
        child: Center(
            child: Text(_error!, style: const TextStyle(color: Colors.grey))),
      );
    }
    return SizedBox(
      height: 104,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        children: [
          // "Your story" — add button.
          GestureDetector(
            onTap: _addStory,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  children: [
                    const CircleAvatar(
                        radius: 29, child: Icon(Icons.person, size: 32)),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primary,
                          shape: BoxShape.circle,
                          border: Border.all(
                              color: Theme.of(context).colorScheme.surface,
                              width: 2),
                        ),
                        child: const Icon(Icons.add,
                            size: 18, color: Colors.white),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                const SizedBox(
                    width: 72,
                    child: Text('Your story',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12))),
              ],
            ),
          ),
          const SizedBox(width: 8),
          for (final group in _groups)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: StoryRing(
                username: group.username,
                avatarUrl: group.avatarUrl != null
                    ? widget.realtime.imageUrl(group.avatarUrl)
                    : null,
                hasUnviewed: group.hasUnviewed,
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          StoryViewer(realtime: widget.realtime, group: group),
                    ),
                  );
                  _load(); // refresh ring state after viewing
                },
              ),
            ),
        ],
      ),
    );
  }
}
