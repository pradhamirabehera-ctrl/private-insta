/// Shopping UI (Phase 5, Agent 5).
///
/// [ShopTabScreen] — the Shopping tab: the current user's products,
/// an Add Product form, their posts that have product tags, and the
/// global Shop feed (all tagged posts, from GET /shop). Tapping a
/// feed post opens its detail screen, where tag dots render.
/// [showProductPopup] — product details popup (name, price, link;
/// "Open link" opens the URL in the external browser).
/// [TaggedPostImage] — a post image with tappable tag dots; tapping a
/// dot opens the product popup. Used by [PostCard] (Feed + PostDetail)
/// once its tags are loaded with [ShopApi].

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api.dart';
import '../../models.dart';
import '../../screens/post_detail_screen.dart';
import 'shop_api.dart';
import 'shop_models.dart';

/// Product details popup: name, price, link. "Open link" opens the
/// product URL in the device's external browser (url_launcher); only
/// http(s) links are launched, anything else is shown as text only.
Future<void> showProductPopup(BuildContext context, Product product) async {
  final uri = Uri.tryParse(product.link);
  final canOpen = uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(product.name),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            product.priceLabel,
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          if (product.link.isNotEmpty) ...[
            const Text('Link', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            SelectableText(product.link),
          ] else
            const Text('No product link provided.'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        if (canOpen)
          FilledButton(
            onPressed: () async {
              // Re-parse here so the launched Uri is provably non-null
              // (the `canOpen` gate above only controls visibility).
              final linkUri = Uri.tryParse(product.link);
              final opened = linkUri != null &&
                  await launchUrl(linkUri, mode: LaunchMode.externalApplication);
              if (!opened && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Could not open the link.')),
                );
              }
            },
            child: const Text('Open link'),
          ),
      ],
    ),
  );
}

/// A post image with product-tag dots overlaid at their normalised (x, y).
/// Tapping a dot opens that product's popup.
class TaggedPostImage extends StatelessWidget {
  const TaggedPostImage({
    super.key,
    required this.api,
    required this.post,
    required this.tags,
  });

  final ApiClient api;
  final Post post;
  final List<ProductTag> tags;

  @override
  Widget build(BuildContext context) {
    final imageUrl = api.imageUrl(post.imageUrl);
    return LayoutBuilder(
      builder: (context, constraints) {
        return Stack(
          children: [
            if (imageUrl.isEmpty)
              Container(
                height: 300,
                color: Colors.grey.shade300,
              )
            else
              Image.network(
                imageUrl,
                width: double.infinity,
                height: 300,
                fit: BoxFit.cover,
              ),
            for (final tag in tags)
              Positioned(
                left: tag.x * constraints.maxWidth - 14,
                top: tag.y * 300 - 14,
                child: GestureDetector(
                  onTap: () => showProductPopup(context, tag.product),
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
              ),
          ],
        );
      },
    );
  }
}

class ShopTabScreen extends StatefulWidget {
  const ShopTabScreen({super.key, required this.api});

  final ApiClient api;

  @override
  State<ShopTabScreen> createState() => _ShopTabScreenState();
}

class _ShopTabScreenState extends State<ShopTabScreen> {
  late final ShopApi _shop;
  late Future<({List<Product> products, List<Post> taggedPosts})> _future;
  late Future<({List<Product> products, List<Post> taggedPosts})> _feedFuture;

  @override
  void initState() {
    super.initState();
    _shop = ShopApi(widget.api);
    _future = _load();
    _feedFuture = _shop.getShopFeed();
  }

  Future<({List<Product> products, List<Post> taggedPosts})> _load() async {
    final user = await widget.api.storedUser;
    if (user == null) return (products: <Product>[], taggedPosts: <Post>[]);
    return _shop.getShop(user.id);
  }

  Future<void> _refresh() async {
    setState(() {
      _future = _load();
      _feedFuture = _shop.getShopFeed();
    });
  }

