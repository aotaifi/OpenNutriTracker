import 'package:equatable/equatable.dart';

/// What a receipt line stands for.
enum ReceiptLineKind {
  /// A product that was bought.
  product,

  /// Deposit charged on a bottle or crate ("Pfand").
  deposit,

  /// Returned deposit / empties voucher ("Leergut", "Pfandbon").
  depositReturn,

  /// A discount, coupon or other negative line ("Rabatt", "Coupon").
  discount,
}

/// How [ReceiptLineItem.quantity] is measured.
enum ReceiptQuantityUnit { piece, kilogram }

/// One line item of a supermarket receipt, as printed.
class ReceiptLineItem extends Equatable {
  /// Product name exactly as the receipt printed it ("BIO HAFERFLOCKEN").
  final String name;
  final ReceiptLineKind kind;

  /// Number of pieces, or kilograms for weighed goods.
  final double quantity;
  final ReceiptQuantityUnit unit;

  /// Price of one piece, or of one kilogram for weighed goods, in cents.
  /// Null when the receipt shows only the line total and the quantity is
  /// unknown (then the line total is the best known unit price).
  final int? unitPriceCents;

  /// Line total in cents. Negative for discounts and returned deposits.
  final int totalCents;

  const ReceiptLineItem({
    required this.name,
    required this.kind,
    required this.quantity,
    required this.unit,
    required this.unitPriceCents,
    required this.totalCents,
  });

  /// Shelf price of one piece (or one kilogram), falling back to the line
  /// total divided by the quantity.
  int get effectiveUnitPriceCents =>
      unitPriceCents ??
      (quantity > 0 ? (totalCents / quantity).round() : totalCents);

  @override
  List<Object?> get props => [
    name,
    kind,
    quantity,
    unit,
    unitPriceCents,
    totalCents,
  ];
}

/// A receipt as far as it could be read from its text.
class ParsedReceipt extends Equatable {
  /// Purchase date and time, if printed.
  final DateTime? purchasedAt;

  /// The printed grand total ("SUMME EUR 23,45") in cents, if found.
  final int? totalCents;

  /// The printed number of item lines ("Posten: 10"), if found.
  final int? printedItemCount;
  final List<ReceiptLineItem> items;

  /// Lines that looked like they belonged to the item block but could not
  /// be understood. Kept so an unknown format is noticed, not swallowed.
  final List<String> unparsedLines;

  const ParsedReceipt({
    required this.purchasedAt,
    required this.totalCents,
    required this.printedItemCount,
    required this.items,
    required this.unparsedLines,
  });

  List<ReceiptLineItem> get products =>
      items.where((i) => i.kind == ReceiptLineKind.product).toList();

  /// Sum of every line, discounts and deposits included.
  int get itemsSumCents => items.fold(0, (sum, i) => sum + i.totalCents);

  /// Whether the lines add up to the printed total. Null without a total.
  /// A mismatch means a line was missed or misread.
  bool? get sumMatchesTotal =>
      totalCents == null ? null : itemsSumCents == totalCents;

  /// Whether the printed item count matches the lines read. Null when no
  /// count was printed. Whether the till counts a "2 x 0,99" line once or
  /// twice is unverified, so either reading matches; discounts never count.
  bool? get itemCountMatches {
    if (printedItemCount == null) return null;
    final counted = items.where((i) => i.kind != ReceiptLineKind.discount);
    final pieces = counted.fold(
      0,
      (sum, i) =>
          sum + (i.unit == ReceiptQuantityUnit.piece ? i.quantity.round() : 1),
    );
    return printedItemCount == counted.length || printedItemCount == pieces;
  }

  /// The receipt did not reconcile: no total was found, the lines do not
  /// add up to it, or the printed item count differs. The import still
  /// goes ahead, but the result should be treated as unsure.
  bool get isUncertain => sumMatchesTotal != true || itemCountMatches == false;

  @override
  List<Object?> get props => [
    purchasedAt,
    totalCents,
    printedItemCount,
    items,
    unparsedLines,
  ];
}
