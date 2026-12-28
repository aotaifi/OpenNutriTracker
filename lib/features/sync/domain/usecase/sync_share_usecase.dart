import 'dart:convert';

import 'package:logging/logging.dart';
import 'package:opennutritracker/core/data/repository/recipe_repository.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/features/store_prices/data/data_source/store_price_cache_data_source.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/edeka_product_source.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/sync/data/share_sync_store.dart';
import 'package:opennutritracker/features/sync/domain/entity/share_members.dart';
import 'package:opennutritracker/features/sync/domain/entity/sync_documents.dart';
import 'package:opennutritracker/features/sync/domain/sync_backend.dart';

/// Logs one portion of [recipe] into this device's diary at [at].
typedef LogRecipePortion =
    Future<void> Function(RecipeEntity recipe, DateTime at);

/// One pass of exchanging recipes, week plans, cooked events and receipt
/// prices with the share.
///
/// A document this build cannot read is skipped and reported, never
/// written over or imported half-way; network and auth errors abort the
/// pass, and whatever was not uploaded yet goes up on the next one.
class SyncShareUseCase {
  static final _log = Logger('SyncShareUseCase');
  static const _maxAttempts = 3;

  final ShareSyncStore _store;
  final RecipeRepository _recipes;
  final StorePriceCacheDataSource _prices;
  final LogRecipePortion _logPortion;
  final DateTime Function() _now;

