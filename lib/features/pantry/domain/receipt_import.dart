import 'package:opennutritracker/features/pantry/data/pantry_store.dart';
import 'package:opennutritracker/features/pantry/domain/pantry_inventory.dart';
import 'package:opennutritracker/features/pantry/domain/pantry_service.dart';
import 'package:opennutritracker/features/pantry/domain/receipt_matcher.dart';
import 'package:opennutritracker/features/store_prices/data/ebon/ebon_receipt_parser.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/receipt_entity.dart';

/// One receipt line on the review screen.
class ReceiptRow {
  final int line;
  final ReceiptLineItem item;
  ProductMatch? match;
  int quantity;
  bool checked;

  /// The user picked [match] by hand.
  bool corrected = false;

  ReceiptRow(this.line, this.item, this.match)
    : quantity = item.unit == ReceiptQuantityUnit.piece
          ? item.quantity.round().clamp(1, 99)
          : 1,
      checked = item.kind == ReceiptLineKind.product;

  String get name => match?.product.name ?? item.name;
}

class ReceiptDraft {
  final String fingerprint;
  final String store;
  final ParsedReceipt receipt;
  final List<ReceiptRow> rows;

  /// This receipt was imported before, here or on another install.
  final bool duplicate;

  const ReceiptDraft({
    required this.fingerprint,
    required this.store,
    required this.receipt,
    required this.rows,
    required this.duplicate,
  });
}

/// Reads a receipt photo's text into a draft and adds the confirmed lines
/// to the pantry. A receipt counts once: its fingerprint is kept, and each
/// pack it adds is an event `<fingerprint>-<line>`, so importing it again
/// (here, after a reinstall or on another phone) adds nothing.
class ReceiptImport {
  static final _stores = RegExp(
    r'\b(ALDI|LIDL|EDEKA|REWE|PENNY|NETTO|KAUFLAND|NORMA)\b',
    caseSensitive: false,
  );

  final PantryStore _store;
  final ReceiptMatcher _matcher;
  final String Function() _me;
  final DateTime Function() _now;

  ReceiptImport(
    this._store,
    this._matcher,
    this._me, {
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  ReceiptMatcher get matcher => _matcher;

  Future<ReceiptDraft> read(String text) async {
    final receipt = EbonReceiptParser.parse(text, ocr: true);
    final store = storeOf(text);
    final print = fingerprint(store, receipt);
    final rows = <ReceiptRow>[];
    for (var i = 0; i < receipt.items.length; i++) {
      final item = receipt.items[i];
      rows.add(
        ReceiptRow(
          i + 1,
          item,
          item.kind == ReceiptLineKind.product
              ? await _matcher.match(store, item.name)
              : null,
        ),
      );
    }
    return ReceiptDraft(
      fingerprint: print,
      store: store,
      receipt: receipt,
      rows: rows,
      duplicate: _store.isReceiptImported(print),
    );
  }

  /// The chain named in the header, lower case, or `other`.
  static String storeOf(String text) {
    final header = text.split('\n').take(8).join(' ');
    return _stores.firstMatch(header)?.group(1)?.toLowerCase() ?? 'other';
  }

  /// Minute and total survive a second, slightly different OCR of the
  /// same receipt (the store name in the header may not); without date or
  /// total, store and lines are used.
  static String fingerprint(String store, ParsedReceipt receipt) {
    final at = receipt.purchasedAt;
    final total = receipt.totalCents;
    final key = at != null && total != null
        ? '${at.toIso8601String().substring(0, 16)}|$total'
        : '$store|$total|${[for (final i in receipt.items) '${ReceiptMatcher.normalize(i.name)}=${i.totalCents}'].join(';')}';
    return PantryService.fnv1a(key);
  }

  /// Adds the checked rows to the pantry and learns their products.
  /// Returns the packs added, or null when the receipt was imported
  /// before.
  Future<int?> apply(ReceiptDraft draft) async {
    if (_store.isReceiptImported(draft.fingerprint)) return null;
    final now = _now().toUtc();
    final bought = draft.receipt.purchasedAt?.toUtc();
    final at = bought != null && bought.isBefore(now) ? bought : now;
    final device = 'bon-${draft.fingerprint}';
    final events = <PantryEvent>[];
    for (final row in draft.rows) {
      if (!row.checked || row.quantity <= 0) continue;
      final match = row.match ?? ProductMatch.named(row.item.name);
      if (row.corrected || !_store.hasProduct(match.key)) {
        await _store.putProduct(match.key, match.product);
      }
      if (row.match != null) {
        await _matcher.learn(draft.store, row.item.name, match);
      }
      for (var k = 0; k < row.quantity; k++) {
        events.add(
          PantryEvent(
            id: '${draft.fingerprint}-${row.line}${k == 0 ? '' : '.$k'}',
            device: device,
            seq: row.line * 100 + k,
            at: at,
            add: true,
            barcode: match.key,
            owner: _me(),
          ),
        );
      }
    }
    await _store.addOwnReceipt({
      'fingerprint': draft.fingerprint,
      'at': at.toIso8601String(),
      'store': draft.store,
      'total': draft.receipt.totalCents,
      'events': [for (final e in events) e.toJson()],
    }, events);
    return events.length;
  }
}
