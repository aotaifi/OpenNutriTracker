import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/voice_commands/domain/suggest_recipes_usecase.dart';

import 'voice_test_helpers.dart';

final _now = DateTime(2026, 12, 28, 18);

RecipeSuggestion _suggestion(
  String id, {
  required double kcal,
  double? proteinPerEuro,
  int? eatenDaysAgo,
}) => RecipeSuggestion(
  recipe: recipe(id),
  kcalPerPortion: kcal,
  proteinPerEuro: proteinPerEuro,
  lastEaten: eatenDaysAgo == null
      ? null
      : _now.subtract(Duration(days: eatenDaysAgo)),
);

List<String> _rank(List<RecipeSuggestion> c, {double remaining = 700}) => [
  for (final s in SuggestRecipesUseCase.rank(
    c,
    remainingKcal: remaining,
    now: _now,
  ))
    s.recipe.id,
];

void main() {
  test('kcal per portion uses the servings count', () {
    expect(SuggestRecipesUseCase.kcalPerPortion(recipe('a')), 500);
    expect(
      SuggestRecipesUseCase.kcalPerPortion(recipe('b', servings: null)),
      1000,
    );
  });

  test('the portion closest to the calories left wins', () {
    expect(
      _rank([
        _suggestion('far', kcal: 1500),
        _suggestion('close', kcal: 650),
        _suggestion('small', kcal: 200),
      ]),
      ['close', 'small', 'far'],
    );
  });

  test('more protein per euro breaks an equal fit', () {
    expect(
      _rank([
        _suggestion('pricey', kcal: 700, proteinPerEuro: 10),
        _suggestion('unpriced', kcal: 700),
        _suggestion('cheap', kcal: 700, proteinPerEuro: 40),
      ]),
      ['cheap', 'unpriced', 'pricey'],
    );
  });

  test('a recipe eaten recently drops back', () {
    expect(
      _rank([
        _suggestion('yesterday', kcal: 700, eatenDaysAgo: 1),
        _suggestion('weeks ago', kcal: 700, eatenDaysAgo: 20),
        _suggestion('never', kcal: 700),
      ]),
      ['never', 'weeks ago', 'yesterday'],
    );
  });

  test('at most three, ties by name', () {
    expect(
      _rank([
        for (final id in ['d', 'c', 'b', 'a']) _suggestion(id, kcal: 700),
      ]),
      ['a', 'b', 'c'],
    );
  });

  test('no calories left still ranks by value and freshness', () {
    expect(
      _rank([
        _suggestion('old', kcal: 300, eatenDaysAgo: 1),
        _suggestion('new', kcal: 900),
      ], remaining: -100),
      ['new', 'old'],
    );
  });
}
