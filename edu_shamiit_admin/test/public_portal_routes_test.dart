import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  final testBundle = InstituteWebsiteBundle(
    institute: const InstituteInfo(
      id: '11111111-1111-1111-1111-111111111111',
      name: 'Sunrise Academy',
      code: 'SA',
      address: 'Sector 18, Knowledge Park',
      phone: '+91 98765 00000',
      email: 'info@sunrise.edu.in',
      admissionsPhone: '+91 98765 11111',
      admissionsEmail: 'admissions@sunrise.edu.in',
      workingHours: 'Mon - Sat: 8:30 AM - 4:30 PM',
    ),
    theme: const InstituteThemeConfig(
      brandName: 'Sunrise Academy',
      primaryColor: '#1D63DC',
      primaryDarkColor: '#0A2458',
    ),
    navigation: InstituteWebsiteBundle.fallbackStructuralNav,
  );

  final routesToTest = <(String, Widget)>[
    ('/', const InstituteHomeScreen()),
    ('/about', const InstituteAboutScreen(subPage: 'overview')),
    ('/about/principal-message', const InstituteAboutScreen(subPage: 'principal-message')),
    ('/about/leadership', const InstituteAboutScreen(subPage: 'leadership')),
    ('/about/journey', const InstituteAboutScreen(subPage: 'journey')),
    ('/about/accreditations', const InstituteAboutScreen(subPage: 'accreditations')),
    ('/about/policies', const InstituteAboutScreen(subPage: 'policies')),
    ('/academics', const InstituteAcademicsScreen(subPage: 'overview')),
    ('/academics/programmes', const InstituteAcademicsScreen(subPage: 'programmes')),
    ('/academics/grades', const InstituteAcademicsScreen(subPage: 'grades')),
    ('/academics/assessment', const InstituteAcademicsScreen(subPage: 'assessment')),
    ('/academics/calendar', const InstituteAcademicsScreen(subPage: 'calendar')),
    ('/academics/teaching-learning', const InstituteAcademicsScreen(subPage: 'teaching-learning')),
    ('/academics/student-support', const InstituteAcademicsScreen(subPage: 'student-support')),
    ('/admissions', const InstituteAdmissionsScreen(subPage: 'overview')),
    ('/admissions/process', const InstituteAdmissionsScreen(subPage: 'process')),
    ('/admissions/eligibility', const InstituteAdmissionsScreen(subPage: 'eligibility')),
    ('/admissions/fees', const InstituteAdmissionsScreen(subPage: 'fees')),
    ('/admissions/important-dates', const InstituteAdmissionsScreen(subPage: 'important-dates')),
    ('/admissions/downloads', const InstituteAdmissionsScreen(subPage: 'downloads')),
    ('/admissions/faqs', const InstituteAdmissionsScreen(subPage: 'faqs')),
    ('/admissions/contact', const InstituteAdmissionsScreen(subPage: 'contact')),
    ('/admissions/apply', const InstituteAdmissionWizardScreen()),
    ('/admissions/track', const InstituteAdmissionTrackScreen()),
    ('/admissions/pay', const InstituteAdmissionPayScreen(appNumber: 'SA2026-0001', trackingToken: 'tok-1', amount: '75000')),
    ('/admissions/payment-success', const InstituteAdmissionPaymentSuccessScreen(appNumber: 'SA2026-0001', orderId: 'ORD-1', amount: '75000', method: 'UPI')),
    ('/campus-life', const InstituteCampusLifeScreen(sectionType: 'overview')),
    ('/campus-life/gallery', const InstituteCampusLifeScreen(sectionType: 'gallery')),
    ('/facilities', const InstituteFacilitiesScreen(category: 'overview')),
    ('/facilities/classrooms', const InstituteFacilitiesScreen(category: 'classrooms')),
    ('/news-events', const InstituteNewsEventsScreen()),
    ('/contact', const InstituteContactScreen()),
  ];

  testWidgets('Navigate all public routes from /admissions/contact -> /admissions/track without Stack Overflow or assertions', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final router = GoRouter(
      initialLocation: '/admissions/contact',
      routes: [
        ShellRoute(
          builder: (_, state, child) => InstituteWebsiteShell(
            currentPath: state.uri.path,
            overrideBundle: testBundle,
            child: child,
          ),
          routes: [
            for (final r in routesToTest)
              GoRoute(
                path: r.$1,
                pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: r.$2),
              ),
          ],
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          instituteWebsiteProvider.overrideWith((ref) async => testBundle),
          institutePageDetailProvider.overrideWith((ref, slug) async => null),
          instituteContentProvider.overrideWith((ref, t) async => const []),
          instituteAcademicsProvider.overrideWith((ref) async => const {}),
          instituteAdmissionsProvider.overrideWith((ref) async => const {}),
          instituteFacilitiesProvider.overrideWith((ref, c) async => const []),
          instituteCampusLifeProvider.overrideWith((ref, c) async => const []),
          instituteGalleriesProvider.overrideWith((ref) async => const []),
          instituteEventsProvider.overrideWith((ref) async => const []),
          instituteContactProvider.overrideWith((ref) async => {
                'phone': '+91 98765 00000',
                'email': 'info@sunrise.edu.in',
                'admissions_phone': '+91 98765 11111',
                'admissions_email': 'admissions@sunrise.edu.in',
                'address': 'Sector 18, Knowledge Park',
                'working_hours': 'Mon - Sat: 8:30 AM - 4:30 PM',
              }),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    // Verify we can tap Track Application from sidebar on /admissions/contact
    expect(find.text('Track Application'), findsWidgets);
    await tester.ensureVisible(find.text('Track Application').first);
    await tester.tap(find.text('Track Application').first);
    await tester.pumpAndSettle();
    final afterTrackErr = tester.takeException();
    expect(afterTrackErr, isNull, reason: 'Track tap error: $afterTrackErr');
    expect(find.text('Admission Evaluation Workflow (Sunrise Academy)'), findsOneWidget);
    await tester.ensureVisible(find.text('Tracking Token'));
    await tester.tap(find.text('Tracking Token'));
    await tester.pumpAndSettle();
    final tokenErr = tester.takeException();
    expect(tokenErr, isNull, reason: 'Token toggle error: $tokenErr');

    // Navigate all routes on Desktop
    for (final r in routesToTest) {
      final errors = <FlutterErrorDetails>[];
      final oldHandler = FlutterError.onError;
      FlutterError.onError = (d) => errors.add(d);
      router.go(r.$1);
      await tester.pumpAndSettle();
      FlutterError.onError = oldHandler;
      final remaining = tester.takeException();
      expect(errors, isEmpty, reason: 'Desktop FlutterError on ${r.$1}: ${errors.isEmpty ? '' : '${errors.first.exception}\n${errors.first.stack}'}');
      expect(remaining, isNull, reason: 'Desktop error on ${r.$1}: $remaining');
    }

    // Navigate all routes on Mobile 390x844
    tester.view.physicalSize = const Size(390, 844);
    for (final r in routesToTest) {
      final errors = <FlutterErrorDetails>[];
      final oldHandler = FlutterError.onError;
      FlutterError.onError = (d) => errors.add(d);
      router.go(r.$1);
      await tester.pumpAndSettle();
      FlutterError.onError = oldHandler;
      final remaining = tester.takeException();
      expect(errors, isEmpty, reason: 'Mobile FlutterError on ${r.$1}: ${errors.isEmpty ? '' : errors.first.exception}');
      expect(remaining, isNull, reason: 'Mobile error on ${r.$1}: $remaining');
    }

    // Navigate key routes on Tablet 900x800
    tester.view.physicalSize = const Size(900, 800);
    for (final r in routesToTest) {
      final errors = <FlutterErrorDetails>[];
      final oldHandler = FlutterError.onError;
      FlutterError.onError = (d) => errors.add(d);
      router.go(r.$1);
      await tester.pumpAndSettle();
      FlutterError.onError = oldHandler;
      final remaining = tester.takeException();
      expect(errors, isEmpty, reason: 'Tablet FlutterError on ${r.$1}: ${errors.isEmpty ? '' : errors.first.exception}');
      expect(remaining, isNull, reason: 'Tablet error on ${r.$1}: $remaining');
    }
  });
}
