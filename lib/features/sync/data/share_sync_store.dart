import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/features/sync/data/nextcloud_share_sync_backend.dart';
import 'package:opennutritracker/features/sync/domain/entity/share_members.dart';
import 'package:opennutritracker/features/sync/domain/entity/sync_documents.dart';
import 'package:uuid/uuid.dart';

/// What the last sync left behind, for the settings screen.
enum ShareSyncError { auth, network, skipped, unknown }

/// This device's sharing settings and sync bookkeeping.
///
/// The share link and password are the credential, so they live in secure
/// storage; everything else sits in one encrypted Hive box of strings,
/// keyed by prefix (`hidden:<recipeId>`, `week:<weekId>`, ...).
class ShareSyncStore {
  static const _linkTag = 'ShareSyncLinkTag';
  static const _passwordTag = 'ShareSyncPasswordTag';

  final Box<String> _box;
  final FlutterSecureStorage _secure;

  ShareSyncStore(this._box, this._secure);

  Future<String?> readLink() => _secure.read(key: _linkTag);

  Future<String?> readPassword() => _secure.read(key: _passwordTag);

  /// Null when no (valid) link is set: sharing is off.
  Future<NextcloudShareConfig?> readConfig() async {
    final link = await readLink();
    if (link == null) return null;
    return NextcloudShareConfig.tryParse(link, password: await readPassword());
  }

  Future<void> writeLink(String link, String password) async {
    await _secure.write(key: _linkTag, value: link.trim());
    await _secure.write(key: _passwordTag, value: password);
  }

  ShareMembers get members {
    final raw = _box.get('members');
    return raw == null
        ? const ShareMembers()
        : ShareMembers.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> setMembers(ShareMembers members) =>
      _box.put('members', jsonEncode(members.toJson()));

  /// Random id naming this device's price file.
  Future<String> deviceId() async {
    final id = _box.get('deviceId');
    if (id != null) return id;
    final fresh = const Uuid().v4();
    await _box.put('deviceId', fresh);
    return fresh;
  }

  /// Shared recipes deleted on this device; never imported again.
  bool isHidden(String recipeId) => _box.containsKey('hidden:$recipeId');

  Future<void> hideRecipe(String recipeId) => _box.put('hidden:$recipeId', '');

  /// ETag and `updatedAt` of a recipe as last read from or written to the
  /// share. A local `updatedAt` that differs means an unsynced edit.
  ({String? etag, int updatedAt})? recipeVersion(String recipeId) {
    final raw = _box.get('recipe:$recipeId');
    if (raw == null) return null;
    final json = jsonDecode(raw) as Map<String, dynamic>;
    return (etag: json['etag'] as String?, updatedAt: json['updatedAt'] as int);
  }

  Future<void> setRecipeVersion(String recipeId, String? etag, DateTime at) =>
      _box.put(
        'recipe:$recipeId',
        jsonEncode({'etag': etag, 'updatedAt': at.microsecondsSinceEpoch}),
      );

  WeekPlan? weekPlan(String weekId) {
    final raw = _box.get('week:$weekId');
    return raw == null
        ? null
        : WeekPlan.fromEnvelopeJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> putWeekPlan(WeekPlan plan, {required DateTime now}) => _box.put(
    'week:${plan.id}',
    jsonEncode(plan.toEnvelope(now: now).toJson()),
  );

  /// Own cooked events not uploaded yet.
  List<CookedEvent> get pendingCooked => [
    for (final key in _box.keys)
      if (key is String && key.startsWith('pending:'))
        CookedEvent.fromJson(
          jsonDecode(_box.get(key)!) as Map<String, dynamic>,
        ),
  ];

  /// Queues [event] for upload; it counts as applied here already.
  Future<void> addPendingCooked(CookedEvent event) async {
    await markCookedApplied(event.id);
    await _box.put('pending:${event.id}', jsonEncode(event.toJson()));
  }

  Future<void> removePendingCooked(String eventId) =>
      _box.delete('pending:$eventId');

  bool isCookedApplied(String eventId) => _box.containsKey('applied:$eventId');

  Future<void> markCookedApplied(String eventId) =>
      _box.put('applied:$eventId', '');

  /// When this device first looked at cooked events. Older events are
  /// history from before it joined and are not logged.
  DateTime? get cookedSince => _dateOf('cookedSince');

  Future<void> setCookedSince(DateTime at) =>
      _box.put('cookedSince', at.toUtc().toIso8601String());

  String? priceEtag(String path) => _box.get('priceEtag:$path');

  Future<void> setPriceEtag(String path, String? etag) => etag == null
      ? _box.delete('priceEtag:$path')
      : _box.put('priceEtag:$path', etag);

  /// The data of this device's price file as last uploaded.
  String? get pushedPrices => _box.get('pushedPrices');

  Future<void> setPushedPrices(String data) => _box.put('pushedPrices', data);

  DateTime? get lastSyncAt => _dateOf('lastSyncAt');

  ShareSyncError? get lastError {
    final name = _box.get('lastError');
    return ShareSyncError.values.where((e) => e.name == name).firstOrNull;
  }

  /// Detail for [lastError] (the skipped files, the HTTP status, ...).
  String? get lastErrorDetail => _box.get('lastErrorDetail');

  Future<void> setResult({
    DateTime? syncedAt,
    ShareSyncError? error,
    String? detail,
  }) async {
    if (syncedAt != null) {
      await _box.put('lastSyncAt', syncedAt.toUtc().toIso8601String());
    }
    if (error == null) {
      await _box.deleteAll(['lastError', 'lastErrorDetail']);
    } else {
      await _box.put('lastError', error.name);
      await _box.put('lastErrorDetail', detail ?? '');
    }
  }

  DateTime? _dateOf(String key) {
    final raw = _box.get(key);
    return raw == null ? null : DateTime.tryParse(raw)?.toLocal();
  }
}
