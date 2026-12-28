import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/features/store_prices/data/data_source/broken_response_log.dart';
import 'package:opennutritracker/features/store_prices/data/source_guard.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/store_price_provider.dart';

import 'store_price_test_helpers.dart';

void main() {
  late Box<String> box;
  late BrokenResponseLog log;
  late SourceGuard guard;

  setUpAll(() => Hive.init('.'));

  setUp(() async {
    box = await Hive.openBox<String>(
      'source_guard_test_${DateTime.now().microsecondsSinceEpoch}',
    );
    log = BrokenResponseLog(box, now: () => testNow);
    guard = SourceGuard(log: log);
  });

  tearDown(() => box.deleteFromDisk());

  Future<SourceResult<List<StoreProductEntity>>> run({
    Future<String> Function()? fetch,
    List<StoreProductEntity> Function(String)? parse,
  }) => guard.run(
    'test',
    fetch: fetch ?? () async => 'raw',
    parse: parse ?? (_) => const [],
  );

  test('ok passes plausible products through', () async {
    final products = [product('a', price: 129, size: '500 g')];
    final result = await run(parse: (_) => products);
    expect(result, isA<SourceOk<List<StoreProductEntity>>>());
    result as SourceOk<List<StoreProductEntity>>;
    expect(result.value, products);
    expect(result.warnings, isEmpty);
    expect(log.entries('test'), isEmpty);
  });

  test('maps transport failures', () async {
    final unreachable = await run(
      fetch: () => throw const StorePriceNetworkException('offline'),
    );
    expect((unreachable as SourceBroken).kind, SourceErrorKind.unreachable);

    final timeout = await run(fetch: () => throw TimeoutException('slow'));
    expect((timeout as SourceBroken).kind, SourceErrorKind.unreachable);

    final http = await run(
      fetch: () =>
          throw const StorePriceNetworkException('HTTP 503', statusCode: 503),
    );
    http as SourceBroken<List<StoreProductEntity>>;
    expect(http.kind, SourceErrorKind.http);
    expect(
      http.toException(),
      isA<StorePriceNetworkException>().having(
        (e) => e.statusCode,
        'statusCode',
        503,
      ),
    );
    expect(log.entries('test').map((e) => e['kind']), [
      'http',
      'unreachable',
      'unreachable',
    ]);
  });

  test('a format failure is logged with the raw response', () async {
    final result = await run(
      fetch: () async => '{"data": 1}',
      parse: (_) => throw const StorePriceFormatException('data', 'not a list'),
    );
    result as SourceBroken<List<StoreProductEntity>>;
    expect(result.kind, SourceErrorKind.format);
    expect(result.toException(), isA<StorePriceFormatException>());
    final entry = log.entries('test').single;
    expect(entry['raw'], '{"data": 1}');
    expect(entry['at'], testNow.toIso8601String());
  });

  group('plausibility', () {
    test('package price edges', () {
      bool ok(int cents) => SourceGuard.isPlausible(product('x', price: cents));
      expect(ok(4), isFalse);
      expect(ok(5), isTrue);
      expect(ok(5000), isTrue);
      expect(ok(5001), isFalse);
      expect(SourceGuard.isPlausible(product('x')), isTrue);
    });

    test('price per kg or litre', () {
      bool ok(int cents, String size) =>
          SourceGuard.isPlausible(product('x', price: cents, size: size));
      expect(ok(19, '1,5 l'), isTrue);
      expect(ok(5, '2 kg'), isFalse); // 2.5 cents per kg
      expect(ok(4999, '10 g'), isFalse); // 4999 euros per kg
      expect(ok(1000, '10 g'), isTrue); // 1000 euros per kg
      expect(ok(4999, '6 Stück'), isTrue);
    });

    test('a few implausible prices are dropped, not shown', () async {
      final result = await run(
        parse: (_) => [
          product('a', price: 129),
          product('b', price: 249),
          product('c', price: 99999, comparisonCents: 1, name: 'Wrong'),
        ],
      );
      result as SourceOk<List<StoreProductEntity>>;
      expect(result.value.map((p) => p.priceCents), [129, 249, null]);
      expect(result.value.last.comparisonPriceCents, isNull);
      expect(result.warnings.single, contains('Wrong'));
    });

    test('mostly implausible prices break the source', () async {
      final result = await run(
        parse: (_) => [
          product('a', price: 129),
          product('b', price: 1),
          product('c', price: 2),
          product('d'),
        ],
      );
      result as SourceBroken<List<StoreProductEntity>>;
      expect(result.kind, SourceErrorKind.implausible);
      expect(result.detail, startsWith('2 of 3 prices implausible'));
      expect(log.entries('test').single['raw'], 'raw');
    });
  });

  group('BrokenResponseLog', () {
    test('keeps the newest entries per source, capped', () async {
      for (var i = 0; i < 7; i++) {
        await log.record('aldi', SourceErrorKind.format, 'n$i', null);
      }
      await log.record('edeka', SourceErrorKind.http, 'other', null);
      final entries = log.entries('aldi');
      expect(entries, hasLength(BrokenResponseLog.maxEntriesPerSource));
      expect(entries.map((e) => e['detail']), ['n6', 'n5', 'n4', 'n3', 'n2']);
      expect(log.entries('edeka'), hasLength(1));
    });

    test('truncates large responses', () async {
      await log.record(
        'aldi',
        SourceErrorKind.format,
        'big',
        'x' * (BrokenResponseLog.maxRawChars + 100),
      );
      expect(
        (log.entries('aldi').single['raw'] as String).length,
        BrokenResponseLog.maxRawChars,
      );
    });
  });
}
