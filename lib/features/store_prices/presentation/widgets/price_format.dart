import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/package_size.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Formatting helpers shared by the store-price screens.
abstract final class PriceFormat {
  static String _locale(BuildContext context) =>
      Localizations.localeOf(context).toString();

  static String cents(BuildContext context, num cents) =>
      NumberFormat.simpleCurrency(
        locale: _locale(context),
        name: 'EUR',
      ).format(cents / 100);

  static String date(BuildContext context, DateTime date) =>
      DateFormat.yMd(_locale(context)).format(date);

  static String decimal(BuildContext context, num value) =>
      NumberFormat('0.#', _locale(context)).format(value);

  static String storeName(BuildContext context, StoreEntity store) {
    final s = S.of(context);
    return switch (store) {
      StoreEntity.aldiSued => s.storeNameAldiSued,
      StoreEntity.edeka => s.storeNameEdeka,
      StoreEntity.lidl => s.storeNameLidl,
    };
  }

  /// "1.2 kg", "750 ml", "6 pcs"-style rendering of a base quantity.
  static String quantity(BuildContext context, BaseQuantity q) {
    switch (q.dimension) {
      case QuantityDimension.mass:
        return q.amount >= 1000
            ? '${decimal(context, q.amount / 1000)} kg'
            : '${decimal(context, q.amount)} g';
      case QuantityDimension.volume:
        return q.amount >= 1000
            ? '${decimal(context, q.amount / 1000)} l'
            : '${decimal(context, q.amount)} ml';
      case QuantityDimension.piece:
        return '${decimal(context, q.amount)} ×';
    }
  }

  /// One line describing why a product may not be on the shelf, or null.
  static String? availabilityWarning(
    BuildContext context,
    StoreProductEntity product, {
    bool notListed = false,
  }) {
    final s = S.of(context);
    final store = storeName(context, product.store);
    if (notListed) return s.storeProductNotListed(product.name, store);
    return switch (product.availability) {
      StoreAvailability.available => null,
      StoreAvailability.discontinued => s.storeAvailabilityDiscontinued(
        product.name,
        store,
      ),
      StoreAvailability.notForSale => s.storeAvailabilityNotForSale(
        product.name,
        store,
      ),
      StoreAvailability.availableFrom => s.storeAvailabilityFrom(
        product.name,
        product.availableFrom == null
            ? '?'
            : date(context, product.availableFrom!),
      ),
    };
  }
}
