import 'package:flutter/widgets.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/edeka_product_source.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/presentation/widgets/price_format.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// "From receipt · 12/12/2026" / "Open Prices · 12/15/2026" for prices
/// that do not come from the store itself; null otherwise.
String? storeProductSourceLine(
  BuildContext context,
  StoreProductEntity product,
) {
  final s = S.of(context);
  final date = PriceFormat.date(context, product.fetchedAt);
  return switch (EdekaProductSource.of(product)) {
    EdekaProductSource.ebon => s.storePriceSourceEbon(date),
    EdekaProductSource.openPrices => s.storePriceSourceOpenPrices(date),
    null => null,
  };
}
