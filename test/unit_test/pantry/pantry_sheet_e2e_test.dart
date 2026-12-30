import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/core/domain/entity/recipe_ingredient_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/features/pantry/data/pantry_store.dart';
import 'package:opennutritracker/features/pantry/data/sheet_client.dart';
import 'package:opennutritracker/features/pantry/domain/pantry_service.dart';
import 'package:opennutritracker/features/pantry/domain/pantry_snapshot.dart';
import 'package:opennutritracker/features/pantry/domain/receipt_import.dart';
import 'package:opennutritracker/features/pantry/domain/receipt_matcher.dart';
import 'package:opennutritracker/features/pantry/domain/receipt_ocr.dart';
import 'package:opennutritracker/features/pantry/presentation/pantry_cubit.dart';

import 'memory_secure_storage.dart';

const _token = 'test-token';
const _rice = '4000000000001';
const _milk = '4000000000002';

/// The actions of `tools/google_sheet/Code.gs`, in memory, answering
/// each POST with a redirect to the result as Apps Script does.
class FakeAppsScript {
  final scans = <Map<String, dynamic>>[];
  final cooked = <Map<String, dynamic>>[];
  final bons = <Map<String, dynamic>>[];
  final snapshots = <Map<String, dynamic>>[];
  final _results = <String>[];
  late final HttpServer _server;

  Uri get url => Uri.parse('http://127.0.0.1:${_server.port}/exec');

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((request) async {
      if (request.method == 'GET') {
        final i = int.parse(request.uri.pathSegments.last);
        request.response.write(_results[i]);
      } else {
        final body = await utf8.decodeStream(request);
        _results.add(jsonEncode(handle(jsonDecode(body) as Map)));
        request.response
          ..statusCode = 302
          ..headers.set('location', '/result/${_results.length - 1}');
      }
      await request.response.close();
    });
  }

  Future<void> stop() => _server.close(force: true);

  Map<String, dynamic> handle(Map req) {
    if (req['token'] != _token) return {'ok': false, 'error': 'token'};
    Map<String, dynamic> append(List<Map<String, dynamic>> rows, Map row) {
      final id = row['id'] ?? row['fingerprint'];
      final duplicate = rows.any((r) => (r['id'] ?? r['fingerprint']) == id);
      if (!duplicate) rows.add(Map<String, dynamic>.from(row));
      return {'ok': true, 'duplicate': duplicate};
    }

    switch (req['action']) {
      case 'scan':
        final event = req['event'] as Map;
        if (event['barcode'] == 'bad barcode') {
          return {'ok': false, 'error': 'event'};
        }
        return append(scans, event);
      case 'cooked':
        return append(cooked, req['cook'] as Map);
      case 'receipt':
        final bon = req['receipt'] as Map;
        final result = append(bons, bon);
        if (result['duplicate'] == false) {
          for (final e in bon['events'] as List) {
            append(scans, e as Map);
          }
        }
        return result;
      case 'events':
        final since = req['since'] as Map;
        return {
          'ok': true,
          'total': {'scans': scans.length, 'cooked': cooked.length},
          'scans': scans.skip(since['scans'] as int).toList(),
          'cooked': cooked.skip(since['cooked'] as int).toList(),
        };
      case 'snapshot':
        snapshots.add(Map<String, dynamic>.from(req));
        return {'ok': true};
    }
    return {'ok': false, 'error': 'action'};
  }
}

MealEntity _meal(String code, String name) => MealEntity(
  code: code,
  name: name,
  url: null,
  mealQuantity: '500',
  mealUnit: 'g',
  servingQuantity: null,
  servingUnit: null,
  servingSize: null,
  nutriments: MealNutrimentsEntity.empty(),
  source: MealSourceEntity.off,
);

/// Rice for 4 portions: 250 g of a 500 g pack, plus salt not in stock.
final _curry = RecipeEntity(
  id: 'curry',
  name: 'Curry',
  description: null,
  ingredients: [
    RecipeIngredientEntity(
      snapshotMeal: _meal(_rice, 'Reis'),
      amount: 250,
      unit: 'g',
      convertedAmountG: 250,
    ),
    RecipeIngredientEntity(
      snapshotMeal: _meal('999', 'Salz'),
      amount: 5,
      unit: 'g',
      convertedAmountG: 5,
    ),
  ],
  totalWeightG: 255,
  aggregatedNutrimentsPer100: MealNutrimentsEntity.empty(),
  createdAt: DateTime(2026, 12, 1),
  updatedAt: DateTime(2026, 12, 1),
  servingsCount: 4,
);

