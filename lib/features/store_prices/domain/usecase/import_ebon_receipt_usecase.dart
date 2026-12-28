import 'dart:typed_data';

import 'package:opennutritracker/features/store_prices/data/ebon/ebon_receipt_parser.dart';
import 'package:opennutritracker/features/store_prices/data/ebon/pdf_text_extractor.dart';
import 'package:opennutritracker/features/store_prices/data/repository/store_price_repository.dart';
import 'package:opennutritracker/features/store_prices/data/source_guard.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/edeka_product_source.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/receipt_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/store_price_provider.dart';

class EbonImportResult {
  final ParsedReceipt receipt;

  /// Products whose price was recorded from this receipt.
  final List<StoreProductEntity> imported;

  /// Products skipped because a newer receipt already set their price.
  final int skippedOlder;

  /// The receipt printed no readable date; the import time was used.
  bool get dateMissing => receipt.purchasedAt == null;

  const EbonImportResult({
    required this.receipt,
    required this.imported,
    required this.skippedOlder,
  });
}

/// The PDF had no readable product lines (not an eBon, a scan, or a layout
/// the parser does not know).
class EbonImportException implements Exception {
  final String detail;
  const EbonImportException(this.detail);

  @override
  String toString() => 'EbonImportException: $detail';
}

/// Turns an Edeka eBon (the PDF receipt the Edeka app emails) into Edeka
/// price observations in the price cache, dated at the purchase, so the
/// usual staleness rules apply to them.
class ImportEbonReceiptUseCase {
  static const source = 'edekaEbon';

  final PdfTextExtractor _extractor;
  final StorePriceRepository _prices;
  final SourceGuard _guard;
  final DateTime Function() _now;

  ImportEbonReceiptUseCase(
    this._extractor,
    this._prices, {
    SourceGuard guard = const SourceGuard(),
    DateTime Function()? now,
  }) : _guard = guard,
       _now = now ?? DateTime.now;

  Future<EbonImportResult> importPdf(Uint8List pdfBytes) async {
    late ParsedReceipt receipt;
    final result = await _guard.run(
      source,
      fetch: () async {
        final String text;
        try {
          text = await _extractor.extractText(pdfBytes);
        } on PdfTextExtractionException catch (e) {
          throw StorePriceFormatException('pdf', e.message);
        }
        if (text.trim().isEmpty) {
          throw const StorePriceFormatException('pdf', 'no text layer');
        }
        return text;
      },
      parse: (text) {
        receipt = EbonReceiptParser.parse(text);
        final date = receipt.purchasedAt ?? _now();
        final products = [
          for (final line in receipt.products) toProduct(line, date),
        ];
        if (products.isEmpty) {
          throw const StorePriceFormatException('items', 'no product lines');
        }
        return products;
      },
    );
    final products = switch (result) {
      SourceOk(:final value) => value,
      SourceBroken(:final detail) => throw EbonImportException(detail),
    };

    final known = {
      for (final p in _prices.knownProducts(StoreEntity.edeka)) p.key: p,
    };
    final imported = <String, StoreProductEntity>{};
    var skipped = 0;
    for (final product in products) {
      if (product.priceCents == null) continue;
      final existing = known[product.key];
      if (existing != null && existing.fetchedAt.isAfter(product.fetchedAt)) {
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
    );
  }

  /// One receipt line as an Edeka product. A weighed line becomes a
  /// package of the weight bought, with its price per kg as comparison
  /// price. Discounts are not subtracted: the shelf price is what to plan
  /// with.
  static StoreProductEntity toProduct(ReceiptLineItem line, DateTime date) {
    final weighed = line.unit == ReceiptQuantityUnit.kilogram;
    return StoreProductEntity(
      store: StoreEntity.edeka,
      productId: EdekaProductSource.ebonIdFor(line.name),
      name: line.name,
      brand: null,
      sellingSizeText: weighed ? '${(line.quantity * 1000).round()} g' : null,
      priceCents: weighed ? line.totalCents : line.effectiveUnitPriceCents,
      comparisonPriceText: null,
      comparisonPriceCents: weighed ? line.effectiveUnitPriceCents : null,
      availability: StoreAvailability.available,
      availableFrom: null,
      fetchedAt: date,
    );
  }
}
