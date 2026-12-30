import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:opennutritracker/core/domain/entity/app_theme_entity.dart';
import 'package:opennutritracker/core/domain/entity/config_entity.dart';
import 'package:opennutritracker/core/domain/usecase/get_config_usecase.dart';
import 'package:opennutritracker/core/domain/usecase/import_workouts_usecase.dart';
import 'package:opennutritracker/core/presentation/widgets/sync_refresh.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/calendar_day_bloc.dart';
import 'package:opennutritracker/features/diary/presentation/bloc/diary_bloc.dart';
import 'package:opennutritracker/features/home/presentation/bloc/home_bloc.dart';
import 'package:opennutritracker/features/pantry/data/sheet_client.dart';
import 'package:opennutritracker/features/pantry/presentation/pantry_cubit.dart';
import 'package:opennutritracker/features/sync/data/share_sync_store.dart';
import 'package:opennutritracker/features/sync/presentation/share_sync_cubit.dart';
import 'package:opennutritracker/generated/l10n.dart';

final _calls = <String>[];

class _Share extends Fake implements ShareSyncCubit {
  @override
  ShareSyncStatus state = const ShareSyncStatus();

  @override
  Future<void> sync() async => _calls.add('share');
}

class _Pantry extends Fake implements PantryCubit {
  // Lazy: created in the test's own zone, not in setUp's, so pump()
  // sees it finish.
  late final done = Completer<void>();

  @override
  PantryState state = const PantryState();

  @override
  Future<void> sync({bool full = false}) {
    _calls.add('pantry full=$full');
    return done.future;
  }
}

class _Config extends Fake implements GetConfigUsecase {
  bool health = false;

  @override
  Future<ConfigEntity> getConfig() async => ConfigEntity(
    true,
    true,
    false,
    AppThemeEntity.system,
    healthImportEnabled: health,
  );
}

class _Import extends Fake implements ImportWorkoutsUsecase {
  bool fails = false;

  @override
  Future<int> importNow() async {
    _calls.add('health');
    if (fails) throw StateError('no access');
    return 0;
  }
}

class _Home extends Fake implements HomeBloc {
  @override
  void add(HomeEvent event) => _calls.add('home');
}

class _Diary extends Fake implements DiaryBloc {
  @override
  void add(DiaryEvent event) => _calls.add('diary');
}

class _Day extends Fake implements CalendarDayBloc {
  @override
  void add(CalendarDayEvent event) => _calls.add('day');
}

void main() {
  final locator = GetIt.instance;
  late _Share share;
  late _Pantry pantry;
  late _Config config;
  late _Import import;

  setUp(() {
    _calls.clear();
    locator
      ..registerSingleton<ShareSyncCubit>(share = _Share())
      ..registerSingleton<PantryCubit>(pantry = _Pantry())
      ..registerSingleton<GetConfigUsecase>(config = _Config())
      ..registerSingleton<ImportWorkoutsUsecase>(import = _Import())
      ..registerSingleton<HomeBloc>(_Home())
      ..registerSingleton<DiaryBloc>(_Diary())
      ..registerSingleton<CalendarDayBloc>(_Day());
  });

  tearDown(locator.reset);

  Future<void> pull(WidgetTester tester, {Widget? child}) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: S.localizationsDelegates,
        supportedLocales: S.supportedLocales,
        home: Scaffold(
          body: SyncRefresh(
            onSynced: () => _calls.add('screen'),
            child: child ?? ListView(children: const [Text('row')]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.fling(
      find.text(child == null ? 'row' : 'nothing'),
      const Offset(0, 300),
      1000,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('reads every source before reloading, then says so', (
    tester,
  ) async {
    share.state = const ShareSyncStatus(configured: true);
    config.health = true;
    await pull(tester);
    expect(_calls, containsAll(['share', 'pantry full=true', 'health']));
    expect(_calls, isNot(contains('home')));
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);

    pantry.state = const PantryState(configured: true);
    pantry.done.complete();
    await tester.pumpAndSettle();
    expect(_calls.sublist(_calls.length - 4), [
      'home',
      'diary',
      'day',
      'screen',
    ]);
    expect(find.text('Up to date'), findsOneWidget);
    expect(find.byType(RefreshProgressIndicator), findsNothing);
  });

  testWidgets('names each source that failed', (tester) async {
    share.state = const ShareSyncStatus(
      configured: true,
      error: ShareSyncError.auth,
    );
    pantry
      ..state = const PantryState(configured: true, error: SheetError.network)
      ..done.complete();
    config.health = true;
    import.fails = true;
    await pull(tester);
    expect(find.textContaining('Sharing: Access denied'), findsOneWidget);
    expect(
      find.textContaining('Google Sheet: Server not reachable'),
      findsOneWidget,
    );
    expect(find.textContaining('access was not granted'), findsOneWidget);
    expect(find.text('Up to date'), findsNothing);
  });

  testWidgets('does not claim success with nothing connected', (tester) async {
    // Left over from a share that was removed.
    share.state = const ShareSyncStatus(error: ShareSyncError.network);
    pantry.done.complete();
    await pull(tester);
    expect(find.text('No sync set up'), findsOneWidget);
    expect(_calls, isNot(contains('health')));
  });

  testWidgets('a message instead of a list can be pulled', (tester) async {
    pantry
      ..state = const PantryState(configured: true)
      ..done.complete();
    await pull(
      tester,
      child: const PullableMessage(child: Center(child: Text('nothing'))),
    );
    expect(find.text('Up to date'), findsOneWidget);
  });
}
