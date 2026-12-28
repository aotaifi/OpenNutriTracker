import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_all_recipes_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/utils/calc/day_boundary_calc.dart';
import 'package:opennutritracker/core/utils/energy_display.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/meal_type_suggester.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/add_meal/data/voice/speech_to_text_dictation_service.dart';
import 'package:opennutritracker/features/add_meal/presentation/add_meal_type.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/meal_detail/presentation/bloc/meal_detail_bloc.dart';
import 'package:opennutritracker/features/store_prices/presentation/screens/shopping_list_screen.dart';
import 'package:opennutritracker/features/store_prices/presentation/widgets/price_format.dart';
import 'package:opennutritracker/features/voice_commands/data/platform_speech_to_text.dart';
import 'package:opennutritracker/features/voice_commands/data/voice_settings_data_source.dart';
import 'package:opennutritracker/features/voice_commands/domain/suggest_recipes_usecase.dart';
import 'package:opennutritracker/features/voice_commands/domain/voice_log_entry.dart';
import 'package:opennutritracker/features/voice_commands/presentation/bloc/voice_command_cubit.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Listens for one voice command and shows what it would do: a confirm
/// card for diary entries, recipe suggestions, or the shopping list.
class VoiceCommandSheet extends StatefulWidget {
  /// Owned by the sheet, which closes it.
  final VoiceCommandCubit cubit;

  /// Takes logged entries back out of the diary.
  final Future<void> Function(List<IntakeEntity> intakes) undo;

  const VoiceCommandSheet({super.key, required this.cubit, required this.undo});

  /// Opens the sheet and starts listening.
  static Future<void> show(BuildContext context) async {
    final config = await locator<GetConfigUsecase>().getConfig();
    if (!context.mounted) return;
    final navigator = Navigator.of(context);
    final mealDetail = locator<MealDetailBloc>();
    void refresh() {
      locator<HomeBloc>().add(const LoadItemsEvent());
      locator<DiaryBloc>().add(const LoadDiaryYearEvent());
      locator<CalendarDayBloc>().add(const RefreshCalendarDayEvent());
    }

    final cubit = VoiceCommandCubit(
      speech: PlatformSpeechToText(SpeechToTextDictationService()),
      recipes: locator<GetAllRecipesUseCase>().getAll(),
      usualMeals: locator(),
      suggestions: locator(),
      // One at a time: the day totals are a read-modify-write.
      log: (intakes) async {
        for (final intake in intakes) {
          await mealDetail.logIntake(intake);
        }
        refresh();
      },
      immediate: locator<VoiceSettingsDataSource>().immediateLog,
      defaultType: MealTypeSuggester.suggestFromTime(
        DateTime.now(),
        mealSharesPct: config.mealKcalSharesPct,
      ),
    );
    unawaited(cubit.listen(Localizations.localeOf(context).languageCode));
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => VoiceCommandSheet(
        cubit: cubit,
        undo: (intakes) async {
          final calendar = locator<CalendarDayBloc>();
          for (final intake in intakes) {
            // The diary day the entry was filed under, which a configured
            // day start can put before its calendar date.
            await calendar.deleteIntakeItem(
              navigator.context,
              intake,
              DayBoundaryCalc.dayLabelOf(
                intake.dateTime,
                config.dayStartOffsetTotalMinutes,
              ),
            );
          }
          refresh();
        },
      ),
    );
  }

  @override
  State<VoiceCommandSheet> createState() => _VoiceCommandSheetState();
}

class _VoiceCommandSheetState extends State<VoiceCommandSheet> {
  bool _editing = false;

  VoiceCommandCubit get _cubit => widget.cubit;

  @override
  void dispose() {
    _cubit.close();
    super.dispose();
  }

  void _retry() => _cubit.listen(Localizations.localeOf(context).languageCode);

  void _openShoppingList(List<RecipeEntity> recipes) {
    Navigator.of(context)
      ..pop()
      ..pushNamed(
        NavigationOptions.shoppingListRoute,
        arguments: ShoppingListArguments(
          recipeIds: [for (final r in recipes) r.id],
        ),
      );
  }

