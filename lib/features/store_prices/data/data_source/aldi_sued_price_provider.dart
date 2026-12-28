import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:opennutritracker/features/store_prices/data/source_guard.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/store_price_provider.dart';

/// Reads Aldi Süd's assortment from the product search its own web shop
/// uses (`api.aldi-sued.de/v3/product-search`).
///
/// The endpoint is unofficial and undocumented: it can change or disappear
/// without notice. Parsing is therefore strict about the fields a price
/// depends on and raises [StorePriceFormatException] rather than returning
/// a price it is not sure about.
class AldiSuedPriceProvider implements StorePriceProvider {
  static const host = 'api.aldi-sued.de';
  static const searchPath = '/v3/product-search';

  /// The endpoint rejects any other page size with an error.
  static const allowedLimits = [12, 16, 24, 30, 32, 48, 60];
  static const _timeout = Duration(seconds: 15);

  final http.Client _client;
  final DateTime Function() _now;
  final SourceGuard _guard;
  final Uri? _endpoint;

  /// [endpoint] replaces the product-search URL (the watchdog uses it to
  /// test its failure path).
  AldiSuedPriceProvider(
    this._client, {
    DateTime Function()? now,
    SourceGuard guard = const SourceGuard(),
    Uri? endpoint,
  }) : _now = now ?? DateTime.now,
       _guard = guard,
       _endpoint = endpoint;

  @override
  StoreEntity get store => StoreEntity.aldiSued;

  @override
  bool get isSupported => true;

  /// Rounds [requested] up to the nearest page size the endpoint accepts.
  static int normalizeLimit(int requested) {
    for (final allowed in allowedLimits) {
      if (requested <= allowed) return allowed;
    }
    return allowedLimits.last;
  }

  static Uri searchUri(String query, int limit, {Uri? endpoint}) =>
      (endpoint ?? Uri.https(host, searchPath)).replace(
        queryParameters: {
          'q': query,
          'limit': '${normalizeLimit(limit)}',
          'offset': '0',
        },
      );

  @override
  Future<List<StoreProductEntity>> search(
    String query, {
    int limit = 24,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    return switch (await searchResult(trimmed, limit: limit)) {
      SourceOk(:final value) => value,
      final SourceBroken<List<StoreProductEntity>> broken =>
        throw broken.toException(),
    };
  }

  /// [search] through the [SourceGuard], without turning a failure into an
  /// exception.
  Future<SourceResult<List<StoreProductEntity>>> searchResult(
    String query, {
    int limit = 24,
  }) => _guard.run(
    store.name,
    fetch: () => _get(searchUri(query, limit, endpoint: _endpoint)),
    parse: (body) => parseSearchResponse(body, fetchedAt: _now()),
  );

  /// The search finds a product by its full SKU, which is how a single
  /// product is re-read; there is no public per-product endpoint.
  @override
  Future<StoreProductEntity?> fetchById(String productId) async {
    final results = await search(productId, limit: 12);
    for (final product in results) {
      if (product.productId == productId) return product;
    }
    return null;
  }

  Future<String> _get(Uri uri) async {
    final http.Response response;
    try {
      response = await _client
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(_timeout);
    } on TimeoutException {
      throw const StorePriceNetworkException('Request timed out');
    } catch (e) {
      throw StorePriceNetworkException(e.toString());
    }
    if (response.statusCode != 200) {
      throw StorePriceNetworkException(
        'HTTP ${response.statusCode}',
        statusCode: response.statusCode,
      );
    }
    try {
      return utf8.decode(response.bodyBytes);
    } on FormatException catch (e) {
      // Must stay a StorePriceException: callers only catch those, and an
      // escaping FormatException left the price refresh spinning forever.
      throw StorePriceFormatException('body', 'not UTF-8 (${e.message})');
    }
  }

  /// Parses a raw search response. Public for tests.
  static List<StoreProductEntity> parseSearchResponse(
    String body, {
    required DateTime fetchedAt,
  }) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException catch (e) {
      throw StorePriceFormatException('body', 'not JSON (${e.message})');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const StorePriceFormatException('body', 'expected an object');
    }
    if (decoded['errors'] != null) {
      throw StorePriceFormatException('errors', '${decoded['errors']}');
    }
    final data = decoded['data'];
    if (data is! List) {
      throw const StorePriceFormatException('data', 'missing or not a list');
    }
    return [
      for (final (index, item) in data.indexed)
        parseProduct(item, fetchedAt: fetchedAt, index: index),
    ];
  }

