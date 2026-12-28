import 'package:equatable/equatable.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';

/// When a known price is considered out of date.
class PriceStalenessPolicy {
  final Duration maxAge;

  const PriceStalenessPolicy({this.maxAge = const Duration(days: 3)});

  /// A price is stale when it is older than [maxAge] or when the last
  /// attempt to refresh it failed (so it may have changed unnoticed).
  bool isStale(
    DateTime fetchedAt, {
    required DateTime now,
    bool refreshFailed = false,
  }) => refreshFailed || now.difference(fetchedAt) > maxAge;
}

/// What the app currently knows about one linked store product: the last
/// known product data plus whether the latest refresh worked.
class StorePriceQuote extends Equatable {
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

  bool isStale({
    required DateTime now,
    PriceStalenessPolicy policy = const PriceStalenessPolicy(),
  }) {
    final p = product;
    if (p == null) return true;
    return notListed ||
        policy.isStale(p.fetchedAt, now: now, refreshFailed: refreshFailed);
  }

  @override
  List<Object?> get props => [product, refreshFailed, notListed];
}
