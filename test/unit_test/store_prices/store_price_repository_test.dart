import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/features/store_prices/data/data_source/store_price_cache_data_source.dart';
import 'package:opennutritracker/features/store_prices/data/dbo/store_product_dbo.dart';
import 'package:opennutritracker/features/store_prices/data/repository/store_price_repository.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/store_price_provider.dart';

import '../../helpers/hive_test_setup.dart';
import 'store_price_test_helpers.dart';

class _FakeProvider implements StorePriceProvider {
  StoreProductEntity? next;
  StorePriceException? error;
  List<StoreProductEntity> searchResults = const [];

  @override
  StoreEntity get store => StoreEntity.aldiSued;

  @override
  bool get isSupported => true;

  @override
  Future<StoreProductEntity?> fetchById(String productId) async {
    if (error != null) throw error!;
    return next;
  }

  @override
  Future<List<StoreProductEntity>> search(
    String query, {
    int limit = 24,
  }) async {
    if (error != null) throw error!;
    return searchResults;
  }
}

/// A store without a working provider.
class _UnsupportedProvider implements StorePriceProvider {
  @override
  StoreEntity get store => StoreEntity.edeka;

  @override
  bool get isSupported => false;

  @override
  Future<StoreProductEntity?> fetchById(String productId) =>
      Future.error(const StorePriceNotSupportedException(StoreEntity.edeka));

  @override
  Future<List<StoreProductEntity>> search(String query, {int limit = 24}) =>
      Future.error(const StorePriceNotSupportedException(StoreEntity.edeka));
}

void main() {
  late Box<StoreProductDBO> box;
  late _FakeProvider provider;
  late StorePriceRepository repository;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    Hive.init('.');
    registerHiveAdaptersOnce();
  });

  setUp(() async {
    box = await Hive.openBox<StoreProductDBO>(
      'store_price_test_${DateTime.now().microsecondsSinceEpoch}',
    );
    provider = _FakeProvider();
    repository = StorePriceRepository([
      provider,
      _UnsupportedProvider(),
    ], StorePriceCacheDataSource(box));
  });

  tearDown(() => box.deleteFromDisk());

  test('search caches the results', () async {
    provider.searchResults = [product('oats', size: '500 g', price: 85)];
    await repository.search(StoreEntity.aldiSued, 'hafer');
    final cached = repository.cachedQuote(StoreEntity.aldiSued, 'oats');
    expect(cached.product, provider.searchResults.single);
  });

  test('a successful refresh replaces the cached product', () async {
    final old = product(
      'oats',
      price: 79,
      fetchedAt: testNow.subtract(const Duration(days: 5)),
    );
    await repository.cache(old);
    provider.next = product('oats', price: 85);

    final quote = await repository.refresh(StoreEntity.aldiSued, 'oats');

    expect(quote.product!.priceCents, 85);
    expect(quote.refreshFailed, isFalse);
    expect(
      repository.cachedQuote(StoreEntity.aldiSued, 'oats').product!.priceCents,
      85,
    );
  });

  test('a failed refresh returns the cached product flagged', () async {
    final old = product('oats', price: 79);
    await repository.cache(old);
    provider.error = const StorePriceNetworkException('offline');

    final quote = await repository.refresh(StoreEntity.aldiSued, 'oats');

    expect(quote.product, old);
    expect(quote.refreshFailed, isTrue);
    expect(quote.isStale(now: testNow), isTrue);
  });

  test('a product the store no longer lists is flagged', () async {
    await repository.cache(product('oats', price: 79));
    provider.next = null;
    final quote = await repository.refresh(StoreEntity.aldiSued, 'oats');
    expect(quote.notListed, isTrue);
    expect(quote.product!.priceCents, 79);
  });

  test('cached products survive the Hive round trip intact', () async {
    final p = product(
      'glass',
      size: '1 l',
      price: 199,
      comparisonText: '1,99 €/1 l',
      comparisonCents: 199,
      availability: StoreAvailability.discontinued,
    );
    await repository.cache(p);
    expect(repository.cachedQuote(StoreEntity.aldiSued, 'glass').product, p);
  });

  test(
    'an unsupported store refreshes softly with the not-supported error',
    () async {
      expect(repository.isSupported(StoreEntity.edeka), isFalse);
      final quote = await repository.refresh(StoreEntity.edeka, 'x');
      expect(quote.refreshFailed, isTrue);
      expect(quote.product, isNull);
    },
  );

  test('an unregistered store is not supported', () async {
    expect(repository.stores, [StoreEntity.aldiSued, StoreEntity.edeka]);
    expect(repository.isSupported(StoreEntity.lidl), isFalse);
  });
}
