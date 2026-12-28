import 'package:flutter/material.dart';
import 'package:opennutritracker/core/presentation/widgets/app_card.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/compute_recipe_cost_usecase.dart';
import 'package:opennutritracker/features/store_prices/presentation/bloc/recipe_price_cubit.dart';
import 'package:opennutritracker/features/store_prices/presentation/widgets/price_format.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Cost block on the recipe detail screen: price per portion, total,
/// protein per euro, availability warnings and how fresh the prices are.
class RecipePriceSection extends StatelessWidget {
  final RecipePriceState state;
  final VoidCallback onRefresh;

  const RecipePriceSection({
    super.key,
    required this.state,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final cost = state.cost;
    if (cost == null) return const SizedBox.shrink();
    final s = S.of(context);
    final theme = Theme.of(context);
    final palette = theme.brightness == Brightness.dark
        ? AppPalette.dark
        : AppPalette.light;
    final muted = theme.textTheme.bodySmall?.copyWith(color: palette.textMuted);
    final warningStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.error,
    );

    String money(double? cents, {double? atLeast}) {
      if (cents != null) return PriceFormat.cents(context, cents);
      if (atLeast != null && atLeast > 0) {
        return s.storePriceAtLeast(PriceFormat.cents(context, atLeast));
      }
      return s.storePriceUnknown;
    }

    final servings = cost.servings;
    final perPortionKnown = servings != null && servings > 0
        ? cost.knownCents / servings
        : null;
    final missing = cost.lines.where((l) => l.costCents == null).length;
    final proteinPerEuro = cost.proteinPerEuro;
    final oldest = cost.oldestFetchedAt;

    return AppCard(
      padding: const EdgeInsets.all(Dimens.spacing16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  s.storePricesSectionTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (state.refreshing)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (cost.hasAnyLink)
                Semantics(
                  identifier: 'recipe-price-refresh',
                  child: IconButton(
                    tooltip: s.storePriceRefreshLabel,
                    icon: const Icon(Icons.refresh_rounded),
                    onPressed: onRefresh,
                  ),
                ),
            ],
          ),
          const SizedBox(height: Dimens.spacing8),
          _row(
            context,
            s.storePricePerPortionLabel,
            money(cost.perPortionCents, atLeast: perPortionKnown),
            emphasize: true,
          ),
          _row(
            context,
            s.storePriceTotalLabel,
            money(cost.totalCents, atLeast: cost.knownCents),
          ),
          if (proteinPerEuro != null)
            _row(
              context,
              s.storePriceProteinPerEuroLabel,
              s.storePriceProteinPerEuroValue(
                PriceFormat.decimal(context, proteinPerEuro),
              ),
            ),
          if (missing > 0) ...[
            const SizedBox(height: Dimens.spacing8),
            Text(
              s.storePriceIncompleteHint(missing, cost.lines.length),
              style: muted,
            ),
          ],
          if (servings == null || servings <= 0) ...[
            const SizedBox(height: Dimens.spacing4),
            Text(s.storePriceNoServingsHint, style: muted),
          ],
          for (final line in cost.availabilityWarnings)
            Padding(
              padding: const EdgeInsets.only(top: Dimens.spacing4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 16,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(width: Dimens.spacing4),
                  Expanded(
                    child: Text(
                      PriceFormat.availabilityWarning(
                            context,
                            line.product!,
                            notListed: line.quote?.notListed ?? false,
                          ) ??
                          '',
                      style: warningStyle,
                    ),
                  ),
                ],
              ),
            ),
          if (oldest != null) ...[
            const SizedBox(height: Dimens.spacing8),
            Text(
              cost.isStale
                  ? s.storePriceOutdated(PriceFormat.date(context, oldest))
                  : s.storePriceAsOf(PriceFormat.date(context, oldest)),
              style: cost.isStale ? warningStyle : muted,
            ),
          ],
          if (state.refreshFailed)
            Text(s.storePriceRefreshFailed, style: warningStyle),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    String label,
    String value, {
    bool emphasize = false,
  }) {
    final theme = Theme.of(context);
    final style = emphasize
        ? theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)
        : theme.textTheme.bodyMedium;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          const SizedBox(width: Dimens.spacing8),
          Text(value, style: style),
        ],
      ),
    );
  }
}

/// Short price line shown under an ingredient on the recipe detail screen.
String? ingredientPriceLine(BuildContext context, IngredientCost line) {
  final s = S.of(context);
  final product = line.product;
  switch (line.status) {
    case IngredientCostStatus.notLinked:
      return null;
    case IngredientCostStatus.noPrice:
      return product == null
          ? s.storeIngredientNoPrice
          : '${product.name} · ${s.storeIngredientNoPrice}';
    case IngredientCostStatus.amountNotComparable:
      return '${product!.name} · ${s.storeIngredientNotComparable}';
    case IngredientCostStatus.ok:
      final store = PriceFormat.storeName(context, product!.store);
      return '${PriceFormat.cents(context, line.costCents!)} · '
          '${product.name} ($store)';
  }
}
