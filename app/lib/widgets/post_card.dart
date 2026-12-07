import 'package:flutter/material.dart';

import '../api.dart';
import '../features/shop/shop_models.dart';
import '../features/shop/shop_screen.dart';
import '../models.dart';

/// A single post in the feed: author header, image, like/comment row,
/// caption. Tapping the image or comment button calls [onTap]; tapping
/// the author header calls [onAuthorTap] (opens their profile).
///
/// When [tags] is non-empty (loaded by the Feed / PostDetail screens
/// via [ShopApi]), the image renders as a [TaggedPostImage]: tag dots
/// at their (x, y) positions, and tapping a dot opens the product
/// popup instead of [onTap] (the dot's own tap wins the gesture arena).
class PostCard extends StatelessWidget {
  const PostCard({
    super.key,
    required this.api,
    required this.post,
    required this.onTap,
    this.onLikeChanged,
    this.onAuthorTap,
    this.tags = const <ProductTag>[],
  });

  final ApiClient api;
  final Post post;
  final VoidCallback onTap;
  final ValueChanged<Post>? onLikeChanged;
  final VoidCallback? onAuthorTap;

  /// Product tags on this post (empty = no tag dots). Loaded lazily
  /// by the owning screen so the feed does not pay for them up front.
  final List<ProductTag> tags;

  Future<void> _toggleLike(BuildContext context) async {
    try {
      final result = await api.toggleLike(post.id);
      final updated = post.copyWith(
        likedByMe: result.liked,
        // Server count wins when present; otherwise adjust locally.
        likesCount: result.likesCount > 0
            ? result.likesCount
            : post.likesCount + (result.liked ? 1 : -1),
      );
      onLikeChanged?.call(updated);
    } on ApiException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final imageUrl = api.imageUrl(post.imageUrl);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: onAuthorTap,
            child: ListTile(
              leading: CircleAvatar(
                backgroundImage: post.authorAvatarUrl != null && post.authorAvatarUrl!.isNotEmpty
                    ? NetworkImage(api.imageUrl(post.authorAvatarUrl))
                    : null,
                child: post.authorAvatarUrl == null || post.authorAvatarUrl!.isEmpty
                    ? Text(post.username.isNotEmpty ? post.username[0].toUpperCase() : '?')
                    : null,
              ),
              title: Text(post.username, style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: post.createdAt != null
                  ? Text(post.createdAt!.toLocal().toString().split('.').first)
                  : null,
            ),
          ),
          if (imageUrl.isNotEmpty)
            GestureDetector(
              onTap: onTap,
              child: tags.isEmpty
                  ? Image.network(
                      imageUrl,
                      width: double.infinity,
                      fit: BoxFit.cover,
                      loadingBuilder: (context, child, progress) => progress == null
                          ? child
                          : const SizedBox(
                              height: 200,
                              child: Center(child: CircularProgressIndicator())),
                      errorBuilder: (context, error, stackTrace) => const SizedBox(
                        height: 200,
                        child: Center(child: Icon(Icons.broken_image, size: 48)),
                      ),
                    )
                  : TaggedPostImage(api: api, post: post, tags: tags),
            ),
          Row(
            children: [
              IconButton(
                icon: Icon(
                  post.likedByMe ? Icons.favorite : Icons.favorite_border,
                  color: post.likedByMe ? Colors.red : null,
                ),
                onPressed: () => _toggleLike(context),
              ),
              Text('${post.likesCount}'),
              const SizedBox(width: 8),
              IconButton(
                icon: const Icon(Icons.comment_outlined),
                onPressed: onTap,
              ),
              Text('${post.commentsCount}'),
            ],
          ),
          if (post.caption.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: RichText(
                text: TextSpan(
                  style: DefaultTextStyle.of(context).style,
                  children: [
                    TextSpan(
                      text: '${post.username} ',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    TextSpan(text: post.caption),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
