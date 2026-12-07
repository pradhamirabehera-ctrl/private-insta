// Widget tests for the Instagram screens (Connect / Media Import / Embed).
//
// Run with plain `flutter test` — no stub server, no --dart-define:
//   flutter test test/instagram_widget_test.dart
//
// How it works: the screens talk to OUR backend through the `http`
// package, which uses dart:io HttpClient. flutter_test replaces that
// client with a mock returning empty 400s, so these tests install a
// fake HttpClient (via HttpOverrides.runZoned) that answers the
// backend's /instagram/* routes from canned JSON — no sockets, no
// live Meta API, fully deterministic under FakeAsync. Image.network
// in the media grid is served a 1x1 PNG by the same fake.
//
// The fake only implements the HttpClient members the `http` package
// actually touches (openUrl, headers.set, addStream/close, listen,
// statusCode/contentLength/headers/isRedirect/persistentConnection/
// reasonPhrase); everything else falls through to noSuchMethod.
//
// NOT covered here (needs a device/emulator):
// - Tapping "Connect Instagram" (opens the external browser —
//   url_launcher has no plugin in widget tests; the screen catches
//   the failure and shows an error, which is not a real flow test).
// - A successful embed preview (creates a WebViewController, which
//   needs a platform implementation).
// - Tapping "Import as post" (navigates to PostDetailScreen, which
//   makes further API calls).
// - The native share sheet (MethodChannel private_insta/share).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_insta/api.dart';
import 'package:private_insta/features/instagram/instagram_connect_screen.dart';
import 'package:private_insta/features/instagram/instagram_deep_link.dart';
import 'package:private_insta/features/instagram/instagram_embed_screen.dart';
import 'package:private_insta/features/instagram/instagram_media_screen.dart';

// 1x1 transparent PNG, served by the fake for Image.network in the grid.
const String _pngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

// Mutable stub responses, set per test.
Map<String, dynamic> meResponse = {'connected': false};
Map<String, dynamic> mediaResponse = {'data': []};
int embedStatus = 200;
Map<String, dynamic> embedResponse = {
  'html': '<blockquote>mock embed</blockquote>',
  'type': 'rich',
};

// --- Fake dart:io HTTP stack ----------------------------------------------

