import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/sync/domain/entity/sync_documents.dart';
import 'package:opennutritracker/features/sync/domain/sync_backend.dart';

import '../store_prices/store_price_test_helpers.dart';

void main() {
  final now = DateTime.utc(2026, 12, 28, 12);

  group('WeekPlan', () {
    test('normalizes to Monday and names the ISO week', () {
      final plan = WeekPlan(weekStart: DateTime(2026, 12, 31, 18));
      expect(plan.weekStart, DateTime(2026, 12, 28));
      expect(plan.id, '2026-W53');
      expect(WeekPlan.isoWeekId(DateTime(2027, 1, 3)), '2026-W53');
      expect(WeekPlan.isoWeekId(DateTime(2027, 1, 4)), '2027-W01');
      expect(WeekPlan.isoWeekId(DateTime(2025, 12, 29)), '2026-W01');
      expect(WeekPlan.isoWeekId(DateTime(2026, 3, 30)), '2026-W14');
      expect(SyncPaths.weekPlan(plan.id), 'weekplans/2026-W53.json');
    });

    test('round-trips through its envelope', () {
      final plan = WeekPlan(weekStart: DateTime(2026, 12, 28))
          .withDay(
            DateTime.monday,
            const DayPlan(recipeIds: ['tikka'], cook: 'Anna'),
          )
          .withDay(
            DateTime.friday,
            const DayPlan(recipeIds: ['pasta', 'salad'], note: 'Gäste'),
          );
      final json = plan.toEnvelope(now: now, updatedBy: 'Ben').toJson();
      expect(json['format'], 'opennutritracker-sync');
      expect(json['kind'], 'weekPlan');
      expect(json['schemaVersion'], 1);
      expect(json['updatedBy'], 'Ben');
      expect(json['data'], {
        'weekStart': '2026-12-28',
        'days': {
          '1': {
            'recipeIds': ['tikka'],
            'cook': 'Anna',
          },
          '5': {
            'recipeIds': ['pasta', 'salad'],
            'note': 'Gäste',
          },
        },
      });
      expect(WeekPlan.fromEnvelopeJson(json), plan);
    });

    test('clearing a day removes it', () {
      final plan = WeekPlan(
        weekStart: DateTime(2026, 12, 28),
      ).withDay(1, const DayPlan(recipeIds: ['a'])).withDay(1, const DayPlan());
      expect(plan.days, isEmpty);
      expect(plan.dayPlan(1).recipeIds, isEmpty);
    });

    test('rejects malformed plans', () {
      Map<String, dynamic> env(Map<String, dynamic> data, {int v = 1}) => {
        'format': 'opennutritracker-sync',
        'kind': 'weekPlan',
        'schemaVersion': v,
        'updatedAt': now.toIso8601String(),
        'data': data,
      };
      for (final bad in [
        env({'days': {}}),
        env({'weekStart': '2026-12-28', 'days': []}),
        env({
          'weekStart': '2026-12-28',
          'days': {'8': {}},
        }),
        env({
          'weekStart': '2026-12-28',
          'days': {
            '1': {
              'recipeIds': [1],
            },
          },
        }),
        env({'weekStart': '2026-12-28'}, v: 2),
        {
          ...env({'weekStart': '2026-12-28'}),
          'kind': 'recipe',
        },
        {
          ...env({'weekStart': '2026-12-28'}),
          'format': 'other',
        },
      ]) {
        expect(
          () => WeekPlan.fromEnvelopeJson(bad),
          throwsA(isA<SyncFormatException>()),
          reason: '$bad',
        );
      }
      expect(
        () => WeekPlan(weekStart: now, days: {0: const DayPlan()}),
        throwsArgumentError,
      );
    });

    test('older schema versions and unknown fields are accepted', () {
      final json = WeekPlan(weekStart: DateTime(2026, 12, 28))
          .withDay(2, const DayPlan(recipeIds: ['x']))
          .toEnvelope(now: now)
          .toJson();
      (json['data'] as Map<String, dynamic>)['futureField'] = true;
      expect(WeekPlan.fromEnvelopeJson(json).dayPlan(2).recipeIds, ['x']);
    });
  });

  group('RecipeSyncCodec', () {
    test('round-trips a recipe without its photo path', () {
      final original = recipe([
        ingredient('Hafer', 80, 'g'),
        ingredient(
          'Milch',
          200,
          'ml',
          linkedTo: product('ebon:MILCH', name: 'MILCH'),
        ),
      ], servings: 2);
      final json = RecipeSyncCodec.encode(
        original,
        now: now,
        updatedBy: 'Anna',
      ).toJson();
      expect(json['kind'], 'recipe');
      expect((json['data'] as Map).containsKey('imagePath'), isFalse);
      final decoded = RecipeSyncCodec.decode(json);
      expect(decoded.id, original.id);
      expect(decoded.name, original.name);
      expect(decoded.servingsCount, 2);
      expect(decoded.ingredients, hasLength(2));
      expect(
        decoded.ingredients[1].storeLink,
        original.ingredients[1].storeLink,
      );
      expect(SyncPaths.recipe(original.id), 'recipes/r1.json');
    });

    test('rejects a week plan or broken data as a recipe', () {
      final plan = WeekPlan(
        weekStart: DateTime(2026, 12, 28),
      ).toEnvelope(now: now).toJson();
      expect(
        () => RecipeSyncCodec.decode(plan),
        throwsA(isA<SyncFormatException>()),
      );
      expect(
        () => RecipeSyncCodec.decode({
          ...plan,
          'kind': 'recipe',
          'data': {'name': 1},
        }),
        throwsA(isA<SyncFormatException>()),
      );
    });
  });
}
