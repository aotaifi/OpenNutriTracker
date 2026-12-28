// Browser preview entry point (web build hosted as a static page).
//
// Boots the normal app with locally seeded German demo data and swaps every
// network-backed dependency for an offline stand-in: the preview page may
// not contact any other host.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:opennutritracker/core/data/data_source/user_data_source.dart';
import 'package:opennutritracker/core/data/repository/config_repository.dart';
import 'package:opennutritracker/core/domain/entity/profile_entity.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/core/domain/entity/recipe_ingredient_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_gender_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_pal_entity.dart';
import 'package:opennutritracker/core/domain/entity/user_weight_goal_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/add_user_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_profiles_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/save_recipe_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/update_profile_usecase.dart';
import 'package:opennutritracker/core/utils/hive_db_provider.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/logger_config.dart';
import 'package:opennutritracker/core/utils/url_const.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/features/recipes/domain/usecase/log_recipe_portion_usecase.dart';
import 'package:opennutritracker/features/store_prices/data/data_source/store_price_cache_data_source.dart';
import 'package:opennutritracker/features/store_prices/data/repository/store_price_repository.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/store_price_provider.dart';
import 'package:opennutritracker/features/sync/data/share_sync_store.dart';
import 'package:opennutritracker/features/sync/domain/entity/share_members.dart';
import 'package:opennutritracker/features/sync/domain/entity/sync_documents.dart';
import 'package:opennutritracker/features/sync/domain/sync_backend.dart';
import 'package:opennutritracker/features/sync/domain/usecase/sync_share_usecase.dart';
import 'package:opennutritracker/features/sync/presentation/share_sync_cubit.dart';
import 'package:opennutritracker/main.dart';

Future<void> main() =>
    runZonedGuarded(_main, (error, stack) {
      // Logged rather than fatal: a plugin without a web implementation must
      // not take the preview down.
      debugPrint('Preview: uncaught $error\n$stack');
    }) ??
    Future.value();

Future<void> _main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Dates the app formats without an explicit locale follow the preview's
  // German UI instead of the browser default.
  await initializeDateFormatting('de');
  Intl.defaultLocale = 'de';
  LoggerConfig.intiLogger();
  await initLocator();
  _installOfflineServices();

  if (!await locator<UserDataSource>().hasUserData()) {
    await _seed();
  }
  locator<ShareSyncCubit>().start();

  final configRepo = locator<ConfigRepository>();
  final config = await configRepo.getConfig();
  runAppWithChangeNotifiers(
    true,
    await configRepo.getConfigAppTheme(),
    const Locale('de'),
    config.usesKilojoules,
    config.useMaterialYou,
    config.accentColor,
  );
}

// --- Offline stand-ins -----------------------------------------------------

void _installOfflineServices() {
  locator.allowReassignment = true;
  locator.registerLazySingleton<http.Client>(() => _OfflineClient());
  locator.registerLazySingleton(
    () => StorePriceRepository([
      _CatalogProvider(StoreEntity.aldiSued),
      _CatalogProvider(StoreEntity.edeka),
    ], locator<StorePriceCacheDataSource>()),
  );
  final backend = _MemorySyncBackend()..seedPartnerWeek();
  locator.registerLazySingleton(
    () => ShareSyncCubit(
      locator<ShareSyncStore>(),
      locator<SyncShareUseCase>(),
      (_) => backend,
      locator<HiveDBProvider>().recipeBox.watch(),
    ),
  );
  locator.allowReassignment = false;
}

/// Fails every request at once instead of reaching for the network.
class _OfflineClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      Future.error(http.ClientException('Offline preview', request.url));
}

/// A folder tree held in memory, so a sync round trip succeeds offline.
class _MemorySyncBackend implements SyncBackend {
  final _docs = <String, (Map<String, dynamic>, String)>{};
  var _rev = 0;

