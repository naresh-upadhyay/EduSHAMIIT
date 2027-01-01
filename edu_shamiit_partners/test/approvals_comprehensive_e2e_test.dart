import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_partners/platform/platform_providers.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_approvals_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PartnersCompHttpOverrides extends HttpOverrides {
  static final List<String> calls = [];
  static final Map<String, String> bodies = {};
  static Map<String, dynamic> pendingPayload = {};

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _PartnersCompFakeClient();
}

class _PartnersCompFakeClient implements HttpClient {
  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _PartnersCompFakeReq(method, url);

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);

  @override
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('PUT', url);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _PartnersCompFakeReq implements HttpClientRequest {
  @override
  final String method;
  final Uri url;
  final _PartnersCompHeaders _headers = _PartnersCompHeaders();
  final List<int> _bodyBytes = [];

  _PartnersCompFakeReq(this.method, this.url);

  @override
  Encoding encoding = utf8;

  @override
  HttpHeaders get headers => _headers;

  @override
  void add(List<int> data) => _bodyBytes.addAll(data);

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      _bodyBytes.addAll(chunk);
    }
  }

  @override
  void write(Object? object) {
    if (object != null) _bodyBytes.addAll(utf8.encode(object.toString()));
  }

  @override
  Future<HttpClientResponse> close() async {
    if (url.host != 'localhost' && url.host != '127.0.0.1') {
      return _PartnersCompResp(404, '');
    }
    final key = '$method ${url.path}';
    _PartnersCompHttpOverrides.calls.add(key);
    _PartnersCompHttpOverrides.bodies[key] = utf8.decode(_bodyBytes);
    if (url.path.endsWith('/platform/approvals/pending')) {
      return _PartnersCompResp(
        200,
        jsonEncode(_PartnersCompHttpOverrides.pendingPayload),
      );
    }
    return _PartnersCompResp(200, jsonEncode({'success': true, 'data': []}));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _PartnersCompHeaders implements HttpHeaders {
  final Map<String, List<String>> _map = {};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _map[name.toLowerCase()] = [value.toString()];
  }

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    _map.putIfAbsent(name.toLowerCase(), () => []).add(value.toString());
  }

  @override
  String? value(String name) => _map[name.toLowerCase()]?.firstOrNull;

  @override
  void forEach(void Function(String name, List<String> values) action) {
    _map.forEach(action);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _PartnersCompResp extends Stream<List<int>> implements HttpClientResponse {
  @override
  final int statusCode;
  final List<int> _bytes;
  final _PartnersCompHeaders _headers = _PartnersCompHeaders()
    ..set('content-type', 'application/json; charset=utf-8');

  _PartnersCompResp(this.statusCode, String body) : _bytes = utf8.encode(body);

  @override
  HttpHeaders get headers => _headers;

  @override
  int get contentLength => _bytes.length;

  @override
  bool get isRedirect => false;

  @override
  bool get persistentConnection => false;

  @override
  String get reasonPhrase => 'OK';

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
  }) {
    return Stream<List<int>>.fromIterable([_bytes]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakePartnersAuth extends PlatformAuthNotifier {
  _FakePartnersAuth(PlatformAuthState initial) {
    state = initial;
  }

  @override
  Future<void> restore() async {}
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    HttpOverrides.global = _PartnersCompHttpOverrides();
  });

  setUp(() async {
    AppConfig.configureForTesting(
      useLiveApi: false,
      webSameOrigin: 'http://localhost:9080',
    );
    _PartnersCompHttpOverrides.calls.clear();
    _PartnersCompHttpOverrides.bodies.clear();
    ApiService.isPlatformMode = true;
    SharedPreferences.setMockInitialValues({'platform_auth_token': 'tok-p'});
    await CacheService().init();
  });

  testWidgets(
      'Partner PlatformApprovalsScreen approves institute_onboarding via /platform/institutes/{id}/approve',
      (tester) async {
    _PartnersCompHttpOverrides.pendingPayload = {
      'success': true,
      'data': {
        'total': 2,
        'items': [
          {
            'id': 'inst-new-1',
            'domain': 'institute_onboarding',
            'title': 'Sunrise Public Academy',
            'subtitle': 'CBSE • Lucknow',
            'requester_name': 'Partner Franchise',
            'priority': 'high',
            'created_at': '2027-01-01T08:00:00Z',
          },
          {
            'id': 'xp-app-1',
            'domain': 'xp_appeal',
            'title': 'XP Appeal: Attendance Streak',
            'subtitle': 'Disputed penalty deduction',
            'requester_name': 'Staff Member',
            'priority': 'normal',
            'institute_id': 'inst-1',
            'created_at': '2027-01-01T07:00:00Z',
          },
        ],
      },
    };

    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          platformAuthProvider.overrideWith(
            (_) => _FakePartnersAuth(
              PlatformAuthState(
                isAuthenticated: true,
                isPlatformOwner: true,
                user: {
                  'id': 'u-p-1',
                  'email': 'partner@edu.local',
                  'is_platform_owner': true,
                  'permissions': ['*'],
                },
              ),
            ),
          ),
        ],
        child: const MaterialApp(
          home: PlatformApprovalsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Sunrise Public Academy'), findsOneWidget);
    expect(find.text('Institute Onboarding'), findsAtLeastNWidgets(1));

    await tester.tap(find.text('Approve').first);
    await tester.pumpAndSettle();

    expect(
      _PartnersCompHttpOverrides.calls
          .contains('POST /api/platform/institutes/inst-new-1/approve'),
      isTrue,
      reason: 'Calls were: ${_PartnersCompHttpOverrides.calls}',
    );
  });
}
