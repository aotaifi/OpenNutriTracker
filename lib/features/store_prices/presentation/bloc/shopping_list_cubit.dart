import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_all_recipes_usecase.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_price_quote.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/build_shopping_list_usecase.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/get_recipe_price_quotes_usecase.dart';

class ShoppingListState extends Equatable {
  final List<RecipeEntity> recipes;

  /// Recipe id → how many times it will be cooked (0 = not selected).
  final Map<String, int> batches;
  final ShoppingList? list;
  final Map<String, StorePriceQuote> quotes;
  final bool refreshing;

  const ShoppingListState({
    this.recipes = const [],
    this.batches = const {},
    this.list,
    this.quotes = const {},
    this.refreshing = false,
  });

  ShoppingListState copyWith({
    List<RecipeEntity>? recipes,
    Map<String, int>? batches,
    ShoppingList? list,
    Map<String, StorePriceQuote>? quotes,
    bool? refreshing,
  }) => ShoppingListState(
    recipes: recipes ?? this.recipes,
    batches: batches ?? this.batches,
    list: list ?? this.list,
    quotes: quotes ?? this.quotes,
    refreshing: refreshing ?? this.refreshing,
  );

  List<RecipeEntity> get selected =>
      recipes.where((r) => (batches[r.id] ?? 0) > 0).toList();

  @override
  List<Object?> get props => [recipes, batches, list, quotes, refreshing];
}

class ShoppingListCubit extends Cubit<ShoppingListState> {
  final GetAllRecipesUseCase _recipes;
  final GetRecipePriceQuotesUseCase _quotes;
  final BuildShoppingListUseCase _build;

  ShoppingListCubit(this._recipes, this._quotes, this._build)
    : super(const ShoppingListState());

  /// A recipe id listed twice is shopped for twice.
  Future<void> load(Iterable<String> initialRecipeIds) async {
    final recipes = List<RecipeEntity>.from(_recipes.getAll())
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final batches = <String, int>{};
    for (final id in initialRecipeIds) {
      batches[id] = (batches[id] ?? 0) + 1;
    }
    final quotes = _quotes.cached(recipes);
    emit(ShoppingListState(recipes: recipes, batches: batches, quotes: quotes));
    _rebuild();
    await refresh();
  }

  void setBatches(String recipeId, int count) {
    final batches = Map<String, int>.from(state.batches)
      ..[recipeId] = count < 0 ? 0 : count;
    emit(state.copyWith(batches: batches));
    _rebuild();
  }

  Future<void> refresh() async {
    final selected = state.selected;
    if (selected.isEmpty || state.refreshing) return;
    emit(state.copyWith(refreshing: true));
    final fresh = await _quotes.refresh(selected);
    if (isClosed) return;
    emit(
      state.copyWith(quotes: {...state.quotes, ...fresh}, refreshing: false),
    );
    _rebuild();
  }

  void _rebuild() {
    final requests = [
      for (final recipe in state.selected)
        ShoppingListRequest(
          recipe,
          batches: (state.batches[recipe.id] ?? 0).toDouble(),
        ),
    ];
    emit(state.copyWith(list: _build.build(requests, state.quotes)));
  }
}
