import 'dart:async';
import 'dart:convert';

import 'package:equatable/equatable.dart';
import 'package:http/http.dart' as http;
import 'package:opennutritracker/features/store_prices/domain/store_price_provider.dart';

/// One price someone reported to Open Prices for a product in a shop.
class OpenPriceObservation extends Equatable {
  final int id;
  final String productCode;
  final String? productName;
  final String? brands;

  /// Package size as Open Food Facts lists it ("500 g", "100ml").
  final String? productQuantityText;

  /// The price paid, in cents.
  final int priceCents;

  /// The regular price when [priceCents] was a promotion, in cents.
  final int? priceWithoutDiscountCents;

  /// `UNIT`, `KILOGRAM`, `LITER` or null (per unit).
  final String? pricePer;

  /// Day the price was seen in the shop; falls back to when it was
  /// reported, since some reports carry no date.
  final DateTime date;
  final String? locationName;
  final String? locationBrand;
  final String? locationCity;
  final String? locationCountryCode;

  const OpenPriceObservation({
    required this.id,
    required this.productCode,
    required this.productName,
    required this.brands,
    required this.productQuantityText,
    required this.priceCents,
    required this.priceWithoutDiscountCents,
    required this.pricePer,
    required this.date,
    required this.locationName,
    required this.locationBrand,
    required this.locationCity,
    required this.locationCountryCode,
  });

  /// The shelf price to plan with: the regular price for a promotion
  /// whose regular price is known, otherwise the price paid.
  int get regularPriceCents => priceWithoutDiscountCents ?? priceCents;

  bool get isPerUnit => pricePer == null || pricePer == 'UNIT';

  @override
  List<Object?> get props => [
    id,
    productCode,
    productName,
    brands,
    productQuantityText,
    priceCents,
    priceWithoutDiscountCents,
    pricePer,
    date,
    locationName,
    locationBrand,
    locationCity,
    locationCountryCode,
  ];
}

/// Reads community-reported shop prices from Open Prices
/// (prices.openfoodfacts.org, data under the ODbL). Read-only, no account.
///
/// Open Prices has no filter on the shop's brand, so the query narrows to
/// German shops whose OSM name contains "edeka" and the response is then
/// filtered again on name or brand.
class OpenPricesDataSource {
  static const host = 'prices.openfoodfacts.org';
  static const path = '/api/v1/prices';
  static const _timeout = Duration(seconds: 15);

  final http.Client _client;

  OpenPricesDataSource(this._client);

  static Uri edekaPricesUri(String barcode, {int size = 20}) =>
      Uri.https(host, path, {
        'product_code': barcode,
        'location__osm_name__like': 'edeka',
        'location__osm_address_country_code': 'DE',
        'order_by': '-date',
        'size': '$size',
      });

  /// Edeka prices in Germany for [barcode], newest first.
  Future<List<OpenPriceObservation>> edekaPrices(String barcode) async {
    final http.Response response;
    try {
      response = await _client
          .get(
            edekaPricesUri(barcode),
            headers: const {'Accept': 'application/json'},
          )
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
    return onlyEdeka(parseResponse(utf8.decode(response.bodyBytes)));
  }

  /// Keeps EUR prices from German Edeka shops, newest first.
  static List<OpenPriceObservation> onlyEdeka(
    Iterable<OpenPriceObservation> observations,
  ) {
    bool isEdeka(String? s) => s != null && s.toLowerCase().contains('edeka');
    return observations
        .where(
          (o) =>
              (isEdeka(o.locationBrand) || isEdeka(o.locationName)) &&
              (o.locationCountryCode == null || o.locationCountryCode == 'DE'),
        )
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));
  }

  /// Parses a `/api/v1/prices` page. Items that lack a price, code or
  /// date, or are in another currency, are skipped; a body that is not a
  /// page at all raises [StorePriceFormatException]. Public for tests.
  static List<OpenPriceObservation> parseResponse(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } on FormatException catch (e) {
      throw StorePriceFormatException('body', 'not JSON (${e.message})');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const StorePriceFormatException('body', 'expected an object');
    }
    final items = decoded['items'];
    if (items is! List) {
      throw const StorePriceFormatException('items', 'missing or not a list');
    }
    return [for (final item in items) ?_parseItem(item)];
  }

  static OpenPriceObservation? _parseItem(Object? item) {
    if (item is! Map<String, dynamic>) return null;
    final id = item['id'];
    final code = item['product_code'];
    final price = item['price'];
    if (id is! int || code is! String || code.isEmpty || price is! num) {
      return null;
    }
    if (price < 0) return null;
    final currency = item['currency'];
    if (currency != null && currency != 'EUR') return null;
    final date =
        _date(item['date']) ?? _date(item['created']) ?? _date(item['updated']);
    if (date == null) return null;
    final without = item['price_without_discount'];
    final product = item['product'];
    final location = item['location'];
    final p = product is Map<String, dynamic> ? product : const {};
    final l = location is Map<String, dynamic> ? location : const {};
    return OpenPriceObservation(
      id: id,
      productCode: code,
      productName: _string(p['product_name']) ?? _string(item['product_name']),
      brands: _string(p['brands']),
      productQuantityText: _string(p['quantity']),
      priceCents: (price * 100).round(),
      priceWithoutDiscountCents:
          item['price_is_discounted'] == true && without is num && without > 0
          ? (without * 100).round()
          : null,
      pricePer: _string(item['price_per']),
      date: date,
      locationName: _string(l['osm_name']),
      locationBrand: _string(l['osm_brand']),
      locationCity: _string(l['osm_address_city']),
      locationCountryCode: _string(l['osm_address_country_code']),
    );
  }

  static String? _string(Object? v) {
    if (v is! String) return null;
    final t = v.trim();
    return t.isEmpty ? null : t;
  }

  static DateTime? _date(Object? v) =>
      v is String ? DateTime.tryParse(v) : null;
}
