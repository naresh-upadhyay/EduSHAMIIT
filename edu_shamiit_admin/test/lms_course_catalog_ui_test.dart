import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _AdminLmsCatalogHttpOverrides extends HttpOverrides {
  static final List<Uri> requests = [];

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _AdminLmsFakeHttpClient();
}

class _AdminLmsFakeHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _AdminLmsFakeRequest(method, url);

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _AdminLmsFakeRequest implements HttpClientRequest {
  @override
  final String method;
  final Uri url;
  final _AdminLmsFakeHeaders _headers = _AdminLmsFakeHeaders();

  _AdminLmsFakeRequest(this.method, this.url);

  @override
  Encoding encoding = utf8;

  @override
  HttpHeaders get headers => _headers;

  @override
  void add(List<int> data) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {}

  @override
  void write(Object? object) {}

  @override
  Future<HttpClientResponse> close() async {
    if (url.host != 'localhost' && url.host != '127.0.0.1') {
      return _AdminLmsFakeResponse(404, '');
    }
    _AdminLmsCatalogHttpOverrides.requests.add(url);
    final p = url.path;

    if (p.endsWith('/lms/context')) {
      return _AdminLmsFakeResponse(
        200,
        jsonEncode({
          'success': true,
          'data': {
            'full_name': 'Principal Admin',
            'role': 'super_admin',
            'class_name': 'Grade VIII',
            'section_name': 'A',
            'xp': {
              'current_xp': 450,
              'next_level_xp': 1000,
              'level_number': 2,
              'learning_streak': 3,
              'xp_this_week': 120,
            },
            'learning_progress': {
              'overall_pct': 40,
              'in_progress_count': 2,
              'total_available': 14,
              'daily_goal_target': 2,
              'daily_goal_done': 1,
            },
          },
        }),
      );
    }

    if (p.endsWith('/lms/filters')) {
      return _AdminLmsFakeResponse(
        200,
        jsonEncode({
          'success': true,
          'data': {
            'categories': [
              {'code': 'SCIENCE', 'label': 'Science'},
            ],
            'lesson_types': [
              {'code': 'video', 'label': 'Video'},
            ],
            'levels': [
              {'code': 'basic', 'label': 'Basic', 'description': 'Core fundamentals'},
              {'code': 'medium', 'label': 'Medium', 'description': 'Applied practice'},
            ],
            'languages': [
              {'code': 'en', 'label': 'English'},
            ],
            'classes': [
              {'id': 'cls-8', 'name': 'Grade VIII'},
            ],
            'sections': [
              {'id': 'sec-a', 'class_id': 'cls-8', 'name': 'A'},
            ],
          },
        }),
      );
    }

    if (p.endsWith('/lms/discover')) {
      final page = int.tryParse(url.queryParameters['page'] ?? '1') ?? 1;
      final pageSize = int.tryParse(url.queryParameters['page_size'] ?? '12') ?? 12;
      final q = (url.queryParameters['search'] ?? '').toLowerCase();

      final allCourses = List.generate(14, (idx) {
        final n = idx + 1;
        return {
          'id': 'adm-crs-$n',
          'course_id': 'adm-crs-$n',
          'title': n == 3 ? 'Thermodynamics Lab Series' : 'Academic Module $n',
          'description': 'Curriculum module #$n.',
          'subject_name': 'Science',
          'difficulty_level': 'basic',
          'lesson_count': 4,
          'estimated_duration_minutes': 45,
          'xp_reward': 200,
          'completion_pct': n == 3 ? 50 : 0,
          'is_bookmarked': false,
          'teacher_name': 'Principal Admin',
          'item_kind': 'course',
          'content_type': 'Course',
          'thumbnail_url': '',
        };
      });

      final filtered = q.isEmpty
          ? allCourses
          : allCourses
              .where((c) => c['title'].toString().toLowerCase().contains(q))
              .toList();

      final total = filtered.length;
      final start = (page - 1) * pageSize;
      final end = (start + pageSize).clamp(0, total);
      final slice = start < total ? filtered.sublist(start, end) : <Map<String, dynamic>>[];

      return _AdminLmsFakeResponse(
        200,
        jsonEncode({
          'success': true,
          'data': {
            'featured_courses': [allCourses.first],
            'subjects': [
              {'id': 'sub-sci', 'name': 'Science', 'count': 14},
            ],
            'tab_counts': {
              'all': total,
              'in_progress': 1,
              'completed': 0,
              'bookmarked': 0,
              'lessons': 12,
              'practice': 0,
              'learning_materials': 0,
            },
            'items': slice,
            'total_count': total,
            'page': page,
            'has_more': end < total,
          },
        }),
      );
    }

    return _AdminLmsFakeResponse(200, jsonEncode({'success': true, 'data': {}}));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _AdminLmsFakeHeaders implements HttpHeaders {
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

class _AdminLmsFakeResponse extends Stream<List<int>>
    implements HttpClientResponse {
  @override
  final int statusCode;
  final List<int> _bytes;
  final _AdminLmsFakeHeaders _headers = _AdminLmsFakeHeaders()
    ..set('content-type', 'application/json; charset=utf-8');

  _AdminLmsFakeResponse(this.statusCode, String body) : _bytes = utf8.encode(body);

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
    HttpOverrides.global = _AdminLmsCatalogHttpOverrides();
  });

  setUp(() {
    AppConfig.configureForTesting(
      useLiveApi: false,
      webSameOrigin: 'http://localhost:9080',
    );
    _AdminLmsCatalogHttpOverrides.requests.clear();
    ApiService.isPlatformMode = false;
    SharedPreferences.setMockInitialValues({
      'access_token': 'tok-admin-test',
      'user_data': jsonEncode({
        'id': 'u-admin-1',
        'email': 'principal@school.edu',
        'role': 'super_admin',
        'institute_id': 'inst-1',
      }),
    });
  });

  testWidgets(
      'Admin LmsHomeScreen removes redundant top bar and supports search, filters, reset & pagination responsively',
      (tester) async {
    Future<void> pumpCatalog(Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      final router = GoRouter(
        initialLocation: '/admin/lms',
        routes: [
          GoRoute(
            path: '/admin/lms',
            builder: (_, __) => const LmsHomeScreen(
              courseRoutePrefix: '/admin/lms/courses',
              studioRoute: '/admin/lms/studio',
              xpRoute: '/admin/leaderboard-xp',
              isStaffOverride: true,
            ),
          ),
        ],
      );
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

    await pumpCatalog(const Size(1440, 900));

    expect(find.byIcon(Icons.notifications_none_rounded), findsNothing);
    expect(find.text('Grade VIII - A'), findsNothing);
    expect(
      _AdminLmsCatalogHttpOverrides.requests.any((u) => u.path.endsWith('/lms/notifications')),
      isFalse,
    );

    expect(find.text('LEARNING PORTAL • COURSE CATALOG'), findsOneWidget);
    expect(find.byKey(const ValueKey('lms_catalog_search_input')), findsOneWidget);
    expect(find.byKey(const ValueKey('lms_reset_filters_btn')), findsOneWidget);
    expect(find.text('Showing 1–12 of 14 items'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('lms_catalog_search_input')),
      'Thermodynamics',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Thermodynamics Lab Series'), findsWidgets);
    expect(find.text('Reset Filters (1)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('lms_reset_filters_btn')));
    await tester.pumpAndSettle();
    expect(find.text('14 courses'), findsOneWidget);

    await pumpCatalog(const Size(768, 1024));
    await pumpCatalog(const Size(390, 844));
    expect(find.byKey(const ValueKey('lms_catalog_search_input')), findsOneWidget);
  });
}
