import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';

/// Where a locally known Edeka price came from. Encoded in the product id
/// prefix, because Edeka has no product ids of its own the app can read.
enum EdekaProductSource {
  /// A line of an imported eBon (e-receipt). Id: `ebon:<NAME AS PRINTED>`.
  ebon('ebon:'),

  /// A community price from Open Prices. Id: `op:<barcode>`.
  openPrices('op:');

  final String prefix;
  const EdekaProductSource(this.prefix);

  String idFor(String value) => '$prefix$value';

  static EdekaProductSource? of(StoreProductEntity product) =>
      product.store == StoreEntity.edeka ? ofId(product.productId) : null;

  static EdekaProductSource? ofId(String productId) {
    for (final source in values) {
      if (productId.startsWith(source.prefix)) return source;
    }
    return null;
  }

  /// The part of [productId] after the prefix.
  static String valueOf(String productId) {
    final source = ofId(productId);
    return source == null
        ? productId
        : productId.substring(source.prefix.length);
  }

  /// Stable id for a receipt line: upper case, single spaces, so the same
  /// product on two receipts maps to one price record.
  static String ebonIdFor(String printedName) => ebon.idFor(
    printedName.trim().toUpperCase().replaceAll(RegExp(r'\s+'), ' '),
  );
}
