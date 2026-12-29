import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/pantry/domain/receipt_ocr.dart';
import 'package:opennutritracker/features/store_prices/data/ebon/ebon_receipt_parser.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/receipt_entity.dart';

// Synthetic OCR texts, see test/fixtures/store_prices/ocr/README.md.
ParsedReceipt _fixture(String name) => EbonReceiptParser.parse(
  File('test/fixtures/store_prices/ocr/$name.txt').readAsStringSync(),
  ocr: true,
);

List<(String, ReceiptLineKind, double, int)> _lines(ParsedReceipt r) => [
  for (final i in r.items) (i.name, i.kind, i.quantity, i.totalCents),
];

void main() {
  test('Aldi Süd: misread digits, article number, weight and quantity', () {
    final r = _fixture('aldi_sued');
    expect(_lines(r), [
      ('Haferflocken zart 500g', ReceiptLineKind.product, 1.0, 79),
      ('Milch 1,5% 1l', ReceiptLineKind.product, 1.0, 109),
      ('Bananen', ReceiptLineKind.product, 0.812, 121),
      ('Joghurt Natur', ReceiptLineKind.product, 2.0, 198),
      ('Pfand', ReceiptLineKind.deposit, 1.0, 25),
      ('Kartoffeln 2kg', ReceiptLineKind.product, 1.0, 249),
    ]);
    expect(r.totalCents, 781);
    expect(r.isUncertain, isFalse);
    expect(r.purchasedAt, DateTime(2026, 12, 28, 17, 31));
  });

  test('Lidl: missing comma, merged price, deposit and discount', () {
    final r = _fixture('lidl');
    expect(_lines(r), [
      ('Spaghetti', ReceiptLineKind.product, 1.0, 99),
      ('Tomaten passiert', ReceiptLineKind.product, 1.0, 65),
      ('Gouda jung', ReceiptLineKind.product, 1.0, 229),
      ('Mineralwasser 6x1,5l', ReceiptLineKind.product, 1.0, 174),
      ('Pfand 6x0,25', ReceiptLineKind.deposit, 1.0, 150),
      ('Preisvorteil', ReceiptLineKind.discount, 1.0, -30),
      ('Gurke', ReceiptLineKind.product, 1.0, 69),
    ]);
    expect(r.sumMatchesTotal, isTrue);
    expect(r.purchasedAt, DateTime(2026, 12, 29, 12, 5));
  });

  test('Edeka: l for 1, dotted weight, coupon and item count', () {
    final r = _fixture('edeka');
    expect(_lines(r), [
      ('BIO HAFERFLOCKEN', ReceiptLineKind.product, 1.0, 129),
      ('GURKEN', ReceiptLineKind.product, 2.0, 198),
      ('BANANEN', ReceiptLineKind.product, 0.512, 153),
      ('COUPON 10%', ReceiptLineKind.discount, 1.0, -13),
    ]);
    expect(r.isUncertain, isFalse);
  });

  test('REWE: O for 0, gap for comma, empties and date with labels', () {
    final r = _fixture('rewe');
    expect(_lines(r), [
      ('H-MILCH 3,5%', ReceiptLineKind.product, 1.0, 99),
      ('VOLLKORNBROT', ReceiptLineKind.product, 1.0, 249),
      ('EIER BODENH. 10ER', ReceiptLineKind.product, 1.0, 299),
      ('BANANE', ReceiptLineKind.product, 0.604, 102),
      ('CHIPS PAPRIKA', ReceiptLineKind.product, 1.0, 179),
      ('LEERGUT', ReceiptLineKind.depositReturn, 1.0, -75),
    ]);
    expect(r.sumMatchesTotal, isTrue);
    expect(r.purchasedAt, DateTime(2026, 12, 27, 9, 14, 22));
  });

  test('card payment lines are not products when the total was missed', () {
    final r = EbonReceiptParser.parse(
      'Spaghetti  0,99 A\nVISA  0,99\nBetrag EUR  0,99',
      ocr: true,
    );
    expect(r.items.map((i) => i.name), ['Spaghetti']);
  });

  test('a misread line leaves the receipt uncertain', () {
    final text = File(
      'test/fixtures/store_prices/ocr/edeka.txt',
    ).readAsStringSync().replaceFirst('GURKEN  1,98 A', 'GURKEN  1,93 A');
    expect(EbonReceiptParser.parse(text, ocr: true).isUncertain, isTrue);
  });

  test('OCR lines are paired into rows by their boxes', () {
    // Names on the left, prices on the right, slightly out of line.
    const lines = [
      OcrLine('2,49 A', 400, 101, 470, 121),
      OcrLine('VOLLKORNBROT', 10, 100, 200, 120),
      OcrLine('0,99 B', 400, 72, 470, 92),
      OcrLine('H-MILCH 3,5%', 10, 70, 190, 90),
      OcrLine('REWE', 150, 10, 260, 40),
    ];
    expect(
      ReceiptLayout.text(lines),
      'REWE\nH-MILCH 3,5%  0,99 B\nVOLLKORNBROT  2,49 A',
    );
  });
}
