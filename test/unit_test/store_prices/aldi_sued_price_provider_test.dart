import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opennutritracker/features/store_prices/data/data_source/aldi_sued_price_provider.dart';
import 'package:opennutritracker/features/store_prices/data/data_source/edeka_price_provider.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/package_size.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/store_price_provider.dart';

final _fetchedAt = DateTime(2026, 12, 28, 10);

String _fixture() => File(
  'test/fixtures/store_prices/aldi_sued_search_response.json',
).readAsStringSync();

Map<String, dynamic> _item({Object? price = _defaultPrice}) {
  final item = <String, dynamic>{
    'sku': '000000000000577773',
    'name': 'Bio-Haferflocken zart 500 g',
    'brandName': 'NUR NUR NATUR',
    'sellingSize': '500 g',
    'notForSale': true,
    'discontinued': false,
    'onSaleDate': null,
  };
  if (price != _missing) item['price'] = price;
  return item;
}

const _missing = Object();
const _defaultPrice = {
  'amount': 85,
  'amountRelevant': 85,
  'amountRelevantDisplay': '0,85 €',
  'comparison': 170,
  'comparisonDisplay': '1,70\u00a0€/1 kg',
  'currencyCode': 'EUR',
};

String _body(List<Object?> items) => jsonEncode({
  'meta': {
    'pagination': {'offset': 0, 'limit': 12, 'totalCount': items.length},
  },
  'data': items,
});

