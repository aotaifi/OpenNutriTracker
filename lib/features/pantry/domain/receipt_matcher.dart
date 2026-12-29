import 'package:equatable/equatable.dart';
import 'package:opennutritracker/features/pantry/data/pantry_store.dart';
import 'package:opennutritracker/features/pantry/domain/pantry_inventory.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/package_size.dart';

/// A product a receipt line may stand for. [key] is what the pantry
/// counts by: a barcode, `aldi:<id>`, or `bon:<name>` for a name only.
class ProductMatch extends Equatable {
  final String key;
  final PantryProduct product;

  const ProductMatch(this.key, this.product);

  /// Keeps the receipt name; repeated purchases still add up.
  factory ProductMatch.named(String name) {
    final size = PackageSize.tryParseFromName(name);
    return ProductMatch(
      'bon:${slug(name)}',
      PantryProduct(
        name: name,
        packGrams: size == null || size.dimension == QuantityDimension.piece
            ? null
            : size.baseAmount,
      ),
    );
  }

  /// "Haferfl. Zart 500g" → "haferfl_zart_500g": what the sheet accepts as
  /// a code, and still readable without the product name.
  static String slug(String name) {
    final s = ReceiptMatcher.normalize(name)
        .replaceAll('ä', 'ae')
        .replaceAll('ö', 'oe')
        .replaceAll('ü', 'ue')
        .replaceAll('ß', 'ss')
        .replaceAll(RegExp(r'[^a-z0-9 ]'), '')
        .trim()
        .replaceAll(RegExp(r' +'), '_');
    return s.length > 60 ? s.substring(0, 60) : s;
  }

  Map<String, dynamic> toJson() => {'key': key, ...product.toJson()};

  static ProductMatch? fromJson(Map<String, dynamic> json) {
    final key = json['key'];
    return key is String
        ? ProductMatch(key, PantryProduct.fromJson(json))
        : null;
  }

  @override
  List<Object?> get props => [key, product];
}

/// Searches products by name (food database, store assortment).
typedef ProductSearch =
    Future<List<ProductMatch>> Function(String query, String store);

/// Finds the product behind an abbreviated receipt name
/// ("HAFERFL.ZART 500G"): first what the user confirmed before for that
/// store, then the best fuzzy search hit.
class ReceiptMatcher {
  /// More than half of the receipt's words must match.
  static const minScore = 0.5;

  final PantryStore _store;
  final ProductSearch _search;

  ReceiptMatcher(this._store, this._search);

  Future<ProductMatch?> match(String store, String receiptName) async {
    final learned = _store.learned(store, normalize(receiptName));
    if (learned != null) return learned;
    final query = searchQuery(receiptName);
    if (query.isEmpty) return null;
    final List<ProductMatch> hits;
    try {
      hits = await _search(query, store);
    } catch (_) {
      return null;
    }
    ProductMatch? best;
    var bestScore = minScore;
    for (final hit in hits) {
      final s = score(receiptName, hit.product.name ?? '');
      if (s > bestScore) {
        best = hit;
        bestScore = s;
      }
    }
    return best;
  }

  Future<List<ProductMatch>> search(String query, String store) async {
    try {
      return await _search(query, store);
    } catch (_) {
      return const [];
    }
  }

  /// Remembers [match] for [receiptName] at [store].
  Future<void> learn(String store, String receiptName, ProductMatch match) =>
      _store.learn(store, normalize(receiptName), match);

  /// Lower case words, without punctuation: "HAFERFL.ZART 500G" →
  /// "haferfl zart 500g".
  static String normalize(String name) => name
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}%]+', unicode: true), ' ')
      .trim();

  /// The receipt name without pack sizes and numbers, for a text search.
  static String searchQuery(String receiptName) =>
      _words(receiptName).join(' ');

  static List<String> _words(String name) => [
    for (final w in normalize(name).split(' '))
      if (w.length >= 2 && !RegExp(r'\d').hasMatch(w)) w,
  ];

  /// Share of the receipt's words that start a word of [productName], or
  /// that a long product word starts ("haferfl" ~ "haferflocken").
  static double score(String receiptName, String productName) {
    final words = _words(receiptName);
    if (words.isEmpty) return 0;
    final product = normalize(productName).split(' ');
    final hits = words.where(
      (w) => product.any(
        (p) => p.startsWith(w) || (p.length >= 4 && w.startsWith(p)),
      ),
    );
    return hits.length / words.length;
  }
}