  Future<void> _addProduct() async {
    final nameController = TextEditingController();
    final priceController = TextEditingController();
    final linkController = TextEditingController();
    final created = await showDialog<Product>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add a product'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            TextField(
              controller: priceController,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Price',
                hintText: '19.99',
              ),
            ),
            TextField(
              controller: linkController,
              decoration: const InputDecoration(
                labelText: 'Link (optional)',
                hintText: 'https://example.com/product',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final name = nameController.text.trim();
              final price =
                  double.tryParse(priceController.text.trim()) ?? -1;
              if (name.isEmpty || price < 0) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Enter a name and a price of 0 or more.'),
                  ),
                );
                return;
              }
              try {
                final product = await _shop.createProduct(
                  name: name,
                  price: price,
                  link: linkController.text.trim(),
                );
                if (context.mounted) Navigator.of(context).pop(product);
              } on ApiException catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(e.message)),
                  );
                }
              }
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
    if (created != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Added "${created.name}".')),
      );
      await _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Shop'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: _refresh,
          ),
        ],
      ),
      body: FutureBuilder<({List<Product> products, List<Post> taggedPosts})>(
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
                          : 'Could not load your shop.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton(onPressed: _refresh, child: const Text('Retry')),
                  ],
                ),
              ),
            );
          }
          final products = snapshot.data?.products ?? <Product>[];
          final taggedPosts = snapshot.data?.taggedPosts ?? <Post>[];
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                Text(
                  'My products',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                if (products.isEmpty)
                  const Card(
                    child: ListTile(
                      title: Text('No products yet'),
                      subtitle: Text(
                        'Add a product, then tag it on one of your posts.',
                      ),
                    ),
                  )
                else
                  for (final product in products)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.shopping_bag),
                        title: Text(product.name),
                        subtitle: Text(product.priceLabel),
                        trailing: product.link.isEmpty
                            ? null
                            : const Icon(Icons.link),
                        onTap: () => showProductPopup(context, product),
                      ),
                    ),
                const SizedBox(height: 16),
                Text(
                  'Tagged posts',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                if (taggedPosts.isEmpty)
                  const Text('No tagged posts yet.')
                else
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      crossAxisSpacing: 2,
                      mainAxisSpacing: 2,
                    ),
                    itemCount: taggedPosts.length,
                    itemBuilder: (context, index) {
                      final post = taggedPosts[index];
                      final url = widget.api.imageUrl(post.imageUrl);
                      return url.isEmpty
                          ? Container(color: Colors.grey.shade300)
                          : Image.network(url, fit: BoxFit.cover);
                    },
                  ),
                const SizedBox(height: 16),
                Text(
                  'Shop feed',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                const Text('Tagged posts from everyone.'),
                const SizedBox(height: 8),
                FutureBuilder<({List<Product> products, List<Post> taggedPosts})>(
                  future: _feedFuture,
                  builder: (context, feedSnapshot) {
                    if (feedSnapshot.connectionState ==
                        ConnectionState.waiting) {
                      return const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    if (feedSnapshot.hasError) {
                      return const Text('Could not load the shop feed.');
                    }
                    final feedPosts =
                        feedSnapshot.data?.taggedPosts ?? <Post>[];
                    if (feedPosts.isEmpty) {
                      return const Text('No tagged posts yet.');
                    }
                    return GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 2,
                        mainAxisSpacing: 2,
                      ),
                      itemCount: feedPosts.length,
                      itemBuilder: (context, index) {
                        final post = feedPosts[index];
                        final url = widget.api.imageUrl(post.imageUrl);
                        return GestureDetector(
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => PostDetailScreen(
                                api: widget.api,
                                post: post,
                              ),
                            ),
                          ),
                          child: url.isEmpty
                              ? Container(color: Colors.grey.shade300)
                              : Image.network(url, fit: BoxFit.cover),
                        );
                      },
                    );
                  },
                ),
              ],
            ),
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addProduct,
        icon: const Icon(Icons.add),
        label: const Text('Add product'),
      ),
    );
  }
}
