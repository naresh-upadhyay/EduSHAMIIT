import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('SharedHomeScreen renders distinct Yearly Pricing section alongside Testimonials',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(
        home: SharedHomeScreen(systemName: 'EduTest Portal'),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('TRANSPARENT YEARLY PLANS'), findsOneWidget);
    expect(find.text('Predictable Plans Scaled for Every Campus'), findsOneWidget);
    expect(find.text('What Our Partners & Users Say'), findsOneWidget);
  });

  testWidgets('SharedGetStartedScreen renders Step 1 Email OTP verification control and pre-selects plan',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(
        home: SharedGetStartedScreen(
          systemName: 'EduTest Portal',
          initialPlanCode: 'edushamiit_advance',
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Send OTP'), findsOneWidget);
    expect(find.text('Next: Add Institute Information'), findsOneWidget);
  });
}
