import 'package:equatable/equatable.dart';
import 'dart:typed_data';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logging/logging.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/store_price_provider.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/import_ebon_receipt_usecase.dart';
import 'package:opennutritracker/features/store_prices/domain/usecase/search_store_products_usecase.dart';

enum StoreSearchStatus { idle, loading, loaded, notSupported, failed }

class StoreProductSearchState extends Equatable {
  final StoreEntity store;
  final StoreSearchStatus status;
  final List<StoreProductEntity> results;

  const StoreProductSearchState({
    required this.store,
    this.status = StoreSearchStatus.idle,
    this.results = const [],
  });

  @override
  List<Object?> get props => [store, status, results];
}

class StoreProductSearchCubit extends Cubit<StoreProductSearchState> {
  static final _log = Logger('StoreProductSearchCubit');

  final SearchStoreProductsUseCase _search;
  final ImportEbonReceiptUseCase? _importEbon;
  String _lastQuery = '';
  int _generation = 0;

  /// Barcode of the ingredient being linked, for stores that can look
  /// prices up by barcode (Edeka via Open Prices).
  String? barcode;

  StoreProductSearchCubit(this._search, {ImportEbonReceiptUseCase? importEbon})
    : _importEbon = importEbon,
      super(const StoreProductSearchState(store: StoreEntity.aldiSued));

  List<StoreEntity> get stores => _search.stores;

  /// Whether [store] takes receipt imports (Edeka eBon PDFs).
  bool canImportReceipt(StoreEntity store) =>
      _importEbon != null && store == StoreEntity.edeka;

  /// Imports an Edeka eBon and shows its products as results. Throws an
  /// [EbonImportException] when the receipt cannot be read.
  Future<EbonImportResult> importEbon(Uint8List pdfBytes) async {
    final importer = _importEbon;
    if (importer == null) {
      throw const EbonImportException(EbonImportFailure.unreadable);
    }
    final result = await importer.importPdf(pdfBytes);
    if (!isClosed) {
      ++_generation;
      emit(
        StoreProductSearchState(
          store: StoreEntity.edeka,
          status: StoreSearchStatus.loaded,
          results: result.imported,
        ),
      );
    }
    return result;
  }

  /// Barcode matches first, then text matches; a failing barcode lookup
  /// never hides the text results.
  Future<List<StoreProductEntity>> _searchWithBarcode(
    StoreEntity store,
    String query,
  ) async {
    final code = barcode;
    if (code == null || !_search.supportsBarcode(store)) {
      return _search.search(store, query);
    }
    final byCode = _search.lookupBarcode(store, code).catchError((Object e) {
      _log.warning('Barcode lookup for $store failed: $e');
      return <StoreProductEntity>[];
    });
    final byText = await _search.search(store, query);
    final first = await byCode;
    final seen = {for (final p in first) p.key};
    return [...first, ...byText.where((p) => seen.add(p.key))];
  }

  Future<void> selectStore(StoreEntity store) async {
    emit(StoreProductSearchState(store: store));
    if (_lastQuery.isNotEmpty) await search(_lastQuery);
  }

  Future<void> search(String query) async {
    _lastQuery = query.trim();
    final store = state.store;
    if (_lastQuery.isEmpty) {
      emit(StoreProductSearchState(store: store));
      return;
    }
    if (!_search.isSupported(store)) {
      emit(
        StoreProductSearchState(
          store: store,
          status: StoreSearchStatus.notSupported,
        ),
      );
      return;
    }
    final generation = ++_generation;
    emit(
      StoreProductSearchState(store: store, status: StoreSearchStatus.loading),
    );
    try {
      final results = await _searchWithBarcode(store, _lastQuery);
      if (isClosed || generation != _generation) return;
      emit(
        StoreProductSearchState(
          store: store,
          status: StoreSearchStatus.loaded,
          results: results,
        ),
      );
    } on StorePriceNotSupportedException {
      if (isClosed || generation != _generation) return;
      emit(
        StoreProductSearchState(
          store: store,
          status: StoreSearchStatus.notSupported,
        ),
      );
    } on StorePriceException {
      if (isClosed || generation != _generation) return;
      emit(
        StoreProductSearchState(store: store, status: StoreSearchStatus.failed),
      );
    }
  }
}
