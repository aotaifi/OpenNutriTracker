import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';

/// Implemented by a [StorePriceProvider] that can also find prices by a
/// product barcode (EAN/GTIN), e.g. from crowd-sourced price data.
abstract interface class BarcodePriceLookup {
  /// Products priced under [barcode], best match first. Throws a
  /// `StorePriceException` on failure.
  Future<List<StoreProductEntity>> lookupBarcode(String barcode);
}

/// Whether [code] looks like an EAN-8, UPC-A, EAN-13 or GTIN-14.
bool isBarcode(String? code) =>
    code != null && RegExp(r'^\d{8}$|^\d{12,14}$').hasMatch(code.trim());
