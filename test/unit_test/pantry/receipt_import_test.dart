import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/features/pantry/data/pantry_store.dart';
import 'package:opennutritracker/features/pantry/domain/pantry_inventory.dart';
import 'package:opennutritracker/features/pantry/domain/receipt_import.dart';
import 'package:opennutritracker/features/pantry/domain/receipt_matcher.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/receipt_entity.dart';

import 'memory_secure_storage.dart';

final _aldi = File(
  'test/fixtures/store_prices/ocr/aldi_sued.txt',
).readAsStringSync();

const _oats = ProductMatch(
  '4061458000001',
  PantryProduct(name: 'Haferflocken Zart', packGrams: 500),
);

void main() {
  late Directory dir;
  late PantryStore store;
  late List<String> searches;
  late ReceiptImport import;
  var boxes = 0;

  Future<ReceiptImport> install() async {
    store = PantryStore(
      await Hive.openBox<String>('pantry${boxes++}'),
      MemorySecureStorage(),
    );
    return ReceiptImport(
      store,
      ReceiptMatcher(store, (query, _) async {
        searches.add(query);
        return [
          const ProductMatch('1', PantryProduct(name: 'Zartbitter Schokolade')),
          if (query.contains('haferflocken')) _oats,
        ];
      }),
      () => 'Ali',
      now: () => DateTime(2026, 12, 29, 12),
    );
  }

  List<PantryItem> pantry() => [
    for (final e in PantryFold.fold(store.events, store.cooks).entries)
      PantryItem(barcode: e.key, product: store.product(e.key), packs: e.value),
  ];

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('receipt_import');
    Hive.init(dir.path);
    searches = [];
    import = await install();
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('matches products, leaves deposit unticked, counts pieces', () async {
    final draft = await import.read(_aldi);
    expect(draft.store, 'aldi');
    expect(draft.duplicate, isFalse);
    final rows = {for (final r in draft.rows) r.item.name: r};
    expect(rows['Haferflocken zart 500g']!.match, _oats);
    expect(rows['Milch 1,5% 1l']!.match, isNull);
    expect(rows['Joghurt Natur']!.quantity, 2);
    expect(rows['Bananen']!.quantity, 1);
    expect(rows['Pfand']!.checked, isFalse);
    expect(rows['Pfand']!.item.kind, ReceiptLineKind.deposit);
    expect(searches, isNot(contains('pfand')));
  });

  test('applies ticked rows once and learns the confirmed product', () async {
    final draft = await import.read(_aldi);
    draft.rows.firstWhere((r) => r.item.name == 'Bananen').checked = false;
    expect(await import.apply(draft), 5);

    final items = {for (final i in pantry()) i.barcode: i};
    expect(items[_oats.key]!.amount, 1);
    expect(items['bon:joghurt_natur']!.amount, 2);
    expect(items['bon:joghurt_natur']!.name, 'Joghurt Natur');
    expect(items['bon:milch_1_5_1l']!.product?.packGrams, 1000);
    expect(items.containsKey('bon:bananen'), isFalse);

    // The same receipt again, read a little differently, adds nothing.
    final again = await import.read(_aldi.replaceFirst('Bananen', 'Banarien'));
    expect(again.duplicate, isTrue);
    expect(await import.apply(again), isNull);
    expect(pantry().fold<double>(0, (s, i) => s + i.amount), 5);

    // Next time the oats come from what was learned, without a search.
    searches.clear();
    expect(await import.matcher.match('aldi', 'HAFERFLOCKEN ZART 500G'), _oats);
    expect(searches, isEmpty);
  });

  test('a correction is learned and stored for the pantry', () async {
    final draft = await import.read(_aldi);
    final milk = draft.rows.firstWhere((r) => r.item.name == 'Milch 1,5% 1l');
    const fresh = ProductMatch(
      '4000000000099',
      PantryProduct(name: 'Frische Milch 1,5 %', packGrams: 1000),
    );
    milk
      ..match = fresh
      ..corrected = true;
    await import.apply(draft);
    expect(store.product(fresh.key), fresh.product);
    expect(store.learned('aldi', 'milch 1 5% 1l'), fresh);
  });

  test('a reinstall that synced the events still sees the receipt', () async {
    final draft = await import.read(_aldi);
    await import.apply(draft);
    final events = store.events;

    final reinstalled = await install();
    await store.putRemote(
      events,
      const [],
      scanRows: events.length,
      cookRows: 0,
    );
    expect((await reinstalled.read(_aldi)).duplicate, isTrue);
  });

  test('fingerprint: minute and total; lines without a date', () {
    ParsedReceipt receipt(DateTime? at, List<String> names) => ParsedReceipt(
      purchasedAt: at,
      totalCents: 500,
      printedItemCount: null,
      items: [
        for (final n in names)
          ReceiptLineItem(
            name: n,
            kind: ReceiptLineKind.product,
            quantity: 1,
            unit: ReceiptQuantityUnit.piece,
            unitPriceCents: null,
            totalCents: 250,
          ),
      ],
      unparsedLines: const [],
    );
    final at = DateTime(2026, 12, 28, 17, 31, 5);
    final a = ReceiptImport.fingerprint('aldi', receipt(at, ['A', 'B']));
    expect(ReceiptImport.fingerprint('aldi', receipt(at, ['A', 'X'])), a);
    // A header read without the store name is the same receipt.
    expect(ReceiptImport.fingerprint('other', receipt(at, ['A', 'B'])), a);
    expect(
      ReceiptImport.fingerprint('aldi', receipt(null, ['A', 'B'])),
      isNot(ReceiptImport.fingerprint('aldi', receipt(null, ['A', 'X']))),
    );
  });

  test('fuzzy score accepts abbreviations, not unrelated words', () {
    expect(ReceiptMatcher.score('HAFERFL.ZART 500G', 'Haferflocken zart'), 1);
    expect(ReceiptMatcher.score('HAFERFL.ZART', 'Zartbitter Schokolade'), 0.5);
    expect(ReceiptMatcher.score('GOUDA JUNG', 'Spaghetti'), 0);
    expect(ReceiptMatcher.searchQuery('HAFERFL.ZART 500G'), 'haferfl zart');
  });
}
