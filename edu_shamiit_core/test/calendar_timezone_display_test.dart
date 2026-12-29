import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/utils/date_formatter.dart';
import 'package:edu_shamiit_core/screens/calendar/models/calendar_models.dart';
import 'package:edu_shamiit_core/screens/calendar/widgets/calendar_legend_bar.dart';
import 'package:edu_shamiit_core/screens/calendar/widgets/views/calendar_agenda_view.dart';
import 'package:edu_shamiit_core/screens/calendar/widgets/views/calendar_day_view.dart';
import 'package:edu_shamiit_core/screens/calendar/widgets/views/calendar_month_view.dart';
import 'package:edu_shamiit_core/screens/calendar/widgets/views/calendar_timeline_view.dart';
import 'package:edu_shamiit_core/screens/calendar/widgets/views/calendar_week_view.dart';

void main() {
  group('Calendar schedule timezone & display regression', () {
    setUp(() {
      DateFormatter.configure(
        timezone: '(UTC+05:30) Asia/Kolkata',
        dateFormat: 'May 24, 2025 (MMM DD, YYYY)',
        timeFormat: '12 Hour (hh:mm AM/PM)',
      );
    });

    ScheduleModel buildSampleSchedule() {
      return ScheduleModel.fromJson({
        'id': 'sched-1',
        'institute_id': 'inst-1',
        'calendar_id': 'cal-1',
        'title': 'ju',
        'schedule_type': 'Meeting',
        'category': 'General',
        'color': '#8B5CF6',
        'priority': 'normal',
        'status': 'scheduled',
        'start_time': '2026-12-29T12:30:00+00:00',
        'end_time': '2026-12-29T13:30:00+00:00',
        'timezone': 'Asia/Kolkata',
      });
    }

    test('ScheduleModel converts UTC once to non-UTC wall clock without double offset', () {
      final s = buildSampleSchedule();
      expect(s.startTime.isUtc, isFalse);
      expect(s.startTime.hour, 18);
      expect(s.startTime.minute, 0);
      expect(s.endTime.hour, 19);
      expect(s.endTime.minute, 0);
      expect(DateFormatter.formatWallTime(s.startTime), '06:00 PM');
      expect(DateFormatter.formatWallTime(s.endTime), '07:00 PM');
    });

    test('ScheduleModel adapts cleanly to Dubai, New York, and UTC configs', () {
      DateFormatter.configure(
        timezone: '(UTC+04:00) Asia/Dubai',
        timeFormat: '12 Hour (hh:mm AM/PM)',
      );
      final dubai = buildSampleSchedule();
      expect(dubai.startTime.hour, 16);
      expect(dubai.startTime.minute, 30);
      expect(DateFormatter.formatWallTime(dubai.startTime), '04:30 PM');
      expect(DateFormatter.utcOffsetLabel, 'GMT+4');

      DateFormatter.configure(
        timezone: '(UTC-05:00) America/New_York',
        timeFormat: '24 Hour (HH:mm)',
      );
      final ny = buildSampleSchedule();
      expect(ny.startTime.hour, 7);
      expect(ny.startTime.minute, 30);
      expect(DateFormatter.formatWallTime(ny.startTime), '07:30');
      expect(DateFormatter.utcOffsetLabel, 'GMT-5');

      DateFormatter.configure(
        timezone: '(UTC+00:00) UTC',
        timeFormat: '12 Hour (hh:mm AM/PM)',
      );
      final utc = buildSampleSchedule();
      expect(utc.startTime.hour, 12);
      expect(utc.startTime.minute, 30);
      expect(DateFormatter.formatWallTime(utc.startTime), '12:30 PM');
      expect(DateFormatter.utcOffsetLabel, 'UTC');
    });

    testWidgets('Week view renders card in 06:00 PM slot with 06:00 PM – 07:00 PM label and top-aligned hour label', (tester) async {
      final schedule = buildSampleSchedule();
      final selectedDate = DateTime(2026, 12, 29);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 1200,
                height: 800,
                child: CalendarWeekViewWidget(
                  selectedDate: selectedDate,
                  schedules: [schedule],
                  onEventTap: (_) {},
                  onSlotTap: (_, __) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('GMT+5:30'), findsOneWidget);
      expect(find.text('06:00 PM – 07:00 PM'), findsOneWidget);
      expect(find.textContaining('11:30 PM'), findsNothing);
      expect(find.textContaining('12:30 AM'), findsNothing);

      // Verify 06:00 PM axis label aligns near the top boundary of the 18:00 card
      final axisTop = tester.getTopLeft(find.text('06:00 PM')).dy;
      final cardTop = tester.getTopLeft(find.text('06:00 PM – 07:00 PM')).dy;
      expect((cardTop - axisTop).abs(), lessThan(18.0));
    });

    testWidgets('Day, Month, Agenda, Timeline views and Legend Bar render configured wall time without double offset', (tester) async {
      final schedule = buildSampleSchedule();
      final selectedDate = DateTime(2026, 12, 29);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    SizedBox(
                      width: 1000,
                      height: 400,
                      child: CalendarDayView(
                        selectedDate: selectedDate,
                        schedules: [schedule],
                        onEventTap: (_) {},
                        onSlotTap: (_, __) {},
                      ),
                    ),
                    SizedBox(
                      width: 1000,
                      height: 400,
                      child: CalendarMonthView(
                        selectedDate: selectedDate,
                        schedules: [schedule],
                        onEventTap: (_) {},
                        onSlotTap: (_, __) {},
                      ),
                    ),
                    SizedBox(
                      width: 1000,
                      height: 300,
                      child: CalendarAgendaView(
                        selectedDate: selectedDate,
                        schedules: [schedule],
                        onEventTap: (_) {},
                      ),
                    ),
                    SizedBox(
                      width: 1000,
                      height: 300,
                      child: CalendarTimelineView(
                        selectedDate: selectedDate,
                        schedules: [schedule],
                        resources: [
                          CalendarResourceModel(
                            id: 'r1',
                            name: 'General Room',
                            code: 'GR-1',
                            type: 'room',
                            capacity: 10,
                          ),
                        ],
                        onEventTap: (_) {},
                      ),
                    ),
                    const CalendarLegendBarWidget(),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('06:00 PM'), findsWidgets);
      expect(find.text('All times are shown in Asia/Kolkata (GMT+5:30)'), findsOneWidget);
      expect(find.textContaining('11:30 PM'), findsNothing);
    });
  });
}
