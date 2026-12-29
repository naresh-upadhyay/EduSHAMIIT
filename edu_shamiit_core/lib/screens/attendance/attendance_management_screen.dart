import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../constants/app_fonts.dart';
import '../../providers/permission_provider.dart';
import '../../utils/responsive.dart';
import '../../utils/tab_url_sync.dart';
import '../../utils/date_formatter.dart';
import 'providers/attendance_provider.dart';
import 'widgets/daily_attendance_tab.dart';
import 'widgets/staff_attendance_tab.dart';
import 'widgets/leave_permissions_tab.dart';
import 'widgets/student_leave_management_tab.dart';
import 'widgets/bulk_operations_tab.dart';
import 'widgets/attendance_insights_tab.dart';
import 'widgets/attendance_settings_tab.dart';
import 'widgets/attendance_corrections_tab.dart';

class _AttendanceTabDef {
  final int id;
  final String label;
  final IconData icon;
  final Widget Function() builder;

  const _AttendanceTabDef({
    required this.id,
    required this.label,
    required this.icon,
    required this.builder,
  });
}

class AttendanceManagementScreen extends ConsumerStatefulWidget {
  final int initialTab;
  final String? initialLeaveId;
  const AttendanceManagementScreen({
    super.key,
    this.initialTab = 0,
    this.initialLeaveId,
  });

  @override
  ConsumerState<AttendanceManagementScreen> createState() =>
      _AttendanceManagementScreenState();
}