  void _onState(BuildContext context, VoiceCommandState state) {
    final s = S.of(context);
    final messenger = ScaffoldMessenger.of(context);
    switch (state) {
      case VoiceLogged(:final intakes):
        Navigator.of(context).pop();
        messenger.showSnackBar(
          SnackBar(
            content: Text(s.voiceCommandLogged(intakes.length)),
            action: SnackBarAction(
              label: s.voiceCommandUndo,
              onPressed: () => widget.undo(intakes),
            ),
          ),
        );
      case VoiceShoppingList(:final recipes, :final unknown)
          when recipes.isNotEmpty:
        _openShoppingList(recipes);
        if (unknown.isNotEmpty) {
          messenger.showSnackBar(
            SnackBar(
              content: Text(s.voiceCommandNotRecipes(unknown.join(', '))),
            ),
          );
        }
      default:
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<VoiceCommandCubit, VoiceCommandState>(
      bloc: _cubit,
      listener: _onState,
      builder: (context, state) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          child: switch (state) {
            VoiceListening(:final text) => _Listening(
              text: text,
              onStop: _cubit.stop,
            ),
            VoiceUnavailable(:final permissionDenied) => _Message(
              icon: Icons.mic_off_rounded,
              text: permissionDenied
                  ? S.of(context).voiceCommandPermissionDenied
                  : S.of(context).voiceInputUnavailable,
              onRetry: _retry,
            ),
            VoiceNotUnderstood(:final transcript) => _Message(
              icon: Icons.hearing_disabled_rounded,
              text: transcript.trim().isEmpty
                  ? S.of(context).voiceCommandNothingHeard
                  : S.of(context).voiceCommandNotUnderstood(transcript),
              hint: true,
              onRetry: _retry,
            ),
            VoiceShoppingList(:final unknown) => _Message(
              icon: Icons.shopping_cart_outlined,
              text: S.of(context).voiceCommandNotRecipes(unknown.join(', ')),
              onRetry: _retry,
            ),
            VoiceConfirm() => _Confirm(
              state: state,
              editing: _editing,
              cubit: _cubit,
              onEdit: () => setState(() => _editing = true),
            ),
            VoiceSuggestions(:final suggestions) => _Suggestions(
              suggestions: suggestions,
              onLog: _cubit.logRecipe,
              onShoppingList: (recipe) => _openShoppingList([recipe]),
            ),
            VoiceLogged() => const SizedBox.shrink(),
          },
        ),
      ),
    );
  }
}

class _Listening extends StatelessWidget {
  final String text;
  final VoidCallback onStop;

  const _Listening({required this.text, required this.onStop});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.mic_rounded, size: 48, color: theme.colorScheme.primary),
        const SizedBox(height: 12),
        Text(s.voiceCommandListening, style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        Text(
          text.isEmpty ? s.voiceCommandHint : text,
          textAlign: TextAlign.center,
          style: text.isEmpty
              ? theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                )
              : theme.textTheme.bodyLarge,
        ),
        const SizedBox(height: 16),
        Semantics(
          identifier: 'voice-command-stop',
          child: OutlinedButton.icon(
            onPressed: onStop,
            icon: const Icon(Icons.stop_rounded),
            label: Text(s.voiceInputStopTooltip),
          ),
        ),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  final IconData icon;
  final String text;
  final bool hint;
  final VoidCallback onRetry;

  const _Message({
    required this.icon,
    required this.text,
    required this.onRetry,
    this.hint = false,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 40, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(height: 12),
        Text(text, textAlign: TextAlign.center),
        if (hint) ...[
          const SizedBox(height: 8),
          Text(
            s.voiceCommandHint,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 16),
        Semantics(
          identifier: 'voice-command-retry',
          child: FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.mic_rounded),
            label: Text(s.retryLabel),
          ),
        ),
      ],
    );
  }
}

String _mealLabel(BuildContext context, IntakeTypeEntity type) =>
    AddMealExtension.fromIntakeTypeEntity(type).getTypeName(context);

String _portions(BuildContext context, double portions) => NumberFormat(
  '0.#',
  Localizations.localeOf(context).toString(),
).format(portions);

String _entryLabel(BuildContext context, VoiceLogEntry entry) {
  final s = S.of(context);
  return switch (entry) {
    RecipeLogEntry(:final recipe, :final portions) =>
      s.voiceCommandRecipePortions(
        portions,
        recipe.name,
        _portions(context, portions),
      ),
    UsualLogEntry(:final meals, :final type) =>
      '${s.voiceCommandUsualMeal(_mealLabel(context, type))} '
          '(${meals.map((m) => m.meal.name ?? '?').join(', ')})',
    UnresolvedLogEntry(:final heard) => heard,
  };
}

class _Confirm extends StatelessWidget {
  final VoiceConfirm state;
  final bool editing;
  final VoiceCommandCubit cubit;
  final VoidCallback onEdit;

