import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:edu_shamiit_core/models/student_models.dart';
import 'package:edu_shamiit_core/utils/nav_helper.dart';
import 'package:edu_shamiit_admin/student/features/student/transport/screens/student_transport_screen.dart';
import 'package:edu_shamiit_admin/student/features/student/transport/widgets/alerts_tab.dart';
import 'package:edu_shamiit_admin/student/features/student/transport/widgets/live_tracking_tab.dart';
import 'package:edu_shamiit_admin/student/features/student/transport/widgets/my_bus_tab.dart';
import 'package:edu_shamiit_admin/student/features/student/transport/widgets/routes_tab.dart';
import 'package:edu_shamiit_admin/student/features/student/transport/widgets/schedule_tab.dart';
import 'package:edu_shamiit_admin/student/features/student/transport/widgets/transport_header_and_tabs.dart';

const List<Size> _kTransportViewports = [
  Size(320, 640),
  Size(360, 780),
  Size(768, 1024),
  Size(1280, 800),
];

bool _isBenignNetError(String msg) {
  return msg.contains('ClientException') ||
      msg.contains('SocketException') ||
      msg.contains('HttpException') ||
      msg.contains('HTTP request failed') ||
      msg.contains('400');
}

Future<void> _pumpAcrossViewports(
  WidgetTester tester, {
  required Widget Function() builder,
}) async {
  for (final size in _kTransportViewports) {
    final errors = <String>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      final msg = details.exceptionAsString();
      if (_isBenignNetError(msg)) return;
      errors.add(msg);
      prevOnError?.call(details);
    };

    try {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: const TextScaler.linear(1.2),
            padding: const EdgeInsets.only(bottom: 24),
            viewPadding: const EdgeInsets.only(bottom: 24),
          ),
          child: MaterialApp(home: Scaffold(body: builder())),
        ),
      );
      await tester.pump(const Duration(milliseconds: 150));

      final dynamic ex = tester.takeException();
      if (ex != null && !_isBenignNetError(ex.toString())) {
        errors.add(ex.toString());
      }

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    } finally {
      FlutterError.onError = prevOnError;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    }

    expect(
      errors,
      isEmpty,
      reason: 'Overflow/layout error at viewport $size: $errors',
    );
  }
}

StudentTransportOverview _sampleOverview() {
  return StudentTransportOverview.fromJson({
    'assigned': true,
    'requester_role': 'parent',
    'wards': [
      {'id': 'st-1', 'full_name': 'Aditi Sharma', 'class_name': '8-A', 'roll_number': '12'},
    ],
    'student': {'id': 'st-1', 'full_name': 'Aditi Sharma', 'class_name': '8-A', 'roll_number': '12'},
    'route': {
      'id': 'rt-1',
      'route_code': 'RT-001',
      'route_name': 'North Campus Express',
      'distance_km': 14.5,
      'estimated_duration_mins': 40,
      'live_status': 'on_route',
      'total_stops': 4,
      'completed_stops': 1,
      'start_time': '07:30 AM',
      'end_time': '08:25 AM',
    },
    'vehicle': {
      'id': 'v-1',
      'bus_number': 'UP16-AT-1001',
      'registration_no': 'UP16 AT 1001',
      'seating_capacity': 45,
      'live_status': 'on_route',
      'make_model': 'Tata Starbus',
      'fuel_type': 'Diesel',
    },
    'driver': {
      'id': 'd-1',
      'name': 'Dave Driver',
      'phone': '9998887776',
      'license_no': 'DL-01-2020-9911',
      'experience_years': 8,
      'can_contact': true,
    },
    'trip_direction': 'pickup',
    'gps': {
      'latitude': 28.6289,
      'longitude': 77.3761,
      'speed': 28.4,
      'heading': 90.0,
      'last_updated': '2026-12-04T07:55:00Z',
      'age_seconds': 5,
      'is_stale': false,
      'gps_status': 'live',
    },
    'calculated_status': {
      'code': 'on_the_way_to_institute',
      'label': 'Bus is on the way to Institute',
      'sublabel': 'Updated 5s ago',
      'tone': 'live',
    },
    'eta': {
      'eta_my_stop_minutes': 6,
      'eta_institute_minutes': 18,
      'next_stop_name': 'Green Park Sector 62',
      'next_stop_eta_minutes': 3,
      'distance_to_my_stop_km': 2.1,
      'institute_eta_clock': '08:25 AM',
    },
    'timeline': [
      {'key': 'departed', 'label': 'Departed', 'time': '07:40 AM', 'completed': true, 'active': false},
      {'key': 'on_route', 'label': 'On Route', 'time': '07:55 AM', 'completed': false, 'active': true},
      {'key': 'my_stop', 'label': 'My Stop', 'time': '08:01 AM', 'completed': false, 'active': false},
      {'key': 'institute', 'label': 'Institute', 'time': '08:25 AM', 'completed': false, 'active': false},
    ],
    'my_stop_card': {
      'pickup_stop_id': 'sp-3',
      'pickup_stop_name': 'Green Park',
      'pickup_time': '08:01 AM',
      'drop_stop_id': 'sp-3',
      'drop_stop_name': 'Green Park',
      'drop_time': '03:34 PM',
      'latitude': 28.6300,
      'longitude': 77.3800,
    },
    'on_leave_today': false,
    'availability': {
      'status': 'at_stop',
      'share_location': true,
      'latitude': 28.6290,
      'longitude': 77.3765,
    },
    'stops': [
      {'id': 'sp-1', 'stop_name': 'Depot Gate', 'stop_order': 1, 'scheduled_time': '07:35 AM', 'status': 'completed', 'is_completed': true, 'latitude': 28.6250, 'longitude': 77.3700},
      {'id': 'sp-3', 'stop_name': 'Green Park', 'stop_order': 2, 'scheduled_time': '08:01 AM', 'status': 'pending', 'is_my_stop': true, 'latitude': 28.6300, 'longitude': 77.3800},
      {'id': 'sp-4', 'stop_name': 'Institute Campus', 'stop_order': 3, 'scheduled_time': '08:25 AM', 'status': 'pending', 'latitude': 28.6400, 'longitude': 77.3900},
    ],
  });
}

