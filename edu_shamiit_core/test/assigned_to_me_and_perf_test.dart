import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/providers/auth_provider.dart';
import 'package:edu_shamiit_core/providers/role_provider.dart';
import 'package:edu_shamiit_core/screens/calendar/models/calendar_models.dart';
import 'package:edu_shamiit_core/screens/calendar/providers/calendar_provider.dart';
import 'package:edu_shamiit_core/screens/calendar/widgets/calendar_right_panel.dart';
import 'package:edu_shamiit_core/screens/live_chat/services/live_chat_ring_service.dart';
import 'package:edu_shamiit_core/screens/live_chat/widgets/live_chat_ring_overlay.dart';
import 'package:edu_shamiit_core/screens/work_management/models/work_models.dart';
import 'package:edu_shamiit_core/screens/work_management/utils/work_filter_helper.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:edu_shamiit_core/utils/date_formatter.dart';

class _StubCalendarNotifier extends CalendarNotifier {
  final CalendarState _initialState;
  final List<String> toggledPills = [];

  _StubCalendarNotifier(this._initialState) {
    state = _initialState;
  }

  @override
  Future<void> loadAll({bool force = false}) async {}

  @override
  Future<void> fetchCalendars() async {}

  @override
  Future<void> fetchSchedules() async {}

  @override
  Future<void> fetchSummary() async {}

  @override
  void toggleFilterPill(String pillId) {
    toggledPills.add(pillId);
  }
}

