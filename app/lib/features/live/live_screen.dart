/// Live streaming screens (Phase 5, Agent 5).
///
/// [LiveListScreen] — currently live streams + a Go Live button.
/// [LiveRoomScreen] — viewer count, live comments (polled every 5s; the
/// server will emit Socket.io `live_comment` once Socket.io is added),
/// and End Live for the broadcaster.
///
/// LOCAL-PREVIEW NOTE: there is no Agora / WebRTC video in this build.
/// The room shows a placeholder stage with the stream title, host and
/// viewer count, and a banner explaining that real video broadcast needs
/// Agora credentials (AGORA_APP_ID / AGORA_APP_CERTIFICATE) on the server.
/// Viewer count and comments are real and work against the local backend.
/// In Agora mode the server issues a short-lived RTC token (see
/// [LiveApi.getToken] / `POST /live/start`); the room shows a status note
/// for it, but no Agora video SDK is bundled yet to consume it.

import 'dart:async';

import 'package:flutter/material.dart';

import '../../api.dart';
import 'live_api.dart';
import 'live_models.dart';

class LiveListScreen extends StatefulWidget {
  const LiveListScreen({super.key, required this.api});

  final ApiClient api;

  @override
  State<LiveListScreen> createState() => _LiveListScreenState();
}

class _LiveListScreenState extends State<LiveListScreen> {
  late final LiveApi _live;
  late Future<({List<LiveStream> streams, String mode})> _future;

  @override
  void initState() {
    super.initState();
    _live = LiveApi(widget.api);
    _future = _live.listLive();
  }

  Future<void> _refresh() async {
    setState(() => _future = _live.listLive());
  }

  Future<void> _goLive() async {
    final titleController = TextEditingController(text: 'Live');
    final title = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Go live'),
        content: TextField(
          controller: titleController,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Stream title',
            hintText: 'What are you streaming?',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(titleController.text.trim()),
            child: const Text('Go live'),
          ),
        ],
      ),
    );
    if (title == null || title.isEmpty || !mounted) return;
    try {
      final result = await _live.startLive(title);
      if (!mounted) return;
      if (result.agoraNote.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(result.agoraNote)),
        );
      }
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => LiveRoomScreen(
            api: widget.api,
            stream: result.stream,
            isBroadcaster: true,
            token: result.token,
          ),
        ),
      );
      await _refresh();
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Live'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: _refresh,
          ),
        ],
      ),
      body: FutureBuilder<({List<LiveStream> streams, String mode})>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      snapshot.error is ApiException
                          ? (snapshot.error as ApiException).message
                          : 'Could not load live streams.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton(onPressed: _refresh, child: const Text('Retry')),
                  ],
                ),
              ),
            );
          }
          final streams = snapshot.data?.streams ?? <LiveStream>[];
          final mode = snapshot.data?.mode ?? 'local';
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              children: [
                if (mode == 'local')
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Card(
                      child: ListTile(
                        leading: Icon(Icons.info_outline),
                        title: Text('Local preview mode'),
                        subtitle: Text(
                          'Viewer count and comments work. Real video '
                          'broadcast needs Agora credentials on the server '
                          '(AGORA_APP_ID / AGORA_APP_CERTIFICATE).',
                        ),
                      ),
                    ),
                  ),
                if (streams.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: Text('Nobody is live right now.')),
                  )
                else
                  for (final stream in streams)
                    ListTile(
                      leading: const CircleAvatar(
                        backgroundColor: Colors.red,
                        child: Icon(Icons.live_tv, color: Colors.white, size: 20),
                      ),
                      title: Text(stream.title),
                      subtitle: Text(
                        '@${stream.username} • ${stream.viewerCount} watching',
                      ),
                      trailing: const Chip(
                        label: Text('LIVE'),
                        backgroundColor: Colors.red,
                        labelStyle: TextStyle(color: Colors.white),
                      ),
                      onTap: () async {
                        await Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => LiveRoomScreen(
                              api: widget.api,
                              stream: stream,
                              isBroadcaster: false,
                            ),
                          ),
                        );
                        await _refresh();
                      },
                    ),
              ],
            ),
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _goLive,
        icon: const Icon(Icons.videocam),
        label: const Text('Go live'),
      ),
    );
  }
}

class LiveRoomScreen extends StatefulWidget {
  const LiveRoomScreen({
    super.key,
    required this.api,
    required this.stream,
    required this.isBroadcaster,
    this.token = '',
  });

  final ApiClient api;
  final LiveStream stream;
  final bool isBroadcaster;

