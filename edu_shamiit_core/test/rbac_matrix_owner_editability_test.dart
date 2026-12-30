import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePermNotifier extends PermissionNotifier {
  _FakePermNotifier(PermissionState s) : super() {
    state = s;
  }

  @override
  Future<void> fetchPermissions({String? instituteId, bool silent = false}) async {}
}

class _MatrixHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _FakeHttpClient();
}

class _FakeHttpClient implements HttpClient {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;

  @override
  bool autoUncompress = true;

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    return _FakeHttpRequest(method, url);
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);
}

class _FakeHttpRequest implements HttpClientRequest {
  @override
  final String method;
  final Uri url;
  final _FakeHeaders _headers = _FakeHeaders();

  _FakeHttpRequest(this.method, this.url);

  @override
  HttpHeaders get headers => _headers;

  @override
  Encoding encoding = utf8;

  @override
  void add(List<int> data) {}

  @override
  void write(Object? object) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {}

  @override
  Future<HttpClientResponse> close() async {
    final payload = jsonEncode({
      'success': true,
      'data': {
        'pending_changes_count': 0,
        'matrix': [
          {
            'permission_key': 'students.screen.main.view',
            'module_id': 'students',
            'module_name': 'Students',
            'portal': 'ADMIN',
            'pillar': 'Academics',
            'screen_key': 'main',
            'resource_type': 'SCREEN',
            'action': 'view',
            'label': 'View Students Screen',
            'published_effect': 'allow',
            'published_scope': 'INSTITUTE',
            'draft_effect': 'allow',
            'draft_scope': 'INSTITUTE',
            'effective_effect': 'allow',
            'effective_scope': 'INSTITUTE',
            'available_scopes': ['INSTITUTE', 'DEPARTMENT'],
          }
        ],
      },
    });
    return _FakeHttpResponse(200, payload);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHttpResponse extends Stream<List<int>> implements HttpClientResponse {
  final int _statusCode;
  final List<int> _bytes;

  _FakeHttpResponse(this._statusCode, String body) : _bytes = utf8.encode(body);

  @override
  int get statusCode => _statusCode;

  @override
  String get reasonPhrase => 'OK';

  @override
  int get contentLength => _bytes.length;

  @override
  HttpHeaders get headers => _FakeHeaders();

  @override
  bool get isRedirect => false;

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  bool get persistentConnection => false;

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
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    HttpOverrides.global = _MatrixHttpOverrides();
    SharedPreferences.setMockInitialValues({});
    await CacheService().init();
  });

  tearDown(() {
    HttpOverrides.global = null;
    ApiService.isPlatformMode = false;
    ApiService.platformUser = null;
  });

  testWidgets(
      'Institute Owner can edit & publish shared non-root role template without view-only lock',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    ApiService.isPlatformMode = false;

    const ownerPerm = PermissionState(
      roleName: 'admin',
      isLoaded: true,
      allowedKeys: {
        'roles_permissions.screen.main.view',
        'roles_permissions.screen.main.update',
        'roles_permissions.feature.publish',
      },
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          permissionProvider.overrideWith((_) => _FakePermNotifier(ownerPerm)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: RbacMatrixEditor(
              role: const {
                'id': '00000000-0000-0000-0000-000000000101',
                'name': 'teacher',
                'display_name': 'Teacher',
                'code': 'TEACHER',
                'institute_id': null,
                'is_system_root': false,
              },
              onSavedOrPublished: () {},
              onBack: () {},
              onCloneRequested: () {},
              onSimulateRequested: () {},
              onVersionsRequested: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Shared Role Template:'), findsOneWidget);
    expect(find.text('Global template roles are view-only for institute admins. Clone this role to customize permissions strictly for your institute.'), findsNothing);
    expect(find.text('Save Draft'), findsOneWidget);
    expect(find.text('Save & Publish Live'), findsOneWidget);
  });

  testWidgets(
      'Partner Owner can edit & publish shared platform role template without view-only lock',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    ApiService.isPlatformMode = true;

    final partnerOwnerUser = <String, dynamic>{
      'id': '00000000-0000-0000-0000-000000000201',
      'email': 'partner.owner@shamiit.com',
      'is_platform_owner': true,
      'is_root_platform_owner': false,
      'partner_id': '11111111-2222-3333-4444-555555555555',
      'permissions': [
        'platform.roles.screen.main.view',
        'platform.roles.screen.main.update',
        'platform.roles.feature.publish',
        'platform.roles.manage',
      ],
    };
    ApiService.platformUser = partnerOwnerUser;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          platformUserRbacProvider.overrideWith((_) => partnerOwnerUser),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: RbacMatrixEditor(
              role: const {
                'id': '00000000-0000-0000-0000-000000000102',
                'name': 'billing_manager',
                'display_name': 'Billing Manager',
                'code': 'BILLING_MANAGER',
                'partner_id': null,
                'institute_id': null,
                'is_system_root': false,
              },
              onSavedOrPublished: () {},
              onBack: () {},
              onCloneRequested: () {},
              onSimulateRequested: () {},
              onVersionsRequested: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Shared Role Template:'), findsOneWidget);
    expect(find.text('Save Draft'), findsOneWidget);
    expect(find.text('Save & Publish Live'), findsOneWidget);
  });

  testWidgets('View-only user cannot see Save Draft or Publish buttons',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    ApiService.isPlatformMode = false;

    const viewerPerm = PermissionState(
      roleName: 'auditor',
      isLoaded: true,
      allowedKeys: {
        'roles_permissions.screen.main.view',
        'roles_permissions.screen.main.tab.assign_permissions.view',
      },
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          permissionProvider.overrideWith((_) => _FakePermNotifier(viewerPerm)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: RbacMatrixEditor(
              role: const {
                'id': '00000000-0000-0000-0000-000000000103',
                'name': 'teacher',
                'display_name': 'Teacher',
                'code': 'TEACHER',
                'institute_id': null,
                'is_system_root': false,
              },
              onSavedOrPublished: () {},
              onBack: () {},
              onCloneRequested: () {},
              onSimulateRequested: () {},
              onVersionsRequested: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Read-Only View:'), findsOneWidget);
    expect(find.text('Save Draft'), findsNothing);
    expect(find.text('Save & Publish Live'), findsNothing);
  });
}
