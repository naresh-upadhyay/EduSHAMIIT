import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/models/student_models.dart';
import 'package:edu_shamiit_academic/features/student/transport/screens/student_transport_screen.dart';
import 'package:edu_shamiit_academic/features/student/transport/widgets/transport_header_and_tabs.dart';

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
    final jsonMap = {
      'assigned': true,
      'requester_role': 'parent',
      'wards': [
        {'id': 'st-1', 'full_name': 'Aditi Sharma', 'class_name': '8-A', 'roll_number': '12'},
      ],
      'student': {'id': 'st-1', 'full_name': 'Aditi Sharma', 'class_name': '8-A', 'roll_number': '12'},
      'route': {
        'id': 'rt-1',
        'route_code': 'RT-001',
        'route_name': 'North Campus',
        'distance_km': 14.5,
        'estimated_duration_mins': 40,
        'live_status': 'on_route',
        'total_stops': 4,
        'completed_stops': 1,
      },
      'vehicle': {
        'id': 'v-1',
        'bus_number': 'UP16-AT-1001',
        'seating_capacity': 45,
        'live_status': 'on_route',
      },
      'driver': {
        'id': 'd-1',
        'name': 'Dave Driver',
        'phone': '9998887776',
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
        'code': 'on_the_way_to_school',
        'label': 'Bus is on the way to School',
        'sublabel': 'Updated 5s ago',
        'tone': 'green',
      },
      'eta': {
        'eta_my_stop_minutes': 6,
        'eta_school_minutes': 18,
        'next_stop_name': 'Green Park',
        'next_stop_eta_minutes': 3,
        'distance_to_my_stop_km': 2.1,
        'school_eta_clock': '08:25 AM',
      },
      'timeline': [
        {'key': 'departed', 'label': 'Departed', 'time': '07:40 AM', 'completed': true, 'active': false},
        {'key': 'on_route', 'label': 'On Route', 'time': '07:55 AM', 'completed': false, 'active': true},
        {'key': 'my_stop', 'label': 'My Stop', 'time': '08:01 AM', 'completed': false, 'active': false},
        {'key': 'school', 'label': 'School', 'time': '08:25 AM', 'completed': false, 'active': false},
      ],
      'my_stop_card': {
        'pickup_stop_id': 'sp-3',
        'pickup_stop_name': 'Green Park',
        'pickup_time': '08:01 AM',
        'drop_stop_id': 'sp-3',
        'drop_stop_name': 'Green Park',
        'drop_time': '03:34 PM',
      },
      'on_leave_today': false,
      'availability': {
        'status': 'at_stop',
        'share_location': true,
        'latitude': 28.6290,
        'longitude': 77.3765,
      },
      'stops': [
        {'id': 'sp-1', 'stop_name': 'Depot', 'stop_order': 1, 'status': 'completed', 'is_completed': true},
        {'id': 'sp-3', 'stop_name': 'Green Park', 'stop_order': 2, 'status': 'pending', 'is_my_stop': true},
      ],
    };

    final overview = StudentTransportOverview.fromJson(jsonMap);
    expect(overview.assigned, isTrue);
    expect(overview.gps.isLive, isTrue);
    expect(overview.gps.hasCoordinates, isTrue);
    expect(overview.calculatedStatus.label, equals('Bus is on the way to School'));
    expect(overview.eta.etaMyStopMinutes, equals(6));
    expect(overview.timeline.length, equals(4));
    expect(overview.availability.status, equals('at_stop'));
    expect(overview.availability.shareLocation, isTrue);
    expect(overview.stops.length, equals(2));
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

    expect(find.text('School Bus'), findsOneWidget);
    expect(find.text('Live Tracking & Transport'), findsOneWidget);
    expect(find.text('Live Tracking'), findsOneWidget);
    expect(find.text('Routes'), findsOneWidget);
    expect(find.text('Schedule'), findsOneWidget);
    expect(find.text('My Bus'), findsOneWidget);
    expect(find.text('Alerts'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).color == const Color(0xFFEF4444),
      ),
      findsNWidgets(2),
    );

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
  });
}
