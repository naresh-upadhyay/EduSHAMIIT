import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_admin/screens/modules/fleet/vehicle_live_dashboard_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/quick_access/emergency_screen.dart';
import 'package:edu_shamiit_admin/screens/role_dashboards/driver_timetable_screen.dart';

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  group('Transportation & Fleet Admin / Driver Widget Tests', () {
    testWidgets('VehicleLiveDashboardScreen mounts and renders loading state cleanly', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: VehicleLiveDashboardScreen()),
        ),
      );
      await tester.pump();
      expect(find.textContaining('Loading Vehicle Dashboard'), findsOneWidget);
    });

    testWidgets('EmergencyScreen starts with clean empty state (no fake 2024 Noida seed data)', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: EmergencyScreen()),
        ),
      );
      await tester.pump();

      expect(find.text('AC Institute Admin'), findsNothing);
      expect(find.text('Sector 63 Bus Stop, Noida, Uttar Pradesh 201301'), findsNothing);
      expect(find.text('11 May 2024, 08:35 AM'), findsNothing);
      expect(find.textContaining('Emergency History'), findsOneWidget);
      expect(find.textContaining('Emergency Contacts'), findsOneWidget);
    });

    testWidgets('DriverTimetableScreen uses current date rather than hardcoded May 2025', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: DriverTimetableScreen()),
        ),
      );
      await tester.pump();

      expect(find.textContaining('28 May 2025'), findsNothing);
      expect(find.byType(DriverTimetableScreen), findsOneWidget);
    });
  });
}
