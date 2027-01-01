import 'dart:ui' show PointerDeviceKind;
import 'package:edu_shamiit_admin/app_router.dart';
import 'package:edu_shamiit_admin/screens/admin_search_catalog.dart';
import 'package:edu_shamiit_admin/screens/dashboard_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/quick_access/approvals_inbox_screen.dart';
import 'package:edu_shamiit_admin/student/shared/widgets/student_shell_scaffold.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAdminAuthNotifier extends AuthNotifier {
  _FakeAdminAuthNotifier(super.ref) {
    state = AuthState(
      isAuthenticated: true,
      role: UserRole.admin,
      token: 'fake-admin-token',
      userData: const {
        'id': '00000000-0000-0000-0000-000000000055',
        'full_name': 'Granted Staff Admin',
        'role': 'custom_approvals_only',
        'institute_id': '11111111-1111-1111-1111-111111111111',
      },
    );
  }

  @override
  Future<void> initialize() async {}
}

class _FixedPermissionNotifier extends PermissionNotifier {
  _FixedPermissionNotifier(PermissionState initial) : super() {
    state = initial;
  }

  @override
  Future<void> load({String? instituteId, bool force = false}) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ApiService.isPlatformMode = false;
    ApiService.platformUser = null;
  });

  group('Admin RBAC Migration 092 Integration', () {
    testWidgets(
        'Newly granted Approvals-only Admin user lands on /admin/approvals when opening /dashboard instead of being bounced to dead-end',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final grantedPerm = PermissionState.fromJson({
        'role_name': 'custom_approvals_only',
        'role_code': 'CUSTOM_APPROVALS',
        'is_system_root': false,
        'portal_access': 'ADMIN',
        'allowed_keys': [
          'approvals.screen.main.view',
          'approvals.screen.main.read',
        ],
        'denied_keys': <String>[],
        'screens': ['approvals.main'],
        'tabs': <String>[],
        'routes': ['/admin/approvals'],
      });

      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith((ref) => _FakeAdminAuthNotifier(ref)),
          roleProvider.overrideWith((_) => RoleNotifier()..setRole(UserRole.admin)),
          permissionProvider.overrideWith((_) => _FixedPermissionNotifier(grantedPerm)),
        ],
      );
      addTearDown(container.dispose);

      final router = container.read(routerProvider);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: router,
            theme: getStudentTheme(brightness: Brightness.light),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      router.go('/dashboard');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(AdminApprovalsInboxScreen), findsOneWidget);
    });

    test('adminSearchCatalog filters out unpermitted screens and keeps granted tabs', () {
      final perm = PermissionState.fromJson({
        'role_name': 'cms_editor',
        'is_system_root': false,
        'allowed_keys': [
          'website_cms.screen.main.view',
          'website_cms.screen.main.tab.pages.view',
          'roles_permissions.screen.main.view',
          'roles_permissions.screen.main.tab.roles_list.view',
        ],
        'denied_keys': [
          'roles_permissions.screen.main.tab.user_overrides.view',
        ],
      });

      final visibleIds = buildAdminSearchCatalog()
          .where((e) => e.permission == null || perm.hasPermission(e.permission!))
          .map((e) => e.id)
          .toSet();

      expect(visibleIds.contains('adm_website_pages'), isTrue);
      expect(visibleIds.contains('adm_roles'), isTrue);
      expect(visibleIds.contains('adm_roles_overrides'), isFalse);
      expect(visibleIds.contains('adm_fees'), isFalse);
    });

    testWidgets(
        'AdminDashboardScreen renders reorganized domain sections, PINNED shortcuts, Fold Sections & Expand menus without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final rootPerm = PermissionState.fromJson({
        'role_name': 'super_admin',
        'role_code': 'SUPER_ADMIN',
        'is_system_root': true,
        'portal_access': 'ADMIN',
        'allowed_keys': const <String>[],
        'denied_keys': const <String>[],
      });

      final router = GoRouter(
        initialLocation: '/admin/dashboard',
        routes: [
          ShellRoute(
            builder: (_, __, child) => AdminDashboardScreen(child: child),
            routes: [
              GoRoute(
                path: '/admin/dashboard',
                builder: (_, __) => const Scaffold(body: Text('AdminDashboardBody')),
              ),
              GoRoute(
                path: '/admin/approvals',
                builder: (_, __) => const Scaffold(body: Text('AdminApprovalsBody')),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith((ref) => _FakeAdminAuthNotifier(ref)),
            roleProvider.overrideWith((_) => RoleNotifier()..setRole(UserRole.superAdmin)),
            permissionProvider.overrideWith((_) => _FixedPermissionNotifier(rootPerm)),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            theme: getStudentTheme(brightness: Brightness.light),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(tester.takeException(), isNull);
      expect(find.text('PINNED'), findsNothing);
      expect(find.text('WORKSPACE & COMMAND'), findsOneWidget);
      expect(find.text('ACADEMICS & LEARNING'), findsOneWidget);
      expect(find.text('Fold Sections'), findsOneWidget);
      expect(find.text('Expand menus'), findsOneWidget);
      expect(find.text('Ctrl+K'), findsWidgets);

      await tester.tap(find.text('Fold Sections'));
      await tester.pump();
      expect(find.text('Open Sections'), findsOneWidget);
      // Active section stays visible even when sections are folded
      expect(find.text('WORKSPACE & COMMAND'), findsOneWidget);
      expect(find.text('My Approvals'), findsOneWidget);

      await tester.tap(find.text('Open Sections'));
      await tester.pump();
      expect(find.text('Fold Sections'), findsOneWidget);

      // Hover My Approvals tile and pin it to top PINNED section
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: tester.getCenter(find.text('My Approvals').first));
      addTearDown(gesture.removePointer);
      await tester.pump();
      await tester.tap(find.byIcon(Icons.star_outline_rounded).first);
      await tester.pump();
      expect(find.text('PINNED'), findsOneWidget);

      await tester.tap(find.text('Expand menus'));
      await tester.pump();
      expect(find.text('Collapse menus'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'Vault');
      await tester.pump();
      expect(find.text('Vault Secrets'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'StudentShellScaffold renders domain sections, PINNED shortcuts, search & Fold Sections without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final studentPerm = PermissionState.fromJson({
        'role_name': 'student',
        'role_code': 'STUDENT',
        'is_system_root': false,
        'portal_access': 'STUDENT',
        'allowed_keys': const <String>[],
        'denied_keys': const <String>[],
        'routes': const [
          '/student/dashboard',
          '/student/lms',
          '/student/live-classes',
          '/student/exams',
          '/student/fees',
          '/student/messaging',
          '/student/profile',
        ],
      });

      final router = GoRouter(
        initialLocation: '/student/dashboard',
        routes: [
          ShellRoute(
            builder: (_, state, child) => StudentShellScaffold(
              location: state.uri.toString(),
              child: child,
            ),
            routes: [
              GoRoute(
                path: '/student/dashboard',
                builder: (_, __) => const Scaffold(body: Text('StudentDashboardBody')),
              ),
              GoRoute(
                path: '/student/lms',
                builder: (_, __) => const Scaffold(body: Text('StudentLmsBody')),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith((ref) => _FakeAdminAuthNotifier(ref)),
            roleProvider.overrideWith((_) => RoleNotifier()..setRole(UserRole.student)),
            permissionProvider.overrideWith((_) => _FixedPermissionNotifier(studentPerm)),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            theme: getStudentTheme(brightness: Brightness.light),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(tester.takeException(), isNull);
      expect(find.text('PINNED'), findsNothing);
      expect(find.text('WORKSPACE & LEARNING'), findsOneWidget);
      expect(find.text('EXAMS & PROGRESS'), findsOneWidget);
      expect(find.text('Fold Sections'), findsOneWidget);
      expect(find.text('Ctrl+K'), findsWidgets);

      await tester.tap(find.text('Fold Sections'));
      await tester.pump();
      expect(find.text('Open Sections'), findsOneWidget);
      // Active section stays visible even when sections are folded
      expect(find.text('LMS (Learning)'), findsOneWidget);

      // Hover LMS tile and pin it to top PINNED section
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: tester.getCenter(find.text('LMS (Learning)').first));
      addTearDown(gesture.removePointer);
      await tester.pump();
      await tester.tap(find.byIcon(Icons.star_outline_rounded).first);
      await tester.pump();
      expect(find.text('PINNED'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, 'Fees');
      await tester.pump();
      expect(find.text('FEES & CAMPUS LIFE'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
