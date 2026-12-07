/// Instagram Media Import screen (Phase 2).
///
/// Grid of the connected account's own Instagram media
/// (GET /instagram/media). Tap to select one item, then "Import as
/// post" creates a Private Insta post from it (POST /instagram/import)
/// and opens the created post. "Share to Instagram" sends the item's
/// caption + permalink through the Android native share sheet.
///
/// Only the connected account's own media is ever listed — the
/// official API cannot return other users' media or stories.
import 'package:flutter/material.dart';

import '../../api.dart';
import '../../models.dart';
import '../instagram/instagram_api.dart';
import '../instagram/instagram_models.dart';
import '../instagram/instagram_share.dart';
import '../../screens/post_detail_screen.dart';
import 'instagram_connect_screen.dart';

class InstagramMediaScreen extends StatefulWidget {
  const InstagramMediaScreen({super.key, required this.api});

  static const String routeName = '/instagram/media';

  final ApiClient api;

  @override
  State<InstagramMediaScreen> createState() => _InstagramMediaScreenState();
}

class _InstagramMediaScreenState extends State<InstagramMediaScreen> {
  late final InstagramApi _instagram;
  InstagramConnection? _status;
  List<InstagramMedia> _media = <InstagramMedia>[];
  String? _selectedId;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  InstagramMedia? get _selected {
    final id = _selectedId;
    if (id == null) return null;
    for (final item in _media) {
      if (item.id == id) return item;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _instagram = InstagramApi(widget.api);
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final status = await _instagram.getStatus();
      List<InstagramMedia> media = <InstagramMedia>[];
      if (status.connected) {
        media = await _instagram.getMedia();
      }
      if (!mounted) return;
      setState(() {
        _status = status;
        _media = media;
        _selectedId = null;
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
        _error = 'Could not load Instagram media. Check your connection and try again.';
        _loading = false;
      });
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _importSelected() async {
    final item = _selected;
    if (item == null || _busy) return;
    setState(() => _busy = true);
    try {
      final Post post = await _instagram.importMedia(item.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Imported as a Private Insta post.')),
      );
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => PostDetailScreen(api: widget.api, post: post),
        ),
      );
    } on ApiException catch (e) {
      _showMessage(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareSelected() async {
    final item = _selected;
    if (item == null || _busy) return;
    final text = <String>[
      if (item.caption.isNotEmpty) item.caption,
      if (item.permalink.isNotEmpty) item.permalink,
    ].join('\n');
    if (text.isEmpty) {
      _showMessage('Nothing to share for this item.');
      return;
    }
    final shown = await InstagramShare.shareText(text);
    if (!shown) {
      _showMessage('Sharing isn\u2019t available on this device.');
    }
  }

  void _openConnect() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => InstagramConnectScreen(api: widget.api)),
    ).then((_) => _load());
  }

  @override
  Widget build(BuildContext context) {
    final connected = _status?.connected == true;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Import from Instagram'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        FilledButton(onPressed: _load, child: const Text('Retry')),
                      ],
                    ),
                  ),
                )
              : !connected
                  ? _NotConnected(onConnect: _openConnect)
                  : _media.isEmpty
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Text(
                              'No media found on your Instagram account yet.\n'
                              'Post a photo or video on Instagram first, then refresh here.',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        )
                      : Column(
                          children: [
                            Expanded(
                              child: GridView.builder(
                                padding: const EdgeInsets.all(4),
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 3,
                                  crossAxisSpacing: 2,
                                  mainAxisSpacing: 2,
                                ),
                                itemCount: _media.length,
                                itemBuilder: (context, index) {
                                  final item = _media[index];
                                  final selected = item.id == _selectedId;
                                  final url = item.displayUrl;
                                  return GestureDetector(
                                    onTap: () => setState(() {
                                      _selectedId = selected ? null : item.id;
                                    }),
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        url.isEmpty
                                            ? Container(
                                                color: Colors.grey.shade300,
                                                child: const Icon(Icons.broken_image),
                                              )
                                            : Image.network(url, fit: BoxFit.cover),
                                        Positioned(
                                          top: 4,
                                          right: 4,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: Colors.black54,
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  item.isVideo
                                                      ? Icons.play_arrow
                                                      : item.isCarousel
                                                          ? Icons.collections
                                                          : Icons.photo,
                                                  size: 14,
                                                  color: Colors.white,
                                                ),
                                                const SizedBox(width: 2),
                                                Text(
                                                  item.isVideo
                                                      ? 'VIDEO'
                                                      : item.isCarousel
                                                          ? 'ALBUM'
                                                          : 'PHOTO',
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 10,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        if (selected)
                                          Container(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primary
                                                .withValues(alpha: 0.35),
                                            child: const Center(
                                              child: Icon(
                                                Icons.check_circle,
                                                color: Colors.white,
                                                size: 36,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                            if (_selected != null)
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  border: Border(
                                    top: BorderSide(
                                      color: Theme.of(context).dividerColor,
                                    ),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (_selected!.caption.isNotEmpty)
                                      Text(
                                        _selected!.caption,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    const SizedBox(height: 8),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: FilledButton.icon(
                                            onPressed: _busy ? null : _importSelected,
                                            icon: const Icon(Icons.file_upload_outlined),
                                            label: const Text('Import as post'),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        OutlinedButton.icon(
                                          onPressed: _busy ? null : _shareSelected,
                                          icon: const Icon(Icons.share_outlined),
                                          label: const Text('Share'),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
    );
  }
}

class _NotConnected extends StatelessWidget {
  const _NotConnected({required this.onConnect});

  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.link_off, size: 48),
            const SizedBox(height: 12),
            const Text(
              'Instagram is not connected.',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text(
              'Connect your Instagram account first to import your own media.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: onConnect,
              child: const Text('Connect Instagram'),
            ),
          ],
        ),
      ),
    );
  }
}
