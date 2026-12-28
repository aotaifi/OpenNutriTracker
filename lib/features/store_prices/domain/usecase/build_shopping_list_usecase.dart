import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/package_size.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_price_quote.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/compute_recipe_cost_usecase.dart';

/// One recipe to shop for, cooked [batches] times (1 = the recipe as saved).
class ShoppingListRequest {
  final RecipeEntity recipe;
  final double batches;

  const ShoppingListRequest(this.recipe, {this.batches = 1});
}

class ShoppingListLine {
  final StoreProductEntity product;
  final StorePriceQuote quote;

  /// Total amount needed across all requested recipes, when every
  /// contributing ingredient amount could be related to the package.
  final BaseQuantity? needed;

  /// Packages to buy; null when the package size is unknown.
  final int? packageCount;

  /// Names of the ingredients this line covers.
  final List<String> ingredientNames;

  const ShoppingListLine({
    required this.product,
    required this.quote,
    required this.needed,
    required this.packageCount,
    required this.ingredientNames,
  });

  /// Price for [packageCount] packages; null when either is unknown.
  int? get lineCents {
    final count = packageCount;
    final price = product.priceCents;
    if (count == null || price == null) return null;
    return count * price;
  }
}

class ShoppingListStoreGroup {
  final StoreEntity store;
  final List<ShoppingListLine> lines;

  const ShoppingListStoreGroup(this.store, this.lines);

  int get knownCents =>
      lines.fold(0, (sum, line) => sum + (line.lineCents ?? 0));

  bool get isComplete => lines.every((l) => l.lineCents != null);
}

/// An ingredient that cannot go on a store list (not linked, or the
/// product was never fetched).
class UnassignedShoppingItem {
  final String name;
  final double amount;
  final String unit;

  const UnassignedShoppingItem(this.name, this.amount, this.unit);
}

class ShoppingList {
  final List<ShoppingListStoreGroup> groups;
  final List<UnassignedShoppingItem> unassigned;

  const ShoppingList(this.groups, this.unassigned);

  int get knownCents => groups.fold(0, (sum, g) => sum + g.knownCents);

  bool get isComplete =>
      unassigned.isEmpty && groups.every((g) => g.isComplete);
}

/// Merges the linked ingredients of several recipes into one list per
/// store, rounding each product up to whole packages.
class BuildShoppingListUseCase {
  const BuildShoppingListUseCase();

  ShoppingList build(
    List<ShoppingListRequest> requests,
    Map<String, StorePriceQuote> quotes,
  ) {
    final accumulators = <String, _LineAccumulator>{};
    final unassigned = <UnassignedShoppingItem>[];

    for (final request in requests) {
      for (final ingredient in request.recipe.ingredients) {
        final name = ingredient.snapshotMeal.name ?? '?';
        final link = ingredient.storeLink;
        final quote = link == null ? null : quotes[link.key];
        final product = quote?.product;
        if (link == null || quote == null || product == null) {
          unassigned.add(
            UnassignedShoppingItem(
              name,
              ingredient.amount * request.batches,
              ingredient.unit,
            ),
          );
          continue;
        }
        final acc = accumulators.putIfAbsent(
          link.key,
          () => _LineAccumulator(product, quote),
        );
        if (!acc.names.contains(name)) acc.names.add(name);
        final needed = ComputeRecipeCostUseCase.neededQuantity(ingredient);
        final size = product.packageSize;
        if (needed == null ||
            size == null ||
            !needed.isCompatibleWith(size.dimension)) {
          acc.comparable = false;
        } else {
          acc.amount += needed.amount * request.batches;
          acc.dimension = size.dimension;
        }
      }
    }

    final byStore = <StoreEntity, List<ShoppingListLine>>{};
    for (final acc in accumulators.values) {
      final size = acc.product.packageSize;
      final comparable = acc.comparable && size != null;
      byStore
          .putIfAbsent(acc.product.store, () => [])
          .add(
            ShoppingListLine(
              product: acc.product,
              quote: acc.quote,
              needed: comparable
                  ? BaseQuantity(acc.dimension ?? size.dimension, acc.amount)
                  : null,
              packageCount: comparable
                  ? packagesFor(acc.amount, size.baseAmount)
                  : null,
              ingredientNames: List.unmodifiable(acc.names),
            ),
          );
    }

    final groups = [
      for (final store in StoreEntity.values)
        if (byStore[store] != null)
          ShoppingListStoreGroup(
            store,
            byStore[store]!
              ..sort((a, b) => a.product.name.compareTo(b.product.name)),
          ),
    ];
    return ShoppingList(groups, unassigned);
  }

  /// Whole packages covering [needed]; a tiny tolerance keeps float noise
  /// (e.g. 500.0000001 g of a 500 g pack) from adding a package.
  static int packagesFor(double needed, double packageBase) {
    if (needed <= 0) return 0;
    final count = (needed / packageBase - 1e-9).ceil();
    return count < 1 ? 1 : count;
  }
}

class _LineAccumulator {
  final StoreProductEntity product;
  final StorePriceQuote quote;
  final List<String> names = [];
  double amount = 0;
  QuantityDimension? dimension;
  bool comparable = true;

  _LineAccumulator(this.product, this.quote);
}
