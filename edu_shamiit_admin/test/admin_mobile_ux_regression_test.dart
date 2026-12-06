import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:edu_shamiit_admin/platform/platform_providers.dart';
import 'package:edu_shamiit_admin/platform/platform_shell_screen.dart';
import 'package:edu_shamiit_admin/platform/screens/platform_messages_screen.dart';
import 'package:edu_shamiit_admin/screens/dashboard_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/tickets/live_chat_screen.dart';
import 'package:edu_shamiit_admin/widgets/admin_bottom_nav.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RegressionHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _RegressionHttpClient();
}

class _RegressionHttpClient implements HttpClient {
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
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _RegressionHttpRequest(url);
  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);
  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);
  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RegressionHttpRequest implements HttpClientRequest {
  final Uri url;
  _RegressionHttpRequest(this.url);

  final _headers = _RegressionHttpHeaders();
  @override
  HttpHeaders get headers => _headers;
  @override
  Encoding encoding = utf8;
  @override
  bool followRedirects = true;
  @override
  int maxRedirects = 5;
  @override
  int contentLength = -1;
  @override
  bool persistentConnection = true;

  @override
  void add(List<int> data) {}
  @override
  Future<void> addStream(Stream<List<int>> stream) async =>
      stream.drain<void>();
  @override
  void write(Object? object) {}
  @override
  Future<HttpClientResponse> get done async => close();

  @override
  Future<HttpClientResponse> close() async {
    final p = url.path;
    Map<String, dynamic> payload = {'success': true, 'data': []};
    if (p.contains('/platform/messages/threads/t-1')) {
      payload = {
        'success': true,
        'data': [
          {
            'id': 'msg-1',
            'sender_id': 'u-2',
            'sender_name': 'Ops Lead',
            'content': 'Deployment looks healthy across all nodes.',
            'created_at': '2026-12-06T09:00:00Z',
          }
        ],
      };
    } else if (p.contains('/platform/messages/threads')) {
      payload = {
        'success': true,
        'data': [
          {
            'id': 't-1',
            'title': 'Incident Bridge #42',
            'last_message': 'Deployment looks healthy across all nodes.',
            'unread_count': 0,
            'updated_at': '2026-12-06T09:00:00Z',
          }
        ],
      };
    } else if (p.contains('admin/conversations/conv-1')) {
      payload = {
        'success': true,
        'conversation': {
          'id': 'conv-1',
          'reference_number': 'CHT-UX-001',
          'mode': 'HYBRID',
          'status': 'Open',
          'handover_status': 'AGENT_JOINED',
          'priority': 'Medium',
          'category_code': 'ADMISSION',
          'department_code': 'GENERAL',
          'assigned_agent_id': 'ag-1',
          'assigned_agent_name': 'Agent One',
        },
        'visitor': {
          'id': 'vis-1',
          'full_name': 'Aarav Sharma',
          'mobile_number': '9876543210',
          'email': 'aarav@example.com',
        },
        'messages': [
          {
            'id': 'm-1',
            'sender_type': 'VISITOR',
            'sender_name': 'Aarav Sharma',
            'body_text': 'Need admission details',
            'created_at': '2026-12-06T08:10:00Z',
          },
          {
            'id': 'm-2',
            'sender_type': 'AGENT',
            'sender_name': 'Agent One',
            'body_text': 'Happy to help!',
            'created_at': '2026-12-06T08:11:00Z',
          },
        ],
        'previous_conversations': [],
        'related_enquiries': [],
      };
    } else if (p.contains('admin/conversations')) {
      payload = {
        'success': true,
        'kpis': {
          'total_conversations': 1,
          'handled_by_agents': 1,
          'handled_by_ai': 0,
          'active_visitors': 1,
          'waiting_in_queue': 0,
          'resolution_rate_pct': 100,
          'avg_first_response_seconds': 2,
          'avg_csat': 5.0,
        },
        'data': [
          {
            'id': 'conv-1',
            'reference_number': 'CHT-UX-001',
            'visitor_name': 'Aarav Sharma',
            'last_message': 'Need admission details',
            'status': 'Open',
            'handover_status': 'AGENT_JOINED',
            'unread_count': 1,
            'updated_at': '2026-12-06T08:11:00Z',
          }
        ],
      };
    } else if (p.contains('bootstrap')) {
      payload = {
        'success': true,
        'widget': {
          'enabled': true,
          'title': "Need Help? Let's Chat!",
          'button_text': 'Chat with Us',
          'primary_color': '#4F46E5',
          'require_contact_before_chat': true,
        },
        'ai': {'assistant_name': 'EduAI'},
        'ops': {'live_chat_online': true},
      };
    } else if (p.contains('/platform/unread') || p.contains('/notifications')) {
      payload = {'success': true, 'unread_count': 0, 'data': []};
    }
    return _RegressionHttpResponse(utf8.encode(jsonEncode(payload)));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RegressionHttpHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  void forEach(void Function(String name, List<String> values) action) {
    action('content-type', ['application/json; charset=utf-8']);
  }
  @override
  String? value(String name) => 'application/json';
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _RegressionHttpResponse extends Stream<List<int>>
    implements HttpClientResponse {
  final List<int> _bytes;
  final _headers = _RegressionHttpHeaders();
  _RegressionHttpResponse(this._bytes);

  @override
  HttpHeaders get headers => _headers;
  @override
  bool get persistentConnection => false;
  @override
  HttpConnectionInfo? get connectionInfo => null;
  @override
  Future<Socket> detachSocket() => throw UnimplementedError();
  @override
  int get statusCode => 200;
  @override
  String get reasonPhrase => 'OK';
  @override
  bool get isRedirect => false;
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  int get contentLength => _bytes.length;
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
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePlatformAuthNotifier extends PlatformAuthNotifier {
  _FakePlatformAuthNotifier() : super() {
    state = PlatformAuthState(
      isAuthenticated: true,
      token: 'test-token',
      user: const {
        'id': 'u-1',
        'full_name': 'Platform Owner',
        'email': 'owner@edushamiit.in',
        'role': 'platform_owner',
      },
      permissions: const {'*'},
    );
  }

  @override
  Future<void> restore() async {}
}

class _FakeSupportSessionNotifier extends SupportSessionNotifier {
  _FakeSupportSessionNotifier() : super() {
    state = const SupportSessionState();
  }

  @override
  Future<void> restoreFromStorage() async {}
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    HttpOverrides.global = _RegressionHttpOverrides();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Admin Mobile UX & Responsiveness Regression Suite', () {
    testWidgets(
      '1. AdminDashboardScreen removes AdminBottomNav and clears bottom 3-button bar',
      (tester) async {
        final viewports = <Size>[
          const Size(320, 640),
          const Size(360, 780),
          const Size(768, 1024),
          const Size(1280, 800),
        ];

        for (final size in viewports) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          final router = GoRouter(
            initialLocation: '/admin',
            routes: [
              ShellRoute(
                builder: (_, __, child) => AdminDashboardScreen(child: child),
                routes: [
                  GoRoute(
                    path: '/admin',
                    builder: (_, __) => Container(
                      key: const ValueKey('admin-child-outlet'),
                      alignment: Alignment.bottomCenter,
                      child: const Text('Bottom Child Action'),
                    ),
                  ),
                ],
              ),
            ],
          );

          await tester.pumpWidget(
            ProviderScope(
              child: MediaQuery(
                data: MediaQueryData(
                  size: size,
                  padding: const EdgeInsets.only(top: 24, bottom: 48),
                  viewPadding: const EdgeInsets.only(top: 24, bottom: 48),
                ),
                child: MaterialApp.router(routerConfig: router),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 250));

          expect(find.byType(AdminBottomNav), findsNothing);
          final outletFinder = find.byKey(const ValueKey('admin-child-outlet'));
          expect(outletFinder, findsOneWidget);

          if (size.width < 1100) {
            final rect = tester.getRect(outletFinder);
            expect(rect.bottom, lessThanOrEqualTo(size.height - 48.0));
          }

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        }
      },
    );

    testWidgets(
      '2. PlatformShellScreen clears bottom 3-button nav bar on mobile',
      (tester) async {
        const size = Size(360, 780);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final router = GoRouter(
          initialLocation: '/platform',
          routes: [
            ShellRoute(
              builder: (_, __, child) => PlatformShellScreen(child: child),
              routes: [
                GoRoute(
                  path: '/platform',
                  builder: (_, __) => Container(
                    key: const ValueKey('platform-child-outlet'),
                    alignment: Alignment.bottomCenter,
                    child: const Text('Platform Bottom Content'),
                  ),
                ),
              ],
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              platformAuthProvider.overrideWith((_) => _FakePlatformAuthNotifier()),
              supportSessionProvider.overrideWith((_) => _FakeSupportSessionNotifier()),
            ],
            child: MediaQuery(
              data: const MediaQueryData(
                size: size,
                padding: EdgeInsets.only(top: 24, bottom: 48),
                viewPadding: EdgeInsets.only(top: 24, bottom: 48),
              ),
              child: MaterialApp.router(routerConfig: router),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));

        final outletFinder = find.byKey(const ValueKey('platform-child-outlet'));
        expect(outletFinder, findsOneWidget);
        final rect = tester.getRect(outletFinder);
        expect(rect.bottom, lessThanOrEqualTo(size.height - 48.0));
      },
    );

    testWidgets(
      '3. EduShamiitScrollBehavior hides horizontal scrollbars on phone/tablet and shows only on desktop',
      (tester) async {
        // Phone & Tablet on Android -> NO horizontal Scrollbar
        for (final size in [const Size(360, 780), const Size(768, 1024)]) {
          debugDefaultTargetPlatformOverride = TargetPlatform.android;
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          bool? detectedDesktop;
          final ctrl = ScrollController();

          await tester.pumpWidget(
            MediaQuery(
              data: MediaQueryData(size: size),
              child: MaterialApp(
                scrollBehavior: const EduShamiitScrollBehavior(),
                home: Scaffold(
                  body: Builder(
                    builder: (ctx) {
                      detectedDesktop =
                          EduShamiitScrollBehavior.isDesktopScreen(ctx);
                      return DesktopHorizontalScrollbar(
                        controller: ctrl,
                        child: SingleChildScrollView(
                          controller: ctrl,
                          scrollDirection: Axis.horizontal,
                          child: const SizedBox(width: 1200, height: 80),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          expect(detectedDesktop, isFalse);
          expect(find.byType(Scrollbar), findsNothing);

          ctrl.dispose();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          debugDefaultTargetPlatformOverride = null;
        }

        // Desktop Windows >= 900 -> horizontal Scrollbar IS rendered
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        const desktopSize = Size(1280, 800);
        tester.view.physicalSize = desktopSize;
        tester.view.devicePixelRatio = 1.0;
        final desktopCtrl = ScrollController();

        try {
          bool? detectedDesktop;
          await tester.pumpWidget(
            MediaQuery(
              data: const MediaQueryData(size: desktopSize),
              child: MaterialApp(
                scrollBehavior: const EduShamiitScrollBehavior(),
                home: Scaffold(
                  body: Builder(
                    builder: (ctx) {
                      detectedDesktop =
                          EduShamiitScrollBehavior.isDesktopScreen(ctx);
                      return DesktopHorizontalScrollbar(
                        controller: desktopCtrl,
                        child: SingleChildScrollView(
                          controller: desktopCtrl,
                          scrollDirection: Axis.horizontal,
                          child: const SizedBox(width: 1800, height: 80),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          expect(detectedDesktop, isTrue);
          expect(find.byType(Scrollbar), findsAtLeastNWidgets(1));

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        } finally {
          desktopCtrl.dispose();
          debugDefaultTargetPlatformOverride = null;
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        }
      },
    );

    testWidgets(
      '4. AppPaginationBar renders cleanly on small phones and paginates on tap',
      (tester) async {
        int currentPage = 1;
        for (final size in [
          const Size(320, 640),
          const Size(360, 780),
          const Size(1280, 800),
        ]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            MediaQuery(
              data: MediaQueryData(size: size),
              child: MaterialApp(
                home: Scaffold(
                  body: StatefulBuilder(
                    builder: (_, setS) => AppPaginationBar(
                      currentPage: currentPage,
                      totalItems: 45,
                      pageSize: 10,
                      itemLabel: 'records',
                      onPageChanged: (p) => setS(() => currentPage = p),
                      onPageSizeChanged: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);

          if (size.width == 360) {
            await tester.tap(find.text('2'));
            await tester.pump();
            expect(currentPage, equals(2));
          }

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        }
      },
    );

    testWidgets(
      '5. Keyboard-safe Popups (ResponsiveInsetPadding & AppModalSheetWrapper) do not overflow when keyboard is open',
      (tester) async {
        const size = Size(320, 640);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: size,
              viewInsets: EdgeInsets.only(bottom: 280),
            ),
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => Column(
                    children: [
                      ElevatedButton(
                        onPressed: () {
                          showDialog(
                            context: ctx,
                            builder: (_) => AlertDialog(
                              insetPadding: const ResponsiveInsetPadding(),
                              title: const Text('Edit Record'),
                              content: SingleChildScrollView(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: List.generate(
                                    6,
                                    (i) => Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: TextField(
                                        decoration: InputDecoration(
                                          labelText: 'Field $i',
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx),
                                  child: const Text('Save'),
                                ),
                              ],
                            ),
                          );
                        },
                        child: const Text('Open Dialog'),
                      ),
                      ElevatedButton(
                        onPressed: () {
                          showModalBottomSheet(
                            context: ctx,
                            isScrollControlled: true,
                            backgroundColor: Colors.transparent,
                            builder: (_) => AppModalSheetWrapper(
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.all(16),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: List.generate(
                                    6,
                                    (i) => TextField(
                                      decoration: InputDecoration(
                                        labelText: 'Sheet Field $i',
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                        child: const Text('Open Sheet'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Dialog'));
        await tester.pumpAndSettle();
        expect(find.text('Edit Record'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Sheet'));
        await tester.pumpAndSettle();
        expect(find.text('Sheet Field 0'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '6. LiveChatSupportScreen mobile opens full-screen chat with endDrawer and handles IME cleanly',
      (tester) async {
        const size = Size(360, 780);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          const ProviderScope(
            child: MediaQuery(
              data: MediaQueryData(
                size: size,
                padding: EdgeInsets.only(top: 24, bottom: 48),
                viewPadding: EdgeInsets.only(top: 24, bottom: 48),
              ),
              child: MaterialApp(
                home: LiveChatSupportScreen(initialConversationId: 'conv-1'),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 350));
        expect(tester.takeException(), isNull);

        // Mobile Inbox Mode with IME open (searching inbox)
        await tester.pumpWidget(
          const ProviderScope(
            child: MediaQuery(
              data: MediaQueryData(
                size: size,
                viewInsets: EdgeInsets.only(bottom: 280),
              ),
              child: MaterialApp(
                home: LiveChatSupportScreen(initialConversationId: 'conv-1'),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.takeException(), isNull);

        // Tap conversation to enter full-screen WhatsApp-style mobile chat
        await tester.pumpWidget(
          const ProviderScope(
            child: MediaQuery(
              data: MediaQueryData(
                size: size,
                padding: EdgeInsets.only(top: 24, bottom: 48),
                viewPadding: EdgeInsets.only(top: 24, bottom: 48),
              ),
              child: MaterialApp(
                home: LiveChatSupportScreen(initialConversationId: 'conv-1'),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));
        await tester.tap(find.text('Aarav Sharma').first);
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
        expect(find.byIcon(Icons.info_outline_rounded), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Mobile Full-Screen Chat with IME open
        await tester.pumpWidget(
          const ProviderScope(
            child: MediaQuery(
              data: MediaQueryData(
                size: size,
                viewInsets: EdgeInsets.only(bottom: 280),
              ),
              child: MaterialApp(
                home: LiveChatSupportScreen(initialConversationId: 'conv-1'),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '7. PlatformMessagesScreen switches to full-screen thread on mobile and clears IME cleanly',
      (tester) async {
        const size = Size(360, 780);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              platformAuthProvider.overrideWith((_) => _FakePlatformAuthNotifier()),
            ],
            child: const MediaQuery(
              data: MediaQueryData(
                size: size,
                padding: EdgeInsets.only(top: 24, bottom: 48),
                viewPadding: EdgeInsets.only(top: 24, bottom: 48),
              ),
              child: MaterialApp(
                home: Scaffold(body: PlatformMessagesScreen()),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.text('Platform Team Direct Messages'), findsOneWidget);
        expect(find.text('Incident Bridge #42'), findsOneWidget);

        await tester.tap(find.text('Incident Bridge #42'));
        await tester.pumpAndSettle();

        // Full-screen mobile chat hides page header
        expect(find.text('Platform Team Direct Messages'), findsNothing);
        expect(tester.takeException(), isNull);

        // Simulate keyboard open inside active mobile thread
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              platformAuthProvider.overrideWith((_) => _FakePlatformAuthNotifier()),
            ],
            child: const MediaQuery(
              data: MediaQueryData(
                size: size,
                viewInsets: EdgeInsets.only(bottom: 280),
              ),
              child: MaterialApp(
                home: Scaffold(body: PlatformMessagesScreen()),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '8. PublicSupportShell and PublicSupportChatWidget clamp height and stay above soft keyboard',
      (tester) async {
        const size = Size(360, 780);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          const MediaQuery(
            data: MediaQueryData(
              size: size,
              padding: EdgeInsets.only(top: 24, bottom: 48),
              viewPadding: EdgeInsets.only(top: 24, bottom: 48),
            ),
            child: MaterialApp(
              home: PublicSupportShell(
                currentPath: '/',
                child: Scaffold(body: Center(child: Text('Landing Body'))),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));

        // Tap floating launcher to expand pre-chat contact gate
        await tester.tap(find.byIcon(Icons.chat_bubble_rounded));
        await tester.pumpAndSettle();
        expect(find.text("Need Help? Let's Chat!"), findsOneWidget);

        // Now simulate soft keyboard opening (300dp viewInsets.bottom)
        await tester.pumpWidget(
          const MediaQuery(
            data: MediaQueryData(
              size: size,
              padding: EdgeInsets.only(top: 24),
              viewPadding: EdgeInsets.only(top: 24, bottom: 48),
              viewInsets: EdgeInsets.only(bottom: 300),
            ),
            child: MaterialApp(
              home: PublicSupportShell(
                currentPath: '/',
                child: Scaffold(body: Center(child: Text('Landing Body'))),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));

        final chatPanelFinder = find.byType(PublicSupportChatWidget);
        expect(chatPanelFinder, findsOneWidget);
        final panelRect = tester.getRect(chatPanelFinder);
        expect(panelRect.top, greaterThanOrEqualTo(0.0));
        expect(panelRect.bottom, lessThanOrEqualTo(size.height - 300.0));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
