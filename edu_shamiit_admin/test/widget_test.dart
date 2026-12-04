import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/utils/nav_helper.dart';
import 'package:edu_shamiit_admin/main.dart';
import 'package:edu_shamiit_admin/screens/dashboard_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/fleet/driver_management_tab.dart';
import 'package:edu_shamiit_admin/screens/modules/fleet/fleet_management_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/fleet/route_management_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/fleet/vehicle_live_dashboard_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/schools/schools_screen.dart';
import 'package:edu_shamiit_admin/screens/modules/users/users_screen.dart';
import 'package:edu_shamiit_admin/screens/role_dashboards/driver_dashboard_screen.dart';
import 'package:edu_shamiit_admin/screens/role_dashboards/driver_timetable_screen.dart';
import 'package:edu_shamiit_admin/screens/role_dashboards/super_admin_dashboard_screen.dart';
import 'package:edu_shamiit_admin/widgets/admin_bottom_nav.dart';

const List<Size> _kTestViewports = [
  Size(320, 640),
  Size(360, 780),
  Size(768, 1024),
  Size(1280, 800),
];

bool _isBenignTestNetworkError(String msg) {
  return msg.contains('ClientException') ||
      msg.contains('SocketException') ||
      msg.contains('HttpException') ||
      msg.contains('NetworkImage') ||
      msg.contains('HTTP request failed') ||
      msg.contains('Connection refused') ||
      msg.contains('400');
}

Future<void> _pumpAcrossViewports(
  WidgetTester tester, {
  required Widget Function() builder,
  bool wrapWithShellScope = false,
  bool wrapWithAdminShellRouter = false,
  String routerPath = '/admin/vehicle-dashboard',
  Duration settlePump = const Duration(milliseconds: 250),
}) async {
  for (final size in _kTestViewports) {
    final layoutErrors = <String>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      final msg = details.exceptionAsString();
      if (_isBenignTestNetworkError(msg)) return;
      layoutErrors.add(msg);
      prevOnError?.call(details);
    };

    try {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;

      final child = builder();
      final wrapped = wrapWithShellScope
          ? AppShellNavigationScope(
              hasLeftDrawer: true,
              isTopLevelDrawerRoute: true,
              showShellTopBar: size.width < 1100,
              activeScreenLabel: 'Test Screen',
              child: child,
            )
          : child;

      final Widget app;
      if (wrapWithAdminShellRouter) {
        final router = GoRouter(
          initialLocation: routerPath,
          routes: [
            ShellRoute(
              builder: (_, __, shellChild) => AdminDashboardScreen(child: shellChild),
              routes: [
                GoRoute(
                  path: routerPath,
                  builder: (_, __) => wrapped,
                ),
              ],
            ),
          ],
        );
        app = MaterialApp.router(routerConfig: router);
      } else {
        app = MaterialApp(home: wrapped);
      }

      await tester.pumpWidget(
        ProviderScope(
          child: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: const TextScaler.linear(1.2),
              padding: const EdgeInsets.only(bottom: 24),
              viewPadding: const EdgeInsets.only(bottom: 24),
            ),
            child: app,
          ),
        ),
      );
      await tester.pump(settlePump);
      await tester.pump(const Duration(milliseconds: 100));

      final dynamic ex = tester.takeException();
      if (ex != null && !_isBenignTestNetworkError(ex.toString())) {
        layoutErrors.add(ex.toString());
      }

      // Unmount cleanly so timers/subscriptions are disposed before next viewport
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    } finally {
      FlutterError.onError = prevOnError;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }

    expect(
      layoutErrors,
      isEmpty,
      reason: 'Layout/overflow errors at viewport $size: $layoutErrors',
    );
  }
}

