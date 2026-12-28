import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:opennutritracker/core/data/dbo/recipe_dbo.dart';
import 'package:opennutritracker/core/domain/entity/recipe_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/edeka_product_source.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/sync/domain/sync_backend.dart';

/// What a synced document holds.
///
/// Persisted by [name]; never rename a value, add new ones instead.
enum SyncDocumentKind {
  recipe,
  weekPlan,
  cooked,
  prices;

  static SyncDocumentKind? fromName(Object? name) {
    for (final kind in values) {
      if (kind.name == name) return kind;
    }
    return null;
  }
}

/// Wrapper around every synced document:
///
/// ```json
/// {
///   "format": "opennutritracker-sync",
///   "kind": "weekPlan",
///   "schemaVersion": 1,
///   "updatedAt": "2026-12-28T12:00:00.000Z",
///   "data": { ... }
/// }
/// ```
///
/// [schemaVersion] is per kind. A reader accepts any version up to the one
/// it knows; a newer one means the other phone runs a newer app, and the
/// document is refused rather than half-read and written back lossy.
class SyncEnvelope extends Equatable {
  static const format = 'opennutritracker-sync';

  final SyncDocumentKind kind;
  final int schemaVersion;
  final DateTime updatedAt;
  final Map<String, dynamic> data;

  const SyncEnvelope({
    required this.kind,
    required this.schemaVersion,
    required this.updatedAt,
    required this.data,
  });

  Map<String, dynamic> toJson() => {
    'format': format,
    'kind': kind.name,
    'schemaVersion': schemaVersion,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'data': data,
  };

  /// Throws [SyncFormatException] when [json] is not an envelope of
  /// [expected] kind with a version up to [maxSchemaVersion].
  static SyncEnvelope fromJson(
    Map<String, dynamic> json, {
    required SyncDocumentKind expected,
    required int maxSchemaVersion,
  }) {
    if (json['format'] != format) {
      throw const SyncFormatException('not an OpenNutriTracker sync document');
    }
    final kind = SyncDocumentKind.fromName(json['kind']);
    if (kind != expected) {
      throw SyncFormatException(
        'expected ${expected.name}, got ${json['kind']}',
      );
    }
    final version = json['schemaVersion'];
    if (version is! int || version < 1) {
      throw const SyncFormatException('missing schemaVersion');
    }
    if (version > maxSchemaVersion) {
      throw SyncFormatException(
        '${kind!.name} schema $version is newer than this app '
        '($maxSchemaVersion); update the app',
      );
    }
    final updatedAt = json['updatedAt'];
    final parsedAt = updatedAt is String ? DateTime.tryParse(updatedAt) : null;
    if (parsedAt == null) {
      throw const SyncFormatException('missing updatedAt');
    }
    final data = json['data'];
    if (data is! Map<String, dynamic>) {
      throw const SyncFormatException('missing data');
    }
    return SyncEnvelope(
      kind: kind!,
      schemaVersion: version,
      updatedAt: parsedAt,
      data: data,
    );
  }

  @override
  List<Object?> get props => [kind, schemaVersion, updatedAt, data];
}

/// File layout inside the share.
abstract final class SyncPaths {
  static const recipes = 'recipes';
  static const weekPlans = 'weekplans';
  static const prices = 'prices';

  static String recipe(String recipeId) => '$recipes/$recipeId.json';

  /// One file per ISO week: `weekplans/2026-W53.json`.
  static String weekPlan(String weekId) => '$weekPlans/$weekId.json';

  /// Cooked events grouped by ISO week, so a sync only lists recent ones.
  static String cookedFolder(String weekId) => 'cooked/$weekId';

  static String cooked(String weekId, String eventId) =>
      '${cookedFolder(weekId)}/$eventId.json';

  /// One file per device, so the two phones never write the same file.
  static String devicePrices(String deviceId) => '$prices/$deviceId.json';

  /// The id in `<folder>/<id>.json`, or null for any other file name.
  static String? idOf(String path, String folder) {
    final prefix = '$folder/';
    if (!path.startsWith(prefix) || !path.endsWith('.json')) return null;
    final id = path.substring(prefix.length, path.length - '.json'.length);
    return id.isEmpty || id.contains('/') ? null : id;
  }
}

/// A recipe as a sync document. The payload is the same JSON as the
/// recipe export (`docs/export-format.md`), minus the photo path, which
/// only means something on the phone that took the photo.
abstract final class RecipeSyncCodec {
  static const schemaVersion = 1;

