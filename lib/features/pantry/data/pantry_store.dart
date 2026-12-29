import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/features/pantry/domain/pantry_inventory.dart';
import 'package:opennutritracker/features/pantry/domain/receipt_matcher.dart';
import 'package:uuid/uuid.dart';

/// Pantry cache and outbox in one encrypted box of strings, keyed by
/// prefix (`scan:<id>`, `cook:<id>`, `product:<barcode>`, ...). The sheet
/// URL and token are the credential and live in secure storage.
class PantryStore {
  static const _urlTag = 'PantrySheetUrlTag';
  static const _tokenTag = 'PantrySheetTokenTag';

  final Box<String> _box;
  final FlutterSecureStorage _secure;

  PantryStore(this._box, this._secure);

  Future<({String url, String token})?> readSheet() async {
    final url = await _secure.read(key: _urlTag);
    final token = await _secure.read(key: _tokenTag);
    if (url == null || url.isEmpty || token == null || token.isEmpty) {
      return null;
    }
    return (url: url, token: token);
  }

  Future<void> writeSheet(String url, String token) async {
    await _secure.write(key: _urlTag, value: url.trim());
    await _secure.write(key: _tokenTag, value: token.trim());
    await _box.delete('snapshotHash');
  }

  /// `app-<uuid>`, naming this phone's own events.
  Future<String> deviceId() async {
    final id = _box.get('deviceId');
    if (id != null) return id;
    final fresh = 'app-${const Uuid().v4()}';
    await _box.put('deviceId', fresh);
    return fresh;
  }

  Future<int> nextSeq() async {
    final seq = int.parse(_box.get('seq') ?? '0') + 1;
    await _box.put('seq', '$seq');
    return seq;
  }

  List<PantryEvent> get events => [
    for (final raw in _values('scan:')) ?PantryEvent.tryParse(jsonDecode(raw)),
  ];

  List<PantryCook> get cooks => [
    for (final raw in _values('cook:')) ?PantryCook.tryParse(jsonDecode(raw)),
  ];

  /// Own events and cooks not yet in the sheet.
  List<PantryEvent> get pendingEvents => [
    for (final e in events)
      if (_box.containsKey('pending:${e.id}')) e,
  ];

  List<PantryCook> get pendingCooks => [
    for (final c in cooks)
      if (_box.containsKey('pending:${c.id}')) c,
  ];

  Future<void> addOwnEvent(PantryEvent event) async {
    await _box.put('scan:${event.id}', jsonEncode(event.toJson()));
    await _box.put('pending:${event.id}', '');
  }

  Future<void> addOwnCook(PantryCook cook) async {
    await _box.put('cook:${cook.id}', jsonEncode(cook.toJson()));
    await _box.put('pending:${cook.id}', '');
  }

  Future<void> markSent(String id) => _box.delete('pending:$id');

  /// Keeps a receipt and its add events; both go to the sheet in one
  /// request.
  Future<void> addOwnReceipt(
    Map<String, dynamic> receipt,
    List<PantryEvent> events,
  ) async {
    final fingerprint = receipt['fingerprint'] as String;
    await _box.putAll({
      for (final e in events) 'scan:${e.id}': jsonEncode(e.toJson()),
      'receipt:$fingerprint': jsonEncode(receipt),
      'pending:receipt:$fingerprint': '',
    });
  }

  List<Map<String, dynamic>> get pendingReceipts => [
    for (final key in _box.keys.cast<String>())
      if (key.startsWith('pending:receipt:'))
        jsonDecode(_box.get(key.substring('pending:'.length))!)
            as Map<String, dynamic>,
  ];

  /// Imported here, or its events came from the sheet.
  bool isReceiptImported(String fingerprint) =>
      _box.containsKey('receipt:$fingerprint') ||
      _box.keys.any((k) => '$k'.startsWith('scan:$fingerprint-'));

  /// The product confirmed for a receipt name at a store.
  ProductMatch? learned(String store, String receiptName) {
    final raw = _box.get('learn:$store|$receiptName');
    return raw == null
        ? null
        : ProductMatch.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> learn(String store, String receiptName, ProductMatch match) =>
      _box.put('learn:$store|$receiptName', jsonEncode(match.toJson()));

  /// Stores what the sheet returned. With [replace] everything not
  /// pending is dropped first, so rows deleted in the sheet go away.
  Future<void> putRemote(
    List<PantryEvent> events,
    List<PantryCook> cooks, {
    required int scanRows,
    required int cookRows,
    bool replace = false,
  }) async {
    if (replace) {
      await _box.deleteAll([
        for (final key in _box.keys.cast<String>())
          if ((key.startsWith('scan:') || key.startsWith('cook:')) &&
              !_box.containsKey('pending:${key.substring(5)}') &&
              !_receiptPending(key))
            key,
      ]);
    }
    await _box.putAll({
      for (final e in events) 'scan:${e.id}': jsonEncode(e.toJson()),
      for (final c in cooks) 'cook:${c.id}': jsonEncode(c.toJson()),
      'rows:scans': '$scanRows',
      'rows:cooked': '$cookRows',
    });
  }

  /// A receipt event whose receipt is not in the sheet yet.
  bool _receiptPending(String key) {
    final dash = key.lastIndexOf('-');
    return key.startsWith('scan:') &&
        dash > 5 &&
        _box.containsKey('pending:receipt:${key.substring(5, dash)}');
  }

  /// Rows of the "Scans" and "Gekocht" sheets read so far.
  ({int scans, int cooked}) get rowsRead => (
    scans: int.tryParse(_box.get('rows:scans') ?? '') ?? 0,
    cooked: int.tryParse(_box.get('rows:cooked') ?? '') ?? 0,
  );

  /// Null product: looked up, nothing found. Absent: not looked up yet.
  bool hasProduct(String barcode) => _box.containsKey('product:$barcode');

  PantryProduct? product(String barcode) {
    final raw = _box.get('product:$barcode');
    return raw == null || raw.isEmpty
        ? null
        : PantryProduct.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> putProduct(String barcode, PantryProduct? product) => _box.put(
    'product:$barcode',
    product == null ? '' : jsonEncode(product.toJson()),
  );

  String? get snapshotHash => _box.get('snapshotHash');

  Future<void> setSnapshotHash(String hash) => _box.put('snapshotHash', hash);

  DateTime? get lastSyncAt =>
      DateTime.tryParse(_box.get('lastSyncAt') ?? '')?.toLocal();

  String? get lastError => _box.get('lastError');

  Future<void> setResult({DateTime? syncedAt, String? error}) async {
    if (syncedAt != null) {
      await _box.put('lastSyncAt', syncedAt.toUtc().toIso8601String());
    }
    if (error == null) {
      await _box.delete('lastError');
    } else {
      await _box.put('lastError', error);
    }
  }

  Iterable<String> _values(String prefix) => [
    for (final key in _box.keys.cast<String>())
      if (key.startsWith(prefix)) _box.get(key)!,
  ];
}
