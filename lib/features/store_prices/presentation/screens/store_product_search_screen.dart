import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:opennutritracker/core/styles/dimens.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/import_ebon_receipt_usecase.dart';
import 'package:opennutritracker/features/store_prices/presentation/bloc/store_product_search_cubit.dart';
import 'package:opennutritracker/features/store_prices/presentation/widgets/price_format.dart';
import 'package:opennutritracker/features/store_prices/presentation/widgets/store_product_source.dart';
import 'package:opennutritracker/generated/l10n.dart';

class StoreProductSearchArguments {
  final String initialQuery;

  /// Barcode of the food being linked, for barcode price lookups.
  final String? barcode;
  const StoreProductSearchArguments({required this.initialQuery, this.barcode});
}

/// Searches a store's assortment and pops with the picked
/// [StoreProductEntity].
class StoreProductSearchScreen extends StatefulWidget {
  const StoreProductSearchScreen({super.key});

  @override
  State<StoreProductSearchScreen> createState() =>
      _StoreProductSearchScreenState();
}

class _StoreProductSearchScreenState extends State<StoreProductSearchScreen> {
  late final StoreProductSearchCubit _cubit;
  final _controller = TextEditingController();
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _cubit = locator<StoreProductSearchCubit>();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is StoreProductSearchArguments) _cubit.barcode = args.barcode;
    if (args is StoreProductSearchArguments &&
        args.initialQuery.trim().isNotEmpty) {
      _controller.text = args.initialQuery.trim();
      _cubit.search(_controller.text);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _cubit.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.storeProductSearchTitle)),
      body: BlocBuilder<StoreProductSearchCubit, StoreProductSearchState>(
        bloc: _cubit,
        builder: (context, state) {
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Dimens.spacing16,
                  Dimens.spacing8,
                  Dimens.spacing16,
                  0,
                ),
                child: Wrap(
                  spacing: Dimens.spacing8,
                  children: [
                    for (final store in _cubit.stores)
                      Semantics(
                        identifier: 'store-search-store-${store.name}',
                        child: ChoiceChip(
                          label: Text(PriceFormat.storeName(context, store)),
                          selected: state.store == store,
                          onSelected: (_) => _cubit.selectStore(store),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(Dimens.spacing16),
                child: Semantics(
                  identifier: 'store-search-field',
                  child: TextField(
                    controller: _controller,
                    autofocus: _controller.text.isEmpty,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: s.searchLabel,
                      prefixIcon: const Icon(Icons.search_rounded),
                      border: const OutlineInputBorder(
                        borderRadius: Dimens.borderRadiusM,
                      ),
                    ),
                    onSubmitted: _cubit.search,
                  ),
                ),
              ),
              if (_cubit.canImportReceipt(state.store))
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    Dimens.spacing16,
                    0,
                    Dimens.spacing16,
                    Dimens.spacing8,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Semantics(
                      identifier: 'store-search-import-ebon',
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.receipt_long_outlined),
                        label: Text(s.storeImportEbonButton),
                        onPressed: _importing ? null : _onImportEbon,
                      ),
                    ),
                  ),
                ),
              Expanded(child: _buildBody(context, state)),
            ],
          );
        },
      ),
    );
  }

  bool _importing = false;

  Future<void> _onImportEbon() async {
    final s = S.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    final path = picked?.path;
    if (path == null || !mounted) return;
    setState(() => _importing = true);
    String message;
    try {
      final bytes = await File(path).readAsBytes();
      final result = await _cubit.importEbon(bytes);
      if (!mounted) return;
      final date = result.receipt.purchasedAt;
      message = [
        s.storeImportEbonDone(
          result.imported.length,
          PriceFormat.date(context, date ?? DateTime.now()),
        ),
        if (result.dateMissing) s.storeImportEbonDateMissing,
        if (result.receipt.sumMatchesTotal == false)
          s.storeImportEbonSumMismatch,
      ].join('\n');
    } on EbonImportException catch (e) {
      message = e.reason == EbonImportFailure.noItems
          ? s.storeImportEbonNoItems
          : s.storeImportEbonUnreadable;
    } on FileSystemException {
      message = s.storeImportEbonUnreadable;
    } finally {
      if (mounted) setState(() => _importing = false);
    }
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _buildBody(BuildContext context, StoreProductSearchState state) {
    final s = S.of(context);
    final store = PriceFormat.storeName(context, state.store);
    switch (state.status) {
      case StoreSearchStatus.idle:
        if (_cubit.canImportReceipt(state.store)) {
          return _message(context, s.storeEdekaSearchHint);
        }
        return const SizedBox.shrink();
      case StoreSearchStatus.loading:
        return const Center(child: CircularProgressIndicator());
      case StoreSearchStatus.notSupported:
        return _message(context, s.storeNotSupportedYet(store));
      case StoreSearchStatus.failed:
        return _message(context, s.storeProductSearchError(store));
      case StoreSearchStatus.loaded:
        if (state.results.isEmpty) {
          return _message(context, s.noResultsFound);
        }
        return Semantics(
          identifier: 'store-search-results',
          child: ListView.builder(
            itemCount: state.results.length,
            itemBuilder: (context, i) => _ResultTile(product: state.results[i]),
          ),
        );
    }
  }

  Widget _message(BuildContext context, String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(Dimens.spacing24),
      child: Text(text, textAlign: TextAlign.center),
    ),
  );
}

class _ResultTile extends StatelessWidget {
  final StoreProductEntity product;

  const _ResultTile({required this.product});

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final theme = Theme.of(context);
    final details = [
      if (product.brand != null) product.brand!,
      if (product.sellingSizeText != null) product.sellingSizeText!,
      if (product.comparisonPriceText != null) product.comparisonPriceText!,
    ].join(' · ');
    final warning = PriceFormat.availabilityWarning(context, product);
    final source = storeProductSourceLine(context, product);
    return ListTile(
      title: Text(product.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (details.isNotEmpty) Text(details),
          if (source != null) Text(source),
          if (warning != null)
            Text(warning, style: TextStyle(color: theme.colorScheme.error)),
        ],
      ),
      trailing: Text(
        product.priceCents == null
            ? s.storeIngredientNoPrice
            : PriceFormat.cents(context, product.priceCents!),
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
      onTap: () => Navigator.of(context).pop(product),
    );
  }
}