class _StubHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> _map = {};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _map[name.toLowerCase()] = value is List
        ? value.map((e) => e.toString()).toList()
        : <String>[value.toString()];
  }

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    _map.putIfAbsent(name.toLowerCase(), () => <String>[]).add(value.toString());
  }

  @override
  String? value(String name) => _map[name.toLowerCase()]?.join(', ');

  @override
  List<String>? operator [](String name) => _map[name.toLowerCase()];

  @override
  void forEach(void Function(String name, List<String> values) action) {
    _map.forEach(action);
  }

  @override
  void remove(String name, Object value) {
    _map[name.toLowerCase()]?.remove(value.toString());
  }

  @override
  void removeAll(String name) => _map.remove(name.toLowerCase());

  @override
  void clear() => _map.clear();

  @override
  void noFolding(String name) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubHttpResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _StubHttpResponse(this.statusCode, List<int> bytes,
      {Map<String, String> headers = const {}})
      : _bytes = Uint8List.fromList(bytes),
        _headers = _StubHttpHeaders() {
    headers.forEach(_headers.set);
  }

  final Uint8List _bytes;
  final _StubHttpHeaders _headers;

  @override
  final int statusCode;

  @override
  HttpHeaders get headers => _headers;

  @override
  int get contentLength => _bytes.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.decompressed;

  @override
  List<Cookie> get cookies => <Cookie>[];

  @override
  List<RedirectInfo> get redirects => <RedirectInfo>[];

  @override
  bool get isRedirect => false;

  @override
  bool get persistentConnection => false;

  @override
  String get reasonPhrase => '';

  @override
  X509Certificate? get certificate => null;

  @override
  HttpConnectionInfo? get connectionInfo => null;

  @override
  Future<Socket> detachSocket() =>
      Future<Socket>.error(UnsupportedError('stub response'));

  @override
  StreamSubscription<List<int>> listen(void Function(List<int> event)? onData,
      {Function? onError, void Function()? onDone, bool? cancelOnError}) {
    return Stream<List<int>>.value(_bytes).listen(onData,
        onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubHttpClientRequest implements HttpClientRequest {
  _StubHttpClientRequest(this.method, this.uri);

  @override
  final String method;

  @override
  final Uri uri;

  @override
  bool bufferOutput = true;

  @override
  int contentLength = -1;

  @override
  Encoding encoding = utf8;

  @override
  bool followRedirects = true;

  @override
  final HttpHeaders headers = _StubHttpHeaders();

  @override
  int maxRedirects = 5;

  @override
  bool persistentConnection = true;

  final BytesBuilder _body = BytesBuilder();

  @override
  void add(List<int> data) => _body.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      _body.add(chunk);
    }
  }

  @override
  Future<HttpClientResponse> close() async =>
      _stubResponse(method, uri, _body.takeBytes());

  @override
  void abort([Object? exception, StackTrace? stackTrace]) {}

  @override
  HttpConnectionInfo? get connectionInfo => null;

  @override
  List<Cookie> get cookies => <Cookie>[];

  @override
  Future<HttpClientResponse> get done async => close();

  @override
  Future<void> flush() async {}

  @override
  void write(Object? obj) {
    if (obj != null) add(utf8.encode(obj.toString()));
  }

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) {
    write(objects.join(separator));
  }

  @override
  void writeCharCode(int charCode) => add(<int>[charCode]);

  @override
  void writeln([Object? obj = '']) {
    write(obj);
    write('\n');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;

  @override
  Duration? connectionTimeout;

  @override
  Duration idleTimeout = const Duration(seconds: 15);

  @override
  int? maxConnectionsPerHost;

  @override
  String? userAgent;

  @override
  void close({bool force = false}) {}

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _StubHttpClientRequest(method, url);

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);

  @override
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('PUT', url);

  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => openUrl('DELETE', url);

  @override
  Future<HttpClientRequest> headUrl(Uri url) => openUrl('HEAD', url);

  @override
  Future<HttpClientRequest> patchUrl(Uri url) => openUrl('PATCH', url);

  @override
  Future<HttpClientRequest> open(
          String method, String host, int port, String path) async =>
      _StubHttpClientRequest(method, Uri(host: host, port: port, path: path));

  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      open('GET', host, port, path);

  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      open('POST', host, port, path);

  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      open('PUT', host, port, path);

  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      open('DELETE', host, port, path);

  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      open('HEAD', host, port, path);

  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      open('PATCH', host, port, path);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

HttpClientResponse _stubResponse(
    String method, Uri uri, List<int> bodyBytes) {
  List<int> jsonBody(Object o) => utf8.encode(jsonEncode(o));
  if (uri.path == '/instagram/me') {
    return _StubHttpResponse(200, jsonBody(meResponse),
        headers: {'content-type': 'application/json'});
  }
  if (uri.path == '/instagram/media') {
    return _StubHttpResponse(200, jsonBody(mediaResponse),
        headers: {'content-type': 'application/json'});
  }
  if (uri.path == '/instagram/embed') {
    return _StubHttpResponse(embedStatus, jsonBody(embedResponse),
        headers: {'content-type': 'application/json'});
  }
  if (uri.path == '/img.png') {
    return _StubHttpResponse(200, base64Decode(_pngBase64),
        headers: {'content-type': 'image/png'});
  }
  return _StubHttpResponse(404, jsonBody({'error': 'not found'}),
      headers: {'content-type': 'application/json'});
}

/// Pump the widget built by [build] with the fake HttpClient installed
/// (bypassing flutter_test's mock that returns 400 for every request) and
/// settle. [build] MUST construct the ApiClient inside the zone: the
/// `http` package creates its HttpClient eagerly in IOClient's constructor,
/// so an ApiClient built outside this zone would keep the mock client.
Future<void> pumpWithStubHttp(
    WidgetTester tester, Widget Function() build) async {
  await HttpOverrides.runZoned(
    () async {
      await tester.pumpWidget(MaterialApp(home: build()));
      await tester.pumpAndSettle();
    },
    createHttpClient: (_) => _StubHttpClient(),
  );
}

