import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_payment_bridge/screens/main_navigation_shell.dart';
import 'package:edu_shamiit_payment_bridge/core/constants.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      AppConstants.prefsIsLoggedInKey: true,
      AppConstants.prefsUserTokenKey: 'mock_token',
      AppConstants.prefsInstituteIdKey: '11111111-1111-1111-1111-111111111111',
      AppConstants.prefsInstitutionKey: 'Shami Innovation Academy',
      AppConstants.prefsDeviceIdKey: 'PB-DEV-WEB001',
    });
  });

  testWidgets('EduSHAMIIT Payment Bridge smoke & dashboard rendering test',
      (WidgetTester tester) async {
    // Provide a large enough test surface for phone layout
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(const MaterialApp(home: MainNavigationShell()));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    // Verify Brand Title & Running badge
    expect(find.text('EduSHAMIIT'), findsOneWidget);
    expect(find.text('Payment Bridge'), findsOneWidget);
    expect(find.text('Running'), findsOneWidget);

    // Verify System Status section
    expect(find.text('System Status'), findsOneWidget);
    expect(find.text('Notification Access'), findsOneWidget);
    expect(find.text('Monitored UPI Apps'), findsOneWidget);
    expect(find.text('Backend Connection'), findsOneWidget);

    // Verify Bottom Navigation items
    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.text('Notifications'), findsOneWidget);
    expect(find.text('Transactions'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);
  });

  testWidgets('Navigation across bottom tabs test',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(const MaterialApp(home: MainNavigationShell()));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    // Tap on Notifications tab
    await tester.tap(find.text('Notifications'));
    await tester.pump(const Duration(milliseconds: 500));

    // Tap on Transactions tab
    await tester.tap(find.text('Transactions'));
    await tester.pump(const Duration(milliseconds: 500));

    // Tap on Settings tab
    await tester.tap(find.text('Settings'));
    await tester.pump(const Duration(milliseconds: 500));

    // Verify Settings section headers
    expect(find.text('Notification Listener'), findsOneWidget);
    expect(find.text('Monitored UPI Applications'), findsOneWidget);
    expect(find.text('Backend Configuration'), findsOneWidget);
    expect(find.text('Processing Settings'), findsOneWidget);
  });
}
