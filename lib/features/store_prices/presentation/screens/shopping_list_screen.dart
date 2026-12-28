import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:opennutritracker/core/styles/app_palette.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/package_size.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/build_shopping_list_usecase.dart';
import 'package:opennutritracker/features/store_prices/presentation/bloc/shopping_list_cubit.dart';
import 'package:opennutritracker/features/store_prices/presentation/widgets/price_format.dart';
import 'package:opennutritracker/generated/l10n.dart';

class ShoppingListArguments {
  final List<String> recipeIds;
  const ShoppingListArguments({required this.recipeIds});
}

/// Shopping list for one or more recipes, grouped by store.
class ShoppingListScreen extends StatefulWidget {
  const ShoppingListScreen({super.key});

  @override
  State<ShoppingListScreen> createState() => _ShoppingListScreenState();
}

class _ShoppingListScreenState extends State<ShoppingListScreen> {
  late final ShoppingListCubit _cubit;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _cubit = locator<ShoppingListCubit>();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final args = ModalRoute.of(context)?.settings.arguments;
    _cubit.load(args is ShoppingListArguments ? args.recipeIds : const []);
  }

  @override
  void dispose() {
    _cubit.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return BlocBuilder<ShoppingListCubit, ShoppingListState>(
      bloc: _cubit,
      builder: (context, state) {
        return Scaffold(
          appBar: AppBar(
            title: Text(s.shoppingListTitle),
            actions: [
              if (state.refreshing)
                const Padding(
                  padding: EdgeInsets.all(Dimens.spacing16),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else
                Semantics(
                  identifier: 'shopping-list-refresh',
                  child: IconButton(
                    tooltip: s.storePriceRefreshLabel,
                    icon: const Icon(Icons.refresh_rounded),
                    onPressed: _cubit.refresh,
                  ),
                ),
            ],
          ),
          body: ListView(
            padding: const EdgeInsets.all(Dimens.spacing16),
            children: [
              ..._buildList(context, state),
              const SizedBox(height: Dimens.spacing24),
              _sectionTitle(context, s.shoppingListRecipesLabel),
              for (final recipe in state.recipes)
                _RecipeBatchRow(
                  name: recipe.name,
                  count: state.batches[recipe.id] ?? 0,
                  onChanged: (count) => _cubit.setBatches(recipe.id, count),
                ),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _buildList(BuildContext context, ShoppingListState state) {
    final s = S.of(context);
    final list = state.list;
    if (list == null || state.selected.isEmpty) {
      return [Text(s.shoppingListEmpty)];
    }
    return [
      for (final group in list.groups) ...[
        _sectionTitle(
          context,
          PriceFormat.storeName(context, group.store),
          trailing: _total(context, group.knownCents, group.isComplete),
        ),
        for (final line in group.lines) _LineTile(line: line),
        const SizedBox(height: Dimens.spacing16),
      ],
      if (list.unassigned.isNotEmpty) ...[
        _sectionTitle(context, s.shoppingListUnassigned),
        for (final item in list.unassigned)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(item.name),
            trailing: Text(
              '${PriceFormat.decimal(context, item.amount)} ${item.unit}',
            ),
          ),
        const SizedBox(height: Dimens.spacing16),
      ],
      if (list.groups.isNotEmpty)
        _sectionTitle(
          context,
          s.shoppingListTotalLabel,
          trailing: _total(context, list.knownCents, list.isComplete),
        ),
    ];
  }

  String _total(BuildContext context, int cents, bool complete) {
    final formatted = PriceFormat.cents(context, cents);
    return complete ? formatted : S.of(context).storePriceAtLeast(formatted);
  }

  Widget _sectionTitle(BuildContext context, String title, {String? trailing}) {
    final style = Theme.of(
      context,
    ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700);
    return Padding(
      padding: const EdgeInsets.only(bottom: Dimens.spacing8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          if (trailing != null) Text(trailing, style: style),
        ],
      ),
    );
  }
}

class _LineTile extends StatelessWidget {
  final ShoppingListLine line;

  const _LineTile({required this.line});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final palette = theme.brightness == Brightness.dark
        ? AppPalette.dark
        : AppPalette.light;
    final product = line.product;
    final count = line.packageCount;
    final parsed = product.packageSize;
    // Rendered from the parsed size when the store printed none.
    final size =
        product.sellingSizeText ??
        (parsed == null
            ? null
            : PriceFormat.quantity(
                context,
                BaseQuantity(parsed.dimension, parsed.baseAmount),
              ));
    final packages = count == null
        ? s.shoppingListPackagesUnknown
        : s.shoppingListPackages(count, size ?? '?');
    final warning = PriceFormat.availabilityWarning(
      context,
      product,
      notListed: line.quote.notListed,
    );
    final cents = line.lineCents;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(product.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(packages),
          Text(
            line.ingredientNames.join(', '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: palette.textMuted),
          ),
          if (warning != null)
            Text(warning, style: TextStyle(color: theme.colorScheme.error)),
        ],
      ),
      trailing: Text(
        cents == null ? s.storePriceUnknown : PriceFormat.cents(context, cents),
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _RecipeBatchRow extends StatelessWidget {
  final String name;
  final int count;
  final ValueChanged<int> onChanged;

  const _RecipeBatchRow({
    required this.name,
    required this.count,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      identifier: 'shopping-list-recipe',
      child: Row(
        children: [
          Expanded(
            child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
          IconButton(
            icon: const Icon(Icons.remove_circle_outline_rounded),
            onPressed: count > 0 ? () => onChanged(count - 1) : null,
          ),
          SizedBox(
            width: 24,
            child: Text('$count', textAlign: TextAlign.center),
          ),
          IconButton(
            icon: const Icon(Icons.add_circle_outline_rounded),
            onPressed: () => onChanged(count + 1),
          ),
        ],
      ),
    );
  }
}
