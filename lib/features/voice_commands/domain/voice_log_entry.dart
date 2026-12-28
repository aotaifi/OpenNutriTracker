import 'package:equatable/equatable.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/core/utils/id_generator.dart';

/// One thing a voice command would put in the diary.
sealed class VoiceLogEntry extends Equatable {
  final IntakeTypeEntity type;

  const VoiceLogEntry(this.type);

  /// Whether [intakes] has anything to log.
  bool get isReady;

  /// The diary entries for [day], each with a new id.
  List<IntakeEntity> intakes(DateTime day);
}

class RecipeLogEntry extends VoiceLogEntry {
  final RecipeEntity recipe;
  final double portions;

  const RecipeLogEntry(this.recipe, this.portions, super.type);

  RecipeLogEntry withPortions(double portions) =>
      RecipeLogEntry(recipe, portions, type);

  @override
  bool get isReady => true;

  /// Without a servings count one portion is the whole recipe, as in the
  /// cooked-recipe log.
  @override
  List<IntakeEntity> intakes(DateTime day) {
    final servings = recipe.servingsCount;
    final hasServings = servings != null && servings > 0;
    return [
      IntakeEntity(
        id: IdGenerator.getUniqueID(),
        unit: hasServings ? 'serving' : 'g',
        amount: recipe.totalWeightG * portions / (hasServings ? servings : 1),
        type: type,
        meal: recipe.toMealEntity(),
        dateTime: day,
      ),
    ];
  }

  @override
  List<Object?> get props => [recipe, portions, type];
}

/// "Übliches Frühstück": [meals] as logged before, empty when unknown.
class UsualLogEntry extends VoiceLogEntry {
  final List<IntakeEntity> meals;

  const UsualLogEntry(this.meals, super.type);

  @override
  bool get isReady => meals.isNotEmpty;

  @override
  List<IntakeEntity> intakes(DateTime day) => [
    for (final meal in meals)
      IntakeEntity(
        id: IdGenerator.getUniqueID(),
        unit: meal.unit,
        amount: meal.amount,
        type: type,
        meal: meal.meal,
        dateTime: day,
      ),
  ];

  @override
  List<Object?> get props => [meals, type];
}

/// A recipe name that needs the user to pick one of [candidates].
class UnresolvedLogEntry extends VoiceLogEntry {
  final String heard;
  final List<RecipeEntity> candidates;
  final double portions;

  const UnresolvedLogEntry(
    this.heard,
    this.candidates,
    this.portions,
    super.type,
  );

  @override
  bool get isReady => false;

  @override
  List<IntakeEntity> intakes(DateTime day) => const [];

  @override
  List<Object?> get props => [heard, candidates, portions, type];
}
