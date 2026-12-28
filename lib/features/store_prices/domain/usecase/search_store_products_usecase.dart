import 'package:opennutritracker/features/store_prices/data/repository/store_price_repository.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';

class SearchStoreProductsUseCase {
  final StorePriceRepository _repository;

  SearchStoreProductsUseCase(this._repository);

  List<StoreEntity> get stores => _repository.stores;

  bool isSupported(StoreEntity store) => _repository.isSupported(store);

  /// Throws a `StorePriceException` when the store cannot be searched.
  Future<List<StoreProductEntity>> search(StoreEntity store, String query) =>
      _repository.search(store, query);
}
