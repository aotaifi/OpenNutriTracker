import 'dart:convert';

import 'package:hive_ce/hive.dart';
import 'package:opennutritracker/features/store_prices/data/source_guard.dart';

/// The last few broken responses per source, kept on the device only, to
/// see what a retailer changed.
class BrokenResponseLog {
  static const maxEntriesPerSource = 5;
  static const maxRawChars = 20000;

  final Box<String> _box;
  final DateTime Function() _now;

  BrokenResponseLog(this._box, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  /// Newest first.
  List<Map<String, dynamic>> entries(String source) {
    final stored = _box.get(source);
    if (stored == null) return const [];
    return (jsonDecode(stored) as List).cast<Map<String, dynamic>>();
  }

  Future<void> record(
    String source,
    SourceErrorKind kind,
    String detail,
    String? raw,
  ) {
    final entry = {
      'at': _now().toIso8601String(),
      'kind': kind.name,
      'detail': detail,
      if (raw != null)
        'raw': raw.length > maxRawChars ? raw.substring(0, maxRawChars) : raw,
    };
    final next = [entry, ...entries(source)].take(maxEntriesPerSource);
    return _box.put(source, jsonEncode(next.toList()));
  }
}
