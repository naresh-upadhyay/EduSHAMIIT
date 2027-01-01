import 'package:edu_shamiit_partners/platform/platform_providers.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_subscriptions_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockPlatformAuthNotifier extends PlatformAuthNotifier {
  _MockPlatformAuthNotifier(PlatformAuthState initial) : super() {
    state = initial;
  }
  @override
  Future<void> restore() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('PlatformSubscriptionsScreen displays Yearly & Coupons tabs cleanly without monthly cycle filter',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const ownerState = PlatformAuthState(
      isAuthenticated: true,
      isPlatformOwner: true,
      permissions: {},
      user: {
        'id': '00000000-0000-0000-0000-000000000001',
        'full_name': 'Root Owner',
        'email': 'owner@edushamiit.com',
        'roles': [
          {'code': 'PLATFORM_OWNER', 'display_name': 'Platform Owner'},
        ],
      },
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          platformAuthProvider.overrideWith((_) => _MockPlatformAuthNotifier(ownerState)),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: PlatformSubscriptionsScreen(initialTab: 0),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Yearly Plans & Tiers'), findsOneWidget);
    expect(find.text('Coupons & Discounts'), findsOneWidget);
    expect(find.text('monthly'), findsNothing);
  });
}
