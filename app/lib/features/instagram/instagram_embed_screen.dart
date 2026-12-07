/// Instagram Embed Post screen (Phase 3).
///
/// Paste a public Instagram post URL, fetch its embed HTML from our
/// backend (POST /instagram/embed, Meta oEmbed) and render it in a
/// WebView. The embed HTML contains Instagram's own script, so the
/// WebView runs JavaScript — the HTML itself comes from Meta's oEmbed
/// endpoint via our server, not from the pasted URL directly.
///
/// Embeds only work for public posts. Private, deleted or
/// non-existent posts are rejected by the server with a readable
/// error, shown below the URL field. "Open in Instagram" opens the
/// post in the external browser as a fallback.
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../api.dart';
import 'instagram_api.dart';

class InstagramEmbedScreen extends StatefulWidget {
  const InstagramEmbedScreen({super.key, required this.api});

  static const String routeName = '/instagram/embed';

  final ApiClient api;

  @override
  State<InstagramEmbedScreen> createState() => _InstagramEmbedScreenState();
}

class _InstagramEmbedScreenState extends State<InstagramEmbedScreen> {
  late final InstagramApi _instagram;
  final TextEditingController _urlController = TextEditingController();
  WebViewController? _webViewController;
  bool _loadingPreview = false;
  String? _error;
  String? _loadedUrl;

  @override
  void initState() {
    super.initState();
    _instagram = InstagramApi(widget.api);
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  bool _looksLikeInstagramUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.hasScheme) return false;
    final host = uri.host.toLowerCase();
    return host == 'instagram.com' || host == 'www.instagram.com';
  }

  Future<void> _preview() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      setState(() => _error = 'Paste an Instagram post link first.');
      return;
    }
    if (!_looksLikeInstagramUrl(url)) {
      setState(() => _error = 'That doesn\u2019t look like an instagram.com post link.');
      return;
    }
    setState(() {
      _loadingPreview = true;
      _error = null;
    });
    try {
      final embed = await _instagram.getEmbed(url);
      if (embed.html.isEmpty) {
        throw ApiException('Instagram returned an empty embed for this post.');
      }
      final controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..loadHtmlString(embed.html);
      if (!mounted) return;
      setState(() {
        _webViewController = controller;
        _loadedUrl = url;
        _loadingPreview = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loadingPreview = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not load this embed. The post may be private or removed.';
        _loadingPreview = false;
      });
    }
  }

  Future<void> _openInInstagram() async {
    final url = _loadedUrl ?? _urlController.text.trim();
    if (url.isEmpty) return;
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open Instagram.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _webViewController;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Embed Instagram post'),
        actions: [
          if (_loadedUrl != null)
            IconButton(
              icon: const Icon(Icons.open_in_new),
              tooltip: 'Open in Instagram',
              onPressed: _openInInstagram,
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _urlController,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.go,
                  onSubmitted: (_) => _preview(),
                  decoration: const InputDecoration(
                    labelText: 'Public Instagram post URL',
                    hintText: 'https://www.instagram.com/p/...',
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.link),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Embeds only work for public posts. Private, deleted or '
                  'age-restricted posts can\u2019t be embedded.',
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _loadingPreview ? null : _preview,
                    child: _loadingPreview
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Preview'),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ],
              ],
            ),
          ),
          if (controller != null)
            Expanded(child: WebViewWidget(controller: controller)),
        ],
      ),
    );
  }
}
