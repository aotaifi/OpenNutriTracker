import 'package:opennutritracker/features/store_prices/domain/entity/receipt_entity.dart';

/// Everything the parser assumes about how a receipt is laid out.
///
/// UNVERIFIED: no real Edeka eBon was available when this was written.
/// The patterns follow the common German till-receipt layout (Edeka,
/// REWE, Aldi and most independent shops print almost the same thing):
///
/// ```text
/// EDEKA Muster
/// Musterstraße 1, 80331 München
///                                EUR
/// BIO HAFERFLOCKEN              1,29 A
/// 2 x 0,99
/// GURKEN                        1,98 A
/// BANANEN
/// 0,512 kg x 2,99 EUR/kg        1,53 A
/// PFAND 0,25                    0,25 B
/// RABATT 10%                   -0,13 A
/// --------------------------------------
/// SUMME EUR                     5,03
/// 12.12.2026 18:31  Bon 1234
/// ```
///
/// When a real eBon turns up, add its extracted text as a fixture under
/// `test/fixtures/store_prices/ebon/` and adjust only this class.
abstract final class EbonFormat {
  /// A money amount as printed: "1,29", "-0,50", "0,50-", "1.234,56".
  static const amount = r'-?\d{1,4}(?:\.\d{3})?,\d{2}-?';

  /// Optional currency word and tax-class letter after an amount.
  static const _tail = r'\s*(?:EUR|€)?\s*([A-Z]{1,2}|\*)?\s*';

  /// "NAME   1,29 A". The name is lazy so a price inside it ("PFAND 0,25")
  /// stays part of the name; only the last amount on the line is the price.
  static final itemLine = RegExp('^(.*?\\S)\\s+($amount)$_tail\$');

  /// A line holding only a price, for names printed on their own line.
  static final priceOnlyLine = RegExp('^($amount)$_tail\$');

  /// "2 x 0,99", "2 Stk x 0,99 EUR", "3 X à 1,49   4,47 A".
  static final quantityLine = RegExp(
    '^(\\d{1,3})\\s*(?:Stk\\.?|St\\.?|Stück)?\\s*[xX×*]\\s*(?:à\\s*)?'
    '(\\d{1,4},\\d{2})\\s*(?:EUR|€)?(?:\\s*/\\s*(?:Stk\\.?|St\\.?|Stück))?'
    '(?:\\s+($amount)$_tail)?\\s*\$',
    caseSensitive: false,
  );

  /// "0,512 kg x 2,99 EUR/kg", optionally followed by the line total.
  static final weightLine = RegExp(
    '^(\\d{1,3},\\d{1,3})\\s*kg\\s*[xX×*]\\s*(\\d{1,4},\\d{2})\\s*'
    '(?:EUR|€)?\\s*/\\s*kg(?:\\s+($amount)$_tail)?\\s*\$',
    caseSensitive: false,
  );

  /// The grand-total line; it also ends the item block.
  static final totalLine = RegExp(
    '^(?:SUMME|ZU ZAHLEN|GESAMTBETRAG|GESAMT|TOTAL)\\b.*?($amount)?\\s*\$',
    caseSensitive: false,
  );

  /// Lines inside the item block that are never items.
  static final ignoredLine = RegExp(
    r'^(?:EUR|€|-{3,}|={3,}|\*{3,}|_{3,}|Preis\s*EUR|Artikel.*EUR)$',
    caseSensitive: false,
  );

  static final depositReturn = RegExp(
    r'leergut|pfandr(?:ü|ue)ck|pfandbon|r(?:ü|ue)cknahme',
    caseSensitive: false,
  );
  static final deposit = RegExp(r'pfand', caseSensitive: false);
  static final discount = RegExp(
    r'rabatt|coupon|gutschein|nachlass|preisvorteil|ersparnis|aktion\s*-',
    caseSensitive: false,
  );

  /// "12.12.2026" or "12.12.26", optionally with "18:31[:05]".
  static final dateTime = RegExp(
    r'\b(\d{2})\.(\d{2})\.(\d{4}|\d{2})\b(?:\D{0,12}?(\d{2}):(\d{2})(?::(\d{2}))?)?',
  );

