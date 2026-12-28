// Health check for the unofficial supermarket price endpoints the app
// reads, run by .github/workflows/price-watchdog.yml every six hours. It
// uses the app's own Aldi Süd provider and SourceGuard, so it fails on
// exactly what would break prices in the app.
//
//   dart run tool/price_watchdog.dart
//
// Exit code 0 when every query passes, 1 otherwise. A Markdown report goes
// to stdout, to $GITHUB_STEP_SUMMARY and to $PRICE_WATCHDOG_REPORT when set
// (the workflow posts the latter as the issue body).
//
// Overrides, to exercise the failure path:
//   PRICE_WATCHDOG_ALDI_URL   product-search URL
//   PRICE_WATCHDOG_QUERIES    comma-separated test queries
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:opennutritracker/features/store_prices/data/data_source/aldi_sued_price_provider.dart';
import 'package:opennutritracker/features/store_prices/data/source_guard.dart';
import 'package:opennutritracker/features/store_prices/domain/entity/store_product_entity.dart';

const _defaultQueries = ['haferflocken', 'milch', 'bananen'];

class _Check {
  final String query;
  final String? error;
  final List<String> warnings;
  final String details;

  const _Check(
    this.query, {
    this.error,
    this.warnings = const [],
    this.details = '',
  });

  bool get ok => error == null;
}

Future<void> main() async {
  final env = Platform.environment;
  final url = env['PRICE_WATCHDOG_ALDI_URL'];
  final queries = (env['PRICE_WATCHDOG_QUERIES'] ?? _defaultQueries.join(','))
      .split(',')
      .map((q) => q.trim())
      .where((q) => q.isNotEmpty);

  final client = http.Client();
  final provider = AldiSuedPriceProvider(
    client,
    endpoint: url == null ? null : Uri.parse(url),
  );
  final checks = [for (final q in queries) await _check(provider, q)];
  client.close();

  final report = _render(checks);
  stdout.writeln(report);
  for (final name in ['GITHUB_STEP_SUMMARY', 'PRICE_WATCHDOG_REPORT']) {
    final path = env[name];
    if (path != null && path.isNotEmpty) {
      File(path).writeAsStringSync('$report\n', mode: FileMode.append);
    }
  }
  final failed = checks.where((c) => !c.ok);
  for (final c in failed) {
    stderr.writeln("::error::Aldi Süd '${c.query}': ${c.error}");
  }
  exit(failed.isEmpty ? 0 : 1);
}

/// One retry after a network error or 5xx, so a single blip sends no alarm.
Future<_Check> _check(AldiSuedPriceProvider provider, String query) async {
  var result = await provider.searchResult(query, limit: 12);
  if (result case SourceBroken(:final kind, :final statusCode)
      when kind == SourceErrorKind.unreachable ||
          (statusCode != null && statusCode >= 500)) {
    await Future<void>.delayed(const Duration(seconds: 5));
    result = await provider.searchResult(query, limit: 12);
  }
  switch (result) {
    case SourceBroken(:final kind, :final detail, :final statusCode):
      final blocked = statusCode == 403
          ? ' (blocked - possibly bot protection against this IP)'
          : '';
      return _Check(query, error: '${kind.name}: $detail$blocked');
    case SourceOk(:final value, :final warnings):
      if (value.isEmpty) return _Check(query, error: 'no results');
      final sample = value.firstWhere(
        (p) => p.priceCents != null,
        orElse: () => value.first,
      );
      return _Check(
        query,
        warnings: warnings,
        details: '${value.length} Treffer / hits, z. B. ${_describe(sample)}',
      );
  }
}

String _describe(StoreProductEntity p) {
  final cents = p.priceCents;
  if (cents == null) return p.name;
  final euros = '${cents ~/ 100},${(cents % 100).toString().padLeft(2, '0')}';
  return '${p.name} - $euros €';
}

String _render(List<_Check> checks) {
  final failed = checks.any((c) => !c.ok);
  final lines = <String>[
    if (failed) ...[
      '## ❌ Preisquelle ausgefallen / Price source down',
      '',
      '**DE:** Die App kann gerade keine (verlässlichen) Preise laden. '
          'Der Rest der App funktioniert weiter; nur die Preisanzeige fehlt '
          'oder ist veraltet. Wahrscheinlich hat der Händler seine '
          'inoffizielle Schnittstelle geändert oder blockiert sie.',
      '',
      '**EN:** The app currently cannot load (reliable) prices. '
          'Everything else keeps working; only prices are missing or stale. '
          'Most likely the retailer changed or blocked its unofficial API.',
    ] else
      '## ✅ Preisquellen OK / Price sources OK',
    '',
    '| Quelle / Source | Suche / Query | Ergebnis / Result | Details |',
    '| --- | --- | --- | --- |',
    for (final c in checks)
      '| Aldi Süd | `${c.query}` | ${c.ok ? '✅ OK' : '❌ FEHLER / FAIL'} '
          '| ${(c.error ?? c.details).replaceAll('|', '/')} |',
  ];
  final warnings = [
    for (final c in checks)
      for (final w in c.warnings) '- Aldi Süd `${c.query}`: $w',
  ];
  if (warnings.isNotEmpty) {
    lines.addAll([
      '',
      '<details><summary>Warnungen / warnings</summary>',
      '',
      ...warnings,
      '',
      '</details>',
    ]);
  }
  lines.addAll([
    '',
    '_Edeka: Preise aus Kassenbons und Open Prices, nicht überwacht / '
        'prices from receipts and Open Prices, not monitored._',
    '',
  ]);
  return lines.join('\n');
}
