import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/core/domain/entity/recipe_ingredient_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/package_size.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_price_quote.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';

enum IngredientCostStatus {
  /// No store product linked to the ingredient.
  notLinked,

  /// Linked, but no price is known (never fetched, or listed without one).
  noPrice,

  /// Price known, but the ingredient amount and the package size cannot be
  /// related (unknown package size, `serving` without weight, g vs. l).
  amountNotComparable,

  ok,
}

class IngredientCost {
  final RecipeIngredientEntity ingredient;
  final StorePriceQuote? quote;
  final IngredientCostStatus status;

  /// Cost of the ingredient's amount in (fractional) cents, set only for
  /// [IngredientCostStatus.ok].
  final double? costCents;

  /// Ingredient amount in the package's base unit, when computable.
  final BaseQuantity? needed;

  const IngredientCost({
    required this.ingredient,
    required this.quote,
    required this.status,
    this.costCents,
    this.needed,
  });

  StoreProductEntity? get product => quote?.product;
}

class RecipeCost {
  final List<IngredientCost> lines;

  /// Sum of every ingredient whose cost is known, in cents.
  final double knownCents;

  /// True only when every ingredient has a computed cost.
  final bool isComplete;

  final int? servings;

  /// Protein of the whole recipe in grams, if the food data knows it.
  final double? totalProteinG;

  /// Oldest price date the result depends on.
  final DateTime? oldestFetchedAt;

  /// Any price used is stale (old, refresh failed, or delisted).
  final bool isStale;

  const RecipeCost({
    required this.lines,
    required this.knownCents,
    required this.isComplete,
    required this.servings,
    required this.totalProteinG,
    required this.oldestFetchedAt,
    required this.isStale,
  });

  /// Whole-recipe cost in cents; null when any ingredient is unknown.
  double? get totalCents => isComplete ? knownCents : null;

  /// Null unless the total is known and the recipe has servings.
  double? get perPortionCents {
    final total = totalCents;
    final s = servings;
    if (total == null || s == null || s <= 0) return null;
    return total / s;
  }

  /// Grams of protein per euro spent; null when not computable.
  double? get proteinPerEuro {
    final total = totalCents;
    final protein = totalProteinG;
    if (total == null || protein == null || total <= 0) return null;
    return protein / (total / 100);
  }

  /// Ingredients whose product is not on the shelf right now.
  List<IngredientCost> get availabilityWarnings => lines
      .where(
        (l) =>
            (l.product?.availability.isWarning ?? false) ||
            (l.quote?.notListed ?? false),
      )
      .toList();

  bool get hasAnyLink =>
      lines.any((l) => l.status != IngredientCostStatus.notLinked);
}

/// Prices a recipe from its ingredients' linked store products.
///
/// Price of an ingredient = needed amount ÷ package size × package price.
/// When that relation cannot be established exactly, the ingredient's cost
/// is reported as unknown — never estimated.
class ComputeRecipeCostUseCase {
  final PriceStalenessPolicy policy;

  const ComputeRecipeCostUseCase({this.policy = const PriceStalenessPolicy()});

  RecipeCost compute(
    RecipeEntity recipe,
    Map<String, StorePriceQuote> quotes, {
    required DateTime now,
  }) {
    final lines = <IngredientCost>[];
    var known = 0.0;
    var complete = recipe.ingredients.isNotEmpty;
    var stale = false;
    DateTime? oldest;

    for (final ingredient in recipe.ingredients) {
      final line = costIngredient(ingredient, quotes);
      lines.add(line);
      if (line.costCents != null) {
        known += line.costCents!;
      } else {
        complete = false;
      }
      final quote = line.quote;
      if (quote != null) {
        if (quote.isStale(now: now, policy: policy)) stale = true;
        final fetched = quote.product?.fetchedAt;
        if (fetched != null && (oldest == null || fetched.isBefore(oldest))) {
          oldest = fetched;
        }
      }
    }

    final protein100 = recipe.aggregatedNutrimentsPer100.proteins100;
    return RecipeCost(
      lines: lines,
      knownCents: known,
      isComplete: complete,
      servings: recipe.servingsCount,
      totalProteinG: protein100 == null
          ? null
          : protein100 * recipe.totalWeightG / 100,
      oldestFetchedAt: oldest,
      isStale: stale,
    );
  }

  IngredientCost costIngredient(
    RecipeIngredientEntity ingredient,
    Map<String, StorePriceQuote> quotes,
  ) {
    final link = ingredient.storeLink;
    if (link == null) {
      return IngredientCost(
        ingredient: ingredient,
        quote: null,
        status: IngredientCostStatus.notLinked,
      );
    }
    final quote = quotes[link.key];
    final product = quote?.product;
    if (product == null || product.priceCents == null) {
      return IngredientCost(
        ingredient: ingredient,
        quote: quote,
        status: IngredientCostStatus.noPrice,
      );
    }
    final needed = neededQuantity(ingredient);
    final cents = needed == null ? null : costOf(needed, product);
    return IngredientCost(
      ingredient: ingredient,
      quote: quote,
      status: cents == null
          ? IngredientCostStatus.amountNotComparable
          : IngredientCostStatus.ok,
      costCents: cents,
      needed: needed,
    );
  }

  /// The ingredient amount as a [BaseQuantity]. A `serving` counts only
  /// when the food data gives the serving an explicit g or ml weight.
  static BaseQuantity? neededQuantity(RecipeIngredientEntity ingredient) {
    if (ingredient.unit == 'serving') {
      final meal = ingredient.snapshotMeal;
      final perServing = meal.servingQuantity;
      if (perServing == null || perServing <= 0) return null;
      return UnitConversion.toBase(
        ingredient.amount * perServing,
        meal.servingUnit ?? '',
      );
    }
    return UnitConversion.toBase(ingredient.amount, ingredient.unit);
  }

  /// Cost in cents of [needed] of [product]; null when not computable.
  static double? costOf(BaseQuantity needed, StoreProductEntity product) {
    final price = product.priceCents;
    if (price == null) return null;
    final size = product.packageSize;
    if (size != null) {
      if (!needed.isCompatibleWith(size.dimension)) return null;
      return needed.amount / size.baseAmount * price;
    }
    // No package size: fall back to the printed comparison price
    // ("1,70 €/1 kg"), which carries its own reference amount.
    final reference = comparisonReference(product.comparisonPriceText);
    final comparison = product.comparisonPriceCents;
    if (reference == null || comparison == null) return null;
    if (!needed.isCompatibleWith(reference.dimension)) return null;
    return needed.amount / reference.baseAmount * comparison;
  }

  static final _comparisonUnit = RegExp(
    r'/\s*(\d+(?:[.,]\d+)?)?\s*(kg|g|ml|l|stück|stk\.?)\s*$',
    caseSensitive: false,
  );

  /// Reference amount of a comparison price text ("1,70 €/1 kg" → 1000 g).
  static PackageSize? comparisonReference(String? text) {
    if (text == null) return null;
    final m = _comparisonUnit.firstMatch(text.replaceAll('\u00a0', ' '));
    if (m == null) return null;
    final amount = m.group(1) ?? '1';
    return PackageSize.tryParse('$amount ${m.group(2)}');
  }
}
