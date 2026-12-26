import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_partners/app_router.dart';
import 'package:edu_shamiit_partners/platform/platform_providers.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_approvals_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_dashboard_screen.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_login_screen.dart';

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

  testWidgets('Unauthenticated Partners app starts on SharedHomeScreen and routes /login cleanly without Institute Admin ERP links', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final container = ProviderContainer(
      overrides: [
        platformAuthProvider.overrideWith(
          (_) => _FakePartnersAuthNotifier(const PlatformAuthState()),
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
    await tester.pumpAndSettle();

    expect(find.byType(SharedHomeScreen), findsOneWidget);

    // Navigating to /login renders PlatformLoginScreen without Institute Admin ERP links
    router.go('/login');
    await tester.pumpAndSettle();
    expect(find.byType(PlatformLoginScreen), findsOneWidget);
    expect(find.text('EduSHAMIIT Partners'), findsOneWidget);
    expect(find.text('Institute Admin ERP Login'), findsNothing);
    expect(find.text('Activate Invited Institute'), findsNothing);

    // Trying to access /platform/dashboard unauthenticated stays on login
    router.go('/platform/dashboard');
    await tester.pumpAndSettle();
    expect(find.byType(PlatformLoginScreen), findsOneWidget);
  });

  testWidgets('Authenticated Platform Owner auto-routes / and /admin/* safely to /platform/dashboard', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final container = ProviderContainer(
      overrides: [
        platformAuthProvider.overrideWith(
          (_) => _FakePartnersAuthNotifier(
            const PlatformAuthState(
              isAuthenticated: true,
              isPlatformOwner: true,
              user: {'id': 'owner-1', 'full_name': 'Partner Owner', 'email': 'owner@shamiit.com'},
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

    expect(find.byType(PlatformDashboardScreen), findsOneWidget);

    // Visiting /admin/dashboard on Partners domain cannot leak institute screens
    router.go('/admin/dashboard');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(PlatformDashboardScreen), findsOneWidget);

    // Visiting /platform/approvals mounts PlatformApprovalsScreen cleanly
    router.go('/platform/approvals');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(PlatformApprovalsScreen), findsOneWidget);
  });
}