class _AttendanceManagementScreenState
    extends ConsumerState<AttendanceManagementScreen> {
  final Map<int, Widget> _cachedTabWidgets = {};
  StreamSubscription<TabSyncEvent>? _tabSyncSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      updateTabUrl('/admin/attendance?tab=${widget.initialTab}', widget.initialTab);
      if (widget.initialTab != ref.read(attendanceProvider).activeTab) {
        ref.read(attendanceProvider.notifier).setTab(widget.initialTab);
      }
    });
    _tabSyncSub = listenTabSyncForPath('/admin/attendance', (tab) {
      if (!mounted) return;
      if (ref.read(attendanceProvider).activeTab != tab) {
        ref.read(attendanceProvider.notifier).setTab(tab);
      }
    });
  }

  @override
  void didUpdateWidget(covariant AttendanceManagementScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          updateTabUrl('/admin/attendance?tab=${widget.initialTab}', widget.initialTab);
          ref.read(attendanceProvider.notifier).setTab(widget.initialTab);
        }
      });
    }
  }

  @override
  void dispose() {
    _tabSyncSub?.cancel();
    super.dispose();
  }

  Widget _getTabWidget(int tabId, Widget Function() builder) {
    return _cachedTabWidgets.putIfAbsent(tabId, builder);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(attendanceProvider);
    final notifier = ref.read(attendanceProvider.notifier);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isDesktop = Responsive.isDesktop(context);

    final perm = ref.watch(permissionProvider);
    bool canViewAttTab(int id) {
      if (!perm.isLoaded || perm.isSystemRoot) return true;
      const keys = {
        0: 'attendance.screen.main.tab.daily.view',
        1: 'attendance.screen.main.tab.staff.view',
        2: 'attendance.screen.main.tab.leaves.view',
        3: 'attendance.screen.main.tab.bulk.view',
        4: 'attendance.screen.main.tab.insights.view',
        5: 'attendance.screen.main.tab.settings.view',
        6: 'attendance.screen.main.tab.students_leave.view',
        7: 'attendance.screen.main.tab.daily.view',
      };
      final k = keys[id];
      return k == null ? true : perm.canViewTab(k);
    }

    final List<_AttendanceTabDef> availableTabs = [
      if (canViewAttTab(0))
        _AttendanceTabDef(
            id: 0,
            label: 'Daily Attendance',
            icon: Icons.calendar_today_rounded,
            builder: () => const DailyAttendanceTab()),
      if (state.isManager && canViewAttTab(1))
        _AttendanceTabDef(
            id: 1,
            label: 'Staff Attendance',
            icon: Icons.badge_outlined,
            builder: () => const StaffAttendanceTab()),
      if (state.isManager && canViewAttTab(2))
        _AttendanceTabDef(
            id: 2,
            label: 'Leave & Permissions',
            icon: Icons.beach_access_rounded,
            builder: () => LeavePermissionsTab(initialLeaveId: widget.initialLeaveId)),
      if (canViewAttTab(6))
        _AttendanceTabDef(
            id: 6,
            label: 'Students Leave',
            icon: Icons.school_outlined,
            builder: () => const StudentLeaveManagementTab()),
      if (canViewAttTab(7))
        _AttendanceTabDef(
            id: 7,
            label: 'Corrections',
            icon: Icons.rule_rounded,
            builder: () => const AttendanceCorrectionsTab()),
      if (canViewAttTab(3))
        _AttendanceTabDef(
            id: 3,
            label: 'Bulk Operations',
            icon: Icons.bolt_rounded,
            builder: () => const BulkOperationsTab()),
      if (canViewAttTab(4))
        _AttendanceTabDef(
            id: 4,
            label: 'Attendance Insights',
            icon: Icons.bar_chart_rounded,
            builder: () => const AttendanceInsightsTab()),
      if (canViewAttTab(5))
        _AttendanceTabDef(
            id: 5,
            label: 'Settings',
            icon: Icons.settings_outlined,
            builder: () => const AttendanceSettingsTab()),
    ];
    if (availableTabs.isEmpty) {
      availableTabs.add(
        _AttendanceTabDef(
          id: 0,
          label: 'Daily Attendance',
          icon: Icons.calendar_today_rounded,
          builder: () => const DailyAttendanceTab(),
        ),
      );
    }
    if (!availableTabs.any((t) => t.id == state.activeTab)) {
      final firstId = availableTabs.first.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          notifier.setTab(firstId);
          updateTabUrl('/admin/attendance', firstId);
        }
      });
    }

    final activeTabDef = availableTabs.firstWhere(
      (t) => t.id == state.activeTab,
      orElse: () => availableTabs.first,
    );

    // Listen for error and success messages
    ref.listen<AttendanceState>(attendanceProvider, (previous, next) {
      if (next.errorMessage != null &&
          next.errorMessage != previous?.errorMessage) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(next.errorMessage!),
            backgroundColor: const Color(0xFFEF4444),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      if (next.successMessage != null &&
          next.successMessage != previous?.successMessage) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(next.successMessage!),
            backgroundColor: const Color(0xFF10B981),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    });

    final scaffoldBg =
        isDark ? const Color(0xFF090D1A) : const Color(0xFFF8FAFC);

    return Scaffold(
      backgroundColor: scaffoldBg,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Top Header Bar (Title, Date Navigator Pill, Profile, Actions)
          _buildHeaderBar(context, ref, state, notifier, isDark, theme),

          // 2. 5 Dynamic Summary Metric KPI Cards
          _buildSummaryKpiCards(state, notifier, isDesktop, isDark, theme),

          // 3. Underline Tab Navigation Bar (Left Aligned)
          _buildTabBar(availableTabs, state, notifier, isDark, theme),

          // 4. Tab Views (High-Performance Active Tab View Switcher)
          Expanded(
            child: KeyedSubtree(
              key: ValueKey('attendance_tab_${state.activeTab}'),
              child: _getTabWidget(state.activeTab, activeTabDef.builder),
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================================================
  // 1. HEADER BAR (Fully Responsive for Desktop, Tablet, Split-Screen & Mobile)
  // ==========================================================================
  Widget _buildHeaderBar(
    BuildContext context,
    WidgetRef ref,
    AttendanceState state,
    AttendanceNotifier notifier,
    bool isDark,
    ThemeData theme,
  ) {
    final dateStr = DateFormatter.formatDateWithWeekday(state.selectedDate);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        border: Border(
            bottom: BorderSide(
                color: isDark
                    ? const Color(0xFF1E293B)
                    : const Color(0xFFE2E8F0))),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 1050;
          final isVeryCompact = constraints.maxWidth < 700;

          // Date Navigator Pill Widget: < 21 Aug 2026, Fri >
          final datePickerPill = Container(
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E293B) : Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                  color: isDark
                      ? const Color(0xFF334155)
                      : const Color(0xFFE2E8F0)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.03),
                  blurRadius: 4,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: Icon(Icons.chevron_left_rounded,
                      size: 18,
                      color: isDark ? Colors.white70 : const Color(0xFF64748B)),
                  onPressed: () => notifier.prevDay(),
                  tooltip: 'Previous Day',
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 26, minHeight: 32),
                ),
                GestureDetector(
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: state.selectedDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime(2030),
                    );
                    if (picked != null) notifier.setDate(picked);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.calendar_today_rounded,
                            size: 13,
                            color: Theme.of(context).colorScheme.primary),
                        const SizedBox(width: 5),
                        Text(
                          dateStr,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color:
                                isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.chevron_right_rounded,
                      size: 18,
                      color: isDark ? Colors.white70 : const Color(0xFF64748B)),
                  onPressed: () => notifier.nextDay(),
                  tooltip: 'Next Day',
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 26, minHeight: 32),
                ),
              ],
            ),
          );

          // Action Button: Take Attendance
          final actionButtons = PopupMenuButton<String>(
            tooltip: 'Take Attendance Options',
            onSelected: (val) {
              if (val == 'daily') notifier.setTab(0);
              if (val == 'staff') notifier.setTab(1);
              if (val == 'bulk') notifier.setTab(3);
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'daily',
                child: Row(
                  children: [
                    Icon(Icons.calendar_today_rounded,
                        size: 16, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 10),
                    const Text('Mark Daily Class Attendance',
                        style: TextStyle(fontSize: 13)),
                  ],
                ),
              ),
              if (state.isManager)
                PopupMenuItem(
                  value: 'staff',
                  child: Row(
                    children: [
                      Icon(Icons.badge_outlined,
                          size: 16,
                          color: Theme.of(context).colorScheme.primary),
                      const SizedBox(width: 10),
                      const Text('Mark Staff Attendance',
                          style: TextStyle(fontSize: 13)),
                    ],
                  ),
                ),
              PopupMenuItem(
                value: 'bulk',
                child: Row(
                  children: [
                    Icon(Icons.bolt_rounded,
                        size: 16, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 10),
                    const Text('Bulk Operations',
                        style: TextStyle(fontSize: 13)),
                  ],
                ),
              ),
            ],
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                borderRadius: BorderRadius.circular(8),
                boxShadow: [
                  BoxShadow(
                    color: Theme.of(context)
                        .colorScheme
                        .primary
                        .withValues(alpha: 0.25),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.add_rounded, size: 16, color: Colors.white),
                  if (!isCompact) ...[
                    const SizedBox(width: 6),
                    const Text(
                      'Take Attendance',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Colors.white),
                    ),
                  ],
                  const SizedBox(width: 4),
                  const Icon(Icons.keyboard_arrow_down_rounded,
                      size: 16, color: Colors.white70),
                ],
              ),
            ),
          );

          if (isVeryCompact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    if (Navigator.of(context).canPop())
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: IconButton(
                          icon: const Icon(Icons.arrow_back_rounded, size: 20),
                          onPressed: () => Navigator.of(context).pop(),
                          tooltip: 'Back',
                        ),
                      ),
                    Expanded(
                      child: Text(
                        'Attendance Management',
                        style: TextStyle(
                          fontFamily: AppFonts.heading,
                          fontWeight: FontWeight.w800,
                          fontSize: 17,
                          color:
                              isDark ? Colors.white : const Color(0xFF0F172A),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      datePickerPill,
                      const SizedBox(width: 8),
                      actionButtons,
                    ],
                  ),
                ),
              ],
            );
          }

          return Row(
            children: [
              if (Navigator.of(context).canPop())
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: IconButton(
                    icon: const Icon(Icons.arrow_back_rounded, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                    tooltip: 'Back',
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Attendance Management',
                      style: TextStyle(
                        fontFamily: AppFonts.heading,
                        fontWeight: FontWeight.w800,
                        fontSize: isCompact ? 17 : 20,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                        letterSpacing: -0.3,
                      ),
                    ),
                    if (!isCompact) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Take and manage attendance for all users and subject-wise student attendance.',
                        style: TextStyle(
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              datePickerPill,
              const SizedBox(width: 10),
              actionButtons,
            ],
          );
        },
      ),
    );
  }

  // ==========================================================================
  // 2. SUMMARY KPI CARDS (Dynamic calculations from FastAPI stats)
  // ==========================================================================
  Widget _buildSummaryKpiCards(
    AttendanceState state,
    AttendanceNotifier notifier,
    bool isDesktop,
    bool isDark,
    ThemeData theme,
  ) {
    final stats = state.stats;
    final total = stats.totalStudents;
    final present = stats.presentCount;
    final absent = stats.absentCount;
    final lateCount = stats.lateCount;
    final onLeave = stats.onLeaveCount;

    final overallPct = total > 0
        ? ((present / total) * 100).toStringAsFixed(1)
        : (stats.overallAttendancePct > 0
            ? stats.overallAttendancePct.toStringAsFixed(1)
            : '0.0');
    final presentPct =
        total > 0 ? ((present / total) * 100).toStringAsFixed(1) : '0.0';
    final absentPct =
        total > 0 ? ((absent / total) * 100).toStringAsFixed(1) : '0.0';
    final latePct =
        total > 0 ? ((lateCount / total) * 100).toStringAsFixed(1) : '0.0';
    final leavePct =
        total > 0 ? ((onLeave / total) * 100).toStringAsFixed(1) : '0.0';

    final formatter = NumberFormat('#,###');
    final isStaffTab = state.activeTab == 1;
    final staffSum = state.staffSummary;

    final List<Widget> cards;
    if (isStaffTab) {
      final stTotal = staffSum.totalStaff > 0
          ? staffSum.totalStaff
          : state.staffTotalCount;
      final stPresent = staffSum.presentCount;
      final stAbsent = staffSum.absentCount;
      final stLate = staffSum.lateCount;
      final stLeaveOrWfh = staffSum.onLeaveCount + staffSum.wfhCount + staffSum.halfDayCount;
      final stPct = stTotal > 0
          ? (((stPresent + stLate + staffSum.wfhCount + staffSum.halfDayCount) / stTotal) * 100)
              .toStringAsFixed(1)
          : '0.0';
      final stPresPct = stTotal > 0 ? ((stPresent / stTotal) * 100).toStringAsFixed(1) : '0.0';
      final stAbsPct = stTotal > 0 ? ((stAbsent / stTotal) * 100).toStringAsFixed(1) : '0.0';
      final stLatePct = stTotal > 0 ? ((stLate / stTotal) * 100).toStringAsFixed(1) : '0.0';
      final stLvPct = stTotal > 0 ? ((stLeaveOrWfh / stTotal) * 100).toStringAsFixed(1) : '0.0';

      cards = [
        _buildMetricCard(
          title: 'Staff Attendance (${DateFormatter.formatShortDate(state.selectedDate)})',
          value: '$stPct%',
          subtitle: 'Present: ${formatter.format(stPresent)} / ${formatter.format(stTotal)}',
          icon: Icons.badge_rounded,
          iconColor: Theme.of(context).colorScheme.primary,
          iconBgColor: const Color(0xFFEEF2FF),
          isDark: isDark,
        ),
        _buildMetricCard(
          title: 'Staff Present',
          value: formatter.format(stPresent),
          subtitle: '$stPresPct% of Total Staff',
          icon: Icons.check_circle_outline_rounded,
          iconColor: const Color(0xFF10B981),
          iconBgColor: const Color(0xFFECFDF5),
          isDark: isDark,
        ),
        _buildMetricCard(
          title: 'Staff Absent',
          value: formatter.format(stAbsent),
          subtitle: '$stAbsPct% of Total Staff',
          icon: Icons.person_off_rounded,
          iconColor: const Color(0xFFEF4444),
          iconBgColor: const Color(0xFFFEF2F2),
          isDark: isDark,
        ),
        _buildMetricCard(
          title: 'Staff Late',
          value: formatter.format(stLate),
          subtitle: '$stLatePct% of Total Staff',
          icon: Icons.access_time_filled_rounded,
          iconColor: const Color(0xFFF59E0B),
          iconBgColor: const Color(0xFFFFFBEB),
          isDark: isDark,
        ),
        _buildMetricCard(
          title: 'Leave / Half / WFH',
          value: formatter.format(stLeaveOrWfh),
          subtitle: '$stLvPct% of Total Staff',
          icon: Icons.home_work_outlined,
          iconColor: const Color(0xFF3B82F6),
          iconBgColor: const Color(0xFFEFF6FF),
          isDark: isDark,
        ),
      ];
    } else {
      cards = [
        _buildMetricCard(
          title: 'Overall Attendance (${DateFormatter.formatShortDate(state.selectedDate)})',
          value: '$overallPct%',
          subtitle:
              'Present: ${formatter.format(present)} / ${formatter.format(total)}',
          icon: Icons.people_alt_rounded,
          iconColor: Theme.of(context).colorScheme.primary,
          iconBgColor: const Color(0xFFEEF2FF),
          isDark: isDark,
        ),
        _buildMetricCard(
          title: 'Students Present',
          value: formatter.format(present),
          subtitle: '$presentPct% of Total',
          icon: Icons.person_pin_rounded,
          iconColor: const Color(0xFF10B981),
          iconBgColor: const Color(0xFFECFDF5),
          isDark: isDark,
        ),
        _buildMetricCard(
          title: 'Students Absent',
          value: formatter.format(absent),
          subtitle: '$absentPct% of Total',
          icon: Icons.person_off_rounded,
          iconColor: const Color(0xFFEF4444),
          iconBgColor: const Color(0xFFFEF2F2),
          isDark: isDark,
        ),
        _buildMetricCard(
          title: 'Late Entries',
          value: formatter.format(lateCount),
          subtitle: '$latePct% of Total',
          icon: Icons.access_time_filled_rounded,
          iconColor: const Color(0xFFF59E0B),
          iconBgColor: const Color(0xFFFFFBEB),
          isDark: isDark,
        ),
        _buildMetricCard(
          title: 'On Leave',
          value: formatter.format(onLeave),
          subtitle: '$leavePct% of Total',
          icon: Icons.calendar_month_rounded,
          iconColor: const Color(0xFF3B82F6),
          iconBgColor: const Color(0xFFEFF6FF),
          isDark: isDark,
        ),
      ];
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 1150) {
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Row(
              children: cards
                  .map((c) => Expanded(
                      child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: c)))
                  .toList(),
            ),
          );
        } else {
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: cards
                  .map((c) => Container(
                      width: 210,
                      margin: const EdgeInsets.only(right: 10),
                      child: c))
                  .toList(),
            ),
          );
        }
      },
    );
  }

  Widget _buildMetricCard({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color iconColor,
    required Color iconBgColor,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: isDark ? iconColor.withValues(alpha: 0.15) : iconBgColor,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: iconColor, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(
                    fontFamily: AppFonts.heading,
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: isDark
                        ? const Color(0xFF64748B)
                        : const Color(0xFF94A3B8),
                    fontSize: 10,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================================================
  // 3. TAB BAR (Starts directly from the left edge)
  // ==========================================================================
  Widget _buildTabBar(
    List<_AttendanceTabDef> tabs,
    AttendanceState state,
    AttendanceNotifier notifier,
    bool isDark,
    ThemeData theme,
  ) {
    return Container(
      width: double.infinity,
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        border: Border(
            bottom: BorderSide(
                color: isDark
                    ? const Color(0xFF1E293B)
                    : const Color(0xFFE2E8F0))),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: tabs.map((tab) {
              final isSelected = state.activeTab == tab.id;

              return InkWell(
                onTap: () => notifier.setTab(tab.id),
                splashColor: Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: 0.1),
                highlightColor: Colors.transparent,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: isSelected
                            ? Theme.of(context).colorScheme.primary
                            : Colors.transparent,
                        width: 2.5,
                      ),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        tab.icon,
                        size: 16,
                        color: isSelected
                            ? Theme.of(context).colorScheme.primary
                            : (isDark
                                ? const Color(0xFF94A3B8)
                                : const Color(0xFF64748B)),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        tab.label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight:
                              isSelected ? FontWeight.w700 : FontWeight.w500,
                          color: isSelected
                              ? Theme.of(context).colorScheme.primary
                              : (isDark
                                  ? const Color(0xFF94A3B8)
                                  : const Color(0xFF64748B)),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ),
    );
  }
}
