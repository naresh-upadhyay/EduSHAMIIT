import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

void main() {
  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('Partner & Institute shell top-level routes hide Go Back and resolve portal dashboard',
      (tester) async {
    ApiService.isPlatformMode = true;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp.router(
          routerConfig: GoRouter(
            initialLocation: '/platform/ai-chat',
            routes: [
              ShellRoute(
                builder: (_, __, child) => AppShellNavigationScope(
                  hasLeftDrawer: true,
                  isTopLevelDrawerRoute: true,
                  showShellTopBar: true,
                  defaultDashboardRoute: '/platform/dashboard',
                  child: Scaffold(body: child),
                ),
                routes: [
                  GoRoute(
                    path: '/platform/dashboard',
                    builder: (_, __) => const Text('PARTNER DASHBOARD'),
                  ),
                  GoRoute(
                    path: '/platform/ai-chat',
                    builder: (ctx, _) => Column(
                      children: [
                        Text('fallback=${dashboardFallback(ctx)}'),
                        const Expanded(child: AiChatScreen(launchedFrom: 'platform')),
                      ],
                    ),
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

    expect(find.text('fallback=/platform/dashboard'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back_rounded), findsNothing);
    expect(find.byTooltip('Back'), findsNothing);
  });

  testWidgets('Standalone screen with no history hides dead back button, pushed child shows back button',
      (tester) async {
    bool standaloneShouldShow = true;
    bool pushedShouldShow = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) {
            standaloneShouldShow = shouldShowScreenBackButton(ctx);
            return Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  Navigator.of(ctx).push(
                    MaterialPageRoute(
                      builder: (childCtx) {
                        pushedShouldShow = shouldShowScreenBackButton(childCtx);
                        return const Scaffold(body: Text('Child'));
                      },
                    ),
                  );
                },
                child: const Text('Push'),
              ),
            );
          },
        ),
      ),
    );

    expect(standaloneShouldShow, isFalse);
    await tester.tap(find.text('Push'));
    await tester.pumpAndSettle();
    expect(pushedShouldShow, isTrue);
  });
}
