import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/share_qr_dialog.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/core/utils/navigation_options.dart';
import 'package:opennutritracker/features/meal_detail/meal_detail_screen.dart';
import 'package:opennutritracker/features/recipes/domain/entity/shared_recipe_payload.dart';
import 'package:opennutritracker/features/recipes/presentation/bloc/recipe_detail_bloc.dart';
import 'package:opennutritracker/features/recipes/presentation/screens/recipe_builder_screen.dart';
import 'package:opennutritracker/features/recipes/presentation/widgets/ingredient_list_item.dart';
import 'package:opennutritracker/features/recipes/presentation/widgets/recipe_nutrition_summary.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/barcode_price_lookup.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/presentation/bloc/recipe_price_cubit.dart';
import 'package:opennutritracker/features/store_prices/presentation/screens/shopping_list_screen.dart';
import 'package:opennutritracker/features/store_prices/presentation/screens/store_product_search_screen.dart';
import 'package:opennutritracker/features/store_prices/presentation/widgets/price_format.dart';
import 'package:opennutritracker/features/store_prices/presentation/widgets/recipe_price_section.dart';
import 'package:opennutritracker/generated/l10n.dart';
import 'package:opennutritracker/features/pantry/presentation/pantry_cubit.dart';

class RecipeDetailArguments {
  final String recipeId;
  const RecipeDetailArguments({required this.recipeId});
}

enum _RecipeMenuAction { duplicate, delete }

enum _IngredientLinkAction { link, unlink }

class RecipeDetailScreen extends StatefulWidget {
  const RecipeDetailScreen({super.key});

  @override
  State<RecipeDetailScreen> createState() => _RecipeDetailScreenState();
}

