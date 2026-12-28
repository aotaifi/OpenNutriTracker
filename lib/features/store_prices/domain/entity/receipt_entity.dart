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

  /// Discounts printed directly below this product, in (negative) cents.
  final int discountCents;

  /// Tax class letter as printed ("A", "B"), if any.
  final String? taxCode;

  const ReceiptLineItem({
    required this.name,
    required this.kind,
    required this.quantity,
    required this.unit,
    required this.unitPriceCents,
    required this.totalCents,
    this.discountCents = 0,
    this.taxCode,
  });

  /// Shelf price of one piece (or one kilogram), falling back to the line
  /// total divided by the quantity.
  int get effectiveUnitPriceCents =>
      unitPriceCents ??
      (quantity > 0 ? (totalCents / quantity).round() : totalCents);

  ReceiptLineItem copyWith({
    double? quantity,
    ReceiptQuantityUnit? unit,
    int? unitPriceCents,
    int? discountCents,
  }) => ReceiptLineItem(
    name: name,
    kind: kind,
    quantity: quantity ?? this.quantity,
    unit: unit ?? this.unit,
    unitPriceCents: unitPriceCents ?? this.unitPriceCents,
    totalCents: totalCents,
    discountCents: discountCents ?? this.discountCents,
    taxCode: taxCode,
  );

  @override
  List<Object?> get props => [
    name,
    kind,
    quantity,
    unit,
    unitPriceCents,
    totalCents,
    discountCents,
    taxCode,
  ];
}

/// A receipt as far as it could be read from its text.
class ParsedReceipt extends Equatable {
  /// First header line that names the store ("EDEKA Muster"), if found.
  final String? storeName;

  /// Header line with a postcode ("80331 München"), if found.
  final String? storeAddress;

  /// Purchase date and time, if printed.
  final DateTime? purchasedAt;

  /// The printed grand total ("SUMME EUR 23,45") in cents, if found.
  final int? totalCents;
  final List<ReceiptLineItem> items;

  /// Lines that looked like they belonged to the item block but could not
  /// be understood. Kept so an unknown format is noticed, not swallowed.
  final List<String> unparsedLines;

  const ParsedReceipt({
    required this.storeName,
    required this.storeAddress,
    required this.purchasedAt,
    required this.totalCents,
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

  @override
  List<Object?> get props => [
    storeName,
    storeAddress,
    purchasedAt,
    totalCents,
    items,
    unparsedLines,
  ];
}
