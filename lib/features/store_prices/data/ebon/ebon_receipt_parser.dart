import 'package:opennutritracker/features/store_prices/domain/entity/receipt_entity.dart';

/// Everything the parser assumes about how a receipt is laid out.
///
/// UNVERIFIED: no real Edeka eBon was available when this was written.
/// The patterns follow the common German till-receipt layout (Edeka,
/// REWE, Aldi and most independent shops print almost the same thing),
/// checked against the text of real REWE eBon PDFs and features reported
/// from Edeka receipts (`€` before amounts, a `Posten: 10` count,
/// `Bar`/`Rückgeld` and `Geg. EC-Cash` lines after the total):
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
/// Posten: 5
/// SUMME EUR                     5,03
/// Geg. BAR                 €   10,00
/// 12.12.2026 18:31  Bon 1234
/// ```
///
/// When a real eBon turns up, add its extracted text as a fixture under
/// `test/fixtures/store_prices/ebon/` and adjust only this class.
abstract final class EbonFormat {
  /// A money amount as printed: "1,29", "-0,50", "0,50-", "1.234,56".
  static const amount = r'-?\d{1,4}(?:\.\d{3})?,\d{2}-?';

  /// Optional currency before an amount ("€ 1,99", "EUR 1,99").
  static const _currency = r'(?:(?:EUR|€)\s*)?';

  /// Optional currency, tax-class letter and no-discount star after an
  /// amount ("1,29 A", "0,30 A *").
  static const _tail = r'\s*(?:EUR|€)?\s*(?:[A-Z]{1,2})?\s*\*?\s*';

  /// "NAME   1,29 A". The name is lazy so a price inside it ("PFAND 0,25")
  /// stays part of the name; only the last amount on the line is the price.
  static final itemLine = RegExp('^(.*?\\S)\\s+$_currency($amount)$_tail\$');

  /// A line holding only a price, for names printed on their own line.
  static final priceOnlyLine = RegExp('^$_currency($amount)$_tail\$');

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

  /// "Posten: 10", the printed number of item lines, just above the total.
  static final itemCountLine = RegExp(
    r'^Posten:?\s*(\d{1,3})$',
    caseSensitive: false,
  );