void main() {
  group('AldiSuedPriceProvider.parseSearchResponse (recorded fixture)', () {
    late List<StoreProductEntity> products;

    setUp(() {
      products = AldiSuedPriceProvider.parseSearchResponse(
        _fixture(),
        fetchedAt: _fetchedAt,
      );
    });

    test('parses every item', () {
      expect(products, hasLength(11));
      expect(products.every((p) => p.store == StoreEntity.aldiSued), isTrue);
      expect(products.every((p) => p.fetchedAt == _fetchedAt), isTrue);
    });

    test('maps price, size and comparison price of oats', () {
      final oats = products.firstWhere(
        (p) => p.productId == '000000000000577773',
      );
      expect(oats.name, 'Bio-Haferflocken zart 500 g');
      expect(oats.brand, 'NUR NUR NATUR');
      expect(oats.sellingSizeText, '500 g');
      expect(oats.priceCents, 85);
      expect(oats.comparisonPriceCents, 170);
      expect(oats.comparisonPriceText, '1,70 €/1 kg');
      expect(oats.packageSize, const PackageSize(QuantityDimension.mass, 500));
    });

    test('notForSale groceries stay available in store', () {
      final oats = products.firstWhere(
        (p) => p.productId == '000000000000577773',
      );
      expect(oats.availability, StoreAvailability.available);
      expect(oats.availableFrom, isNull);
    });

    test('a future onSaleDate means "available from"', () {
      final glass = products.firstWhere(
        (p) => p.productId == '000000000764743005',
      );
      expect(glass.availability, StoreAvailability.availableFrom);
      expect(glass.availableFrom, DateTime(2027, 1, 7));
    });

    test('an onSaleDate that has passed means available', () {
      final later = AldiSuedPriceProvider.parseSearchResponse(
        _fixture(),
        fetchedAt: DateTime(2027, 2, 1),
      );
      final glass = later.firstWhere(
        (p) => p.productId == '000000000764743005',
      );
      expect(glass.availability, StoreAvailability.available);
      expect(glass.availableFrom, isNull);
    });

    test('package size falls back to the name when sellingSize is null', () {
      final milk = products.firstWhere(
        (p) => p.productId == '000000000330654001',
      );
      expect(milk.sellingSizeText, isNull);
      expect(
        milk.packageSize,
        const PackageSize(QuantityDimension.volume, 1000),
      );
    });
  });

  group('AldiSuedPriceProvider.parseProduct edge cases', () {
    StoreProductEntity parse(Object? item) =>
        AldiSuedPriceProvider.parseProduct(item, fetchedAt: _fetchedAt);

    Matcher formatError(String field) => throwsA(
      isA<StorePriceFormatException>().having((e) => e.field, 'field', field),
    );

    test('a missing price object yields no price, not zero', () {
      final p = parse(_item(price: _missing));
      expect(p.priceCents, isNull);
      expect(p.comparisonPriceCents, isNull);
    });

    test('a null price yields no price', () {
      expect(parse(_item(price: null)).priceCents, isNull);
    });

    test('a renamed price amount is a typed error', () {
      expect(
        () => parse(_item(price: {'amountCents': 85, 'currencyCode': 'EUR'})),
        formatError('data[0].price.amount'),
      );
    });

    test('a non-integer amount is a typed error', () {
      expect(
        () => parse(_item(price: {'amount': '0,85', 'currencyCode': 'EUR'})),
        formatError('data[0].price.amount'),
      );
    });

    test('another currency is a typed error', () {
      expect(
        () => parse(_item(price: {'amount': 85, 'currencyCode': 'CHF'})),
        formatError('data[0].price.currencyCode'),
      );
    });

    test('a missing sku is a typed error', () {
      expect(() => parse(_item()..remove('sku')), formatError('data[0].sku'));
    });

    test('a missing name is a typed error', () {
      expect(() => parse(_item()..['name'] = ''), formatError('data[0].name'));
    });

    test('discontinued wins over everything else', () {
      final p = parse(
        _item()
          ..['discontinued'] = true
          ..['onSaleDate'] = '2027-01-07',
      );
      expect(p.availability, StoreAvailability.discontinued);
      expect(p.availableFrom, isNull);
    });

    test('a non-boolean discontinued flag is a typed error', () {
      expect(
        () => parse(_item()..['discontinued'] = 'no'),
        formatError('data[0].discontinued'),
      );
    });

    test('an unparseable onSaleDate is a typed error', () {
      expect(
        () => parse(_item()..['onSaleDate'] = 'next week'),
        formatError('data[0].onSaleDate'),
      );
    });

    test('a missing data list is a typed error', () {
      expect(
        () => AldiSuedPriceProvider.parseSearchResponse(
          jsonEncode({'items': []}),
          fetchedAt: _fetchedAt,
        ),
        formatError('data'),
      );
    });

    test('an error body is a typed error', () {
      expect(
        () => AldiSuedPriceProvider.parseSearchResponse(
          jsonEncode({
            'errors': [
              {'code': '3731', 'message': 'Page limit must be ...'},
            ],
          }),
          fetchedAt: _fetchedAt,
        ),
        formatError('errors'),
      );
    });

    test('non-JSON is a typed error', () {
      expect(
        () => AldiSuedPriceProvider.parseSearchResponse(
          '<html>',
          fetchedAt: _fetchedAt,
        ),
        formatError('body'),
      );
    });
  });

  group('AldiSuedPriceProvider requests', () {
    test('limit is rounded up to an accepted page size', () {
      expect(AldiSuedPriceProvider.normalizeLimit(1), 12);
      expect(AldiSuedPriceProvider.normalizeLimit(12), 12);
      expect(AldiSuedPriceProvider.normalizeLimit(13), 16);
      expect(AldiSuedPriceProvider.normalizeLimit(25), 30);
      expect(AldiSuedPriceProvider.normalizeLimit(500), 60);
    });

    test('search builds the v3 product-search URL', () async {
      late Uri requested;
      final provider = AldiSuedPriceProvider(
        MockClient((request) async {
          requested = request.url;
          return http.Response.bytes(utf8.encode(_body([_item()])), 200);
        }),
        now: () => _fetchedAt,
      );
      final results = await provider.search(' haferflocken ', limit: 20);
      expect(requested.host, 'api.aldi-sued.de');
      expect(requested.path, '/v3/product-search');
      expect(requested.queryParameters, {
        'q': 'haferflocken',
        'limit': '24',
        'offset': '0',
      });
      expect(results.single.priceCents, 85);
    });

    test('fetchById returns only the exact SKU', () async {
      final other = _item()..['sku'] = '000000000000577774';
      final provider = AldiSuedPriceProvider(
        MockClient(
          (_) async =>
              http.Response.bytes(utf8.encode(_body([other, _item()])), 200),
        ),
        now: () => _fetchedAt,
      );
      final p = await provider.fetchById('000000000000577773');
      expect(p?.productId, '000000000000577773');
      expect(await provider.fetchById('000000000000000001'), isNull);
    });

    test('a non-200 status is a network error', () async {
      final provider = AldiSuedPriceProvider(
        MockClient((_) async => http.Response('nope', 503)),
      );
      expect(
        () => provider.search('milch'),
        throwsA(
          isA<StorePriceNetworkException>().having(
            (e) => e.statusCode,
            'statusCode',
            503,
          ),
        ),
      );
    });

    test('a body that is not UTF-8 is a typed error', () async {
      final provider = AldiSuedPriceProvider(
        MockClient((_) async => http.Response.bytes([0xff, 0xfe, 0x7b], 200)),
      );
      expect(
        () => provider.search('milch'),
        throwsA(isA<StorePriceFormatException>()),
      );
    });

    test('a transport failure is a network error', () async {
      final provider = AldiSuedPriceProvider(
        MockClient((_) async => throw const SocketException('offline')),
      );
      expect(
        () => provider.search('milch'),
        throwsA(isA<StorePriceNetworkException>()),
      );
    });
  });

  test('Edeka is a not-supported stub', () async {
    const edeka = EdekaPriceProvider();
    expect(edeka.isSupported, isFalse);
    expect(
      () => edeka.search('milch'),
      throwsA(isA<StorePriceNotSupportedException>()),
    );
  });
}
