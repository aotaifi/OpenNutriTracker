import 'package:equatable/equatable.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/package_size.dart';

/// A grocery chain the app can read prices from.
///
/// The stored [name] is persisted (cache and recipe links), so never rename
/// an existing value — add new ones instead.
enum StoreEntity {
  aldiSued,
  edeka,
  lidl;

  static StoreEntity? fromName(String? name) {
    for (final store in values) {
      if (store.name == name) return store;
    }
    return null;
  }
}

/// Whether a store product can be bought in a branch.
///
/// Persisted by [name]; never rename existing values.
enum StoreAvailability {
  /// Regular assortment.
  available,

  /// The store reports the product as not sold at all. Aldi Süd marks almost
  /// every grocery item `notForSale` because its web shop does not sell food,
  /// so the Aldi provider never maps to this value.
  notForSale,

  /// Delisted — expect it to be gone from the shelf.
  discontinued,

  /// A promotional item that arrives on [StoreProductEntity.availableFrom].
  availableFrom;

  static StoreAvailability fromName(String? name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return available;
  }

  bool get isWarning => this != available;
}

/// One product of a store's assortment as the store reported it at
/// [fetchedAt]. Nutrition is intentionally absent: it keeps coming from the
/// food databases; the store only contributes price and availability.
class StoreProductEntity extends Equatable {
  final StoreEntity store;

  /// Store-specific product id (Aldi Süd: the 18-digit SKU).
  final String productId;
  final String name;
  final String? brand;

  /// Package size exactly as the store printed it ("500 g"), if any.
  final String? sellingSizeText;

  /// Shelf price of one package in euro cents. Null when the store listed
  /// the product without a price.
  final int? priceCents;

  /// Comparison price as printed ("1,70 €/1 kg").
  final String? comparisonPriceText;

  /// Comparison price in cents per [comparisonPriceText]'s reference unit.
  final int? comparisonPriceCents;
  final StoreAvailability availability;
  final DateTime? availableFrom;
  final DateTime fetchedAt;

  const StoreProductEntity({
    required this.store,
    required this.productId,
    required this.name,
    required this.brand,
    required this.sellingSizeText,
    required this.priceCents,
    required this.comparisonPriceText,
    required this.comparisonPriceCents,
    required this.availability,
    required this.availableFrom,
    required this.fetchedAt,
  });

  /// Cache / link key, unique across stores.
  String get key => keyFor(store, productId);

  static String keyFor(StoreEntity store, String productId) =>
      '${store.name}:$productId';

  /// Parsed package size: the printed selling size first, then a single
  /// unambiguous quantity in the product name ("Frische Vollmilch 1 l").
  /// Null when neither yields one — callers must then treat the price per
  /// amount as unknown rather than guess.
  PackageSize? get packageSize =>
      PackageSize.tryParse(sellingSizeText) ??
      PackageSize.tryParseFromName(name);

  @override
  List<Object?> get props => [
    store,
    productId,
    name,
    brand,
    sellingSizeText,
    priceCents,
    comparisonPriceText,
    comparisonPriceCents,
    availability,
    availableFrom,
    fetchedAt,
  ];
}
