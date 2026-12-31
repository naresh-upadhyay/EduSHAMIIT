import 'package:edu_shamiit_admin/student/core/providers/student_providers.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
  });

  group('EduSHAMIIT NotificationDeepLinkResolver & Student NotificationItem', () {
    test('Resolves transport stoppage, fees, exams, hostel, work, and approvals', () {
      expect(
        NotificationDeepLinkResolver.resolve(
          referenceType: 'trip',
          referenceId: 'trip-1',
          category: 'trip_updates',
          portalPrefix: '/student',
        ),
        '/student/transport?trip_id=trip-1',
      );
      expect(
        NotificationDeepLinkResolver.resolve(
          referenceType: 'student_fee_invoice',
          referenceId: 'inv-42',
          portalPrefix: '/student',
        ),
        '/student/fees?invoice_id=inv-42',
      );
      expect(
        NotificationDeepLinkResolver.resolve(
          referenceType: 'exam_result',
          referenceId: 'ex-77',
          portalPrefix: '/student',
        ),
        '/student/exams/result/ex-77',
      );
      expect(
        NotificationDeepLinkResolver.resolve(
          referenceType: 'hostel_leave_outing_request',
          metadata: {'tab': 'outing'},
          portalPrefix: '/admin',
        ),
        '/admin/hostel?tab=outing',
      );
      expect(
        NotificationDeepLinkResolver.resolve(
          referenceType: 'notice',
          referenceId: 'not-9',
          portalPrefix: '/student',
        ),
        '/student/notices?notice_id=not-9',
      );
    });

    test('Student NotificationItem parses action_url, reference_type, category, metadata', () {
      final item = NotificationItem.fromJson({
        'id': 'notif-1',
        'title': 'Bus Reached Stoppage',
        'body': 'Route R1 reached Sector 18 stoppage',
        'type': 'trip_updates',
        'category': 'transport',
        'reference_type': 'trip',
        'reference_id': 'trip-99',
        'action_url': '/student/transport?trip_id=trip-99',
        'metadata': {'stop_name': 'Sector 18'},
        'is_read': false,
        'created_at': '2026-12-25T08:00:00Z',
      });
      expect(item.actionUrl, '/student/transport?trip_id=trip-99');
      expect(item.referenceType, 'trip');
      expect(item.category, 'transport');
      expect(item.metadata?['stop_name'], 'Sector 18');
    });

    testWidgets('Student bell popover dispatches deep link on tap', (tester) async {
      String? navigated;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: TopBarNotificationPopoverButton(
                unreadCount: 1,
                portalPrefix: '/student',
                alerts: const [
                  TopBarAlertItem(
                    id: 'fee-1',
                    title: 'Pending Term Fee',
                    subtitle: 'Tuition invoice overdue by 5 days',
                    severity: 'critical',
                    isRead: false,
                    referenceType: 'student_fee_invoice',
                    referenceId: 'inv-500',
                    actionUrl: '/student/fees?invoice_id=inv-500',
                  ),
                ],
                onAlertTap: (alert) {
                  navigated = alert.resolvedRoute('/student');
                },
                onOpenAll: (_) {},
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byIcon(Icons.notifications_active_rounded));
      await tester.pumpAndSettle();
      expect(find.text('/student/fees?invoice_id=inv-500'), findsOneWidget);
      await tester.tap(find.text('Pending Term Fee'));
      await tester.pumpAndSettle();
      expect(navigated, '/student/fees?invoice_id=inv-500');
    });

    testWidgets('Leave deep links target tab=2 and CalendarNotifier.focusSchedule jumps viewport cleanly', (tester) async {
      expect(
        NotificationDeepLinkResolver.resolve(
          referenceType: 'leave_application',
          referenceId: 'lv-55',
          portalPrefix: '/admin',
        ),
        '/admin/attendance?tab=2&leave_id=lv-55',
      );

      final evDate = DateTime(2026, 12, 25, 19, 36);
      final target = ScheduleModel(
        id: '01904452-6c65-4c57-8842-2e3f1bc725c4',
        instituteId: 'inst-1',
        calendarId: 'cal-partner',
        title: 'Partner Schedule',
        description: 'Review',
        scheduleType: 'operations',
        category: 'Operations',
        color: const Color(0xFF10B981),
        priority: 'normal',
        status: 'scheduled',
        startTime: evDate,
        endTime: evDate.add(const Duration(hours: 1)),
      );
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container.read(calendarProvider.notifier).focusSchedule(target);
      final st = container.read(calendarProvider);
      expect(st.selectedDate, DateTime(evDate.year, evDate.month, evDate.day));
      expect(st.activeFilterPills.contains('cal-partner'), isTrue);
      expect(st.schedules.any((s) => s.id == target.id), isTrue);

      const att = AttendanceManagementScreen(initialTab: 2, initialLeaveId: 'lv-55');
      const ann = AnnouncementsScreen(initialNoticeId: 'not-55');
      expect(att.initialLeaveId, 'lv-55');
      expect(ann.initialNoticeId, 'not-55');
    });

    testWidgets('InAppNotificationOverlay mounts with broadcast filter params and target screens accept deep-link IDs', (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: InAppNotificationOverlay(
              userId: 'stu-1',
              userRole: 'student',
              instituteId: 'inst-1',
              playSound: false,
              child: Scaffold(body: Text('Overlay Host')),
            ),
          ),
        ),
      );
      expect(find.text('Overlay Host'), findsOneWidget);
      expect(
        NotificationDeepLinkResolver.resolve(
          referenceType: 'library_request',
          referenceId: 'lib-1',
          portalPrefix: '/student',
        ),
        '/student/library',
      );
      expect(
        NotificationDeepLinkResolver.resolve(
          referenceType: 'visitor_checkin',
          referenceId: 'vis-1',
          portalPrefix: '/admin',
        ),
        '/admin/alerts-notifications',
      );
    });
  });
}