  /// The other phone's cook days for this week, as if Simon had planned
  /// them already (the in-memory share starts empty on every page load).
  void seedPartnerWeek() {
    final now = DateTime.now();
    final plan = WeekPlan(
      weekStart: now,
      days: const {
        2: DayPlan(recipeIds: ['preview-chickentikkamasala']),
        4: DayPlan(recipeIds: ['preview-linsendal']),
        6: DayPlan(recipeIds: ['preview-chickentikkamasala']),
      },
    );
    _docs[SyncPaths.weekPlan(plan.id)] = (
      plan.toEnvelope(now: now).toJson(),
      '"${++_rev}"',
    );
  }

  @override
  Future<List<SyncEntry>> list(String folder) async => [
    for (final e in _docs.entries)
      if (e.key.startsWith('$folder/'))
        SyncEntry(path: e.key, etag: e.value.$2),
  ];

  @override
  Future<SyncDocument?> get(String path) async {
    final doc = _docs[path];
    return doc == null
        ? null
        : SyncDocument(path: path, json: doc.$1, etag: doc.$2);
  }

  @override
  Future<String?> put(
    String path,
    Map<String, dynamic> json, {
    String? ifMatch,
    bool createOnly = false,
  }) async {
    final existing = _docs[path];
    if ((createOnly && existing != null) ||
        (ifMatch != null && existing?.$2 != ifMatch)) {
      throw SyncConflictException(path);
    }
    final etag = '"${++_rev}"';
    _docs[path] = (json, etag);
    return etag;
  }

  @override
  Future<void> delete(String path, {String? ifMatch}) async =>
      _docs.remove(path);

  @override
  Future<void> ensureFolder(String folder) async {}
}

/// Serves the demo price list in place of the store APIs.
class _CatalogProvider implements StorePriceProvider {
  @override
  final StoreEntity store;

  _CatalogProvider(this.store);

  List<StoreProductEntity> get _items =>
      store == StoreEntity.aldiSued ? _aldiCatalog() : const [];

  @override
  Future<List<StoreProductEntity>> search(
    String query, {
    int limit = 24,
  }) async {
    final q = query.toLowerCase().trim();
    return _items
        .where((p) => q.isEmpty || p.name.toLowerCase().contains(q))
        .take(limit)
        .toList();
  }

  @override
  Future<StoreProductEntity?> fetchById(String productId) async =>
      _items.where((p) => p.productId == productId).firstOrNull;
}

// --- Demo data -------------------------------------------------------------

StoreProductEntity _aldi(
  String id,
  String name,
  String size,
  int cents,
  String brand,
  int perKgCents, {
  String unit = 'kg',
}) => StoreProductEntity(
  store: StoreEntity.aldiSued,
  productId: id,
  name: name,
  brand: brand,
  sellingSizeText: size,
  priceCents: cents,
  comparisonPriceText:
      '${(perKgCents / 100).toStringAsFixed(2).replaceAll('.', ',')} €/1 $unit',
  comparisonPriceCents: perKgCents,
  availability: StoreAvailability.available,
  availableFrom: null,
  fetchedAt: DateTime.now(),
);

List<StoreProductEntity> _aldiCatalog() => [
  _aldi(
    '4061458001',
    'Hähnchenbrustfilet',
    '600 g',
    699,
    'Meine Metzgerei',
    1165,
  ),
  _aldi('4061458002', 'Basmati-Reis', '1 kg', 229, 'Golden Sun', 229),
  _aldi(
    '4061458003',
    'Kokosmilch',
    '400 ml',
    129,
    'Asia Green Garden',
    323,
    unit: 'l',
  ),
  _aldi(
    '4061458004',
    'Tikka-Masala-Paste',
    '283 g',
    189,
    'Asia Green Garden',
    668,
  ),
  _aldi('4061458005', 'Zarte Haferflocken', '500 g', 69, 'Knusperone', 138),
  _aldi(
    '4061458006',
    'Frische Vollmilch 3,5 %',
    '1 l',
    115,
    'Milsani',
    115,
    unit: 'l',
  ),
  _aldi('4061458007', 'Bananen', '1 kg', 139, 'Natur Lieblinge', 139),
  _aldi('4061458008', 'Heidelbeeren', '250 g', 249, 'Natur Lieblinge', 996),
  _aldi('4061458009', 'Rote Linsen', '500 g', 179, 'Golden Sun', 358),
  _aldi('4061458010', 'Gehackte Tomaten', '400 g', 59, 'Cucina Nobile', 148),
  _aldi('4061458011', 'Zwiebeln', '1 kg', 119, 'Natur Lieblinge', 119),
  _aldi('4061458012', 'Spaghetti', '500 g', 79, 'Cucina Nobile', 158),
  _aldi('4061458013', 'Passierte Tomaten', '500 g', 65, 'Cucina Nobile', 130),
  _aldi('4061458014', 'Hartkäse gerieben', '200 g', 199, 'Cucina Nobile', 995),
];