  /// Payment, change and tax-table lines. They follow the total, so they
  /// only matter when the total line was not recognised: after the first
  /// item they still end the item block, so "Bar € 10,00" never becomes a
  /// product. Before it they are header lines ("Steuer-Nr. ...").
  static final paymentOrTaxLine = RegExp(
    r'^(?:Geg(?:\.|eben)|Bar(?:\s+(?:EUR|€|\d)|$)|R(?:ü|ue)ckgeld|Zur(?:ü|ue)ck|EC-?Cash|'
    r'Girocard|Karte(?:nzahlung)?\b|Visa\b|Master\s?card|Maestro|V\s?PAY|'
    r'Kontaktlos|Betrag\b|MwSt|Steuer\b|Netto\b|Brutto\b|[A-D]\s*=\s*\d)',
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
}

/// Turns the text of a supermarket receipt into line items.
///
/// Pure and synchronous: it never touches files or the network, so the
/// format assumptions in [EbonFormat] can be tested against fixtures.
/// It is tolerant — a line it does not understand is reported in
/// [ParsedReceipt.unparsedLines] rather than failing the whole receipt —
/// and [ParsedReceipt.sumMatchesTotal] tells whether anything was missed.
///
/// With [ocr] the text comes from a photo of a paper receipt (Aldi Süd,
/// Lidl, Edeka, REWE print the same layout): typical misreadings in
/// amounts are repaired first and article numbers dropped from names.
abstract final class EbonReceiptParser {
  static ParsedReceipt parse(String text, {bool ocr = false}) {
    final lines = text
        .replaceAll('\r', '\n')
        .split('\n')
        .map((l) => l.replaceAll(RegExp(r'\s+'), ' ').trim())
        .map((l) => ocr ? _repairOcr(l) : l)
        .where((l) => l.isNotEmpty)
        .toList();

    final items = <ReceiptLineItem>[];
    final unparsed = <String>[];
    int? total;
    int? itemCount;
    String? pendingName;
    _Modifier? pendingModifier;
    // Whether the last item already carries a quantity/weight line.
    var lastHasModifier = false;

    void addItem(String name, int totalCents, _Modifier? mod) {
      items.add(
        ReceiptLineItem(
          name: name,
          kind: _kindOf(name, totalCents),
          quantity: mod?.quantity ?? 1,
          unit: mod?.unit ?? ReceiptQuantityUnit.piece,
          unitPriceCents: mod?.unitPriceCents,
          totalCents: totalCents,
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
      if (items.isNotEmpty && EbonFormat.paymentOrTaxLine.hasMatch(line)) {
        break;
      }
      if (EbonFormat.ignoredLine.hasMatch(line)) continue;
      final count = EbonFormat.itemCountLine.firstMatch(line);
      if (count != null) {
        itemCount = int.parse(count.group(1)!);
        continue;
      }

      final mod = _Modifier.tryParse(line);
      if (mod != null) {
        if (mod.lineTotalCents != null) {
          if (pendingName != null) {
            addItem(pendingName!, mod.lineTotalCents!, mod);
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
          addItem(pendingName!, _cents(priceOnly.group(1)!), pendingModifier);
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
        addItem(item.group(1)!, _cents(item.group(2)!), pendingModifier);
        pendingModifier = null;
        continue;
      }

      // Text without a price: a header line, or a product name whose price
      // follows on the next line.
      dropPendingName();
      pendingName = line;
    }
    if (items.isNotEmpty) dropPendingName();

    return ParsedReceipt(
      purchasedAt: _findDate(lines),
      totalCents: total,
      printedItemCount: itemCount,
      items: items,
      unparsedLines: unparsed,
    );
  }

  static final _amountLike = RegExp(
    r'^(?=.*\d)-?[\dOoIl|]+(?:[.,:][\dOoIl|]+)+-?$',
  );

  /// "O,79" → "0,79", "1.09" → "1,09", "1 29 A" and "129 A" → "1,29 A",
  /// "GURKE0,69 A" → "GURKE 0,69 A", "0.512 kg" → "0,512 kg",
  /// "811077 Bananen" → "Bananen".
  static String _repairOcr(String line) {
    var s = [
      for (final token in line.split(' '))
        _amountLike.hasMatch(token)
            ? token
                  .replaceAll(RegExp('[Oo]'), '0')
                  .replaceAll(RegExp('[Il|]'), '1')
            : token,
    ].join(' ');
    s = s.replaceAllMapped(
      RegExp(r'(\d)\.(\d{3}) ?kg', caseSensitive: false),
      (m) => '${m[1]},${m[2]} kg',
    );
    s = s.replaceAllMapped(
      RegExp(r'(?<![\d.,])(-?\d{1,4})\.(\d{2})(?![\d.,])'),
      (m) => '${m[1]},${m[2]}',
    );
    const tax = r'(\s*[AB]\s*\*?)$';
    s = s.replaceAllMapped(
      RegExp('(?<=\\s|^)(-?\\d{1,4}) (\\d{2})$tax'),
      (m) => '${m[1]},${m[2]}${m[3]}',
    );
    s = s.replaceAllMapped(
      RegExp('(?<=\\s)(-?\\d{1,4})(\\d{2})$tax'),
      (m) => '${m[1]},${m[2]}${m[3]}',
    );
    s = s.replaceAllMapped(
      RegExp(
        '([\\p{L}%)])(-?\\d{1,4},\\d{2}-?\\s*[AB]?\\s*\\*?)\$',
        unicode: true,
      ),
      (m) => '${m[1]} ${m[2]}',
    );
    return s.replaceFirst(RegExp(r'^\d{4,8} (?=\p{L})', unicode: true), '');
  }

  static void _attach(List<ReceiptLineItem> items, _Modifier mod) {
    final last = items.last;
    items[items.length - 1] = ReceiptLineItem(
      name: last.name,
      kind: last.kind,
      quantity: mod.quantity,
      unit: mod.unit,
      unitPriceCents: mod.unitPriceCents,
      totalCents: last.totalCents,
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

  const _Modifier(
    this.quantity,
    this.unit,
    this.unitPriceCents,
    this.lineTotalCents,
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
      );
    }
    return null;
  }
}
