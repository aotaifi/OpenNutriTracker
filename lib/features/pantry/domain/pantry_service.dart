import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/pantry/data/pantry_store.dart';
import 'package:opennutritracker/features/pantry/data/sheet_client.dart';
import 'package:opennutritracker/features/pantry/domain/pantry_inventory.dart';
import 'package:uuid/uuid.dart';

/// Name and pack size of a barcode; null when nothing is known.
typedef ProductLookup = Future<PantryProduct?> Function(String barcode);

/// The snapshot for the sheet (without `generatedAt`).
typedef SnapshotSource =
    Future<Map<String, dynamic>> Function(List<PantryItem> inventory);

/// The pantry: folds the sheet's scans and cooks into stock, records own
/// adds, removes and cooks, and syncs with the sheet.
///
/// Own records are written locally first and sent on the next sync, so
/// the pantry works offline; the sheet keeps one row per id, so sending
/// twice changes nothing.
class PantryService {
  final PantryStore _store;
  final http.Client _http;
  final ProductLookup _lookup;
  final SnapshotSource _snapshot;
  final String Function() _me;
  final DateTime Function() _now;

  PantryService(
    this._store,
    this._http,
    this._lookup,
    this._snapshot,
    this._me, {
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  List<PantryItem> inventory() {
    final stock = PantryFold.fold(_store.events, _store.cooks, me: _me());
    return [
      for (final MapEntry(key: barcode, value: packs) in stock.entries)
        PantryItem(
          barcode: barcode,
          product: _store.product(barcode),
          packs: packs,
        ),
    ]..sort(
      (a, b) => (a.name ?? '~${a.barcode}').toLowerCase().compareTo(
        (b.name ?? '~${b.barcode}').toLowerCase(),
      ),
    );
  }

  /// One pack of [barcode] added or used up on this phone.
  Future<PantryEvent> record(String barcode, {required bool add}) async {
    final from = await _store.deviceId();
    final seq = await _store.nextSeq();
    final event = PantryEvent(
      id: '$from-$seq',
      device: from,
      seq: seq,
      at: _now().toUtc(),
      add: add,
      barcode: barcode,
      owner: _me(),
    );
    await _store.addOwnEvent(event);
    return event;
  }

  /// What cooking [portions] of [recipe] takes from the stock: matched by
  /// the ingredient's barcode, as a share of the pack size. Ingredients
  /// not in stock or without a known pack size are left out.
  PantryCook? deduction(RecipeEntity recipe, int portions, {String? id}) {
    final stock = {for (final i in inventory()) i.barcode: i};
    final servings = recipe.servingsCount;
    final factor = servings != null && servings > 0 ? portions / servings : 1;
    final used = <String, double>{};
    for (final ingredient in recipe.ingredients) {
      final item = stock[ingredient.snapshotMeal.code?.trim()];
      final packGrams = item?.product?.packGrams;
      if (item == null || packGrams == null || packGrams <= 0) continue;
      final share = ingredient.convertedAmountG * factor / packGrams;
      if (share > 0) used[item.barcode] = (used[item.barcode] ?? 0) + share;
    }
    if (used.isEmpty) return null;
    return PantryCook(
      id: id ?? const Uuid().v4(),
      at: _now().toUtc(),
      used: used,
    );
  }

  /// Takes the ingredients of a confirmed cook out of the stock.
  Future<PantryCook?> cook(RecipeEntity recipe, int portions) async {
    final cook = deduction(recipe, portions);
    if (cook != null) await _store.addOwnCook(cook);
    return cook;
  }

  Future<void> undo(PantryCook cook) => _store.addOwnCook(
    PantryCook(id: '${cook.id}-undo', at: _now().toUtc(), undoes: cook.id),
  );

  Future<bool> get configured async => await _store.readSheet() != null;

  /// Sends what is pending, reads new rows (all rows with [full]), and
  /// writes the snapshot when it changed. Returns false when no sheet is
  /// set. Throws [SheetException].
  Future<bool> sync({bool full = false}) async {
    final sheet = await _store.readSheet();
    if (sheet == null) {
      await _resolveProducts();
      return false;
    }
    final client = SheetClient(Uri.parse(sheet.url), sheet.token, _http);
    for (final receipt in _store.pendingReceipts) {
      final sent = await _send(
        client,
        'receipt:${receipt['fingerprint']}',
        'receipt',
        {'receipt': receipt},
      );
      // Imported on another phone first: only the sheet's lines count.
      if (sent?['duplicate'] == true) full = true;
    }
    for (final event in _store.pendingEvents) {
      await _send(client, event.id, 'scan', {'event': event.toJson()});
    }
    for (final cook in _store.pendingCooks) {
      await _send(client, cook.id, 'cooked', {'cook': cook.toJson()});
    }
    await _pull(client, full: full);
    await _resolveProducts();

    final snapshot = await _snapshot(inventory());
    final hash = fnv1a(jsonEncode(snapshot));
    if (hash != _store.snapshotHash) {
      await client.call('snapshot', {
        ...snapshot,
        'generatedAt': _now().toUtc().toIso8601String(),
      });
      await _store.setSnapshotHash(hash);
    }
    return true;
  }

  /// Sends one pending record. One the script refuses as malformed stays
  /// pending, so it does not hold up the others; then null.
  Future<Map<String, dynamic>?> _send(
    SheetClient client,
    String id,
    String action,
    Map<String, dynamic> body,
  ) async {
    final Map<String, dynamic> response;
    try {
      response = await client.call(action, body);
    } on SheetException catch (e) {
      if (e.kind == SheetError.format && _refused.contains(e.message)) {
        return null;
      }
      rethrow;
    }
    await _store.markSent(id);
    return response;
  }

  /// What `Code.gs` answers for a record it will never accept.
  static const _refused = {'event', 'receipt', 'cook'};

  Future<void> _pull(SheetClient client, {required bool full}) async {
    final since = full ? (scans: 0, cooked: 0) : _store.rowsRead;
    final response = await client.call('events', {
      'since': {'scans': since.scans, 'cooked': since.cooked},
    });
    final total = response['total'];
    final scanRows = total is Map ? total['scans'] : null;
    final cookRows = total is Map ? total['cooked'] : null;
    if (scanRows is! int || cookRows is! int) {
      throw const SheetException(SheetError.format, 'total missing');
    }
    // Rows were deleted in the sheet: read everything again.
    if (!full && (scanRows < since.scans || cookRows < since.cooked)) {
      return _pull(client, full: true);
    }
    List<Object?> list(String key) =>
        response[key] is List ? response[key] as List : const [];
    await _store.putRemote(
      [for (final e in list('scans')) ?PantryEvent.tryParse(e)],
      [for (final c in list('cooked')) ?PantryCook.tryParse(c)],
      scanRows: scanRows,
      cookRows: cookRows,
      replace: full,
    );
  }

  /// Looks up barcodes seen for the first time; a failed lookup is tried
  /// again next time, one that found nothing is not.
  Future<void> _resolveProducts() async {
    for (final barcode in {for (final e in _store.events) e.barcode}) {
      if (_store.hasProduct(barcode) || !_digits.hasMatch(barcode)) continue;
      try {
        await _store.putProduct(barcode, await _lookup(barcode));
      } catch (_) {
        // Offline: next sync.
      }
    }
  }

  Future<void> rename(String barcode, String name) => _store.putProduct(
    barcode,
    (_store.product(barcode) ?? const PantryProduct()).withName(name),
  );

  static final _digits = RegExp(r'^\d+$');

  /// Stable across runs, unlike [String.hashCode].
  static String fnv1a(String text) {
    var hash = 0xcbf29ce484222325;
    for (final unit in utf8.encode(text)) {
      hash = (hash ^ unit) * 0x100000001b3;
    }
    return hash.toRadixString(16);
  }
}

/// Name, nutrition and pack size of a food database product.
PantryProduct pantryProductOf(MealEntity meal) {
  final quantity = double.tryParse(meal.mealQuantity ?? '');
  final grams = switch (meal.mealUnit) {
    'g' || 'ml' || 'gml' => quantity,
    'kg' || 'l' => quantity == null ? null : quantity * 1000,
    _ => null,
  };
  final n = meal.nutriments;
  return PantryProduct(
    name: meal.name,
    kcal: n.energyKcal100,
    protein: n.proteins100,
    carbs: n.carbohydrates100,
    fat: n.fat100,
    packGrams: grams,
  );
}
