import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/features/voice_commands/domain/speech_to_text.dart';
import 'package:opennutritracker/features/voice_commands/domain/suggest_recipes_usecase.dart';
import 'package:opennutritracker/features/voice_commands/domain/usual_meal_usecase.dart';
import 'package:opennutritracker/features/voice_commands/domain/voice_intent.dart';
import 'package:opennutritracker/features/voice_commands/domain/voice_intent_parser.dart';
import 'package:opennutritracker/features/voice_commands/domain/voice_log_entry.dart';

sealed class VoiceCommandState extends Equatable {
  const VoiceCommandState();

  @override
  List<Object?> get props => [];
}

class VoiceListening extends VoiceCommandState {
  /// What was heard so far.
  final String text;

  const VoiceListening([this.text = '']);

  @override
  List<Object?> get props => [text];
}

class VoiceUnavailable extends VoiceCommandState {
  final bool permissionDenied;

  const VoiceUnavailable({required this.permissionDenied});

  @override
  List<Object?> get props => [permissionDenied];
}

class VoiceNotUnderstood extends VoiceCommandState {
  /// Empty when nothing was heard.
  final String transcript;

  const VoiceNotUnderstood(this.transcript);

  @override
  List<Object?> get props => [transcript];
}

/// Waiting for the user to log, change or drop [entries].
class VoiceConfirm extends VoiceCommandState {
  final List<VoiceLogEntry> entries;
  final DateTime day;

  const VoiceConfirm(this.entries, this.day);

  /// Nothing left to pick, and something to log.
  bool get canLog =>
      !entries.any((e) => e is UnresolvedLogEntry) &&
      entries.any((e) => e.isReady);

  @override
  List<Object?> get props => [entries, day];
}

class VoiceSuggestions extends VoiceCommandState {
  final List<RecipeSuggestion> suggestions;

  /// The meal a picked suggestion is logged as.
  final IntakeTypeEntity type;

  const VoiceSuggestions(this.suggestions, this.type);

  @override
  List<Object?> get props => [suggestions, type];
}

class VoiceShoppingList extends VoiceCommandState {
  final List<RecipeEntity> recipes;

  /// Named items that are not recipes, as heard.
  final List<String> unknown;

  const VoiceShoppingList(this.recipes, this.unknown);

  @override
  List<Object?> get props => [recipes, unknown];
}

/// Foods for the food search and its review screen.
class VoiceFoods extends VoiceCommandState {
  final String foods;
  final DateTime day;
  final IntakeTypeEntity type;

  const VoiceFoods(this.foods, this.day, this.type);

  @override
  List<Object?> get props => [foods, day, type];
}

class VoiceLogged extends VoiceCommandState {
  final List<IntakeEntity> intakes;

  const VoiceLogged(this.intakes);

  @override
  List<Object?> get props => [intakes];
}

/// One voice command, from listening to a logged diary entry.
///
/// A command is logged straight away only when [immediate] is set and
/// every recipe in it was recognized with confidence; anything else waits
/// for the user in [VoiceConfirm].
class VoiceCommandCubit extends Cubit<VoiceCommandState> {
  final SpeechToText _speech;
  final List<RecipeEntity> _recipes;
  final UsualMealUseCase _usualMeals;
  final SuggestRecipesUseCase _suggestions;
  final Future<void> Function(List<IntakeEntity> intakes) _log;
  final bool immediate;

  /// Meal slot for a command that names none.
  final IntakeTypeEntity defaultType;
  final DateTime Function() _now;
  final VoiceIntentParser _parser;
  late final StreamSubscription<SpeechTranscript> _transcripts;

  /// Set once the command is logged, so a second tap or transcript cannot
  /// log it again.
  bool _logged = false;

  VoiceCommandCubit({
    required SpeechToText speech,
    required List<RecipeEntity> recipes,
    required UsualMealUseCase usualMeals,
    required SuggestRecipesUseCase suggestions,
    required Future<void> Function(List<IntakeEntity> intakes) log,
    required this.immediate,
    required this.defaultType,
    DateTime Function()? now,
    VoiceIntentParser parser = const VoiceIntentParser(),
  }) : _speech = speech,
       _recipes = recipes,
       _usualMeals = usualMeals,
       _suggestions = suggestions,
       _log = log,
       _now = now ?? DateTime.now,
       _parser = parser,
       super(const VoiceListening()) {
    _transcripts = _speech.transcripts.listen(_onTranscript);
  }

  Future<void> listen(String languageCode) async {
    emit(const VoiceListening());
    try {
      await _speech.start(languageCode: languageCode);
    } on SpeechToTextUnavailableException catch (e) {
      emit(VoiceUnavailable(permissionDenied: e.permissionDenied));
    }
  }

  Future<void> stop() => _speech.stop();

