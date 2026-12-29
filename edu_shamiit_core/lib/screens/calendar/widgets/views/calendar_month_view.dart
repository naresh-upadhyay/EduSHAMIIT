import 'package:flutter/material.dart';
import '../../models/calendar_models.dart';
import '../../../../utils/date_formatter.dart';

class CalendarMonthView extends StatelessWidget {
  final DateTime selectedDate;
  final List<ScheduleModel> schedules;
  final Function(ScheduleModel schedule) onEventTap;
  final Function(DateTime dateTime, int hour) onSlotTap;

  const CalendarMonthView({
    super.key,
    required this.selectedDate,
    required this.schedules,
    required this.onEventTap,
    required this.onSlotTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primaryColor = theme.primaryColor;
    final firstDayOfMonth = DateTime(selectedDate.year, selectedDate.month, 1);
    final daysInMonth = DateTime(selectedDate.year, selectedDate.month + 1, 0).day;
    final startWeekday = (firstDayOfMonth.weekday - 1) % 7; // Monday = 0
    final weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

    bool isEventOnDay(ScheduleModel s, DateTime day) {
      final startDay = DateTime(s.startTime.year, s.startTime.month, s.startTime.day);
      final endDay = DateTime(s.endTime.year, s.endTime.month, s.endTime.day);
      final targetDay = DateTime(day.year, day.month, day.day);

      return (targetDay.isAtSameMomentAs(startDay) || targetDay.isAfter(startDay)) &&
             (targetDay.isAtSameMomentAs(endDay) || targetDay.isBefore(endDay));
    }

    return LayoutBuilder(
      builder: (context, outerConstraints) {
    final isMobile = outerConstraints.maxWidth < 500;
    final double ts = (outerConstraints.maxWidth / 700).clamp(0.78, 1.0);

    return Column(
      children: [
        // Weekday Headers
        Container(
          height: isMobile ? 28 : 40,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : Colors.white,
            border: Border(
              bottom: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
            ),
          ),
          child: Row(
            children: weekdays.map((w) {
              return Expanded(
                child: Center(
                  child: Text(
                    w,
                    style: TextStyle(
                      fontSize: (12 * ts).roundToDouble(),
                      fontWeight: FontWeight.w700,
                      color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF64748B),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),

        // 7x5 Month Grid
        Expanded(
          child: GridView.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              childAspectRatio: isMobile ? 0.8 : 1.2,
            ),
            itemCount: 35, // 5 weeks
            itemBuilder: (context, index) {
              final dayNum = index - startWeekday + 1;
              final isValidDay = dayNum > 0 && dayNum <= daysInMonth;
              final cellDate = isValidDay ? DateTime(selectedDate.year, selectedDate.month, dayNum) : null;

              final configNow = DateFormatter.wallNowInConfig();
              final isToday = cellDate != null &&
                  cellDate.year == configNow.year &&
                  cellDate.month == configNow.month &&
                  cellDate.day == configNow.day;

              final dayEvents = cellDate != null
                  ? schedules.where((s) => isEventOnDay(s, cellDate)).toList()
                  : <ScheduleModel>[];

              return InkWell(
                onTap: cellDate != null ? () => onSlotTap(cellDate, 9) : null,
                child: Container(
                  padding: EdgeInsets.all(isMobile ? 2 : 4),
                  decoration: BoxDecoration(
                    color: isValidDay
                        ? (isDark ? const Color(0xFF1E293B) : Colors.white)
                        : (isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC)),
                    border: Border.all(
                      color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                      width: 0.5,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Day Number Badge
                      if (isValidDay)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Container(
                              width: isMobile ? 18 : 22,
                              height: isMobile ? 18 : 22,
                              decoration: BoxDecoration(
                                color: isToday ? primaryColor : Colors.transparent,
                                shape: BoxShape.circle,
                              ),
                              child: Center(
                                child: Text(
                                  '$dayNum',
                                  style: TextStyle(
                                    fontSize: (11 * ts).roundToDouble(),
                                    fontWeight: isToday ? FontWeight.w800 : FontWeight.w600,
                                    color: isToday
                                        ? Colors.white
                                        : (isDark ? Colors.white : const Color(0xFF0F172A)),
                                  ),
                                ),
                              ),
                            ),
                            if (dayEvents.isNotEmpty)
                              Text(
                                '${dayEvents.length}',
                                style: TextStyle(
                                  fontSize: (10 * ts).roundToDouble(),
                                  fontWeight: FontWeight.bold,
                                  color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF94A3B8),
                                ),
                              ),
                          ],
                        ),
                      const SizedBox(height: 2),

                      // Schedule Chips
                      Expanded(
                        child: ListView(
                          physics: const NeverScrollableScrollPhysics(),
                          children: [
                            ...dayEvents.take(2).map((event) {
                              final textTint = isDark
                                  ? Color.lerp(event.color, Colors.white, 0.45)!
                                  : event.color;

                              return InkWell(
                                onTap: () => onEventTap(event),
                                child: Container(
                                  margin: const EdgeInsets.only(bottom: 2),
                                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? event.color.withValues(alpha: 0.28)
                                        : event.color.withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                      color: isDark
                                          ? event.color.withValues(alpha: 0.75)
                                          : event.color.withValues(alpha: 0.3),
                                    ),
                                  ),
                                  child: Text(
                                    '${DateFormatter.formatWallTime(event.startTime)} ${event.title}',
                                    style: TextStyle(
                                      fontSize: (10 * ts).roundToDouble(),
                                      fontWeight: FontWeight.w700,
                                      color: textTint,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              );
                            }),
                            if (dayEvents.length > 2)
                              Padding(
                                padding: const EdgeInsets.only(top: 1, left: 4),
                                child: Text(
                                  '+${dayEvents.length - 2} more',
                                  style: TextStyle(
                                    fontSize: (9 * ts).roundToDouble(),
                                    fontWeight: FontWeight.bold,
                                    color: isDark ? Color.lerp(primaryColor, Colors.white, 0.4)! : primaryColor,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
      },
    );
  }
}
