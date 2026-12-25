import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TenantDomainService.instance.resetForTest();
  });

  tearDown(() {
    TenantDomainService.instance.resetForTest();
  });

  testWidgets('AdminLoginScreen renders Google Sign-In CTA cleanly across desktop and mobile without overflow', (tester) async {
    for (final size in const [Size(1440, 900), Size(390, 844)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: AdminLoginScreen(isAdmin: true),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Or continue with'), findsOneWidget);
      expect(find.text('Sign in with Google (Admin Account)'), findsOneWidget);

      // Switching to OTP Login keeps Google Sign-In accessible too
      await tester.tap(find.text('OTP Login'));
      await tester.pump();
      expect(find.text('Send OTP to Email'), findsOneWidget);
      expect(find.text('Sign in with Google (Admin Account)'), findsOneWidget);

      expect(tester.takeException(), isNull, reason: 'Unexpected error at viewport $size');
    }
  });
}
