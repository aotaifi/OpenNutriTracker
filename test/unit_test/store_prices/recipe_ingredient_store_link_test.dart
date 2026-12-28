import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/data/dbo/recipe_ingredient_dbo.dart';
import 'package:opennutritracker/core/domain/entity/recipe_ingredient_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/log_cooked_recipe_usecase.dart';

import 'store_price_test_helpers.dart';

Map<String, dynamic> _json(RecipeIngredientDBO dbo) =>
    jsonDecode(jsonEncode(dbo.toJson())) as Map<String, dynamic>;

void main() {
  group('RecipeIngredient store link', () {
    test('survives the DBO round trip', () {
      final linked = ingredient(
        'Oats',
        100,
        'g',
        linkedTo: product('000000000000577773'),
      );
      final back = RecipeIngredientEntity.fromDBO(linked.toDBO());
      expect(
        back.storeLink,
        const StoreProductLink(
          store: StoreEntity.aldiSued,
          productId: '000000000000577773',
        ),
      );
    });

    test('JSON written before links existed loads unlinked', () {
      final json = _json(ingredient('Oats', 100, 'g').toDBO())
        ..remove('linkedStore')
        ..remove('linkedProductId');
      final dbo = RecipeIngredientDBO.fromJson(json);
      expect(RecipeIngredientEntity.fromDBO(dbo).storeLink, isNull);
    });

    test('an unknown store name loads unlinked', () {
      final dbo = ingredient('Oats', 100, 'g').toDBO();
      final json = _json(dbo)
        ..['linkedStore'] = 'rewe'
        ..['linkedProductId'] = '1';
      final back = RecipeIngredientEntity.fromDBO(
        RecipeIngredientDBO.fromJson(json),
      );
      expect(back.storeLink, isNull);
    });

    test('copyWith keeps the link unless cleared', () {
      final linked = ingredient('Oats', 100, 'g', linkedTo: product('p'));
      expect(linked.copyWith(amount: 200).storeLink, linked.storeLink);
      expect(linked.copyWith(clearStoreLink: true).storeLink, isNull);
    });
  });

  group('LogCookedRecipeUseCase.portionFactor', () {
    test('portions over servings', () {
      final r = recipe(const [], servings: 4);
      expect(LogCookedRecipeUseCase.portionFactor(r, 2), 0.5);
    });

    test('without servings one portion is the whole recipe', () {
      final r = recipe(const []);
      expect(LogCookedRecipeUseCase.portionFactor(r, 2), 2);
    });
  });
}
