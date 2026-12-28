import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/features/store_prices/data/data_source/cooked_recipe_log_data_source.dart';
import 'package:opennutritracker/features/store_prices/data/dbo/cooked_recipe_log_dbo.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/compute_recipe_cost_usecase.dart';
import 'package:uuid/uuid.dart';

/// Records "cooked today, N portions" with the cost of those portions.
class LogCookedRecipeUseCase {
  final CookedRecipeLogDataSource _dataSource;
  final String Function() _activeProfileId;

  LogCookedRecipeUseCase(this._dataSource, this._activeProfileId);

  /// Cost of [portions] portions. Without a servings count on the recipe
  /// one portion is taken as the whole recipe.
  static double portionFactor(RecipeEntity recipe, int portions) {
    final servings = recipe.servingsCount;
    if (servings == null || servings <= 0) return portions.toDouble();
    return portions / servings;
  }

  Future<CookedRecipeLogDBO> log(
    RecipeEntity recipe,
    RecipeCost cost, {
    required int portions,
    DateTime? cookedAt,
  }) async {
    final factor = portionFactor(recipe, portions);
    final known = (cost.knownCents * factor).round();
    final entry = CookedRecipeLogDBO(
      id: const Uuid().v4(),
      recipeId: recipe.id,
      recipeName: recipe.name,
      profileId: _activeProfileId(),
      cookedAt: cookedAt ?? DateTime.now(),
      portions: portions,
      totalCostCents: cost.isComplete ? known : null,
      knownCostCents: known,
      costComplete: cost.isComplete,
      pricesFetchedAt: cost.oldestFetchedAt,
    );
    await _dataSource.add(entry);
    return entry;
  }
}
