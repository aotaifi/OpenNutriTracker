import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/store_price_provider.dart';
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
  final SearchStoreProductsUseCase _search;
  String _lastQuery = '';
  int _generation = 0;

  StoreProductSearchCubit(this._search)
    : super(const StoreProductSearchState(store: StoreEntity.aldiSued));

  List<StoreEntity> get stores => _search.stores;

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
      final results = await _search.search(store, _lastQuery);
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
