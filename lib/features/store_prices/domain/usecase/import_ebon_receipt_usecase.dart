import 'dart:typed_data';

import 'package:opennutritracker/features/store_prices/data/ebon/ebon_receipt_parser.dart';
import 'package:opennutritracker/features/store_prices/data/ebon/pdf_text_extractor.dart';
import 'package:opennutritracker/features/store_prices/data/repository/store_price_repository.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/edeka_product_source.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/receipt_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';

/// Outcome of importing one receipt.
class EbonImportResult {
  final ParsedReceipt receipt;

  /// Products whose price was recorded from this receipt.
  final List<StoreProductEntity> imported;

  /// Products skipped because a newer receipt already set their price.
  final int skippedOlder;

  /// The receipt printed no readable date; the import time was used.
  final bool dateMissing;

  const EbonImportResult({
    required this.receipt,
    required this.imported,
    required this.skippedOlder,
    required this.dateMissing,
  });
}

class EbonImportException implements Exception {
  final EbonImportFailure reason;
  final String? detail;
  const EbonImportException(this.reason, [this.detail]);

  @override
  String toString() => 'EbonImportException: $reason ${detail ?? ''}';
}

enum EbonImportFailure {
  /// The PDF could not be opened or has no text layer (e.g. a photo).
  unreadable,

  /// The text was read but no product line was recognized.
  noItems,
}

/// Turns an Edeka eBon (the PDF receipt the Edeka app emails) into Edeka
/// price observations in the price cache, dated at the purchase, so the
/// usual staleness rules apply to them.
class ImportEbonReceiptUseCase {
  final PdfTextExtractor _extractor;
  final StorePriceRepository _prices;
  final DateTime Function() _now;

  ImportEbonReceiptUseCase(
    this._extractor,
    this._prices, {
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  Future<EbonImportResult> importPdf(Uint8List pdfBytes) async {
    final String text;
    try {
      text = await _extractor.extractText(pdfBytes);
    } on PdfTextExtractionException catch (e) {
      throw EbonImportException(EbonImportFailure.unreadable, e.message);
    }
    if (text.trim().isEmpty) {
      throw const EbonImportException(EbonImportFailure.unreadable, 'no text');
    }
    return importText(text);
  }

  /// Imports already extracted receipt text.
  Future<EbonImportResult> importText(String text) async {
    final receipt = EbonReceiptParser.parse(text);
    final lines = receipt.products;
    if (lines.isEmpty) {
      throw const EbonImportException(EbonImportFailure.noItems);
    }
    final date = receipt.purchasedAt ?? _now();
    final known = {
      for (final p in _prices.knownProducts(StoreEntity.edeka)) p.key: p,
    };
    final imported = <String, StoreProductEntity>{};
    var skipped = 0;
    for (final line in lines) {
      final product = toProduct(line, date);
      final existing = known[product.key];
      if (existing != null && existing.fetchedAt.isAfter(date)) {
        skipped++;
        continue;
      }
      imported[product.key] = product;
    }
    for (final product in imported.values) {
      await _prices.cache(product);
    }
    return EbonImportResult(
      receipt: receipt,
      imported: imported.values.toList(),
      skippedOlder: skipped,
      dateMissing: receipt.purchasedAt == null,
    );
  }

  /// One receipt line as an Edeka product. Weighed goods are recorded per
  /// kilogram (a "1 kg package") so recipe amounts in grams can be priced.
  /// Discounts are not subtracted: the shelf price is what to plan with.
  static StoreProductEntity toProduct(ReceiptLineItem line, DateTime date) {
    final perKg = line.unit == ReceiptQuantityUnit.kilogram;
    return StoreProductEntity(
      store: StoreEntity.edeka,
      productId: EdekaProductSource.ebonIdFor(line.name),
      name: line.name,
      brand: null,
      sellingSizeText: perKg ? '1 kg' : null,
      priceCents: line.effectiveUnitPriceCents,
      comparisonPriceText: null,
      comparisonPriceCents: perKg ? line.effectiveUnitPriceCents : null,
      availability: StoreAvailability.available,
      availableFrom: null,
      fetchedAt: date,
    );
  }
}
