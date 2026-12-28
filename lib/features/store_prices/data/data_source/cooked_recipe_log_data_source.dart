import 'package:hive_ce_flutter/hive_flutter.dart';
import 'package:opennutritracker/features/store_prices/data/dbo/cooked_recipe_log_dbo.dart';

class CookedRecipeLogDataSource {
  final Box<CookedRecipeLogDBO> _box;

  CookedRecipeLogDataSource(this._box);

  Future<void> add(CookedRecipeLogDBO log) => _box.put(log.id, log);
}
