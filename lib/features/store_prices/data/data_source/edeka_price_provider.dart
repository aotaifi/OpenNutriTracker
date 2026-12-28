import 'package:opennutritracker/features/store_prices/data/data_source/open_prices_data_source.dart';
import 'package:opennutritracker/features/store_prices/data/data_source/store_price_cache_data_source.dart';
import 'package:opennutritracker/features/store_prices/data/source_guard.dart';
import 'package:opennutritracker/features/store_prices/domain/barcode_price_lookup.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/edeka_product_source.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/store_price_provider.dart';

/// Edeka prices without scraping.
///
/// Edeka's website blocks automated requests and prices differ per
/// branch, so nothing is fetched from Edeka itself. Prices come from:
///
/// * imported eBons (e-receipts): every product line becomes a cached
///   price observation dated at the purchase (`ebon:` ids). [search] looks
///   through these.
/// * Open Prices (`op:` ids): community-reported prices from German Edeka
///   shops, looked up by barcode via [lookupBarcode].
class EdekaPriceProvider implements StorePriceProvider, BarcodePriceLookup {
  static const openPricesSource = 'edekaOpenPrices';

  final StorePriceCacheDataSource _cache;
  final OpenPricesDataSource _openPrices;
  final SourceGuard _guard;

  EdekaPriceProvider(
    this._cache,
    this._openPrices, {
    SourceGuard guard = const SourceGuard(),
  }) : _guard = guard;

  @override
  StoreEntity get store => StoreEntity.edeka;

  @override
  bool get isSupported => true;

  /// Searches the Edeka products known from imported receipts and earlier
  /// Open Prices lookups. A barcode as query asks Open Prices instead.
  @override
  Future<List<StoreProductEntity>> search(
    String query, {
    int limit = 24,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    if (isBarcode(trimmed)) return lookupBarcode(trimmed);
    return rankLocal(_cache.allFor(store), trimmed).take(limit).toList();
  }

  /// Receipt names are abbreviated ("BIO HAFERFL."), so a query word
  /// matches a name word when either is a prefix of the other (at least
  /// three letters). Products matching more words rank first, then newer
  /// prices. Public for tests.
  static List<StoreProductEntity> rankLocal(
    Iterable<StoreProductEntity> products,
    String query,
  ) {
    final queryWords = _words(query);
    if (queryWords.isEmpty) return const [];
    final scored = <(int, StoreProductEntity)>[];
    for (final product in products) {
      final nameWords = _words('${product.name} ${product.brand ?? ''}');
      var score = 0;
      for (final q in queryWords) {
        if (nameWords.any((n) => _wordsMatch(q, n))) score++;
      }
      if (score > 0) scored.add((score, product));
    }
    scored.sort((a, b) {
      final byScore = b.$1.compareTo(a.$1);
      return byScore != 0 ? byScore : b.$2.fetchedAt.compareTo(a.$2.fetchedAt);
    });
    return [for (final (_, p) in scored) p];
  }

  static bool _wordsMatch(String query, String name) {
    if (query == name) return true;
    final shorter = query.length < name.length ? query : name;
    if (shorter.length < 3) return false;
    return query.startsWith(name) || name.startsWith(query);
  }

  static List<String> _words(String text) => text
      .toLowerCase()
      .replaceAll('ä', 'ae')
      .replaceAll('ö', 'oe')
      .replaceAll('ü', 'ue')
      .replaceAll('ß', 'ss')
      .split(RegExp(r'[^a-z0-9]+'))
      .where((w) => w.isNotEmpty)
      .toList();

  /// A receipt price only changes with the next receipt, so it is returned
  /// as cached (and ages into "stale"). An Open Prices price is re-read.
  @override
  Future<StoreProductEntity?> fetchById(String productId) async {
    switch (EdekaProductSource.ofId(productId)) {
      case EdekaProductSource.openPrices:
        final results = await lookupBarcode(
          EdekaProductSource.valueOf(productId),
        );
        return results.isEmpty ? null : results.first;
      case EdekaProductSource.ebon:
      case null:
        return _cache.get(store, productId);
    }
  }

  /// The newest plausible Edeka price on Open Prices for [barcode].
  @override
  Future<List<StoreProductEntity>> lookupBarcode(String barcode) async {
    final result = await _guard.run(
      openPricesSource,
      fetch: () => _openPrices.fetchEdekaPrices(barcode.trim()),
      parse: (raw) => [
        for (final o in OpenPricesDataSource.onlyEdeka(
          OpenPricesDataSource.parseResponse(raw),
        ))
          toProduct(o),
      ],
    );
    return switch (result) {
      SourceOk(:final value) => [
        ?value.where((p) => p.priceCents != null).firstOrNull,
      ],
      final SourceBroken<List<StoreProductEntity>> broken =>
        throw broken.toException(),
    };
  }

  /// Maps an Open Prices observation to a product. Prices per kilogram or
  /// litre become a 1 kg / 1 l "package" so recipe costing still works.
  /// Public for tests.
  static StoreProductEntity toProduct(OpenPriceObservation o) {
    final sellingSize = switch (o.pricePer) {
      'KILOGRAM' => '1 kg',
      'LITER' => '1 l',
      _ => o.productQuantityText,
    };
    return StoreProductEntity(
      store: StoreEntity.edeka,
      productId: EdekaProductSource.openPrices.idFor(o.productCode),
      name: o.productName ?? o.productCode,
      brand: o.brands,
      sellingSizeText: sellingSize,
      priceCents: o.regularPriceCents,
      comparisonPriceText: null,
      comparisonPriceCents: null,
      availability: StoreAvailability.available,
      availableFrom: null,
      fetchedAt: o.date,
    );
  }
}
