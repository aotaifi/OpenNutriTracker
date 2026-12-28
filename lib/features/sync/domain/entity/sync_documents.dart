import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:opennutritracker/core/data/dbo/recipe_dbo.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/features/sync/domain/sync_backend.dart';

/// What a synced document holds.
///
/// Persisted by [name]; never rename a value, add new ones instead.
enum SyncDocumentKind {
  recipe,
  weekPlan;

  static SyncDocumentKind? fromName(Object? name) {
    for (final kind in values) {
      if (kind.name == name) return kind;
    }
    return null;
  }
}

/// Wrapper around every synced document:
///
/// ```json
/// {
///   "format": "opennutritracker-sync",
///   "kind": "weekPlan",
///   "schemaVersion": 1,
///   "updatedAt": "2026-12-28T12:00:00.000Z",
///   "updatedBy": "Anna",
///   "data": { ... }
/// }
/// ```
///
/// [schemaVersion] is per kind. A reader accepts any version up to the one
/// it knows; a newer one means the other phone runs a newer app, and the
/// document is refused rather than half-read and written back lossy.
class SyncEnvelope extends Equatable {
  static const format = 'opennutritracker-sync';

  final SyncDocumentKind kind;
  final int schemaVersion;
  final DateTime updatedAt;

  /// Display name of whoever wrote this version, for "changed by" hints.
  final String? updatedBy;
  final Map<String, dynamic> data;

  const SyncEnvelope({
    required this.kind,
    required this.schemaVersion,
    required this.updatedAt,
    required this.updatedBy,
    required this.data,
  });

  Map<String, dynamic> toJson() => {
    'format': format,
    'kind': kind.name,
    'schemaVersion': schemaVersion,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    if (updatedBy != null) 'updatedBy': updatedBy,
    'data': data,
  };

  /// Throws [SyncFormatException] when [json] is not an envelope of
  /// [expected] kind with a version up to [maxSchemaVersion].
  static SyncEnvelope fromJson(
    Map<String, dynamic> json, {
    required SyncDocumentKind expected,
    required int maxSchemaVersion,
  }) {
    if (json['format'] != format) {
      throw const SyncFormatException('not an OpenNutriTracker sync document');
    }
    final kind = SyncDocumentKind.fromName(json['kind']);
    if (kind != expected) {
      throw SyncFormatException(
        'expected ${expected.name}, got ${json['kind']}',
      );
    }
    final version = json['schemaVersion'];
    if (version is! int || version < 1) {
      throw const SyncFormatException('missing schemaVersion');
    }
    if (version > maxSchemaVersion) {
      throw SyncFormatException(
        '${kind!.name} schema $version is newer than this app '
        '($maxSchemaVersion); update the app',
      );
    }
    final updatedAt = json['updatedAt'];
    final parsedAt = updatedAt is String ? DateTime.tryParse(updatedAt) : null;
    if (parsedAt == null) {
      throw const SyncFormatException('missing updatedAt');
    }
    final data = json['data'];
    if (data is! Map<String, dynamic>) {
      throw const SyncFormatException('missing data');
    }
    final by = json['updatedBy'];
    return SyncEnvelope(
      kind: kind!,
      schemaVersion: version,
      updatedAt: parsedAt,
      updatedBy: by is String && by.isNotEmpty ? by : null,
      data: data,
    );
  }

  @override
  List<Object?> get props => [kind, schemaVersion, updatedAt, updatedBy, data];
}

/// File layout inside the share.
abstract final class SyncPaths {
  static const recipes = 'recipes';
  static const weekPlans = 'weekplans';

  static String recipe(String recipeId) => '$recipes/$recipeId.json';

  /// One file per ISO week: `weekplans/2026-W53.json`.
  static String weekPlan(String weekId) => '$weekPlans/$weekId.json';
}

/// A recipe as a sync document. The payload is the same JSON as the
/// recipe export (`docs/export-format.md`), minus the photo path, which
/// only means something on the phone that took the photo.
abstract final class RecipeSyncCodec {
  static const schemaVersion = 1;

  static SyncEnvelope encode(
    RecipeEntity recipe, {
    required DateTime now,
    String? updatedBy,
  }) {
    // Through a JSON string, since the generated toJson leaves nested DBOs
    // as objects.
    final data =
        jsonDecode(jsonEncode(recipe.toDBO().toJson())) as Map<String, dynamic>
          ..remove('imagePath');
    return SyncEnvelope(
      kind: SyncDocumentKind.recipe,
      schemaVersion: schemaVersion,
      updatedAt: now,
      updatedBy: updatedBy,
      data: data,
    );
  }

  /// Throws [SyncFormatException] on anything that is not a recipe.
  static RecipeEntity decode(Map<String, dynamic> json) {
    final envelope = SyncEnvelope.fromJson(
      json,
      expected: SyncDocumentKind.recipe,
      maxSchemaVersion: schemaVersion,
    );
    try {
      final data = Map<String, dynamic>.from(envelope.data)
        ..['imagePath'] = null;
      return RecipeEntity.fromDBO(RecipeDBO.fromJson(data));
    } catch (e) {
      throw SyncFormatException('recipe data unreadable ($e)');
    }
  }
}

