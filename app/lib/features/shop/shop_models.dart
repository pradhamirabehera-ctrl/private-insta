/// Shopping models (Phase 5, Agent 5).
///
/// Mirrors the backend's `products` / `product_tags` rows
/// (see backend/src/live-shop.js). A tag's (x, y) is normalised
/// (0..1) from the top-left of the post image.

double _asDouble(dynamic value, [double fallback = 0]) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? fallback;
  return fallback;
}

String _asString(dynamic value, [String fallback = '']) {
  if (value == null) return fallback;
  if (value is String) return value;
  return value.toString();
}

class Product {
  final String id;
  final String userId;
  final String name;
  final double price;
  final String currency;
  final String link;
  final String imageUrl;
  final String? createdAt;

  const Product({
    required this.id,
    required this.userId,
    required this.name,
    this.price = 0,
    this.currency = 'USD',
    this.link = '',
    this.imageUrl = '',
    this.createdAt,
  });

  factory Product.fromJson(Map<String, dynamic> json) {
    return Product(
      id: _asString(json['id'] ?? json['_id']),
      userId: _asString(json['userId'] ?? json['user_id']),
      name: _asString(json['name']),
      price: _asDouble(json['price']),
      currency: _asString(json['currency'], 'USD'),
      link: _asString(json['link']),
      imageUrl: _asString(json['imageUrl'] ?? json['image_url']),
      createdAt: json['createdAt'] as String? ?? json['created_at'] as String?,
    );
  }

  /// "USD 19.99" — no currency formatting library is used on purpose.
  String get priceLabel => '$currency ${price.toStringAsFixed(2)}';
}

class ProductTag {
  final String id;
  final String postId;
  final String productId;
  final double x;
  final double y;
  final Product product;

  const ProductTag({
    required this.id,
    required this.postId,
    required this.productId,
    required this.x,
    required this.y,
    required this.product,
  });

  factory ProductTag.fromJson(Map<String, dynamic> json) {
    final productJson = json['product'];
    return ProductTag(
      id: _asString(json['id'] ?? json['_id']),
      postId: _asString(json['postId'] ?? json['post_id']),
      productId: _asString(json['productId'] ?? json['product_id']),
      x: _asDouble(json['x'], 0.5),
      y: _asDouble(json['y'], 0.5),
      product: productJson is Map<String, dynamic>
          ? Product.fromJson(productJson)
          : Product(id: _asString(json['productId'] ?? json['product_id']), userId: '', name: 'Product'),
    );
  }
}
