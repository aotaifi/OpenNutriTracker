import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';

/// Reads products and prices from one grocery chain.
abstract class StorePriceProvider {
  StoreEntity get store;

  /// Whether this provider can actually answer queries yet.
  bool get isSupported => true;

  /// Free-text product search. Throws a [StorePriceException] on failure.
  Future<List<StoreProductEntity>> search(String query, {int limit = 24});

  /// Re-reads one product by its store id. Returns null when the store no
  /// longer lists it. Throws a [StorePriceException] on failure.
  Future<StoreProductEntity?> fetchById(String productId);
}

/// Every failure a [StorePriceProvider] reports.
sealed class StorePriceException implements Exception {
  final String message;
  const StorePriceException(this.message);

  @override
  String toString() => '$runtimeType: $message';
}

/// Transport failure: offline, timeout, non-2xx status.
class StorePriceNetworkException extends StorePriceException {
  final int? statusCode;
  const StorePriceNetworkException(super.message, {this.statusCode});
}

/// The store answered, but not in the shape we know. Raised instead of
/// returning a possibly wrong price when a field is missing or renamed.
class StorePriceFormatException extends StorePriceException {
  final String field;
  const StorePriceFormatException(this.field, String message)
    : super('$field: $message');
}

/// The store has no working provider yet.
class StorePriceNotSupportedException extends StorePriceException {
  final StoreEntity store;
  const StorePriceNotSupportedException(this.store)
    : super('Prices for this store are not supported yet');
}
