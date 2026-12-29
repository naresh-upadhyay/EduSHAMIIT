import 'package:edu_shamiit_admin/app_router.dart';
import 'package:edu_shamiit_admin/screens/admin_search_catalog.dart';
import 'package:edu_shamiit_admin/screens/modules/quick_access/approvals_inbox_screen.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
  });
}
