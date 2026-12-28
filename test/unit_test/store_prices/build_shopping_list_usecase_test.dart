import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/package_size.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/build_shopping_list_usecase.dart';

import 'store_price_test_helpers.dart';

void main() {
  const useCase = BuildShoppingListUseCase();

  test('groups lines by store in store order', () {
    final oats = product(
      'oats',
      name: 'Haferflocken',
      size: '500 g',
      price: 85,
    );
    final skyr = product(
      'skyr',
      store: StoreEntity.edeka,
      name: 'Skyr',
      size: '450 g',
      price: 199,
    );
    final r = recipe([
      ingredient('Skyr', 300, 'g', linkedTo: skyr),
      ingredient('Oats', 100, 'g', linkedTo: oats),
    ]);

    final list = useCase.build([
      ShoppingListRequest(r),
    ], quotesFor([oats, skyr]));

    expect(list.groups.map((g) => g.store), [
      StoreEntity.aldiSued,
      StoreEntity.edeka,
    ]);
    expect(list.groups[0].lines.single.product.productId, 'oats');
    expect(list.groups[1].lines.single.product.productId, 'skyr');
    expect(list.unassigned, isEmpty);
  });

  test('merges the same product across recipes and rounds up packages', () {
    final oats = product('oats', size: '500 g', price: 85);
    final breakfast = recipe([
      ingredient('Oats', 300, 'g', linkedTo: oats),
    ], id: 'a');
    final cookies = recipe([
      ingredient('Haferflocken', 250, 'g', linkedTo: oats),
    ], id: 'b');

    final list = useCase.build([
      ShoppingListRequest(breakfast),
      ShoppingListRequest(cookies),
    ], quotesFor([oats]));

    final line = list.groups.single.lines.single;
    expect(line.needed, const BaseQuantity(QuantityDimension.mass, 550));
    expect(line.packageCount, 2);
    expect(line.lineCents, 170);
    expect(line.ingredientNames, ['Oats', 'Haferflocken']);
    expect(list.groups.single.knownCents, 170);
    expect(list.isComplete, isTrue);
  });

  test('batches multiply the needed amount', () {
    final milk = product('milk', size: '1 l', price: 95);
    final r = recipe([ingredient('Milk', 400, 'ml', linkedTo: milk)]);
    final list = useCase.build([
      ShoppingListRequest(r, batches: 3),
    ], quotesFor([milk]));
    final line = list.groups.single.lines.single;
    expect(line.needed!.amount, 1200);
    expect(line.packageCount, 2);
  });

  test('an exact multiple does not add a package', () {
    expect(BuildShoppingListUseCase.packagesFor(1000, 500), 2);
    expect(BuildShoppingListUseCase.packagesFor(1000.0000001, 500), 2);
    expect(BuildShoppingListUseCase.packagesFor(1001, 500), 3);
    expect(BuildShoppingListUseCase.packagesFor(1, 500), 1);
    expect(BuildShoppingListUseCase.packagesFor(0, 500), 0);
  });

  test('unknown package size keeps the line with an unknown count', () {
    final mix = product('mix', name: 'Gemüsemix', price: 199);
    final r = recipe([ingredient('Mix', 300, 'g', linkedTo: mix)]);
    final list = useCase.build([ShoppingListRequest(r)], quotesFor([mix]));
    final line = list.groups.single.lines.single;
    expect(line.packageCount, isNull);
    expect(line.lineCents, isNull);
    expect(list.groups.single.isComplete, isFalse);
  });

  test('incompatible units make the count unknown', () {
    final milk = product('milk', size: '1 l', price: 95);
    final r = recipe([ingredient('Milk', 200, 'g', linkedTo: milk)]);
    final list = useCase.build([ShoppingListRequest(r)], quotesFor([milk]));
    expect(list.groups.single.lines.single.packageCount, isNull);
  });

  test('unlinked and never-fetched ingredients are listed apart', () {
    final ghost = product('ghost', size: '500 g', price: 85);
    final r = recipe([
      ingredient('Salt', 5, 'g'),
      ingredient('Ghost', 100, 'g', linkedTo: ghost),
    ]);
    final list = useCase.build([ShoppingListRequest(r, batches: 2)], const {});
    expect(list.groups, isEmpty);
    expect(list.unassigned.map((u) => u.name), ['Salt', 'Ghost']);
    expect(list.unassigned.first.amount, 10);
    expect(list.isComplete, isFalse);
  });
}
