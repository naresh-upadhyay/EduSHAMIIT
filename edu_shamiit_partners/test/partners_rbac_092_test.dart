import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_partners/app_router.dart';
import 'package:edu_shamiit_partners/platform/partner_search_catalog.dart';
import 'package:edu_shamiit_partners/platform/platform_providers.dart';
import 'package:edu_shamiit_partners/platform/platform_shell_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_compliance_screen.dart';

class _FakePartnersAuthNotifier extends PlatformAuthNotifier {
  _FakePartnersAuthNotifier(PlatformAuthState initial) : super() {
    state = initial;
  }

  @override
  Future<void> restore() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await CacheService().init();
  });

  tearDown(() {
    ApiService.isPlatformMode = false;
    ApiService.platformUser = null;
  });

  testWidgets(
      'Granted Compliance-only partner staff lands on /platform/compliance instead of bouncing from dashboard',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final staffUser = <String, dynamic>{
      'id': '00000000-0000-0000-0000-000000000077',
      'email': 'compliance@partner.local',
      'full_name': 'Compliance Officer',
      'partner_id': '11111111-1111-1111-1111-111111111111',
      'is_platform_owner': false,
      'is_root_platform_owner': false,
      'permissions': [
        'platform.compliance.screen.main.view',
        'platform.compliance.screen.main.tab.data_requests.view',
      ],
      'denied_keys': <String>[],
      'screens': ['compliance.main'],
      'tabs': ['platform.compliance.screen.main.tab.data_requests.view'],
      'routes': ['/platform/compliance'],
    };

    final container = ProviderContainer(
      overrides: [
        platformAuthProvider.overrideWith(
          (_) => _FakePartnersAuthNotifier(
            PlatformAuthState(
              isAuthenticated: true,
              isPlatformOwner: false,
              user: staffUser,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final router = container.read(partnersRouterProvider);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    // Must not get stuck in a loop at /platform/dashboard; must land on Compliance
    expect(find.byType(PlatformComplianceScreen), findsOneWidget);

    // Navigating to unpermitted Vault redirects safely to first permitted route, not login/dead-end
    router.go('/platform/vault');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(PlatformComplianceScreen), findsOneWidget);

    // Navigating to Profile (always permitted self route) succeeds
    router.go('/platform/profile');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(MyProfileScreen), findsOneWidget);
  });

  test('PartnerSearchCatalog filters entries strictly against PlatformRbacHelper', () {
    final helper = PlatformRbacHelper.fromUser({
      'id': '00000000-0000-0000-0000-000000000066',
      'partner_id': '11111111-1111-1111-1111-111111111111',
      'is_platform_owner': false,
      'is_root_platform_owner': false,
      'permissions': [
        'platform.roles.screen.main.view',
        'platform.roles.screen.main.tab.roles_list.view',
        'platform.approvals.screen.main.view',
      ],
      'denied_keys': ['platform.roles.screen.main.tab.user_overrides.view'],
    });

    final visible = buildPartnerSearchCatalog()
        .where((e) => e.permission == null || helper.hasPermission(e.permission!))
        .map((e) => e.id)
        .toSet();

    expect(visible.contains('prt_roles'), isTrue);
    expect(visible.contains('prt_approvals'), isTrue);
    expect(visible.contains('prt_roles_overrides'), isFalse);
    expect(visible.contains('prt_vault'), isFalse);
    expect(visible.contains('prt_infra'), isFalse);
  });

  testWidgets(
      'PlatformShellScreen supports PINNED shortcuts, Fold Sections / Open Sections & zero overflow',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final ownerUser = <String, dynamic>{
      'id': '00000000-0000-0000-0000-000000000001',
      'email': 'owner@partner.local',
      'full_name': 'Partner Owner',
      'partner_id': '11111111-1111-1111-1111-111111111111',
      'is_platform_owner': true,
      'is_root_platform_owner': true,
    };

    final router = GoRouter(
      initialLocation: '/platform/dashboard',
      routes: [
        ShellRoute(
          builder: (_, __, child) => PlatformShellScreen(child: child),
          routes: [
            GoRoute(
              path: '/platform/dashboard',
              builder: (_, __) => const Scaffold(body: Text('PartnerDashboardBody')),
            ),
            GoRoute(
              path: '/platform/approvals',
              builder: (_, __) => const Scaffold(body: Text('PartnerApprovalsBody')),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          platformAuthProvider.overrideWith(
            (_) => _FakePartnersAuthNotifier(
              PlatformAuthState(
                isAuthenticated: true,
                isPlatformOwner: true,
                user: ownerUser,
              ),
            ),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(tester.takeException(), isNull);
    expect(find.text('PINNED'), findsNothing);
    expect(find.text('COMMAND CENTER'), findsOneWidget);
    expect(find.text('TENANTS & MODULES'), findsOneWidget);
    expect(find.text('Fold Sections'), findsOneWidget);
    expect(find.text('Expand menus'), findsOneWidget);
    expect(find.text('Ctrl+K'), findsOneWidget);

    await tester.tap(find.text('Fold Sections'));
    await tester.pump();
    expect(find.text('Open Sections'), findsOneWidget);
    // Active COMMAND CENTER section stays expanded when sections are folded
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

    await tester.enterText(find.byType(TextField).first, 'Vault');
    await tester.pump();
    expect(find.text('Vault Secrets'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
