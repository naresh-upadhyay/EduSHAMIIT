import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:edu_shamiit_core/models/student_models.dart';
import 'package:edu_shamiit_core/utils/date_formatter.dart';
import 'package:edu_shamiit_core/screens/library/widgets/dialogs/premium_date_range_dialog.dart';
import 'transport_header_and_tabs.dart';

enum ScheduleRangeMode { today, thisWeek, academicYear }

class StudentScheduleTab extends StatefulWidget {
  final StudentTransportScheduleData scheduleData;
  final Future<void> Function(String startDate, String endDate) onReloadRange;

  const StudentScheduleTab({
    super.key,
    required this.scheduleData,
    required this.onReloadRange,
  });

  @override
  State<StudentScheduleTab> createState() => _StudentScheduleTabState();
}

class _StudentScheduleTabState extends State<StudentScheduleTab> {
  ScheduleRangeMode _mode = ScheduleRangeMode.today;
  int _selectedDayIndex = 0;

  @override
  void didUpdateWidget(covariant StudentScheduleTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedDayIndex >= widget.scheduleData.days.length) {
      _selectedDayIndex = 0;
    }
  }

  Future<void> _selectMode(ScheduleRangeMode mode) async {
    setState(() {
      _mode = mode;
      _selectedDayIndex = 0;
    });
    final now = DateTime.now();
    if (mode == ScheduleRangeMode.today) {
      final d = DateFormat('yyyy-MM-dd').format(now);
      await widget.onReloadRange(d, d);
    } else if (mode == ScheduleRangeMode.thisWeek) {
      final start = DateFormat('yyyy-MM-dd').format(now);
      final end = DateFormat('yyyy-MM-dd').format(now.add(const Duration(days: 6)));
      await widget.onReloadRange(start, end);
    } else {
      // Open Month / Custom Date Range picker or load 30-day calendar window
      final picked = await PremiumDateRangeDialog.showRange(
        context,
        firstDate: DateTime(now.year - 1, 1, 1),
        lastDate: DateTime(now.year + 1, 12, 31),
        initialDateRange: DateTimeRange(
          start: DateTime(now.year, now.month, 1),
          end: DateTime(now.year, now.month + 1, 0),
        ),
        title: 'Select Transport Calendar Range',
      );
      if (picked != null) {
        await widget.onReloadRange(
          DateFormat('yyyy-MM-dd').format(picked.start),
          DateFormat('yyyy-MM-dd').format(picked.end),
        );
      } else {
        final start = DateFormat('yyyy-MM-dd').format(DateTime(now.year, now.month, 1));
        final end = DateFormat('yyyy-MM-dd').format(DateTime(now.year, now.month + 1, 0));
        await widget.onReloadRange(start, end);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final days = widget.scheduleData.days;
    final selectedDay = days.isNotEmpty
        ? days[_selectedDayIndex.clamp(0, days.length - 1)]
        : null;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        // Segment Control: Today | This Week | Academic Year
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: TransportTheme.border),
          ),
          child: Row(
            children: [
              _SegmentButton(
                label: 'Today',
                active: _mode == ScheduleRangeMode.today,
                onTap: () => _selectMode(ScheduleRangeMode.today),
              ),
              _SegmentButton(
                label: 'This Week',
                active: _mode == ScheduleRangeMode.thisWeek,
                onTap: () => _selectMode(ScheduleRangeMode.thisWeek),
              ),
              _SegmentButton(
                label: 'Academic Year',
                active: _mode == ScheduleRangeMode.academicYear,
                onTap: () => _selectMode(ScheduleRangeMode.academicYear),
              ),
            ],
          ),
        ),

        if (days.length > 1) ...[
          const SizedBox(height: 12),
          SizedBox(
            height: 68,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: days.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (ctx, i) {
                final d = days[i];
                final parsed = DateTime.tryParse(d.date);
                final isSelected = i == _selectedDayIndex;
                final dotColor = !d.isOperational
                    ? TransportTheme.red
                    : (d.onLeave ? TransportTheme.amber : TransportTheme.green);

                return InkWell(
                  onTap: () => setState(() => _selectedDayIndex = i),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    width: 62,
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                    decoration: BoxDecoration(
                      color: isSelected ? TransportTheme.primary : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isSelected ? TransportTheme.primary : TransportTheme.border,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          d.dayName,
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: isSelected ? Colors.white70 : TransportTheme.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          parsed != null ? '${parsed.day}' : d.date,
                          style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: isSelected ? Colors.white : TransportTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: isSelected ? Colors.white : dotColor,
                            shape: BoxShape.circle,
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

        const SizedBox(height: 12),

        if (selectedDay == null)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: TransportTheme.border),
            ),
            child: Center(
              child: Text(
                'No schedule entries available for this range.',
                style: GoogleFonts.inter(color: TransportTheme.textSecondary),
              ),
            ),
          )
        else ...[
          // Selected Date & Academic Status Header
          _DateHeaderCard(day: selectedDay),
          const SizedBox(height: 16),

          if (!selectedDay.isOperational)
            _NonOperationalNoticeCard(day: selectedDay)
          else ...[
            if (selectedDay.onLeave)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: TransportTheme.amberSoft,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: TransportTheme.amber.withValues(alpha: 0.4)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.event_busy_rounded, color: TransportTheme.amber, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'You have an approved leave on this day. Bus remains scheduled for the route, and the driver is notified not to wait at your stop.',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF92400E),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            Text(
              "Today's Bus Schedule",
              style: GoogleFonts.inter(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: TransportTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _PickupDropSummaryCard(
                    icon: Icons.directions_bus_rounded,
                    iconBg: TransportTheme.greenSoft,
                    iconFg: TransportTheme.green,
                    title: 'Pickup (Home to Institute)',
                    time: selectedDay.pickupSummary?.time ?? '--',
                    subtitle: 'From ${selectedDay.pickupSummary?.stopName ?? 'Assigned Stop'}',
                    enabled: selectedDay.pickupSummary?.enabled ?? true,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _PickupDropSummaryCard(
                    icon: Icons.flag_rounded,
                    iconBg: TransportTheme.primarySoft,
                    iconFg: TransportTheme.primary,
                    title: 'Drop (Institute to Home)',
                    time: selectedDay.dropSummary?.time ?? '--',
                    subtitle: 'To ${selectedDay.dropSummary?.stopName ?? 'Assigned Stop'}',
                    enabled: selectedDay.dropSummary?.enabled ?? true,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 16),

            // Full Trip Schedule Card (Morning & Afternoon side-by-side)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: TransportTheme.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Full Trip Schedule',
                    style: GoogleFonts.inter(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: TransportTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final morningCol = _TripStopsColumn(
                        title: 'Morning Trip',
                        subtitle: '(Home → Institute)',
                        headerBg: const Color(0xFFEFF6FF),
                        icon: Icons.wb_sunny_outlined,
                        iconColor: const Color(0xFF2563EB),
                        stops: selectedDay.pickupSummary?.stops ?? const [],
                      );
                      final afternoonCol = _TripStopsColumn(
                        title: 'Afternoon Trip',
                        subtitle: '(Institute → Home)',
                        headerBg: const Color(0xFFFFF7ED),
                        icon: Icons.nights_stay_outlined,
                        iconColor: const Color(0xFFEA580C),
                        stops: selectedDay.dropSummary?.stops ?? const [],
                      );
                      if (constraints.maxWidth < 330) {
                        return Column(
                          children: [
                            morningCol,
                            const SizedBox(height: 10),
                            afternoonCol,
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: morningCol),
                          const SizedBox(width: 10),
                          Expanded(child: afternoonCol),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 14),

          // Info Notice Footer
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFEEF2FF),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: TransportTheme.primaryMid),
            ),
            child: Row(
              children: [
                const Icon(Icons.info_outline_rounded, color: TransportTheme.primary, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.scheduleData.notice.isNotEmpty
                        ? widget.scheduleData.notice
                        : 'Schedule may change due to traffic or weather. You will be notified in Alerts.',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: TransportTheme.textPrimary,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _SegmentButton extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _SegmentButton({
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: active ? TransportTheme.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: active ? Colors.white : TransportTheme.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _DateHeaderCard extends StatelessWidget {
  final TransportScheduleDay day;

  const _DateHeaderCard({required this.day});

  @override
  Widget build(BuildContext context) {
    final parsed = DateTime.tryParse(day.date);
    final now = DateTime.now();
    final isToday = parsed != null &&
        parsed.year == now.year &&
        parsed.month == now.month &&
        parsed.day == now.day;
    final formattedDate = parsed != null
        ? '${isToday ? 'Today, ' : ''}${DateFormatter.formatDateWithWeekday(parsed)}'
        : day.date;

    Color statusBg = TransportTheme.greenSoft;
    Color statusFg = TransportTheme.green;
    IconData statusIcon = Icons.check_rounded;

    if (!day.isOperational) {
      statusBg = TransportTheme.redSoft;
      statusFg = TransportTheme.red;
      statusIcon = Icons.block_rounded;
    } else if (day.dayStatus == 'on_leave' || day.dayStatus == 'modified_schedule') {
      statusBg = TransportTheme.amberSoft;
      statusFg = TransportTheme.amber;
      statusIcon = Icons.info_outline_rounded;
    } else if (day.dayStatus == 'exam_day' || day.dayStatus == 'special_working_day') {
      statusBg = TransportTheme.primarySoft;
      statusFg = TransportTheme.primary;
      statusIcon = Icons.event_available_rounded;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: TransportTheme.border),
      ),
      child: Row(
        children: [
          const Icon(Icons.calendar_month_rounded, size: 18, color: TransportTheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              formattedDate,
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: TransportTheme.textPrimary,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: statusBg,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(statusIcon, size: 13, color: statusFg),
                const SizedBox(width: 4),
                Text(
                  day.academicLabel,
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: statusFg,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NonOperationalNoticeCard extends StatelessWidget {
  final TransportScheduleDay day;

  const _NonOperationalNoticeCard({required this.day});

  @override
  Widget build(BuildContext context) {
    final reason = day.cancellationReason ?? day.holidayTitle ?? day.academicLabel;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: TransportTheme.red.withValues(alpha: 0.3)),
      ),
      child: Column(
        children: [
          const CircleAvatar(
            radius: 26,
            backgroundColor: TransportTheme.redSoft,
            child: Icon(Icons.directions_bus_outlined, color: TransportTheme.red, size: 28),
          ),
          const SizedBox(height: 12),
          Text(
            'No Institute Bus Service Scheduled',
            style: GoogleFonts.inter(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: TransportTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            reason,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: TransportTheme.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _PickupDropSummaryCard extends StatelessWidget {
  final IconData icon;
  final Color iconBg;
  final Color iconFg;
  final String title;
  final String time;
  final String subtitle;
  final bool enabled;

  const _PickupDropSummaryCard({
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    required this.title,
    required this.time,
    required this.subtitle,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: TransportTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 17,
                backgroundColor: iconBg,
                child: Icon(icon, color: iconFg, size: 18),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: TransportTheme.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            enabled ? time : 'Not Opted',
            style: GoogleFonts.inter(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: TransportTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 11.5,
              color: TransportTheme.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _TripStopsColumn extends StatelessWidget {
  final String title;
  final String subtitle;
  final Color headerBg;
  final IconData icon;
  final Color iconColor;
  final List<TransportScheduleStopTime> stops;

  const _TripStopsColumn({
    required this.title,
    required this.subtitle,
    required this.headerBg,
    required this.icon,
    required this.iconColor,
    required this.stops,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: TransportTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: headerBg,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(13)),
            ),
            child: Row(
              children: [
                Icon(icon, color: iconColor, size: 20),
                const SizedBox(width: 7),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: TransportTheme.textPrimary,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: GoogleFonts.inter(
                          fontSize: 10.5,
                          color: TransportTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
            child: Column(
              children: stops.map((s) {
                return Container(
                  margin: const EdgeInsets.symmetric(vertical: 2),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  decoration: BoxDecoration(
                    color: s.isMyStop ? TransportTheme.primarySoft : Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          s.isMyStop ? '${s.stopName} (My Stop)' : s.stopName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: s.isMyStop ? FontWeight.w800 : FontWeight.w500,
                            color: s.isMyStop
                                ? TransportTheme.primary
                                : TransportTheme.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        s.time,
                        style: GoogleFonts.inter(
                          fontSize: 10.5,
                          fontWeight: s.isMyStop ? FontWeight.w800 : FontWeight.w600,
                          color: s.isMyStop
                              ? TransportTheme.primary
                              : TransportTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }
}
