import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:edu_shamiit_admin/screens/modules/quick_access/approvals_inbox_screen.dart';
import 'package:edu_shamiit_admin/screens/tabs/finance_tab.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _EduApprovalsHttpOverrides extends HttpOverrides {
  static final List<String> calls = [];
  static final Map<String, String> bodies = {};
  static Map<String, dynamic> pendingPayload = {};

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _EduApprovalsFakeHttpClient();
}

class _EduApprovalsFakeHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _EduApprovalsFakeRequest(method, url);

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);

  @override
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('PUT', url);

  @override
  Future<HttpClientRequest> patchUrl(Uri url) => openUrl('PATCH', url);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _EduApprovalsFakeRequest implements HttpClientRequest {
  @override
  final String method;
  final Uri url;
  final _EduApprovalsFakeHeaders _headers = _EduApprovalsFakeHeaders();
  final List<int> _bodyBytes = [];

  _EduApprovalsFakeRequest(this.method, this.url);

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
      return _EduApprovalsFakeResponse(404, '');
    }
    final key = '$method ${url.path}';
    _EduApprovalsHttpOverrides.calls.add(key);
    _EduApprovalsHttpOverrides.bodies[key] = utf8.decode(_bodyBytes);
    final p = url.path;
    if (p.endsWith('/admin/institutes/approvals/pending')) {
      return _EduApprovalsFakeResponse(
        200,
        jsonEncode(_EduApprovalsHttpOverrides.pendingPayload),
      );
    }
    return _EduApprovalsFakeResponse(200, jsonEncode({'success': true}));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _EduApprovalsFakeHeaders implements HttpHeaders {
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

class _EduApprovalsFakeResponse extends Stream<List<int>>
    implements HttpClientResponse {
  @override
  final int statusCode;
  final List<int> _bytes;
  final _EduApprovalsFakeHeaders _headers = _EduApprovalsFakeHeaders()
    ..set('content-type', 'application/json; charset=utf-8');

  _EduApprovalsFakeResponse(this.statusCode, String body)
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

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    HttpOverrides.global = _EduApprovalsHttpOverrides();
    SharedPreferences.setMockInitialValues({});
  });

  setUp(() {
    AppConfig.configureForTesting(
      useLiveApi: false,
      webSameOrigin: 'http://localhost:9080',
    );
    _EduApprovalsHttpOverrides.calls.clear();
    _EduApprovalsHttpOverrides.bodies.clear();
    ApiService.isPlatformMode = false;
    SharedPreferences.setMockInitialValues({
      'access_token': 'tok-admin',
      'user_data': jsonEncode({
        'id': 'u-admin-1',
        'email': 'principal@school.edu',
        'role': 'super_admin',
        'institute_id': 'inst-1',
      }),
    });
    _EduApprovalsHttpOverrides.pendingPayload = {
      'success': true,
      'data': {
        'total': 2,
        'items': [
          {
            'id': 'rf-1',
            'domain': 'hostel_refund',
            'domain_label': 'Hostel Refund',
            'title': 'REF-001: INR 5000',
            'subtitle': 'Security deposit settlement',
            'requester_name': 'Rohan Student',
            'priority': 'high',
            'created_at': '2026-12-31T08:00:00Z',
            'action_url': '/admin/hostel?tab=refunds&refund_id=rf-1',
          },
          {
            'id': 'po-9',
            'domain': 'inventory_po',
            'domain_label': 'Purchase Order',
            'title': 'PO-2026-09: Science Supplies',
            'subtitle': '4 item(s) • INR 62000',
            'requester_name': 'Store Manager',
            'priority': 'high',
            'created_at': '2026-12-31T07:00:00Z',
            'action_url': '/admin/inventory?po_id=po-9',
          },
        ],
      },
    };
  });

  testWidgets(
      'AdminApprovalsInboxScreen renders List & Grid views responsively across mobile/tablet/desktop and calls exact endpoints',
      (tester) async {
    Future<void> pumpAtSize(Size size, GoRouter router) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            permissionProvider.overrideWith((ref) {
              final n = PermissionNotifier();
              n.state = const PermissionState(
                isLoaded: true,
                isSystemRoot: true,
                roleName: 'super_admin',
              );
              return n;
            }),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
    }

    addTearDown(tester.view.resetPhysicalSize);

    String? navigatedRoute;
    GoRouter buildRouter() => GoRouter(
          initialLocation: '/admin/approvals',
          routes: [
            GoRoute(
              path: '/admin/approvals',
              builder: (_, __) => const AdminApprovalsInboxScreen(),
            ),
            GoRoute(
              path: '/admin/inventory',
              builder: (_, state) {
                navigatedRoute = state.uri.toString();
                return Scaffold(
                  body: Text('INV_PO:${state.uri.queryParameters['po_id']}'),
                );
              },
            ),
          ],
        );

    // Desktop List + Grid toggle
    await pumpAtSize(const Size(1440, 900), buildRouter());
    expect(find.text('REF-001: INR 5000'), findsOneWidget);
    expect(find.text('PO-2026-09: Science Supplies'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('approvals_view_toggle_grid')));
    await tester.pumpAndSettle();
    expect(find.text('REF-001: INR 5000'), findsOneWidget);

    // Tablet & Mobile breakpoints (Grid + List)
    await pumpAtSize(const Size(768, 1024), buildRouter());
    await pumpAtSize(const Size(390, 844), buildRouter());
    await tester.tap(find.byKey(const ValueKey('approvals_view_toggle_grid')));
    await tester.pumpAndSettle();
    expect(find.text('PO-2026-09: Science Supplies'), findsOneWidget);

    // Verify Approve on Hostel Refund sends PATCH /hostel/refunds/rf-1/approve with {"action":"APPROVE"}
    await pumpAtSize(const Size(1440, 900), buildRouter());
    await tester.tap(find.text('Approve').first);
    await tester.pumpAndSettle();
    expect(
      _EduApprovalsHttpOverrides.calls
          .any((c) => c == 'PATCH /api/hostel/refunds/rf-1/approve'),
      isTrue,
      reason: 'Calls were: ${_EduApprovalsHttpOverrides.calls}',
    );
    expect(
      jsonDecode(_EduApprovalsHttpOverrides
          .bodies['PATCH /api/hostel/refunds/rf-1/approve']!),
      {'action': 'APPROVE'},
    );

    // Verify Inspect PO navigates with exact po_id
    await tester.tap(find.text('Inspect').at(1));
    await tester.pumpAndSettle();
    expect(navigatedRoute, '/admin/inventory?po_id=po-9');
    expect(find.text('INV_PO:po-9'), findsOneWidget);
  });

  test('Admin deep-link target screens accept exact IDs and subTab', () {
    const fin = FinanceTab(initialTab: 4, initialVoucherId: 'vo-1');
    const hostel = HostelManagementScreen(
      initialTab: 4,
      initialSubTab: 7,
      initialRequestId: 'hr-1',
      initialRefundId: 'rf-1',
    );
    const inv = InventoryManagementScreen(initialTab: 2, initialPoId: 'po-9');
    const vis = VisitorsManagementScreen(
      initialTab: 1,
      initialAppointmentId: 'ap-1',
    );
    const lib = LibraryManagementScreen(initialTab: 3, initialRequestId: 'lr-1');

    expect(fin.initialVoucherId, 'vo-1');
    expect(hostel.initialSubTab, 7);
    expect(hostel.initialRequestId, 'hr-1');
    expect(hostel.initialRefundId, 'rf-1');
    expect(inv.initialPoId, 'po-9');
    expect(vis.initialAppointmentId, 'ap-1');
    expect(lib.initialRequestId, 'lr-1');
  });

  testWidgets(
      'AdminApprovalsInboxScreen KPI cards, CommonGrid pagination/filters, Grid view & Bulk Approve work across breakpoints',
      (tester) async {
    Future<void> pumpInbox(Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            permissionProvider.overrideWith((ref) {
              final n = PermissionNotifier();
              n.state = const PermissionState(
                isLoaded: true,
                isSystemRoot: true,
                roleName: 'super_admin',
              );
              return n;
            }),
          ],
          child: const MaterialApp(
            home: AdminApprovalsInboxScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    addTearDown(tester.view.resetPhysicalSize);

    final nowUtc = DateTime.now().toUtc();
    _EduApprovalsHttpOverrides.pendingPayload = {
      'success': true,
      'data': {
        'total': 12,
        'items': List.generate(12, (idx) {
          final n = idx + 1;
          final isUrgent = idx < 4;
          final isAging = idx >= 8;
          final dt = isAging
              ? nowUtc.subtract(const Duration(days: 5))
              : nowUtc.subtract(Duration(hours: idx + 1));
          return {
            'id': 'nt-$n',
            'domain': 'notice_approval',
            'domain_label': 'Notice Approval',
            'title': 'NOT-${n.toString().padLeft(2, '0')}: Campus Circular',
            'subtitle': 'Department circular #$n',
            'requester_name': 'Coordinator $n',
            'priority': isUrgent ? 'urgent' : 'normal',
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

    // Table Next page -> page 2
    await tapVisible(find.byTooltip('Next page').first);
    expect(find.text('Showing 11–12 of 12 items'), findsOneWidget);
    expect(find.text('NOT-11: Campus Circular'), findsOneWidget);

    // KPI Urgent filter -> 4 items
    await tapVisible(find.text('Urgent Priority'));
    expect(find.text('Approval Queue (4)'), findsOneWidget);
    expect(find.text('Showing 1–4 of 4 items'), findsOneWidget);

    await tapVisible(find.text('Urgent Priority'));
    expect(find.text('Approval Queue (12)'), findsOneWidget);

    // Switch to Grid View & Bulk Approve page 2
    await tapVisible(find.byKey(const ValueKey('approvals_view_toggle_grid')));
    expect(find.text('Select Page'), findsOneWidget);

    await tapVisible(find.byTooltip('Next page').first);
    expect(find.text('Showing 11–12 of 12 items'), findsOneWidget);

    await tapVisible(find.text('Select Page'));
    expect(find.text('Approve Selected (2)'), findsOneWidget);

    await tapVisible(find.text('Approve Selected (2)'));
    expect(
      _EduApprovalsHttpOverrides.calls
          .any((c) => c == 'POST /api/notices/nt-11/approve'),
      isTrue,
    );
    expect(
      _EduApprovalsHttpOverrides.calls
          .any((c) => c == 'POST /api/notices/nt-12/approve'),
      isTrue,
    );

    await pumpInbox(const Size(390, 844));
    expect(find.text('Total Pending'), findsOneWidget);
  });
}
