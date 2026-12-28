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

    test('reads date and total', () {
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
      expect(receipt.purchasedAt, DateTime(2027, 1, 5));
    });
  });

  group('Edeka layout, cash', () {
    final receipt = _fixture('edeka_cash');

    test('reads the euro-sign total and the item count', () {
      expect(receipt.totalCents, 675);
      expect(receipt.printedItemCount, 6);
      expect(receipt.isUncertain, isFalse);
      expect(receipt.unparsedLines, isEmpty);
      expect(receipt.purchasedAt, DateTime(2026, 12, 16, 17, 42));
    });

    test('reads items and leaves payment and tax lines out', () {
      expect(receipt.items.map((i) => (i.name, i.kind, i.totalCents)), [
        ('Gouda jung Scheiben', ReceiptLineKind.product, 199),
        ('Vollmilch 3,8% 1L', ReceiptLineKind.product, 119),
        ('Bananen', ReceiptLineKind.product, 133),
        ('Mineralwasser 1,5L', ReceiptLineKind.product, 59),
        ('BW Pfand', ReceiptLineKind.deposit, 25),
        ('Brötchen', ReceiptLineKind.product, 140),
      ]);
      expect(receipt.items[2].unit, ReceiptQuantityUnit.kilogram);
      expect(receipt.items[2].unitPriceCents, 179);
      expect(receipt.items[5].quantity, 4);
    });
  });

  group('Edeka layout, card and coupons', () {
    final receipt = _fixture('edeka_card_coupon');

    test('treats coupons as discounts and reconciles', () {
      expect(receipt.items.map((i) => (i.name, i.kind, i.totalCents)), [
        ('Kaffee Bohnen 500g', ReceiptLineKind.product, 699),
        ('Coupon Kaffee', ReceiptLineKind.discount, -100),
        ('Apfelschorle 0,5L', ReceiptLineKind.product, 158),
        ('Pfand 0,25', ReceiptLineKind.deposit, 50),
        ('Rispentomaten', ReceiptLineKind.product, 194),
        ('Leergut', ReceiptLineKind.depositReturn, -75),
        ('App Gutschein', ReceiptLineKind.discount, -200),
        ('Butter 250g', ReceiptLineKind.product, 229),
      ]);
      expect(receipt.totalCents, 955);
      expect(receipt.itemCountMatches, isTrue);
      expect(receipt.isUncertain, isFalse);
      expect(receipt.purchasedAt, DateTime(2026, 12, 18, 9, 14));
    });
  });

  group('Edeka layout, unreadable line', () {
    final receipt = _fixture('edeka_unsure');

    test('reads euro signs before amounts', () {
      expect(receipt.products.map((p) => (p.name, p.totalCents)), [
        ('Spaghetti 500g', 129),
        ('Tomaten passiert', 89),
        ('Parmesan gerieben', 249),
        ('Zucchini', 198),
        ('Spülmittel', 145),
      ]);
      expect(receipt.totalCents, 1071);
    });

    test('is marked uncertain instead of failing', () {
      expect(receipt.unparsedLines, ['Olivenöl nativ', '2,6I A']);
      expect(receipt.sumMatchesTotal, isFalse);
      expect(receipt.itemCountMatches, isFalse);
      expect(receipt.isUncertain, isTrue);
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

    test('a wrong item count alone makes the receipt uncertain', () {
      final r = EbonReceiptParser.parse('''
BUTTER                   2,29 A
Posten: 2
SUMME €                  2,29
''');
      expect(r.sumMatchesTotal, isTrue);
      expect(r.itemCountMatches, isFalse);
      expect(r.isUncertain, isTrue);
    });

    test('payment lines end the items when no total is recognised', () {
      final r = EbonReceiptParser.parse('''
BUTTER                   2,29 A
Geg. BAR             €   5,00
Rückgeld             €  -2,71
A= 7,0%    2,14   0,15   2,29
''');
      expect(r.items.map((i) => i.name), ['BUTTER']);
      expect(r.totalCents, isNull);
      expect(r.isUncertain, isTrue);
    });

    test('payment and tax words only end the items after the first one', () {
      final r = EbonReceiptParser.parse('''
EDEKA Muster
Steuer-Nr. 123/456/78901
BUTTER                   2,29 A
BAR-B-Q SAUCE            1,99 A
SUMME                    4,28
''');
      expect(r.items.map((i) => i.name), ['BUTTER', 'BAR-B-Q SAUCE']);
      expect(r.sumMatchesTotal, isTrue);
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
