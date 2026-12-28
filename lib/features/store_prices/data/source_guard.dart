import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:opennutritracker/features/store_prices/data/data_source/broken_response_log.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/package_size.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';
import 'package:opennutritracker/features/store_prices/domain/store_price_provider.dart';

// Pure Dart (no Flutter imports): tool/price_watchdog.dart runs this too.

enum SourceErrorKind { unreachable, http, format, implausible }

/// Outcome of reading one price source.
///
/// "Stale" is not a case here: falling back to the last known price is the
/// repository's job ([StorePriceQuote.refreshFailed]).
sealed class SourceResult<T> {
  const SourceResult();
}

final class SourceOk<T> extends SourceResult<T> {
  final T value;

  /// Implausible prices that were dropped from [value].
  final List<String> warnings;

  const SourceOk(this.value, {this.warnings = const []});
}

final class SourceBroken<T> extends SourceResult<T> {
  final SourceErrorKind kind;
  final String detail;
  final int? statusCode;

  const SourceBroken(this.kind, this.detail, {this.statusCode});

  /// The same failure as the [StorePriceException] providers throw.
  StorePriceException toException() => switch (kind) {
    SourceErrorKind.unreachable || SourceErrorKind.http =>
      StorePriceNetworkException(detail, statusCode: statusCode),
    SourceErrorKind.format => StorePriceFormatException('response', detail),
    SourceErrorKind.implausible => StorePriceFormatException('prices', detail),
  };
}

/// The checks every price source goes through: transport and format
/// failures become a typed [SourceBroken], and a price outside the
/// plausible range is dropped (shown as "no price") instead of shown wrong.
/// When most prices of a response are implausible, the whole response is
/// treated as broken. Broken responses go to [log] for later inspection.
class SourceGuard {
  static const minPackageCents = 5;
  static const maxPackageCents = 5000;
  static const minCentsPerKg = 5;
  static const maxCentsPerKg = 100000;

  final BrokenResponseLog? log;

  const SourceGuard({this.log});

  /// GETs [uri] as JSON text. Every failure is a [StorePriceException]:
  /// callers only catch those, and an escaping [FormatException] once left
  /// the price refresh spinning forever.
  static Future<String> fetchText(http.Client client, Uri uri) async {
    final http.Response response;
    try {
      response = await client
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 15));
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
      throw StorePriceFormatException('body', 'not UTF-8 (${e.message})');
    }
  }

  Future<SourceResult<List<StoreProductEntity>>> run(
    String source, {
    required Future<String> Function() fetch,
    required List<StoreProductEntity> Function(String raw) parse,
  }) async {
    final String raw;
    try {
      raw = await fetch();
    } on StorePriceNetworkException catch (e) {
      return _broken(
        source,
        e.statusCode == null
            ? SourceErrorKind.unreachable
            : SourceErrorKind.http,
        e.message,
        statusCode: e.statusCode,
      );
    } on StorePriceFormatException catch (e) {
      return _broken(source, SourceErrorKind.format, e.message);
    } on TimeoutException {
      return _broken(source, SourceErrorKind.unreachable, 'Request timed out');
    }

    final List<StoreProductEntity> products;
    try {
      products = parse(raw);
    } on StorePriceFormatException catch (e) {
      return _broken(source, SourceErrorKind.format, e.message, raw: raw);
    } on FormatException catch (e) {
      return _broken(source, SourceErrorKind.format, e.message, raw: raw);
    }

    final warnings = <String>[];
    final checked = [
      for (final p in products)
        if (p.priceCents == null)
          p
        else if (isPlausible(p))
          p
        else
          _withoutPrice(p, warnings),
    ];
    final priced = products.where((p) => p.priceCents != null).length;
    if (priced > 0 && warnings.length * 2 > priced) {
      return _broken(
        source,
        SourceErrorKind.implausible,
        '${warnings.length} of $priced prices implausible: '
        '${warnings.take(3).join('; ')}',
        raw: raw,
      );
    }
    return SourceOk(checked, warnings: warnings);
  }

  /// Package price within [minPackageCents]..[maxPackageCents] and, when
  /// the package size is known by weight or volume, a price per kg/l
  /// within [minCentsPerKg]..[maxCentsPerKg].
  static bool isPlausible(StoreProductEntity p) {
    final cents = p.priceCents;
    if (cents == null) return true;
    if (cents < minPackageCents || cents > maxPackageCents) return false;
    final size = p.packageSize;
    if (size == null || size.dimension == QuantityDimension.piece) return true;
    final perKg = cents * 1000 / size.baseAmount;
    return perKg >= minCentsPerKg && perKg <= maxCentsPerKg;
  }

  static StoreProductEntity _withoutPrice(
    StoreProductEntity p,
    List<String> warnings,
  ) {
    warnings.add('"${p.name}": ${p.priceCents} cents');
    return StoreProductEntity(
      store: p.store,
      productId: p.productId,
      name: p.name,
      brand: p.brand,
      sellingSizeText: p.sellingSizeText,
      priceCents: null,
      comparisonPriceText: null,
      comparisonPriceCents: null,
      availability: p.availability,
      availableFrom: p.availableFrom,
      fetchedAt: p.fetchedAt,
    );
  }

  Future<SourceBroken<List<StoreProductEntity>>> _broken(
    String source,
    SourceErrorKind kind,
    String detail, {
    int? statusCode,
    String? raw,
  }) async {
    await log?.record(source, kind, detail, raw);
    return SourceBroken(kind, detail, statusCode: statusCode);
  }
}
