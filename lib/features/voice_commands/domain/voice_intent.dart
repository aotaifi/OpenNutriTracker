import 'package:equatable/equatable.dart';

/// A recipe the user can refer to by voice.
class VoiceRecipeCandidate extends Equatable {
  final String id;
  final String name;

  /// Other names the user says for it ("Tikka", "das Curry").
  final List<String> aliases;

  const VoiceRecipeCandidate({
    required this.id,
    required this.name,
    this.aliases = const [],
  });

  @override
  List<Object?> get props => [id, name, aliases];
}

/// A recipe recognized in a transcript, with how sure the match is (0..1).
class RecipeMatch extends Equatable {
  final VoiceRecipeCandidate recipe;
  final double score;

  const RecipeMatch({required this.recipe, required this.score});

  @override
  List<Object?> get props => [recipe, score];
}

/// Meal slots a voice command can name.
enum VoiceMealSlot { breakfast, lunch, dinner, snack }

/// One thing eaten, as said in a [LogMealsIntent].
sealed class VoiceMealItem extends Equatable {
  const VoiceMealItem();
}

/// A saved recipe.
class RecipeMealItem extends VoiceMealItem {
  final RecipeMatch match;

  /// Null when no amount was said (the caller picks its default).
  final double? portions;

  const RecipeMealItem(this.match, {this.portions});

  @override
  List<Object?> get props => [match, portions];
}

/// A name that fits no recipe confidently. [candidates] are the closest
/// recipes (best first, possibly none) for the user to pick from.
class AmbiguousMealItem extends VoiceMealItem {
  final String heard;
  final List<RecipeMatch> candidates;
  final double? portions;

  const AmbiguousMealItem(this.heard, this.candidates, {this.portions});

  @override
  List<Object?> get props => [heard, candidates, portions];
}

/// "Übliches Frühstück" / "usual breakfast": whatever the user usually
/// logs for that slot. [slot] is null for a plain "das Übliche".
class UsualMealItem extends VoiceMealItem {
  final VoiceMealSlot? slot;

  const UsualMealItem(this.slot);

  @override
  List<Object?> get props => [slot];
}

/// What a voice command asks the app to do.
sealed class VoiceIntent extends Equatable {
  /// The transcript the intent was read from.
  final String transcript;

  const VoiceIntent(this.transcript);
}

/// "Heute Chicken Tikka gegessen, zwei Portionen": one recipe was cooked
/// and eaten.
class LogCookedIntent extends VoiceIntent {
  final RecipeMatch recipe;

  /// Null when no amount was said.
  final double? portions;

  /// 0 = today, -1 = yesterday, ...
  final int dayOffset;
  final VoiceMealSlot? slot;

  const LogCookedIntent(
    super.transcript, {
    required this.recipe,
    this.portions,
    this.dayOffset = 0,
    this.slot,
  });

  @override
  List<Object?> get props => [transcript, recipe, portions, dayOffset, slot];
}

/// "Übliches Frühstück und Chicken Tikka": several things eaten.
class LogMealsIntent extends VoiceIntent {
  final List<VoiceMealItem> meals;
  final int dayOffset;

  /// The slot named outside the usual-meal items, for the other items and
  /// a plain "das Übliche".
  final VoiceMealSlot? slot;

  const LogMealsIntent(
    super.transcript, {
    required this.meals,
    this.dayOffset = 0,
    this.slot,
  });

  @override
  List<Object?> get props => [transcript, meals, dayOffset, slot];
}

/// "Was kochen wir heute?"
class SuggestRecipeIntent extends VoiceIntent {
  final VoiceMealSlot? slot;
  final int dayOffset;

  const SuggestRecipeIntent(super.transcript, {this.slot, this.dayOffset = 0});

  @override
  List<Object?> get props => [transcript, slot, dayOffset];
}

/// "Setz Chicken Tikka und Milch auf die Einkaufsliste".
class AddToShoppingListIntent extends VoiceIntent {
  /// Recipes whose ingredients should go on the list.
  final List<RecipeMatch> recipes;

  /// Anything else that was named, as heard ("milch").
  final List<String> items;

  const AddToShoppingListIntent(
    super.transcript, {
    this.recipes = const [],
    this.items = const [],
  });

  @override
  List<Object?> get props => [transcript, recipes, items];
}

/// "Banane, 150 Gramm": foods that are not recipes, as text for the food
/// search ("banane 150 g, 2 eier"). Logged only after the user has
/// reviewed what the search matched.
class LogFoodsIntent extends VoiceIntent {
  final String foods;
  final int dayOffset;
  final VoiceMealSlot? slot;

  const LogFoodsIntent(
    super.transcript, {
    required this.foods,
    this.dayOffset = 0,
    this.slot,
  });

  @override
  List<Object?> get props => [transcript, foods, dayOffset, slot];
}

/// Nothing recognizable; the caller may ask again or try an
/// `LlmIntentParser`.
class UnknownIntent extends VoiceIntent {
  const UnknownIntent(super.transcript);

  @override
  List<Object?> get props => [transcript];
}
