import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:logging/logging.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/pantry/data/pantry_store.dart';
import 'package:opennutritracker/features/pantry/data/sheet_client.dart';
import 'package:opennutritracker/features/pantry/domain/pantry_inventory.dart';
import 'package:opennutritracker/features/pantry/domain/pantry_service.dart';
import 'package:opennutritracker/features/pantry/domain/receipt_import.dart';
import 'package:opennutritracker/features/pantry/domain/receipt_ocr.dart';

class PantryState extends Equatable {
  final List<PantryItem> items;
  final bool configured;
  final bool running;
  final DateTime? lastSyncAt;
  final SheetError? error;

  const PantryState({
    this.items = const [],
    this.configured = false,
    this.running = false,
    this.lastSyncAt,
    this.error,
  });

  @override
  List<Object?> get props => [items, configured, running, lastSyncAt, error];
}

/// Syncs the pantry at start, on resume, when the pantry opens, after a
/// cook and on request, one pass at a time.
class PantryCubit extends Cubit<PantryState> {
  static final _log = Logger('PantryCubit');

  final PantryService _pantry;
  final PantryStore _store;
  final ReceiptImport receipts;
  final ReceiptOcr _ocr;
  Future<void>? _running;
  bool _again = false;
  bool _againFull = false;
  AppLifecycleListener? _resumes;

  PantryCubit(this._pantry, this._store, this.receipts, this._ocr)
    : super(const PantryState());

  void start() {
    _resumes ??= AppLifecycleListener(onResume: () => unawaited(sync()));
    unawaited(sync());
  }

  Future<void> sync({bool full = false}) {
    final running = _running;
    if (running != null) {
      _again = true;
      _againFull |= full;
      return running;
    }
    return _running = _loop(full).whenComplete(() => _running = null);
  }

  Future<void> _loop(bool full) async {
    var nextFull = full;
    do {
      _again = false;
      _againFull = false;
      await _once(nextFull);
      nextFull = _againFull;
    } while (_again && !isClosed);
  }

  Future<void> _once(bool full) async {
    await _emit(running: true);
    try {
      if (await _pantry.sync(full: full)) {
        await _store.setResult(syncedAt: DateTime.now());
      }
    } on SheetException catch (e) {
      await _store.setResult(error: e.kind.name);
    } catch (e, stackTrace) {
      _log.warning('Pantry sync failed', e, stackTrace);
      await _store.setResult(error: SheetError.network.name);
    }
    // Awaited, so whoever waited for the sync finds its result in [state].
    await _emit();
  }

  Future<void> _emit({bool running = false}) async {
    final configured = await _pantry.configured;
    if (isClosed) return;
    emit(
      PantryState(
        items: _pantry.inventory(),
        configured: configured,
        running: running,
        lastSyncAt: _store.lastSyncAt,
        error: configured
            ? SheetError.values
                  .where((e) => e.name == _store.lastError)
                  .firstOrNull
            : null,
      ),
    );
  }

  Future<void> record(String barcode, {required bool add}) async {
    await _pantry.record(barcode, add: add);
    await _emit(running: true);
    await sync();
  }

  /// Adds one pack of a product picked with the camera scanner.
  Future<void> addScanned(MealEntity meal) async {
    final barcode = meal.code?.trim();
    if (barcode == null || barcode.isEmpty) return;
    await _store.putProduct(barcode, pantryProductOf(meal));
    await record(barcode, add: true);
  }

  /// Reads a receipt photo on the device.
  Future<ReceiptDraft> readReceipt(String imagePath) async =>
      receipts.read(ReceiptLayout.text(await _ocr.read(imagePath)));

  /// Adds the ticked lines; null when the receipt was imported before.
  Future<int?> applyReceipt(ReceiptDraft draft) async {
    final added = await receipts.apply(draft);
    if (added != null) {
      await _emit(running: true);
      unawaited(sync());
    }
    return added;
  }

  List<String> namesOf(PantryCook cook) => [
    for (final barcode in cook.used.keys)
      _store.product(barcode)?.name ?? barcode,
  ];

  /// Takes a confirmed cook out of the stock; returns what was taken.
  Future<PantryCook?> cook(RecipeEntity recipe, int portions) async {
    final cook = await _pantry.cook(recipe, portions);
    if (cook != null) unawaited(sync());
    return cook;
  }

  Future<void> undo(PantryCook cook) async {
    await _pantry.undo(cook);
    await sync();
  }

  Future<void> rename(String barcode, String name) async {
    await _pantry.rename(barcode, name);
    await _emit();
  }

  @override
  Future<void> close() {
    _resumes?.dispose();
    return super.close();
  }
}
