import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/models/student_models.dart';
import 'package:edu_shamiit_academic/features/student/transport/screens/student_transport_screen.dart';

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