  static SyncEnvelope encode(RecipeEntity recipe, {required DateTime now}) {
    // Through a JSON string, since the generated toJson leaves nested DBOs
    // as objects.
    final data =
        jsonDecode(jsonEncode(recipe.toDBO().toJson())) as Map<String, dynamic>
          ..remove('imagePath');
    return SyncEnvelope(
      kind: SyncDocumentKind.recipe,
      schemaVersion: schemaVersion,
      updatedAt: now,
      data: data,
    );
  }

  /// Throws [SyncFormatException] on anything that is not a recipe.
  /// Whatever is read from the share is a shared recipe.
  static RecipeEntity decode(Map<String, dynamic> json) {
    final envelope = SyncEnvelope.fromJson(
      json,
      expected: SyncDocumentKind.recipe,
      maxSchemaVersion: schemaVersion,
    );
    try {
      final data = Map<String, dynamic>.from(envelope.data)
        ..['imagePath'] = null;
      return RecipeEntity.fromDBO(
        RecipeDBO.fromJson(data),
      ).copyWith(shared: true);
    } catch (e) {
      throw SyncFormatException('recipe data unreadable ($e)');
    }
  }
}

/// What is planned for one day.
class DayPlan extends Equatable {
  /// Recipes to cook that day, in order.
  final List<String> recipeIds;

  /// Who cooks ("Anna"), free text.
  final String? cook;

  const DayPlan({this.recipeIds = const [], this.cook});

  Map<String, dynamic> toJson() => {'recipeIds': recipeIds, 'cook': ?cook};

  factory DayPlan.fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const SyncFormatException('day is not an object');
    }
    final ids = json['recipeIds'];
    if (ids != null && (ids is! List || ids.any((e) => e is! String))) {
      throw const SyncFormatException('recipeIds must be a list of strings');
    }
    final cook = json['cook'];
    return DayPlan(
      recipeIds: ids == null ? const [] : List<String>.from(ids as List),
      cook: cook is String && cook.trim().isNotEmpty ? cook : null,
    );
  }

  @override
  List<Object?> get props => [recipeIds, cook];
}

/// The shared plan for one ISO week (Monday to Sunday).
class WeekPlan extends Equatable {
  static const schemaVersion = 1;

  /// Monday of the week, as a date without time.
  final DateTime weekStart;

  /// Days by ISO weekday (1 = Monday ... 7 = Sunday). Days without a plan
  /// are absent.
  final Map<int, DayPlan> days;

  WeekPlan({required DateTime weekStart, this.days = const {}})
    : weekStart = mondayOf(weekStart) {
    for (final day in days.keys) {
      if (day < DateTime.monday || day > DateTime.sunday) {
        throw ArgumentError.value(day, 'days', 'weekday must be 1..7');
      }
    }
  }

  /// ISO week id, e.g. `2026-W53` (the year is the ISO week-numbering
  /// year, which can differ from the calendar year around New Year).
  String get id => isoWeekId(weekStart);

  /// Calendar arithmetic is done on day numbers, so a DST switch inside
  /// the week cannot shift a date.
  static DateTime mondayOf(DateTime date) =>
      DateTime(date.year, date.month, date.day - (date.weekday - 1));

  static String isoWeekId(DateTime date) {
    final m = mondayOf(date);
    // The ISO week belongs to the year its Thursday falls in.
    final thursday = DateTime.utc(m.year, m.month, m.day + 3);
    final jan1 = DateTime.utc(thursday.year, 1, 1);
    final firstThursday = DateTime.utc(
      thursday.year,
      1,
      1 + (DateTime.thursday - jan1.weekday) % 7,
    );
    final week = thursday.difference(firstThursday).inDays ~/ 7 + 1;
    return '${thursday.year}-W${week.toString().padLeft(2, '0')}';
  }

  SyncEnvelope toEnvelope({required DateTime now}) => SyncEnvelope(
    kind: SyncDocumentKind.weekPlan,
    schemaVersion: schemaVersion,
    updatedAt: now,
    data: {
      'weekStart': _date(weekStart),
      'days': {
        for (final e
            in (days.entries.toList()..sort((a, b) => a.key.compareTo(b.key))))
          '${e.key}': e.value.toJson(),
      },
    },
  );

  /// Throws [SyncFormatException] on anything that is not a week plan.
  static WeekPlan fromEnvelopeJson(Map<String, dynamic> json) {
    final envelope = SyncEnvelope.fromJson(
      json,
      expected: SyncDocumentKind.weekPlan,
      maxSchemaVersion: schemaVersion,
    );
    final data = envelope.data;
    final start = data['weekStart'];
    final parsedStart = start is String ? DateTime.tryParse(start) : null;
    if (parsedStart == null) {
      throw const SyncFormatException('missing weekStart');
    }
    final rawDays = data['days'] ?? const <String, dynamic>{};
    if (rawDays is! Map<String, dynamic>) {
      throw const SyncFormatException('days is not an object');
    }
    final days = <int, DayPlan>{};
    for (final e in rawDays.entries) {
      final weekday = int.tryParse(e.key);
      if (weekday == null || weekday < 1 || weekday > 7) {
        throw SyncFormatException('bad weekday "${e.key}"');
      }
      days[weekday] = DayPlan.fromJson(e.value);
    }
    return WeekPlan(weekStart: parsedStart, days: days);
  }

