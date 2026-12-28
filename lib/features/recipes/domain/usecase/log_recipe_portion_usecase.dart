import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/core/domain/usecase/add_intake_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/add_tracked_day_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_kcal_goal_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_macro_goal_usecase.dart';
import 'package:opennutritracker/core/utils/id_generator.dart';
import 'package:opennutritracker/core/utils/meal_type_suggester.dart';
import 'package:opennutritracker/core/utils/tracked_day_lock.dart';

/// Logs one portion of a recipe into the active profile's diary, without
/// asking: after cooking it, or when the other person cooked it.
class LogRecipePortionUseCase {
  final AddIntakeUsecase _addIntake;
  final AddTrackedDayUsecase _addTrackedDay;
  final GetConfigUsecase _config;
  final GetKcalGoalUsecase _kcalGoal;
  final GetMacroGoalUsecase _macroGoal;

  /// Reloads the screens showing the diary.
  final void Function() _onLogged;

  LogRecipePortionUseCase(
    this._addIntake,
    this._addTrackedDay,
    this._config,
    this._kcalGoal,
    this._macroGoal,
    this._onLogged,
  );

  /// Grams of one portion; without a servings count the whole recipe.
  static double portionGrams(RecipeEntity recipe) {
    final servings = recipe.servingsCount;
    return servings == null || servings <= 0
        ? recipe.totalWeightG
        : recipe.totalWeightG / servings;
  }

  Future<void> log(RecipeEntity recipe, DateTime at) async {
    final intake = IntakeEntity(
      id: IdGenerator.getUniqueID(),
      unit: 'g',
      amount: portionGrams(recipe),
      // Filed like the add button suggests, never under a hidden meal.
      type: MealTypeSuggester.suggestFromTime(
        at,
        mealSharesPct: (await _config.getConfig()).mealKcalSharesPct,
      ),
      meal: recipe.toMealEntity(),
      dateTime: at,
    );
    await withTrackedDayLock(() async {
      await _addIntake.addIntake(intake);
      if (!await _addTrackedDay.hasTrackedDay(at)) {
        final kcal = await _kcalGoal.getKcalGoal();
        await _addTrackedDay.addNewTrackedDayIfAbsent(
          at,
          kcal,
          await _macroGoal.getCarbsGoal(kcal),
          await _macroGoal.getFatsGoal(kcal),
          await _macroGoal.getProteinsGoal(kcal),
        );
      }
      await _addTrackedDay.addDayCaloriesTracked(at, intake.totalKcal);
      await _addTrackedDay.addDayMacrosTracked(
        at,
        carbsTracked: intake.totalCarbsGram,
        fatTracked: intake.totalFatsGram,
        proteinTracked: intake.totalProteinsGram,
      );
    });
    _onLogged();
  }
}
