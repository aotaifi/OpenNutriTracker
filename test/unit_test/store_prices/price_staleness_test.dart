import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_price_quote.dart';

import 'store_price_test_helpers.dart';

void main() {
  group('PriceStalenessPolicy', () {
    const policy = PriceStalenessPolicy();

    test('defaults to three days', () {
      expect(policy.maxAge, const Duration(days: 3));
    });

    test('fresh within the max age', () {
      final fetched = testNow.subtract(const Duration(days: 3));
      expect(policy.isStale(fetched, now: testNow), isFalse);
    });

    test('stale once older than the max age', () {
      final fetched = testNow.subtract(const Duration(days: 3, minutes: 1));
      expect(policy.isStale(fetched, now: testNow), isTrue);
    });

    test('stale right away when the refresh failed', () {
      expect(
        policy.isStale(testNow, now: testNow, refreshFailed: true),
        isTrue,
      );
    });

    test('custom max age', () {
      const daily = PriceStalenessPolicy(maxAge: Duration(days: 1));
      final fetched = testNow.subtract(const Duration(days: 2));
      expect(daily.isStale(fetched, now: testNow), isTrue);
    });
  });

  group('StorePriceQuote.isStale', () {
    test('no product is stale', () {
      expect(
        const StorePriceQuote(product: null).isStale(now: testNow),
        isTrue,
      );
    });

    test('a fresh product is not stale', () {
      expect(
        StorePriceQuote(product: product('p')).isStale(now: testNow),
        isFalse,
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

    test('an old product is stale', () {
      final old = product(
        'p',
        fetchedAt: testNow.subtract(const Duration(days: 10)),
      );
      expect(StorePriceQuote(product: old).isStale(now: testNow), isTrue);
    });
  });
}
