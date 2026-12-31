import 'package:edu_shamiit_admin/screens/dashboard_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'Admin left sidebar displays favorite star on unpinned items without hover and pins/unpins modules into PINNED section',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'user_role': 'admin',
        'institute_id': '11111111-1111-1111-1111-111111111111',
      });
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp.router(
            routerConfig: GoRouter(
              initialLocation: '/admin/dashboard',
              routes: [
                ShellRoute(
                  builder: (_, __, child) => AdminDashboardScreen(child: child),
                  routes: [
                    GoRoute(
                      path: '/admin/dashboard',
                      builder: (_, __) => const Center(child: Text('DASHBOARD BODY')),
                    ),
                    GoRoute(
                      path: '/admin/approvals',
                      builder: (_, __) => const Center(child: Text('APPROVALS BODY')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Before hovering, outline stars are visible so users can tap to favorite on desktop/touch/drawer
      expect(find.byIcon(Icons.star_outline_rounded), findsAtLeastNWidgets(2));
      expect(find.text('PINNED'), findsNothing);

      // Tap the second star (My Approvals) to pin it to top
      await tester.tap(find.byIcon(Icons.star_outline_rounded).at(1));
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('PINNED'), findsOneWidget);
      expect(find.byIcon(Icons.star_rounded), findsAtLeastNWidgets(2));

      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList('edu_admin_sidebar_pinned_routes_v1') ?? [];
      expect(saved.isNotEmpty, isTrue);

      // Tap the amber star to unpin cleanly
      await tester.tap(find.byIcon(Icons.star_rounded).last);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('PINNED'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
