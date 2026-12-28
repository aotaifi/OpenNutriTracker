import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/core/data/data_source/recipe_data_source.dart';
import 'package:opennutritracker/core/data/dbo/recipe_dbo.dart';
import 'package:opennutritracker/core/data/repository/recipe_repository.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/features/store_prices/data/data_source/store_price_cache_data_source.dart';
import 'package:opennutritracker/features/store_prices/data/dbo/store_product_dbo.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/sync/data/share_sync_store.dart';
import 'package:opennutritracker/features/sync/domain/entity/share_members.dart';
import 'package:opennutritracker/features/sync/domain/entity/sync_documents.dart';
import 'package:opennutritracker/features/sync/domain/usecase/sync_share_usecase.dart';
import 'package:opennutritracker/features/sync/presentation/share_sync_cubit.dart';

import '../../helpers/fake_hive_db_provider.dart';
import '../../helpers/hive_test_setup.dart';
import 'fake_sync_backend.dart';

final _now = DateTime(2026, 12, 30, 19); // Wednesday, 2026-W53

RecipeEntity _recipe(
  String id, {
  bool shared = true,
  DateTime? updatedAt,
  String? name,
  String? imagePath,
}) => RecipeEntity(
  id: id,
  name: name ?? 'Recipe $id',
  description: null,
  ingredients: const [],
  totalWeightG: 800,
  aggregatedNutrimentsPer100: MealNutrimentsEntity.empty(),
  createdAt: DateTime(2026, 12, 1),
  updatedAt: updatedAt ?? DateTime(2026, 12, 1),
  servingsCount: 4,
  imagePath: imagePath,
  shared: shared,
);

StoreProductEntity _price(String name, int cents, DateTime at) =>
    StoreProductEntity(
      store: StoreEntity.edeka,
      productId: 'ebon:$name',
      name: name,
      brand: null,
      sellingSizeText: null,
      priceCents: cents,
      comparisonPriceText: null,
      comparisonPriceCents: null,
      availability: StoreAvailability.available,
      availableFrom: null,
      fetchedAt: at,
    );

