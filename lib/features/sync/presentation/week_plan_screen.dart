import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:opennutritracker/core/presentation/widgets/sync_refresh.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/recipes/presentation/screens/recipe_detail_screen.dart';
import 'package:opennutritracker/features/store_prices/presentation/screens/shopping_list_screen.dart';
import 'package:opennutritracker/features/sync/presentation/share_settings_screen.dart';
import 'package:opennutritracker/features/sync/presentation/week_plan_cubit.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// This and next week's plan: everyone's days visible, own days editable.
class WeekPlanScreen extends StatefulWidget {
  const WeekPlanScreen({super.key});

  @override
  State<WeekPlanScreen> createState() => _WeekPlanScreenState();
}

class _WeekPlanScreenState extends State<WeekPlanScreen> {
  final _cubit = locator<WeekPlanCubit>();

  @override
  void dispose() {
    _cubit.close();
    super.dispose();
  }

  Future<void> _pickRecipe(WeekPlanState state, int weekday) async {
    final s = S.of(context);
    final recipes = state.sharedRecipes;
    final id = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: recipes.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(Dimens.spacing24),
                child: Text(s.weekPlanNoSharedRecipes),
              )
            : Semantics(
                identifier: 'week-plan-recipe-picker',
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final r in recipes)
                      ListTile(
                        title: Text(
                          r.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => Navigator.of(ctx).pop(r.id),
                      ),
                  ],
                ),
              ),
      ),
    );
    if (id != null) await _cubit.add(weekday, id);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final locale = Localizations.localeOf(context).toString();
    return BlocBuilder<WeekPlanCubit, WeekPlanState>(
      bloc: _cubit,
      builder: (context, state) {
        final start = state.plan.weekStart;
        final end = DateTime(start.year, start.month, start.day + 6);
        final dayFormat = DateFormat.MMMd(locale);
        return Scaffold(
          appBar: AppBar(
            title: Text(s.weekPlanTitle),
            actions: [
              Semantics(
                identifier: 'week-plan-shopping-list',
                child: IconButton(
                  tooltip: s.weekPlanShoppingListLabel,
                  icon: const Icon(Icons.shopping_cart_outlined),
                  onPressed: state.myRecipeIds.isEmpty
                      ? null
                      : () => Navigator.of(context).pushNamed(
                          NavigationOptions.shoppingListRoute,
                          arguments: ShoppingListArguments(
                            recipeIds: state.myRecipeIds,
                          ),
                        ),
                ),
              ),
            ],
          ),
          body: SyncRefresh(
            child: ListView(
              padding: const EdgeInsets.all(Dimens.spacing16),
              children: [
                if (!state.sharing)
                  Card(
                    child: Semantics(
                      identifier: 'week-plan-setup',
                      child: ListTile(
                        leading: const Icon(Icons.group_outlined),
                        title: Text(s.weekPlanSetupHint),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const ShareSettingsScreen(),
                          ),
                        ),
                      ),
                    ),
                  ),
                Row(
                  children: [
                    Semantics(
                      identifier: 'week-plan-previous',
                      child: IconButton(
                        icon: const Icon(Icons.chevron_left),
                        onPressed: state.weekOffset == 0
                            ? null
                            : () => _cubit.load(0),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        '${dayFormat.format(start)} – ${dayFormat.format(end)}',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    Semantics(
                      identifier: 'week-plan-next',
                      child: IconButton(
                        icon: const Icon(Icons.chevron_right),
                        onPressed: state.weekOffset == 1
                            ? null
                            : () => _cubit.load(1),
                      ),
                    ),
                  ],
                ),
                Semantics(
                  identifier: 'week-plan-days',
                  child: Column(
                    children: [
                      for (
                        var day = DateTime.monday;
                        day <= DateTime.sunday;
                        day++
                      )
                        _DayCard(
                          state: state,
                          weekday: day,
                          date: DateTime(
                            start.year,
                            start.month,
                            start.day + day - 1,
                          ),
                          onAdd: () => _pickRecipe(state, day),
                          onRemove: (index) => _cubit.remove(day, index),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DayCard extends StatelessWidget {
  final WeekPlanState state;
  final int weekday;
  final DateTime date;
  final VoidCallback onAdd;
  final void Function(int index) onRemove;

  const _DayCard({
    required this.state,
    required this.weekday,
    required this.date,
    required this.onAdd,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final mine = state.members.isMyDay(weekday);
    final cook = state.members.cookOf(weekday) ?? s.shareSyncFreeDayLabel;
    final ids = state.plan.days[weekday]?.recipeIds ?? const [];
    final title = DateFormat.MMMEd(
      Localizations.localeOf(context).toString(),
    ).format(date);
    return Card(
      margin: const EdgeInsets.only(bottom: Dimens.spacing8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Dimens.spacing4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              dense: true,
              title: Text(
                '$title · $cook',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: mine ? FontWeight.bold : FontWeight.normal,
                ),
              ),
              trailing: mine
                  ? IconButton(
                      tooltip: s.weekPlanAddRecipeLabel,
                      icon: const Icon(Icons.add),
                      onPressed: onAdd,
                    )
                  : null,
            ),
            for (final (index, id) in ids.indexed)
              ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                title: Text(
                  state.recipes[id]?.name ?? s.weekPlanUnknownRecipe,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: state.recipes.containsKey(id)
                    ? () => Navigator.of(context).pushNamed(
                        NavigationOptions.recipeDetailRoute,
                        arguments: RecipeDetailArguments(recipeId: id),
                      )
                    : null,
                trailing: mine
                    ? IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => onRemove(index),
                      )
                    : null,
              ),
          ],
        ),
      ),
    );
  }
}
