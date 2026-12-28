import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/store_price_provider.dart';

/// Placeholder for Edeka prices.
///
/// Edeka has no public product/price endpoint for a specific branch, so
/// prices will not be fetched live.
// TODO(store-prices, phase 2): fill the price cache from parsed Edeka
// e-receipts (eBon PDF) and from Open Prices (prices.openfoodfacts.org),
// then implement [search] against those locally known products.
class EdekaPriceProvider implements StorePriceProvider {
  const EdekaPriceProvider();

  @override
  StoreEntity get store => StoreEntity.edeka;

  @override
  bool get isSupported => false;

  @override
  Future<List<StoreProductEntity>> search(String query, {int limit = 24}) =>
      Future.error(const StorePriceNotSupportedException(StoreEntity.edeka));

  @override
  Future<StoreProductEntity?> fetchById(String productId) =>
      Future.error(const StorePriceNotSupportedException(StoreEntity.edeka));
}
