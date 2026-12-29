import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/features/pantry/presentation/pantry_cubit.dart';
import 'package:opennutritracker/features/sync/presentation/share_sync_cubit.dart';

/// Sharing switched off, for screens that only show its status.
class FakeShareSyncCubit extends Fake implements ShareSyncCubit {
  @override
  ShareSyncStatus get state => const ShareSyncStatus();

  @override
  Stream<ShareSyncStatus> get stream => const Stream.empty();
}

/// No Google Sheet set, for screens that only show its status.
class FakePantryCubit extends Fake implements PantryCubit {
  @override
  PantryState get state => const PantryState();

  @override
  Stream<PantryState> get stream => const Stream.empty();
}
