import 'package:hive_ce_flutter/hive_flutter.dart';

part 'cooked_recipe_log_dbo.g.dart';

/// One "cooked today, N portions" event with what it cost at the time.
///
/// Kept in its own box instead of on IntakeDBO so the diary's stored
/// format stays untouched; the diary entry for what was eaten is still
/// logged through the normal meal flow.
@HiveType(typeId: 25)
class CookedRecipeLogDBO extends HiveObject {
  @HiveField(0)
  final String id;

  @HiveField(1)
  final String recipeId;

  @HiveField(2)
  final String recipeName;

  /// Profile that logged it; the box itself is shared like the recipes.
  @HiveField(3)
  final String profileId;

  @HiveField(4)
  final DateTime cookedAt;

  @HiveField(5)
  final int portions;

  /// Cost of the cooked amount in cents, null when not every ingredient
  /// had a computable price.
  @HiveField(6)
  final int? totalCostCents;

  /// Sum of the ingredients that did have a price (equals
  /// [totalCostCents] when complete).
  @HiveField(7)
  final int knownCostCents;

  @HiveField(8)
  final bool costComplete;

  /// Oldest price date the cost was computed from.
  @HiveField(9)
  final DateTime? pricesFetchedAt;

  CookedRecipeLogDBO({
    required this.id,
    required this.recipeId,
    required this.recipeName,
    required this.profileId,
    required this.cookedAt,
    required this.portions,
    required this.totalCostCents,
    required this.knownCostCents,
    required this.costComplete,
    required this.pricesFetchedAt,
  });
}
