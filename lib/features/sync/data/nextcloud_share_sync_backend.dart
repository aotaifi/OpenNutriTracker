import 'dart:async';
import 'dart:convert';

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
      return await http.Response.fromStream(streamed).timeout(_timeout);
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
          SyncEntry(
            path: _relative(entry.href, prefix),
            etag: entry.etag,
            lastModified: entry.lastModified,
          ),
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

  /// Nextcloud sends the ETag in `ETag` and, for PUT, also `OC-ETag`.
  static String? _etagOf(http.Response response) =>
      response.headers['etag'] ?? response.headers['oc-etag'];

  /// Parses a WebDAV 207 multistatus body. Public for tests.
  static List<DavEntry> parseMultiStatus(String body) {
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(body);
    } on XmlException catch (e) {
      throw SyncFormatException('PROPFIND response is not XML (${e.message})');
    }
    final entries = <DavEntry>[];
    for (final response in doc.findAllElements('response', namespace: 'DAV:')) {
      final href = response
          .findElements('href', namespace: 'DAV:')
          .firstOrNull
          ?.innerText;
      if (href == null) continue;
      String? etag;
      DateTime? modified;
      var collection = false;
      for (final propstat in response.findElements(
        'propstat',
        namespace: 'DAV:',
      )) {
        final status = propstat
            .findElements('status', namespace: 'DAV:')
            .firstOrNull;
        if (status != null && !status.innerText.contains(' 200 ')) continue;
        final prop = propstat
            .findElements('prop', namespace: 'DAV:')
            .firstOrNull;
        if (prop == null) continue;
        etag ??= prop
            .findElements('getetag', namespace: 'DAV:')
            .firstOrNull
            ?.innerText;
        final lm = prop
            .findElements('getlastmodified', namespace: 'DAV:')
            .firstOrNull
            ?.innerText;
        if (lm != null) modified ??= _parseHttpDate(lm);
        final type = prop
            .findElements('resourcetype', namespace: 'DAV:')
            .firstOrNull;
        if (type != null &&
            type.findElements('collection', namespace: 'DAV:').isNotEmpty) {
          collection = true;
        }
      }
      entries.add(
        DavEntry(
          href: href,
          etag: etag,
          lastModified: modified,
          isCollection: collection,
        ),
      );
    }
    return entries;
  }

  static DateTime? _parseHttpDate(String s) {
    try {
      return HttpDateParser.parse(s.trim());
    } on FormatException {
      return null;
    }
  }
}

/// One `<d:response>` of a PROPFIND.
class DavEntry extends Equatable {
  final String href;
  final String? etag;
  final DateTime? lastModified;
  final bool isCollection;

  const DavEntry({
    required this.href,
    required this.etag,
    required this.lastModified,
    required this.isCollection,
  });

  @override
  List<Object?> get props => [href, etag, lastModified, isCollection];
}

/// RFC 1123 dates as WebDAV servers send them
/// ("Sun, 28 Dec 2026 12:00:00 GMT"). `dart:io`'s HttpDate is avoided so
/// the parser also works where dart:io is unavailable.
abstract final class HttpDateParser {
  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  static final _pattern = RegExp(
    r'^\w{3}, (\d{1,2}) (\w{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT$',
  );

  static DateTime parse(String s) {
    final m = _pattern.firstMatch(s);
    final month = m == null ? -1 : _months.indexOf(m.group(2)!);
    if (m == null || month < 0) throw FormatException('Bad HTTP date', s);
    return DateTime.utc(
      int.parse(m.group(3)!),
      month + 1,
      int.parse(m.group(1)!),
      int.parse(m.group(4)!),
      int.parse(m.group(5)!),
      int.parse(m.group(6)!),
    );
  }
}
