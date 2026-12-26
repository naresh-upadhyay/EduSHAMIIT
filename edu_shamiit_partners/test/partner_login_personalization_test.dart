import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_partners/platform/screens/platform_login_screen.dart';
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

  testWidgets('Partner Login personalizes dynamically for a white-label Partner domain without overflow', (tester) async {
    TenantDomainService.instance.applyResolution({
      'is_tenant_domain': true,
      'is_partner_domain': true,
      'is_platform_host': false,
      'is_active': true,
      'host': 'mohan.offcampuscareer.com',
      'partner_id': '13a32fbd-a811-4cc1-a0fd-6612815987c0',
      'partner_code': 'PRT-13A3',
      'company_name': 'Print perch org',
      'max_institutes_quota': 10,
      'portal_type': 'partner',
      'branding': {'brand_color': '#10B981'},
    });

    for (final size in const [Size(1440, 900), Size(390, 844)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: PlatformLoginScreen()),
        ),
      );
      await tester.pump();

      final isDesktop = size.width >= 900;
      expect(find.text('Print perch org'), findsWidgets);
      if (isDesktop) {
        expect(find.text('Partner Portal'), findsOneWidget);
        expect(find.text('WHITE-LABEL PARTNER PORTAL • PRT-13A3'), findsOneWidget);
        expect(find.text('Scale up to 10 licensed institutes'), findsOneWidget);
      }
      expect(find.text('Isolated Partner Portal • mohan.offcampuscareer.com'), findsOneWidget);
      expect(find.text('Partner Staff Sign In'), findsOneWidget);
      expect(find.text('Or continue with'), findsOneWidget);
      expect(find.text('Sign in with Google (Partner Account)'), findsOneWidget);
      expect(find.byType(BrandLogoBadge), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'Unexpected error at viewport $size');
    }
  });
}
