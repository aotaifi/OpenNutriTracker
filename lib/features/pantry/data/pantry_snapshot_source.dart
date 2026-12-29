import 'package:opennutritracker/core/data/repository/recipe_repository.dart';
import 'package:opennutritracker/core/domain/usecase/get_kcal_goal_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_macro_goal_usecase.dart';
import 'package:opennutritracker/features/pantry/domain/pantry_inventory.dart';
import 'package:opennutritracker/features/pantry/domain/pantry_snapshot.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/compute_recipe_cost_usecase.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/get_recipe_price_quotes_usecase.dart';
import 'package:opennutritracker/features/sync/data/share_sync_store.dart';
import 'package:opennutritracker/features/sync/domain/entity/sync_documents.dart';

/// Gathers recipes, cached prices, goals and this week's plan for
/// [PantrySnapshot]. Nothing from the diary.
class PantrySnapshotSource {
  final RecipeRepository _recipes;
  final GetRecipePriceQuotesUseCase _quotes;
  final ComputeRecipeCostUseCase _cost;
  final GetKcalGoalUsecase _kcal;
  final GetMacroGoalUsecase _macros;
  final ShareSyncStore _share;

  PantrySnapshotSource(
    this._recipes,
    this._quotes,
    this._cost,
    this._kcal,
    this._macros,
    this._share,
  );

  Future<Map<String, dynamic>> call(List<PantryItem> inventory) async {
    final now = DateTime.now();
    final recipes = _recipes.getAllRecipes()
      ..sort((a, b) => a.name.compareTo(b.name));
    final quotes = _quotes.cached(recipes);
    final kcal = await _kcal.getKcalGoal();
    final members = _share.members;
    final plan = _share.weekPlan(WeekPlan.isoWeekId(now));
    final names = {for (final r in recipes) r.id: r.name};
    return PantrySnapshot.build(
      user: members.myName,
      inventory: inventory,
      recipes: recipes,
      pricePerPortionCents: {
        for (final r in recipes)
          r.id: _cost.compute(r, quotes, now: now).perPortionCents,
      },
      goals: (
        kcal: kcal,
        carbs: await _macros.getCarbsGoal(kcal),
        fat: await _macros.getFatsGoal(kcal),
        protein: await _macros.getProteinsGoal(kcal),
      ),
      week: [
        if (plan != null)
          for (final MapEntry(key: weekday, value: day) in plan.days.entries)
            if (day.recipeIds.isNotEmpty)
              (
                date: DateTime(
                  plan.weekStart.year,
                  plan.weekStart.month,
                  plan.weekStart.day + weekday - 1,
                ),
                cook: day.cook ?? members.cookOf(weekday),
                recipes: [for (final id in day.recipeIds) names[id] ?? id],
              ),
      ]..sort((a, b) => a.date.compareTo(b.date)),
    );
  }
}
