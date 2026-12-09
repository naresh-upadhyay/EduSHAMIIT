import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../models/space_booking_models.dart';
import '../../../../../utils/date_formatter.dart';

class SpaceBookingWeekView extends StatefulWidget {
  final DateTime selectedDate;
  final List<SpaceTimelineRoom> rooms;
  final String selectedPurpose;
  final Function(SpaceBookingRequestItem item)? onInspectRequest;
  final Function(DateTime date, String time)? onSlotTap;

  const SpaceBookingWeekView({
    super.key,
    required this.selectedDate,
    required this.rooms,
    this.selectedPurpose = 'All',
    this.onInspectRequest,
    this.onSlotTap,
  });

  @override
  State<SpaceBookingWeekView> createState() => _SpaceBookingWeekViewState();
}

class _SpaceBookingWeekViewState extends State<SpaceBookingWeekView> {
  static const double _hourHeight = 60.0;
  static const double _minEventHeight = 26.0;
  late final ScrollController _scrollController;

  @override
  void initState() {
    super.initState();
    // Scroll to 7:00 AM initially so active campus hours are immediately visible,
    // while keeping the full 24-hour (12 AM - 11 PM) timeline scrollable.
    _scrollController = ScrollController(initialScrollOffset: 7 * _hourHeight);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  List<DateTime> _getWeekDays(DateTime date) {
    final startOfWeek = date.subtract(Duration(days: (date.weekday - 1) % 7));
    return List.generate(7, (i) => startOfWeek.add(Duration(days: i)));
  }

  int? _parseMinutesFromMidnight(String timeStr) {
    if (timeStr.trim().isEmpty) return null;
    try {
      final clean = timeStr.trim().toUpperCase();
      final isPM = clean.contains('PM');
      final isAM = clean.contains('AM');
      final digits = clean.replaceAll(RegExp(r'[^\d:]'), '');
      final parts = digits.split(':');
      if (parts.isNotEmpty && parts[0].isNotEmpty) {
        int h = int.parse(parts[0]);
        final int m = parts.length > 1 && parts[1].isNotEmpty ? int.parse(parts[1]) : 0;
        if (isPM && h < 12) h += 12;
        if (isAM && h == 12) h = 0;
        return (h.clamp(0, 23) * 60) + m.clamp(0, 59);
      }
    } catch (_) {}
    return null;
  }

  bool _isBookingOnDay(SpaceTimelineBooking b, DateTime day) {
    final dayStr = DateFormat('yyyy-MM-dd').format(day);
    if (b.bookingDate.isNotEmpty) {
      if (b.bookingDate == dayStr) return true;
      final parsed = DateTime.tryParse(b.bookingDate);
      if (parsed != null && DateUtils.isSameDay(parsed, day)) return true;
    }
    if (b.startDatetime != null) {
      return DateUtils.isSameDay(b.startDatetime!, day);
    }
    return false;
  }

  Color _getEventColor(SpaceTimelineBooking b) {
    final text = '${b.purpose} ${b.title}'.toLowerCase();
    if (text.contains('practical') || text.contains('lab') || text.contains('training')) {
      return const Color(0xFF7C3AED);
    }
    if (text.contains('meeting') || text.contains('conference')) {
      return const Color(0xFF10B981);
    }
    if (text.contains('workshop') || text.contains('seminar')) {
      return const Color(0xFFD97706);
    }
    if (text.contains('exam') || text.contains('test')) {
      return const Color(0xFFE11D48);
    }
    if (text.contains('club') || text.contains('cultural') || text.contains('sports')) {
      return const Color(0xFF06B6D4);
    }
    return Theme.of(context).colorScheme.primary;
  }

  List<_PositionedBooking> _computeDayLayout(List<_BookingEntry> dayEntries) {
    if (dayEntries.isEmpty) return const [];

    final items = dayEntries.map((entry) {
      final b = entry.booking;
      int startMin = _parseMinutesFromMidnight(b.startTime) ??
          (b.startDatetime != null
              ? (b.startDatetime!.hour * 60 + b.startDatetime!.minute)
              : 9 * 60);
      int endMin = _parseMinutesFromMidnight(b.endTime) ??
          (b.endDatetime != null
              ? (b.endDatetime!.hour * 60 + b.endDatetime!.minute)
              : startMin + math.max(30, b.durationMinutes));

      if (endMin <= startMin) {
        endMin = math.min(24 * 60, startMin + math.max(30, b.durationMinutes));
      }
      startMin = startMin.clamp(0, 24 * 60 - 15);
      endMin = endMin.clamp(startMin + 15, 24 * 60);

      return _LayoutNode(entry: entry, startMin: startMin, endMin: endMin);
    }).toList();

    items.sort((a, b) {
      final cmp = a.startMin.compareTo(b.startMin);
      return cmp != 0 ? cmp : b.endMin.compareTo(a.endMin);
    });

    // Connected-component clustering for accurate side-by-side lanes
    final List<List<_LayoutNode>> clusters = [];
    List<_LayoutNode> currentCluster = [];
    int clusterEnd = -1;

    for (final node in items) {
      if (currentCluster.isEmpty || node.startMin < clusterEnd) {
        currentCluster.add(node);
        clusterEnd = math.max(clusterEnd, node.endMin);
      } else {
        clusters.add(currentCluster);
        currentCluster = [node];
        clusterEnd = node.endMin;
      }
    }
    if (currentCluster.isNotEmpty) {
      clusters.add(currentCluster);
    }

    final List<_PositionedBooking> positioned = [];
    for (final cluster in clusters) {
      final List<int> laneEnds = [];
      for (final node in cluster) {
        int assignedLane = -1;
        for (int i = 0; i < laneEnds.length; i++) {
          if (laneEnds[i] <= node.startMin) {
            assignedLane = i;
            laneEnds[i] = node.endMin;
            break;
          }
        }
        if (assignedLane == -1) {
          assignedLane = laneEnds.length;
          laneEnds.add(node.endMin);
        }
        node.laneIndex = assignedLane;
      }

      final totalLanes = math.max(1, laneEnds.length);
      for (final node in cluster) {
        final top = (node.startMin / 60.0) * _hourHeight;
        final rawHeight = ((node.endMin - node.startMin) / 60.0) * _hourHeight;
        final height = math.max(_minEventHeight, rawHeight);
        positioned.add(_PositionedBooking(
          entry: node.entry,
          top: top,
          height: height,
          laneIndex: node.laneIndex,
          totalLanes: totalLanes,
        ));
      }
    }

    return positioned;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primaryColor = theme.colorScheme.primary;

    final cardBorder = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final gridLineColor =
        isDark ? const Color(0xFF334155).withValues(alpha: 0.65) : const Color(0xFFF1F5F9);

    final weekDays = _getWeekDays(widget.selectedDate);

    // Collect all bookings across filtered rooms
    final List<_BookingEntry> allBookings = [];
    for (final room in widget.rooms) {
      for (final b in room.bookings) {
        if (widget.selectedPurpose != 'All') {
          final p = widget.selectedPurpose.toLowerCase();
          final titleLower = b.title.toLowerCase();
          final purposeLower = b.purpose.toLowerCase();
          if (!titleLower.contains(p) &&
              !purposeLower.contains(p) &&
              !p.contains(purposeLower)) {
            continue;
          }
        }
        allBookings.add(_BookingEntry(booking: b, room: room));
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isMobile = constraints.maxWidth < 550;
        final timeColWidth = isMobile ? 48.0 : 70.0;

        return Column(
          children: [
            // 1. Week Header Row (Mon..Sun) matching CalendarWeekViewWidget
            Container(
              height: isMobile ? 46 : 56,
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
                border: Border(bottom: BorderSide(color: cardBorder)),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: timeColWidth,
                    child: Center(
                      child: Text(
                        isMobile ? '' : 'GMT+5:30',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: textSecondary,
                        ),
                      ),
                    ),
                  ),
                  ...weekDays.map((day) {
                    final now = DateTime.now();
                    final isToday = DateUtils.isSameDay(day, now);
                    final isSelected = DateUtils.isSameDay(day, widget.selectedDate);

                    return Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          border: Border(left: BorderSide(color: cardBorder)),
                          color: isSelected
                              ? primaryColor.withValues(alpha: 0.06)
                              : Colors.transparent,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              DateFormat('EEE').format(day),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: isToday ? primaryColor : textSecondary,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Container(
                              width: isMobile ? 22 : 26,
                              height: isMobile ? 22 : 26,
                              decoration: BoxDecoration(
                                color: isToday
                                    ? primaryColor
                                    : (isSelected
                                        ? primaryColor.withValues(alpha: 0.22)
                                        : Colors.transparent),
                                shape: BoxShape.circle,
                              ),
                              child: Center(
                                child: Text(
                                  '${day.day}',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: isToday
                                        ? Colors.white
                                        : (isSelected ? primaryColor : textPrimary),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),

            // 2. Full 24-Hour Scrollable Timeline Grid (12:00 AM - 11:00 PM)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 560),
              child: SingleChildScrollView(
                controller: _scrollController,
                child: SizedBox(
                  height: 24 * _hourHeight,
                  child: Stack(
                    children: [
                      // Hour Grid Background Lines & Clickable Slots
                      Column(
                        children: List.generate(24, (hour) {
                          final displayHour = DateFormatter.is24Hour
                              ? DateFormat('HH:00').format(DateTime(2026, 1, 1, hour))
                              : (isMobile
                                  ? DateFormat('h a').format(DateTime(2026, 1, 1, hour))
                                  : DateFormat('hh:00 a').format(DateTime(2026, 1, 1, hour)));

                          return SizedBox(
                            height: _hourHeight,
                            child: Row(
                              children: [
                                SizedBox(
                                  width: timeColWidth,
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 8, top: 4),
                                    child: Text(
                                      displayHour,
                                      textAlign: TextAlign.right,
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                        color: textSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                                ...weekDays.map((day) {
                                  return Expanded(
                                    child: InkWell(
                                      onTap: () {
                                        widget.onSlotTap?.call(
                                          day,
                                          '${hour.toString().padLeft(2, '0')}:00',
                                        );
                                      },
                                      child: Container(
                                        decoration: BoxDecoration(
                                          border: Border(
                                            top: BorderSide(color: gridLineColor, width: 1),
                                            left: BorderSide(color: cardBorder, width: 1),
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                              ],
                            ),
                          );
                        }),
                      ),

                      // Red Current Time Line Indicator
                      _buildCurrentTimeIndicator(weekDays, timeColWidth),

                      // Positioned Space Bookings Overlay with Side-by-Side Overlap Lanes
                      Positioned.fill(
                        child: Padding(
                          padding: EdgeInsets.only(left: timeColWidth),
                          child: Row(
                            children: weekDays.map((day) {
                              final dayEntries = allBookings
                                  .where((e) => _isBookingOnDay(e.booking, day))
                                  .toList();
                              final positioned = _computeDayLayout(dayEntries);

                              return Expanded(
                                child: LayoutBuilder(
                                  builder: (context, colConstraints) {
                                    final colWidth = colConstraints.maxWidth;
                                    return Stack(
                                      children: positioned.map((pb) {
                                        final laneW = (colWidth - 2) / pb.totalLanes;
                                        final left = 1.0 + (pb.laneIndex * laneW);
                                        final width =
                                            (laneW - 2.0).clamp(12.0, colWidth);

                                        return Positioned(
                                          top: pb.top + 1,
                                          left: left,
                                          width: width,
                                          height: math.max(20.0, pb.height - 2),
                                          child: _buildBookingCard(
                                            pb.entry,
                                            day,
                                            pb.height,
                                            pb.totalLanes,
                                            isDark,
                                          ),
                                        );
                                      }).toList(),
                                    );
                                  },
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildCurrentTimeIndicator(List<DateTime> weekDays, double timeColWidth) {
    final now = DateTime.now();
    final todayIndex = weekDays.indexWhere((d) => DateUtils.isSameDay(d, now));
    if (todayIndex == -1) return const SizedBox.shrink();

    final minutesFromMidnight = now.hour * 60 + now.minute;
    final topPosition = (minutesFromMidnight / 60.0) * _hourHeight;

    return Positioned(
      top: topPosition,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Row(
          children: [
            Container(
              width: timeColWidth,
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.only(right: 4),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  DateFormatter.formatTime(now),
                  style: const TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final dayWidth = constraints.maxWidth / 7;
                  return Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.centerLeft,
                    children: [
                      const Divider(color: Color(0xFFEF4444), height: 2, thickness: 1.8),
                      Positioned(
                        left: (todayIndex * dayWidth) - 4,
                        child: Container(
                          width: 9,
                          height: 9,
                          decoration: const BoxDecoration(
                            color: Color(0xFFEF4444),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBookingCard(
    _BookingEntry entry,
    DateTime day,
    double height,
    int totalLanes,
    bool isDark,
  ) {
    final b = entry.booking;
    final room = entry.room;
    final color = _getEventColor(b);
    final spaceLabel = room.roomNumber.isNotEmpty ? room.roomNumber : room.roomName;
    final showSubtitle = height >= 40;
    final bgColor = isDark
        ? Color.alphaBlend(color.withValues(alpha: 0.28), const Color(0xFF0F172A))
        : Color.alphaBlend(color.withValues(alpha: 0.14), Colors.white);

    return Tooltip(
      message:
          '${b.title}\nSpace: ${room.roomName} ($spaceLabel)\nTime: ${b.startTime} - ${b.endTime}\nOrganizer: ${b.organizerName}',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            widget.onInspectRequest?.call(SpaceBookingRequestItem(
              id: b.id,
              bookingRef: b.bookingRef.isNotEmpty
                  ? b.bookingRef
                  : 'SB-${b.id.substring(0, math.min(8, b.id.length))}',
              title: b.title,
              purpose: b.purpose,
              category: 'Academic',
              priority: 'Normal',
              status: b.status,
              isApproved: true,
              bookingDate: b.bookingDate.isNotEmpty
                  ? b.bookingDate
                  : DateFormatter.formatDate(day),
              startTime: b.startTime,
              endTime: b.endTime,
              formattedSchedule: '${b.startTime} - ${b.endTime}',
              roomId: room.roomId,
              roomName: room.roomName,
              roomType: room.roomType,
              spaceDisplay: '$spaceLabel - ${room.roomName}',
              buildingId: room.buildingId,
              buildingName: room.buildingName,
              organizerName: b.organizerName,
              organizerRole: b.organizerRole,
              requestedByDisplay: '${b.organizerName} (${b.organizerRole})',
              attendeeCount: room.capacity > 0 ? room.capacity : 30,
              isRecurring: b.isRecurring,
            ));
          },
          borderRadius: BorderRadius.circular(5),
          child: Container(
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(
                color: color.withValues(alpha: 0.45),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.08),
                  blurRadius: 3,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: 3,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: const BorderRadius.horizontal(
                      left: Radius.circular(4),
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          b.title,
                          style: TextStyle(
                            fontSize: totalLanes > 2 ? 9.5 : 10.5,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                            height: 1.15,
                          ),
                          maxLines: showSubtitle ? 1 : 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (showSubtitle) ...[
                          const SizedBox(height: 1),
                          Text(
                            totalLanes > 2
                                ? spaceLabel
                                : '$spaceLabel • ${b.startTime}',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w600,
                              color: isDark ? const Color(0xFFCBD5E1) : color,
                              height: 1.1,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BookingEntry {
  final SpaceTimelineBooking booking;
  final SpaceTimelineRoom room;
  const _BookingEntry({required this.booking, required this.room});
}

class _LayoutNode {
  final _BookingEntry entry;
  final int startMin;
  final int endMin;
  int laneIndex = 0;

  _LayoutNode({
    required this.entry,
    required this.startMin,
    required this.endMin,
  });
}

class _PositionedBooking {
  final _BookingEntry entry;
  final double top;
  final double height;
  final int laneIndex;
  final int totalLanes;

  const _PositionedBooking({
    required this.entry,
    required this.top,
    required this.height,
    required this.laneIndex,
    required this.totalLanes,
  });
}
