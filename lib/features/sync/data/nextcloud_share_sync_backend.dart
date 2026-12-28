import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:equatable/equatable.dart';
import 'package:http/http.dart' as http;
import 'package:opennutritracker/features/sync/domain/sync_backend.dart';
import 'package:xml/xml.dart';

/// Where a Nextcloud public share lives, parsed from its link.
class NextcloudShareConfig extends Equatable {
  /// Server root including any sub-path Nextcloud is installed under,
  /// e.g. `https://cloud.example.org` or `https://example.org/nextcloud`.
  final Uri serverRoot;
  final String token;

  /// Share password, if the share has one.
  final String? password;

  const NextcloudShareConfig({
    required this.serverRoot,
    required this.token,
    this.password,
  });

  static final _tokenPattern = RegExp(r'^[A-Za-z0-9]+$');

  /// Parses `https://host[/sub]/s/<token>` (also with `/index.php/s/` and
  /// a trailing slash or `/download`). Returns null for anything else.
  /// Only https links are accepted: the token is the credential.
  static NextcloudShareConfig? tryParse(String link, {String? password}) {
    final uri = Uri.tryParse(link.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final s = segments.lastIndexOf('s');
    if (s < 0 || s + 1 >= segments.length) return null;
    final token = segments[s + 1];
    if (!_tokenPattern.hasMatch(token)) return null;
    final rest = segments.sublist(s + 2);
    if (rest.isNotEmpty && !(rest.length == 1 && rest.single == 'download')) {
      return null;
    }
    var root = segments.sublist(0, s);
    if (root.isNotEmpty && root.last == 'index.php') {
      root = root.sublist(0, root.length - 1);
    }
    return NextcloudShareConfig(
      serverRoot: Uri(
        scheme: 'https',
        host: uri.host,
        port: uri.hasPort ? uri.port : null,
        pathSegments: root,
      ),
      token: token,
      password: password == null || password.isEmpty ? null : password,
    );
  }

  /// WebDAV root of the share: `<server>/public.php/webdav/`.
  Uri get webDavRoot => serverRoot.replace(
    pathSegments: [...serverRoot.pathSegments, 'public.php', 'webdav', ''],
  );

  /// Basic auth: user = share token, password = share password or empty.
  String get authorizationHeader =>
      'Basic ${base64Encode(utf8.encode('$token:${password ?? ''}'))}';

  @override
  List<Object?> get props => [serverRoot, token, password];
}

/// [SyncBackend] on a Nextcloud public share link (folder share with
/// "allow upload and editing"), spoken to over WebDAV at
/// `/public.php/webdav/`. No Nextcloud account is needed on either side:
/// whoever has the link (and password) can read and write.
class NextcloudShareSyncBackend implements SyncBackend {
  static const _timeout = Duration(seconds: 20);

  /// Far above any real document; a bigger response is not read into
  /// memory.
  static const maxResponseBytes = 5 * 1024 * 1024;

  final NextcloudShareConfig config;
  final http.Client _client;

  NextcloudShareSyncBackend(this.config, this._client);

  /// URL of [path] (relative, `/`-separated) inside the share.
  Uri uriFor(String path, {bool folder = false}) {
    final parts = path.split('/').where((p) => p.isNotEmpty).toList();
    for (final p in parts) {
      if (p == '.' || p == '..') {
        throw ArgumentError.value(path, 'path', 'must not contain . or ..');
      }
    }
    final root = config.webDavRoot.pathSegments.where((p) => p.isNotEmpty);
    return config.webDavRoot.replace(
      pathSegments: [...root, ...parts, if (folder) ''],
    );
  }

  Map<String, String> _headers([Map<String, String> extra = const {}]) => {
    'Authorization': config.authorizationHeader,
    // Nextcloud refuses some public WebDAV requests without this header.
    'X-Requested-With': 'XMLHttpRequest',
    ...extra,
  };

  Future<http.Response> _send(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    String? body,
  }) async {
    final request = http.Request(method, uri)
      ..headers.addAll(_headers(headers));
    if (body != null) request.bodyBytes = utf8.encode(body);
    try {
      final streamed = await _client.send(request).timeout(_timeout);
      final body = BytesBuilder(copy: false);
      await for (final chunk in streamed.stream.timeout(_timeout)) {
        body.add(chunk);
        if (body.length > maxResponseBytes) {
          throw const SyncFormatException('response too large');
        }
      }
      return http.Response.bytes(
        body.takeBytes(),
        streamed.statusCode,
        headers: streamed.headers,
      );
    } on TimeoutException {
      throw const SyncNetworkException('Request timed out');
    } on SyncException {
      rethrow;
    } catch (e) {
      throw SyncNetworkException(e.toString());
    }
  }

  Never _fail(http.Response response, String path) {
    final code = response.statusCode;
    if (code == 412) throw SyncConflictException(path);
    if (code == 401 || code == 403) throw SyncAuthException(code);
    throw SyncNetworkException('HTTP $code', statusCode: code);
  }