class _NoOcr extends Fake implements ReceiptOcr {}

void main() {
  late Directory dir;
  late FakeAppsScript sheet;
  late http.Client client;
  late PantryStore lastStore;
  var phones = 0;

  /// A fresh install: its own box, the same sheet.
  Future<PantryService> install({String me = 'Ali'}) async {
    final store = PantryStore(
      await Hive.openBox<String>('pantry${phones++}'),
      MemorySecureStorage(),
    );
    await store.writeSheet(sheet.url.toString(), _token);
    lastStore = store;
    return PantryService(
      store,
      client,
      (barcode) async =>
          pantryProductOf(_meal(barcode, barcode == _rice ? 'Reis' : 'Milch')),
      (inventory) async => PantrySnapshot.build(
        user: me,
        inventory: inventory,
        recipes: [_curry],
      ),
      () => me,
    );
  }

  /// What the kitchen scanner will send.
  Future<Map<String, dynamic>> scannerPost(
    int seq,
    String mode,
    String barcode, {
    int second = 0,
    String owner = 'Ali',
  }) => SheetClient(sheet.url, _token, client).call('scan', {
    'event': {
      'schema': 1,
      'id': 'atom1-$seq',
      'device': 'atom1',
      'seq': seq,
      'at': DateTime.utc(2026, 12, 1, 10, 0, second).toIso8601String(),
      'mode': mode,
      'barcode': barcode,
      'owner': owner,
    },
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pantry_e2e');
    Hive.init(dir.path);
    sheet = FakeAppsScript();
    await sheet.start();
    client = http.Client();
  });

  tearDown(() async {
    client.close();
    await sheet.stop();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('a finished sync has its result in the state', () async {
    final phone = await install();
    final cubit = PantryCubit(
      phone,
      lastStore,
      ReceiptImport(
        lastStore,
        ReceiptMatcher(lastStore, (_, _) async => const []),
        () => 'Ali',
      ),
      _NoOcr(),
    );
    addTearDown(cubit.close);
    await cubit.sync(full: true);
    expect(cubit.state.items, isEmpty);

    // Written by the kitchen scanner meanwhile.
    await scannerPost(1, 'add', _rice);
    await cubit.sync(full: true);
    expect(cubit.state.items.single.name, 'Reis');
    expect(cubit.state.error, isNull);
    expect(cubit.state.running, isFalse);

    await lastStore.writeSheet(sheet.url.toString(), 'wrong');
    await cubit.sync(full: true);
    expect(cubit.state.error, SheetError.auth);
    // What was there stays.
    expect(cubit.state.items.single.name, 'Reis');
  });

  test('scanner to sheet to pantry to cook to snapshot', () async {
    // Retried scan, scanner bounce, someone else's scan, a used-up pack.
    expect((await scannerPost(1, 'add', _rice))['duplicate'], false);
    expect((await scannerPost(1, 'add', _rice))['duplicate'], true);
    await scannerPost(2, 'add', _rice, second: 1);
    await scannerPost(3, 'add', _rice, second: 10);
    await scannerPost(4, 'add', _milk, second: 20, owner: 'Simon');
    await scannerPost(5, 'add', _milk, second: 30);
    await scannerPost(6, 'remove', _milk, second: 40);
    await scannerPost(7, 'remove', _milk, second: 50);

    final phone = await install();
    expect(await phone.sync(), isTrue);
    final rice = phone.inventory().single;
    expect(rice.product?.name, 'Reis');
    expect(rice.packs, [1.0, 1.0]);

    final cook = await phone.cook(_curry, 2);
    expect(cook!.used, {_rice: 0.25});
    await phone.sync();
    expect(sheet.cooked, hasLength(1));
    expect(phone.inventory().single.packs, [0.75, 1.0]);

    // Another pull and a reinstall see the cook once.
    await phone.sync(full: true);
    final reinstalled = await install();
    await reinstalled.sync();
    for (final p in [phone, reinstalled]) {
      expect(p.inventory().single.packs, [0.75, 1.0]);
    }

    final snapshot = sheet.snapshots.last;
    expect(snapshot.keys.toSet(), {
      'token',
      'action',
      'user',
      'inventory',
      'recipes',
      'plan',
      'generatedAt',
    });
    expect(snapshot['inventory'], [containsPair('packs', 1.75)]);
    expect((snapshot['recipes'] as List).single['missing'], ['Salz']);
    expect(jsonEncode(snapshot), isNot(contains('Simon')));
  });

  test('an own add made offline reaches the sheet once', () async {
    final phone = await install();
    await phone.record(_rice, add: true);
    expect(phone.inventory().single.packs, [1.0]);
    await phone.sync();
    await phone.sync();
    expect(sheet.scans, hasLength(1));
    expect(sheet.scans.single['device'], startsWith('app-'));
  });

  test('a refused record stays pending and does not block the rest', () async {
    final phone = await install();
    await phone.record('bad barcode', add: true);
    await phone.record(_rice, add: true);
    expect(await phone.sync(), isTrue);
    expect(sheet.scans.map((e) => e['barcode']), [_rice]);
    expect(lastStore.pendingEvents.map((e) => e.barcode), ['bad barcode']);
  });

  test(
    'undo puts a cook back and the snapshot is only sent on change',
    () async {
      await scannerPost(1, 'add', _rice);
      final phone = await install();
      await phone.sync();
      final cook = await phone.cook(_curry, 4);
      await phone.undo(cook!);
      await phone.sync();
      expect(phone.inventory().single.packs, [1.0]);
      expect(sheet.cooked.map((c) => c['undoes']), [null, cook.id]);
      final sent = sheet.snapshots.length;
      await phone.sync();
      expect(sheet.snapshots, hasLength(sent));
    },
  );

  test('a receipt reaches the sheet once and a reinstall sees it', () async {
    final receipt = File(
      'test/fixtures/store_prices/ocr/rewe.txt',
    ).readAsStringSync();
    ReceiptImport importer() => ReceiptImport(
      lastStore,
      ReceiptMatcher(lastStore, (_, _) async => const []),
      () => 'Ali',
    );
    final phone = await install();
    final draft = await importer().read(receipt);
    expect(await importer().apply(draft), 5);
    await phone.sync();
    await phone.sync();
    expect(sheet.bons, hasLength(1));
    expect(sheet.scans, hasLength(5));
    expect(phone.inventory().map((i) => i.name), contains('BANANE'));

    final reinstalled = await install();
    await reinstalled.sync();
    final again = await importer().read(receipt);
    expect(again.duplicate, isTrue);
    expect(await importer().apply(again), isNull);
    expect(reinstalled.inventory().fold<double>(0, (s, i) => s + i.amount), 5);
  });

  test('a receipt imported on two phones before a sync counts once', () async {
    final receipt = File(
      'test/fixtures/store_prices/ocr/rewe.txt',
    ).readAsStringSync();
    Future<PantryService> importOn({required int ticked}) async {
      final phone = await install();
      final importer = ReceiptImport(
        lastStore,
        ReceiptMatcher(lastStore, (_, _) async => const []),
        () => 'Ali',
      );
      final draft = await importer.read(receipt);
      for (final row in draft.rows.skip(ticked)) {
        row.checked = false;
      }
      await importer.apply(draft);
      return phone;
    }

    final a = await importOn(ticked: 2);
    final b = await importOn(ticked: 99);
    await a.sync();
    await b.sync();
    expect(sheet.scans, hasLength(2));
    expect(b.inventory().fold<double>(0, (s, i) => s + i.amount), 2);
  });

  test('a wrong token is an auth error', () async {
    await expectLater(
      SheetClient(sheet.url, 'nope', client).call('events', {
        'since': {'scans': 0, 'cooked': 0},
      }),
      throwsA(
        isA<SheetException>().having((e) => e.kind, 'kind', SheetError.auth),
      ),
    );
  });
}
