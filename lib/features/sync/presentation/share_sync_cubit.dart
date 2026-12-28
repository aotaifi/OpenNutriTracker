import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:logging/logging.dart';
import 'package:opennutritracker/core/data/dbo/recipe_dbo.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/features/sync/data/nextcloud_share_sync_backend.dart';
import 'package:opennutritracker/features/sync/data/share_sync_store.dart';
import 'package:opennutritracker/features/sync/domain/entity/sync_documents.dart';
import 'package:opennutritracker/features/sync/domain/sync_backend.dart';
import 'package:opennutritracker/features/sync/domain/usecase/sync_share_usecase.dart';
import 'package:uuid/uuid.dart';

class ShareSyncStatus extends Equatable {
  /// Whether a share link is set; known after the first sync attempt.
  final bool configured;
  final bool running;
  final DateTime? lastSyncAt;
  final ShareSyncError? error;
  final String? errorDetail;

  const ShareSyncStatus({
    this.configured = false,
    this.running = false,
    this.lastSyncAt,
    this.error,
    this.errorDetail,
  });

  @override
  List<Object?> get props => [
    configured,
    running,
    lastSyncAt,
    error,
    errorDetail,
  ];
}

/// Runs [SyncShareUseCase] at app start, on every return to the
/// foreground, shortly after a local change, and on request. Failures are
/// only recorded for the settings screen; unsent changes stay queued.
class ShareSyncCubit extends Cubit<ShareSyncStatus> {
  static final _log = Logger('ShareSyncCubit');
  static const _debounce = Duration(seconds: 3);
  static const _offlineRetry = Duration(minutes: 2);

  final ShareSyncStore _store;
  final SyncShareUseCase _sync;
  final SyncBackend Function(NextcloudShareConfig config) _backendFor;
  final Stream<BoxEvent> _recipeChanges;

  Timer? _timer;
  Future<void>? _running;
  bool _runAgain = false;
  AppLifecycleListener? _resumes;
  StreamSubscription<BoxEvent>? _recipeSubscription;

  ShareSyncCubit(this._store, this._sync, this._backendFor, this._recipeChanges)
    : super(
        ShareSyncStatus(
          lastSyncAt: _store.lastSyncAt,
          error: _store.lastError,
          errorDetail: _store.lastErrorDetail,
        ),
      );

  void start() {
    _resumes ??= AppLifecycleListener(onResume: () => unawaited(sync()));
    _recipeSubscription ??= _recipeChanges.listen(_onRecipeChanged);
    unawaited(sync());
  }

  /// A shared recipe saved with an `updatedAt` the share has not seen is
  /// a local edit; the sync's own writes record the version first.
  void _onRecipeChanged(BoxEvent event) {
    final recipe = event.value;
    if (recipe is! RecipeDBO || recipe.shared != true) return;
    final synced = _store.recipeVersion(recipe.id)?.updatedAt;
    if (synced != recipe.updatedAt.microsecondsSinceEpoch) scheduleSync();
  }

  void scheduleSync([Duration delay = _debounce]) {
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(sync()));
  }

  /// A request arriving while a pass runs starts one more pass after it.
  Future<void> sync() {
    final running = _running;
    if (running != null) {
      _runAgain = true;
      return running;
    }
    return _running = _syncUntilIdle().whenComplete(() => _running = null);
  }

  Future<void> _syncUntilIdle() async {
    do {
      _runAgain = false;
      await _syncOnce();
    } while (_runAgain && !isClosed);
  }

  Future<void> _syncOnce() async {
    _timer?.cancel();
    final config = await _store.readConfig();
    if (isClosed) return;
    if (config == null) {
      emit(_status(configured: false));
      return;
    }
    emit(_status(running: true));
    try {
      final skipped = await _sync.run(_backendFor(config));
      await _store.setResult(
        syncedAt: DateTime.now(),
        error: skipped.isEmpty ? null : ShareSyncError.skipped,
        detail: skipped.join('\n'),
      );
    } on SyncAuthException catch (e) {
      await _store.setResult(
        error: ShareSyncError.auth,
        detail: 'HTTP ${e.statusCode}',
      );
    } on SyncNetworkException catch (e) {
      await _store.setResult(error: ShareSyncError.network, detail: e.message);
      scheduleSync(_offlineRetry);
    } catch (e, stackTrace) {
      _log.warning('Share sync failed', e, stackTrace);
      await _store.setResult(error: ShareSyncError.unknown, detail: '$e');
    }
    if (!isClosed) emit(_status());
  }

  ShareSyncStatus _status({bool configured = true, bool running = false}) =>
      ShareSyncStatus(
        configured: configured,
        running: running,
        lastSyncAt: _store.lastSyncAt,
        error: _store.lastError,
        errorDetail: _store.lastErrorDetail,
      );

  /// Tells the other phone that [recipe] was cooked at [at], if it is a
  /// shared recipe planned for that day.
  Future<void> recordCooked(RecipeEntity recipe, DateTime at) async {
    if (!recipe.shared || await _store.readConfig() == null) return;
    final day = _store.weekPlan(WeekPlan.isoWeekId(at))?.days[at.weekday];
    if (day == null || !day.recipeIds.contains(recipe.id)) return;
    await _store.addPendingCooked(
      CookedEvent(id: const Uuid().v4(), recipeId: recipe.id, cookedAt: at),
    );
    scheduleSync();
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    _resumes?.dispose();
    _recipeSubscription?.cancel();
    return super.close();
  }
}
