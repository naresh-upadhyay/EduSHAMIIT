import 'dart:convert';
import 'package:edu_shamiit_partners/platform/platform_providers.dart';
import 'package:edu_shamiit_partners/platform/platform_shell_screen.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_compliance_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_data_backups_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_login_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_analytics_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_config_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_institute_detail_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_institute_register_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_institutes_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_subscriptions_screen.dart';
import 'package:edu_shamiit_core/screens/work_management/utils/work_filter_helper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestPlatformAuthNotifier extends PlatformAuthNotifier {
  _TestPlatformAuthNotifier(PlatformAuthState initial) : super() {
    state = initial;
  }

  @override
  Future<void> restore() async {
    // Keep deterministic test state without hitting SharedPreferences/API.
  }
}

class _TestSupportSessionNotifier extends SupportSessionNotifier {
  _TestSupportSessionNotifier(SupportSessionState initial) : super() {
    state = initial;
  }

  @override
  Future<void> restoreFromStorage() async {}

  @override
  Future<void> endSessionRemote({String? reason}) async {
    state = const SupportSessionState();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('PlatformAuthState RBAC & Isolation', () {
    test('PLATFORM_OWNER grants all platform permissions', () {
      const owner = PlatformAuthState(
        isAuthenticated: true,
        isPlatformOwner: true,
        permissions: {},
        user: {
          'full_name': 'Root Owner',
          'email': 'owner@edushamiit.com',
          'roles': [
            {'code': 'PLATFORM_OWNER', 'display_name': 'Platform Owner'},
          ],
        },
      );
      expect(owner.hasPermission('platform.institutes.create'), isTrue);
      expect(owner.hasPermission('platform.users.manage'), isTrue);
      expect(owner.primaryRoleName, 'Platform Owner');
    });

    test('AUDITOR grants only assigned read permissions', () {
      const auditor = PlatformAuthState(
        isAuthenticated: true,
        isPlatformOwner: false,
        permissions: {'platform.audit.read', 'platform.compliance.read'},
        user: {
          'full_name': 'Compliance Auditor',
          'email': 'auditor@edushamiit.com',
          'roles': [
            {'code': 'AUDITOR', 'display_name': 'Auditor'},
          ],
        },
      );
      expect(auditor.hasPermission('platform.audit.read'), isTrue);
      expect(auditor.hasPermission('platform.institutes.create'), isFalse);
      expect(auditor.hasAnyPermission(['platform.users.manage', 'platform.compliance.read']), isTrue);
      expect(auditor.primaryRoleName, 'Auditor');
    });
  });

  group('Platform UI Components', () {
    testWidgets('PlatformLoginScreen renders standard login and validates inputs', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAuthProvider.overrideWith(
              (ref) => _TestPlatformAuthNotifier(const PlatformAuthState()),
            ),
          ],
          child: const MaterialApp(
            home: PlatformLoginScreen(),
          ),
        ),
      );

      expect(find.text('EduSHAMIIT Partners'), findsOneWidget);
      final submitBtn = find.text('Sign In to Platform Console');
      expect(submitBtn, findsOneWidget);

      await tester.ensureVisible(submitBtn);
      await tester.pump();
      await tester.tap(submitBtn);
      await tester.pump();
      expect(find.text('Enter a valid email'), findsOneWidget);
      expect(find.text('Password required'), findsOneWidget);
    });

    testWidgets('PlatformLoginScreen switches cleanly to MFA TOTP verification step', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAuthProvider.overrideWith(
              (ref) => _TestPlatformAuthNotifier(
                const PlatformAuthState(mfaRequired: true, mfaToken: 'temp-mfa-token'),
              ),
            ),
          ],
          child: const MaterialApp(
            home: PlatformLoginScreen(),
          ),
        ),
      );

      expect(find.text('Authenticator TOTP or Backup Code'), findsOneWidget);
      expect(find.text('Verify MFA & Sign In'), findsOneWidget);
    });

    testWidgets('SupportSessionBanner displays active session warning, countdown, and End button', (tester) async {
      bool ended = false;
      final now = DateTime.now().add(const Duration(minutes: 12, seconds: 5));
      final notifier = _TestSupportSessionNotifier(
        SupportSessionState(
          isActive: true,
          sessionId: 'sess-123',
          sessionCode: 'SUP-901',
          instituteId: 'institute-a',
          instituteName: 'Alpha Academy',
          actorName: 'Support Agent',
          reason: 'Diagnose attendance sync',
          permissions: const ['students.read', 'attendance.read'],
          expiresAt: now,
          remainingSeconds: 725,
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            supportSessionProvider.overrideWith((ref) => notifier),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SupportSessionBanner(
                onEnded: () => ended = true,
              ),
            ),
          ),
        ),
      );

      expect(find.textContaining('AUDITED SUPPORT SESSION ACTIVE'), findsOneWidget);
      expect(find.textContaining('Alpha Academy'), findsOneWidget);
      expect(find.textContaining('End Support Session'), findsOneWidget);
      await tester.tap(find.textContaining('End Support Session'));
      await tester.pump();
      expect(ended, isTrue);
    });

    testWidgets('PlatformWidgets render KPI cards, badges, and section cards on desktop & mobile', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  PlatformPageHeader(
                    eyebrow: 'SaaS Control Plane',
                    title: 'Institute Directory',
                    subtitle: 'Manage multi-tenant institutes',
                    icon: Icons.apartment_rounded,
                  ),
                  PlatformKpiCard(
                    label: 'Active Institutes',
                    value: '42',
                    sublabel: '98% Healthy',
                    icon: Icons.school_rounded,
                    color: Color(0xFF10B981),
                  ),
                  PlatformSectionCard(
                    title: 'Recent Activity',
                    child: PlatformStatusBadge('pending_approval'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.text('Institute Directory'), findsOneWidget);
      expect(find.text('Active Institutes'), findsOneWidget);
      expect(find.text('42'), findsOneWidget);
      expect(find.text('PENDING APPROVAL'), findsOneWidget);
    });

    testWidgets('PlatformInstituteRegisterScreen renders form sections without overflow on narrow mobile viewport', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAuthProvider.overrideWith(
              (ref) => _TestPlatformAuthNotifier(const PlatformAuthState(isAuthenticated: true, isPlatformOwner: true)),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: PlatformInstituteRegisterScreen(),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.textContaining('Register'), findsWidgets);
    });

    test('UserAppearanceNotifier defaults to Light theme with Emerald Green (#10B981)', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final state = container.read(userAppearanceProvider);
      expect(state.themeMode, 'Light');
      expect(state.primaryColorHex, '#10B981');
      expect(resolveThemeMode(state.themeMode), ThemeMode.light);
    });

    testWidgets('PlatformPaginationBar renders page summary and fires page callbacks', (tester) async {
      int? jumped;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlatformPaginationBar(
              total: 45,
              page: 2,
              pageSize: 15,
              onPageChanged: (p) => jumped = p,
            ),
          ),
        ),
      );
      expect(find.textContaining('Showing 16–30 of 45'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.chevron_right_rounded));
      expect(jumped, 3);
    });

    test('ApiService.rewriteEndpoint isolates shared screen requests in Platform mode', () {
      addTearDown(() => ApiService.isPlatformMode = false);
      ApiService.isPlatformMode = false;
      expect(ApiService.rewriteEndpoint('/chat/sessions'), '/chat/sessions');
      expect(ApiService.rewriteEndpoint('/v1/work/items'), '/v1/work/items');

      ApiService.isPlatformMode = true;
      expect(ApiService.rewriteEndpoint('/chat/sessions'), '/platform/compat/chat/sessions');
      expect(ApiService.rewriteEndpoint('/v1/work/boards'), '/platform/compat/v1-work/boards');
      expect(ApiService.rewriteEndpoint('/schedules?start=1'), '/platform/compat/schedules?start=1');
      expect(ApiService.rewriteEndpoint('/lookups'), '/platform/compat/lookups');
      expect(ApiService.rewriteEndpoint('/admin/vault/secrets'), '/platform/compat/admin-vault/secrets');
      expect(ApiService.rewriteEndpoint('/admin/announcements'), '/platform/compat/admin-announcements');
      expect(ApiService.rewriteEndpoint('/admin/institutes/infra/stats'), '/platform/compat/admin-institutes/infra/stats');
      expect(ApiService.rewriteEndpoint('/admin/institutes/gateway/stats'), '/platform/compat/admin-institutes/gateway/stats');
      expect(ApiService.rewriteEndpoint('/admin/institutes/my-profile'), '/platform/compat/admin-institutes/my-profile');
      expect(ApiService.rewriteEndpoint('/admin/institutes/modules/all'), '/platform/compat/admin-institutes/modules/all');
      expect(ApiService.rewriteEndpoint('/auth/users/stats'), '/platform/compat/auth/users/stats');
      expect(ApiService.rewriteEndpoint('/admin/audit-logs'), '/platform/compat/admin-audit-logs');
      expect(ApiService.rewriteEndpoint('/admin/system-alerts'), '/platform/compat/admin-system-alerts');
      expect(ApiService.rewriteEndpoint('/platform/dashboard'), '/platform/dashboard');

      // Work management academic work types hidden in Platform mode
      final workTypes = WorkFilterHelper.workTypeOptions;
      expect(workTypes.contains('HOMEWORK'), isFalse);
      expect(workTypes.contains('ASSIGNMENT'), isFalse);
      expect(workTypes.contains('TASK'), isTrue);
    });

    testWidgets('Exact shared AiChatScreen, WorkManagementScreen & LookupManagementScreen mount cleanly in Platform mode', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        ApiService.isPlatformMode = false;
        ApiService.platformUser = null;
      });
      ApiService.isPlatformMode = true;
      ApiService.platformUser = {'id': '00000000-0000-0000-0000-000000000001', 'full_name': 'Platform Owner', 'role': 'platform_owner'};

      for (final screen in const <Widget>[
        AiChatScreen(launchedFrom: 'platform'),
        WorkManagementScreen(),
        LookupManagementScreen(),
        VaultSecretsScreen(),
        AdminUsersScreen(),
        AdminRolesScreen(initialTab: 0),
        AuditLogScreen(),
        AlertsNotificationsScreen(),
        AdminInfraMonitorScreen(),
      ]) {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              platformAuthProvider.overrideWith(
                (ref) => _TestPlatformAuthNotifier(const PlatformAuthState(isAuthenticated: true, isPlatformOwner: true)),
              ),
            ],
            child: MaterialApp(home: Scaffold(body: screen)),
          ),
        );
        await tester.pump();
        final err = tester.takeException();
        expect(err, isNull, reason: 'Unexpected error in ${screen.runtimeType}: $err');
      }
    });

    test('buildInputDecorationTheme provides visible outer input borders in Light and Dark themes', () {
      final lightInput = buildInputDecorationTheme(brightness: Brightness.light, primaryColor: const Color(0xFF10B981));
      final darkInput = buildInputDecorationTheme(brightness: Brightness.dark, primaryColor: const Color(0xFF10B981));

      final lightBorder = lightInput.enabledBorder as OutlineInputBorder;
      final darkBorder = darkInput.enabledBorder as OutlineInputBorder;
      expect(lightBorder.borderSide.width, greaterThanOrEqualTo(1.2));
      expect(darkBorder.borderSide.width, greaterThanOrEqualTo(1.2));
      expect(lightBorder.borderSide.color, isNot(Colors.transparent));
      expect(darkBorder.borderSide.color, isNot(Colors.transparent));
    });

    testWidgets('AppSearchableDropdownFormField menu aligns cleanly with anchor inside Dialog and multi-tab screens update tabs', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      // 1. Anchored dropdown overlay inside centered Dialog must align horizontally with trigger field
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(useMaterial3: true).copyWith(
            colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF10B981)),
            inputDecorationTheme: buildInputDecorationTheme(
              brightness: Brightness.light,
              primaryColor: const Color(0xFF10B981),
            ),
          ),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: AppSearchableDropdownFormField<String>(
                      labelText: 'Role',
                      value: 'PLATFORM_OWNER',
                      items: const ['PLATFORM_OWNER', 'BILLING_MANAGER', 'AUDITOR'],
                      onChanged: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final fieldRect = tester.getRect(find.byType(AppSearchableDropdownFormField<String>));
      await tester.tap(find.byType(AppSearchableDropdownFormField<String>));
      await tester.pumpAndSettle();

      final menuRect = tester.getRect(find.text('BILLING_MANAGER'));
      expect(menuRect.left, greaterThanOrEqualTo(fieldRect.left - 4));
      expect(menuRect.right, lessThanOrEqualTo(fieldRect.right + 16));

      // 2. Multi-tab screen (PlatformSubscriptionsScreen) responds dynamically to initialTab changes
      final rootOverride = platformAuthProvider.overrideWith(
        (_) => _TestPlatformAuthNotifier(
          const PlatformAuthState(
            isAuthenticated: true,
            isPlatformOwner: true,
            isRootPlatformOwner: true,
            user: {
              'id': 'owner-1',
              'full_name': 'Root Owner',
              'is_platform_owner': true,
              'is_root_platform_owner': true,
            },
          ),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [rootOverride],
          child: const MaterialApp(home: Scaffold(body: PlatformSubscriptionsScreen(initialTab: 0))),
        ),
      );
      await tester.pump();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [rootOverride],
          child: const MaterialApp(home: Scaffold(body: PlatformSubscriptionsScreen(initialTab: 2))),
        ),
      );
      await tester.pumpAndSettle();
      final tabBar = tester.widget<PlatformTabBar>(find.byType(PlatformTabBar));
      expect(tabBar.controller.index, 2);

      // 3. PlatformComplianceScreen & PlatformDataBackupsScreen switch tabs on initialTab updates
      await tester.pumpWidget(
        ProviderScope(
          overrides: [rootOverride],
          child: const MaterialApp(home: Scaffold(body: PlatformComplianceScreen(initialTab: 2))),
        ),
      );
      await tester.pumpAndSettle();
      final compTabs = tester.widget<PlatformTabBar>(find.byType(PlatformTabBar));
      expect(compTabs.controller.index, 2);
      expect(find.text('DPDP Readiness Score'), findsOneWidget);
      expect(find.text('72-Hr Breach SLA'), findsOneWidget);
      expect(find.text('Sub-processors, RoPA & DPO'), findsOneWidget);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [rootOverride],
          child: const MaterialApp(home: Scaffold(body: PlatformComplianceScreen(initialTab: 4))),
        ),
      );
      await tester.pumpAndSettle();
      final compTabs4 = tester.widget<PlatformTabBar>(find.byType(PlatformTabBar));
      expect(compTabs4.controller.index, 4);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [rootOverride],
          child: const MaterialApp(home: Scaffold(body: PlatformDataBackupsScreen(initialTab: 3))),
        ),
      );
      await tester.pumpAndSettle();
      final dataTabs = tester.widget<PlatformTabBar>(find.byType(PlatformTabBar));
      expect(dataTabs.controller.index, 3);
    });

    testWidgets('PlatformShellScreen uses nested expandable sidebar and excludes Permission Matrix & Security Center',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      ApiService.isPlatformMode = true;
      final testRouter = GoRouter(
        initialLocation: '/platform/roles?tab=1',
        routes: [
          ShellRoute(
            builder: (context, state, child) => PlatformShellScreen(child: child),
            routes: [
              GoRoute(
                path: '/platform/roles',
                builder: (_, state) => Text('RolesTab:${state.uri.queryParameters['tab'] ?? '0'}'),
              ),
              GoRoute(
                path: '/platform/compliance/documents',
                builder: (_, __) => const Text('ComplianceDocs'),
              ),
              GoRoute(
                path: '/platform/compliance/data-requests',
                builder: (_, __) => const Text('ComplianceDPDP'),
              ),
              GoRoute(
                path: '/platform/compliance/governance',
                builder: (_, __) => const Text('ComplianceGovernance'),
              ),
              GoRoute(
                path: '/platform/modules',
                builder: (_, state) => Text('ModulesTab:${state.uri.queryParameters['tab'] ?? '0'}'),
              ),
              GoRoute(
                path: '/platform/tickets',
                builder: (_, __) => const Text('HelpdeskScreen'),
              ),
            ],
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAuthProvider.overrideWith(
              (ref) => _TestPlatformAuthNotifier(
                const PlatformAuthState(
                  isAuthenticated: true,
                  isPlatformOwner: true,
                  permissions: {},
                  user: {
                    'id': 'owner-1',
                    'full_name': 'Aarav Sharma',
                    'email': 'shamiitltd@gmail.com',
                  },
                ),
              ),
            ),
            supportSessionProvider.overrideWith(
              (ref) => _TestSupportSessionNotifier(const SupportSessionState()),
            ),
          ],
          child: MaterialApp.router(routerConfig: testRouter),
        ),
      );
      await tester.pumpAndSettle();

      // Permission Matrix & Security Center must NOT appear in sidebar
      expect(find.text('Permission Matrix'), findsNothing);
      expect(find.text('Security Center'), findsNothing);
      expect(find.text('IT Support Helpdesk'), findsOneWidget);

      // Parent nested groups render cleanly and Roles group auto-expands from URL
      expect(find.text('Work Management'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Roles & Permissions'),
        150,
        scrollable: find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ).first,
      );
      expect(find.text('Roles & Permissions'), findsOneWidget);
      expect(find.text('Role Hierarchy'), findsOneWidget);
      expect(find.text('Assign Permissions'), findsOneWidget);
      expect(find.text('User Overrides'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Legal & Compliance'),
        150,
        scrollable: find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ).first,
      );
      expect(find.text('Legal & Compliance'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Assign Permissions'),
        -150,
        scrollable: find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ).first,
      );
      // Tapping Assign Permissions updates router URL to tab=2
      await tester.tap(find.text('Assign Permissions'));
      await tester.pumpAndSettle();
      expect(find.text('RolesTab:2'), findsOneWidget);

      // Expand Legal & Compliance and verify 5th nested sub-route Sub-processors & RoPA
      await tester.scrollUntilVisible(
        find.text('Legal & Compliance'),
        150,
        scrollable: find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ).first,
      );
      await tester.tap(find.text('Legal & Compliance'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Sub-processors & RoPA'),
        80,
        scrollable: find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ).first,
      );
      expect(find.text('Sub-processors & RoPA'), findsOneWidget);
      await tester.tap(find.text('Sub-processors & RoPA'));
      await tester.pumpAndSettle();
      expect(find.text('ComplianceGovernance'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Module Management'),
        -150,
        scrollable: find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ).first,
      );
      expect(find.text('Module Management'), findsOneWidget);
    });

    testWidgets('PlatformInstituteRegisterScreen stepper & PlatformInstituteDetailScreen render cleanly on desktop and mobile',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAuthProvider.overrideWith(
              (ref) => _TestPlatformAuthNotifier(const PlatformAuthState(isAuthenticated: true, isPlatformOwner: true)),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: PlatformInstituteRegisterScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Live Tenant Preview'), findsOneWidget);
      expect(find.text('1. Identity & Domain'), findsOneWidget);
      expect(find.text('4. DPDP & Launch'), findsOneWidget);

      await tester.tap(find.text('2. Admin Delegation'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Primary Admin Official Email'), findsOneWidget);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAuthProvider.overrideWith(
              (ref) => _TestPlatformAuthNotifier(const PlatformAuthState(isAuthenticated: true, isPlatformOwner: true)),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: PlatformInstituteDetailScreen(instituteId: '33333333-3333-3333-3333-333333333333')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('TENANT 360'), findsOneWidget);
      expect(find.text('Overview'), findsOneWidget);
      expect(find.text('Data Management'), findsOneWidget);
    });

    testWidgets('PlatformSubscriptionsScreen renders commercial KPI strip and PlatformInstitutesScreen links cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAuthProvider.overrideWith(
              (ref) => _TestPlatformAuthNotifier(const PlatformAuthState(isAuthenticated: true, isPlatformOwner: true)),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: PlatformSubscriptionsScreen(initialTab: 0)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Monthly Recurring (MRR)'), findsOneWidget);
      expect(find.text('Collected Revenue'), findsOneWidget);
      expect(find.text('Open / Overdue A/R'), findsOneWidget);
      expect(find.text('Institute Directory'), findsOneWidget);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAuthProvider.overrideWith(
              (ref) => _TestPlatformAuthNotifier(const PlatformAuthState(isAuthenticated: true, isPlatformOwner: true)),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: PlatformInstitutesScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Subscriptions & Billing'), findsOneWidget);
    });

    testWidgets('PlatformAnalyticsScreen renders unified 4-tab SaaS BI views cleanly without overflow', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAuthProvider.overrideWith(
              (ref) => _TestPlatformAuthNotifier(const PlatformAuthState(isAuthenticated: true, isPlatformOwner: true)),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: PlatformAnalyticsScreen(initialTab: 0)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('SaaS Growth & Tenant Analytics'), findsOneWidget);
      expect(find.text('Overview & Revenue'), findsOneWidget);
      expect(find.text('Usage & Adoption'), findsOneWidget);
      expect(find.text('Cohorts & Retention'), findsOneWidget);
      expect(find.text('Institutes & Billing Risk (0)'), findsOneWidget);
      expect(find.text('Export CSV'), findsOneWidget);
      expect(find.text('Last 90 Days'), findsOneWidget);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAuthProvider.overrideWith(
              (ref) => _TestPlatformAuthNotifier(const PlatformAuthState(isAuthenticated: true, isPlatformOwner: true)),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: PlatformAnalyticsScreen(mode: 'usage')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final tabs = tester.widget<PlatformTabBar>(find.byType(PlatformTabBar));
      expect(tabs.controller.index, 1);
    });

    testWidgets('PlatformDataBackupsScreen renders KPIs and all 4 governance tabs cleanly on desktop & mobile',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAuthProvider.overrideWith(
              (ref) => _TestPlatformAuthNotifier(const PlatformAuthState(isAuthenticated: true, isPlatformOwner: true)),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: PlatformDataBackupsScreen(initialTab: 1)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Data, Storage & Backup Operations'), findsOneWidget);
      expect(find.text('Trigger Backup'), findsOneWidget);
      expect(find.text('Recalculate'), findsOneWidget);
      expect(find.text('Recovery Point (RPO)'), findsOneWidget);
      expect(find.text('Tenant Isolation RLS'), findsOneWidget);
      expect(find.text('Backup & DR Console'), findsOneWidget);

      // Mobile narrow viewport verification (no overflow)
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAuthProvider.overrideWith(
              (ref) => _TestPlatformAuthNotifier(const PlatformAuthState(isAuthenticated: true, isPlatformOwner: true)),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: PlatformDataBackupsScreen(initialTab: 0)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Storage Utilization'), findsOneWidget);
    });

    testWidgets('PlatformConfigScreen renders telemetry KPIs, structured tabs, side rail and no overflow on mobile',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAuthProvider.overrideWith(
              (ref) => _TestPlatformAuthNotifier(const PlatformAuthState(isAuthenticated: true, isPlatformOwner: true)),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: PlatformConfigScreen(initialTab: 0)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Global Configuration & Control Plane'), findsOneWidget);
      expect(find.text('Export JSON'), findsOneWidget);
      expect(find.text('General & Branding'), findsOneWidget);
      expect(find.text('Operations & Flags'), findsOneWidget);
      expect(find.text('Config Namespaces'), findsOneWidget);
      expect(find.text('Zero-Trust Auth'), findsOneWidget);

      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAuthProvider.overrideWith(
              (ref) => _TestPlatformAuthNotifier(const PlatformAuthState(isAuthenticated: true, isPlatformOwner: true)),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: PlatformConfigScreen(initialTab: 3)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Operations & Flags'), findsOneWidget);
    });

    test('UserAppearanceNotifier & PlatformAuthNotifier restore user saved theme & primary color first-hand on startup', () async {
      SharedPreferences.setMockInitialValues({
        'platform_auth_token': 'mock-token',
        'platform_user_json': jsonEncode({
          'id': '00000000-0000-0000-0000-000000000001',
          'email': 'owner@edushamiit.com',
          'full_name': 'Platform Owner',
          'is_platform_owner': true,
          'preferred_theme': 'Dark',
          'preferred_primary_color': '#2196f3',
        }),
      });

      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container.read(userAppearanceProvider.notifier).initialize();
      await container.read(platformAuthProvider.notifier).ensureRestored();

      final appState = container.read(userAppearanceProvider);
      expect(appState.themeMode, 'Dark');
      expect(appState.primaryColorHex, '#2196F3');
      expect(normalizeHexColor('0xFF10b981'), '#10B981');

      // Also verify updating cached appearance persists for subsequent cold start
      await container
          .read(platformAuthProvider.notifier)
          .updateCachedAppearance(theme: 'Light', primaryColor: '#9c27b0');
      expect(container.read(userAppearanceProvider).themeMode, 'Light');
      expect(container.read(userAppearanceProvider).primaryColorHex, '#9C27B0');

      final coldBootContainer = ProviderContainer();
      addTearDown(coldBootContainer.dispose);
      await coldBootContainer.read(userAppearanceProvider.notifier).initialize();
      expect(coldBootContainer.read(userAppearanceProvider).themeMode, 'Light');
      expect(coldBootContainer.read(userAppearanceProvider).primaryColorHex, '#9C27B0');
    });
  });
}