MealEntity _food(
  String name,
  double kcal,
  double carbs,
  double fat,
  double protein,
) => MealEntity(
  code: 'preview-${name.toLowerCase().replaceAll(RegExp('[^a-z]'), '')}',
  name: name,
  url: null,
  mealQuantity: null,
  mealUnit: 'g',
  servingQuantity: null,
  servingUnit: null,
  servingSize: null,
  source: MealSourceEntity.custom,
  nutriments: MealNutrimentsEntity(
    energyKcal100: kcal,
    carbohydrates100: carbs,
    fat100: fat,
    proteins100: protein,
    sugars100: carbs * 0.2,
    saturatedFat100: fat * 0.3,
    fiber100: 2,
  ),
);

RecipeIngredientEntity _ing(
  MealEntity meal,
  double grams,
  String? aldiId, {
  String unit = 'g',
}) => RecipeIngredientEntity(
  snapshotMeal: meal,
  amount: grams,
  unit: unit,
  convertedAmountG: grams,
  storeLink: aldiId == null
      ? null
      : StoreProductLink(store: StoreEntity.aldiSued, productId: aldiId),
);

Future<void> _seed() async {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  await locator<AddUserUsecase>().addUser(
    UserEntity(
      birthday: DateTime(today.year - 31, 3, 9),
      heightCM: 180,
      weightKG: 82,
      gender: UserGenderEntity.male,
      goal: UserWeightGoalEntity.maintainWeight,
      pal: UserPALEntity.lowActive,
    ),
  );
  final active = locator<GetProfilesUsecase>().getActiveProfile();
  if (active != null) {
    await locator<UpdateProfileUsecase>().updateProfile(
      ProfileEntity(
        id: active.id,
        name: 'Ali',
        createdAt: active.createdAt,
        boxSuffix: active.boxSuffix,
        imagePath: null,
      ),
    );
  }
  final addConfig = locator<AddConfigUsecase>();
  await addConfig.setConfigDisclaimer(true);
  await addConfig.setConfigHasAcceptedPolicy(true);
  await addConfig.setConfigPolicyNoticeRevisionSeen(URLConst.policyRevision);
  await addConfig.setConfigHasAcceptedAnonymousData(false);
  await addConfig.setSelectedLocale('de');

  await locator<StorePriceCacheDataSource>().putAll(_aldiCatalog());

  final chicken = _food('Hähnchenbrust', 110, 0, 1.5, 23);
  final rice = _food('Basmati-Reis', 350, 78, 0.6, 8);
  final coconut = _food('Kokosmilch', 180, 3, 18, 1.6);
  final paste = _food('Tikka-Masala-Paste', 140, 12, 9, 2);
  final oats = _food('Haferflocken', 372, 59, 7, 13.5);
  final milk = _food('Vollmilch 3,5 %', 64, 4.8, 3.5, 3.3);
  final banana = _food('Banane', 93, 20, 0.2, 1.1);
  final berries = _food('Heidelbeeren', 57, 14, 0.3, 0.7);
  final lentils = _food('Rote Linsen', 340, 50, 1.5, 25);
  final tomatoes = _food('Gehackte Tomaten', 22, 3.5, 0.2, 1.1);
  final onion = _food('Zwiebel', 40, 9, 0.1, 1.1);
  final pasta = _food('Spaghetti', 357, 71, 1.5, 12.5);
  final passata = _food('Passierte Tomaten', 31, 5, 0.2, 1.4);
  final cheese = _food('Hartkäse gerieben', 390, 0, 29, 32);

  RecipeEntity recipe(
    String name,
    String description,
    List<RecipeIngredientEntity> ingredients,
    int servings,
    List<String> tags, {
    bool shared = false,
  }) => RecipeEntity(
    id: 'preview-${name.toLowerCase().replaceAll(RegExp('[^a-z]'), '')}',
    name: name,
    description: description,
    ingredients: ingredients,
    totalWeightG: 0,
    aggregatedNutrimentsPer100: MealNutrimentsEntity.empty(),
    createdAt: now,
    updatedAt: now,
    servingsCount: servings,
    tags: tags,
    shared: shared,
  );

  final save = locator<SaveRecipeUseCase>();
  final tikka = await save.save(
    recipe(
      'Chicken Tikka Masala',
      'Mit Basmati-Reis, mild-cremig.',
      [
        _ing(chicken, 600, '4061458001'),
        _ing(rice, 300, '4061458002'),
        _ing(coconut, 400, '4061458003', unit: 'ml'),
        _ing(paste, 140, '4061458004'),
        _ing(onion, 150, '4061458011'),
      ],
      4,
      const ['Abendessen'],
      shared: true,
    ),
  );
  final oatmeal = await save.save(
    recipe(
      'Haferflocken-Frühstück',
      'Mit Banane und Heidelbeeren.',
      [
        _ing(oats, 70, '4061458005'),
        _ing(milk, 250, '4061458006', unit: 'ml'),
        _ing(banana, 100, '4061458007'),
        _ing(berries, 60, '4061458008'),
      ],
      1,
      const ['Frühstück', 'vegetarisch'],
    ),
  );
  final dal = await save.save(
    recipe(
      'Linsen-Dal',
      'Rote Linsen mit Tomaten und Kokosmilch.',
      [
        _ing(lentils, 250, '4061458009'),
        _ing(tomatoes, 400, '4061458010'),
        _ing(coconut, 200, '4061458003', unit: 'ml'),
        _ing(onion, 100, '4061458011'),
        _ing(rice, 200, '4061458002'),
      ],
      4,
      const ['vegan'],
    ),
  );
  final pastaDish = await save.save(
    recipe(
      'Pasta mit Tomatensoße',
      'Schnell, mit Hartkäse.',
      [
        _ing(pasta, 500, '4061458012'),
        _ing(passata, 500, '4061458013'),
        _ing(onion, 80, '4061458011'),
        _ing(cheese, 60, '4061458014'),
      ],
      4,
      const ['vegetarisch'],
    ),
  );

  final logPortion = locator<LogRecipePortionUseCase>();
  await logPortion.log(
    oatmeal,
    today.add(const Duration(hours: 7, minutes: 45)),
  );
  await logPortion.log(dal, today.add(const Duration(hours: 12, minutes: 30)));
  if (now.hour >= 19) {
    await logPortion.log(tikka, today.add(const Duration(hours: 19)));
  }

  final store = locator<ShareSyncStore>();
  await store.writeLink('https://cloud.example.org/s/demo', '');
  await store.setMembers(const ShareMembers(names: ['Ali', 'Simon']));
  await store.putWeekPlan(
    WeekPlan(
      weekStart: today,
      days: {
        1: DayPlan(recipeIds: [pastaDish.id]),
        2: DayPlan(recipeIds: [tikka.id]),
        3: DayPlan(recipeIds: [dal.id]),
        4: DayPlan(recipeIds: [tikka.id]),
        5: DayPlan(recipeIds: [pastaDish.id]),
        6: DayPlan(recipeIds: [dal.id]),
      },
    ),
    now: now,
  );
}
