import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FixedPermissionNotifier extends PermissionNotifier {
  _FixedPermissionNotifier(PermissionState initial) : super() {
    state = initial;
  }

  @override
  Future<void> load({String? instituteId, bool force = false}) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ApiService.isPlatformMode = false;
    ApiService.platformUser = null;
  });

  tearDown(() {
    ApiService.isPlatformMode = false;
    ApiService.platformUser = null;
  });

  group('Migration 092 Admin RBAC State & Redirect Resolution', () {
    test('Admin read-only role permits views/tabs but blocks CUD and obeys DENY > ALLOW', () {
      final perm = PermissionState.fromJson({
        'role_name': 'auditor_custom',
        'role_code': 'AUDITOR_CUSTOM',
        'is_system_root': false,
        'allowed_keys': [
          'website_cms.screen.main.view',
          'website_cms.screen.main.read',
          'website_cms.screen.main.tab.pages.view',
          'website_cms.screen.main.tab.cms_dashboard.view',
          'approvals.screen.main.view',
          'approvals.screen.main.read',
          'approvals.screen.main.update',
        ],
        'denied_keys': [
          'website_cms.screen.main.tab.cms_dashboard.view',
          'approvals.screen.main.update',
        ],
        'screens': ['website_cms.main', 'approvals.main'],
        'tabs': [
          'website_cms.screen.main.tab.pages.view',
          'website_cms.screen.main.tab.cms_dashboard.view',
        ],
        'routes': ['/admin/website', '/admin/approvals'],
        'crud': {
          'website_cms.main': ['read'],
          'approvals.main': ['read'],
        },
      });

      expect(perm.canViewScreen('website_cms.screen.main.view'), isTrue);
      expect(perm.canRead('website_cms.screen.main'), isTrue);
      expect(perm.canCreate('website_cms.screen.main'), isFalse);
      expect(perm.canUpdate('website_cms.screen.main'), isFalse);
      expect(perm.canDelete('website_cms.screen.main'), isFalse);

      // DENY beats ALLOW on both tab and CRUD action
      expect(perm.canViewTab('website_cms.screen.main.tab.pages.view'), isTrue);
      expect(perm.canViewTab('website_cms.screen.main.tab.cms_dashboard.view'), isFalse);
      expect(perm.canUpdate('approvals.screen.main'), isFalse);

      // Dashboard is not granted, so firstPermittedRoute lands directly on /admin/approvals or /admin/website
      expect(perm.canAccessRoute('/admin/dashboard'), isFalse);
      expect(
        perm.firstPermittedRoute(const ['/admin/dashboard', '/admin/approvals', '/admin/website']),
        anyOf('/admin/approvals', '/admin/website'),
      );
    });

    test('Partner owner with partner_id is scoped and cannot claim global root', () {
      final partnerOwner = PlatformRbacHelper.fromUser({
        'id': '00000000-0000-0000-0000-000000000099',
        'partner_id': '11111111-1111-1111-1111-111111111111',
        'is_platform_owner': true,
        'is_root_platform_owner': false,
        'permissions': [
          'platform.roles.screen.main.view',
          'platform.roles.screen.main.tab.roles_list.view',
          'platform.roles.screen.main.read',
        ],
        'denied_keys': ['platform.vault.screen.main.view'],
        'screens': ['roles.main'],
        'tabs': ['platform.roles.screen.main.tab.roles_list.view'],
        'routes': ['/platform/roles'],
      });

      expect(partnerOwner.isRootPlatformOwner, isFalse);
      expect(partnerOwner.canViewScreen('platform.roles.screen.main.view'), isTrue);
      expect(partnerOwner.canViewTab('platform.roles.screen.main.tab.roles_list.view'), isTrue);
      expect(partnerOwner.canViewTab('platform.roles.screen.main.tab.user_overrides.view'), isFalse);
      expect(partnerOwner.canCreate('platform.roles.screen.main'), isFalse);
      expect(partnerOwner.canViewScreen('platform.vault.screen.main.view'), isFalse);
      expect(partnerOwner.firstPermittedRoute(), equals('/platform/roles?tab=0'));
    });
  });

  group('PermissionGate dual-mode widget enforcement', () {
    testWidgets('hides create button for read-only Admin user and shows when granted', (tester) async {
      final roState = PermissionState.fromJson({
        'role_name': 'readonly_admin',
        'is_system_root': false,
        'allowed_keys': ['website_cms.screen.main.view', 'website_cms.screen.main.read'],
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            permissionProvider.overrideWith((_) => _FixedPermissionNotifier(roState)),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  PermissionGate(
                    permissionKey: 'website_cms.screen.main.read',
                    child: Text('READ_WIDGET'),
                  ),
                  PermissionGate(
                    permissionKey: 'website_cms.screen.main.create',
                    child: Text('CREATE_BUTTON'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('READ_WIDGET'), findsOneWidget);
      expect(find.text('CREATE_BUTTON'), findsNothing);
    });

    testWidgets('enforces Partner RBAC in platform mode via UnifiedRbacAccessor / PermissionGate', (tester) async {
      ApiService.isPlatformMode = true;
      ApiService.platformUser = {
        'id': '00000000-0000-0000-0000-000000000088',
        'partner_id': '11111111-1111-1111-1111-111111111111',
        'is_platform_owner': false,
        'is_root_platform_owner': false,
        'permissions': [
          'platform.roles.screen.main.view',
          'platform.roles.screen.main.read',
        ],
        'denied_keys': ['platform.roles.feature.publish'],
      };

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformUserRbacProvider.overrideWith((_) => ApiService.platformUser),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  PermissionGate(
                    permissionKey: 'roles_permissions.screen.main.read',
                    platformPermissionKey: 'platform.roles.screen.main.read',
                    child: Text('PARTNER_READ_OK'),
                  ),
                  PermissionGate(
                    permissionKey: 'roles_permissions.feature.publish',
                    platformPermissionKey: 'platform.roles.feature.publish',
                    child: Text('PARTNER_PUBLISH_HIDDEN'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('PARTNER_READ_OK'), findsOneWidget);
      expect(find.text('PARTNER_PUBLISH_HIDDEN'), findsNothing);
    });
  });
}
