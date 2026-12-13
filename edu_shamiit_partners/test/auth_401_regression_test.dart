import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_partners/platform/platform_providers.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_login_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHttpOverrides extends HttpOverrides {
  static final List<String> recordedPaths = [];

  @override
  HttpClient createHttpClient(SecurityContext? context) => _FakeHttpClient();
}

class _FakeHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _FakeHttpClientRequest(url);

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientRequest implements HttpClientRequest {
  _FakeHttpClientRequest(this.uri);
  @override
  final Uri uri;
  final _headers = _FakeHttpHeaders();

  @override
  HttpHeaders get headers => _headers;

  @override
  Encoding encoding = utf8;

  @override
  void add(List<int> data) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {}

  @override
  Future<HttpClientResponse> close() async {
    final p = uri.path;
    _FakeHttpOverrides.recordedPaths.add(p);
    if (p.endsWith('/platform/auth/login') || p.endsWith('/platform/auth/logout')) {
      return _FakeHttpClientResponse(
        utf8.encode(jsonEncode({'success': false, 'detail': 'Invalid platform credentials'})),
        statusCode: 401,
      );
    }
    return _FakeHttpClientResponse(utf8.encode(jsonEncode({'success': true, 'data': {}})));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpClientResponse extends Stream<List<int>> implements HttpClientResponse {
  _FakeHttpClientResponse(this._bytes, {this.statusCode = 200});
  final List<int> _bytes;
  final _headers = _FakeHttpHeaders();

  @override
  final int statusCode;

  @override
  int get contentLength => _bytes.length;

  @override
  HttpHeaders get headers => _headers;

  @override
  bool get isRedirect => false;

  @override
  bool get persistentConnection => false;

  @override
  String get reasonPhrase => statusCode == 200 ? 'OK' : 'Unauthorized';

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      Stream<List<int>>.fromIterable([_bytes]).listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> _map = {};

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) =>
      _map.putIfAbsent(name.toLowerCase(), () => []).add(value.toString());

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) =>
      _map[name.toLowerCase()] = [value.toString()];

  @override
  String? value(String name) => _map[name.toLowerCase()]?.firstOrNull;

  @override
  List<String>? operator [](String name) => _map[name.toLowerCase()];

  @override
  void forEach(void Function(String name, List<String> values) action) =>
      _map.forEach(action);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    HttpOverrides.global = _FakeHttpOverrides();
  });

  test('Invalid credentials 401 surfaces server detail and never calls /logout', () async {
    SharedPreferences.setMockInitialValues({});
    _FakeHttpOverrides.recordedPaths.clear();
    int unauthorizedCalls = 0;

    final container = ProviderContainer();
    addTearDown(() {
      ApiService().onUnauthorized = null;
      container.dispose();
    });

    ApiService().onUnauthorized = () {
      unauthorizedCalls++;
      container.read(platformAuthProvider.notifier).logout(notifyServer: false);
    };

    final ok = await container
        .read(platformAuthProvider.notifier)
        .login('shamiitltd@gmail.com', 'wrong-password');

    expect(ok, isFalse);
    expect(container.read(platformAuthProvider).error, contains('Invalid platform credentials'));
    expect(unauthorizedCalls, equals(0));
    expect(
      _FakeHttpOverrides.recordedPaths.where((p) => p.contains('/logout')),
      isEmpty,
    );

    await container.read(platformAuthProvider.notifier).logout();
    expect(
      _FakeHttpOverrides.recordedPaths.where((p) => p.contains('/logout')),
      isEmpty,
    );
  });

  testWidgets('PlatformLoginScreen exposes logo, Forgot Password, and Email OTP login tab', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: PlatformLoginScreen()),
      ),
    );
    await tester.pump();
    expect(find.byType(BrandLogoBadge), findsOneWidget);
    expect(find.text('Forgot Password?'), findsOneWidget);
    expect(find.text('Password Login'), findsOneWidget);
    expect(find.text('Email OTP Login'), findsOneWidget);

    await tester.tap(find.text('Email OTP Login'));
    await tester.pump();
    expect(find.text('Send OTP to Email'), findsOneWidget);
  });
}
