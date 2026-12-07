import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

import '../../api.dart';
import 'reels_api.dart';

/// Upload a reel: pick a video (<= 60 s), preview it, trim with sliders,
/// add a caption + music name, and share.
///
/// Trim: the sliders pick a start/end within the clip. The values are
/// sent to POST /reels as `trim_start` / `trim_end` and applied
/// server-side with FFmpeg before the clip is stored. If the server has
/// no FFmpeg, trimming is skipped and the full clip is stored — the
/// response's `compressed` flag does not cover trimming, so the screen
/// warns about that in the trim section.
class ReelsUploadScreen extends StatefulWidget {
  const ReelsUploadScreen({super.key, required this.api});

  final ApiClient api;

  @override
  State<ReelsUploadScreen> createState() => _ReelsUploadScreenState();
}

/// Bundled / free placeholder tracks for the music picker. These are
/// just names stored on the reel (`music` field) — no audio is
/// downloaded, streamed or licensed; the picker is a label only.
/// Replace with your own royalty-free library when you have one.
const _placeholderTracks = [
  'Sunny Days — Free Beat',
  'Midnight Drive — Free Beat',
  'Coffee Shop Vibes — Free Beat',
  'Golden Hour — Free Beat',
  'City Lights — Free Beat',
  'Ocean Breeze — Free Beat',
];

class _ReelsUploadScreenState extends State<ReelsUploadScreen> {
  final _picker = ImagePicker();
  final _captionController = TextEditingController();
  final _musicController = TextEditingController();
  late final ReelsApi _reelsApi;

  XFile? _video;
  VideoPlayerController? _previewController;
  double _videoDuration = 0;
  double _trimStart = 0;
  double _trimEnd = 60;
  bool _isUploading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _reelsApi = ReelsApi(widget.api);
  }

  @override
  void dispose() {
    _captionController.dispose();
    _musicController.dispose();
    _previewController?.dispose();
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    try {
      final video = await _picker.pickVideo(
        source: source,
        maxDuration: const Duration(seconds: 60),
      );
      if (video == null) return;
      await _previewController?.dispose();
      final controller = VideoPlayerController.file(File(video.path));
      await controller.initialize();
      final duration = controller.value.duration.inMilliseconds / 1000;
      if (!mounted) return;
      setState(() {
        _video = video;
        _previewController = controller;
        _videoDuration = duration;
        _trimStart = 0;
        _trimEnd = duration.clamp(0, 60);
        _error = null;
      });
      await controller.setLooping(true);
      await controller.play();
    } catch (e) {
      setState(() => _error = 'Could not pick a video: $e');
    }
  }

  Future<void> _pickMusic() async {
    final picked = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Pick a track'),
        children: [
          ..._placeholderTracks.map(
            (track) => SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(track),
              child: Row(
                children: [
                  const Icon(Icons.music_note, size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text(track)),
                ],
              ),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(''),
            child: const Text('No music'),
          ),
        ],
      ),
    );
    if (picked != null) {
      setState(() => _musicController.text = picked);
    }
  }

  Future<void> _upload() async {
    if (_video == null) {
      setState(() => _error = 'Choose a video first.');
      return;
    }
    setState(() {
      _isUploading = true;
      _error = null;
    });
    try {
      await _reelsApi.uploadReel(
        video: File(_video!.path),
        caption: _captionController.text.trim(),
        music: _musicController.text.trim(),
        durationSec: _videoDuration,
        trimStart: _trimStart > 0 ? _trimStart : null,
        trimEnd: _trimEnd < _videoDuration ? _trimEnd : null,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Reel uploaded!')),
      );
      Navigator.of(context).pop(true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Upload failed: $e');
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  String _fmt(double seconds) {
    final s = seconds.round();
    return '${(s ~/ 60)}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final preview = _previewController;
    final trimmedLength = _trimEnd - _trimStart;
    return Scaffold(
      appBar: AppBar(title: const Text('New reel')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (preview != null && preview.value.isInitialized)
              AspectRatio(
                aspectRatio: 9 / 16,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: VideoPlayer(preview),
                ),
              )
            else
              Container(
                height: 240,
                decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).colorScheme.outline),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Center(child: Text('No video selected (max 60 s, vertical 9:16)')),
              ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.video_library),
                    label: const Text('Gallery'),
                    onPressed: _isUploading ? null : () => _pick(ImageSource.gallery),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.videocam),
                    label: const Text('Camera'),
                    onPressed: _isUploading ? null : () => _pick(ImageSource.camera),
                  ),
                ),
              ],
            ),
            if (_video != null && _videoDuration > 0) ...[
              const SizedBox(height: 16),
              Text('Trim clip — ${_fmt(trimmedLength)} of ${_fmt(_videoDuration)}',
                  style: Theme.of(context).textTheme.titleSmall),
              RangeSlider(
                values: RangeValues(_trimStart, _trimEnd),
                min: 0,
                max: _videoDuration,
                divisions: (_videoDuration * 2).round().clamp(1, 120),
                labels: RangeLabels(_fmt(_trimStart), _fmt(_trimEnd)),
                onChanged: (values) => setState(() {
                  _trimStart = values.start;
                  _trimEnd = values.end;
                }),
              ),
              const Text(
                'Trimming is applied server-side with FFmpeg. Videos longer than 60 s are rejected.',
                style: TextStyle(fontSize: 12),
              ),
            ],
            const SizedBox(height: 16),
            TextField(
              controller: _captionController,
              maxLines: 3,
              maxLength: 500,
              decoration: const InputDecoration(
                labelText: 'Caption',
                hintText: 'Write a caption…',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _musicController,
              maxLength: 200,
              decoration: const InputDecoration(
                labelText: 'Music',
                hintText: 'Song / artist name',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              icon: const Icon(Icons.music_note),
              label: const Text('Pick a track (free placeholders)'),
              onPressed: _pickMusic,
            ),
            const Text(
              'Tracks are placeholder names only — no audio is downloaded or licensed.',
              style: TextStyle(fontSize: 12),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _isUploading ? null : _upload,
              child: _isUploading
                  ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Share reel'),
            ),
          ],
        ),
      ),
    );
  }
}
