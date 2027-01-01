import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:edu_shamiit_admin/screens/modules/fleet/driver_management_tab.dart';
import 'package:edu_shamiit_admin/screens/modules/quick_access/approvals_inbox_screen.dart';
import 'package:edu_shamiit_admin/student/features/student/hostel/screens/student_hostel_outing_screen.dart';
import 'package:edu_shamiit_admin/student/features/student/requests/screens/student_my_requests_screen.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _AdminCompHttpOverrides extends HttpOverrides {
  static final List<String> calls = [];
  static final Map<String, String> bodies = {};
  static Map<String, dynamic> pendingPayload = {};

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _AdminCompFakeClient();
}

class _AdminCompFakeClient implements HttpClient {
  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _AdminCompFakeReq(method, url);

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);

  @override
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('PUT', url);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _AdminCompFakeReq implements HttpClientRequest {
  @override
  final String method;
  final Uri url;
  final _AdminCompHeaders _headers = _AdminCompHeaders();
  final List<int> _bodyBytes = [];

  _AdminCompFakeReq(this.method, this.url);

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
      return _AdminCompResp(404, '');
    }
    final key = '$method ${url.path}';
    _AdminCompHttpOverrides.calls.add(key);
    _AdminCompHttpOverrides.bodies[key] = utf8.decode(_bodyBytes);
    final p = url.path;
    if (p.endsWith('/admin/institutes/approvals/pending')) {
      return _AdminCompResp(
          200, jsonEncode(_AdminCompHttpOverrides.pendingPayload));
    }
    if (p.endsWith('/transport/drivers/leaves')) {
      return _AdminCompResp(
        200,
        jsonEncode({
          'success': true,
          'data': [
            {
              'id': 'dl-1',
              'driver_id': 'drv-1',
              'driver_name': 'Mahesh Kumar',
              'driver_code': 'DRV-01',
              'leave_type': 'Casual Leave',
              'start_date': '2027-01-10',
              'end_date': '2027-01-11',
              'reason': 'Family event',
              'status': 'pending',
            },
          ],
        }),
      );
    }
    if (p.endsWith('/transport/vehicles') || p.endsWith('/transport/routes')) {
      return _AdminCompResp(200, jsonEncode({'success': true, 'data': []}));
    }
    if (p.endsWith('/transport/drivers')) {
      return _AdminCompResp(200, jsonEncode({'success': true, 'data': []}));
    }
    if (p.endsWith('/student/hostel/leave-outing')) {
      return _AdminCompResp(
        200,
        jsonEncode({
          'success': true,
          'data': {
            'has_hostel_admission': true,
            'admission': {'academic_year': '2026-27', 'status': 'ACTIVE'},
            'requests': [
              {
                'id': 'ho-1',
                'request_number': 'HO-101',
                'request_type': 'OUTING',
                'destination': 'City Mall',
                'reason': 'Book purchase',
                'status': 'APPROVED',
                'start_at': '2027-01-05T10:00:00Z',
                'expected_return_at': '2027-01-05T17:00:00Z',
                'pass_number': 'GP-9001',
                'gatepass_status': 'ACTIVE',
              },
            ],
          },
        }),
      );
    }
    if (p.endsWith('/student/my-requests')) {
      return _AdminCompResp(
        200,
        jsonEncode({
          'success': true,
          'data': {
            'total': 2,
            'items': [
              {
                'id': 'lr-1',
                'domain': 'leave',
                'domain_label': 'Leave Application',
                'code': 'LV-001',
                'title': 'Medical Leave (2027-01-03 to 2027-01-04)',
                'status': 'PENDING',
                'remarks': 'Viral fever',
                'created_at': '2027-01-02T09:00:00Z',
                'route': '/student/leave-application?id=lr-1',
              },
              {
                'id': 'rv-1',
                'domain': 'revaluation',
                'domain_label': 'Result Revaluation',
                'code': 'RV-22',
                'title': 'Mathematics (REVALUATION)',
                'status': 'APPROVED',
                'remarks': 'Rechecked by board',
                'created_at': '2027-01-01T11:00:00Z',
                'route': '/student/results',
              },
            ],
          },
        }),
      );
    }
    return _AdminCompResp(200, jsonEncode({'success': true, 'data': {}}));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _AdminCompHeaders implements HttpHeaders {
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

class _AdminCompResp extends Stream<List<int>> implements HttpClientResponse {
  @override
  final int statusCode;
  final List<int> _bytes;
  final _AdminCompHeaders _headers = _AdminCompHeaders()
    ..set('content-type', 'application/json; charset=utf-8');

  _AdminCompResp(this.statusCode, String body) : _bytes = utf8.encode(body);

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
    HttpOverrides.global = _AdminCompHttpOverrides();
  });

  setUp(() async {
    AppConfig.configureForTesting(
      useLiveApi: false,
      webSameOrigin: 'http://localhost:9080',
    );
    _AdminCompHttpOverrides.calls.clear();
    _AdminCompHttpOverrides.bodies.clear();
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
    await CacheService().init();
  });

  testWidgets(
      'AdminApprovalsInboxScreen approves support_session via /admin/institutes/support-sessions/{id}/decide',
      (tester) async {
    _AdminCompHttpOverrides.pendingPayload = {
      'success': true,
      'data': {
        'total': 3,
        'items': [
          {
            'id': 'ss-1',
            'domain': 'support_session',
            'title': 'Support Access: SUP-9901',
            'subtitle': 'Debug exam import',
            'requester_name': 'Platform Support',
            'priority': 'urgent',
            'created_at': '2027-01-01T10:00:00Z',
          },
          {
            'id': 'dl-1',
            'domain': 'driver_leave',
            'title': 'Driver Leave: Mahesh Kumar',
            'subtitle': '2027-01-10 to 2027-01-11',
            'requester_name': 'Mahesh Kumar',
            'priority': 'normal',
            'created_at': '2027-01-01T09:00:00Z',
          },
          {
            'id': 'fc-1',
            'domain': 'fee_concession',
            'title': 'Fee Concession: Ananya',
            'subtitle': 'INR 5000',
            'requester_name': 'Accounts Clerk',
            'priority': 'high',
            'created_at': '2027-01-01T08:00:00Z',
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
          permissionProvider.overrideWith((_) {
            final n = PermissionNotifier();
            n.state = const PermissionState(
              isLoaded: true,
              isSystemRoot: true,
              roleName: 'super_admin',
            );
            return n;
          }),
        ],
        child: const MaterialApp(home: AdminApprovalsInboxScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Support Access: SUP-9901'), findsOneWidget);
    expect(find.text('Driver Leave: Mahesh Kumar'), findsOneWidget);
    expect(find.text('Fee Concession: Ananya'), findsOneWidget);

    await tester.tap(find.text('Approve').first);
    await tester.pumpAndSettle();

    expect(
      _AdminCompHttpOverrides.calls
          .contains('POST /api/admin/institutes/support-sessions/ss-1/decide'),
      isTrue,
      reason: 'Calls were: ${_AdminCompHttpOverrides.calls}',
    );
  });

  testWidgets(
      'DriverManagementTab tab 5 (Leaves & Requests) lists and approves driver leave',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          permissionProvider.overrideWith((_) {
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
          home: Scaffold(
            body: DriverManagementTab(instituteId: 'inst-1', initialTab: 5),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Leaves & Requests'), findsOneWidget);
    expect(find.text('Mahesh Kumar'), findsOneWidget);
    await tester.tap(find.text('Approve').first);
    await tester.pumpAndSettle();

    expect(
      _AdminCompHttpOverrides.calls
          .contains('PUT /api/transport/drivers/leaves/dl-1/decide'),
      isTrue,
      reason: 'Calls were: ${_AdminCompHttpOverrides.calls}',
    );
  });

  testWidgets(
      'StudentHostelOutingScreen renders gate pass and cancels outing request',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: StudentHostelOutingScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Hostel Leave & Outings'), findsOneWidget);
    expect(find.textContaining('GP-9001'), findsOneWidget);

    await tester.tap(find.text('Cancel Request').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Cancel Request'));
    await tester.pumpAndSettle();

    expect(
      _AdminCompHttpOverrides.calls
          .contains('POST /api/student/hostel/leave-outing/ho-1/cancel'),
      isTrue,
      reason: 'Calls were: ${_AdminCompHttpOverrides.calls}',
    );
  });

  testWidgets(
      'StudentMyRequestsScreen renders unified pending and approved student requests',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: StudentMyRequestsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('My Requests & Approvals'), findsOneWidget);
    expect(find.text('Medical Leave (2027-01-03 to 2027-01-04)'), findsOneWidget);
    expect(find.text('Mathematics (REVALUATION)'), findsOneWidget);

    // Filter to Result Revaluation
    await tester.tap(find.widgetWithText(ChoiceChip, 'Result Revaluation'));
    await tester.pumpAndSettle();
    expect(find.text('Mathematics (REVALUATION)'), findsOneWidget);
    expect(find.text('Medical Leave (2027-01-03 to 2027-01-04)'), findsNothing);
  });
}
