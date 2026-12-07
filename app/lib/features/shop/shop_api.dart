/// Shopping API client (Phase 5, Agent 5).
///
/// Talks to the backend's /products, /posts/:id/tags and /users/:id/shop
/// routes (backend/src/live-shop.js) with the same base URL and Bearer
/// token as [ApiClient]. No payment or checkout is involved — a product's
/// `link` is shown in the popup as an external URL.

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../api.dart';
import '../../models.dart';
import 'shop_models.dart';

class ShopApi {
  ShopApi(this._api);

  final ApiClient _api;

  Map<String, String> _headers({bool json = true}) {
    final headers = <String, String>{};
    if (json) headers['Content-Type'] = 'application/json';
    final token = _api.token;
    if (token.isNotEmpty) headers['Authorization'] = 'Bearer $token';
    return headers;
  }

  Uri _uri(String path) {
    final base = ApiClient.baseUrl.endsWith('/')
        ? ApiClient.baseUrl.substring(0, ApiClient.baseUrl.length - 1)
        : ApiClient.baseUrl;
    return Uri.parse('$base$path');
  }

  Never _throwFor(http.Response res) {
    var message = 'Request failed (${res.statusCode})';
    try {
      final body = jsonDecode(res.body);
      if (body is Map<String, dynamic>) {
        final m = body['message'] ?? body['error'];
        if (m is String && m.isNotEmpty) message = m;
      }
    } catch (_) {}
    throw ApiException(message, res.statusCode);
  }

  Map<String, dynamic> _decode(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) _throwFor(res);
    if (res.body.isEmpty) return <String, dynamic>{};
    final body = jsonDecode(res.body);
    return body is Map<String, dynamic> ? body : <String, dynamic>{'data': body};
  }

  Future<Product> createProduct({
    required String name,
    required double price,
    String currency = 'USD',
    String link = '',
    String imageUrl = '',
  }) async {
    final res = await _http.post(
      _uri('/products'),
      headers: _headers(),
      body: jsonEncode({
        'name': name,
        'price': price,
        'currency': currency,
        'link': link,
        'image_url': imageUrl,
      }),
    );
    return Product.fromJson(_decode(res));
  }

  Future<List<Product>> listProducts({String? userId}) async {
    final path = userId != null ? '/products?user_id=$userId' : '/products';
    final res = await _http.get(_uri(path), headers: _headers(json: false));
    final body = _decode(res);
    final raw = body['products'];
    if (raw is! List) return <Product>[];
    return raw.whereType<Map<String, dynamic>>().map(Product.fromJson).toList();
  }

  /// A user's shop: their products + their posts that have product tags.
  Future<({List<Product> products, List<Post> taggedPosts})> getShop(
    String userId,
  ) async {
    final res = await _http.get(_uri('/users/$userId/shop'), headers: _headers(json: false));
    final body = _decode(res);
    final productsRaw = body['products'];
    final products = productsRaw is List
        ? productsRaw.whereType<Map<String, dynamic>>().map(Product.fromJson).toList()
        : <Product>[];
    final postsRaw = body['tagged_posts'];
    final posts = postsRaw is List
        ? postsRaw.whereType<Map<String, dynamic>>().map(Post.fromJson).toList()
        : <Post>[];
    return (products: products, taggedPosts: posts);
  }

  /// Global shopping feed (GET /shop): latest products + latest posts
  /// that have product tags (each post embeds its tags + products).
  Future<({List<Product> products, List<Post> taggedPosts})> getShopFeed() async {
    final res = await _http.get(_uri('/shop'), headers: _headers(json: false));
    final body = _decode(res);
    final productsRaw = body['products'];
    final products = productsRaw is List
        ? productsRaw.whereType<Map<String, dynamic>>().map(Product.fromJson).toList()
        : <Product>[];
    final postsRaw = body['tagged_posts'];
    final posts = postsRaw is List
        ? postsRaw.whereType<Map<String, dynamic>>().map(Post.fromJson).toList()
        : <Post>[];
    return (products: products, taggedPosts: posts);
  }

  /// Tag a product on a post at normalised (x, y) — 0..1 from top-left.
  Future<ProductTag> tagProduct({
    required String postId,
    required String productId,
    required double x,
    required double y,
  }) async {
    final res = await _http.post(
      _uri('/posts/$postId/tags'),
      headers: _headers(),
      body: jsonEncode({'product_id': int.tryParse(productId) ?? productId, 'x': x, 'y': y}),
    );
    return ProductTag.fromJson(_decode(res));
  }

  Future<List<ProductTag>> getPostTags(String postId) async {
    final res = await _http.get(_uri('/posts/$postId/tags'), headers: _headers(json: false));
    final body = _decode(res);
    final raw = body['tags'];
    if (raw is! List) return <ProductTag>[];
    return raw.whereType<Map<String, dynamic>>().map(ProductTag.fromJson).toList();
  }

  final http.Client _http = http.Client();
}
