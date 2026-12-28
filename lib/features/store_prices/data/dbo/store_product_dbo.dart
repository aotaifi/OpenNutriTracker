import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';

part 'store_product_dbo.g.dart';

/// Last known state of one store product, kept so a recipe can still show
/// a (marked stale) price offline or when the store's endpoint fails.
///
/// Enums are stored by name, not as Hive enum adapters, so adding a store
/// never needs a new type id.
@HiveType(typeId: 24)
class StoreProductDBO extends HiveObject {
  @HiveField(0)
  final String store;

  @HiveField(1)
  final String productId;

  @HiveField(2)
  final String name;

  @HiveField(3)
  final String? brand;

  @HiveField(4)
  final String? sellingSizeText;

  @HiveField(5)
  final int? priceCents;

  @HiveField(6)
  final String? comparisonPriceText;

  @HiveField(7)
  final int? comparisonPriceCents;

  @HiveField(8)
  final String availability;

  @HiveField(9)
  final DateTime? availableFrom;

  @HiveField(10)
  final DateTime fetchedAt;

  StoreProductDBO({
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

  factory StoreProductDBO.fromEntity(StoreProductEntity e) => StoreProductDBO(
    store: e.store.name,
    productId: e.productId,
    name: e.name,
    brand: e.brand,
    sellingSizeText: e.sellingSizeText,
    priceCents: e.priceCents,
    comparisonPriceText: e.comparisonPriceText,
    comparisonPriceCents: e.comparisonPriceCents,
    availability: e.availability.name,
    availableFrom: e.availableFrom,
    fetchedAt: e.fetchedAt,
  );

  /// Null when the stored store name is unknown to this build.
  StoreProductEntity? toEntity() {
    final s = StoreEntity.fromName(store);
    if (s == null) return null;
    return StoreProductEntity(
      store: s,
      productId: productId,
      name: name,
      brand: brand,
      sellingSizeText: sellingSizeText,
      priceCents: priceCents,
      comparisonPriceText: comparisonPriceText,
      comparisonPriceCents: comparisonPriceCents,
      availability: StoreAvailability.fromName(availability),
      availableFrom: availableFrom,
      fetchedAt: fetchedAt,
    );
  }
}
