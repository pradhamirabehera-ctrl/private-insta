import 'package:flutter/material.dart';

import '../api.dart';
import '../features/shop/shop_api.dart';
import '../features/shop/shop_models.dart';
import '../models.dart';
import '../widgets/post_card.dart';
import 'profile_screen.dart';

class PostDetailScreen extends StatefulWidget {
  const PostDetailScreen({super.key, required this.api, required this.post});

  final ApiClient api;
  final Post post;

  @override
  State<PostDetailScreen> createState() => _PostDetailScreenState();
}

class _PostDetailScreenState extends State<PostDetailScreen> {
  final _commentController = TextEditingController();
  late Post _post;
  late Future<List<Comment>> _commentsFuture;
  bool _isSending = false;

  /// Product tags on this post (Phase 5), loaded best-effort so the
  /// detail screen renders tag dots + product popups when present.
  List<ProductTag> _tags = const <ProductTag>[];

  @override
  void initState() {
    super.initState();
    _post = widget.post;
    _commentsFuture = widget.api.getComments(_post.id);
    _loadTags();
  }

  Future<void> _loadTags() async {
    try {
      final tags = await ShopApi(widget.api).getPostTags(_post.id);
      if (mounted) setState(() => _tags = tags);
    } catch (_) {
      // No tags (or offline) — the post renders without tag dots.
    }
  }

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  Future<void> _addComment() async {
    final text = _commentController.text.trim();
    if (text.isEmpty) return;
    setState(() => _isSending = true);
    try {
      final comment = await widget.api.addComment(postId: _post.id, text: text);
      _commentController.clear();
      if (!mounted) return;
      setState(() {
        _post = _post.copyWith(commentsCount: _post.commentsCount + 1);
        _commentsFuture = _commentsFuture.then((list) => [...list, comment]);
      });
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_post.username)),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PostCard(
                    api: widget.api,
                    post: _post,
                    tags: _tags,
                    onTap: () {},
                    onAuthorTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => ProfileScreen(api: widget.api, userId: _post.userId),
                      ),
                    ),
                    onLikeChanged: (updated) => setState(() => _post = updated),
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Text('Comments', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                  FutureBuilder<List<Comment>>(
                    future: _commentsFuture,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(child: CircularProgressIndicator()),
                        );
                      }
                      if (snapshot.hasError) {
                        return Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            snapshot.error is ApiException
                                ? (snapshot.error as ApiException).message
                                : 'Could not load comments.',
                          ),
                        );
                      }
                      final comments = snapshot.data ?? <Comment>[];
                      if (comments.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('No comments yet.'),
                        );
                      }
                      return ListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: comments.length,
                        itemBuilder: (context, index) {
                          final comment = comments[index];
                          return ListTile(
                            leading: CircleAvatar(
                              child: Text(
                                comment.username.isNotEmpty
                                    ? comment.username[0].toUpperCase()
                                    : '?',
                              ),
                            ),
                            title: RichText(
                              text: TextSpan(
                                style: DefaultTextStyle.of(context).style,
                                children: [
                                  TextSpan(
                                    text: '${comment.username} ',
                                    style: const TextStyle(fontWeight: FontWeight.bold),
                                  ),
                                  TextSpan(text: comment.text),
                                ],
                              ),
                            ),
                            subtitle: comment.createdAt != null
                                ? Text(comment.createdAt!.toLocal().toString().split('.').first)
                                : null,
                          );
                        },
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _commentController,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _addComment(),
                      decoration: const InputDecoration(
                        hintText: 'Add a comment…',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: _isSending
                        ? const SizedBox(
                            height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.send),
                    onPressed: _isSending ? null : _addComment,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
