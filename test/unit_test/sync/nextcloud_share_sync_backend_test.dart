import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opennutritracker/features/sync/data/nextcloud_share_sync_backend.dart';
import 'package:opennutritracker/features/sync/domain/sync_backend.dart';

// Placeholder host and token: no real share is used in tests.
const _link = 'https://cloud.example.org/s/AbC123xyz';

const _propfind207 = '''<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">
 <d:response>
  <d:href>/public.php/webdav/recipes/</d:href>
  <d:propstat><d:prop>
   <d:getetag>"dir1"</d:getetag>
   <d:resourcetype><d:collection/></d:resourcetype>
  </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
 </d:response>
 <d:response>
  <d:href>/public.php/webdav/recipes/r2.json</d:href>
  <d:propstat><d:prop>
   <d:getetag>"e2"</d:getetag>
   <d:getlastmodified>Mon, 28 Dec 2026 12:30:00 GMT</d:getlastmodified>
   <d:resourcetype/>
  </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
 </d:response>
 <d:response>
  <d:href>/public.php/webdav/recipes/Chicken%20Tikka.json</d:href>
  <d:propstat><d:prop>
   <d:getetag>"e1"</d:getetag>
   <d:resourcetype/>
  </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  <d:propstat><d:prop><d:getlastmodified/></d:prop>
   <d:status>HTTP/1.1 404 Not Found</d:status></d:propstat>
 </d:response>
</d:multistatus>''';

