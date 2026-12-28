import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/domain/entity/intake_entity.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/features/voice_commands/domain/usual_meal_usecase.dart';

import 'voice_test_helpers.dart';

final _now = DateTime(2026, 12, 28, 9);

DateTime _daysAgo(int days) => _now.subtract(Duration(days: days));

List<List<String?>> _names(List<List<IntakeEntity>> combos) => [
  for (final c in combos) [for (final i in c) i.meal.name],
];

void main() {
  test('the most frequent breakfast combination comes first', () {
    final history = [
      for (final d in [1, 3, 5]) ...[
        intake('Müsli', _daysAgo(d)),
        intake('Milch', _daysAgo(d)),
      ],
      intake('Brötchen', _daysAgo(2)),
      intake('Brötchen', _daysAgo(4)),
      intake('Müsli', _daysAgo(6)),
    ];
    final combos = UsualMealUseCase.combinations(
      history,
      IntakeTypeEntity.breakfast,
      now: _now,
    );
    expect(_names(combos), [
      ['Müsli', 'Milch'],
      ['Brötchen'],
      ['Müsli'],
    ]);
  });

  test('order within a day does not change the combination', () {
    final history = [
      intake('Müsli', _daysAgo(1)),
      intake('Milch', _daysAgo(1)),
      intake('Milch', _daysAgo(2)),
      intake('Müsli', _daysAgo(2)),
    ];
    expect(
      UsualMealUseCase.combinations(
        history,
        IntakeTypeEntity.breakfast,
        now: _now,
      ),
      hasLength(1),
    );
  });

  test('a tie goes to the more recent combination, amounts from its '
      'latest day', () {
    final history = [
      intake('Brötchen', _daysAgo(3)),
      intake('Müsli', _daysAgo(2), amount: 50),
      intake('Müsli', _daysAgo(8), amount: 80),
      intake('Brötchen', _daysAgo(9)),
    ];
    final first = UsualMealUseCase.combinations(
      history,
      IntakeTypeEntity.breakfast,
      now: _now,
    ).first;
    expect(first.single.meal.name, 'Müsli');
    expect(first.single.amount, 50);
  });

  test('only the meal slot asked for, and only the last 30 days', () {
    final history = [
      intake('Pizza', _daysAgo(1), type: IntakeTypeEntity.dinner),
      intake('Porridge', _daysAgo(40)),
      intake('Porridge', _daysAgo(41)),
      intake('Toast', _daysAgo(10)),
    ];
    expect(
      _names(
        UsualMealUseCase.combinations(
          history,
          IntakeTypeEntity.breakfast,
          now: _now,
        ),
      ),
      [
        ['Toast'],
      ],
    );
  });

  test('no history, no usual meal', () {
    expect(
      UsualMealUseCase.combinations(
        const [],
        IntakeTypeEntity.breakfast,
        now: _now,
      ),
      isEmpty,
    );
  });
}
