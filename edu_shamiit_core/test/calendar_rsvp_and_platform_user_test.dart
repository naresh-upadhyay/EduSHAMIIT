import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/screens/calendar/models/calendar_models.dart';
import 'package:edu_shamiit_core/screens/classes/services/academic_lookup_helper.dart';
import 'package:edu_shamiit_core/services/api_service.dart';

void main() {
  group('Calendar Model & RSVP/Participant Compatibility Tests', () {
    test('ScheduleModel merges rsvps into participants when participants is empty', () {
      final schedule = ScheduleModel.fromJson({
        'id': 'sched-1',
        'institute_id': 'inst-1',
        'calendar_id': 'cal-1',
        'title': 'Partner Alignment',
        'schedule_type': 'Meeting',
        'category': 'Operations',
        'color': '#10B981',
        'priority': 'high',
        'status': 'scheduled',
        'start_time': '2026-12-30T10:00:00+05:30',
        'end_time': '2026-12-30T11:00:00+05:30',
        'target_roles': ['platform_super_admin'],
        'rsvps': [
          {
            'id': 'rsvp-1',
            'user_id': '4fb04008-db17-4a1b-b0e2-a68040cccfc8',
            'user_name': 'Naresh Upadhyay',
            'status': 'accepted',
          },
        ],
      });

      expect(schedule.participants, hasLength(1));
      expect(schedule.participants.first.userId, '4fb04008-db17-4a1b-b0e2-a68040cccfc8');
      expect(schedule.participants.first.fullName, 'Naresh Upadhyay');
      expect(schedule.participants.first.rsvpStatus, 'accepted');
      expect(schedule.targetRoles, ['platform_super_admin']);
    });

    test('ScheduleModel merges unique rsvps alongside existing participants', () {
      final schedule = ScheduleModel.fromJson({
        'id': 'sched-2',
        'institute_id': 'inst-1',
        'calendar_id': 'cal-1',
        'title': 'Feature Testing',
        'schedule_type': 'Meeting',
        'category': 'Meetings',
        'color': '#4F46E5',
        'priority': 'normal',
        'status': 'scheduled',
        'start_time': '2026-12-30T14:00:00+05:30',
        'end_time': '2026-12-30T15:00:00+05:30',
        'participants': [
          {
            'id': 'p-1',
            'user_id': '4fb04008-db17-4a1b-b0e2-a68040cccfc8',
            'master_user_id': '20000000-0000-0000-0000-000000000001',
            'full_name': 'Naresh Upadhyay',
            'email': 'owner@shamiit.com',
            'participation_role': 'optional',
            'permission': 'can_edit',
            'rsvp_status': 'accepted',
          },
        ],
        'rsvps': [
          {
            'id': 'rsvp-dup',
            'user_id': '4fb04008-db17-4a1b-b0e2-a68040cccfc8',
            'user_name': 'Naresh Upadhyay',
            'status': 'accepted',
          },
          {
            'id': 'rsvp-extra',
            'user_id': 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
            'user_name': 'Mr King Upadhyay',
            'status': 'tentative',
          },
        ],
      });

      expect(schedule.participants, hasLength(2));
      expect(schedule.participants.first.masterUserId, '20000000-0000-0000-0000-000000000001');
      expect(schedule.participants.first.participationRole, 'optional');
      expect(schedule.participants.first.permission, 'can_edit');
      expect(schedule.participants.last.rsvpStatus, 'tentative');
    });

    test('CalendarSummaryModel parses assigned_to_me and pending_invitations', () {
      final summary = CalendarSummaryModel.fromJson({
        'today_count': 2,
        'week_count': 5,
        'categories': {'Operations': 3, 'Meetings': 2},
        'timezone': 'Asia/Kolkata (IST)',
        'assigned_to_me': [
          {
            'id': 'sched-9',
            'title': 'Partner Sync',
            'schedule_type': 'Meeting',
            'category': 'Operations',
            'color': '#10B981',
            'priority': 'normal',
            'status': 'scheduled',
            'start_time': '2026-12-30T10:00:00+05:30',
            'end_time': '2026-12-30T11:00:00+05:30',
            'rsvp_status': 'accepted',
          }
        ],
        'pending_invitations': [],
      });

      expect(summary.todayCount, 2);
      expect(summary.weekCount, 5);
      expect(summary.assignedToMe, hasLength(1));
      expect(summary.assignedToMe.first.title, 'Partner Sync');
      expect(summary.assignedToMe.first.status, 'scheduled');
      expect(summary.assignedToMe.first.category, 'Operations');
    });

    test('AcademicLookupHelper isolates Platform vs School calendar schedule & container types', () {
      final prevMode = ApiService.isPlatformMode;
      try {
        ApiService.isPlatformMode = true;
        final pltCats = AcademicLookupHelper.instance.getCachedLookup('CALENDAR_CATEGORY');
        final pltLabels = pltCats.map((e) => e.label.toLowerCase()).toList();
        expect(pltLabels, contains('partner meeting'));
        expect(pltLabels, isNot(contains('examination')));
        expect(pltLabels, isNot(contains('sports')));
        expect(pltLabels, isNot(contains('class')));

        final pltCalTypes = AcademicLookupHelper.instance.getCachedLookup('CALENDAR_TYPE');
        final pltTypeCodes = pltCalTypes.map((e) => e.code.toLowerCase()).toList();
        expect(pltTypeCodes, contains('operations'));
        expect(pltTypeCodes, isNot(contains('academic')));
        expect(pltTypeCodes, isNot(contains('transport')));

        ApiService.isPlatformMode = false;
        final schCats = AcademicLookupHelper.instance.getCachedLookup('CALENDAR_CATEGORY');
        expect(schCats.map((e) => e.label.toLowerCase()), contains('examination'));
      } finally {
        ApiService.isPlatformMode = prevMode;
      }
    });

    test('ScheduleModel parses recurring virtual instance and recurrence rule', () {
      final s = ScheduleModel.fromJson({
        'id': '11111111-1111-1111-1111-111111111111_inst_2026-12-30',
        'institute_id': 'inst-1',
        'calendar_id': 'cal-1',
        'title': 'Daily Standup',
        'schedule_type': 'Partner Operations',
        'start_time': '2026-12-30T10:00:00+05:30',
        'end_time': '2026-12-30T11:00:00+05:30',
        'is_recurring': true,
        'recurrence': {
          'frequency': 'daily',
          'interval': 1,
          'end_type': 'after_count',
          'end_count': 3,
        },
      });
      expect(s.id, contains('_inst_2026-12-30'));
      expect(s.isRecurring, isTrue);
      expect(s.recurrenceRule?.frequency, 'daily');
      expect(s.recurrenceRule?.endType, 'after_count');
      expect(s.recurrenceRule?.endCount, 3);
    });
  });
}
