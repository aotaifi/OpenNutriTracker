import 'dart:convert';

import 'package:opennutritracker/features/sync/domain/sync_backend.dart';

/// In-memory [SyncBackend] with ETags, for tests.
class FakeSyncBackend implements SyncBackend {
  final docs = <String, ({Map<String, dynamic> json, String etag})>{};
  final gets = <String>[];
  final puts = <String>[];
  var _version = 0;

  /// Runs before each put is checked, e.g. to simulate the other phone
  /// writing at the same moment.
  void Function(String path)? beforePut;

  /// Stores [json] as if the other phone wrote it.
  String seed(String path, Map<String, dynamic> json) {
    final etag = '"e${++_version}"';
    // Deep copy, as a real server would hand back fresh objects.
    docs[path] = (json: _copy(json), etag: etag);
    return etag;
  }

  static Map<String, dynamic> _copy(Map<String, dynamic> json) =>
      jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

  @override
  Future<List<SyncEntry>> list(String folder) async => [
    for (final e in docs.entries)
      if (e.key.startsWith('$folder/') &&
          !e.key.substring(folder.length + 1).contains('/'))
        SyncEntry(path: e.key, etag: e.value.etag),
  ];

  @override
  Future<SyncDocument?> get(String path) async {
    gets.add(path);
    final doc = docs[path];
    return doc == null
        ? null
        : SyncDocument(path: path, json: _copy(doc.json), etag: doc.etag);
  }

  @override
  Future<String?> put(
    String path,
    Map<String, dynamic> json, {
    String? ifMatch,
    bool createOnly = false,
  }) async {
    beforePut?.call(path);
    final current = docs[path];
    if ((createOnly && current != null) ||
        (ifMatch != null && current?.etag != ifMatch)) {
      throw SyncConflictException(path);
    }
    puts.add(path);
    return seed(path, json);
  }

  @override
  Future<void> delete(String path, {String? ifMatch}) async =>
      docs.remove(path);

  @override
  Future<void> ensureFolder(String folder) async {}
}