void main() {
  test('TransportRoute.fromJson parses real status, attendant details, and null live_location safely', () {
    final jsonMap = {
      'route_id': 'r-123',
      'route_name': 'West Route',
      'bus_number': 'KA-01-AB-1234',
      'driver_name': 'Vikram Singh',
      'driver_phone': '9811122233',
      'attendant_name': 'Anita Devi',
      'attendant_phone': '9844455566',
      'status': 'ON_ROUTE',
      'last_updated': '2026-11-30T07:30:00Z',
      'next_stop': 'Main Gate',
      'stops': [
        {
          'id': 's-1',
          'stop_name': 'Main Gate',
          'arrival_time': '07:15 AM',
          'is_boarded': true,
          'stop_order': 1,
          'latitude': 12.9716,
          'longitude': 77.5946,
        },
        {
          'id': 's-2',
          'stop_name': 'Stop Missing GPS',
          'arrival_time': '07:30 AM',
          'is_boarded': false,
          'stop_order': 2,
          'latitude': null,
          'longitude': null,
        },
      ],
      'live_location': null,
    };

    final route = TransportRoute.fromJson(jsonMap);
    expect(route.id, equals('r-123'));
    expect(route.status, equals('ON_ROUTE'));
    expect(route.attendantName, equals('Anita Devi'));
    expect(route.attendantPhone, equals('9844455566'));
    expect(route.lastUpdated, isNotNull);
    expect(route.liveLatitude, isNull);
    expect(route.liveLongitude, isNull);
    expect(route.stops.length, equals(2));
    expect(route.stops[1].latitude, isNull);
  });

  test('StudentTransportOverview parses live GPS, stale state, calculated status, ETA, timeline, and availability', () {
    final overview = _sampleOverview();
    expect(overview.assigned, isTrue);
    expect(overview.gps.isLive, isTrue);
    expect(overview.gps.hasCoordinates, isTrue);
    expect(overview.calculatedStatus.label, equals('Bus is on the way to Institute'));
    expect(overview.eta.etaMyStopMinutes, equals(6));
    expect(overview.timeline.length, equals(4));
    expect(overview.availability.status, equals('at_stop'));
    expect(overview.availability.shareLocation, isTrue);
    expect(overview.stops.length, equals(3));
    expect(overview.stops[1].isMyStop, isTrue);
  });

  test('StudentTransportScheduleData, BusPassData & TransportAlertPreferences parse cleanly', () {
    final sched = StudentTransportScheduleData.fromJson({
      'assigned': true,
      'route_id': 'rt-1',
      'route_name': 'North Campus',
      'days': [
        {
          'date': '2026-12-04',
          'day_name': 'Friday',
          'day_status': 'operational',
          'academic_label': 'Operational',
          'is_operational': true,
          'on_leave': true,
          'availability_status': 'not_travelling',
          'pickup_summary': {'enabled': true, 'stop_name': 'Green Park', 'time': '08:01 AM'},
          'drop_summary': {'enabled': true, 'stop_name': 'Green Park', 'time': '03:34 PM'},
        }
      ],
    });
    expect(sched.assigned, isTrue);
    expect(sched.days.single.onLeave, isTrue);
    expect(sched.days.single.pickupSummary?.stopName, equals('Green Park'));

    final pass = BusPassData.fromJson({
      'pass_code': 'PASS-1001',
      'qr_token': 'signed.jwt.token',
      'student_id': 'st-1',
      'student_name': 'Aditi Sharma',
      'route_code': 'RT-001',
      'bus_number': 'UP16-AT-1001',
      'status': 'active',
    });
    expect(pass.passCode, equals('PASS-1001'));
    expect(pass.qrToken, equals('signed.jwt.token'));

    // Emergency alerts are always forced ON regardless of input JSON
    final prefs = TransportAlertPreferences.fromJson({
      'trip_updates': true,
      'delays': false,
      'route_changes': true,
      'arrival_reminder_minutes': 15,
      'mute_non_critical': true,
      'emergency_alerts': false,
    });
    expect(prefs.emergencyAlerts, isTrue);
    expect(prefs.toJson()['emergency_alerts'], isTrue);
    expect(prefs.arrivalReminderMinutes, equals(15));
  });

  testWidgets('TransportHeaderBar and TransportFiveTabBar display exact 5 tabs and unread badge', (tester) async {
    int selectedTab = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              TransportHeaderBar(
                unreadAlertsCount: 3,
                onBellTap: () {},
              ),
              TransportFiveTabBar(
                activeIndex: selectedTab,
                unreadAlertsCount: 3,
                onTabSelected: (i) => selectedTab = i,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Institute Bus'), findsOneWidget);
    expect(find.text('Live Tracking & Transport'), findsOneWidget);
    expect(find.text('Live Tracking'), findsOneWidget);
    expect(find.text('Routes'), findsOneWidget);
    expect(find.text('Schedule'), findsOneWidget);
    expect(find.text('My Bus'), findsOneWidget);
    expect(find.text('Alerts'), findsOneWidget);

    await tester.tap(find.text('Schedule'));
    await tester.pump();
    expect(selectedTab, equals(2));
  });

  testWidgets('StudentTransport screen mounts cleanly without fake hardcoded attendant', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: StudentTransport()),
      ),
    );
    await tester.pump();
    expect(find.byType(StudentTransport), findsOneWidget);
    expect(find.text('Suresh Yadav'), findsNothing);
    expect(find.byType(TransportHeaderBar), findsOneWidget);
  });

  testWidgets('StudentTransport omits redundant TransportHeaderBar when shell top bar is active', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: AppShellNavigationScope(
            hasLeftDrawer: true,
            isTopLevelDrawerRoute: true,
            showShellTopBar: true,
            activeScreenLabel: 'Transport',
            child: StudentTransport(),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(StudentTransport), findsOneWidget);
    expect(find.byType(TransportHeaderBar), findsNothing);
    expect(find.byType(TransportFiveTabBar), findsOneWidget);
  });

  testWidgets('All 5 Student Transport tabs render cleanly across viewports at 1.2x text scale', (tester) async {
    final overview = _sampleOverview();
    final routesData = StudentTransportRoutesData(overview: overview);
    final scheduleData = StudentTransportScheduleData.fromJson({
      'assigned': true,
      'route_id': 'rt-1',
      'route_name': 'North Campus Express',
      'days': [
        {
          'date': '2026-12-04',
          'day_name': 'Fri',
          'day_status': 'operational',
          'academic_label': 'Operational',
          'is_operational': true,
          'on_leave': false,
          'pickup_summary': {
            'enabled': true,
            'stop_name': 'Green Park',
            'time': '08:01 AM',
            'stops': [
              {'stop_name': 'Depot Gate', 'time': '07:35 AM', 'is_my_stop': false},
              {'stop_name': 'Green Park', 'time': '08:01 AM', 'is_my_stop': true},
            ],
          },
          'drop_summary': {
            'enabled': true,
            'stop_name': 'Green Park',
            'time': '03:34 PM',
            'stops': [
              {'stop_name': 'Institute Gate', 'time': '03:00 PM', 'is_my_stop': false},
              {'stop_name': 'Green Park', 'time': '03:34 PM', 'is_my_stop': true},
            ],
          },
        }
      ],
    });
    final myBusData = StudentMyBusData(
      assigned: true,
      overview: overview,
      vehicleDetails: overview.vehicle,
      driverDetails: overview.driver,
    );
    final alertsData = StudentTransportAlertsData.fromJson({
      'unread_count': 1,
      'items': [
        {
          'id': 'a-1',
          'title': 'Bus Arriving in 5 mins',
          'message': 'UP16-AT-1001 is approaching Green Park stop.',
          'category': 'trip_updates',
          'severity': 'info',
          'is_read': false,
          'created_at': '2026-12-04T07:55:00Z',
        }
      ],
    });

    await _pumpAcrossViewports(
      tester,
      builder: () => StudentLiveTrackingTab(
        overview: overview,
        routePolyline: const [LatLng(28.6250, 77.3700), LatLng(28.6400, 77.3900)],
        mapController: MapController(),
        isNetworkOffline: false,
        onRefresh: () async {},
        onSwitchDirection: (_) {},
        onViewRoute: () {},
        onViewMyBus: () {},
        onContactOffice: () {},
        onReportIssue: () {},
        onUpdateAvailability: ({required status, note, required shareLocation, latitude, longitude, accuracyM}) async {},
      ),
    );
    await _pumpAcrossViewports(
      tester,
      builder: () => StudentRoutesTab(
        routesData: routesData,
        onViewOnMap: () {},
        onContactOffice: () {},
        onSubmitChangeRequest: ({required requestedRouteId, required requestedStopId, requestedDropStopId, required effectiveFrom, required reason, notes}) async {},
      ),
    );
    await _pumpAcrossViewports(
      tester,
      builder: () => StudentScheduleTab(
        scheduleData: scheduleData,
        onReloadRange: (_, __) async {},
      ),
    );
    await _pumpAcrossViewports(
      tester,
      builder: () => StudentMyBusTab(
        myBusData: myBusData,
        onBusOnMap: () {},
        onViewFullRoute: () {},
        onFetchBusPass: () async => BusPassData.fromJson({
          'pass_code': 'PASS-1001',
          'qr_token': 'signed.jwt',
          'student_id': 'st-1',
          'student_name': 'Aditi Sharma',
          'route_code': 'RT-001',
          'bus_number': 'UP16-AT-1001',
          'status': 'active',
        }),
        onContactOffice: () {},
      ),
    );
    await _pumpAcrossViewports(
      tester,
      builder: () => StudentAlertsTab(
        alertsData: alertsData,
        selectedCategory: 'all',
        preferences: TransportAlertPreferences.fromJson({}),
        onSelectCategory: (_) {},
        onMarkAllRead: () {},
        onTapAlert: (_) async {},
        onSavePreferences: (_) async {},
      ),
    );
  });

  testWidgets('StudentLiveTrackingTab opens fullscreen OSM map cleanly', (tester) async {
    final prevOnError = FlutterError.onError;
    final layoutErrors = <FlutterErrorDetails>[];
    FlutterError.onError = (details) {
      if (_isBenignNetError(details.exceptionAsString())) return;
      layoutErrors.add(details);
      prevOnError?.call(details);
    };
    addTearDown(() => FlutterError.onError = prevOnError);

    final overview = _sampleOverview();
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(360, 780)),
        child: MaterialApp(
          home: Scaffold(
            body: StudentLiveTrackingTab(
              overview: overview,
              routePolyline: const [LatLng(28.6300, 77.3800), LatLng(28.6400, 77.3900)],
              mapController: MapController(),
              isNetworkOffline: false,
              onRefresh: () async {},
              onSwitchDirection: (_) {},
              onViewRoute: () {},
              onViewMyBus: () {},
              onContactOffice: () {},
              onReportIssue: () {},
              onUpdateAvailability: ({required status, note, required shareLocation, latitude, longitude, accuracyM}) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Fullscreen'), findsOneWidget);
    expect(find.textContaining('ETA 6 min'), findsOneWidget);

    await tester.tap(find.text('Fullscreen'));
    await tester.pumpAndSettle();
    expect(find.text('LIVE'), findsOneWidget);
    expect(find.textContaining('My Stop: Green Park'), findsOneWidget);
    expect(layoutErrors, isEmpty);
  });
}