/// What is planned for one day.
class DayPlan extends Equatable {
  /// Recipes to cook that day, in order.
  final List<String> recipeIds;

  /// Who cooks ("Anna"), free text.
  final String? cook;
  final String? note;

  const DayPlan({this.recipeIds = const [], this.cook, this.note});

  bool get isEmpty => recipeIds.isEmpty && cook == null && note == null;

  Map<String, dynamic> toJson() => {
    'recipeIds': recipeIds,
    if (cook != null) 'cook': cook,
    if (note != null) 'note': note,
  };

  factory DayPlan.fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const SyncFormatException('day is not an object');
    }
    final ids = json['recipeIds'];
    if (ids != null && (ids is! List || ids.any((e) => e is! String))) {
      throw const SyncFormatException('recipeIds must be a list of strings');
    }
    String? text(Object? v) => v is String && v.trim().isNotEmpty ? v : null;
    return DayPlan(
      recipeIds: ids == null ? const [] : List<String>.from(ids as List),
      cook: text(json['cook']),
      note: text(json['note']),
    );
  }

  @override
  List<Object?> get props => [recipeIds, cook, note];
}

/// The shared plan for one ISO week (Monday to Sunday).
class WeekPlan extends Equatable {
  static const schemaVersion = 1;

  /// Monday of the week, as a date without time.
  final DateTime weekStart;

  /// Days by ISO weekday (1 = Monday ... 7 = Sunday). Days without a plan
  /// are absent.
  final Map<int, DayPlan> days;

  WeekPlan({required DateTime weekStart, this.days = const {}})
    : weekStart = mondayOf(weekStart) {
    for (final day in days.keys) {
      if (day < DateTime.monday || day > DateTime.sunday) {
        throw ArgumentError.value(day, 'days', 'weekday must be 1..7');
      }
    }
  }

  /// ISO week id, e.g. `2026-W53` (the year is the ISO week-numbering
  /// year, which can differ from the calendar year around New Year).
  String get id => isoWeekId(weekStart);

  DayPlan dayPlan(int weekday) => days[weekday] ?? const DayPlan();

  WeekPlan withDay(int weekday, DayPlan plan) {
    final next = Map<int, DayPlan>.from(days);
    if (plan.isEmpty) {
      next.remove(weekday);
    } else {
      next[weekday] = plan;
    }
    return WeekPlan(weekStart: weekStart, days: next);
  }

  /// Calendar arithmetic is done on day numbers, so a DST switch inside
  /// the week cannot shift a date.
  static DateTime mondayOf(DateTime date) =>
      DateTime(date.year, date.month, date.day - (date.weekday - 1));

  static String isoWeekId(DateTime date) {
    final m = mondayOf(date);
    // The ISO week belongs to the year its Thursday falls in.
    final thursday = DateTime.utc(m.year, m.month, m.day + 3);
    final jan1 = DateTime.utc(thursday.year, 1, 1);
    final firstThursday = DateTime.utc(
      thursday.year,
      1,
      1 + (DateTime.thursday - jan1.weekday) % 7,
    );
    final week = thursday.difference(firstThursday).inDays ~/ 7 + 1;
    return '${thursday.year}-W${week.toString().padLeft(2, '0')}';
  }

  SyncEnvelope toEnvelope({required DateTime now, String? updatedBy}) =>
      SyncEnvelope(
        kind: SyncDocumentKind.weekPlan,
        schemaVersion: schemaVersion,
        updatedAt: now,
        updatedBy: updatedBy,
        data: {
          'weekStart': _date(weekStart),
          'days': {
            for (final e
                in (days.entries.toList()
                  ..sort((a, b) => a.key.compareTo(b.key))))
              '${e.key}': e.value.toJson(),
          },
        },
      );

  /// Throws [SyncFormatException] on anything that is not a week plan.
  static WeekPlan fromEnvelopeJson(Map<String, dynamic> json) {
    final envelope = SyncEnvelope.fromJson(
      json,
      expected: SyncDocumentKind.weekPlan,
      maxSchemaVersion: schemaVersion,
    );
    final data = envelope.data;
    final start = data['weekStart'];
    final parsedStart = start is String ? DateTime.tryParse(start) : null;
    if (parsedStart == null) {
      throw const SyncFormatException('missing weekStart');
    }
    final rawDays = data['days'] ?? const <String, dynamic>{};
    if (rawDays is! Map<String, dynamic>) {
      throw const SyncFormatException('days is not an object');
    }
    final days = <int, DayPlan>{};
    for (final e in rawDays.entries) {
      final weekday = int.tryParse(e.key);
      if (weekday == null || weekday < 1 || weekday > 7) {
        throw SyncFormatException('bad weekday "${e.key}"');
      }
      days[weekday] = DayPlan.fromJson(e.value);
    }
    return WeekPlan(weekStart: parsedStart, days: days);
  }

  static String _date(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  @override
  List<Object?> get props => [weekStart, days];
}