  /// Words that identify the store's header line.
  static final storeMarker = RegExp(
    r'edeka|e\s*center|marktkauf|nah\s*&\s*gut',
    caseSensitive: false,
  );

  /// "80331 München": a German postcode followed by a place name.
  static final postcode = RegExp(r'\b\d{5}\s+\p{L}', unicode: true);

  /// How many header lines are searched for the store name and address.
  static const headerLines = 12;
}

/// Turns the text of a supermarket receipt into line items.
///
/// Pure and synchronous: it never touches files or the network, so the
/// format assumptions in [EbonFormat] can be tested against fixtures.
/// It is tolerant — a line it does not understand is reported in
/// [ParsedReceipt.unparsedLines] rather than failing the whole receipt —
/// and [ParsedReceipt.sumMatchesTotal] tells whether anything was missed.
abstract final class EbonReceiptParser {
  static ParsedReceipt parse(String text) {
    final lines = text
        .replaceAll('\r', '\n')
        .split('\n')
        .map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final items = <ReceiptLineItem>[];
    final unparsed = <String>[];
    int? total;
    String? pendingName;
    _Modifier? pendingModifier;
    // Whether the last item already carries a quantity/weight line.
    var lastHasModifier = false;

    void addItem(String name, int totalCents, String? tax, _Modifier? mod) {
      final kind = _kindOf(name, totalCents);
      if (kind == ReceiptLineKind.discount && items.isNotEmpty) {
        final previous = items.last;
        if (previous.kind == ReceiptLineKind.product) {
          items[items.length - 1] = previous.copyWith(
            discountCents: previous.discountCents + totalCents,
          );
        }
      }
      items.add(
        ReceiptLineItem(
          name: name,
          kind: kind,
          quantity: mod?.quantity ?? 1,
          unit: mod?.unit ?? ReceiptQuantityUnit.piece,
          unitPriceCents: mod?.unitPriceCents,
          totalCents: totalCents,
          taxCode: tax,
        ),
      );
      lastHasModifier = mod != null;
    }

    void dropPendingName() {
      if (pendingName != null && items.isNotEmpty) unparsed.add(pendingName!);
      pendingName = null;
    }

    for (final line in lines) {
      final totalMatch = EbonFormat.totalLine.firstMatch(line);
      if (totalMatch != null) {
        final amount = totalMatch.group(1);
        if (amount != null) total = _cents(amount);
        break;
      }
      if (EbonFormat.ignoredLine.hasMatch(line)) continue;

      final mod = _Modifier.tryParse(line);
      if (mod != null) {
        if (mod.lineTotalCents != null) {
          if (pendingName != null) {
            addItem(pendingName!, mod.lineTotalCents!, mod.taxCode, mod);
            pendingName = null;
          } else if (items.isNotEmpty &&
              !lastHasModifier &&
              items.last.totalCents == mod.lineTotalCents) {
            _attach(items, mod);
            lastHasModifier = true;
          } else {
            unparsed.add(line);
          }
        } else if (pendingName == null &&
            items.isNotEmpty &&
            !lastHasModifier &&
            (items.last.totalCents - mod.expectedTotalCents).abs() <= 1) {
          _attach(items, mod);
          lastHasModifier = true;
        } else {
          pendingModifier = mod;
        }
        continue;
      }

      final priceOnly = EbonFormat.priceOnlyLine.firstMatch(line);
      if (priceOnly != null) {
        if (pendingName != null) {
          addItem(
            pendingName!,
            _cents(priceOnly.group(1)!),
            priceOnly.group(2),
            pendingModifier,
          );
          pendingName = null;
          pendingModifier = null;
        } else if (items.isNotEmpty) {
          unparsed.add(line);
        }
        continue;
      }

      final item = EbonFormat.itemLine.firstMatch(line);
      if (item != null && RegExp(r'\p{L}', unicode: true).hasMatch(line)) {
        dropPendingName();
        addItem(
          item.group(1)!,
          _cents(item.group(2)!),
          item.group(3),
          pendingModifier,
        );
        pendingModifier = null;
        continue;
      }

      // Text without a price: a header line, or a product name whose price
      // follows on the next line.
      dropPendingName();
      pendingName = line;
    }
    if (items.isNotEmpty) dropPendingName();

    final header = lines.take(EbonFormat.headerLines).toList();
    return ParsedReceipt(
      storeName: header
          .where(EbonFormat.storeMarker.hasMatch)
          .cast<String?>()
          .firstWhere((_) => true, orElse: () => null),
      storeAddress: header
          .where(EbonFormat.postcode.hasMatch)
          .cast<String?>()
          .firstWhere((_) => true, orElse: () => null),
      purchasedAt: _findDate(lines),
      totalCents: total,
      items: items,
      unparsedLines: unparsed,
    );
  }

