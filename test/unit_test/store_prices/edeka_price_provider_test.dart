import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opennutritracker/features/store_prices/data/data_source/edeka_price_provider.dart';
import 'package:opennutritracker/features/store_prices/data/data_source/open_prices_data_source.dart';
import 'package:opennutritracker/features/store_prices/data/data_source/store_price_cache_data_source.dart';
import 'package:opennutritracker/features/store_prices/data/dbo/store_product_dbo.dart';
import 'package:opennutritracker/features/store_prices/data/data_source/broken_response_log.dart';
import 'package:opennutritracker/features/store_prices/data/ebon/pdf_text_extractor.dart';
import 'package:opennutritracker/features/store_prices/data/source_guard.dart';
import 'package:opennutritracker/features/store_prices/data/repository/store_price_repository.dart';
import 'package:opennutritracker/features/store_prices/domain/barcode_price_lookup.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/edeka_product_source.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_price_quote.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/store_price_provider.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/import_ebon_receipt_usecase.dart';

import '../../helpers/hive_test_setup.dart';
import 'store_price_test_helpers.dart';

/// Recorded from prices.openfoodfacts.org on 2026-12-28 (ODbL data).
final _openPricesFixture = File(
  'test/fixtures/store_prices/open_prices_edeka_8076800195057.json',
).readAsStringSync();

class _FakeExtractor implements PdfTextExtractor {
  String text = '';
  bool fail = false;

  @override
  Future<String> extractText(Uint8List pdfBytes) async {
    if (fail) throw const PdfTextExtractionException('broken');
    return text;
  }
}

