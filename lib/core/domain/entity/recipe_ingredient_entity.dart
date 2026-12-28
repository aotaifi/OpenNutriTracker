import 'package:equatable/equatable.dart';
import 'package:opennutritracker/core/data/dbo/meal_dbo.dart';
import 'package:opennutritracker/core/data/dbo/recipe_ingredient_dbo.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';

/// Points a recipe ingredient at the store product it is bought as.
class StoreProductLink extends Equatable {
  final StoreEntity store;
  final String productId;

  const StoreProductLink({required this.store, required this.productId});

  String get key => StoreProductEntity.keyFor(store, productId);

  @override
  List<Object?> get props => [store, productId];
}

class RecipeIngredientEntity extends Equatable {
  final MealEntity snapshotMeal;
  final double amount;
  final String unit;
  final double convertedAmountG;

  /// Store product this ingredient is priced by. Null when unlinked.
  /// Nutrition always comes from [snapshotMeal], never from the store.
  final StoreProductLink? storeLink;

  const RecipeIngredientEntity({
    required this.snapshotMeal,
    required this.amount,
    required this.unit,
    required this.convertedAmountG,
    this.storeLink,
  });

  factory RecipeIngredientEntity.fromDBO(RecipeIngredientDBO dbo) {
    final store = StoreEntity.fromName(dbo.linkedStore);
    final productId = dbo.linkedProductId;
    return RecipeIngredientEntity(
      snapshotMeal: MealEntity.fromMealDBO(dbo.snapshotMeal),
      amount: dbo.amount,
      unit: dbo.unit,
      convertedAmountG: dbo.convertedAmountG,
      storeLink: store != null && productId != null && productId.isNotEmpty
          ? StoreProductLink(store: store, productId: productId)
          : null,
    );
  }

  RecipeIngredientDBO toDBO() {
    return RecipeIngredientDBO(
      snapshotMeal: MealDBO.fromMealEntity(snapshotMeal),
      amount: amount,
      unit: unit,
      convertedAmountG: convertedAmountG,
      linkedStore: storeLink?.store.name,
      linkedProductId: storeLink?.productId,
    );
  }

  RecipeIngredientEntity copyWith({
    MealEntity? snapshotMeal,
    double? amount,
    String? unit,
    double? convertedAmountG,
    StoreProductLink? storeLink,
    bool clearStoreLink = false,
  }) {
    return RecipeIngredientEntity(
      snapshotMeal: snapshotMeal ?? this.snapshotMeal,
      amount: amount ?? this.amount,
      unit: unit ?? this.unit,
      convertedAmountG: convertedAmountG ?? this.convertedAmountG,
      storeLink: clearStoreLink ? null : (storeLink ?? this.storeLink),
    );
  }

  @override
  List<Object?> get props => [
    snapshotMeal,
    amount,
    unit,
    convertedAmountG,
    storeLink,
  ];
}