  static const _propfindBody =
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<d:propfind xmlns:d="DAV:"><d:prop>'
      '<d:getetag/><d:getlastmodified/><d:resourcetype/>'
      '</d:prop></d:propfind>';

  @override
  Future<List<SyncEntry>> list(String folder) async {
    final uri = uriFor(folder, folder: true);
    final response = await _send(
      'PROPFIND',
      uri,
      headers: const {'Depth': '1', 'Content-Type': 'application/xml'},
      body: _propfindBody,
    );
    if (response.statusCode == 404) return const [];
    if (response.statusCode != 207) _fail(response, folder);
    final prefix = config.webDavRoot.path;
    return [
      for (final entry in parseMultiStatus(utf8.decode(response.bodyBytes)))
        if (!entry.isCollection)
          SyncEntry(path: _relative(entry.href, prefix), etag: entry.etag),
    ]..sort((a, b) => a.path.compareTo(b.path));
  }

  static String _relative(String href, String prefix) {
    final path = Uri.decodeFull(Uri.parse(href).path);
    final decodedPrefix = Uri.decodeFull(prefix);
    return path.startsWith(decodedPrefix)
        ? path.substring(decodedPrefix.length)
        : path;
  }

  @override
  Future<SyncDocument?> get(String path) async {
    final response = await _send(
      'GET',
      uriFor(path),
      headers: const {'Accept': 'application/json'},
    );
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) _fail(response, path);
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException catch (e) {
      throw SyncFormatException('$path is not JSON (${e.message})');
    }
    if (decoded is! Map<String, dynamic>) {
      throw SyncFormatException('$path is not a JSON object');
    }
    return SyncDocument(path: path, json: decoded, etag: _etagOf(response));
  }

  @override
  Future<String?> put(
    String path,
    Map<String, dynamic> json, {
    String? ifMatch,
    bool createOnly = false,
  }) async {
    final response = await _send(
      'PUT',
      uriFor(path),
      headers: {
        'Content-Type': 'application/json; charset=utf-8',
        'If-Match': ?ifMatch,
        if (createOnly) 'If-None-Match': '*',
      },
      body: jsonEncode(json),
    );
    if (response.statusCode != 201 && response.statusCode != 204) {
      _fail(response, path);
    }
    return _etagOf(response);
  }

  @override
  Future<void> delete(String path, {String? ifMatch}) async {
    final response = await _send(
      'DELETE',
      uriFor(path),
      headers: {'If-Match': ?ifMatch},
    );
    final code = response.statusCode;
    if (code == 204 || code == 200 || code == 404) return;
    _fail(response, path);
  }

  @override
  Future<void> ensureFolder(String folder) async {
    final parts = folder.split('/').where((p) => p.isNotEmpty).toList();
    for (var i = 1; i <= parts.length; i++) {
      final sub = parts.take(i).join('/');
      final response = await _send('MKCOL', uriFor(sub, folder: true));
      // 405: the folder already exists.
      if (response.statusCode == 201 || response.statusCode == 405) continue;
      _fail(response, sub);
    }
  }

  /// Nextcloud sends the ETag in `ETag` and, for PUT, also `OC-ETag`. A
  /// proxy compressing the response marks it weak (`W/"..."`), which
  /// If-Match would never match; the file's ETag is the quoted part.
  static String? _etagOf(http.Response response) {
    final etag = response.headers['etag'] ?? response.headers['oc-etag'];
    return etag != null && etag.startsWith('W/') ? etag.substring(2) : etag;
  }

  /// Parses a WebDAV 207 multistatus body. Public for tests.
  static List<({String href, String? etag, bool isCollection})>
  parseMultiStatus(String body) {
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(body);
    } on XmlException catch (e) {
      throw SyncFormatException('PROPFIND response is not XML (${e.message})');
    }
    XmlElement? child(XmlElement e, String name) =>
        e.findElements(name, namespace: 'DAV:').firstOrNull;
    return [
      for (final response in doc.findAllElements('response', namespace: 'DAV:'))
        if (child(response, 'href')?.innerText case final href?)
          (
            href: href,
            etag: _okProps(
              response,
            ).map((p) => child(p, 'getetag')?.innerText).nonNulls.firstOrNull,
            isCollection: _okProps(response).any(
              (p) =>
                  child(
                    p,
                    'resourcetype',
                  )?.findElements('collection', namespace: 'DAV:').isNotEmpty ??
                  false,
            ),
          ),
    ];
  }

  /// The `<d:prop>` elements of a response whose status is 200.
  static Iterable<XmlElement> _okProps(XmlElement response) => response
      .findElements('propstat', namespace: 'DAV:')
      .where(
        (ps) =>
            ps
                .findElements('status', namespace: 'DAV:')
                .firstOrNull
                ?.innerText
                .contains(' 200 ') ??
            true,
      )
      .expand((ps) => ps.findElements('prop', namespace: 'DAV:'));
}
