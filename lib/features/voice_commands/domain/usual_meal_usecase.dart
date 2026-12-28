import 'package:opennutritracker/core/data/repository/intake_repository.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/features/voice_commands/data/voice_settings_data_source.dart';

/// What the user means by "übliches Frühstück": the meal they set for that
/// slot, else the one they logged there most often lately.
class UsualMealUseCase {
  static const window = Duration(days: 30);

  final VoiceSettingsDataSource _settings;
  final IntakeRepository _intakes;

  UsualMealUseCase(this._settings, this._intakes);

  /// Empty when nothing is set and nothing was logged for [type] lately.
  Future<List<IntakeEntity>> usual(IntakeTypeEntity type) async =>
      _settings.usualMeal(type) ?? (await learned(type)).firstOrNull ?? [];

  Future<List<List<IntakeEntity>>> learned(IntakeTypeEntity type) async =>
      combinations(
        (await _intakes.getAllIntakesDBO()).map(IntakeEntity.fromIntakeDBO),
        type,
        now: DateTime.now(),
      );

  /// The food combinations logged for [type] per day over the last
  /// [window], most frequent first, the more recent first on a tie. Each is
  /// given as logged on its latest day, amounts included.
  static List<List<IntakeEntity>> combinations(
    Iterable<IntakeEntity> history,
    IntakeTypeEntity type, {
    required DateTime now,
  }) {
    final since = DateTime(now.year, now.month, now.day).subtract(window);
    final days = <DateTime, List<IntakeEntity>>{};
    for (final intake in history) {
      final at = intake.dateTime;
      if (intake.type != type || at.isBefore(since)) continue;
      days
          .putIfAbsent(DateTime(at.year, at.month, at.day), () => [])
          .add(intake);
    }
    final byFoods =
        <String, ({int count, DateTime day, List<IntakeEntity> meals})>{};
    for (final MapEntry(key: day, value: meals) in days.entries) {
      final key = (meals.map(_foodKey).toSet().toList()..sort()).join('\n');
      final seen = byFoods[key];
      final latest = seen == null || day.isAfter(seen.day);
      byFoods[key] = (
        count: (seen?.count ?? 0) + 1,
        day: latest ? day : seen.day,
        meals: latest ? meals : seen.meals,
      );
    }
    final ranked = byFoods.values.toList()
      ..sort(
        (a, b) => a.count != b.count
            ? b.count.compareTo(a.count)
            : b.day.compareTo(a.day),
      );
    return [for (final r in ranked) r.meals];
  }

  static String _foodKey(IntakeEntity intake) =>
      '${intake.meal.source.name}:${intake.meal.code ?? intake.meal.name}';
}