  SyncShareUseCase(
    this._store,
    this._recipes,
    this._prices,
    this._logPortion, {
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// Returns the documents that were skipped as unreadable, with why.
  Future<List<String>> run(SyncBackend backend) async {
    final pass = _Pass(backend);
    await _syncRecipes(pass);
    await _syncWeekPlans(pass);
    await _syncCooked(pass);
    await _syncPrices(pass);
    return pass.skipped;
  }

  Future<void> _syncRecipes(_Pass pass) async {
    final remote = {
      for (final entry in await pass.backend.list(SyncPaths.recipes))
        ?SyncPaths.idOf(entry.path, SyncPaths.recipes): entry,
    };
    final local = {for (final r in _recipes.getAllRecipes()) r.id: r};

    for (final MapEntry(key: id, value: entry) in remote.entries) {
      final mine = local[id];
      if (_store.isHidden(id) || (mine != null && !mine.shared)) continue;
      final version = _store.recipeVersion(id);
      if (mine != null && version != null && version.etag == entry.etag) {
        if (_isEdited(mine, version.updatedAt)) {
          await _pushRecipe(pass, mine, ifMatch: entry.etag);
        }
        continue;
      }
      await pass.guard(entry.path, () async {
        final doc = await pass.backend.get(entry.path);
        if (doc == null) return;
        final theirs = _decodeRecipe(doc, id);
        final editedHere =
            mine != null &&
            (version == null || _isEdited(mine, version.updatedAt));
        if (editedHere && mine.updatedAt.isAfter(theirs.updatedAt)) {
          await _pushRecipe(pass, mine, ifMatch: doc.etag);
        } else {
          await _adoptRecipe(theirs, doc.etag);
        }
      });
    }

    for (final recipe in local.values) {
      if (recipe.shared &&
          !remote.containsKey(recipe.id) &&
          !_store.isHidden(recipe.id)) {
        await _pushRecipe(pass, recipe, createOnly: true);
      }
    }
  }

  static bool _isEdited(RecipeEntity recipe, int syncedUpdatedAt) =>
      recipe.updatedAt.microsecondsSinceEpoch != syncedUpdatedAt;

  static RecipeEntity _decodeRecipe(SyncDocument doc, String id) {
    final recipe = RecipeSyncCodec.decode(doc.json);
    if (recipe.id != id) {
      throw SyncFormatException('holds recipe ${recipe.id}');
    }
    return recipe;
  }

  /// Saves the other person's version, keeping this phone's photo. A
  /// recipe deleted here while the pass ran stays deleted.
  Future<void> _adoptRecipe(RecipeEntity theirs, String? etag) async {
    if (_store.isHidden(theirs.id)) return;
    final photo = _recipes.getRecipeById(theirs.id)?.imagePath;
    // Recorded first, so the recipe box listener sees no unsynced edit.
    await _store.setRecipeVersion(theirs.id, etag, theirs.updatedAt);
    await _recipes.saveRecipe(theirs.copyWith(imagePath: photo));
  }

  /// Writes [recipe]; on a conflict re-reads, and the newer `updatedAt`
  /// wins.
  Future<void> _pushRecipe(
    _Pass pass,
    RecipeEntity recipe, {
    String? ifMatch,
    bool createOnly = false,
  }) async {
    final path = SyncPaths.recipe(recipe.id);
    var match = ifMatch;
    var create = createOnly;
    for (var attempt = 1; ; attempt++) {
      try {
        final etag = await pass.put(
          path,
          RecipeSyncCodec.encode(recipe, now: _now()).toJson(),
          ifMatch: match,
          createOnly: create,
        );
        await _store.setRecipeVersion(recipe.id, etag, recipe.updatedAt);
        return;
      } on SyncConflictException {
        if (attempt == _maxAttempts) rethrow;
      }
      final current = await pass.guard(path, () async {
        final doc = await pass.backend.get(path);
        return (
          doc: doc,
          theirs: doc == null ? null : _decodeRecipe(doc, recipe.id),
        );
      });
      // An unreadable document is left alone rather than overwritten.
      if (current == null) return;
      final (:doc, :theirs) = current;
      if (theirs != null && !recipe.updatedAt.isAfter(theirs.updatedAt)) {
        await _adoptRecipe(theirs, doc!.etag);
        return;
      }
      match = doc?.etag;
      create = doc == null;
    }
  }

  /// The current and next week. Each phone owns its cook days: those come
  /// from the local plan, every other day from the share.
  Future<void> _syncWeekPlans(_Pass pass) async {
    final members = _store.members;
    final monday = WeekPlan.mondayOf(_now());
    for (final start in [
      monday,
      DateTime(monday.year, monday.month, monday.day + 7),
    ]) {
      final id = WeekPlan.isoWeekId(start);
      final path = SyncPaths.weekPlan(id);
      await pass.guard(path, () async {
        for (var attempt = 1; ; attempt++) {
          final doc = await pass.backend.get(path);
          final theirs = doc == null
              ? null
              : WeekPlan.fromEnvelopeJson(doc.json);
          if (theirs != null && theirs.id != id) {
            throw SyncFormatException('holds week ${theirs.id}');
          }
          final mine = _store.weekPlan(id);
          // Nothing planned here yet: take the share's plan as it is.
          final merged = mine == null
              ? theirs
              : mergeWeekPlan(
                  theirs ?? WeekPlan(weekStart: start),
                  mine,
                  members,
                );
          if (merged == null) return;
          if (merged != theirs) {
            try {
              await pass.put(
                path,
                merged.toEnvelope(now: _now()).toJson(),
                ifMatch: doc?.etag,
                createOnly: doc == null,
              );
            } on SyncConflictException {
              if (attempt == _maxAttempts) rethrow;
              continue;
            }
          }
          // Own days edited while this pass ran are kept for the next one.
          final current = _store.weekPlan(id);
          await _store.putWeekPlan(
            current == null ? merged : mergeWeekPlan(merged, current, members),
            now: _now(),
          );
          return;
        }
      });
    }
  }

  /// [theirs] with [mine]'s entries on every day [members] gives to this
  /// device's person.
  static WeekPlan mergeWeekPlan(
    WeekPlan theirs,
    WeekPlan mine,
    ShareMembers members,
  ) {
    final days = Map<int, DayPlan>.from(theirs.days);
    for (var day = DateTime.monday; day <= DateTime.sunday; day++) {
      if (!members.isMyDay(day)) continue;
      final planned = mine.days[day];
      if (planned == null) {
        days.remove(day);
      } else {
        days[day] = planned;
      }
    }
    return WeekPlan(weekStart: theirs.weekStart, days: days);
  }

  /// Uploads own events, then logs a portion for each new one from the
  /// other phone (last and current week).
  Future<void> _syncCooked(_Pass pass) async {
    for (final event in _store.pendingCooked) {
      try {
        await pass.put(
          event.path,
          event.toEnvelope(now: _now()).toJson(),
          createOnly: true,
        );
      } on SyncConflictException {
        // Already uploaded by an earlier pass that did not finish.
      }
      await _store.removePendingCooked(event.id);
    }

    final since = _store.cookedSince ?? _now();
    await _store.setCookedSince(since);
    final today = _now();
    for (final day in [
      DateTime(today.year, today.month, today.day - 7),
      today,
    ]) {
      final folder = SyncPaths.cookedFolder(WeekPlan.isoWeekId(day));
      for (final entry in await pass.backend.list(folder)) {
        final id = SyncPaths.idOf(entry.path, folder);
        if (id == null || _store.isCookedApplied(id)) continue;
        await pass.guard(entry.path, () async {
          final doc = await pass.backend.get(entry.path);
          if (doc == null) return;
          final event = CookedEvent.fromEnvelopeJson(doc.json);
          if (!event.cookedAt.isBefore(since)) {
            final recipe = await _recipeForLog(pass, event.recipeId);
            // Not readable yet: tried again on the next pass.
            if (recipe == null) return;
            await _logPortion(recipe, event.cookedAt);
          }
          await _store.markCookedApplied(id);
        });
      }
    }
  }

  /// The local recipe, or the shared one even if it is hidden here: the
  /// portion was eaten all the same.
  Future<RecipeEntity?> _recipeForLog(_Pass pass, String recipeId) async {
    final local = _recipes.getRecipeById(recipeId);
    if (local != null) return local;
    final doc = await pass.backend.get(SyncPaths.recipe(recipeId));
    return doc == null ? null : _decodeRecipe(doc, recipeId);
  }

  /// Uploads this phone's receipt prices and takes newer ones from the
  /// other phone's file.
  Future<void> _syncPrices(_Pass pass) async {
    final own = SyncPaths.devicePrices(await _store.deviceId());
    final receiptPrices =
        _prices
            .allFor(StoreEntity.edeka)
            .where((p) => EdekaProductSource.of(p) == EdekaProductSource.ebon)
            .toList()
          ..sort((a, b) => a.productId.compareTo(b.productId));
    final envelope = PriceSyncCodec.encode(receiptPrices, now: _now());
    final data = jsonEncode(envelope.data);
    if (receiptPrices.isNotEmpty && data != _store.pushedPrices) {
      await pass.put(own, envelope.toJson());
      await _store.setPushedPrices(data);
    }

    for (final entry in await pass.backend.list(SyncPaths.prices)) {
      if (entry.path == own) continue;
      if (entry.etag != null && entry.etag == _store.priceEtag(entry.path)) {
        continue;
      }
      await pass.guard(entry.path, () async {
        final doc = await pass.backend.get(entry.path);
        if (doc == null) return;
        await _prices.putAll(newerPrices(PriceSyncCodec.decode(doc.json)));
        await _store.setPriceEtag(entry.path, doc.etag);
      });
    }
  }

  /// The products of [theirs] that are newer than what is cached here.
  List<StoreProductEntity> newerPrices(List<StoreProductEntity> theirs) => [
    for (final product in theirs)
      if (_prices.get(product.store, product.productId) case final cached
          when cached == null || cached.fetchedAt.isBefore(product.fetchedAt))
        product,
  ];
}

/// State of one sync pass: the backend, the folders already created and
/// the documents skipped.
class _Pass {
  final SyncBackend backend;
  final skipped = <String>[];
  final _folders = <String>{};

  _Pass(this.backend);

  Future<String?> put(
    String path,
    Map<String, dynamic> json, {
    String? ifMatch,
    bool createOnly = false,
  }) async {
    final folder = path.substring(0, path.lastIndexOf('/'));
    if (_folders.add(folder)) await backend.ensureFolder(folder);
    return backend.put(path, json, ifMatch: ifMatch, createOnly: createOnly);
  }

  /// Runs [body] for the document at [path]; an unreadable document is
  /// recorded and yields null instead of failing the pass.
  Future<T?> guard<T>(String path, Future<T> Function() body) async {
    try {
      return await body();
    } on SyncFormatException catch (e) {
      SyncShareUseCase._log.warning('Skipped $path: ${e.message}');
      skipped.add('$path: ${e.message}');
      return null;
    }
  }
}
