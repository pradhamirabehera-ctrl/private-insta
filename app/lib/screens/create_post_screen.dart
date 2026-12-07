import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import '../api.dart';
import '../features/filters/filter_preview_screen.dart';
import '../features/shop/shop_api.dart';
import '../features/shop/shop_models.dart';

class CreatePostScreen extends StatefulWidget {
  const CreatePostScreen({super.key, required this.api, this.onPosted});

  final ApiClient api;
  final VoidCallback? onPosted;

  @override
  State<CreatePostScreen> createState() => _CreatePostScreenState();
}

class _CreatePostScreenState extends State<CreatePostScreen> {
  final _captionController = TextEditingController();
  final _picker = ImagePicker();

  XFile? _image;
  bool _isUploading = false;
  String? _error;

  /// Phase 5 — product tags placed on the image before sharing.
  /// Each entry is (product, x, y) with x/y normalised 0..1 from the
  /// top-left of the preview; tags are POSTed to /posts/:id/tags after
  /// the post itself is created.
  bool _tagMode = false;
  final List<({Product product, double x, double y})> _pendingTags = [];
  List<Product>? _myProducts;

  @override
  void dispose() {
    _captionController.dispose();
    super.dispose();
  }

  /// Load the user's own products for the tag picker (once, lazily).
  Future<List<Product>> _loadMyProducts() async {
    if (_myProducts != null) return _myProducts!;
    final user = await widget.api.storedUser;
    final products = user == null
        ? <Product>[]
        : await ShopApi(widget.api).listProducts(userId: user.id);
    _myProducts = products;
    return products;
  }

  /// Tap-to-place: pick a product for the tapped (x, y) on the image.
  Future<void> _placeTagAt(double x, double y) async {
    final products = await _loadMyProducts().catchError((_) => <Product>[]);
    if (!mounted) return;
    if (products.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No products yet — add one from the Shop tab first.'),
        ),
      );
      return;
    }
    final product = await showDialog<Product>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Tag a product'),
        children: [
          for (final p in products)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(p),
              child: ListTile(
                title: Text(p.name),
                subtitle: Text(p.priceLabel),
              ),
            ),
        ],
      ),
    );
    if (product == null || !mounted) return;
    setState(() => _pendingTags.add((product: product, x: x, y: y)));
  }

  /// The image preview: in tag mode, taps place a tag and pending tags
  /// render as dots at their normalised positions.
  Widget _buildImagePreview() {
    final image = ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.file(
        File(_image!.path),
        width: double.infinity,
        height: 300,
        fit: BoxFit.cover,
      ),
    );
    if (!_tagMode) return image;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          onTapDown: (details) {
            final x = (details.localPosition.dx / width).clamp(0.0, 1.0);
            final y = (details.localPosition.dy / 300).clamp(0.0, 1.0);
            _placeTagAt(x, y);
          },
          child: Stack(
            children: [
              image,
              for (final tag in _pendingTags)
                Positioned(
                  left: tag.x * width - 14,
                  top: tag.y * 300 - 14,
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                    child: const Icon(
                      Icons.shopping_bag,
                      size: 14,
                      color: Colors.white,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _pick(ImageSource source) async {
    try {
      final image = await _picker.pickImage(source: source, maxWidth: 2048, imageQuality: 85);
      if (image != null) setState(() => _image = image);
    } catch (e) {
      setState(() => _error = 'Could not pick an image: $e');
    }
  }

  Future<void> _openFilters() async {
    if (_image == null) return;
    final url = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => FilterPreviewScreen(api: widget.api, initialImage: _image),
      ),
    );
    if (url == null || url.isEmpty || !mounted) return;
    // The filter screen exported the image to the server; fetch it back
    // to a temp file so POST /posts can upload it as a file.
    setState(() => _isUploading = true);
    try {
      final res = await http.get(Uri.parse(widget.api.imageUrl(url)));
      if (res.statusCode != 200) throw Exception('download failed (${res.statusCode})');
      final tmp = File(
        '${Directory.systemTemp.path}/filtered-${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
      await tmp.writeAsBytes(res.bodyBytes);
      if (!mounted) return;
      setState(() => _image = XFile(tmp.path));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Filtered image applied.')),
      );
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not apply filtered image: $e');
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  Future<void> _upload() async {
    if (_image == null) {
      setState(() => _error = 'Choose an image first.');
      return;
    }
    setState(() {
      _isUploading = true;
      _error = null;
    });
    try {
      final post = await widget.api.createPost(
        image: File(_image!.path),
        caption: _captionController.text.trim(),
      );
      // Apply any product tags placed on the image (best-effort: the
      // post itself is already shared, so a failed tag must not
      // report the whole upload as failed).
      var tagged = 0;
      if (_pendingTags.isNotEmpty) {
        final shop = ShopApi(widget.api);
        for (final tag in _pendingTags) {
          try {
            await shop.tagProduct(
              postId: post.id,
              productId: tag.product.id,
              x: tag.x,
              y: tag.y,
            );
            tagged++;
          } catch (_) {
            // Keep going with the remaining tags.
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _image = null;
        _captionController.clear();
        _pendingTags.clear();
        _tagMode = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tagged > 0
                ? 'Post uploaded with $tagged product tag${tagged == 1 ? '' : 's'}!'
                : 'Post uploaded!',
          ),
        ),
      );
      widget.onPosted?.call();
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = 'Upload failed: $e');
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('New post')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_image != null)
              _buildImagePreview()
            else
              Container(
                height: 200,
                decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).colorScheme.outline),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Center(child: Text('No image selected')),
              ),
            if (_image != null) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.tune),
                      label: const Text('Filters'),
                      onPressed: _isUploading ? null : _openFilters,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: Icon(
                        _tagMode
                            ? Icons.shopping_bag
                            : Icons.shopping_bag_outlined,
                      ),
                      label: Text(_tagMode ? 'Tagging…' : 'Tag products'),
                      onPressed: _isUploading
                          ? null
                          : () => setState(() => _tagMode = !_tagMode),
                    ),
                  ),
                ],
              ),
              if (_tagMode)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'Tap the image to place a tag, then pick a product.',
                    style: TextStyle(fontStyle: FontStyle.italic),
                  ),
                ),
              if (_pendingTags.isNotEmpty) ...[
                const SizedBox(height: 8),
                for (var i = 0; i < _pendingTags.length; i++)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.shopping_bag, size: 20),
                    title: Text(_pendingTags[i].product.name),
                    subtitle: Text(
                      '${_pendingTags[i].product.priceLabel} • '
                      '(${_pendingTags[i].x.toStringAsFixed(2)}, '
                      '${_pendingTags[i].y.toStringAsFixed(2)})',
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.close),
                      tooltip: 'Remove tag',
                      onPressed: _isUploading
                          ? null
                          : () => setState(() => _pendingTags.removeAt(i)),
                    ),
                  ),
              ],
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.photo_library),
                    label: const Text('Gallery'),
                    onPressed: _isUploading ? null : () => _pick(ImageSource.gallery),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.camera_alt),
                    label: const Text('Camera'),
                    onPressed: _isUploading ? null : () => _pick(ImageSource.camera),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _captionController,
              maxLines: 4,
              maxLength: 500,
              decoration: const InputDecoration(
                labelText: 'Caption',
                hintText: 'Write a caption…',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _isUploading ? null : _upload,
              child: _isUploading
                  ? const SizedBox(
                      height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Share'),
            ),
          ],
        ),
      ),
    );
  }
}
