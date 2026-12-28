import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/package_size.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_price_quote.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/compute_recipe_cost_usecase.dart';

import 'store_price_test_helpers.dart';

void main() {
  const useCase = ComputeRecipeCostUseCase();

  group('price per portion', () {
    test('amount ÷ package size × package price, split by servings', () {
      final oats = product('oats', size: '500 g', price: 85);
      final milk = product('milk', size: '1 l', price: 95);
      final r = recipe([
        ingredient('Oats', 200, 'g', linkedTo: oats),
        ingredient('Milk', 0.5, 'l', linkedTo: milk),
      ], servings: 2);

      final cost = useCase.compute(r, quotesFor([oats, milk]), now: testNow);

      // 200/500 × 85 = 34; 500/1000 × 95 = 47.5
      expect(cost.lines[0].costCents, closeTo(34, 1e-9));
      expect(cost.lines[1].costCents, closeTo(47.5, 1e-9));
      expect(cost.isComplete, isTrue);
      expect(cost.totalCents, closeTo(81.5, 1e-9));
      expect(cost.perPortionCents, closeTo(40.75, 1e-9));
    });

    test('kg amount against a gram package', () {
      final chicken = product('chicken', size: '400 g', price: 449);
      final r = recipe([ingredient('Chicken', 1, 'kg', linkedTo: chicken)]);
      final cost = useCase.compute(r, quotesFor([chicken]), now: testNow);
      expect(cost.totalCents, closeTo(1122.5, 1e-9));
    });

    test('pieces against a piece package', () {
      final eggs = product('eggs', size: '10 Stück', price: 289);
      final r = recipe([ingredient('Eggs', 3, 'Stück', linkedTo: eggs)]);
      final cost = useCase.compute(r, quotesFor([eggs]), now: testNow);
      expect(cost.totalCents, closeTo(86.7, 1e-9));
    });

    test('a serving with an explicit weight is priced', () {
      final yogurt = product('yog', size: '500 g', price: 99);
      final r = recipe([
        ingredient(
          'Yogurt',
          2,
          'serving',
          linkedTo: yogurt,
          servingQuantity: 125,
          servingUnit: 'g',
        ),
      ]);
      final cost = useCase.compute(r, quotesFor([yogurt]), now: testNow);
      expect(cost.totalCents, closeTo(49.5, 1e-9));
    });

    test('without servings the total is known but the portion is not', () {
      final oats = product('oats', size: '500 g', price: 85);
      final r = recipe([ingredient('Oats', 500, 'g', linkedTo: oats)]);
      final cost = useCase.compute(r, quotesFor([oats]), now: testNow);
      expect(cost.totalCents, 85);
      expect(cost.perPortionCents, isNull);
    });

    test('falls back to the comparison price when size is unknown', () {
      final cheese = product(
        'cheese',
        name: 'Käse am Stück',
        price: 279,
        comparisonText: '9,30 €/1 kg',
        comparisonCents: 930,
      );
      final r = recipe([ingredient('Cheese', 100, 'g', linkedTo: cheese)]);
      final cost = useCase.compute(r, quotesFor([cheese]), now: testNow);
      expect(cost.totalCents, closeTo(93, 1e-9));
    });
  });

  group('unknown instead of guessed', () {
    test('grams against a litre package', () {
      final milk = product('milk', size: '1 l', price: 95);
      final r = recipe([ingredient('Milk', 200, 'g', linkedTo: milk)]);
      final cost = useCase.compute(r, quotesFor([milk]), now: testNow);
      expect(
        cost.lines.single.status,
        IngredientCostStatus.amountNotComparable,
      );
      expect(cost.totalCents, isNull);
      expect(cost.perPortionCents, isNull);
      expect(cost.proteinPerEuro, isNull);
    });

    test('a serving without weight', () {
      final p = product('p', size: '500 g', price: 100);
      final r = recipe([ingredient('X', 1, 'serving', linkedTo: p)]);
      final cost = useCase.compute(r, quotesFor([p]), now: testNow);
      expect(
        cost.lines.single.status,
        IngredientCostStatus.amountNotComparable,
      );
    });

    test('no package size and no comparison price', () {
      final p = product('p', name: 'Gemüsemix', price: 199);
      final r = recipe([ingredient('Mix', 300, 'g', linkedTo: p)]);
      final cost = useCase.compute(r, quotesFor([p]), now: testNow);
      expect(
        cost.lines.single.status,
        IngredientCostStatus.amountNotComparable,
      );
    });

    test('a product without price', () {
      final p = product('p', size: '500 g');
      final r = recipe([ingredient('X', 100, 'g', linkedTo: p)]);
      final cost = useCase.compute(r, quotesFor([p]), now: testNow);
      expect(cost.lines.single.status, IngredientCostStatus.noPrice);
    });

    test('a linked product that was never fetched', () {
      final p = product('p', size: '500 g', price: 85);
      final r = recipe([ingredient('X', 100, 'g', linkedTo: p)]);
      final cost = useCase.compute(r, const {}, now: testNow);
      expect(cost.lines.single.status, IngredientCostStatus.noPrice);
    });

    test('one unlinked ingredient leaves only a lower bound', () {
      final oats = product('oats', size: '500 g', price: 85);
      final r = recipe([
        ingredient('Oats', 500, 'g', linkedTo: oats),
        ingredient('Salt', 2, 'g'),
      ], servings: 2);
      final cost = useCase.compute(r, quotesFor([oats]), now: testNow);
      expect(cost.lines[1].status, IngredientCostStatus.notLinked);
      expect(cost.isComplete, isFalse);
      expect(cost.knownCents, 85);
      expect(cost.totalCents, isNull);
      expect(cost.perPortionCents, isNull);
    });
  });

  test('protein per euro uses the recipe nutrition', () {
    final oats = product('oats', size: '500 g', price: 100);
    // 1000 g recipe at 13 g protein / 100 g = 130 g protein for 1 €.
    final r = recipe([
      ingredient('Oats', 500, 'g', linkedTo: oats),
    ], protein100: 13);
    final cost = useCase.compute(r, quotesFor([oats]), now: testNow);
    expect(cost.proteinPerEuro, closeTo(130, 1e-9));
  });

  test('availability warnings list discontinued and delisted products', () {
    final gone = product(
      'gone',
      size: '500 g',
      price: 100,
      availability: StoreAvailability.discontinued,
    );
    final delisted = product('delisted', size: '500 g', price: 100);
    final fine = product('fine', size: '500 g', price: 100);
    final r = recipe([
      ingredient('A', 100, 'g', linkedTo: gone),
      ingredient('B', 100, 'g', linkedTo: delisted),
      ingredient('C', 100, 'g', linkedTo: fine),
    ]);
    final quotes = {
      ...quotesFor([gone, fine]),
      delisted.key: StorePriceQuote(product: delisted, notListed: true),
    };
    final cost = useCase.compute(r, quotes, now: testNow);
    expect(cost.availabilityWarnings.map((l) => l.product!.productId), [
      'gone',
      'delisted',
    ]);
  });

  group('staleness of a recipe cost', () {
    test('fresh prices', () {
      final p = product('p', size: '500 g', price: 85);
      final r = recipe([ingredient('X', 100, 'g', linkedTo: p)]);
      final cost = useCase.compute(r, quotesFor([p]), now: testNow);
      expect(cost.isStale, isFalse);
      expect(cost.oldestFetchedAt, testNow);
    });

    test('one old price makes the result stale and sets oldestFetchedAt', () {
      final old = testNow.subtract(const Duration(days: 4));
      final a = product('a', size: '500 g', price: 85);
      final b = product('b', size: '500 g', price: 85, fetchedAt: old);
      final r = recipe([
        ingredient('A', 100, 'g', linkedTo: a),
        ingredient('B', 100, 'g', linkedTo: b),
      ]);
      final cost = useCase.compute(r, quotesFor([a, b]), now: testNow);
      expect(cost.isStale, isTrue);
      expect(cost.oldestFetchedAt, old);
    });

    test('a failed refresh makes a fresh price stale', () {
      final p = product('p', size: '500 g', price: 85);
      final r = recipe([ingredient('X', 100, 'g', linkedTo: p)]);
      final cost = useCase.compute(
        r,
        quotesFor([p], refreshFailed: true),
        now: testNow,
      );
      expect(cost.isStale, isTrue);
    });
  });

  test('comparisonReference parses the reference amount', () {
    expect(
      ComputeRecipeCostUseCase.comparisonReference('1,70 €/1 kg'),
      const PackageSize(QuantityDimension.mass, 1000),
    );
    expect(
      ComputeRecipeCostUseCase.comparisonReference('0,30 €/100 g'),
      const PackageSize(QuantityDimension.mass, 100),
    );
    expect(
      ComputeRecipeCostUseCase.comparisonReference('0,85 €/l'),
      const PackageSize(QuantityDimension.volume, 1000),
    );
    expect(ComputeRecipeCostUseCase.comparisonReference('0,85 €'), isNull);
  });
}
