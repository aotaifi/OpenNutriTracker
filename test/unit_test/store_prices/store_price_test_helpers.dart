import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/core/domain/entity/recipe_ingredient_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_price_quote.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';

final testNow = DateTime(2026, 12, 28, 12);

StoreProductEntity product(
  String id, {
  StoreEntity store = StoreEntity.aldiSued,
  String? name,
  String? size,
  int? price,
  String? comparisonText,
  int? comparisonCents,
  StoreAvailability availability = StoreAvailability.available,
  DateTime? fetchedAt,
}) => StoreProductEntity(
  store: store,
  productId: id,
  name: name ?? 'Product $id',
  brand: null,
  sellingSizeText: size,
  priceCents: price,
  comparisonPriceText: comparisonText,
  comparisonPriceCents: comparisonCents,
  availability: availability,
  availableFrom: null,
  fetchedAt: fetchedAt ?? testNow,
);

MealEntity meal(
  String name, {
  double? protein100,
  double? servingQuantity,
  String? servingUnit,
}) => MealEntity(
  code: name,
  name: name,
  url: null,
  mealQuantity: null,
  mealUnit: 'g',
  servingQuantity: servingQuantity,
  servingUnit: servingUnit,
  servingSize: null,
  nutriments: MealNutrimentsEntity(
    energyKcal100: null,
    carbohydrates100: null,
    fat100: null,
    proteins100: protein100,
    sugars100: null,
    saturatedFat100: null,
    fiber100: null,
  ),
  source: MealSourceEntity.custom,
);

RecipeIngredientEntity ingredient(
  String name,
  double amount,
  String unit, {
  StoreProductEntity? linkedTo,
  double? servingQuantity,
  String? servingUnit,
}) => RecipeIngredientEntity(
  snapshotMeal: meal(
    name,
    servingQuantity: servingQuantity,
    servingUnit: servingUnit,
  ),
  amount: amount,
  unit: unit,
  convertedAmountG: amount,
  storeLink: linkedTo == null
      ? null
      : StoreProductLink(store: linkedTo.store, productId: linkedTo.productId),
);

RecipeEntity recipe(
  List<RecipeIngredientEntity> ingredients, {
  String id = 'r1',
  int? servings,
  double? protein100,
  double totalWeightG = 1000,
}) => RecipeEntity(
  id: id,
  name: 'Recipe $id',
  description: null,
  ingredients: ingredients,
  totalWeightG: totalWeightG,
  aggregatedNutrimentsPer100: MealNutrimentsEntity(
    energyKcal100: null,
    carbohydrates100: null,
    fat100: null,
    proteins100: protein100,
    sugars100: null,
    saturatedFat100: null,
    fiber100: null,
  ),
  createdAt: testNow,
  updatedAt: testNow,
  servingsCount: servings,
);

Map<String, StorePriceQuote> quotesFor(
  List<StoreProductEntity> products, {
  bool refreshFailed = false,
}) => {
  for (final p in products)
    p.key: StorePriceQuote(product: p, refreshFailed: refreshFailed),
};
