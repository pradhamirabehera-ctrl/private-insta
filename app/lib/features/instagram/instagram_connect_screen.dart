/// Instagram Connect screen (Phase 1: OAuth).
///
/// Shows the connection status from GET /instagram/me, lets the user
/// connect via the official Instagram OAuth flow (opened in the
/// external browser / Custom Tab — never a WebView, so the Instagram
/// password is only ever typed on Instagram's own page), disconnect
/// with a confirm dialog, and re-check status manually (the fallback
/// if the `privateinsta://instagram-connected` deep link is missed).
///
/// Only Business or Creator Instagram accounts can connect through
/// the official Instagram API — personal accounts cannot. That is
/// stated in the UI copy below, because it is the most common reason
/// a connect attempt fails.
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api.dart';
import 'instagram_api.dart';
import 'instagram_deep_link.dart';
import 'instagram_embed_screen.dart';
import 'instagram_media_screen.dart';
import 'instagram_models.dart';

class InstagramConnectScreen extends StatefulWidget {
  const InstagramConnectScreen({super.key, required this.api});

  static const String routeName = '/instagram/connect';

  final ApiClient api;

  @override
  State<InstagramConnectScreen> createState() => _InstagramConnectScreenState();
}

class _InstagramConnectScreenState extends State<InstagramConnectScreen> {
  late final InstagramApi _instagram;
  InstagramConnection? _status;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _instagram = InstagramApi(widget.api);
    InstagramDeepLink.latestLink.addListener(_onDeepLink);
    // A link may already have arrived (cold start) before this screen
    // opened; consume it after the first frame. Calling _onDeepLink()
    // directly here would crash on the error branch: it shows a
    // SnackBar via ScaffoldMessenger.of(context), which cannot be used
    // before initState() completes.
    WidgetsBinding.instance.addPostFrameCallback((_) => _onDeepLink());
    _loadStatus();
  }

  @override
  void dispose() {
    InstagramDeepLink.latestLink.removeListener(_onDeepLink);
    super.dispose();
  }

  void _onDeepLink() {
    final uri = InstagramDeepLink.latestLink.value;
    if (uri == null) return;
    // Consume the link so it is not handled twice.
    InstagramDeepLink.latestLink.value = null;
    if (!mounted) return;
    final status = uri.queryParameters['status'];
    if (status == 'ok') {
      _loadStatus(showSuccess: true);
    } else {
      final message = uri.queryParameters['message'];
      setState(() {
        _error = message != null && message.isNotEmpty
            ? 'Instagram connection failed: $message'
            : 'Instagram connection failed. Please try again.';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_error!)),
      );
    }
  }

  Future<void> _loadStatus({bool showSuccess = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final status = await _instagram.getStatus();
      if (!mounted) return;
      setState(() {
        _status = status;
        _loading = false;
        if (status.needsReconnect) {
          _error =
              'Your Instagram connection needs attention — the access token expired or the permission was revoked. Please reconnect.';
        }
      });
      if (showSuccess && status.connected) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Instagram connected as @${status.username ?? ''}')),
        );
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not reach the server. Check your connection and try again.';
        _loading = false;
      });
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  /// Start the official OAuth flow: fetch the authorisation URL from
  /// our backend and open it in the external browser / Custom Tab.
  Future<void> _connect() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final url = await _instagram.getStartUrl();
      final uri = Uri.parse(url);
      final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (!launched && mounted) {
        _showError('Could not open Instagram. Please try again.');
      }
      // The user returns via the privateinsta://instagram-connected
      // deep link; if that is missed, the "I've connected" button
      // below re-checks the status.
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not start Instagram login. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Disconnect Instagram?'),
        content: const Text(
          'Your Instagram account will be unlinked and its access token '
          'deleted from our server. Your Private Insta posts are not affected.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep connected'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (confirm != true || _busy) return;
    setState(() => _busy = true);
    try {
      await _instagram.disconnect();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Instagram disconnected.')),
      );
      await _loadStatus();
    } on ApiException catch (e) {
      _showError(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openInstagramProfile() async {
    final username = _status?.username;
    if (username == null || username.isEmpty) return;
    final uri = Uri.parse('https://www.instagram.com/$username/');
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched) _showError('Could not open Instagram.');
  }

  void _openMedia() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => InstagramMediaScreen(api: widget.api)),
    );
  }

  void _openEmbed() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => InstagramEmbedScreen(api: widget.api)),
    );
  }

  String _formatDateTime(DateTime? value) {
    if (value == null) return '—';
    final d = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.day}/${d.month}/${d.year} ${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final connected = status?.connected == true;
    return Scaffold(
      appBar: AppBar(title: const Text('Connect Instagram')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_error != null)
                  Card(
                    color: Theme.of(context).colorScheme.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.error_outline),
                          const SizedBox(width: 8),
                          Expanded(child: Text(_error!)),
                        ],
                      ),
                    ),
                  ),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              radius: 24,
                              child: Text(
                                connected && (status!.username?.isNotEmpty ?? false)
                                    ? status.username![0].toUpperCase()
                                    : '?',
                                style: const TextStyle(fontSize: 22),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    connected
                                        ? '@${status!.username ?? ''}'
                                        : 'Not connected',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(fontWeight: FontWeight.bold),
                                  ),
                                  Text(
                                    connected
                                        ? (status!.accountType ?? 'Instagram account')
                                        : 'Connect your Instagram account',
                                    style: Theme.of(context).textTheme.bodyMedium,
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              connected ? Icons.check_circle : Icons.link_off,
                              color: connected
                                  ? Colors.green
                                  : Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                        if (connected) ...[
                          const SizedBox(height: 12),
                          const Divider(height: 1),
                          const SizedBox(height: 12),
                          _InfoRow(
                            label: 'Last synced',
                            value: _formatDateTime(status!.lastSyncedAt),
                          ),
                          _InfoRow(
                            label: 'Token expires',
                            value: _formatDateTime(status.expiresAt),
                          ),
                          if (status.expiresSoon)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                'Your Instagram token expires soon. Reconnect to keep importing media.',
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                if (!connected || (status?.needsReconnect ?? false))
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _connect,
                      icon: const Icon(Icons.camera_alt_outlined),
                      label: Text(
                        (status?.needsReconnect ?? false)
                            ? 'Reconnect Instagram'
                            : 'Connect Instagram',
                      ),
                    ),
                  ),
                if (!connected) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: _busy ? null : () => _loadStatus(),
                      child: const Text('I\u2019ve connected — check status'),
                    ),
                  ),
                ],
                if (connected) ...[
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _openInstagramProfile,
                      icon: const Icon(Icons.open_in_new),
                      label: const Text('Open Instagram Profile'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : _disconnect,
                      icon: const Icon(Icons.link_off),
                      label: const Text('Disconnect'),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                const Text(
                  'Only Business or Creator Instagram accounts can connect through the official Instagram API. '
                  'Personal accounts can\u2019t be connected — switch to a free Creator account in Instagram settings first. '
                  'You sign in on Instagram\u2019s own page; Private Insta never sees or stores your Instagram password.',
                ),
                const SizedBox(height: 24),
                Text('Instagram', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                ListTile(
                  leading: const Icon(Icons.photo_library_outlined),
                  title: const Text('Import my Instagram media'),
                  subtitle: const Text('Pick your own photos and videos to post here'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _openMedia,
                ),
                ListTile(
                  leading: const Icon(Icons.link),
                  title: const Text('Embed a public Instagram post'),
                  subtitle: const Text('Paste a post link to preview it here'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _openEmbed,
                ),
              ],
            ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodyMedium),
          Text(value, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ),
    );
  }
}
