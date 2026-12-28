import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:opennutritracker/core/data/repository/recipe_repository.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/features/sync/data/share_sync_store.dart';
import 'package:opennutritracker/features/sync/domain/entity/share_members.dart';
import 'package:opennutritracker/features/sync/domain/entity/sync_documents.dart';
import 'package:opennutritracker/features/sync/presentation/share_sync_cubit.dart';

class WeekPlanState extends Equatable {
  final WeekPlan plan;
  final ShareMembers members;
  final Map<String, RecipeEntity> recipes;

  /// 0 = this week, 1 = next week.
  final int weekOffset;
  final bool sharing;

  const WeekPlanState({
    required this.plan,
    required this.members,
    required this.recipes,
    required this.weekOffset,
    required this.sharing,
  });

  /// What can be planned: the shared recipes, by name.
  List<RecipeEntity> get sharedRecipes =>
      recipes.values.where((r) => r.shared).toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  /// Recipes planned on this person's days, once per time planned.
  List<String> get myRecipeIds => [
    for (final e in plan.days.entries)
      if (members.isMyDay(e.key)) ...e.value.recipeIds,
  ];

  @override
  List<Object?> get props => [plan, members, recipes, weekOffset, sharing];
}

/// The shared week plan; this device edits its own cook days only.
class WeekPlanCubit extends Cubit<WeekPlanState> {
  final ShareSyncStore _store;
  final RecipeRepository _recipes;
  final ShareSyncCubit _sync;
  final DateTime Function() _now;
  late final StreamSubscription<ShareSyncStatus> _synced;

  WeekPlanCubit(
    this._store,
    this._recipes,
    this._sync, {
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now,
       super(
         WeekPlanState(
           plan: WeekPlan(weekStart: (now ?? DateTime.now)()),
           members: const ShareMembers(),
           recipes: const {},
           weekOffset: 0,
           sharing: false,
         ),
       ) {
    _synced = _sync.stream.listen((status) {
      if (!status.running) load(state.weekOffset);
    });
    load(0);
  }

  void load(int weekOffset) {
    final today = _now();
    final start = WeekPlan.mondayOf(
      DateTime(today.year, today.month, today.day + 7 * weekOffset),
    );
    emit(
      WeekPlanState(
        plan:
            _store.weekPlan(WeekPlan.isoWeekId(start)) ??
            WeekPlan(weekStart: start),
        members: _store.members,
        recipes: {for (final r in _recipes.getAllRecipes()) r.id: r},
        weekOffset: weekOffset,
        sharing: _sync.state.configured,
      ),
    );
  }

  Future<void> add(int weekday, String recipeId) =>
      _edit(weekday, (ids) => [...ids, recipeId]);

  Future<void> remove(int weekday, int index) =>
      _edit(weekday, (ids) => [...ids]..removeAt(index));

  Future<void> _edit(
    int weekday,
    List<String> Function(List<String> ids) change,
  ) async {
    if (!state.members.isMyDay(weekday)) return;
    final days = Map<int, DayPlan>.from(state.plan.days);
    final ids = change(days[weekday]?.recipeIds ?? const []);
    if (ids.isEmpty) {
      days.remove(weekday);
    } else {
      final name = state.members.myName.trim();
      days[weekday] = DayPlan(recipeIds: ids, cook: name.isEmpty ? null : name);
    }
    final plan = WeekPlan(weekStart: state.plan.weekStart, days: days);
    await _store.putWeekPlan(plan, now: _now());
    emit(
      WeekPlanState(
        plan: plan,
        members: state.members,
        recipes: state.recipes,
        weekOffset: state.weekOffset,
        sharing: state.sharing,
      ),
    );
    _sync.scheduleSync();
  }

  @override
  Future<void> close() {
    _synced.cancel();
    return super.close();
  }
}