  /// Agora RTC token for this stream's channel. Non-empty only in Agora
  /// mode (server has AGORA_APP_ID / AGORA_APP_CERTIFICATE); empty in
  /// local-preview mode. No video SDK consumes it yet — it is shown as
  /// a status note and is ready for an Agora client to use.
  final String token;

  @override
  State<LiveRoomScreen> createState() => _LiveRoomScreenState();
}

class _LiveRoomScreenState extends State<LiveRoomScreen> {
  late final LiveApi _live;
  late LiveStream _stream;
  late String _token;
  final _commentController = TextEditingController();
  final _comments = <LiveComment>[];
  Timer? _pollTimer;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _live = LiveApi(widget.api);
    _stream = widget.stream;
    _token = widget.token;
    if (!widget.isBroadcaster) {
      // Register as a viewer (best-effort; a failure must not block entry).
      _live.joinLive(_stream.id).then((count) {
        if (mounted) setState(() => _stream = _streamFromCount(count));
      }).catchError((_) {});
      // Agora mode: fetch a subscriber token for this channel.
      // 503 in local-preview mode — ignored, the room still works.
      if (_token.isEmpty) {
        _live.getToken(_stream.id).then((t) {
          if (mounted && t.token.isNotEmpty) setState(() => _token = t.token);
        }).catchError((_) {});
      }
    }
    _poll();
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) => _poll());
  }

  LiveStream _streamFromCount(int viewerCount) => LiveStream(
        id: _stream.id,
        userId: _stream.userId,
        username: _stream.username,
        title: _stream.title,
        status: _stream.status,
        channelName: _stream.channelName,
        viewerCount: viewerCount,
        startedAt: _stream.startedAt,
        endedAt: _stream.endedAt,
      );

  Future<void> _poll() async {
    try {
      final results = await Future.wait([
        _live.getStream(_stream.id),
        _live.getComments(_stream.id),
      ]);
      if (!mounted) return;
      setState(() {
        _stream = results[0] as LiveStream;
        _comments
          ..clear()
          ..addAll(results[1] as List<LiveComment>);
      });
      if (!_stream.isLive) {
        _pollTimer?.cancel();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('This stream has ended.')),
          );
        }
      }
    } catch (_) {
      // Polling failure: keep the last good state; the next tick retries.
    }
  }

  Future<void> _sendComment() async {
    final text = _commentController.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final comment = await _live.postComment(_stream.id, text);
      _commentController.clear();
      setState(() => _comments.add(comment));
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message)),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _endLive() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('End stream?'),
        content: const Text('Viewers will be notified the stream has ended.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('End stream'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await _live.endLive(_stream.id);
      if (mounted) Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message)),
        );
      }
    }
  }

  /// Best-effort leave; never awaited (called from dispose).
  Future<void> _leaveQuietly() async {
    try {
      await _live.leaveLive(_stream.id);
    } catch (_) {
      // Leaving is best-effort — a failure must not crash dispose.
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _commentController.dispose();
    if (!widget.isBroadcaster) _leaveQuietly();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_stream.title),
        actions: [
          Chip(
            avatar: const Icon(Icons.visibility, size: 16),
            label: Text('${_stream.viewerCount}'),
          ),
          const SizedBox(width: 8),
          if (widget.isBroadcaster)
            IconButton(
              icon: const Icon(Icons.stop_circle_outlined),
              tooltip: 'End stream',
              onPressed: _endLive,
            ),
        ],
      ),
      body: Column(
        children: [
          // Video stage placeholder — replaced by an Agora/WebRTC video
          // view (9:16 vertical) once Agora credentials are configured
          // on the server. Fixed height so the comments list below fits.
          SizedBox(
            height: 280,
            width: double.infinity,
            child: Container(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.live_tv, size: 48),
                    const SizedBox(height: 8),
                    const Chip(
                      label: Text('LIVE'),
                      backgroundColor: Colors.red,
                      labelStyle: TextStyle(color: Colors.white),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '@${_stream.username}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        _token.isNotEmpty
                            ? 'Agora mode — RTC token issued for channel '
                                '${_stream.channelName}. Video needs an '
                                'Agora client; viewer count and comments '
                                'below are live.'
                            : 'Local preview — video broadcast needs Agora. '
                                'Viewer count and comments below are live.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: _comments.isEmpty
                ? const Center(child: Text('No comments yet. Say hello!'))
                : ListView.builder(
                    itemCount: _comments.length,
                    itemBuilder: (context, index) {
                      final c = _comments[index];
                      return ListTile(
                        dense: true,
                        title: Text(
                          '@${c.username}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(c.text),
                      );
                    },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _commentController,
                    decoration: const InputDecoration(
                      hintText: 'Add a comment…',
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _sendComment(),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon: _sending
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send),
                  tooltip: 'Send comment',
                  onPressed: _sendComment,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
