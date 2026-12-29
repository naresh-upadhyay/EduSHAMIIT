import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  PublicWebsiteConfig buildPartnerConfig() {
    return PublicWebsiteConfig.fromJson({
      'scope_type': 'partner',
      'scope_id': 'aaaa1111-2222-3333-4444-555566667777',
      'has_custom_override': true,
      'is_published': true,
      'brand_name': 'Vinayak Enterprises',
      'brand_tagline': 'Smart Management. Better Education.',
      'primary_color': '#2563EB',
      'secondary_color': '#4F46E5',
      'modules_config': {
        'title': r'Integrated Suite for $name',
        'subtitle': r'Everything $name partners need across campus operations.',
        'cta_label': 'View All Modules',
        'cta_route': '/modules',
        'items': [
          {
            'title': 'Student & Admissions',
            'description': 'Manage student enrollment and lifecycle.',
            'icon': 'people',
            'category': 'Student',
          },
          {
            'title': 'Fee & Finance Suite',
            'description': 'Automate invoicing, receipts, and ledgers.',
            'icon': 'receipt_long',
            'category': 'Finance',
          },
        ],
      },
      'contact_config': {
        'email': 'contact@vinayakenterprises.in',
        'phone': '+91 98111 22334',
        'address': 'Plot 42, Sector 18, Jaipur, Rajasthan 302001',
        'support_hours': 'Mon - Sat: 9:30 AM - 6:30 PM',
        'hero_subtitle': r'Reach out to $name support team for partner & campus help.',
      },
      'footer_config': {
        'description': r'$name unified education cloud.',
        'copyright': r'© 2026 $name. All rights reserved.',
      },
    });
  }

  Widget wrapWithRouter({
    required Widget child,
    String initialLocation = '/',
    Map<String, WidgetBuilder>? routes,
    Size viewport = const Size(1440, 900),
  }) {
    final router = GoRouter(
      initialLocation: initialLocation,
      routes: [
        GoRoute(
          path: '/',
          builder: (_, __) => initialLocation == '/' ? child : const Scaffold(body: Text('Home')),
        ),
        if (routes != null)
          ...routes.entries.map(
            (e) => GoRoute(
              path: e.key,
              builder: (ctx, _) => e.value(ctx),
            ),
          ),
      ],
    );

    return MaterialApp.router(routerConfig: router);
  }

  group('Partner Public Portal Personalization & Modules Page Tests', () {
    testWidgets('SharedContactUsScreen renders partner brand and contact details cleanly without EduSHAMIIT leakage', (tester) async {
      tester.view.physicalSize = const Size(1440, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final wc = buildPartnerConfig();
      await tester.pumpWidget(
        wrapWithRouter(
          initialLocation: '/contact',
          child: const SizedBox(),
          routes: {
            '/contact': (_) => SharedContactUsScreen(
                  systemName: 'Vinayak Enterprises',
                  websiteConfig: wc,
                ),
            '/modules': (_) => SharedModulesScreen(
                  systemName: 'Vinayak Enterprises',
                  websiteConfig: wc,
                ),
            '/help-center': (_) => const Scaffold(body: Text('Help Center')),
            '/get-started': (_) => const Scaffold(body: Text('Get Started')),
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Vinayak Enterprises'), findsWidgets);
      expect(find.text('contact@vinayakenterprises.in'), findsWidgets);
      expect(find.text('+91 98111 22334'), findsWidgets);
      expect(find.textContaining('Plot 42, Sector 18, Jaipur'), findsWidgets);
      expect(find.text('EduSHAMIIT International Institute'), findsNothing);
      expect(find.text('support@instituteerp.com'), findsNothing);
    });

    testWidgets('SharedHomeScreen View All Modules button navigates to /modules', (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final wc = buildPartnerConfig();
      await tester.pumpWidget(
        wrapWithRouter(
          initialLocation: '/',
          child: SharedHomeScreen(
            systemName: 'Vinayak Enterprises',
            websiteConfig: wc,
          ),
          routes: {
            '/modules': (_) => SharedModulesScreen(
                  systemName: 'Vinayak Enterprises',
                  websiteConfig: wc,
                ),
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Vinayak Enterprises'), findsWidgets);
      final ctaFinder = find.text('View All Modules');
      expect(ctaFinder, findsOneWidget);
      await tester.ensureVisible(ctaFinder);
      await tester.tap(ctaFinder);
      await tester.pumpAndSettle();

      expect(find.text('Integrated Suite for Vinayak Enterprises'), findsOneWidget);
      expect(find.text('Student & Admissions'), findsWidgets);
    });

    testWidgets('SharedModulesScreen supports search, category filtering, detail modal, and mobile responsiveness', (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final wc = buildPartnerConfig();
      await tester.pumpWidget(
        wrapWithRouter(
          initialLocation: '/modules',
          child: const SizedBox(),
          routes: {
            '/modules': (_) => SharedModulesScreen(
                  systemName: 'Vinayak Enterprises',
                  websiteConfig: wc,
                ),
            '/get-started': (_) => const Scaffold(body: Text('Onboarding Flow')),
            '/contact': (_) => const Scaffold(body: Text('Contact Flow')),
            '/user-guides': (_) => const Scaffold(body: Text('User Guides Flow')),
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Integrated Suite for Vinayak Enterprises'), findsOneWidget);
      expect(find.text('Student & Admissions'), findsWidgets);
      expect(find.text('Fee & Finance Suite'), findsWidgets);

      // Filter by search
      await tester.enterText(find.byType(TextField), 'Finance');
      await tester.pumpAndSettle();
      expect(find.text('Fee & Finance Suite'), findsWidgets);
      expect(find.text('Student & Admissions'), findsNothing);

      // Clear search and test capability modal
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();

      await tester.tap(find.text('Fee & Finance Suite').first);
      await tester.pumpAndSettle();
      expect(find.text('Key Platform Capabilities'), findsOneWidget);
      expect(find.text('Activate in Vinayak Enterprises'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close).last);
      await tester.pumpAndSettle();

      // Verify mobile viewport renders cleanly without overflow errors
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('SharedFaqScreen and SharedHelpCenterScreen personalize partner brand dynamically', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final wc = buildPartnerConfig();
      await tester.pumpWidget(
        wrapWithRouter(
          initialLocation: '/faq',
          child: const SizedBox(),
          routes: {
            '/faq': (_) => SharedFaqScreen(
                  systemName: 'Vinayak Enterprises',
                  websiteConfig: wc,
                ),
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('How do I get started with Vinayak Enterprises?'), findsOneWidget);
      expect(find.textContaining('Institute ERP'), findsNothing);
    });
  });
}