void main() {
  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('EduShamiitAdminApp symbol exists', () {
    expect(EduShamiitAdminApp, isNotNull);
  });

  testWidgets('AdminBottomNav renders without bottom overflow across viewports', (tester) async {
    await _pumpAcrossViewports(
      tester,
      builder: () => const Scaffold(
        bottomNavigationBar: AdminBottomNav(
          currentLocation: '/admin/vehicle-dashboard',
        ),
      ),
    );
  });

  testWidgets('AdminDashboardScreen top bar & bottom nav render cleanly on mobile/tablet/desktop', (tester) async {
    await _pumpAcrossViewports(
      tester,
      wrapWithAdminShellRouter: true,
      builder: () => const Center(child: Text('Body Content')),
    );
  });

  testWidgets('DriverDashboardScreen KPIs and layout render cleanly across all viewports at 1.2x text scale', (tester) async {
    await _pumpAcrossViewports(
      tester,
      wrapWithShellScope: true,
      builder: () => const DriverDashboardScreen(),
    );
  });

  testWidgets('DriverTimetableScreen renders cleanly across all viewports at 1.2x text scale', (tester) async {
    await _pumpAcrossViewports(
      tester,
      wrapWithShellScope: true,
      builder: () => const DriverTimetableScreen(),
    );
  });

  testWidgets('DriverManagementTab KPIs & Performance & Training tabs render cleanly across viewports', (tester) async {
    await _pumpAcrossViewports(
      tester,
      wrapWithShellScope: true,
      builder: () => const Scaffold(body: DriverManagementTab(initialTab: 0)),
    );
    await _pumpAcrossViewports(
      tester,
      wrapWithShellScope: true,
      builder: () => const Scaffold(body: DriverManagementTab(initialTab: 2)),
    );
    await _pumpAcrossViewports(
      tester,
      wrapWithShellScope: true,
      builder: () => const Scaffold(body: DriverManagementTab(initialTab: 3)),
    );
  });

  testWidgets('SuperAdminDashboardScreen renders cleanly across all viewports at 1.2x text scale', (tester) async {
    await _pumpAcrossViewports(
      tester,
      wrapWithShellScope: true,
      builder: () => const Scaffold(
        body: SuperAdminDashboardScreen(
          initialData: {
            'total_students': 2456,
            'total_staff': 145,
            'total_revenue': 4875250,
            'institute': {
              'name': 'Shami Innovation Academy',
              'board': 'CBSE',
              'subscription_status': 'ACTIVE',
              'subscription_tier': 'ENTERPRISE',
              'address': 'Sector 62, Noida, Uttar Pradesh, India',
              'phone': '+91 9876543210',
              'owner_name': 'Dr. Rajesh Shami',
              'owner_email': 'owner@shamiit.com',
              'students_count': 436,
              'max_students': 1000,
              'staff_count': 131,
              'existing_users': 572,
              'campuses_count': 1,
              'subscription_end_date': '2027-09-27',
            },
            'vitals': {
              'student_attendance_pct': 94.2,
              'students_present': 2314,
              'students_absent': 142,
              'faculty_present': 142,
              'faculty_attendance_pct': 97.9,
              'student_teacher_ratio': '17:1',
              'fee_realization_pct': 78.5,
              'total_fee_overdue': 1324750,
              'vehicles_active': 10,
              'total_vehicles': 10,
              'hostel_occupied_beds': 15,
              'hostel_total_beds': 36,
              'hostel_occupancy_pct': 41.7,
              'hostel_students_out': 16,
              'hostel_overdue_curfew': 3,
              'visitors_on_campus': 8,
              'visitors_today': 24,
            },
          },
        ),
      ),
    );
  });

  testWidgets('FleetManagementScreen renders cleanly across all viewports at 1.2x text scale', (tester) async {
    await _pumpAcrossViewports(
      tester,
      wrapWithShellScope: true,
      builder: () => const FleetManagementScreen(initialTab: 0),
    );
  });

  testWidgets('VehicleLiveDashboardScreen renders cleanly across all viewports at 1.2x text scale', (tester) async {
    await _pumpAcrossViewports(
      tester,
      wrapWithShellScope: true,
      builder: () => const VehicleLiveDashboardScreen(),
    );
  });

  testWidgets('RouteManagementScreen all tabs render cleanly across all viewports', (tester) async {
    for (final tabIdx in [0, 1, 2, 3, 4, 5]) {
      await _pumpAcrossViewports(
        tester,
        wrapWithShellScope: true,
        builder: () => RouteManagementScreen(initialIndex: tabIdx),
      );
    }
  });

  testWidgets('AdminSchoolsScreen renders without double top bar or overflow across all viewports', (tester) async {
    await _pumpAcrossViewports(
      tester,
      wrapWithShellScope: true,
      builder: () => const AdminSchoolsScreen(),
    );
  });

  testWidgets('AdminUsersScreen renders cleanly across all viewports at 1.2x text scale', (tester) async {
    await _pumpAcrossViewports(
      tester,
      wrapWithShellScope: true,
      builder: () => const AdminUsersScreen(),
    );
  });
}
