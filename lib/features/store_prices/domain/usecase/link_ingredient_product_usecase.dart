import 'package:opennutritracker/core/data/repository/recipe_repository.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/core/domain/entity/recipe_ingredient_entity.dart';
import 'package:opennutritracker/features/store_prices/data/repository/store_price_repository.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';

/// Links (or, with a null product, unlinks) one recipe ingredient to a
/// store product. Nutrition is untouched, so the recipe is saved as is
/// rather than re-aggregated.
class LinkIngredientProductUseCase {
  final RecipeRepository _recipes;
  final StorePriceRepository _prices;

  LinkIngredientProductUseCase(this._recipes, this._prices);

  Future<RecipeEntity> link(
    RecipeEntity recipe,
    int ingredientIndex,
    StoreProductEntity? product,
  ) async {
    if (ingredientIndex < 0 || ingredientIndex >= recipe.ingredients.length) {
      throw RangeError.index(ingredientIndex, recipe.ingredients, 'index');
    }
    if (product != null) await _prices.cache(product);
    final ingredients = List<RecipeIngredientEntity>.from(recipe.ingredients);
    final old = ingredients[ingredientIndex];
    ingredients[ingredientIndex] = product == null
        ? old.copyWith(clearStoreLink: true)
        : old.copyWith(
            storeLink: StoreProductLink(
              store: product.store,
              productId: product.productId,
            ),
          );
    final updated = recipe.copyWith(
      ingredients: ingredients,
      updatedAt: DateTime.now(),
    );
    await _recipes.saveRecipe(updated);
    return updated;
  }
}