class _StubAuthNotifier extends AuthNotifier {
  _StubAuthNotifier(super.ref, AuthState initialState) {
    state = initialState;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const authUuid = '4fb04008-db17-4a1b-b0e2-a68040cccfc8';
  const masterUuid = '20000000-0000-0000-0000-000000000001';
  const platformUuid = '30000000-0000-0000-0000-000000000009';
  const ownerEmail = 'owner@shamiit.com';

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DateFormatter.configure(
      timezone: '(GMT +05:30) Asia/Kolkata',
      clearUserOverride: true,
    );
    ApiService.isPlatformMode = true;
    ApiService.platformUser = {
      'id': masterUuid,
      'auth_user_id': authUuid,
      'email': ownerEmail,
      'full_name': 'Naresh Upadhyay',
    };
  });

  tearDown(() {
    ApiService.isPlatformMode = false;
    ApiService.platformUser = null;
  });

  group('WorkFilterHelper multi-ID alias & nested child assignment tests', () {
    test('matchesCurrentUser resolves master_user_id, auth_user_id, platform_user_id, email, and nested children', () {
      const parentMatchedByAlias = WorkItemModel(
        id: 'w-1',
        itemNumber: 'PLAT-101',
        title: 'Assigned via master_user_id',
        workType: 'TASK',
        priority: 'HIGH',
        status: 'ACTIVE',
        assignees: [
          WorkAssigneeModel(
            id: platformUuid,
            userId: platformUuid,
            masterUserId: masterUuid,
            authUserId: authUuid,
            fullName: 'Naresh Upadhyay',
            email: ownerEmail,
          ),
        ],
      );

      final authOnlyUser = {
        'id': authUuid,
        'email': ownerEmail,
        'full_name': 'Naresh Upadhyay',
      };
      ApiService.platformUser = null;

      expect(
        WorkFilterHelper.matchesCurrentUser(
          parentMatchedByAlias,
          authUserData: authOnlyUser,
        ),
        isTrue,
      );

      const parentOtherUserWithAssignedChild = WorkItemModel(
        id: 'w-2',
        itemNumber: 'PLAT-102',
        title: 'Story owned by someone else',
        workType: 'STORY',
        priority: 'MEDIUM',
        status: 'ACTIVE',
        assignees: [
          WorkAssigneeModel(
            id: 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
            userId: 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
            fullName: 'Other User',
            email: 'other@shamiit.com',
          ),
        ],
        children: [
          WorkItemModel(
            id: 'w-2-sub',
            itemNumber: 'PLAT-103',
            title: 'Subtask assigned to Naresh via platform_user_id',
            workType: 'TASK',
            priority: 'MEDIUM',
            status: 'NEW',
            assignees: [
              WorkAssigneeModel(
                id: 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
                userId: 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
                platformUserId: authUuid,
                fullName: 'Naresh Upadhyay',
                email: ownerEmail,
              ),
            ],
          ),
        ],
      );

      expect(
        WorkFilterHelper.matchesCurrentUser(
          parentOtherUserWithAssignedChild,
          authUserData: authOnlyUser,
          includeChildren: false,
        ),
        isFalse,
      );
      expect(
        WorkFilterHelper.matchesCurrentUser(
          parentOtherUserWithAssignedChild,
          authUserData: authOnlyUser,
          includeChildren: true,
        ),
        isTrue,
      );
    });

    test('isCreatedByCurrentUser matches reported_by / created_by aliases cleanly', () {
      const createdByMasterAlias = WorkItemModel(
        id: 'w-3',
        itemNumber: 'PLAT-104',
        title: 'Created with master UUID',
        workType: 'TASK',
        priority: 'LOW',
        status: 'NEW',
        reporterId: masterUuid,
      );

      expect(
        WorkFilterHelper.isCreatedByCurrentUser(
          createdByMasterAlias,
          authUserData: {
            'id': authUuid,
            'master_user_id': masterUuid,
            'email': ownerEmail,
          },
        ),
        isTrue,
      );
    });
  });

  group('ScheduleModel multi-ID assignment & CalendarRightPanelWidget tests', () {
    test('ScheduleParticipantModel & ScheduleModel match across master/auth UUID, targetUserIds, and email', () {
      final schedule = ScheduleModel.fromJson({
        'id': 'sched-meeting-saksham',
        'institute_id': 'inst-1',
        'calendar_id': 'cal-1',
        'title': 'Today meeting with saksham',
        'schedule_type': 'Executive Meeting',
        'category': 'Executive Meeting',
        'color': '#9333EA',
        'priority': 'high',
        'status': 'scheduled',
        'start_time': '2026-12-31T02:00:00+05:30',
        'end_time': '2026-12-31T03:00:00+05:30',
        'organizer_name': 'Naresh Upadhyay',
        'organizer_master_user_id': masterUuid,
        'target_user_ids': [platformUuid],
        'participants': [
          {
            'id': 'part-1',
            'user_id': masterUuid,
            'full_name': 'Naresh Upadhyay',
            'email': ownerEmail,
            'participation_role': 'required',
            'rsvp_status': 'pending',
          },
        ],
      });

      final authUserMap = {
        'id': authUuid,
        'email': ownerEmail,
        'full_name': 'Naresh Upadhyay',
      };

      expect(schedule.participants.first.matchesUser(authUserMap), isTrue);
      expect(schedule.isAssignedToUser(authUserMap), isTrue);
    });

    testWidgets('CalendarRightPanelWidget renders Assigned to Me items for pending RSVP and targetUserIds', (tester) async {
      tester.view.physicalSize = const Size(1280, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateFormatter.wallNowInConfig();
      final recentPendingStart = now.subtract(const Duration(days: 2));
      final recentPendingEnd = recentPendingStart.add(const Duration(hours: 1));
      final upcomingStart = now.add(const Duration(hours: 2));
      final upcomingEnd = upcomingStart.add(const Duration(hours: 1));

      final pastPendingMeeting = ScheduleModel.fromJson({
        'id': 'sched-saksham-dec31',
        'institute_id': 'inst-1',
        'calendar_id': 'cal-1',
        'title': 'Today meeting with saksham',
        'schedule_type': 'Executive Meeting',
        'category': 'Executive Meeting',
        'color': '#9333EA',
        'priority': 'high',
        'status': 'scheduled',
        'start_time': recentPendingStart.toIso8601String(),
        'end_time': recentPendingEnd.toIso8601String(),
        'organizer_name': 'Naresh Upadhyay',
        'participants': [
          {
            'id': 'p-naresh',
            'user_id': masterUuid,
            'full_name': 'Naresh Upadhyay',
            'email': ownerEmail,
            'participation_role': 'required',
            'rsvp_status': 'pending',
          },
        ],
      });

      final upcomingTargetSchedule = ScheduleModel.fromJson({
        'id': 'sched-target-today',
        'institute_id': 'inst-1',
        'calendar_id': 'cal-1',
        'title': 'Architecture Signoff',
        'schedule_type': 'Platform Operations',
        'category': 'Platform Operations',
        'color': '#10B981',
        'priority': 'normal',
        'status': 'scheduled',
        'start_time': upcomingStart.toIso8601String(),
        'end_time': upcomingEnd.toIso8601String(),
        'organizer_name': 'Saksham',
        'target_user_ids': [authUuid],
        'participants': [],
      });

      final stubState = CalendarState(
        selectedDate: now,
        rawSchedules: [pastPendingMeeting, upcomingTargetSchedule],
        schedules: [pastPendingMeeting, upcomingTargetSchedule],
        summary: CalendarSummaryModel(
          todayCount: 1,
          weekCount: 2,
          categories: {'Executive Meeting': 1, 'Platform Operations': 1},
        ),
      );
      final stubCalNotifier = _StubCalendarNotifier(stubState);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            calendarProvider.overrideWith((ref) => stubCalNotifier),
            authProvider.overrideWith(
              (ref) => _StubAuthNotifier(
                ref,
                AuthState(
                  isAuthenticated: true,
                  role: UserRole.admin,
                  userData: {
                    'id': authUuid,
                    'email': ownerEmail,
                    'full_name': 'Naresh Upadhyay',
                  },
                ),
              ),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: CalendarRightPanelWidget(
                onSelectSchedule: (_) {},
                onOpenCreate: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Assigned to Me'), findsOneWidget);
      expect(find.text('2'), findsWidgets);
      expect(find.text('Today meeting with saksham'), findsOneWidget);
      expect(find.text('Architecture Signoff'), findsOneWidget);
      expect(find.text('No schedules assigned to you'), findsNothing);

      await tester.ensureVisible(find.text('View All (2)'));
      await tester.tap(find.text('View All (2)'));
      await tester.pump();
      expect(stubCalNotifier.toggledPills, contains('assigned_to_me'));
    });
  });

  group('LiveChatRingOverlay idle frame / browser responsiveness tests', () {
    testWidgets('runs zero infinite animation frames when idle and stops cleanly after alert dismissal', (tester) async {
      final alerts = ValueNotifier<List<LiveChatRingAlert>>([]);
      addTearDown(alerts.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LiveChatRingOverlay(
              alertsListenable: alerts,
              onAcceptOverride: (_) async {},
              child: const Center(child: Text('Calendar Workspace')),
            ),
          ),
        ),
      );

      // Must settle cleanly with zero infinite Ticker frames scheduled when idle.
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      expect(find.text('Calendar Workspace'), findsOneWidget);
      expect(find.text('Incoming Public Live Chat Ring'), findsNothing);

      // Trigger an incoming ring alert -> overlay displays and begins pulsing.
      alerts.value = [
        LiveChatRingAlert(
          conversationId: 'conv-1',
          referenceNumber: 'CHAT-001',
          visitorName: 'Riya Verma',
          visitorContact: '+91-9999999999',
          sourcePage: '/pricing',
          summaryPreview: 'Need demo call',
          ringExpiresAt: DateTime.now().toUtc().add(const Duration(minutes: 4)),
        ),
      ];
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.textContaining('Riya Verma'), findsOneWidget);
      expect(find.text('Incoming Public Live Chat Ring'), findsOneWidget);

      // Dismiss alert -> ticker stops so pumpAndSettle completes without hanging.
      alerts.value = [];
      await tester.pump();
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      expect(find.textContaining('Riya Verma'), findsNothing);
    });
  });
}
