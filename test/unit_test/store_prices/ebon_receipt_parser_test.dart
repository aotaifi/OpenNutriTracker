import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/store_prices/data/ebon/ebon_receipt_parser.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/receipt_entity.dart';

// All fixtures are SYNTHETIC: no real Edeka eBon was available. See
// test/fixtures/store_prices/ebon/README.md.
ParsedReceipt _fixture(String name) => EbonReceiptParser.parse(
  File('test/fixtures/store_prices/ebon/$name.txt').readAsStringSync(),
);

void main() {
  group('basic receipt', () {
    final receipt = _fixture('basic');

    test('reads header, date and total', () {
      expect(receipt.storeName, 'EDEKA Muster');
      expect(receipt.storeAddress, '80331 München');
      expect(receipt.purchasedAt, DateTime(2026, 12, 12, 18, 31));
      expect(receipt.totalCents, 599);
      expect(receipt.sumMatchesTotal, isTrue);
      expect(receipt.unparsedLines, isEmpty);
    });

    test('reads plain, quantity and weight lines', () {
      expect(receipt.items.map((i) => i.name), [
        'BIO HAFERFLOCKEN',
        'H-MILCH 3,5% 1L',
        'GURKEN',
        'BANANEN',
      ]);
      final oats = receipt.items[0];
      expect(oats.totalCents, 129);
      expect(oats.quantity, 1);
      expect(oats.taxCode, 'A');
      expect(oats.effectiveUnitPriceCents, 129);

      final cucumbers = receipt.items[2];
      expect(cucumbers.quantity, 2);
      expect(cucumbers.unitPriceCents, 99);
      expect(cucumbers.totalCents, 198);

      final bananas = receipt.items[3];
      expect(bananas.unit, ReceiptQuantityUnit.kilogram);
      expect(bananas.quantity, closeTo(0.512, 1e-9));
      expect(bananas.unitPriceCents, 299);
      expect(bananas.totalCents, 153);
    });

    test('ignores tax table and payment lines after the total', () {
      expect(receipt.items.any((i) => i.name.contains('EC-Cash')), isFalse);
      expect(receipt.items, hasLength(4));
    });
  });

  group('deposit and discounts', () {
    final receipt = _fixture('deposit_discount');

    test('classifies every line', () {
      expect(receipt.items.map((i) => (i.name, i.kind, i.totalCents)), [
        ('COCA COLA 1,0L', ReceiptLineKind.product, 149),
        ('PFAND 0,25', ReceiptLineKind.deposit, 25),
        ('MOZZARELLA 125G', ReceiptLineKind.product, 89),
        ('RABATT 20%', ReceiptLineKind.discount, -18),
        ('LEERGUT', ReceiptLineKind.depositReturn, -75),
        ('JOGHURT NATUR 150G', ReceiptLineKind.product, 147),
        ('Coupon Payback', ReceiptLineKind.discount, -50),
      ]);
      expect(receipt.sumMatchesTotal, isTrue);
    });

    test('attaches discounts to the product above them', () {
      final mozzarella = receipt.items[2];
      expect(mozzarella.discountCents, -18);
      expect(mozzarella.effectiveUnitPriceCents, 89);
    });

    test('applies a quantity line printed before its product', () {
      final yoghurt = receipt.items[5];
      expect(yoghurt.quantity, 3);
      expect(yoghurt.unitPriceCents, 49);
    });

    test('products leave out deposits and discounts', () {
      expect(receipt.products.map((p) => p.name), [
        'COCA COLA 1,0L',
        'MOZZARELLA 125G',
        'JOGHURT NATUR 150G',
      ]);
    });

    test('reads a two-digit year with seconds', () {
      expect(receipt.purchasedAt, DateTime(2026, 11, 3, 9, 5, 12));
      expect(receipt.storeName, 'EDEKA Center Beispiel');
      expect(receipt.storeAddress, 'Hauptstr. 5, 81667 München');
    });
  });

  group('messy extraction', () {
    final receipt = _fixture('messy');

    test('joins names and prices split over lines', () {
      expect(receipt.items.map((i) => (i.name, i.totalCents)), [
        ('BROT VOLLKORN 500G', 249),
        ('SCHOKOLADE', 119),
        ('MÜSLI RIEGEL', 358),
        ('KIRSCHEN', 291),
      ]);
      expect(receipt.items[2].quantity, 2);
      expect(receipt.items[2].unitPriceCents, 179);
      expect(receipt.items[3].unit, ReceiptQuantityUnit.kilogram);
      expect(receipt.items[3].unitPriceCents, 349);
    });

    test('reports what it could not read', () {
      expect(receipt.unparsedLines, ['ARTIKEL UNBEKANNT ???']);
      expect(receipt.totalCents, 1017);
      expect(receipt.sumMatchesTotal, isTrue);
      expect(receipt.storeName, 'E center');
      expect(receipt.purchasedAt, DateTime(2027, 1, 5));
    });
  });

  group('edge cases', () {
    test('empty text yields an empty receipt', () {
      final r = EbonReceiptParser.parse('');
      expect(r.items, isEmpty);
      expect(r.totalCents, isNull);
      expect(r.sumMatchesTotal, isNull);
      expect(r.purchasedAt, isNull);
    });

    test('quantity line after its product attaches to it', () {
      final r = EbonReceiptParser.parse('''
EIER 10ER                3,98 A
2 x 1,99
SUMME 3,98
''');
      expect(r.items.single.quantity, 2);
      expect(r.items.single.unitPriceCents, 199);
      expect(r.unparsedLines, isEmpty);
    });

    test('a non-matching quantity line waits for the next product', () {
      final r = EbonReceiptParser.parse('''
EIER 10ER                3,98 A
3 x 0,50
BRÖTCHEN                 1,50 A
''');
      expect(r.items[0].quantity, 1);
      expect(r.items[1].quantity, 3);
      expect(r.items[1].unitPriceCents, 50);
    });

    test('reads both minus notations and thousands separators', () {
      final r = EbonReceiptParser.parse('''
FERNSEHER             1.234,56 B
AKTION -                -0,50 B
RUECKGABE ARTIKEL       12,00-
SUMME EUR             1.222,06
''');
      expect(r.items.map((i) => i.totalCents), [123456, -50, -1200]);
      expect(r.items[1].kind, ReceiptLineKind.discount);
      expect(r.items[2].kind, ReceiptLineKind.discount);
      expect(r.sumMatchesTotal, isTrue);
    });

    test('a missed line shows as a sum mismatch', () {
      final r = EbonReceiptParser.parse('''
BUTTER                   2,29 A
???                      ¿¿
SUMME                    4,58
''');
      expect(r.items, hasLength(1));
      expect(r.sumMatchesTotal, isFalse);
    });

    test('nothing after the total is read as an item', () {
      final r = EbonReceiptParser.parse('''
BUTTER                   2,29 A
SUMME                    2,29
BAR                     10,00
RÜCKGELD                 7,71
''');
      expect(r.items.map((i) => i.name), ['BUTTER']);
    });

    test('a quantity line with a total and no name stays unparsed', () {
      final r = EbonReceiptParser.parse('''
BUTTER                   2,29 A
2 x 1,00   2,00 A
''');
      expect(r.items, hasLength(1));
      expect(r.unparsedLines, ['2 x 1,00 2,00 A']);
    });

    test('an invalid date is skipped for a later valid one', () {
      final r = EbonReceiptParser.parse('''
Ref 45.99.2026
BUTTER 2,29 A
01.02.2026 07:15
''');
      expect(r.purchasedAt, DateTime(2026, 2, 1, 7, 15));
    });
  });
}
