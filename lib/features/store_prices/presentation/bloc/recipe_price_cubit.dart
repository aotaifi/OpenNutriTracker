import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/features/recipes/domain/usecase/log_recipe_portion_usecase.dart';
import 'package:opennutritracker/features/store_prices/data/dbo/cooked_recipe_log_dbo.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_price_quote.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/compute_recipe_cost_usecase.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/get_recipe_price_quotes_usecase.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/link_ingredient_product_usecase.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/log_cooked_recipe_usecase.dart';
import 'package:opennutritracker/features/sync/presentation/share_sync_cubit.dart';

class RecipePriceState extends Equatable {
  final RecipeEntity? recipe;
  final Map<String, StorePriceQuote> quotes;
  final RecipeCost? cost;
  final bool refreshing;

  /// The latest refresh could not update at least one price.
  final bool refreshFailed;

  const RecipePriceState({
    this.recipe,
    this.quotes = const {},
    this.cost,
    this.refreshing = false,
    this.refreshFailed = false,
  });

  RecipePriceState copyWith({
    RecipeEntity? recipe,
    Map<String, StorePriceQuote>? quotes,
    RecipeCost? cost,
    bool? refreshing,
    bool? refreshFailed,
  }) => RecipePriceState(
    recipe: recipe ?? this.recipe,
    quotes: quotes ?? this.quotes,
    cost: cost ?? this.cost,
    refreshing: refreshing ?? this.refreshing,
    refreshFailed: refreshFailed ?? this.refreshFailed,
  );

  @override
  List<Object?> get props => [recipe, quotes, cost, refreshing, refreshFailed];
}

/// Prices one recipe: shows cached prices at once, then refreshes them
/// from the stores in the background.
class RecipePriceCubit extends Cubit<RecipePriceState> {
  final GetRecipePriceQuotesUseCase _quotes;
  final ComputeRecipeCostUseCase _compute;
  final LinkIngredientProductUseCase _link;
  final LogCookedRecipeUseCase _logCooked;
  final LogRecipePortionUseCase _logPortion;
  final ShareSyncCubit _shareSync;
  final DateTime Function() _now;

  RecipePriceCubit(
    this._quotes,
    this._compute,
    this._link,
    this._logCooked,
    this._logPortion,
    this._shareSync, {
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now,
       super(const RecipePriceState());

  RecipeCost _costFor(RecipeEntity recipe, Map<String, StorePriceQuote> q) =>
      _compute.compute(recipe, q, now: _now());

  /// Shows [recipe] with cached prices, then refreshes them.
  Future<void> load(RecipeEntity recipe, {bool refresh = true}) async {
    final cached = _quotes.cached([recipe]);
    emit(
      state.copyWith(
        recipe: recipe,
        quotes: cached,
        cost: _costFor(recipe, cached),
        refreshFailed: false,
      ),
    );
    if (refresh) await this.refresh();
  }

  Future<void> refresh() async {
    final recipe = state.recipe;
    if (recipe == null || state.refreshing) return;
    if (!recipe.ingredients.any((i) => i.storeLink != null)) return;
    emit(state.copyWith(refreshing: true));
    final fresh = await _quotes.refresh([recipe]);
    if (isClosed) return;
    // The recipe may have changed while the refresh ran (e.g. a new link).
    final current = state.recipe ?? recipe;
    final merged = {...state.quotes, ...fresh};
    emit(
      state.copyWith(
        quotes: merged,
        cost: _costFor(current, merged),
        refreshing: false,
        refreshFailed: fresh.values.any((q) => q.refreshFailed),
      ),
    );
  }

  /// Links ingredient [index] to [product] (null unlinks) and returns the
  /// saved recipe.
  Future<RecipeEntity?> linkProduct(
    int index,
    StoreProductEntity? product,
  ) async {
    final recipe = state.recipe;
    if (recipe == null) return null;
    final updated = await _link.link(recipe, index, product);
    if (isClosed) return updated;
    await load(updated, refresh: false);
    return updated;
  }

  /// Records the cost of [portions], logs the cook's own portion into the
  /// diary and tells the other phone when the recipe was planned today.
  Future<CookedRecipeLogDBO?> logCooked(int portions) async {
    final recipe = state.recipe;
    final cost = state.cost;
    if (recipe == null || cost == null || portions <= 0) return null;
    final now = _now();
    final entry = await _logCooked.log(
      recipe,
      cost,
      portions: portions,
      cookedAt: now,
    );
    await _logPortion.log(recipe, now);
    await _shareSync.recordCooked(recipe, now);
    return entry;
  }
}
