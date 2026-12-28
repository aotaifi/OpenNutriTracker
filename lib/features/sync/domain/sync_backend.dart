import 'package:equatable/equatable.dart';

/// One stored JSON document as listed by a [SyncBackend].
class SyncEntry extends Equatable {
  /// Path relative to the backend root, e.g. `recipes/abc.json`.
  final String path;

  /// Opaque version tag; changes whenever the document changes.
  final String? etag;
  final DateTime? lastModified;

  const SyncEntry({required this.path, this.etag, this.lastModified});

  @override
  List<Object?> get props => [path, etag, lastModified];
}

/// A document's content together with the version it was read at.
class SyncDocument extends Equatable {
  final String path;
  final Map<String, dynamic> json;

  /// Pass back as `ifMatch` to [SyncBackend.put] / [SyncBackend.delete]
  /// so a concurrent change by the other user is detected, not overwritten.
  final String? etag;

  const SyncDocument({required this.path, required this.json, this.etag});

  @override
  List<Object?> get props => [path, json, etag];
}

/// Shared storage for JSON documents (recipes, week plans) between users.
///
/// Writes are optimistic: callers pass the ETag they last read, and a
/// write fails with [SyncConflictException] when someone else changed the
/// document in between. Resolving the conflict (re-read, merge, retry) is
/// up to the caller.
abstract interface class SyncBackend {
  /// Documents directly inside [folder] (relative, e.g. `recipes`). An
  /// absent folder lists as empty.
  Future<List<SyncEntry>> list(String folder);

  /// The document at [path], or null when there is none.
  Future<SyncDocument?> get(String path);

  /// Writes [json] to [path] and returns the new ETag (null if the server
  /// did not report one).
  ///
  /// With [ifMatch] the write only succeeds if the stored version still
  /// has that ETag; with [createOnly] only if nothing is stored yet.
  /// Otherwise throws [SyncConflictException].
  Future<String?> put(
    String path,
    Map<String, dynamic> json, {
    String? ifMatch,
    bool createOnly = false,
  });

  /// Deletes [path]; deleting a missing document succeeds. With [ifMatch]
  /// a changed document is not deleted ([SyncConflictException]).
  Future<void> delete(String path, {String? ifMatch});

  /// Creates [folder] if it does not exist yet.
  Future<void> ensureFolder(String folder);
}

/// Every failure a [SyncBackend] reports.
sealed class SyncException implements Exception {
  final String message;
  const SyncException(this.message);

  @override
  String toString() => '$runtimeType: $message';
}

/// The stored document changed since it was read (HTTP 412).
class SyncConflictException extends SyncException {
  final String path;
  const SyncConflictException(this.path)
    : super('Document changed on the server');
}

/// The share link or its password is wrong, or the share was revoked or
/// is read-only.
class SyncAuthException extends SyncException {
  final int statusCode;
  const SyncAuthException(this.statusCode) : super('Access denied');
}

/// Offline, timeout or an unexpected HTTP status.
class SyncNetworkException extends SyncException {
  final int? statusCode;
  const SyncNetworkException(super.message, {this.statusCode});
}

/// A stored document is not in a format this build understands.
class SyncFormatException extends SyncException {
  const SyncFormatException(super.message);
}