class _RecipeDetailScreenState extends State<RecipeDetailScreen> {
  late RecipeDetailBloc _bloc;
  late final RecipePriceCubit _priceCubit;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _bloc = locator<RecipeDetailBloc>();
    _priceCubit = locator<RecipePriceCubit>();
  }

  @override
  void dispose() {
    _priceCubit.close();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      final args = ModalRoute.of(context)?.settings.arguments
          as RecipeDetailArguments;
      _bloc.add(LoadRecipeEvent(args.recipeId));
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<RecipeDetailBloc, RecipeDetailState>(
      bloc: _bloc,
      listener: (context, state) {
        if (state is RecipeDetailDeleted || state is RecipeDetailMissing) {
          Navigator.of(context).pop();
        } else if (state is RecipeDetailLoaded) {
          _priceCubit.load(state.recipe);
        }
      },
      builder: (context, state) {
        if (state is RecipeDetailLoaded) {
          return _buildLoaded(context, state.recipe);
        }
        return const Scaffold(
          body: Center(child: CircularProgressIndicator()),
        );
      },
    );
  }

  Widget _buildLoaded(BuildContext context, RecipeEntity recipe) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(recipe.name),
        actions: [
          IconButton(
            tooltip: S.of(context).shareRecipeLabel,
            icon: const Icon(Icons.share_outlined),
            onPressed: () {
              final code = SharedRecipePayload.fromRecipe(recipe).toJsonString();
              showDialog(
                context: context,
                builder: (_) => ShareQrDialog(
                  title: S.of(context).shareRecipeLabel,
                  code: code,
                  fileBaseName: 'recipe_qr',
                ),
              );
            },
          ),
          IconButton(
            tooltip: S.of(context).editRecipeTitle,
            icon: const Icon(Icons.edit_outlined),
            onPressed: () async {
              await Navigator.of(context).pushNamed(
                NavigationOptions.recipeBuilderRoute,
                arguments: RecipeBuilderArguments(existing: recipe),
              );
              if (mounted) _bloc.add(LoadRecipeEvent(recipe.id));
            },
          ),
          PopupMenuButton<_RecipeMenuAction>(
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: (action) => _onMenuSelected(context, action, recipe),
            itemBuilder: (context) => [
              PopupMenuItem(
                value: _RecipeMenuAction.duplicate,
                child: Row(
                  children: [
                    const Icon(Icons.copy_outlined),
                    const SizedBox(width: Dimens.spacing12),
                    Text(S.of(context).duplicateRecipeLabel),
                  ],
                ),
              ),
              PopupMenuItem(
                value: _RecipeMenuAction.delete,
                child: Row(
                  children: [
                    const Icon(Icons.delete_outline_rounded),
                    const SizedBox(width: Dimens.spacing12),
                    Text(S.of(context).dialogDeleteLabel),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(Dimens.spacing16),
        children: [
          if (recipe.description != null && recipe.description!.isNotEmpty) ...[
            Text(
              recipe.description!,
              style: textTheme.bodyMedium?.copyWith(color: palette.textMuted),
            ),
            const SizedBox(height: Dimens.spacing16),
          ],
          RecipeNutritionSummary(
            nutrimentsPer100: recipe.aggregatedNutrimentsPer100,
            totalWeightG: recipe.totalWeightG,
          ),
          const SizedBox(height: Dimens.spacing16),
          BlocBuilder<RecipePriceCubit, RecipePriceState>(
            bloc: _priceCubit,
            builder: (context, priceState) => RecipePriceSection(
              state: priceState,
              onRefresh: _priceCubit.refresh,
            ),
          ),
          const SizedBox(height: Dimens.spacing24),
          Text(
            S.of(context).recipeIngredientsLabel,
            style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: Dimens.spacing8),
          BlocBuilder<RecipePriceCubit, RecipePriceState>(
            bloc: _priceCubit,
            builder: (context, priceState) {
              final lines = priceState.cost?.lines;
              return Semantics(
                identifier: 'recipe-ingredient-list',
                child: Column(
                  children: [
                    for (final (index, ingredient)
                        in recipe.ingredients.indexed)
                      IngredientListItem(
                        ingredient: ingredient,
                        priceLine:
                            lines != null &&
                                index < lines.length &&
                                lines[index].ingredient == ingredient
                            ? ingredientPriceLine(context, lines[index])
                            : null,
                        onEdit: () =>
                            _onIngredientTapped(context, recipe, index),
                      ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: Dimens.spacing24),
          Row(
            children: [
              Expanded(
                child: Semantics(
                  identifier: 'recipe-shopping-list',
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).pushNamed(
                      NavigationOptions.shoppingListRoute,
                      arguments: ShoppingListArguments(recipeIds: [recipe.id]),
                    ),
                    icon: const Icon(Icons.shopping_cart_outlined),
                    label: Text(
                      S.of(context).shoppingListTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: Dimens.spacing12),
              Expanded(
                child: Semantics(
                  identifier: 'recipe-cooked-today',
                  child: OutlinedButton.icon(
                    onPressed: () => _onCookedPressed(context, recipe),
                    icon: const Icon(Icons.soup_kitchen_outlined),
                    label: Text(
                      S.of(context).cookedTodayLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: Dimens.spacing12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: Dimens.spacing16),
                shape: Dimens.shapeM,
              ),
              onPressed: () => _onLogPressed(context, recipe),
              icon: const Icon(Icons.add_rounded),
              label: Text(S.of(context).recipeLogCtaLabel),
            ),
          ),
          const SizedBox(height: Dimens.spacing32),
        ],
      ),
    );
  }

  Future<void> _onIngredientTapped(
    BuildContext context,
    RecipeEntity recipe,
    int index,
  ) async {
    final ingredient = recipe.ingredients[index];
    final s = S.of(context);
    var action = _IngredientLinkAction.link;
    if (ingredient.storeLink != null) {
      final picked = await showModalBottomSheet<_IngredientLinkAction>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                identifier: 'ingredient-store-link-change',
                child: ListTile(
                  leading: const Icon(Icons.storefront_outlined),
                  title: Text(s.storeChangeProductLabel),
                  onTap: () =>
                      Navigator.of(ctx).pop(_IngredientLinkAction.link),
                ),
              ),
              Semantics(
                identifier: 'ingredient-store-link-remove',
                child: ListTile(
                  leading: const Icon(Icons.link_off_rounded),
                  title: Text(s.storeUnlinkProductLabel),
                  onTap: () =>
                      Navigator.of(ctx).pop(_IngredientLinkAction.unlink),
                ),
              ),
            ],
          ),
        ),
      );
      if (picked == null) return;
      action = picked;
    }
    if (!context.mounted) return;
    StoreProductEntity? product;
    if (action == _IngredientLinkAction.link) {
      final result = await Navigator.of(context).pushNamed(
        NavigationOptions.storeProductSearchRoute,
        arguments: StoreProductSearchArguments(
          initialQuery: ingredient.snapshotMeal.name ?? '',
          barcode: ingredient.snapshotMeal.source == MealSourceEntity.off &&
                  isBarcode(ingredient.snapshotMeal.code)
              ? ingredient.snapshotMeal.code!.trim()
              : null,
        ),
      );
      if (result is! StoreProductEntity) return;
      product = result;
    }
    await _priceCubit.linkProduct(index, product);
    if (mounted) _bloc.add(LoadRecipeEvent(recipe.id));
  }

  Future<void> _onCookedPressed(
    BuildContext context,
    RecipeEntity recipe,
  ) async {
    final s = S.of(context);
    final portions = await showDialog<int>(
      context: context,
      builder: (ctx) => _PortionsDialog(
        initial: recipe.servingsCount != null && recipe.servingsCount! > 0
            ? recipe.servingsCount!
            : 1,
      ),
    );
    if (portions == null || portions <= 0) return;
    final entry = await _priceCubit.logCooked(portions);
    if (entry == null) return;
    final pantry = locator<PantryCubit>();
    final cook = await pantry.cook(recipe, portions);
    if (!context.mounted) return;
    final total = entry.totalCostCents;
    final saved = total == null
        ? s.cookedTodaySavedNoPrice(portions)
        : s.cookedTodaySaved(portions, PriceFormat.cents(context, total));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          cook == null
              ? saved
              : '$saved\n${s.pantryCookedLabel(pantry.namesOf(cook).join(', '))}',
        ),
        action: cook == null
            ? null
            : SnackBarAction(
                label: s.voiceCommandUndo,
                onPressed: () => pantry.undo(cook),
              ),
      ),
    );
  }

  Future<void> _onMenuSelected(
    BuildContext context,
    _RecipeMenuAction action,
    RecipeEntity recipe,
  ) async {
    switch (action) {
      case _RecipeMenuAction.duplicate:
        // Open the builder with a copy: drop the id (so save() assigns a new
        // one) and append the localized "(copy)" suffix to the name. The
        // user can rename before saving — common workflow is "tweak one
        // ingredient and save as new".
        final suffix = S.of(context).duplicateRecipeNameSuffix;
        final draft = recipe.copyWith(
          id: '',
          name: '${recipe.name} $suffix',
        );
        // copyWith on RecipeEntity always carries the id forward; we want a
        // fresh one. The builder treats an empty id as a "create new"
        // sentinel: it generates a UUID at save time.
        final fresh = RecipeEntity(
          id: '',
          name: draft.name,
          description: draft.description,
          ingredients: draft.ingredients,
          totalWeightG: draft.totalWeightG,
          aggregatedNutrimentsPer100: draft.aggregatedNutrimentsPer100,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          servingsCount: draft.servingsCount,
          tags: draft.tags,
        );
        await Navigator.of(context).pushNamed(
          NavigationOptions.recipeBuilderRoute,
          arguments: RecipeBuilderArguments(existing: fresh),
        );
        if (mounted) _bloc.add(LoadRecipeEvent(recipe.id));
      case _RecipeMenuAction.delete:
        await _confirmDelete(context, recipe);
    }
  }

  Future<void> _confirmDelete(BuildContext context, RecipeEntity recipe) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(S.of(context).recipeDeleteConfirmTitle),
        content: Text(
          recipe.shared
              ? S.of(context).recipeDeleteSharedConfirmContent
              : S.of(context).recipeDeleteConfirmContent,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(S.of(context).dialogCancelLabel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(S.of(context).dialogDeleteLabel),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      _bloc.add(const DeleteRecipeFromDetailEvent());
    }
  }

  Future<void> _onLogPressed(BuildContext context, RecipeEntity recipe) async {
    final intakeType = await _pickIntakeType(context);
    if (intakeType == null || !context.mounted) return;
    final config = await locator<GetConfigUsecase>().getConfig();
    if (!context.mounted) return;
    Navigator.of(context).pushNamed(
      NavigationOptions.mealDetailRoute,
      arguments: MealDetailScreenArguments(
        recipe.toMealEntity(),
        intakeType,
        DateTime.now(),
        config.usesImperialFoodUnits,
      ),
    );
  }

  Future<IntakeTypeEntity?> _pickIntakeType(BuildContext context) {
    final s = S.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palette = isDark ? AppPalette.dark : AppPalette.light;
    return showModalBottomSheet<IntakeTypeEntity>(
      context: context,
      builder: (ctx) {
        Widget tile(IntakeTypeEntity type, String label) {
          final accent = Theme.of(ctx).colorScheme.primary;
          return ListTile(
            leading: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.14),
                borderRadius: Dimens.borderRadiusS,
              ),
              child: Icon(type.getIconData(), color: accent, size: 22),
            ),
            title: Text(
              label,
              style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
            onTap: () => Navigator.of(ctx).pop(type),
          );
        }

        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: Dimens.spacing12),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: palette.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: Dimens.spacing8),
              tile(IntakeTypeEntity.breakfast, s.breakfastLabel),
              tile(IntakeTypeEntity.lunch, s.lunchLabel),
              tile(IntakeTypeEntity.dinner, s.dinnerLabel),
              tile(IntakeTypeEntity.snack, s.snackLabel),
            ],
          ),
        );
      },
    );
  }
}

class _PortionsDialog extends StatefulWidget {
  final int initial;

  const _PortionsDialog({required this.initial});

  @override
  State<_PortionsDialog> createState() => _PortionsDialogState();
}

class _PortionsDialogState extends State<_PortionsDialog> {
  late int _portions = widget.initial;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return AlertDialog(
      title: Text(s.cookedTodayPortionsTitle),
      content: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Semantics(
            identifier: 'cooked-portions-decrease',
            child: IconButton(
              icon: const Icon(Icons.remove_circle_outline_rounded),
              onPressed: _portions > 1
                  ? () => setState(() => _portions--)
                  : null,
            ),
          ),
          Semantics(
            label: s.cookedTodayPortionsLabel,
            child: Text(
              '$_portions',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
          Semantics(
            identifier: 'cooked-portions-increase',
            child: IconButton(
              icon: const Icon(Icons.add_circle_outline_rounded),
              onPressed: () => setState(() => _portions++),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.dialogCancelLabel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_portions),
          child: Text(s.buttonSaveLabel),
        ),
      ],
    );
  }
}
