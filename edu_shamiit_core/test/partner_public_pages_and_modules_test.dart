import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await CacheService().init();
    TenantDomainService.instance.resetForTest();
    ApiService.isPlatformMode = false;
  });

  tearDown(() {
    TenantDomainService.instance.resetForTest();
    ApiService.isPlatformMode = false;
  });

  group('PublicBrandNavbar Left Alignment & Modules Navigation', () {
    testWidgets(
      'PublicBrandNavbar aligns links consistently on left beside brand block across Home, Modules, Careers, and Contact and routes Modules tab to /modules',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String? lastNavigatedRoute;
        final router = GoRouter(
          initialLocation: '/',
          routes: [
            GoRoute(
              path: '/',
              pageBuilder: (_, state) => NoTransitionPage(
                key: state.pageKey,
                child: Builder(
                  builder: (ctx) => Scaffold(
                    appBar: PreferredSize(
                      preferredSize: const Size.fromHeight(70),
                      child: PublicBrandNavbar(
                        systemName: 'EduSHAMIIT internal',
                        showDesktopLinks: MediaQuery.sizeOf(ctx).width >= 1150,
                        currentPath: '/',
                      ),
                    ),
                    body: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
            GoRoute(
              path: '/modules',
              pageBuilder: (_, state) {
                lastNavigatedRoute = '/modules';
                return NoTransitionPage(
                  key: state.pageKey,
                  child: const SharedModulesScreen(systemName: 'EduSHAMIIT internal'),
                );
              },
            ),
            GoRoute(
              path: '/careers',
              pageBuilder: (_, state) => NoTransitionPage(
                key: state.pageKey,
                child: const SharedCareersScreen(
                  systemName: 'EduSHAMIIT internal',
                ),
              ),
            ),
            GoRoute(
              path: '/contact',
              pageBuilder: (_, state) => NoTransitionPage(
                key: state.pageKey,
                child: const SharedContactUsScreen(
                  systemName: 'EduSHAMIIT internal',
                ),
              ),
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();

        Finder navText(String label) => find.descendant(
              of: find.byType(PublicBrandNavbar),
              matching: find.text(label),
            );

        final homeLinkLeft = tester.getTopLeft(navText('Home').first).dx;
        final homeModulesFinder = navText('Modules').first;
        final homeModulesLeft = tester.getTopLeft(homeModulesFinder).dx;
        final homeBrandLeft = tester.getTopLeft(navText('EduSHAMIIT internal').first).dx;
        final homeGetStartedRight = tester.getTopRight(navText('Get Started').first).dx;

        // Brand sits on the left, Home/Modules tabs start in the left-side cluster near brand (not pushed far right),
        // and Get Started sits near the right edge with no huge dead gap.
        expect(homeBrandLeft, lessThan(80.0));
        expect(homeLinkLeft, greaterThan(260.0));
        expect(homeLinkLeft, lessThan(360.0));
        expect(homeModulesLeft, greaterThan(220.0));
        expect(homeModulesLeft, lessThan(580.0));
        expect(1440.0 - homeGetStartedRight, lessThan(90.0));
        expect(tester.takeException(), isNull);

        // Clicking Modules tab navigates directly to /modules
        await tester.tap(homeModulesFinder);
        await tester.pumpAndSettle();
        expect(lastNavigatedRoute, equals('/modules'));
        expect(find.byType(SharedModulesScreen), findsOneWidget);
        expect(tester.takeException(), isNull);

        final modulesNavbar = tester.widget<PublicBrandNavbar>(find.byType(PublicBrandNavbar));
        expect(modulesNavbar.showDesktopLinks, isTrue);
        final modulesBrandLeft = tester.getTopLeft(navText('EduSHAMIIT internal').first).dx;
        final modulesHomeLinkLeft = tester.getTopLeft(navText('Home').first).dx;
        expect((modulesBrandLeft - homeBrandLeft).abs(), lessThan(2.0));
        expect((modulesHomeLinkLeft - homeLinkLeft).abs(), lessThan(2.0));

        // Navigate to /careers and verify identical top bar starting position & SharedCareersScreen navbar standardization
        router.go('/careers');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        final careersNavbar = tester.widget<PublicBrandNavbar>(find.byType(PublicBrandNavbar));
        expect(careersNavbar.showDesktopLinks, isTrue);
        final careersBrandLeft = tester.getTopLeft(navText('EduSHAMIIT internal').first).dx;
        final careersHomeLinkLeft = tester.getTopLeft(navText('Home').first).dx;
        expect((careersBrandLeft - homeBrandLeft).abs(), lessThan(2.0));
        expect((careersHomeLinkLeft - homeLinkLeft).abs(), lessThan(2.0));

        // Navigate to /contact and verify SharedContactUsScreen uses PublicBrandNavbar
        router.go('/contact');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        final contactNavbar = tester.widget<PublicBrandNavbar>(find.byType(PublicBrandNavbar));
        expect(contactNavbar.showDesktopLinks, isTrue);
        final contactBrandLeft = tester.getTopLeft(navText('EduSHAMIIT internal').first).dx;
        final contactHomeLinkLeft = tester.getTopLeft(navText('Home').first).dx;
        expect((contactBrandLeft - homeBrandLeft).abs(), lessThan(2.0));
        expect((contactHomeLinkLeft - homeLinkLeft).abs(), lessThan(2.0));
      },
    );
  });

  group('Multi-Tenant & Multi-Org Domain Scope Isolation', () {
    test('Partner custom domain accepts partner_id, org_id, and allowed_partner_ids without requiring institute_id', () {
      const partnerVinayak = '11111111-1111-1111-1111-111111111111';
      const partnerOther = '22222222-2222-2222-2222-222222222222';

      TenantDomainService.instance.configureForTest(
        host: 'vinayak-enterprises.shamiit.com',
        isTenantDomain: true,
        isPartnerDomain: true,
        instituteId: partnerVinayak,
        instituteName: 'Vinayak Enterprises',
        portalType: 'partner',
      );
      TenantDomainService.instance.partnerId = partnerVinayak;

      // Exact partner match without institute_id (standard partner owner login)
      expect(
        TenantDomainService.instance.matchesTenantScope(
          {
            'id': 'user-king',
            'email': 'king@vinayak.com',
            'partner_id': partnerVinayak,
            'institute_id': null,
          },
          isPlatformMode: true,
        ),
        isTrue,
      );

      // Multi-org partner user tagged to Partner B as primary org_id + Vinayak in allowed_partner_ids
      expect(
        TenantDomainService.instance.matchesTenantScope(
          {
            'id': 'user-king',
            'org_id': partnerOther,
            'allowed_partner_ids': [partnerOther, partnerVinayak],
          },
          isPlatformMode: true,
        ),
        isTrue,
      );

      // Root HQ owner across partners
      expect(
        TenantDomainService.instance.matchesTenantScope(
          {'id': 'hq-1', 'is_root_platform_owner': true},
          isPlatformMode: true,
        ),
        isTrue,
      );

      // Partner belonging only to a different partner must be denied
      expect(
        TenantDomainService.instance.matchesTenantScope(
          {
            'id': 'other-owner',
            'partner_id': partnerOther,
            'allowed_partner_ids': [partnerOther],
          },
          isPlatformMode: true,
        ),
        isFalse,
      );
    });

    test('AuthNotifier does not wipe platform_auth_token on a custom Partner domain', () async {
      const partnerVinayak = '11111111-1111-1111-1111-111111111111';
      SharedPreferences.setMockInitialValues({
        'platform_auth_token': 'plat-jwt-keep-me',
        'platform_session_id': 'sess-keep-me',
        'platform_user_json': '{"id":"king-1","partner_id":"$partnerVinayak","full_name":"Mr. King ji"}',
      });
      ApiService.isPlatformMode = true;
      TenantDomainService.instance.configureForTest(
        host: 'vinayak-enterprises.shamiit.com',
        isTenantDomain: true,
        isPartnerDomain: true,
        instituteId: partnerVinayak,
        portalType: 'partner',
      );
      TenantDomainService.instance.partnerId = partnerVinayak;

      final container = ProviderContainer();
      addTearDown(container.dispose);

      // Initialize AuthNotifier directly (simulates stale caller or post-login sync)
      await container.read(authProvider.notifier).initialize();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('platform_auth_token'), equals('plat-jwt-keep-me'));
      expect(prefs.getString('platform_session_id'), equals('sess-keep-me'));
      expect(prefs.getString('platform_user_json'), contains('Mr. King ji'));

      // syncExternalSession populates authProvider cleanly without touching prefs
      container.read(authProvider.notifier).syncExternalSession(
        token: 'plat-jwt-keep-me',
        userData: {
          'id': 'king-1',
          'partner_id': partnerVinayak,
          'full_name': 'Mr. King ji',
          'role': 'partner_owner',
        },
      );
      expect(container.read(authProvider).isAuthenticated, isTrue);
      expect(container.read(authProvider).token, equals('plat-jwt-keep-me'));
    });
  });
}