  /// Parses one element of `data`. Public for tests.
  static StoreProductEntity parseProduct(
    Object? item, {
    required DateTime fetchedAt,
    int index = 0,
  }) {
    final at = 'data[$index]';
    if (item is! Map<String, dynamic>) {
      throw StorePriceFormatException(at, 'expected an object');
    }
    final sku = _requiredString(item, 'sku', at);
    final name = _requiredString(item, 'name', at);
    final brand = _optionalString(item, 'brandName', at);
    final sellingSize = _optionalString(item, 'sellingSize', at);
    final discontinued = _optionalBool(item, 'discontinued', at) ?? false;

    final onSaleDate = _optionalString(item, 'onSaleDate', at);
    DateTime? availableFrom;
    if (onSaleDate != null) {
      availableFrom = DateTime.tryParse(onSaleDate);
      if (availableFrom == null) {
        throw StorePriceFormatException(
          '$at.onSaleDate',
          'unparseable date "$onSaleDate"',
        );
      }
    }
    final today = DateTime(fetchedAt.year, fetchedAt.month, fetchedAt.day);
    final StoreAvailability availability;
    if (discontinued) {
      availability = StoreAvailability.discontinued;
    } else if (availableFrom != null && availableFrom.isAfter(today)) {
      availability = StoreAvailability.availableFrom;
    } else {
      // `notForSale` is deliberately ignored: Aldi Süd sets it on nearly all
      // groceries because its web shop does not deliver food — they are
      // still on the shelf.
      availability = StoreAvailability.available;
    }

    int? priceCents;
    int? comparisonCents;
    String? comparisonText;
    final price = item['price'];
    if (price != null) {
      if (price is! Map<String, dynamic>) {
        throw StorePriceFormatException('$at.price', 'expected an object');
      }
      final currency = price['currencyCode'];
      if (currency != null && currency != 'EUR') {
        throw StorePriceFormatException(
          '$at.price.currencyCode',
          'unexpected currency "$currency"',
        );
      }
      final amount = price['amount'];
      if (amount is! int) {
        throw StorePriceFormatException(
          '$at.price.amount',
          amount == null ? 'missing' : 'not an integer cent amount',
        );
      }
      if (amount < 0) {
        throw StorePriceFormatException('$at.price.amount', 'negative');
      }
      priceCents = amount;
      final comparison = price['comparison'];
      if (comparison != null && comparison is! int) {
        throw StorePriceFormatException(
          '$at.price.comparison',
          'not an integer cent amount',
        );
      }
      comparisonCents = comparison as int?;
      final display = price['comparisonDisplay'];
      if (display != null && display is! String) {
        throw StorePriceFormatException(
          '$at.price.comparisonDisplay',
          'not a string',
        );
      }
      comparisonText = (display as String?)?.replaceAll('\u00a0', ' ');
    }

    return StoreProductEntity(
      store: StoreEntity.aldiSued,
      productId: sku,
      name: name,
      brand: brand,
      sellingSizeText: sellingSize,
      priceCents: priceCents,
      comparisonPriceText: comparisonText,
      comparisonPriceCents: comparisonCents,
      availability: availability,
      availableFrom: availability == StoreAvailability.availableFrom
          ? availableFrom
          : null,
      fetchedAt: fetchedAt,
    );
  }

  static String _requiredString(Map<String, dynamic> m, String key, String at) {
    final value = m[key];
    if (value is! String || value.trim().isEmpty) {
      throw StorePriceFormatException(
        '$at.$key',
        value == null ? 'missing' : 'not a non-empty string',
      );
    }
    return value.trim();
  }

  static String? _optionalString(
    Map<String, dynamic> m,
    String key,
    String at,
  ) {
    final value = m[key];
    if (value == null) return null;
    if (value is! String) {
      throw StorePriceFormatException('$at.$key', 'not a string');
    }
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static bool? _optionalBool(Map<String, dynamic> m, String key, String at) {
    final value = m[key];
    if (value == null) return null;
    if (value is! bool) {
      throw StorePriceFormatException('$at.$key', 'not a boolean');
    }
    return value;
  }
}