void main() {
  setUp(() {
    meResponse = {'connected': false};
    mediaResponse = {'data': []};
    embedStatus = 200;
    embedResponse = {
      'html': '<blockquote>mock embed</blockquote>',
      'type': 'rich',
    };
  });
  tearDown(() async {
    await InstagramDeepLink.resetForTest();
  });

  group('InstagramConnectScreen', () {
    testWidgets('not connected: shows status + Connect button',
        (tester) async {
      await pumpWithStubHttp(tester, () => InstagramConnectScreen(api: ApiClient()));
      expect(find.text('Not connected'), findsOneWidget);
      // 'Connect Instagram' appears twice: AppBar title + the button.
      expect(find.widgetWithText(FilledButton, 'Connect Instagram'),
          findsOneWidget);
      expect(find.text('I’ve connected — check status'), findsOneWidget);
      expect(find.text('Open Instagram Profile'), findsNothing);
      expect(find.text('Disconnect'), findsNothing);
      // The Business/Creator limitation must be stated on screen.
      expect(find.textContaining('Business or Creator'), findsOneWidget);
    });

    testWidgets('connected: shows username + profile/disconnect actions',
        (tester) async {
      meResponse = {
        'connected': true,
        'username': 'mockbiz',
        'ig_user_id': '12345',
        'account_type': 'Business',
        'last_synced_at': '2026-12-07T12:00:00.000Z',
        'expires_at': '2027-02-05T12:00:00.000Z',
      };
      await pumpWithStubHttp(tester, () => InstagramConnectScreen(api: ApiClient()));
      expect(find.text('@mockbiz'), findsOneWidget);
      expect(find.text('Business'), findsOneWidget);
      expect(find.text('Last synced'), findsOneWidget);
      expect(find.text('Open Instagram Profile'), findsOneWidget);
      expect(find.text('Disconnect'), findsOneWidget);
      // No connect button when already connected (AppBar title still
      // reads 'Connect Instagram', so scope the check to the button).
      expect(find.widgetWithText(FilledButton, 'Connect Instagram'),
          findsNothing);
    });

    testWidgets('needs-reconnect: offers Reconnect instead of Connect',
        (tester) async {
      meResponse = {'connected': false, 'error': 'token_expired'};
      await pumpWithStubHttp(tester, () => InstagramConnectScreen(api: ApiClient()));
      expect(find.text('Reconnect Instagram'), findsOneWidget);
      expect(find.textContaining('needs attention'), findsOneWidget);
    });

    testWidgets('deep link status=ok refreshes status + shows success',
        (tester) async {
      meResponse = {
        'connected': true,
        'username': 'mockbiz',
        'ig_user_id': '12345',
        'account_type': 'Business',
        'last_synced_at': '2026-12-07T12:00:00.000Z',
        'expires_at': '2027-02-05T12:00:00.000Z',
      };
      InstagramDeepLink.latestLink.value =
          Uri.parse('privateinsta://instagram-connected?status=ok');
      await pumpWithStubHttp(tester, () => InstagramConnectScreen(api: ApiClient()));
      expect(find.text('@mockbiz'), findsOneWidget);
      expect(find.text('Instagram connected as @mockbiz'), findsOneWidget);
      // The link is consumed exactly once.
      expect(InstagramDeepLink.latestLink.value, isNull);
    });

    testWidgets('deep link status=error shows the failure', (tester) async {
      await pumpWithStubHttp(tester, () => InstagramConnectScreen(api: ApiClient()));
      // Deliver the link after the screen is mounted (the normal
      // listener path). NOTE — QA finding: delivering an error link
      // BEFORE the screen mounts (cold start) crashes the screen:
      // _onDeepLink() is called synchronously from initState() and its
      // error branch calls ScaffoldMessenger.of(context), which is
      // illegal before initState completes. The 'ok' branch is safe
      // only because it awaits _loadStatus() first. Sibling fix needed:
      // defer the SnackBar (e.g. WidgetsBinding.addPostFrameCallback)
      // or move the cold-start link handling out of initState.
      InstagramDeepLink.latestLink.value = Uri.parse(
          'privateinsta://instagram-connected?status=error&message=invalid_state');
      await tester.pumpAndSettle();
      expect(find.textContaining('Instagram connection failed'), findsWidgets);
    });
  });

  group('InstagramMediaScreen', () {
    testWidgets('not connected: shows connect prompt', (tester) async {
      await pumpWithStubHttp(tester, () => InstagramMediaScreen(api: ApiClient()));
      expect(find.text('Instagram is not connected.'), findsOneWidget);
      expect(find.text('Connect Instagram'), findsOneWidget);
    });

    testWidgets('connected with no media: shows empty state',
        (tester) async {
      meResponse = {
        'connected': true,
        'username': 'mockbiz',
        'ig_user_id': '12345',
        'account_type': 'Business',
      };
      mediaResponse = {'data': []};
      await pumpWithStubHttp(tester, () => InstagramMediaScreen(api: ApiClient()));
      expect(find.textContaining('No media found on your Instagram account'),
          findsOneWidget);
    });

    testWidgets('connected with media: grid + select shows import action',
        (tester) async {
      meResponse = {
        'connected': true,
        'username': 'mockbiz',
        'ig_user_id': '12345',
        'account_type': 'Business',
      };
      mediaResponse = {
        'data': [
          {
            'id': 'm1',
            'caption': 'first photo',
            'media_type': 'IMAGE',
            'media_url': 'https://cdn.test/img.png',
            'thumbnail_url': '',
            'timestamp': '2026-12-01T10:00:00+0000',
            'permalink': 'https://www.instagram.com/p/ABC1/',
          },
          {
            'id': 'm2',
            'caption': 'a video',
            'media_type': 'VIDEO',
            'media_url': 'https://cdn.test/img.png',
            'thumbnail_url': 'https://cdn.test/img.png',
            'timestamp': '2026-12-02T10:00:00+0000',
            'permalink': 'https://www.instagram.com/reel/ABC2/',
          },
        ],
      };
      await pumpWithStubHttp(tester, () => InstagramMediaScreen(api: ApiClient()));
      expect(find.text('PHOTO'), findsOneWidget);
      expect(find.text('VIDEO'), findsOneWidget);
      expect(find.text('Import as post'), findsNothing);
      await tester.tap(find.text('PHOTO'));
      await tester.pumpAndSettle();
      expect(find.text('Import as post'), findsOneWidget);
      expect(find.text('Share'), findsOneWidget);
      expect(find.text('first photo'), findsOneWidget);
    });
  });

  group('InstagramEmbedScreen', () {
    testWidgets('empty URL: client-side error, no request made',
        (tester) async {
      await pumpWithStubHttp(tester, () => InstagramEmbedScreen(api: ApiClient()));
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      expect(find.text('Paste an Instagram post link first.'), findsOneWidget);
    });

    testWidgets('non-Instagram URL: client-side error', (tester) async {
      await pumpWithStubHttp(tester, () => InstagramEmbedScreen(api: ApiClient()));
      await tester.enterText(
          find.byType(TextField), 'https://example.com/p/abc123/');
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      expect(find.textContaining('doesn’t look like an instagram.com'),
          findsOneWidget);
    });

    testWidgets('valid URL but server rejects: shows server error',
        (tester) async {
      embedStatus = 400;
      embedResponse = {
        'error': 'embed_failed',
        'message': 'The requested media could not be embedded.',
      };
      await pumpWithStubHttp(tester, () => InstagramEmbedScreen(api: ApiClient()));
      await tester.enterText(
          find.byType(TextField), 'https://www.instagram.com/p/MISSING1/');
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      expect(find.text('The requested media could not be embedded.'),
          findsOneWidget);
    });
  });

}
