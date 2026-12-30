import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/import_workouts_usecase.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/pantry/data/sheet_client.dart';
import 'package:opennutritracker/features/pantry/presentation/pantry_cubit.dart';
import 'package:opennutritracker/features/settings/presentation/widgets/health_sync_screen.dart';
import 'package:opennutritracker/features/sync/data/share_sync_store.dart';
import 'package:opennutritracker/features/sync/presentation/share_sync_cubit.dart';
import 'package:opennutritracker/generated/l10n.dart';

/// Pull down to fetch from every connected source (share, Google Sheet,
/// health store), reload the screen, and say how it went.
///
/// Belongs above the `BlocBuilder` of a screen: reloading swaps the list
/// for a spinner, which would take the indicator with it.
class SyncRefresh extends StatelessWidget {
  static final _log = Logger('SyncRefresh');

  final Widget child;

  /// Reloads what this screen shows, once the sources are read. Home and
  /// diary are always reloaded: a sync can log portions and workouts.
  final VoidCallback? onSynced;

  const SyncRefresh({super.key, required this.child, this.onSynced});

  @override
  Widget build(BuildContext context) =>
      RefreshIndicator(onRefresh: () => _refresh(context), child: child);

  Future<void> _refresh(BuildContext context) async {
    final s = S.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final share = locator<ShareSyncCubit>();
    final pantry = locator<PantryCubit>();

    final health = _importWorkouts();
    // The share first: the sheet gets the recipes and plan it brings.
    await share.sync();
    await pantry.sync(full: true);
    final (:enabled, :failed) = await health;

    locator<HomeBloc>().add(const LoadItemsEvent());
    locator<DiaryBloc>().add(const LoadDiaryYearEvent());
    locator<CalendarDayBloc>().add(RefreshCalendarDayEvent());
    if (context.mounted) onSynced?.call();

    final connected =
        enabled || share.state.configured || pantry.state.configured;
    final problems = [
      if (share.state.configured)
        if (share.state.error case final error?)
          '${s.shareSyncTitle}: ${_shareError(s, error)}',
      if (pantry.state.error case final error?)
        '${s.sheetTitle}: ${_sheetError(s, error)}',
      if (failed) s.healthSyncPermissionDeniedLabel(healthPlatformName),
    ];
    if (!messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            problems.isNotEmpty
                ? problems.join('\n')
                : connected
                ? s.refreshDoneLabel
                : s.refreshNoSourceLabel,
          ),
        ),
      );
  }

  /// Asked for by hand, so without the pause between background imports.
  Future<({bool enabled, bool failed})> _importWorkouts() async {
    try {
      final config = await locator<GetConfigUsecase>().getConfig();
      if (!config.healthImportEnabled) return (enabled: false, failed: false);
      await locator<ImportWorkoutsUsecase>().importNow();
      return (enabled: true, failed: false);
    } catch (error, stackTrace) {
      _log.warning('Workout import failed', error, stackTrace);
      return (enabled: true, failed: true);
    }
  }

  static String _shareError(S s, ShareSyncError error) => switch (error) {
    ShareSyncError.auth => s.shareSyncErrorAuth,
    ShareSyncError.network => s.shareSyncErrorNetwork,
    ShareSyncError.skipped => s.shareSyncErrorSkipped,
    ShareSyncError.unknown => s.shareSyncErrorUnknown,
  };

  static String _sheetError(S s, SheetError error) => switch (error) {
    SheetError.auth => s.shareSyncErrorAuth,
    SheetError.network => s.shareSyncErrorNetwork,
    SheetError.format => s.shareSyncErrorUnknown,
  };
}

/// Lets a message shown instead of a list be pulled down, too.
class PullableMessage extends StatelessWidget {
  final Widget child;

  const PullableMessage({super.key, required this.child});

  @override
  Widget build(BuildContext context) => CustomScrollView(
    physics: const AlwaysScrollableScrollPhysics(),
    slivers: [SliverFillRemaining(hasScrollBody: false, child: child)],
  );
}
