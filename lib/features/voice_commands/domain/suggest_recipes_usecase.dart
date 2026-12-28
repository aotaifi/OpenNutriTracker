import 'package:opennutritracker/core/data/repository/intake_repository.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_all_recipes_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_kcal_goal_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_tracked_day_usecase.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';
import 'package:opennutritracker/core/data/dbo/meal_dbo.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/compute_recipe_cost_usecase.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/get_recipe_price_quotes_usecase.dart';

class RecipeSuggestion {
  final RecipeEntity recipe;
  final double kcalPerPortion;

  /// Null when the recipe has no complete price.
  final double? proteinPerEuro;

  /// Null when never logged.
  final DateTime? lastEaten;

  const RecipeSuggestion({
    required this.recipe,
    required this.kcalPerPortion,
    this.proteinPerEuro,
    this.lastEaten,
  });
}

/// "Was kochen wir heute?": the user's recipes that best fit the calories
/// left today, give the most protein per euro and were not eaten lately.
class SuggestRecipesUseCase {
  final GetAllRecipesUseCase _recipes;
  final GetRecipePriceQuotesUseCase _quotes;
  final ComputeRecipeCostUseCase _cost;
  final IntakeRepository _intakes;
  final GetConfigUsecase _config;
  final GetTrackedDayUsecase _trackedDay;
  final GetKcalGoalUsecase _kcalGoal;

  SuggestRecipesUseCase(
    this._recipes,
    this._quotes,
    this._cost,
    this._intakes,
    this._config,
    this._trackedDay,
    this._kcalGoal,
  );

  Future<List<RecipeSuggestion>> suggest() async {
    final now = DateTime.now();
    final recipes = _recipes.getAll();
    // Cached prices only: a suggestion should not wait for the stores.
    final quotes = _quotes.cached(recipes);
    final lastEaten = <String, DateTime>{};
    for (final intake in await _intakes.getAllIntakesDBO()) {
      final code = intake.meal.code;
      if (intake.meal.source != MealSourceDBO.recipe || code == null) continue;
      final seen = lastEaten[code];
      if (seen == null || intake.dateTime.isAfter(seen)) {
        lastEaten[code] = intake.dateTime;
      }
    }
    final config = await _config.getConfig();
    final today = await _trackedDay.getTrackedDay(
      DayBoundaryCalc.currentLogicalDayMinutes(
        config.dayStartOffsetTotalMinutes,
      ),
    );
    final remaining = today != null
        ? today.calorieGoal - today.caloriesTracked
        : await _kcalGoal.getKcalGoal();
    return rank(
      [
        for (final recipe in recipes)
          RecipeSuggestion(
            recipe: recipe,
            kcalPerPortion: kcalPerPortion(recipe),
            proteinPerEuro: _cost
                .compute(recipe, quotes, now: now)
                .proteinPerEuro,
            lastEaten: lastEaten[recipe.id],
          ),
      ],
      remainingKcal: remaining,
      now: now,
    );
  }

  /// Without a servings count one portion is the whole recipe.
  static double kcalPerPortion(RecipeEntity recipe) {
    final kcal =
        (recipe.aggregatedNutrimentsPer100.energyKcal100 ?? 0) *
        recipe.totalWeightG /
        100;
    final servings = recipe.servingsCount;
    return servings != null && servings > 0 ? kcal / servings : kcal;
  }

  /// The best [limit] of [candidates]. Half the score is how closely a
  /// portion matches [remainingKcal]; a quarter is protein per euro
  /// relative to the best priced candidate (unpriced ones get the middle);
  /// a quarter is how long ago it was eaten, full after two weeks.
  static List<RecipeSuggestion> rank(
    List<RecipeSuggestion> candidates, {
    required double remainingKcal,
    required DateTime now,
    int limit = 3,
  }) {
    final bestValue = candidates
        .map((c) => c.proteinPerEuro ?? 0)
        .fold(0.0, (a, b) => a > b ? a : b);
    double score(RecipeSuggestion c) {
      final fit = remainingKcal <= 0
          ? 0.0
          : (1 - (c.kcalPerPortion - remainingKcal).abs() / remainingKcal)
                .clamp(0.0, 1.0);
      final value = c.proteinPerEuro == null || bestValue <= 0
          ? 0.5
          : c.proteinPerEuro! / bestValue;
      final eaten = c.lastEaten;
      final freshness = eaten == null
          ? 1.0
          : (now.difference(eaten).inDays / 14).clamp(0.0, 1.0);
      return 0.5 * fit + 0.25 * value + 0.25 * freshness;
    }

    final scored = [for (final c in candidates) (c, score(c))]
      ..sort(
        (a, b) => a.$2 != b.$2
            ? b.$2.compareTo(a.$2)
            : a.$1.recipe.name.compareTo(b.$1.recipe.name),
      );
    return [for (final (c, _) in scored.take(limit)) c];
  }
}
