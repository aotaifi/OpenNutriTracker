import 'package:equatable/equatable.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/edeka_product_source.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';

/// What the app currently knows about one linked store product: the last
/// known product data plus whether the latest refresh worked.
class StorePriceQuote extends Equatable {
  /// A price read live from the store can change any day.
  static const liveMaxAge = Duration(days: 3);

  /// A receipt or Open Prices price is what one shop charged on one day;
  /// it cannot be re-read, only replaced by a newer observation.
  static const observedMaxAge = Duration(days: 30);

  /// Last known product; null when it has never been fetched successfully.
  final StoreProductEntity? product;

  /// The latest refresh attempt failed; [product] is from an earlier fetch.
  final bool refreshFailed;

  /// The store answered but no longer lists this product id.
  final bool notListed;

  const StorePriceQuote({
    required this.product,
    this.refreshFailed = false,
    this.notListed = false,
  });

  static Duration maxAgeOf(StoreProductEntity product) =>
      EdekaProductSource.of(product) == null ? liveMaxAge : observedMaxAge;

  /// Stale when never fetched, delisted, the last refresh failed (so it
  /// may have changed unnoticed), or older than [maxAgeOf] allows.
  bool isStale({required DateTime now}) {
    final p = product;
    return p == null ||
        notListed ||
        refreshFailed ||
        now.difference(p.fetchedAt) > maxAgeOf(p);
  }

  @override
  List<Object?> get props => [product, refreshFailed, notListed];
}