void main() {
  group('NextcloudShareConfig', () {
    test('parses a share link', () {
      final c = NextcloudShareConfig.tryParse(_link)!;
      expect(c.token, 'AbC123xyz');
      expect(c.serverRoot.toString(), 'https://cloud.example.org');
      expect(
        c.webDavRoot.toString(),
        'https://cloud.example.org/public.php/webdav/',
      );
      expect(c.password, isNull);
    });

    test('keeps a sub-path install and drops index.php', () {
      final c = NextcloudShareConfig.tryParse(
        'https://example.org/nextcloud/index.php/s/Tok3n/',
        password: 'pw',
      )!;
      expect(c.token, 'Tok3n');
      expect(
        c.webDavRoot.toString(),
        'https://example.org/nextcloud/public.php/webdav/',
      );
      expect(
        c.authorizationHeader,
        'Basic ${base64Encode(utf8.encode('Tok3n:pw'))}',
      );
    });

    test('authenticates with the token and an empty password', () {
      final c = NextcloudShareConfig.tryParse(_link, password: '')!;
      expect(
        c.authorizationHeader,
        'Basic ${base64Encode(utf8.encode('AbC123xyz:'))}',
      );
    });

    test('rejects other links', () {
      for (final bad in [
        'http://cloud.example.org/s/AbC123xyz',
        'https://cloud.example.org/f/123',
        'https://cloud.example.org/s/',
        'https://cloud.example.org/s/abc/other',
        'https://cloud.example.org/s/ab%2Fc',
        'not a url',
        '',
      ]) {
        expect(NextcloudShareConfig.tryParse(bad), isNull, reason: bad);
      }
      expect(
        NextcloudShareConfig.tryParse('$_link/download')?.token,
        'AbC123xyz',
      );
    });
  });

  group('NextcloudShareSyncBackend', () {
    late List<http.Request> requests;
    late http.Response Function(http.Request) handler;
    late NextcloudShareSyncBackend backend;

    setUp(() {
      requests = [];
      handler = (_) => http.Response('', 500);
      backend = NextcloudShareSyncBackend(
        NextcloudShareConfig.tryParse(_link)!,
        MockClient((request) async {
          requests.add(request);
          return handler(request);
        }),
      );
    });

    test('lists documents with ETags via PROPFIND', () async {
      handler = (_) => http.Response(_propfind207, 207);
      final entries = await backend.list('recipes');
      final r = requests.single;
      expect(r.method, 'PROPFIND');
      expect(
        r.url.toString(),
        'https://cloud.example.org/public.php/webdav/recipes/',
      );
      expect(r.headers['Depth'], '1');
      expect(
        r.headers['Authorization'],
        'Basic ${base64Encode(utf8.encode('AbC123xyz:'))}',
      );
      expect(entries, const [
        SyncEntry(path: 'recipes/Chicken Tikka.json', etag: '"e1"'),
        SyncEntry(path: 'recipes/r2.json', etag: '"e2"'),
      ]);
    });

    test('a missing folder lists as empty', () async {
      handler = (_) => http.Response('', 404);
      expect(await backend.list('weekplans'), isEmpty);
    });

    test('gets a document with its ETag', () async {
      handler = (_) => http.Response(
        '{"a":1}',
        200,
        headers: {'etag': '"v1"', 'content-type': 'application/json'},
      );
      final doc = await backend.get('weekplans/2026-W53.json');
      expect(doc!.json, {'a': 1});
      expect(doc.etag, '"v1"');
      expect(requests.single.method, 'GET');
    });

    test('reads a weak ETag from a compressing proxy as the file\'s', () async {
      handler = (_) => http.Response('{}', 200, headers: {'etag': 'W/"v1"'});
      expect((await backend.get('x.json'))!.etag, '"v1"');
    });

    test('a missing document is null; garbage is a format error', () async {
      handler = (_) => http.Response('', 404);
      expect(await backend.get('x.json'), isNull);
      handler = (_) => http.Response('[1]', 200);
      expect(backend.get('x.json'), throwsA(isA<SyncFormatException>()));
      handler = (_) => http.Response('<html>', 200);
      expect(backend.get('x.json'), throwsA(isA<SyncFormatException>()));
    });

    test('a response too large to be a document is a format error', () {
      handler = (_) => http.Response.bytes(
        Uint8List(NextcloudShareSyncBackend.maxResponseBytes + 1),
        200,
      );
      expect(backend.get('x.json'), throwsA(isA<SyncFormatException>()));
    });

    test('put sends If-Match and returns the new ETag', () async {
      handler = (_) => http.Response('', 204, headers: {'oc-etag': '"v2"'});
      final etag = await backend.put('a.json', {'k': 'ü'}, ifMatch: '"v1"');
      final r = requests.single;
      expect(r.method, 'PUT');
      expect(r.headers['If-Match'], '"v1"');
      expect(r.headers.containsKey('If-None-Match'), isFalse);
      expect(jsonDecode(utf8.decode(r.bodyBytes)), {'k': 'ü'});
      expect(etag, '"v2"');
    });

    test('createOnly sends If-None-Match', () async {
      handler = (_) => http.Response('', 201, headers: {'etag': '"n"'});
      await backend.put('a.json', const {}, createOnly: true);
      expect(requests.single.headers['If-None-Match'], '*');
    });

    test('a changed document is a conflict', () async {
      handler = (_) => http.Response('', 412);
      expect(
        backend.put('a.json', const {}, ifMatch: '"old"'),
        throwsA(isA<SyncConflictException>()),
      );
      expect(
        backend.delete('a.json', ifMatch: '"old"'),
        throwsA(isA<SyncConflictException>()),
      );
    });

    test('a wrong token or read-only share is an auth error', () async {
      handler = (_) => http.Response('', 401);
      expect(backend.list(''), throwsA(isA<SyncAuthException>()));
      handler = (_) => http.Response('', 403);
      expect(
        backend.put('a.json', const {}),
        throwsA(isA<SyncAuthException>()),
      );
    });

    test('a transport failure is a network error', () async {
      backend = NextcloudShareSyncBackend(
        NextcloudShareConfig.tryParse(_link)!,
        MockClient((_) async => throw http.ClientException('offline')),
      );
      expect(backend.get('a.json'), throwsA(isA<SyncNetworkException>()));
    });

    test('deleting a missing document succeeds', () async {
      handler = (_) => http.Response('', 404);
      await backend.delete('gone.json');
      expect(requests.single.method, 'DELETE');
    });

    test('ensureFolder creates each level, tolerating existing ones', () async {
      handler = (r) =>
          http.Response('', r.url.path.endsWith('/a/') ? 405 : 201);
      await backend.ensureFolder('a/b');
      expect(requests.map((r) => (r.method, r.url.path)), [
        ('MKCOL', '/public.php/webdav/a/'),
        ('MKCOL', '/public.php/webdav/a/b/'),
      ]);
    });

    test('refuses paths that escape the share', () {
      expect(() => backend.uriFor('../x.json'), throwsArgumentError);
      expect(
        backend.uriFor('recipes/a b.json').toString(),
        'https://cloud.example.org/public.php/webdav/recipes/a%20b.json',
      );
    });

    test('a PROPFIND body that is not XML is a format error', () {
      expect(
        () => NextcloudShareSyncBackend.parseMultiStatus('nope'),
        throwsA(isA<SyncFormatException>()),
      );
    });
  });
}
