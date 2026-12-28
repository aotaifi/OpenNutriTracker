import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/core/domain/entity/recipe_ingredient_entity.dart';
import 'package:opennutritracker/features/store_prices/data/repository/store_price_repository.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_price_quote.dart';

/// Collects the price quotes for every store product linked from the
/// given recipes, keyed by `StoreProductLink.key`.
class GetRecipePriceQuotesUseCase {
  final StorePriceRepository _repository;

  GetRecipePriceQuotesUseCase(this._repository);

  static Map<String, StoreProductLink> _links(Iterable<RecipeEntity> recipes) =>
      {
        for (final recipe in recipes)
          for (final ingredient in recipe.ingredients)
            if (ingredient.storeLink != null)
              ingredient.storeLink!.key: ingredient.storeLink!,
      };

  /// Last known prices only; no network.
  Map<String, StorePriceQuote> cached(Iterable<RecipeEntity> recipes) => {
    for (final MapEntry(:key, value: link) in _links(recipes).entries)
      key: _repository.cachedQuote(link.store, link.productId),
  };

  /// Re-reads every linked product from its store, in parallel. Products
  /// whose refresh fails keep their cached data, flagged as such.
  Future<Map<String, StorePriceQuote>> refresh(
    Iterable<RecipeEntity> recipes,
  ) async {
    final links = _links(recipes);
    final quotes = await Future.wait(
      links.values.map((l) => _repository.refresh(l.store, l.productId)),
    );
    return Map.fromIterables(links.keys, quotes);
  }
}