  const _Confirm({
    required this.state,
    required this.editing,
    required this.cubit,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final entries = state.entries;
    final ready = [
      for (final e in entries)
        if (e.isReady) _entryLabel(context, e),
    ];
    final now = DateTime.now();
    final day = state.day;
    final isToday =
        day.year == now.year && day.month == now.month && day.day == now.day;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (ready.isNotEmpty && !editing)
          Text(
            s.voiceCommandConfirmTitle(ready.join(' + ')),
            style: theme.textTheme.titleMedium,
          ),
        if (!isToday)
          Text(
            DateFormat.MMMEd(
              Localizations.localeOf(context).toString(),
            ).format(day),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        for (final (index, entry) in entries.indexed)
          switch (entry) {
            RecipeLogEntry(:final portions) when editing => _EditRow(
              index: index,
              label: _entryLabel(context, entry),
              onDecrease: portions > 0.5
                  ? () => cubit.setPortions(index, portions - 0.5)
                  : null,
              onIncrease: () => cubit.setPortions(index, portions + 0.5),
              onRemove: () => cubit.remove(index),
            ),
            UsualLogEntry() when editing && entry.isReady => _EditRow(
              index: index,
              label: _entryLabel(context, entry),
              onRemove: () => cubit.remove(index),
            ),
            UsualLogEntry(:final type) when !entry.isReady => Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                s.voiceCommandUsualUnknown(_mealLabel(context, type)),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
            UnresolvedLogEntry(:final heard, :final candidates) => _Pick(
              index: index,
              heard: heard,
              candidates: candidates,
              onPick: (recipe) => cubit.pick(index, recipe),
              onRemove: () => cubit.remove(index),
            ),
            _ => const SizedBox.shrink(),
          },
        const SizedBox(height: 16),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          children: [
            Semantics(
              identifier: 'voice-command-cancel',
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(s.voiceCommandCancel),
              ),
            ),
            if (!editing)
              Semantics(
                identifier: 'voice-command-edit',
                child: OutlinedButton(
                  onPressed: onEdit,
                  child: Text(s.voiceCommandEdit),
                ),
              ),
            Semantics(
              identifier: 'voice-command-confirm',
              child: FilledButton(
                onPressed: state.canLog ? cubit.confirm : null,
                child: Text(s.voiceCommandLog),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _EditRow extends StatelessWidget {
  final int index;
  final String label;
  final VoidCallback? onDecrease;
  final VoidCallback? onIncrease;
  final VoidCallback onRemove;

  const _EditRow({
    required this.index,
    required this.label,
    required this.onRemove,
    this.onDecrease,
    this.onIncrease,
  });

  @override
  Widget build(BuildContext context) {
    final n = index + 1;
    return Row(
      children: [
        Expanded(
          child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
        if (onIncrease != null) ...[
          Semantics(
            identifier: 'voice-command-portions-decrease-$n',
            child: IconButton(
              onPressed: onDecrease,
              icon: const Icon(Icons.remove_circle_outline_rounded),
            ),
          ),
          Semantics(
            identifier: 'voice-command-portions-increase-$n',
            child: IconButton(
              onPressed: onIncrease,
              icon: const Icon(Icons.add_circle_outline_rounded),
            ),
          ),
        ],
        Semantics(
          identifier: 'voice-command-remove-$n',
          child: IconButton(
            onPressed: onRemove,
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ),
      ],
    );
  }
}

class _Pick extends StatelessWidget {
  final int index;
  final String heard;
  final List<RecipeEntity> candidates;
  final ValueChanged<RecipeEntity> onPick;
  final VoidCallback onRemove;

  const _Pick({
    required this.index,
    required this.heard,
    required this.candidates,
    required this.onPick,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final n = index + 1;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  candidates.isEmpty
                      ? s.voiceCommandNoMatch(heard)
                      : s.voiceCommandPick(heard),
                ),
              ),
              Semantics(
                identifier: 'voice-command-remove-$n',
                child: IconButton(
                  onPressed: onRemove,
                  icon: const Icon(Icons.close_rounded),
                ),
              ),
            ],
          ),
          Semantics(
            identifier: 'voice-command-candidates-$n',
            child: Wrap(
              spacing: 8,
              children: [
                for (final recipe in candidates)
                  ActionChip(
                    label: Text(recipe.name),
                    onPressed: () => onPick(recipe),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Suggestions extends StatelessWidget {
  final List<RecipeSuggestion> suggestions;
  final ValueChanged<RecipeEntity> onLog;
  final ValueChanged<RecipeEntity> onShoppingList;

  const _Suggestions({
    required this.suggestions,
    required this.onLog,
    required this.onShoppingList,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final now = DateTime.now();
    if (suggestions.isEmpty) return Text(s.voiceCommandNoRecipes);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          s.voiceCommandSuggestionsTitle,
          style: theme.textTheme.titleMedium,
        ),
        for (final (index, suggestion) in suggestions.indexed)
          Card(
            margin: const EdgeInsets.only(top: 12),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    suggestion.recipe.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                  Text(
                    [
                      s.voiceCommandPerPortion(
                        EnergyDisplay.formatWithUnit(
                          context,
                          suggestion.kcalPerPortion,
                        ),
                      ),
                      if (suggestion.proteinPerEuro case final value?)
                        '${s.storePriceProteinPerEuroLabel} '
                            '${s.storePriceProteinPerEuroValue(PriceFormat.decimal(context, value))}',
                      if (suggestion.lastEaten case final eaten?)
                        s.voiceCommandLastEaten(now.difference(eaten).inDays)
                      else
                        s.voiceCommandNeverEaten,
                    ].join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    children: [
                      Semantics(
                        identifier: 'voice-suggestion-shopping-${index + 1}',
                        child: TextButton.icon(
                          onPressed: () => onShoppingList(suggestion.recipe),
                          icon: const Icon(Icons.shopping_cart_outlined),
                          label: Text(s.shoppingListTitle),
                        ),
                      ),
                      Semantics(
                        identifier: 'voice-suggestion-log-${index + 1}',
                        child: FilledButton.tonal(
                          onPressed: () => onLog(suggestion.recipe),
                          child: Text(s.voiceCommandLog),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