class _MemoryStorage implements FlutterSecureStorage {
  final values = <String, String>{};

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final key = invocation.namedArguments[#key] as String;
    if (invocation.memberName == #write) {
      values[key] = invocation.namedArguments[#value] as String;
      return Future<void>.value();
    }
    return Future<String?>.value(values[key]);
  }
}

void main() {
  late Directory dir;
  late Box<String> stateBox;
  late Box<RecipeDBO> recipeBox;
  late Box<StoreProductDBO> priceBox;
  late ShareSyncStore store;
  late RecipeRepository recipes;
  late StorePriceCacheDataSource prices;
  late FakeSyncBackend backend;
  late List<(String, DateTime)> logged;
  late SyncShareUseCase sync;

  setUpAll(() => registerHiveAdaptersOnce());

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('share_sync_test');
    Hive.init(dir.path);
    stateBox = await Hive.openBox<String>('state');
    recipeBox = await Hive.openBox<RecipeDBO>('recipes');
    priceBox = await Hive.openBox<StoreProductDBO>('prices');
    store = ShareSyncStore(stateBox, _MemoryStorage());
    recipes = RecipeRepository(
      RecipeDataSource(FakeHiveDBProvider(recipeBox: recipeBox)),
    );
    prices = StorePriceCacheDataSource(priceBox);
    backend = FakeSyncBackend();
    logged = [];
    sync = SyncShareUseCase(
      store,
      recipes,
      prices,
      (recipe, at) async => logged.add((recipe.id, at)),
      now: () => _now,
    );
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  group('recipes', () {
    test('uploads shared recipes and keeps private ones local', () async {
      await recipes.saveRecipe(_recipe('a'));
      await recipes.saveRecipe(_recipe('b', shared: false));

      expect(await sync.run(backend), isEmpty);

      expect(backend.docs.keys, ['recipes/a.json']);
      expect(
        store.recipeVersion('a')?.etag,
        backend.docs['recipes/a.json']!.etag,
      );
    });

    test('imports the other person\'s recipes as shared, not hidden '
        'ones or ids that are private here', () async {
      final now = DateTime(2026, 12, 2);
      for (final id in ['new', 'hidden', 'mine']) {
        backend.seed(
          SyncPaths.recipe(id),
          RecipeSyncCodec.encode(_recipe(id), now: now).toJson(),
        );
      }
      await store.hideRecipe('hidden');
      await recipes.saveRecipe(_recipe('mine', shared: false, name: 'Private'));

      await sync.run(backend);

      expect(recipes.getRecipeById('new')?.shared, isTrue);
      expect(recipes.getRecipeById('hidden'), isNull);
      expect(recipes.getRecipeById('mine')?.name, 'Private');
      expect(recipes.getRecipeById('mine')?.shared, isFalse);
    });

    test(
      'a shared recipe deleted here stays gone after the next sync',
      () async {
        await recipes.saveRecipe(_recipe('a'));
        await sync.run(backend);

        await store.hideRecipe('a');
        await recipes.deleteRecipe('a');
        await sync.run(backend);

        expect(recipes.getRecipeById('a'), isNull);
        expect(backend.docs, contains('recipes/a.json'));
      },
    );

    test('pushes a local edit and only downloads changed documents', () async {
      await recipes.saveRecipe(_recipe('a'));
      await sync.run(backend);
      backend.gets.clear();

      await sync.run(backend);
      expect(backend.gets.where((p) => p.startsWith('recipes/')), isEmpty);

      await recipes.saveRecipe(
        _recipe('a', name: 'Edited', updatedAt: DateTime(2026, 12, 5)),
      );
      await sync.run(backend);

      expect(
        RecipeSyncCodec.decode(backend.docs['recipes/a.json']!.json).name,
        'Edited',
      );
    });

    test(
      'takes the other person\'s edit and keeps the photo of this phone',
      () async {
        await recipes.saveRecipe(
          _recipe('a', imagePath: 'recipe_images/a.webp'),
        );
        await sync.run(backend);

        backend.seed(
          'recipes/a.json',
          RecipeSyncCodec.encode(
            _recipe('a', name: 'Theirs', updatedAt: DateTime(2026, 12, 9)),
            now: _now,
          ).toJson(),
        );
        await sync.run(backend);

        final a = recipes.getRecipeById('a')!;
        expect(a.name, 'Theirs');
        expect(a.imagePath, 'recipe_images/a.webp');
      },
    );

    group('on a write conflict', () {
      setUp(() async {
        await recipes.saveRecipe(_recipe('a'));
        await sync.run(backend);
        await recipes.saveRecipe(
          _recipe('a', name: 'Mine', updatedAt: DateTime(2026, 12, 10)),
        );
      });

      void otherWritesFirst(DateTime theirUpdatedAt) {
        var once = true;
        backend.beforePut = (path) {
          if (!once) return;
          once = false;
          backend.seed(
            path,
            RecipeSyncCodec.encode(
              _recipe('a', name: 'Theirs', updatedAt: theirUpdatedAt),
              now: _now,
            ).toJson(),
          );
        };
      }

      test('re-reads and keeps the newer remote version', () async {
        otherWritesFirst(DateTime(2026, 12, 11));
        await sync.run(backend);

        expect(recipes.getRecipeById('a')!.name, 'Theirs');
        expect(
          RecipeSyncCodec.decode(backend.docs['recipes/a.json']!.json).name,
          'Theirs',
        );
      });

      test('re-reads and writes again when the local edit is newer', () async {
        otherWritesFirst(DateTime(2026, 12, 9));
        await sync.run(backend);

        expect(recipes.getRecipeById('a')!.name, 'Mine');
        expect(
          RecipeSyncCodec.decode(backend.docs['recipes/a.json']!.json).name,
          'Mine',
        );
      });

      test('keeps a recipe deleted here while the pass ran away', () async {
        otherWritesFirst(DateTime(2026, 12, 11));
        final seedTheirs = backend.beforePut!;
        backend.beforePut = (path) {
          seedTheirs(path);
          store.hideRecipe('a');
          recipes.deleteRecipe('a');
        };
        await sync.run(backend);

        expect(recipes.getRecipeById('a'), isNull);
      });
    });

    test('skips an unreadable document and leaves local data alone', () async {
      await recipes.saveRecipe(_recipe('a', name: 'Local'));
      await sync.run(backend);
      backend.seed('recipes/a.json', {'format': 'something-else'});

      final skipped = await sync.run(backend);

      expect(skipped, hasLength(1));
      expect(skipped.single, startsWith('recipes/a.json'));
      expect(recipes.getRecipeById('a')!.name, 'Local');
      expect(backend.docs['recipes/a.json']!.json, {
        'format': 'something-else',
      });
    });
  });

  group('week plan', () {
    final weekId = WeekPlan.isoWeekId(_now);
    final path = SyncPaths.weekPlan(weekId);

    WeekPlan plan(Map<int, List<String>> days) => WeekPlan(
      weekStart: _now,
      days: {for (final e in days.entries) e.key: DayPlan(recipeIds: e.value)},
    );

    test('a new device takes the shared plan as it is', () async {
      backend.seed(
        path,
        plan({
          1: ['x'],
          2: ['y'],
        }).toEnvelope(now: _now).toJson(),
      );

      await sync.run(backend);

      expect(
        store.weekPlan(weekId),
        plan({
          1: ['x'],
          2: ['y'],
        }),
      );
      expect(backend.puts, isNot(contains(path)));
    });

    test(
      'merges own cook days from here with the other days from the share',
      () async {
        // Defaults: the first person (me) cooks Mon/Wed/Fri.
        backend.seed(
          path,
          plan({
            1: ['stale'],
            2: ['theirs'],
          }).toEnvelope(now: _now).toJson(),
        );
        await store.putWeekPlan(
          plan({
            3: ['mine'],
            2: ['ignored'],
          }),
          now: _now,
        );

        await sync.run(backend);

        final merged = plan({
          2: ['theirs'],
          3: ['mine'],
        });
        expect(store.weekPlan(weekId), merged);
        expect(WeekPlan.fromEnvelopeJson(backend.docs[path]!.json), merged);
      },
    );

    test('keeps own days edited while the pass ran', () async {
      await store.putWeekPlan(
        plan({
          1: ['mine'],
        }),
        now: _now,
      );
      backend.beforePut = (_) => store.putWeekPlan(
        plan({
          1: ['mine'],
          3: ['added'],
        }),
        now: _now,
      );

      await sync.run(backend);

      expect(
        store.weekPlan(weekId),
        plan({
          1: ['mine'],
          3: ['added'],
        }),
      );
    });

    test('skips a file that holds another week', () async {
      final other = WeekPlan(
        weekStart: DateTime(2026, 12, 14),
        days: const {
          2: DayPlan(recipeIds: ['x']),
        },
      );
      backend.seed(path, other.toEnvelope(now: _now).toJson());

      final skipped = await sync.run(backend);

      expect(skipped.single, startsWith(path));
      expect(store.weekPlan(weekId), isNull);
      expect(store.weekPlan(other.id), isNull);
    });

    test('mergeWeekPlan follows the weekday assignment', () {
      const simon = ShareMembers(names: ['Ali', 'Simon'], me: 1);
      final merged = SyncShareUseCase.mergeWeekPlan(
        plan({
          1: ['ali'],
          2: ['old'],
        }),
        plan({
          1: ['nope'],
          4: ['simon'],
        }),
        simon,
      );
      expect(
        merged,
        plan({
          1: ['ali'],
          4: ['simon'],
        }),
      );
    });
  });

  group('cooked events', () {
    CookedEvent event(String id, DateTime at) =>
        CookedEvent(id: id, recipeId: 'a', cookedAt: at);

    setUp(() async {
      await recipes.saveRecipe(_recipe('a'));
      await store.setCookedSince(DateTime(2026, 12, 29));
    });

    test('logs a portion once per event of the other phone', () async {
      final e = event('e1', DateTime(2026, 12, 30, 18));
      backend.seed(e.path, e.toEnvelope(now: _now).toJson());

      await sync.run(backend);
      await sync.run(backend);

      expect(logged, [('a', DateTime(2026, 12, 30, 18))]);
    });

    test('does not log events from before this device joined', () async {
      final old = event('old', DateTime(2026, 12, 28, 18));
      backend.seed(old.path, old.toEnvelope(now: _now).toJson());

      await sync.run(backend);

      expect(logged, isEmpty);
      expect(store.isCookedApplied('old'), isTrue);
    });

    test('logs a recipe that is hidden here from the share', () async {
      await sync.run(backend); // uploads recipe a
      await store.hideRecipe('a');
      await recipes.deleteRecipe('a');
      final e = event('e1', DateTime(2026, 12, 30, 12));
      backend.seed(e.path, e.toEnvelope(now: _now).toJson());

      await sync.run(backend);

      expect(logged.single.$1, 'a');
    });

    test('uploads own events without logging them here', () async {
      final own = event('own', DateTime(2026, 12, 30, 19));
      await store.addPendingCooked(own);

      await sync.run(backend);
      await sync.run(backend);

      expect(backend.docs, contains(own.path));
      expect(store.pendingCooked, isEmpty);
      expect(logged, isEmpty);
    });
  });

  group('receipt prices', () {
    test('uploads own receipt prices once and merges newer ones', () async {
      await prices.putAll([
        _price('MILCH', 119, DateTime(2026, 12, 20)),
        _price('BROT', 249, DateTime(2026, 12, 1)),
      ]);
      backend.seed(
        SyncPaths.devicePrices('other'),
        PriceSyncCodec.encode([
          _price('MILCH', 99, DateTime(2026, 12, 10)), // older: ignored
          _price('BROT', 279, DateTime(2026, 12, 15)), // newer: taken
          _price('EIER', 329, DateTime(2026, 12, 15)), // new: taken
        ], now: _now).toJson(),
      );

      await sync.run(backend);

      int? cents(String name) =>
          prices.get(StoreEntity.edeka, 'ebon:$name')?.priceCents;
      expect(cents('MILCH'), 119);
      expect(cents('BROT'), 279);
      expect(cents('EIER'), 329);
      final own = SyncPaths.devicePrices(await store.deviceId());
      expect(PriceSyncCodec.decode(backend.docs[own]!.json), hasLength(2));

      // The merged prices go into the own file once, then nothing changes.
      await sync.run(backend);
      backend.puts.clear();
      backend.gets.clear();
      await sync.run(backend);
      expect(backend.puts, isEmpty);
      expect(backend.gets.where((p) => p.startsWith('prices/')), isEmpty);
    });

    test('skips a price file with anything but receipt prices', () async {
      final envelope = PriceSyncCodec.encode([
        _price('MILCH', 99, DateTime(2026, 12, 15)),
      ], now: _now).toJson();
      ((envelope['data'] as Map)['products'] as List).add({
        'productId': 'op:4000000000000',
        'name': 'Milch',
        'priceCents': 1,
        'fetchedAt': _now.toUtc().toIso8601String(),
      });
      backend.seed(SyncPaths.devicePrices('other'), envelope);

      final skipped = await sync.run(backend);

      expect(skipped.single, startsWith(SyncPaths.devicePrices('other')));
      expect(prices.allFor(StoreEntity.edeka), isEmpty);
    });
  });

  group('recordCooked', () {
    late ShareSyncCubit cubit;

    setUp(() async {
      cubit = ShareSyncCubit(store, sync, (_) => backend, const Stream.empty());
      await store.writeLink('https://cloud.example.org/s/abc123', '');
      await store.putWeekPlan(
        WeekPlan(
          weekStart: _now,
          days: {
            _now.weekday: const DayPlan(recipeIds: ['planned']),
          },
        ),
        now: _now,
      );
    });

    tearDown(() => cubit.close());

    test('queues an event only for a shared recipe planned that day', () async {
      await cubit.recordCooked(_recipe('planned'), _now);
      await cubit.recordCooked(_recipe('unplanned'), _now);
      await cubit.recordCooked(_recipe('planned', shared: false), _now);
      await cubit.recordCooked(
        _recipe('planned'),
        _now.add(const Duration(days: 1)),
      );

      expect(store.pendingCooked.map((e) => e.recipeId), ['planned']);
    });

    test('queues nothing while sharing is off', () async {
      final offStore = ShareSyncStore(stateBox, _MemoryStorage());
      final off = ShareSyncCubit(
        offStore,
        sync,
        (_) => backend,
        const Stream.empty(),
      );
      await off.recordCooked(_recipe('planned'), _now);
      expect(offStore.pendingCooked, isEmpty);
      await off.close();
    });
  });
}
