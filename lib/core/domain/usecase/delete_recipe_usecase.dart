import 'package:opennutritracker/core/data/repository/favourite_meal_repository.dart';
import 'package:opennutritracker/core/data/repository/recipe_repository.dart';
import 'package:opennutritracker/core/utils/tracked_day_lock.dart';
import 'package:opennutritracker/features/sync/data/share_sync_store.dart';

// Non-cascading: past IntakeDBO entries that referenced this recipe are
// retained because they hold a frozen snapshot of the meal at log time.
// Their kcal/macros stay accurate; deleting "I ate vanilla cake on Tuesday"
// would feel destructive for an artifact the user spent time creating.
class DeleteRecipeUseCase {
  final RecipeRepository _repository;
  final FavouriteMealRepository _favouriteMealRepository;
  final ShareSyncStore? _shareSyncStore;

  DeleteRecipeUseCase(
    this._repository,
    this._favouriteMealRepository, [
    this._shareSyncStore,
  ]);

  /// A starred recipe stays on Favourites as its snapshot (#1307), so every
  /// profile's snapshot is brought up to the version being deleted first.
  /// The lock keeps a profile switch out between the two steps.
  ///
  /// A shared recipe is only removed here: hiding its id keeps the next
  /// sync from bringing it back, while the other person keeps it.
  Future<void> delete(String id) => withTrackedDayLock(() async {
    await _shareSyncStore?.hideRecipe(id);
    await _favouriteMealRepository.keepLatestRecipeSnapshot(id);
    await _repository.deleteRecipe(id);
  });
}