void main() {
  group('Open Prices parsing', () {
    test('reads the recorded response', () {
      final observations = OpenPricesDataSource.parseResponse(
        _openPricesFixture,
      );
      expect(observations, hasLength(3));
      final newest = OpenPricesDataSource.onlyEdeka(observations).first;
      expect(newest.productCode, '8076800195057');
      expect(newest.productName, 'Spaghetti Nº5');
      expect(newest.productQuantityText, '500 g');
      expect(newest.priceCents, 69);
      expect(newest.priceWithoutDiscountCents, 79);
      expect(newest.regularPriceCents, 79);
      expect(newest.date, DateTime(2026, 12, 15));
      expect(newest.locationCity, 'Hamburg');
    });

    test('maps the newest price to an Edeka product', () {
      final newest = OpenPricesDataSource.onlyEdeka(
        OpenPricesDataSource.parseResponse(_openPricesFixture),
      ).first;
      final product = EdekaPriceProvider.toProduct(newest);
      expect(product.store, StoreEntity.edeka);
      expect(product.productId, 'op:8076800195057');
      expect(EdekaProductSource.of(product), EdekaProductSource.openPrices);
      expect(product.priceCents, 79);
      expect(product.packageSize?.baseAmount, 500);
      expect(product.fetchedAt, DateTime(2026, 12, 15));
    });

    test('skips unusable items and filters to German Edeka shops', () {
      Map<String, Object?> item(
        int id, {
        Object? price = 1.0,
        String? currency = 'EUR',
        String? date = '2026-12-01',
        String? created,
        String brand = 'EDEKA',
        String country = 'DE',
        String? pricePer,
      }) => {
        'id': id,
        'product_code': '4000000000001',
        'price': price,
        'currency': currency,
        'date': date,
        'created': created,
        'price_per': pricePer,
        'location': {
          'osm_name': brand,
          'osm_brand': brand,
          'osm_address_country_code': country,
        },
      };
      final body = jsonEncode({
        'items': [
          item(1),
          item(2, price: null),
          item(3, currency: 'USD'),
          item(4, date: null, created: '2026-12-20T10:00:00Z'),
          item(5, date: null),
          item(6, brand: 'REWE'),
          item(7, country: 'AT'),
          item(8, pricePer: 'KILOGRAM', date: '2026-11-01'),
          'not an object',
        ],
      });
      final parsed = OpenPricesDataSource.parseResponse(body);
      expect(parsed.map((o) => o.id), [1, 4, 6, 7, 8]);
      final edeka = OpenPricesDataSource.onlyEdeka(parsed);
      expect(edeka.map((o) => o.id), [4, 1, 8]);
      final perKg = EdekaPriceProvider.toProduct(edeka.last);
      expect(perKg.sellingSizeText, '1 kg');
    });

    test('rejects a body that is not a price page', () {
      expect(
        () => OpenPricesDataSource.parseResponse('[]'),
        throwsA(isA<StorePriceFormatException>()),
      );
      expect(
        () => OpenPricesDataSource.parseResponse('<html>'),
        throwsA(isA<StorePriceFormatException>()),
      );
    });

    test('queries by barcode, Edeka name and country', () {
      final uri = OpenPricesDataSource.edekaPricesUri('8076800195057');
      expect(uri.host, 'prices.openfoodfacts.org');
      expect(uri.path, '/api/v1/prices');
      expect(uri.queryParameters, {
        'product_code': '8076800195057',
        'location__osm_name__like': 'edeka',
        'location__osm_address_country_code': 'DE',
        'order_by': '-date',
        'size': '20',
      });
    });

    test('isBarcode accepts EAN-8/13 and rejects ids', () {
      expect(isBarcode('8076800195057'), isTrue);
      expect(isBarcode('40466309'), isTrue);
      expect(isBarcode('abc123'), isFalse);
      expect(isBarcode('12345'), isFalse);
      expect(isBarcode(null), isFalse);
    });
  });

  group('Edeka provider and receipt import', () {
    late Box<StoreProductDBO> box;
    late Box<String> failureBox;
    late BrokenResponseLog failureLog;
    late StorePriceCacheDataSource cache;
    late List<Uri> requests;
    late http.Response Function() respond;
    late EdekaPriceProvider provider;
    late StorePriceRepository repository;
    late _FakeExtractor extractor;
    late ImportEbonReceiptUseCase importer;

    setUpAll(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      Hive.init('.');
      registerHiveAdaptersOnce();
    });

    setUp(() async {
      box = await Hive.openBox<StoreProductDBO>(
        'edeka_test_${DateTime.now().microsecondsSinceEpoch}',
      );
      failureBox = await Hive.openBox<String>(
        'edeka_failures_${DateTime.now().microsecondsSinceEpoch}',
      );
      failureLog = BrokenResponseLog(failureBox);
      final guard = SourceGuard(log: failureLog);
      cache = StorePriceCacheDataSource(box);
      requests = [];
      respond = () => http.Response.bytes(
        utf8.encode(_openPricesFixture),
        200,
        headers: {'content-type': 'application/json'},
      );
      final client = MockClient((request) async {
        requests.add(request.url);
        return respond();
      });
      provider = EdekaPriceProvider(
        cache,
        OpenPricesDataSource(client),
        guard: guard,
      );
      repository = StorePriceRepository([provider], cache);
      extractor = _FakeExtractor();
      importer = ImportEbonReceiptUseCase(
        extractor,
        repository,
        guard: guard,
        now: () => testNow,
      );
    });

    tearDown(() async {
      await box.deleteFromDisk();
      await failureBox.deleteFromDisk();
    });

    test('imports receipt products dated at the purchase', () async {
      extractor.text = File(
        'test/fixtures/store_prices/ebon/basic.txt',
      ).readAsStringSync();
      final result = await importer.importPdf(Uint8List(0));
      expect(result.imported, hasLength(4));
      expect(result.dateMissing, isFalse);
      final oats = cache.get(StoreEntity.edeka, 'ebon:BIO HAFERFLOCKEN')!;
      expect(oats.priceCents, 129);
      expect(oats.fetchedAt, DateTime(2026, 12, 12, 18, 31));
      final cucumbers = cache.get(StoreEntity.edeka, 'ebon:GURKEN')!;
      expect(cucumbers.priceCents, 99);
      final bananas = cache.get(StoreEntity.edeka, 'ebon:BANANEN')!;
      expect(bananas.priceCents, 153);
      expect(bananas.packageSize?.baseAmount, 512);
      expect(bananas.comparisonPriceCents, 299);
      final milk = cache.get(StoreEntity.edeka, 'ebon:H-MILCH 3,5% 1L')!;
      expect(milk.packageSize?.baseAmount, 1000);
    });

    test('receipt prices age into stale like any other price', () async {
      extractor.text = 'BUTTER 2,29 A\n01.12.2026 10:00';
      await importer.importPdf(Uint8List(0));
      final quote = repository.cachedQuote(StoreEntity.edeka, 'ebon:BUTTER');
      expect(quote.isStale(now: DateTime(2026, 12, 2, 10)), isFalse);
      expect(quote.isStale(now: testNow), isTrue);
      expect(
        quote.isStale(
          now: testNow,
          policy: const PriceStalenessPolicy(maxAge: Duration(days: 60)),
        ),
        isFalse,
      );
    });

    test('an older receipt does not overwrite a newer price', () async {
      extractor.text = 'BUTTER 2,49 A\n10.12.2026 10:00';
      await importer.importPdf(Uint8List(0));
      extractor.text = 'BUTTER 1,99 A\nMEHL 0,79 A\n01.12.2026 10:00';
      final result = await importer.importPdf(Uint8List(0));
      expect(result.skippedOlder, 1);
      expect(result.imported.map((p) => p.name), ['MEHL']);
      expect(cache.get(StoreEntity.edeka, 'ebon:BUTTER')!.priceCents, 249);
    });

    test('falls back to the import time without a date', () async {
      extractor.text = 'BUTTER 2,29 A';
      final result = await importer.importPdf(Uint8List(0));
      expect(result.dateMissing, isTrue);
      expect(result.imported.single.fetchedAt, testNow);
    });

    test(
      'reports and logs unreadable PDFs and receipts without items',
      () async {
        extractor.fail = true;
        await expectLater(
          importer.importPdf(Uint8List(0)),
          throwsA(isA<EbonImportException>()),
        );
        extractor
          ..fail = false
          ..text = '   ';
        await expectLater(
          importer.importPdf(Uint8List(0)),
          throwsA(isA<EbonImportException>()),
        );
        extractor.text = 'EDEKA\nSUMME 0,00';
        await expectLater(
          importer.importPdf(Uint8List(0)),
          throwsA(isA<EbonImportException>()),
        );
        final logged = failureLog.entries(ImportEbonReceiptUseCase.source);
        expect(logged, hasLength(3));
        expect(logged.first['raw'], 'EDEKA\nSUMME 0,00');
        expect(logged.last.containsKey('raw'), isFalse);
      },
    );

    test('an implausible receipt price is not imported', () async {
      extractor.text = 'BUTTER 2,29 A\nKAVIAR 189,00 A\n01.12.2026 10:00';
      final result = await importer.importPdf(Uint8List(0));
      expect(result.imported.map((p) => p.name), ['BUTTER']);
      expect(cache.get(StoreEntity.edeka, 'ebon:KAVIAR'), isNull);
    });

    test('search finds imported products by abbreviated words', () async {
      extractor.text =
          'BIO HAFERFL. ZART 1,29 A\nH-MILCH 1L 1,19 A\n01.12.2026 10:00';
      await importer.importPdf(Uint8List(0));
      final results = await provider.search('Haferflocken bio');
      expect(results.map((p) => p.name), ['BIO HAFERFL. ZART']);
      expect(await provider.search('milch'), hasLength(1));
      expect(await provider.search('käse'), isEmpty);
      expect(await provider.search(' '), isEmpty);
      expect(requests, isEmpty);
    });

    test('ranks more matching words first, then newer prices', () {
      final products = [
        product('ebon:A', store: StoreEntity.edeka, name: 'BIO MILCH'),
        product(
          'ebon:B',
          store: StoreEntity.edeka,
          name: 'MILCH',
          fetchedAt: testNow.add(const Duration(days: 1)),
        ),
        product('ebon:C', store: StoreEntity.edeka, name: 'MILCHREIS'),
      ];
      expect(
        EdekaPriceProvider.rankLocal(
          products,
          'bio milch',
        ).map((p) => p.productId),
        ['ebon:A', 'ebon:B', 'ebon:C'],
      );
    });

    test('a barcode query asks Open Prices and caches the result', () async {
      final results = await repository.lookupBarcode(
        StoreEntity.edeka,
        '8076800195057',
      );
      expect(results.single.productId, 'op:8076800195057');
      expect(requests.single.queryParameters['product_code'], '8076800195057');
      expect(
        repository.cachedQuote(StoreEntity.edeka, 'op:8076800195057').product,
        results.single,
      );
      expect(repository.supportsBarcode(StoreEntity.edeka), isTrue);
      final viaSearch = await provider.search('8076800195057');
      expect(viaSearch.single.priceCents, 79);
    });

    test('refreshing an Open Prices product re-reads it', () async {
      final quote = await repository.refresh(
        StoreEntity.edeka,
        'op:8076800195057',
      );
      expect(quote.refreshFailed, isFalse);
      expect(quote.product?.priceCents, 79);
    });

    test('an Open Prices failure refreshes softly', () async {
      respond = () => http.Response('nope', 503);
      final quote = await repository.refresh(
        StoreEntity.edeka,
        'op:8076800195057',
      );
      expect(quote.refreshFailed, isTrue);
      expect(
        failureLog.entries(EdekaPriceProvider.openPricesSource).single['kind'],
        'http',
      );
    });

    test('refreshing a receipt product keeps the receipt price', () async {
      extractor.text = 'BUTTER 2,29 A\n01.12.2026 10:00';
      await importer.importPdf(Uint8List(0));
      final quote = await repository.refresh(StoreEntity.edeka, 'ebon:BUTTER');
      expect(quote.refreshFailed, isFalse);
      expect(quote.notListed, isFalse);
      expect(quote.product?.fetchedAt, DateTime(2026, 12, 1, 10));
      expect(requests, isEmpty);
    });

    test('ebon ids normalize case and spacing', () {
      expect(
        EdekaProductSource.ebonIdFor('  Bio  haferflocken '),
        'ebon:BIO HAFERFLOCKEN',
      );
      expect(EdekaProductSource.valueOf('op:123'), '123');
    });
  });
}
