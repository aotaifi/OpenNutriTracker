import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/features/store_prices/data/dbo/store_product_dbo.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';

/// Last known store products, keyed by [StoreProductEntity.key].
class StorePriceCacheDataSource {
  final Box<StoreProductDBO> _box;

  StorePriceCacheDataSource(this._box);

  StoreProductEntity? get(StoreEntity store, String productId) =>
      _box.get(StoreProductEntity.keyFor(store, productId))?.toEntity();

  /// Every cached product of [store] (e.g. Edeka prices from receipts).
  List<StoreProductEntity> allFor(StoreEntity store) => [
    for (final dbo in _box.values)
      if (dbo.store == store.name) ?dbo.toEntity(),
  ];

  Future<void> put(StoreProductEntity product) =>
      _box.put(product.key, StoreProductDBO.fromEntity(product));

  Future<void> putAll(Iterable<StoreProductEntity> products) => _box.putAll({
    for (final p in products) p.key: StoreProductDBO.fromEntity(p),
  });
}
