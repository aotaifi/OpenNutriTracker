import 'package:logging/logging.dart';
import 'package:opennutritracker/features/store_prices/data/data_source/store_price_cache_data_source.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_price_quote.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/store_price_provider.dart';

/// Mediates between the per-store providers and the local price cache.
class StorePriceRepository {
  static final _log = Logger('StorePriceRepository');

  final Map<StoreEntity, StorePriceProvider> _providers;
  final StorePriceCacheDataSource _cache;

  StorePriceRepository(List<StorePriceProvider> providers, this._cache)
    : _providers = {for (final p in providers) p.store: p};

  /// Stores with a registered provider, in enum order.
  List<StoreEntity> get stores =>
      StoreEntity.values.where(_providers.containsKey).toList();

  bool isSupported(StoreEntity store) =>
      _providers[store]?.isSupported ?? false;

  StorePriceProvider _provider(StoreEntity store) {
    final provider = _providers[store];
    if (provider == null) throw StorePriceNotSupportedException(store);
    return provider;
  }

  /// Searches the store and caches every result, so a product picked from
  /// the results already has a price on record.
  Future<List<StoreProductEntity>> search(
    StoreEntity store,
    String query, {
    int limit = 24,
  }) async {
    final results = await _provider(store).search(query, limit: limit);
    await _cache.putAll(results);
    return results;
  }

  StorePriceQuote cachedQuote(StoreEntity store, String productId) =>
      StorePriceQuote(product: _cache.get(store, productId));

  Future<void> cache(StoreProductEntity product) => _cache.put(product);

  /// Re-reads the product from the store. On failure the last known
  /// product is returned with [StorePriceQuote.refreshFailed] set, so the
  /// UI can show it marked as stale instead of nothing.
  Future<StorePriceQuote> refresh(StoreEntity store, String productId) async {
    final cached = _cache.get(store, productId);
    try {
      final fresh = await _provider(store).fetchById(productId);
      if (fresh == null) {
        return StorePriceQuote(product: cached, notListed: true);
      }
      await _cache.put(fresh);
      return StorePriceQuote(product: fresh);
    } on StorePriceException catch (e) {
      _log.warning('Refreshing $store/$productId failed: $e');
      return StorePriceQuote(product: cached, refreshFailed: true);
    }
  }
}