  static void _attach(List<ReceiptLineItem> items, _Modifier mod) {
    items[items.length - 1] = items.last.copyWith(
      quantity: mod.quantity,
      unit: mod.unit,
      unitPriceCents: mod.unitPriceCents,
    );
  }

  static ReceiptLineKind _kindOf(String name, int totalCents) {
    if (EbonFormat.depositReturn.hasMatch(name)) {
      return ReceiptLineKind.depositReturn;
    }
    if (EbonFormat.deposit.hasMatch(name)) {
      return totalCents < 0
          ? ReceiptLineKind.depositReturn
          : ReceiptLineKind.deposit;
    }
    if (totalCents < 0 || EbonFormat.discount.hasMatch(name)) {
      return ReceiptLineKind.discount;
    }
    return ReceiptLineKind.product;
  }

  /// "1,29" → 129, "-0,50" and "0,50-" → -50, "1.234,56" → 123456.
  static int _cents(String printed) {
    var s = printed.trim();
    var negative = false;
    if (s.startsWith('-')) {
      negative = true;
      s = s.substring(1);
    }
    if (s.endsWith('-')) {
      negative = true;
      s = s.substring(0, s.length - 1);
    }
    final parts = s.replaceAll('.', '').split(',');
    final cents = int.parse(parts[0]) * 100 + int.parse(parts[1]);
    return negative ? -cents : cents;
  }

  static DateTime? _findDate(List<String> lines) {
    DateTime? dateOnly;
    for (final line in lines) {
      for (final m in EbonFormat.dateTime.allMatches(line)) {
        final day = int.parse(m.group(1)!);
        final month = int.parse(m.group(2)!);
        var year = int.parse(m.group(3)!);
        if (year < 100) year += 2000;
        if (month < 1 || month > 12 || day < 1 || day > 31) continue;
        final hour = m.group(4) == null ? null : int.parse(m.group(4)!);
        final minute = m.group(5) == null ? null : int.parse(m.group(5)!);
        final second = m.group(6) == null ? 0 : int.parse(m.group(6)!);
        if (hour != null && minute != null && hour < 24 && minute < 60) {
          return DateTime(year, month, day, hour, minute, second);
        }
        dateOnly ??= DateTime(year, month, day);
      }
    }
    return dateOnly;
  }
}

/// A quantity ("2 x 0,99") or weight ("0,512 kg x 2,99 EUR/kg") line.
class _Modifier {
  final double quantity;
  final ReceiptQuantityUnit unit;
  final int unitPriceCents;
  final int? lineTotalCents;
  final String? taxCode;

  const _Modifier(
    this.quantity,
    this.unit,
    this.unitPriceCents,
    this.lineTotalCents,
    this.taxCode,
  );

  int get expectedTotalCents => (quantity * unitPriceCents).round();

  static _Modifier? tryParse(String line) {
    final weight = EbonFormat.weightLine.firstMatch(line);
    if (weight != null) {
      return _Modifier(
        double.parse(weight.group(1)!.replaceAll(',', '.')),
        ReceiptQuantityUnit.kilogram,
        EbonReceiptParser._cents(weight.group(2)!),
        weight.group(3) == null
            ? null
            : EbonReceiptParser._cents(weight.group(3)!),
        weight.group(4),
      );
    }
    final qty = EbonFormat.quantityLine.firstMatch(line);
    if (qty != null) {
      final count = int.parse(qty.group(1)!);
      if (count <= 0) return null;
      return _Modifier(
        count.toDouble(),
        ReceiptQuantityUnit.piece,
        EbonReceiptParser._cents(qty.group(2)!),
        qty.group(3) == null ? null : EbonReceiptParser._cents(qty.group(3)!),
        qty.group(4),
      );
    }
    return null;
  }
}
