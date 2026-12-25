import 'package:edu_shamiit_admin/screens/admin_search_catalog.dart';
import 'package:edu_shamiit_admin/screens/dashboard_screen.dart';
import 'package:edu_shamiit_admin/screens/role_dashboards/super_admin_dashboard_screen.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('AdminDashboardScreen renders unified Desktop Common Top Bar & opens Global Search Palette without duplicate dashboard search bar', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final container = ProviderContainer();
    addTearDown(container.dispose);

    final router = GoRouter(
      initialLocation: '/admin/dashboard',
      routes: [
        ShellRoute(
          builder: (_, __, child) => AdminDashboardScreen(child: child),
          routes: [
            GoRoute(
              path: '/admin/dashboard',
              builder: (_, __) => SuperAdminDashboardScreen(
                initialData: {
                  'overview': {
                    'total_students': 420,
                    'total_teachers': 35,
                    'active_courses': 18,
                    'total_revenue': 1250000,
                    'pending_fees': 42000,
                    'attendance_rate': 94.5,
                  },
                },
              ),
            ),
            GoRoute(
              path: '/admin/users',
              builder: (_, __) => const Scaffold(body: Text('Users Screen Ready')),
            ),
          ],
        ),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // Common Desktop Top Bar renders Global Search Trigger, Keyboard Shortcuts button & Zoom pill cleanly
    expect(find.byType(TopHeaderGlobalSearchTrigger), findsOneWidget);
    expect(find.byType(TopBarDisplayMenuButton), findsOneWidget);
    expect(find.byTooltip('Keyboard Shortcuts (?)'), findsOneWidget);

    await tester.tap(find.byTooltip('Keyboard Shortcuts (?)'));
    await tester.pumpAndSettle();
    expect(find.byType(TopBarShortcutsDialog), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(TopHeaderGlobalSearchTrigger));
    await tester.pumpAndSettle();

    expect(find.byType(GlobalSearchPaletteDialog), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'User Management');
    await tester.pumpAndSettle();

    expect(find.text('User Management'), findsWidgets);
    await tester.tap(find.text('User Management').last);
    await tester.pumpAndSettle();
    expect(find.text('Users Screen Ready'), findsOneWidget);
  });

  test('Admin & Student search catalogs expose valid portal routes', () {
    final adm = buildAdminSearchCatalog();
    final stu = buildStudentSearchCatalog();
    expect(adm.isNotEmpty, true);
    expect(stu.isNotEmpty, true);
    expect(adm.every((e) => e.route.startsWith('/admin/')), true);
    expect(stu.every((e) => e.route.startsWith('/student/')), true);
  });

  testWidgets('ResizableTable with FlexColumnWidth Status/Date columns renders without ArgumentError', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            child: ResizableTable(
              columnWidths: const {
                0: FlexColumnWidth(2),
                1: FlexColumnWidth(3),
                2: FlexColumnWidth(2),
                3: FlexColumnWidth(2),
                4: FlexColumnWidth(3),
              },
              children: const [
                TableRow(
                  children: [
                    Text('Activity'),
                    Text('Description'),
                    Text('IP Address'),
                    Text('Status'),
                    Text('Date & Time'),
                  ],
                ),
                TableRow(
                  children: [
                    Text('Login'),
                    Text('Signed in via password'),
                    Text('127.0.0.1'),
                    Text('Success'),
                    Text('Dec 24, 2026'),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Signed in via password'), findsOneWidget);
  });
}