  void _onTranscript(SpeechTranscript transcript) {
    if (state is! VoiceListening || isClosed) return;
    if (transcript.isFinal) {
      unawaited(_handle(transcript.text));
    } else {
      emit(VoiceListening(transcript.text));
    }
  }

  Future<void> _handle(String transcript) async {
    final candidates = [
      for (final r in _recipes) VoiceRecipeCandidate(id: r.id, name: r.name),
    ];
    final byId = {for (final r in _recipes) r.id: r};
    final intent = _parser.parse(transcript, candidates);
    final now = _now();
    // By calendar day, not 24 hours, so a DST change cannot skip a day.
    final day = now.copyWith(day: now.day + _dayOffset(intent));
    switch (intent) {
      case LogCookedIntent(:final recipe, :final portions, :final slot):
        await _propose([
          RecipeLogEntry(byId[recipe.recipe.id]!, portions ?? 1, _type(slot)),
        ], day);
      case LogMealsIntent(:final meals, :final slot):
        final type = _type(slot);
        final entries = <VoiceLogEntry>[];
        for (final meal in meals) {
          entries.add(switch (meal) {
            RecipeMealItem(:final match, :final portions) => RecipeLogEntry(
              byId[match.recipe.id]!,
              portions ?? 1,
              type,
            ),
            UsualMealItem(slot: final usualSlot) => UsualLogEntry(
              await _usualMeals.usual(_type(usualSlot ?? slot)),
              _type(usualSlot ?? slot),
            ),
            AmbiguousMealItem(
              :final heard,
              :final candidates,
              :final portions,
            ) =>
              UnresolvedLogEntry(
                heard,
                [for (final c in candidates) byId[c.recipe.id]!],
                portions ?? 1,
                type,
              ),
          });
        }
        await _propose(entries, day);
      case SuggestRecipeIntent(:final slot):
        final suggestions = await _suggestions.suggest();
        if (!isClosed) emit(VoiceSuggestions(suggestions, _type(slot)));
      case AddToShoppingListIntent(:final recipes, :final items):
        emit(
          VoiceShoppingList([
            for (final m in recipes) byId[m.recipe.id]!,
          ], items),
        );
      case LogFoodsIntent(:final foods, :final slot):
        emit(VoiceFoods(foods, day, _type(slot)));
      case UnknownIntent():
        emit(VoiceNotUnderstood(transcript));
    }
  }

  /// Logs one portion of a suggested [recipe] today.
  Future<void> logRecipe(RecipeEntity recipe) async {
    final current = state;
    if (current is! VoiceSuggestions) return;
    await _propose([RecipeLogEntry(recipe, 1, current.type)], _now());
  }

  void setPortions(int index, double portions) {
    final current = state;
    if (current is! VoiceConfirm || portions <= 0) return;
    final entry = current.entries[index];
    if (entry is! RecipeLogEntry) return;
    _replace(current, index, entry.withPortions(portions));
  }

  void pick(int index, RecipeEntity recipe) {
    final current = state;
    if (current is! VoiceConfirm) return;
    final entry = current.entries[index];
    if (entry is! UnresolvedLogEntry) return;
    _replace(
      current,
      index,
      RecipeLogEntry(recipe, entry.portions, entry.type),
    );
  }

  void remove(int index) {
    final current = state;
    if (current is! VoiceConfirm) return;
    emit(VoiceConfirm([...current.entries]..removeAt(index), current.day));
  }

  Future<void> confirm() async {
    final current = state;
    if (current is! VoiceConfirm || !current.canLog) return;
    await _logEntries(current.entries, current.day);
  }

  void _replace(VoiceConfirm current, int index, VoiceLogEntry entry) =>
      emit(VoiceConfirm([...current.entries]..[index] = entry, current.day));

  Future<void> _propose(List<VoiceLogEntry> entries, DateTime day) async {
    if (isClosed) return;
    // An unknown usual meal is worth showing before logging the rest.
    if (immediate && entries.isNotEmpty && entries.every((e) => e.isReady)) {
      await _logEntries(entries, day);
    } else {
      emit(VoiceConfirm(entries, day));
    }
  }

  Future<void> _logEntries(List<VoiceLogEntry> entries, DateTime day) async {
    if (_logged) return;
    _logged = true;
    final intakes = [for (final e in entries) ...e.intakes(day)];
    await _log(intakes);
    if (!isClosed) emit(VoiceLogged(intakes));
  }

  IntakeTypeEntity _type(VoiceMealSlot? slot) =>
      slot == null ? defaultType : IntakeTypeEntity.values.byName(slot.name);

  static int _dayOffset(VoiceIntent intent) => switch (intent) {
    LogCookedIntent(:final dayOffset) ||
    LogMealsIntent(:final dayOffset) ||
    LogFoodsIntent(:final dayOffset) => dayOffset,
    _ => 0,
  };

  @override
  Future<void> close() async {
    await _transcripts.cancel();
    await _speech.dispose();
    return super.close();
  }
}
