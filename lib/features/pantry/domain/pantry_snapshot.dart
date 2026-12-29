import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/features/pantry/domain/pantry_inventory.dart';

/// One planned cook day of this week.
typedef PlannedDay = ({DateTime date, String? cook, List<String> recipes});

/// Nutrition goals of today.
typedef PantryGoals = ({double kcal, double carbs, double fat, double protein});

/// What the sheet shows the user's own ChatGPT: pantry, recipes with what
/// is missing for them, goals and this week's plan. Never the diary.
abstract final class PantrySnapshot {
  static Map<String, dynamic> build({
    required String user,
    required List<PantryItem> inventory,
    required List<RecipeEntity> recipes,
    Map<String, double?> pricePerPortionCents = const {},
    PantryGoals? goals,
    List<PlannedDay> week = const [],
  }) {
    final inStock = {for (final i in inventory) i.barcode};
    final stockNames = {
      for (final i in inventory)
        if (i.product?.name case final name?) name.toLowerCase(),
    };
    bool have(RecipeEntity r, int i) {
      final meal = r.ingredients[i].snapshotMeal;
      return inStock.contains(meal.code?.trim()) ||
          stockNames.contains(meal.name?.toLowerCase());
    }

    return {
      'user': user,
      'inventory': [
        for (final item in inventory)
          {
            'name': item.product?.name ?? '',
            'barcode': item.barcode,
            'packs': _round(item.amount),
            'packGrams': item.product?.packGrams,
            'kcal100': item.product?.kcal,
            'protein100': item.product?.protein,
            'carbs100': item.product?.carbs,
            'fat100': item.product?.fat,
          },
      ],
      'recipes': [
        for (final r in recipes)
          {
            'name': r.name,
            'servings': r.servingsCount,
            'kcalPerPortion': _perPortion(
              r,
              r.aggregatedNutrimentsPer100.energyKcal100,
            ),
            'proteinPerPortion': _perPortion(
              r,
              r.aggregatedNutrimentsPer100.proteins100,
            ),
            'pricePerPortion': switch (pricePerPortionCents[r.id]) {
              final cents? => _round(cents / 100),
              null => null,
            },
            'ingredients': [
              for (final i in r.ingredients)
                '${i.snapshotMeal.name ?? '?'} ${i.convertedAmountG.round()} g',
            ],
            'missing': [
              for (var i = 0; i < r.ingredients.length; i++)
                if (!have(r, i)) r.ingredients[i].snapshotMeal.name ?? '?',
            ],
          },
      ],
      'plan': {
        'kcal': goals?.kcal.round(),
        'carbs': goals?.carbs.round(),
        'fat': goals?.fat.round(),
        'protein': goals?.protein.round(),
        'days': [
          for (final d in week)
            {
              'date': d.date.toIso8601String().substring(0, 10),
              'cook': d.cook,
              'recipes': d.recipes,
            },
        ],
      },
    };
  }

  static double? _perPortion(RecipeEntity r, double? per100) {
    final servings = r.servingsCount;
    if (per100 == null) return null;
    final total = per100 * r.totalWeightG / 100;
    return _round(servings != null && servings > 0 ? total / servings : total);
  }

  static double _round(double v) => (v * 100).round() / 100;
}
