import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

enum SheetError { auth, network, format }

class SheetException implements Exception {
  final SheetError kind;
  final String message;

  const SheetException(this.kind, this.message);

  @override
  String toString() => 'SheetException(${kind.name}): $message';
}

/// Talks to the Google Apps Script web app behind the private sheet
/// (`tools/google_sheet/Code.gs`). Every call is a POST carrying the
/// token; the script answers `{ok: true, ...}` or `{ok: false, error}`.
class SheetClient {
  static const _timeout = Duration(seconds: 30);
  static const _maxResponseBytes = 5 * 1024 * 1024;
  static const _redirects = {301, 302, 303, 307, 308};

  final Uri url;
  final String token;
  final http.Client _client;

  SheetClient(this.url, this.token, this._client);

  /// Only https: the token travels in the body.
  static Uri? parseUrl(String text) {
    final uri = Uri.tryParse(text.trim());
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty
        ? uri
        : null;
  }

  Future<Map<String, dynamic>> call(
    String action, [
    Map<String, dynamic> body = const {},
  ]) async {
    final http.Response response;
    try {
      response = await _post(
        jsonEncode({...body, 'token': token, 'action': action}),
      ).timeout(_timeout);
    } on TimeoutException {
      throw const SheetException(SheetError.network, 'timeout');
    } on SheetException {
      rethrow;
    } catch (e) {
      throw SheetException(SheetError.network, '$e');
    }
    if (response.statusCode != 200) {
      throw SheetException(SheetError.network, 'HTTP ${response.statusCode}');
    }
    if (response.bodyBytes.length > _maxResponseBytes) {
      throw const SheetException(SheetError.format, 'response too large');
    }
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      // Apps Script answers errors and login pages with HTML.
      throw const SheetException(SheetError.format, 'not JSON');
    }
    if (json is! Map<String, dynamic>) {
      throw const SheetException(SheetError.format, 'not an object');
    }
    if (json['ok'] != true) {
      final error = '${json['error']}';
      throw SheetException(
        error == 'token' ? SheetError.auth : SheetError.format,
        error,
      );
    }
    return json;
  }

  /// Apps Script answers a POST with a redirect to the result, which is
  /// fetched with GET.
  Future<http.Response> _post(String body) async {
    final request = http.Request('POST', url)
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/json'
      ..body = body;
    var response = await http.Response.fromStream(await _client.send(request));
    for (
      var hop = 0;
      hop < 3 && _redirects.contains(response.statusCode);
      hop++
    ) {
      final location = response.headers['location'];
      if (location == null) break;
      response = await _client.get(url.resolve(location));
    }
    return response;
  }
}
