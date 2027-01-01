import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_partners/platform/platform_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PartnerHttpOverrides extends HttpOverrides {
  static final List<(String path, String? authHeader)> requests = [];
  static const String partnerId = '11111111-1111-1111-1111-111111111111';
  static const String initialJwt = 'plat-jwt-vinayak-001';
  static const String refreshedJwt = 'plat-jwt-vinayak-002';

  static Map<String, dynamic> get partnerUser => {
        'id': '22222222-2222-2222-2222-222222222222',
        'email': 'king@vinayak.com',
        'full_name': 'Mr. King ji',
        'is_platform_owner': true,
        'is_root_platform_owner': false,
        'partner_id': partnerId,
        'allowed_partner_ids': [partnerId],
        'permissions': ['platform.dashboard.view', 'platform.institutes.view'],
      };

  @override
  HttpClient createHttpClient(SecurityContext? context) => _MockHttpClient();
}

class _MockHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _MockHttpRequest(url);

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _MockHttpRequest implements HttpClientRequest {
  _MockHttpRequest(this.uri);
  @override
  final Uri uri;
  final _headers = _MockHttpHeaders();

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
    final auth = _headers.value('authorization');
    _PartnerHttpOverrides.requests.add((p, auth));

    if (p.endsWith('/platform/auth/login')) {
      return _MockHttpResponse(
        utf8.encode(jsonEncode({
          'success': true,
          'data': {
            'token': _PartnerHttpOverrides.initialJwt,
            'session_id': 'sess-vinayak-01',
            'user': _PartnerHttpOverrides.partnerUser,
          },
        })),
      );
    }

    if (p.endsWith('/platform/auth/me')) {
      if (auth != 'Bearer ${_PartnerHttpOverrides.initialJwt}' &&
          auth != 'Bearer ${_PartnerHttpOverrides.refreshedJwt}') {
        return _MockHttpResponse(
          utf8.encode(jsonEncode({'detail': 'Not authenticated'})),
          statusCode: 401,
        );
      }
      return _MockHttpResponse(
        utf8.encode(jsonEncode({
          'success': true,
          'data': _PartnerHttpOverrides.partnerUser,
        })),
      );
    }

    if (p.endsWith('/platform/auth/refresh')) {
      if (auth == null || !auth.startsWith('Bearer ')) {
        return _MockHttpResponse(
          utf8.encode(jsonEncode({'detail': 'Not authenticated'})),
          statusCode: 401,
        );
      }
      return _MockHttpResponse(
        utf8.encode(jsonEncode({
          'success': true,
          'data': {
            'token': _PartnerHttpOverrides.refreshedJwt,
            'session_id': 'sess-vinayak-01',
            'user': _PartnerHttpOverrides.partnerUser,
          },
        })),
      );
    }

    if (p.endsWith('/platform/dashboard')) {
      if (auth != 'Bearer ${_PartnerHttpOverrides.initialJwt}' &&
          auth != 'Bearer ${_PartnerHttpOverrides.refreshedJwt}') {
        return _MockHttpResponse(
          utf8.encode(jsonEncode({'detail': 'Not authenticated'})),
          statusCode: 401,
        );
      }
      return _MockHttpResponse(
        utf8.encode(jsonEncode({
          'success': true,
          'data': {'total_institutes': 2, 'active_institutes': 2},
        })),
      );
    }

    return _MockHttpResponse(utf8.encode(jsonEncode({'success': true, 'data': {}})));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _MockHttpResponse extends Stream<List<int>> implements HttpClientResponse {
  _MockHttpResponse(this._bytes, {this.statusCode = 200});
  final List<int> _bytes;
  final _headers = _MockHttpHeaders();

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

class _MockHttpHeaders implements HttpHeaders {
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
    HttpOverrides.global = _PartnerHttpOverrides();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    _PartnerHttpOverrides.requests.clear();
    TenantDomainService.instance.configureForTest(
      host: 'vinayak-enterprises.shamiit.com',
      isTenantDomain: true,
      isPartnerDomain: true,
      instituteId: _PartnerHttpOverrides.partnerId,
      instituteName: 'Vinayak Enterprises',
      portalType: 'partner',
    );
    TenantDomainService.instance.partnerId = _PartnerHttpOverrides.partnerId;
    ApiService.isPlatformMode = true;
    ApiService.platformUser = null;
  });

  tearDown(() {
    TenantDomainService.instance.resetForTest();
    ApiService.isPlatformMode = false;
    ApiService.platformUser = null;
  });

  test('Partner login on custom domain persists token across restore and attaches Bearer token on dashboard & refresh', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    // 1. Sign in on vinayak-enterprises.shamiit.com
    final ok = await container
        .read(platformAuthProvider.notifier)
        .login('king@vinayak.com', 'SecretPass#1');
    expect(ok, isTrue);
    expect(container.read(platformAuthProvider).isAuthenticated, isTrue);
    expect(container.read(platformAuthProvider).token, equals(_PartnerHttpOverrides.initialJwt));
    expect(container.read(authProvider).isAuthenticated, isTrue);

    // Verify token was NOT wiped by AuthNotifier and dashboard call receives Bearer token
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('platform_auth_token'), equals(_PartnerHttpOverrides.initialJwt));
    final dashRes = await ApiService().get('/platform/dashboard', useCache: false);
    expect(dashRes['success'], isTrue);
    expect(
      _PartnerHttpOverrides.requests.any(
        (r) => r.$1.endsWith('/platform/dashboard') && r.$2 == 'Bearer ${_PartnerHttpOverrides.initialJwt}',
      ),
      isTrue,
    );

    // 2. Simulate full browser refresh (fresh ProviderContainer + clear in-memory platformUser, keep SharedPreferences)
    ApiService.platformUser = null;
    LmsPalette.cachedAuthToken = null;
    final reloadedContainer = ProviderContainer();
    addTearDown(reloadedContainer.dispose);
    await reloadedContainer.read(platformAuthProvider.notifier).restore();

    expect(reloadedContainer.read(platformAuthProvider).isAuthenticated, isTrue);
    expect(reloadedContainer.read(platformAuthProvider).user?['full_name'], equals('Mr. King ji'));
    expect(
      reloadedContainer.read(platformAuthProvider).token,
      equals(_PartnerHttpOverrides.initialJwt),
    );

    // 3. Refresh token works cleanly in platform mode without clearing session
    final refreshed = await ApiService().tryRefreshTokenOnce();
    expect(refreshed, equals(_PartnerHttpOverrides.refreshedJwt));
    expect(
      prefs.getString('platform_auth_token'),
      equals(_PartnerHttpOverrides.refreshedJwt),
    );
  });
}