  static String _date(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  @override
  List<Object?> get props => [weekStart, days];
}

/// "This planned recipe was cooked": the other phone logs a portion of
/// [recipeId] into its own diary when it sees the event.
class CookedEvent extends Equatable {
  static const schemaVersion = 1;

  final String id;
  final String recipeId;
  final DateTime cookedAt;

  const CookedEvent({
    required this.id,
    required this.recipeId,
    required this.cookedAt,
  });

  String get path => SyncPaths.cooked(WeekPlan.isoWeekId(cookedAt), id);

  SyncEnvelope toEnvelope({required DateTime now}) => SyncEnvelope(
    kind: SyncDocumentKind.cooked,
    schemaVersion: schemaVersion,
    updatedAt: now,
    data: toJson(),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'recipeId': recipeId,
    'cookedAt': cookedAt.toUtc().toIso8601String(),
  };

  /// Throws [SyncFormatException] on anything that is not an event.
  static CookedEvent fromEnvelopeJson(Map<String, dynamic> json) => fromJson(
    SyncEnvelope.fromJson(
      json,
      expected: SyncDocumentKind.cooked,
      maxSchemaVersion: schemaVersion,
    ).data,
  );

  static CookedEvent fromJson(Map<String, dynamic> data) {
    final id = data['id'];
    final recipeId = data['recipeId'];
    final at = data['cookedAt'];
    final cookedAt = at is String ? DateTime.tryParse(at) : null;
    if (id is! String ||
        id.isEmpty ||
        recipeId is! String ||
        cookedAt == null) {
      throw const SyncFormatException('cooked event incomplete');
    }
    return CookedEvent(
      id: id,
      recipeId: recipeId,
      cookedAt: cookedAt.toLocal(),
    );
  }

  @override
  List<Object?> get props => [id, recipeId, cookedAt];
}

/// Edeka prices read from one phone's receipts.
abstract final class PriceSyncCodec {
  static const schemaVersion = 1;

  static SyncEnvelope encode(
    Iterable<StoreProductEntity> products, {
    required DateTime now,
  }) => SyncEnvelope(
    kind: SyncDocumentKind.prices,
    schemaVersion: schemaVersion,
    updatedAt: now,
    data: {
      'products': [
        for (final p in products)
          {
            'productId': p.productId,
            'name': p.name,
            'sellingSizeText': ?p.sellingSizeText,
            'priceCents': p.priceCents,
            'comparisonPriceCents': ?p.comparisonPriceCents,
            'fetchedAt': p.fetchedAt.toUtc().toIso8601String(),
          },
      ],
    },
  );

  /// Throws [SyncFormatException] on anything that is not a price list.
  static List<StoreProductEntity> decode(Map<String, dynamic> json) {
    final products = SyncEnvelope.fromJson(
      json,
      expected: SyncDocumentKind.prices,
      maxSchemaVersion: schemaVersion,
    ).data['products'];
    if (products is! List) {
      throw const SyncFormatException('products is not a list');
    }
    return [for (final p in products) _product(p)];
  }

  static StoreProductEntity _product(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const SyncFormatException('product is not an object');
    }
    final id = json['productId'];
    final name = json['name'];
    final size = json['sellingSizeText'];
    final price = json['priceCents'];
    final comparison = json['comparisonPriceCents'];
    final at = json['fetchedAt'];
    final fetchedAt = at is String ? DateTime.tryParse(at) : null;
    // Only receipt prices are shared; anything else would overwrite
    // this phone's own price cache.
    if (id is! String ||
        EdekaProductSource.ofId(id) != EdekaProductSource.ebon ||
        name is! String ||
        (size != null && size is! String) ||
        price is! int ||
        (comparison != null && comparison is! int) ||
        fetchedAt == null) {
      throw const SyncFormatException('product incomplete');
    }
    return StoreProductEntity(
      store: StoreEntity.edeka,
      productId: id,
      name: name,
      brand: null,
      sellingSizeText: size as String?,
      priceCents: price,
      comparisonPriceText: null,
      comparisonPriceCents: comparison as int?,
      availability: StoreAvailability.available,
      availableFrom: null,
      fetchedAt: fetchedAt.toLocal(),
    );
  }
}
