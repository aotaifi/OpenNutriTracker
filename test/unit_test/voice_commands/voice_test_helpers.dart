import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';

MealNutrimentsEntity nutriments({double? kcal100, double? protein100}) =>
    MealNutrimentsEntity(
      energyKcal100: kcal100,
      carbohydrates100: null,
      fat100: null,
      proteins100: protein100,
      sugars100: null,
      saturatedFat100: null,
      fiber100: null,
    );

MealEntity food(String name) => MealEntity(
  code: name,
  name: name,
  url: null,
  mealQuantity: null,
  mealUnit: 'g',
  servingQuantity: null,
  servingUnit: null,
  servingSize: null,
  nutriments: nutriments(kcal100: 100),
  source: MealSourceEntity.custom,
);

IntakeEntity intake(
  String name,
  DateTime at, {
  IntakeTypeEntity type = IntakeTypeEntity.breakfast,
  double amount = 100,
}) => IntakeEntity(
  id: '$name@$at',
  unit: 'g',
  amount: amount,
  type: type,
  meal: food(name),
  dateTime: at,
);

RecipeEntity recipe(
  String id, {
  String? name,
  double kcal100 = 100,
  double weightG = 1000,
  int? servings = 2,
}) => RecipeEntity(
  id: id,
  name: name ?? id,
  description: null,
  ingredients: const [],
  totalWeightG: weightG,
  aggregatedNutrimentsPer100: nutriments(kcal100: kcal100),
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  servingsCount: servings,
);
