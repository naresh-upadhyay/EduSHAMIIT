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

class _PartnersApprovalsHttpOverrides extends HttpOverrides {
  static final List<String> calls = [];
  static Map<String, dynamic> pendingPayload = {};

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _PartnersFakeHttpClient();
}

class _PartnersFakeHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _PartnersFakeRequest(method, url);

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);

  @override
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('PUT', url);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _PartnersFakeRequest implements HttpClientRequest {
  @override
  final String method;
  final Uri url;
  final _PartnersFakeHeaders _headers = _PartnersFakeHeaders();
  final List<int> _bodyBytes = [];

  _PartnersFakeRequest(this.method, this.url);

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
      return _PartnersFakeResponse(404, '');
    }
    _PartnersApprovalsHttpOverrides.calls.add('$method ${url.path}');
    final p = url.path;
    if (p.endsWith('/platform/approvals/pending')) {
      return _PartnersFakeResponse(
        200,
        jsonEncode(_PartnersApprovalsHttpOverrides.pendingPayload),
      );
    }
    if (p.contains('/platform/support-sessions') ||
        p.contains('/platform/modules/requests') ||
        p.contains('/platform/data-storage/deletion-requests')) {
      return _PartnersFakeResponse(
        200,
        jsonEncode({'success': true, 'data': []}),
      );
    }
    return _PartnersFakeResponse(200, jsonEncode({'success': true}));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _PartnersFakeHeaders implements HttpHeaders {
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

class _PartnersFakeResponse extends Stream<List<int>>
    implements HttpClientResponse {
  @override
  final int statusCode;
  final List<int> _bytes;
  final _PartnersFakeHeaders _headers = _PartnersFakeHeaders()
    ..set('content-type', 'application/json; charset=utf-8');

  _PartnersFakeResponse(this.statusCode, String body)
      : _bytes = utf8.encode(body);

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
  _FakePartnersAuth(PlatformAuthState initial) : super() {
    state = initial;
  }

  @override
  Future<void> restore() async {}
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    HttpOverrides.global = _PartnersApprovalsHttpOverrides();
  });

  setUp(() async {
    AppConfig.configureForTesting(
      useLiveApi: false,
      webSameOrigin: 'http://localhost:9080',
    );
    _PartnersApprovalsHttpOverrides.calls.clear();
    ApiService.isPlatformMode = true;
    SharedPreferences.setMockInitialValues({
      'platform_auth_token': 'tok-partner',
    });
    await CacheService().init();
  });

  testWidgets(
      'Partners PlatformApprovalsScreen renders KPI strip, CommonGrid pagination/sort/filters, Card Grid & Bulk Approve across breakpoints',
      (tester) async {
    final ownerUser = <String, dynamic>{
      'id': 'u-partner-owner',
      'email': 'owner@partner.local',
      'is_platform_owner': true,
      'is_root_platform_owner': true,
      'permissions': ['*'],
    };

    Future<void> pumpInbox(Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAuthProvider.overrideWith(
              (_) => _FakePartnersAuth(
                PlatformAuthState(
                  isAuthenticated: true,
                  isPlatformOwner: true,
                  user: ownerUser,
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
    }

    addTearDown(tester.view.resetPhysicalSize);

    final nowUtc = DateTime.now().toUtc();
    _PartnersApprovalsHttpOverrides.pendingPayload = {
      'success': true,
      'data': {
        'total': 12,
        'items': List.generate(12, (idx) {
          final n = idx + 1;
          final isUrgent = idx < 3;
          final isAging = idx >= 9;
          final dt = isAging
              ? nowUtc.subtract(const Duration(days: 5))
              : nowUtc.subtract(Duration(hours: idx + 1));
          return {
            'id': 'doc-$n',
            'domain': 'document_approval',
            'domain_label': 'Document Approval',
            'title': 'DOC-${n.toString().padLeft(2, '0')}: Partner SOP',
            'subtitle': 'Policy handbook #$n',
            'requester_name': 'Partner Staff $n',
            'priority': isUrgent ? 'high' : 'normal',
            'status': 'Pending',
            'created_at': dt.toIso8601String(),
          };
        }),
      },
    };

    Future<void> tapVisible(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await pumpInbox(const Size(1440, 900));

    expect(find.text('Total Pending'), findsOneWidget);
    expect(find.text('Urgent Priority'), findsOneWidget);
    expect(find.text('Recent (48h)'), findsOneWidget);
    expect(find.text('Aging (> 3 Days)'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(find.text('Showing 1–10 of 12 items'), findsOneWidget);

    await tapVisible(find.byTooltip('Next page').first);
    expect(find.text('Showing 11–12 of 12 items'), findsOneWidget);
    expect(find.text('DOC-11: Partner SOP'), findsOneWidget);

    await tapVisible(find.text('Urgent Priority'));
    expect(find.text('Approval Queue (3)'), findsOneWidget);
    expect(find.text('Showing 1–3 of 3 items'), findsOneWidget);

    await tapVisible(find.text('Urgent Priority'));

    await tapVisible(find.byKey(const ValueKey('approvals_view_toggle_grid')));
    await tapVisible(find.byTooltip('Next page').first);
    await tapVisible(find.text('Select Page'));
    expect(find.text('Approve Selected (2)'), findsOneWidget);

    await tapVisible(find.text('Approve Selected (2)'));
    expect(
      _PartnersApprovalsHttpOverrides.calls
          .any((c) => c == 'POST /api/documents/doc-11/approve'),
      isTrue,
    );
    expect(
      _PartnersApprovalsHttpOverrides.calls
          .any((c) => c == 'POST /api/documents/doc-12/approve'),
      isTrue,
    );

    await pumpInbox(const Size(768, 1024));
    await pumpInbox(const Size(390, 844));
    expect(find.text('Total Pending'), findsOneWidget);
  });
}
