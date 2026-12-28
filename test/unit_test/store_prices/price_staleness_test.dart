import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_price_quote.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';

import 'store_price_test_helpers.dart';

void main() {
  group('StorePriceQuote.isStale', () {
    StorePriceQuote aged(
      Duration age, {
      StoreEntity store = StoreEntity.aldiSued,
      String id = 'p',
    }) => StorePriceQuote(
      product: product(id, store: store, fetchedAt: testNow.subtract(age)),
    );

    test('no product is stale', () {
      expect(
        const StorePriceQuote(product: null).isStale(now: testNow),
        isTrue,
      );
    });

    test('a live store price is fresh for three days', () {
      expect(aged(const Duration(days: 3)).isStale(now: testNow), isFalse);
      expect(
        aged(const Duration(days: 3, minutes: 1)).isStale(now: testNow),
        isTrue,
      );
    });

    test('receipt and Open Prices prices are fresh for 30 days', () {
      for (final id in ['ebon:BUTTER', 'op:4000000000001']) {
        expect(
          aged(
            const Duration(days: 30),
            store: StoreEntity.edeka,
            id: id,
          ).isStale(now: testNow),
          isFalse,
          reason: id,
        );
        expect(
          aged(
            const Duration(days: 31),
            store: StoreEntity.edeka,
            id: id,
          ).isStale(now: testNow),
          isTrue,
          reason: id,
        );
      }
    });

    test('a failed refresh makes even a fresh price stale', () {
      expect(
        StorePriceQuote(
          product: product('p'),
          refreshFailed: true,
        ).isStale(now: testNow),
        isTrue,
      );
    });

    test('a delisted product is stale', () {
      expect(
        StorePriceQuote(
          product: product('p'),
          notListed: true,
        ).isStale(now: testNow),
        isTrue,
      );
    });
  });
}
