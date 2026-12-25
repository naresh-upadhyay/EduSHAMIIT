import 'dart:math' as math;
import 'package:edu_shamiit_admin/student/core/providers/student_providers.dart';
import 'package:edu_shamiit_core/utils/nav_helper.dart';
import 'package:edu_shamiit_core/constants/app_fonts.dart';
import 'package:edu_shamiit_core/constants/student_colors.dart';
import 'package:edu_shamiit_core/theme/responsive_dialog_padding.dart';
import 'package:edu_shamiit_core/utils/responsive.dart';
import 'package:edu_shamiit_core/utils/date_formatter.dart';
import 'package:edu_shamiit_core/widgets/pagination/app_pagination_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
import 'package:edu_shamiit_core/services/system_lookup_service.dart';
class StudentAttendance extends ConsumerStatefulWidget {
  const StudentAttendance({super.key});

  @override
  ConsumerState<StudentAttendance> createState() => _StudentAttendanceState();
}

class _StudentAttendanceState extends ConsumerState<StudentAttendance> {
  int _activeTab = 0; // 0: Calendar & Trends, 1: Subjects, 2: Attendance Grid, 3: Corrections & Leave
  int? _selectedDayNumber;
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _selectedDayNumber = DateTime.now().day;
    Future.microtask(() {
      if (mounted) {
        ref.read(attendanceProvider.notifier).fetchAttendance();
      }
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Color _cardBg(bool isDark) => isDark ? const Color(0xFF111827) : Colors.white;
  Color _canvasBg(bool isDark) => isDark ? const Color(0xFF090D16) : const Color(0xFFF8FAFC);
  Color _borderCol(bool isDark) => isDark ? const Color(0xFF1F2937) : const Color(0xFFE2E8F0);
  Color _txtPrimary(bool isDark) => isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
  Color _txtSecondary(bool isDark) => isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

  Color _statusColor(String status) {
    switch (status.toUpperCase()) {
      case 'PRESENT':
        return const Color(0xFF10B981);
      case 'ABSENT':
        return const Color(0xFFEF4444);
      case 'LATE':
        return const Color(0xFFF59E0B);
      case 'HALF_DAY':
        return const Color(0xFFF97316);
      case 'ON_LEAVE':
        return const Color(0xFF6366F1);
      case 'APPROVED':
        return const Color(0xFF10B981);
      case 'REJECTED':
        return const Color(0xFFEF4444);
      case 'PENDING':
        return const Color(0xFFF59E0B);
      case 'VOID':
        return const Color(0xFF64748B);
      default:
        return const Color(0xFF94A3B8);
    }
  }

  String _statusLabel(String status) {
    switch (status.toUpperCase()) {
      case 'PRESENT':
        return 'Present';
      case 'ABSENT':
        return 'Absent';
      case 'LATE':
        return 'Late';
      case 'HALF_DAY':
        return 'Half Day';
      case 'ON_LEAVE':
        return 'On Leave';
      case 'VOID':
        return 'Void / Holiday';
      case 'NOT_MARKED':
        return 'Not Marked';
      case 'APPROVED':
        return 'Approved';
      case 'REJECTED':
        return 'Rejected';
      case 'PENDING':
        return 'Pending';
      default:
        return status.isEmpty
            ? 'Not Marked'
            : status[0].toUpperCase() + status.substring(1).toLowerCase();
    }
  }

  IconData _statusIcon(String status) {
    switch (status.toUpperCase()) {
      case 'PRESENT':
      case 'APPROVED':
        return Icons.check_circle_rounded;
      case 'ABSENT':
      case 'REJECTED':
        return Icons.cancel_rounded;
      case 'LATE':
      case 'HALF_DAY':
      case 'PENDING':
        return Icons.schedule_rounded;
      case 'ON_LEAVE':
        return Icons.beach_access_rounded;
      case 'VOID':
        return Icons.block_rounded;
      default:
        return Icons.radio_button_unchecked_rounded;
    }
  }

  Color _parseHexColor(String? hex, {Color fallback = StudentColors.primary}) {
    if (hex == null || hex.isEmpty) return fallback;
    try {
      final clean = hex.replaceAll('#', '');
      if (clean.length == 6) {
        return Color(int.parse('FF$clean', radix: 16));
      }
      if (clean.length == 8) {
        return Color(int.parse(clean, radix: 16));
      }
    } catch (_) {}
    return fallback;
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(attendanceProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final width = MediaQuery.of(context).size.width;
    final isDesktop = width >= 1080;
    final isCompact = width < 700;

    if (state.isLoading && state.summary.isEmpty) {
      return Scaffold(
        backgroundColor: _canvasBg(isDark),
        body: const Center(
          child: CircularProgressIndicator(color: StudentColors.primary),
        ),
      );
    }

    if (state.error != null && state.summary.isEmpty) {
      return _buildErrorState(state.error!, isDark);
    }

    return Scaffold(
      backgroundColor: _canvasBg(isDark),
      body: Column(
        children: [
          _buildTopSaasHeader(state, isDark, isCompact),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () => ref.read(attendanceProvider.notifier).fetchAttendance(),
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.symmetric(
                  horizontal: isCompact ? 14 : 24,
                  vertical: 20,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildHeroAndKpiSection(state, isDark, isDesktop, isCompact),
                    const SizedBox(height: 20),
                    _buildWorkspaceNavigationBar(state, isDark, isCompact),
                    const SizedBox(height: 18),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      child: _buildActiveTabBody(state, isDark, isDesktop, isCompact),
                    ),
                    const SizedBox(height: 36),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState(String error, bool isDark) {
    return Scaffold(
      backgroundColor: _canvasBg(isDark),
      body: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 460),
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: _cardBg(isDark),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _borderCol(isDark)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444).withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.error_outline_rounded, size: 36, color: Color(0xFFEF4444)),
              ),
              const SizedBox(height: 16),
              Text(
                'Unable to Load Attendance Portal',
                style: TextStyle(
                  fontFamily: AppFonts.heading,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: _txtPrimary(isDark),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                error,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: _txtSecondary(isDark)),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: () => ref.read(attendanceProvider.notifier).fetchAttendance(),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Retry Sync'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // 1. TOP SAAS HEADER BAR (Admin-Aligned Clean Header + Quick Integration CTAs)
  // ===========================================================================
  Widget _buildTopSaasHeader(AttendanceState state, bool isDark, bool isCompact) {
    final showBack = shouldShowScreenBackButton(context);
    final shellBar = hasShellTopBar(context);

    return Container(
      padding: EdgeInsets.fromLTRB(
        isCompact ? 14 : 24,
        shellBar ? 10 : Responsive.headerTopPadding(context) + 4,
        isCompact ? 14 : 24,
        shellBar ? 10 : 16,
      ),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        border: Border(bottom: BorderSide(color: _borderCol(isDark))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (showBack)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: IconButton(
                icon: Icon(Icons.arrow_back_ios_new_rounded, size: 18, color: _txtPrimary(isDark)),
                onPressed: () => safeGoBack(context, '/student/dashboard'),
              ),
            ),
          if (!shellBar) ...[
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF4F46E5), Color(0xFF2563EB)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(11),
              ),
              child: const Icon(Icons.fact_check_rounded, color: Colors.white, size: 22),
            ),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!shellBar)
                  Text(
                    'My Attendance & Punctuality',
                    style: TextStyle(
                      fontFamily: AppFonts.heading,
                      fontSize: isCompact ? 18 : 22,
                      fontWeight: FontWeight.w800,
                      color: _txtPrimary(isDark),
                    ),
                  ),
                if (!shellBar) const SizedBox(height: 2),
                Text(
                  'Live synced with Daily Attendance, Subject Periods & Leave Approvals',
                  style: TextStyle(fontSize: 12.5, color: _txtSecondary(isDark)),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (!isCompact) ...[
            OutlinedButton.icon(
              onPressed: () => context.go('/student/leave-application'),
              icon: const Icon(Icons.beach_access_outlined, size: 17),
              label: const Text('Apply Leave'),
              style: OutlinedButton.styleFrom(
                foregroundColor: _txtPrimary(isDark),
                side: BorderSide(color: _borderCol(isDark)),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: () => _openCorrectionDialog(),
              icon: const Icon(Icons.edit_calendar_rounded, size: 17),
              label: const Text('Request Correction'),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF4F46E5),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Tooltip(
            message: 'Refresh Live Attendance',
            child: IconButton(
              onPressed: () => ref.read(attendanceProvider.notifier).fetchAttendance(),
              style: IconButton.styleFrom(
                backgroundColor: isDark ? const Color(0xFF1F2937) : const Color(0xFFF1F5F9),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: state.isLoading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(Icons.refresh_rounded, size: 20, color: _txtPrimary(isDark)),
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // 2. HERO STANDING CARD + 5 KPI CARDS (Full-Width Enterprise SaaS Grid)
  // ===========================================================================
  Widget _buildHeroAndKpiSection(
    AttendanceState state,
    bool isDark,
    bool isDesktop,
    bool isCompact,
  ) {
    final s = state.summary;
    final hasRecords = s['has_records'] == true;
    final pct = (s['overall_pct'] as num? ?? 0.0).toDouble();
    final standing = s['standing']?.toString() ?? (hasRecords ? 'Good Standing' : 'No Data');
    final minReq = (s['min_required_pct'] as num? ?? 75.0).toDouble();
    final needed = (s['classes_needed_for_75'] as num? ?? 0).toInt();
    final buffer = (s['safe_buffer_days'] as num? ?? 0).toInt();
    final streak = (s['current_streak'] as num? ?? 0).toInt();
    final bestStreak = (s['best_streak'] as num? ?? 0).toInt();

    final presentDays = (s['present_days'] as num? ?? 0).toInt();
    final absentDays = (s['absent_days'] as num? ?? 0).toInt();
    final lateDays = (s['late_days'] as num? ?? 0).toInt();
    final halfDays = (s['half_days'] as num? ?? 0).toInt();
    final leaveDays = (s['leave_days'] as num? ?? 0).toInt();
    final validDays = (s['valid_days'] as num? ?? 0).toInt();
    final pendingCorr = (s['pending_corrections'] as num? ?? 0).toInt();

    final todayMap = state.today;
    final todayStatus = todayMap['status']?.toString() ?? 'NOT_MARKED';
    final todayColor = _statusColor(todayStatus);

    final Color standingColor = !hasRecords
        ? const Color(0xFF64748B)
        : (pct >= minReq
            ? const Color(0xFF10B981)
            : (pct >= 65 ? const Color(0xFFF59E0B) : const Color(0xFFEF4444)));

    final heroCard = Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [const Color(0xFF1E1B4B), const Color(0xFF0F172A)]
              : [const Color(0xFF312E81), const Color(0xFF4338CA), const Color(0xFF2563EB)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF4F46E5).withValues(alpha: isDark ? 0.25 : 0.2),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // Ring Gauge
              SizedBox(
                width: 96,
                height: 96,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox(
                      width: 90,
                      height: 90,
                      child: CustomPaint(
                        painter: _AttendanceRingPainter(
                          progress: hasRecords ? (pct / 100.0).clamp(0.0, 1.0) : 0.0,
                          trackColor: Colors.white.withValues(alpha: 0.18),
                          progressColor: hasRecords
                              ? (pct >= minReq
                                  ? const Color(0xFF34D399)
                                  : (pct >= 65 ? const Color(0xFFFBBF24) : const Color(0xFFF87171)))
                              : Colors.white38,
                        ),
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          hasRecords ? '${pct.toStringAsFixed(1)}%' : '--',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                            fontFamily: AppFonts.heading,
                          ),
                        ),
                        Text(
                          'TARGET ${minReq.toInt()}%',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.72),
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: standingColor.withValues(alpha: 0.25),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
                      ),
                      child: Text(
                        standing.toUpperCase(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      !hasRecords
                          ? 'Awaiting Faculty Attendance'
                          : (pct >= minReq
                              ? (buffer > 0
                                  ? 'Safe Zone • $buffer day(s) buffer above 75%'
                                  : 'On Target • Maintain daily regularity')
                              : 'Attend $needed more day(s) consecutively to hit 75%'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        fontFamily: AppFonts.heading,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      validDays > 0
                          ? '$validDays instructional days recorded across Daily & Period logs'
                          : 'Records appear automatically as soon as your teacher or admin marks attendance.',
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.78), fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
            ),
            child: Wrap(
              spacing: 16,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: todayColor, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 7),
                    Text(
                      'Today: ${_statusLabel(todayStatus)}',
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.local_fire_department_rounded, color: Color(0xFFFBBF24), size: 16),
                    const SizedBox(width: 4),
                    Text(
                      'Streak: $streak d',
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.emoji_events_rounded, color: Color(0xFF34D399), size: 15),
                    const SizedBox(width: 4),
                    Text(
                      'Best: $bestStreak d',
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (isCompact) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => context.go('/student/leave-application'),
                    icon: const Icon(Icons.beach_access_outlined, size: 16),
                    label: const Text('Apply Leave'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(color: Colors.white.withValues(alpha: 0.35)),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _openCorrectionDialog(),
                    icon: const Icon(Icons.edit_calendar_rounded, size: 16),
                    label: const Text('Correction'),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xFF312E81),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );

    final kpiCards = [
      _KpiDef(
        label: 'Present Days',
        value: '$presentDays',
        sub: validDays > 0 ? '${((presentDays / validDays) * 100).toStringAsFixed(0)}% full attendance' : 'No days yet',
        icon: Icons.check_circle_rounded,
        color: const Color(0xFF10B981),
        onTap: () => _jumpToGridWithFilter('PRESENT'),
      ),
      _KpiDef(
        label: 'Absent Days',
        value: '$absentDays',
        sub: absentDays > 0 ? 'Tap to review or correct' : 'Zero unexcused absences',
        icon: Icons.cancel_rounded,
        color: const Color(0xFFEF4444),
        onTap: () => _jumpToGridWithFilter('ABSENT'),
      ),
      _KpiDef(
        label: 'Late / Half-Day',
        value: '${lateDays + halfDays}',
        sub: '$lateDays Late • $halfDays Half Day',
        icon: Icons.access_time_filled_rounded,
        color: const Color(0xFFF59E0B),
        onTap: () => _jumpToGridWithFilter(lateDays >= halfDays ? 'LATE' : 'HALF_DAY'),
      ),
      _KpiDef(
        label: 'Approved Leave',
        value: '$leaveDays',
        sub: '${state.recentLeaves.length} synced leave request(s)',
        icon: Icons.beach_access_rounded,
        color: const Color(0xFF6366F1),
        onTap: () => setState(() => _activeTab = 3),
      ),
      _KpiDef(
        label: 'Correction Requests',
        value: '${state.correctionRequests.length}',
        sub: pendingCorr > 0 ? '$pendingCorr awaiting Admin review' : 'Synced with Admin portal',
        icon: Icons.rule_rounded,
        color: const Color(0xFF8B5CF6),
        onTap: () => setState(() => _activeTab = 3),
      ),
    ];

    Widget buildKpiTile(_KpiDef k) {
      return InkWell(
        onTap: k.onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _cardBg(isDark),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _borderCol(isDark)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.18 : 0.025),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      k.label,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: _txtSecondary(isDark),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: k.color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(k.icon, size: 17, color: k.color),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                k.value,
                style: TextStyle(
                  fontFamily: AppFonts.heading,
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: _txtPrimary(isDark),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                k.sub,
                style: TextStyle(fontSize: 11.5, color: _txtSecondary(isDark)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      );
    }

    if (isDesktop) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 410, child: heroCard),
          const SizedBox(width: 16),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final itemW = (constraints.maxWidth - 28) / 3;
                return Wrap(
                  spacing: 14,
                  runSpacing: 14,
                  children: kpiCards
                      .map((k) => SizedBox(width: itemW, child: buildKpiTile(k)))
                      .toList(),
                );
              },
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        heroCard,
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, constraints) {
            final cols = constraints.maxWidth > 620 ? 3 : 2;
            final itemW = (constraints.maxWidth - (12 * (cols - 1))) / cols;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: kpiCards
                  .map((k) => SizedBox(width: itemW, child: buildKpiTile(k)))
                  .toList(),
            );
          },
        ),
      ],
    );
  }

  void _jumpToGridWithFilter(String status) {
    setState(() => _activeTab = 2);
    ref.read(attendanceProvider.notifier).fetchAttendance(statusFilter: status, page: 1);
  }

  // ===========================================================================
  // 3. SEGMENTED WORKSPACE TABS BAR
  // ===========================================================================
  Widget _buildWorkspaceNavigationBar(AttendanceState state, bool isDark, bool isCompact) {
    final pendingCorr = (state.summary['pending_corrections'] as num? ?? 0).toInt();
    final tabs = [
      (0, 'Calendar & Insights', Icons.calendar_month_rounded, null),
      (1, 'Subject Attendance', Icons.menu_book_rounded, state.subjectWise.length),
      (2, 'Detailed Logs', Icons.table_rows_rounded, (state.pagination['total_count'] as num?)?.toInt()),
      (3, 'Corrections & Leave', Icons.fact_check_outlined, pendingCorr > 0 ? pendingCorr : null),
    ];

    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF111827) : const Color(0xFFE2E8F0).withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _borderCol(isDark)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: tabs.map((t) {
            final selected = _activeTab == t.$1;
            return Padding(
              padding: const EdgeInsets.only(right: 4),
              child: InkWell(
                onTap: () => setState(() => _activeTab = t.$1),
                borderRadius: BorderRadius.circular(10),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: EdgeInsets.symmetric(
                    horizontal: isCompact ? 12 : 16,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: selected
                        ? (isDark ? const Color(0xFF4F46E5) : Colors.white)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: selected && !isDark
                        ? [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.06),
                              blurRadius: 6,
                              offset: const Offset(0, 2),
                            ),
                          ]
                        : null,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        t.$3,
                        size: 16,
                        color: selected
                            ? (isDark ? Colors.white : const Color(0xFF4F46E5))
                            : _txtSecondary(isDark),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        t.$2,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                          color: selected
                              ? (isDark ? Colors.white : const Color(0xFF0F172A))
                              : _txtSecondary(isDark),
                        ),
                      ),
                      if (t.$4 != null && t.$4! > 0) ...[
                        const SizedBox(width: 7),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: selected
                                ? const Color(0xFF4F46E5).withValues(alpha: isDark ? 0.45 : 0.12)
                                : _txtSecondary(isDark).withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '${t.$4}',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: selected
                                  ? (isDark ? Colors.white : const Color(0xFF4F46E5))
                                  : _txtSecondary(isDark),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Widget _buildActiveTabBody(AttendanceState state, bool isDark, bool isDesktop, bool isCompact) {
    switch (_activeTab) {
      case 0:
        return _buildCalendarAndInsightsTab(state, isDark, isDesktop);
      case 1:
        return _buildSubjectWiseTab(state, isDark, isDesktop);
      case 2:
        return _buildDetailedGridTab(state, isDark, isCompact);
      case 3:
        return _buildCorrectionsAndLeavesTab(state, isDark, isDesktop);
      default:
        return const SizedBox.shrink();
    }
  }

  // ===========================================================================
  // TAB 0: INTERACTIVE CALENDAR + SELECTED DAY PERIOD DRAWER + MONTHLY TRENDS
  // ===========================================================================
  Widget _buildCalendarAndInsightsTab(AttendanceState state, bool isDark, bool isDesktop) {
    final calCard = _buildInteractiveCalendarCard(state, isDark);
    final dayDrawer = _buildSelectedDayInspectorCard(state, isDark);
    final trendsRow = _buildTrendsAndWeekdayRow(state, isDark, isDesktop);

    if (isDesktop) {
      return Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 6, child: calCard),
              const SizedBox(width: 18),
              Expanded(flex: 5, child: dayDrawer),
            ],
          ),
          const SizedBox(height: 18),
          trendsRow,
        ],
      );
    }

    return Column(
      children: [
        calCard,
        const SizedBox(height: 16),
        dayDrawer,
        const SizedBox(height: 16),
        trendsRow,
      ],
    );
  }

  Widget _buildInteractiveCalendarCard(AttendanceState state, bool isDark) {
    final year = state.calendarYear;
    final month = state.calendarMonth;
    final monthStart = DateTime(year, month, 1);
    final monthLabel = DateFormat('MMMM yyyy').format(monthStart);
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final firstWeekday = monthStart.weekday % 7; // Sunday = 0

    final Map<int, Map<String, dynamic>> dayMap = {
      for (final d in state.calendarDays) (d['day'] as num? ?? 0).toInt(): d,
    };

    final isCompactCal = MediaQuery.sizeOf(context).width < 480;
    return Container(
      padding: EdgeInsets.all(isCompactCal ? 14 : 20),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderCol(isDark)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Attendance Calendar',
                    style: TextStyle(
                      fontFamily: AppFonts.heading,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: _txtPrimary(isDark),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Select any date to inspect period-by-period marks & leave status',
                    style: TextStyle(fontSize: 12, color: _txtSecondary(isDark)),
                  ),
                ],
              ),
              Container(
                decoration: BoxDecoration(
                  color: _canvasBg(isDark),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _borderCol(isDark)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.chevron_left_rounded, size: 20),
                      onPressed: () {
                        final prev = DateTime(year, month - 1, 1);
                        setState(() => _selectedDayNumber = 1);
                        ref.read(attendanceProvider.notifier).fetchAttendance(
                              month: prev.month,
                              year: prev.year,
                            );
                      },
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Text(
                        monthLabel,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: _txtPrimary(isDark),
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.chevron_right_rounded, size: 20),
                      onPressed: () {
                        final next = DateTime(year, month + 1, 1);
                        setState(() => _selectedDayNumber = 1);
                        ref.read(attendanceProvider.notifier).fetchAttendance(
                              month: next.month,
                              year: next.year,
                            );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat']
                .map(
                  (d) => Expanded(
                    child: Center(
                      child: Text(
                        d,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: _txtSecondary(isDark),
                        ),
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: firstWeekday + daysInMonth,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              crossAxisSpacing: isCompactCal ? 4 : 8,
              mainAxisSpacing: isCompactCal ? 5 : 8,
              childAspectRatio: isCompactCal ? 0.92 : 1.15,
            ),
            itemBuilder: (context, idx) {
              if (idx < firstWeekday) return const SizedBox.shrink();
              final dayNum = idx - firstWeekday + 1;
              final info = dayMap[dayNum] ?? {};
              final st = info['status']?.toString() ?? 'NOT_MARKED';
              final hasPeriods = (info['periods'] as List? ?? []).isNotEmpty;
              final isOverridden = info['is_overridden'] == true;
              final isSelected = _selectedDayNumber == dayNum;
              final now = DateTime.now();
              final isToday = now.year == year && now.month == month && now.day == dayNum;

              final stColor = _statusColor(st);
              final hasMark = st != 'NOT_MARKED';

              return InkWell(
                onTap: () => setState(() => _selectedDayNumber = dayNum),
                borderRadius: BorderRadius.circular(11),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? const Color(0xFF4F46E5)
                        : (hasMark
                            ? stColor.withValues(alpha: isDark ? 0.18 : 0.1)
                            : _canvasBg(isDark)),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: isSelected
                          ? const Color(0xFF4F46E5)
                          : (isToday
                              ? const Color(0xFF2563EB)
                              : (hasMark ? stColor.withValues(alpha: 0.35) : _borderCol(isDark))),
                      width: (isToday || isSelected) ? 1.6 : 1,
                    ),
                  ),
                  child: Stack(
                    children: [
                      Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '$dayNum',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: (isSelected || isToday || hasMark)
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                                color: isSelected
                                    ? Colors.white
                                    : (hasMark ? stColor : _txtPrimary(isDark)),
                              ),
                            ),
                            if (hasMark) ...[
                              const SizedBox(height: 3),
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: isSelected ? Colors.white : stColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (hasPeriods || isOverridden)
                        Positioned(
                          top: 4,
                          right: 4,
                          child: Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? Colors.amberAccent
                                  : (isOverridden ? const Color(0xFF8B5CF6) : const Color(0xFF2563EB)),
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 14,
            runSpacing: 8,
            children: [
              _legendChip('Present', const Color(0xFF10B981), isDark),
              _legendChip('Absent', const Color(0xFFEF4444), isDark),
              _legendChip('Late', const Color(0xFFF59E0B), isDark),
              _legendChip('Half Day', const Color(0xFFF97316), isDark),
              _legendChip('On Leave', const Color(0xFF6366F1), isDark),
              _legendChip('Has Periods / Overridden', const Color(0xFF2563EB), isDark),
            ],
          ),
        ],
      ),
    );
  }

  Widget _legendChip(String label, Color c, bool isDark) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 9, height: 9, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(fontSize: 11.5, color: _txtSecondary(isDark), fontWeight: FontWeight.w500)),
      ],
    );
  }

  Widget _buildSelectedDayInspectorCard(AttendanceState state, bool isDark) {
    final dayNum = _selectedDayNumber ?? DateTime.now().day;
    final dayData = state.calendarDays.firstWhere(
      (d) => (d['day'] as num?)?.toInt() == dayNum,
      orElse: () => <String, dynamic>{
        'date': DateFormat('yyyy-MM-dd').format(
          DateTime(state.calendarYear, state.calendarMonth, math.min(dayNum, 28)),
        ),
        'day': dayNum,
        'status': 'NOT_MARKED',
        'periods': [],
      },
    );

    final dt = DateTime.tryParse(dayData['date']?.toString() ?? '') ??
        DateTime(state.calendarYear, state.calendarMonth, 1);
    final status = dayData['status']?.toString() ?? 'NOT_MARKED';
    final statusColor = _statusColor(status);
    final remarks = dayData['remarks']?.toString() ?? '';
    final marker = dayData['marked_by_name']?.toString() ?? '';
    final isLocked = dayData['is_locked'] == true;
    final isOverridden = dayData['is_overridden'] == true;
    final overrideReason = dayData['override_reason']?.toString() ?? '';
    final periods = (dayData['periods'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final leaveInfo = dayData['leave_info'] is Map
        ? Map<String, dynamic>.from(dayData['leave_info'])
        : null;
    final canRequestCorrection = !dt.isAfter(DateTime.now()) &&
        (status == 'ABSENT' || status == 'LATE' || status == 'HALF_DAY' || status == 'NOT_MARKED');

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderCol(isDark)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      DateFormatter.formatDateWithWeekday(dt, shortWeekday: false),
                      style: TextStyle(
                        fontFamily: AppFonts.heading,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: _txtPrimary(isDark),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      marker.isNotEmpty
                          ? 'Updated by $marker${isLocked ? ' • Locked' : ''}'
                          : 'Day & Period Inspector',
                      style: TextStyle(fontSize: 12, color: _txtSecondary(isDark)),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: statusColor.withValues(alpha: 0.3)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_statusIcon(status), size: 14, color: statusColor),
                    const SizedBox(width: 6),
                    Text(
                      _statusLabel(status),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: statusColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (remarks.isNotEmpty || isOverridden) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: (isOverridden ? const Color(0xFF8B5CF6) : const Color(0xFF64748B))
                    .withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: (isOverridden ? const Color(0xFF8B5CF6) : const Color(0xFF64748B))
                      .withValues(alpha: 0.25),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (isOverridden)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 4),
                      child: Row(
                        children: [
                          Icon(Icons.verified_user_rounded, size: 14, color: Color(0xFF8B5CF6)),
                          SizedBox(width: 6),
                          Text(
                            'Admin Override Applied',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF8B5CF6),
                            ),
                          ),
                        ],
                      ),
                    ),
                  Text(
                    overrideReason.isNotEmpty ? overrideReason : remarks,
                    style: TextStyle(fontSize: 12.5, color: _txtPrimary(isDark)),
                  ),
                ],
              ),
            ),
          ],
          if (leaveInfo != null) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF6366F1).withValues(alpha: 0.09),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF6366F1).withValues(alpha: 0.25)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.beach_access_rounded, size: 18, color: Color(0xFF6366F1)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${leaveInfo['leave_type']} (${_statusLabel(leaveInfo['status']?.toString() ?? '')})',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: _txtPrimary(isDark),
                          ),
                        ),
                        if ((leaveInfo['reason']?.toString() ?? '').isNotEmpty)
                          Text(
                            leaveInfo['reason'].toString(),
                            style: TextStyle(fontSize: 11.5, color: _txtSecondary(isDark)),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          Text(
            'Period-by-Period Matrix (${periods.length})',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: _txtPrimary(isDark),
            ),
          ),
          const SizedBox(height: 10),
          if (periods.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: _canvasBg(isDark),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _borderCol(isDark)),
              ),
              child: Column(
                children: [
                  Icon(Icons.schedule_outlined, size: 28, color: _txtSecondary(isDark)),
                  const SizedBox(height: 6),
                  Text(
                    status == 'NOT_MARKED'
                        ? 'No daily or period attendance recorded for this date.'
                        : 'Marked via Whole-Day / Master Daily Attendance.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12.5, color: _txtSecondary(isDark)),
                  ),
                ],
              ),
            )
          else
            Column(
              children: periods.map((p) {
                final pStatus = p['status']?.toString() ?? 'NOT_MARKED';
                final pColor = _statusColor(pStatus);
                final subjColor = _parseHexColor(p['subject_color']?.toString());
                final pNum = (p['period_number'] as num?)?.toInt();
                final subjId = p['subject_id']?.toString();
                final subjName = p['subject_name']?.toString() ?? 'Subject';
                final pCanCorrect = !dt.isAfter(DateTime.now()) &&
                    (pStatus == 'ABSENT' || pStatus == 'LATE' || pStatus == 'HALF_DAY');

                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: _canvasBg(isDark),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _borderCol(isDark)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: subjColor.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'P${pNum ?? 1}',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: subjColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              subjName,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: _txtPrimary(isDark),
                              ),
                            ),
                            Text(
                              'By ${p['marked_by_name'] ?? 'Teacher'}${(p['remarks']?.toString() ?? '').isNotEmpty ? ' • ${p['remarks']}' : ''}',
                              style: TextStyle(fontSize: 11.5, color: _txtSecondary(isDark)),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: pColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          _statusLabel(pStatus),
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: pColor),
                        ),
                      ),
                      if (pCanCorrect)
                        IconButton(
                          tooltip: 'Request Period Correction',
                          icon: const Icon(Icons.edit_note_rounded, size: 19, color: Color(0xFF4F46E5)),
                          onPressed: () => _openCorrectionDialog(
                            initialDate: dt,
                            initialScope: 'PERIOD',
                            initialPeriodNumber: pNum,
                            initialSubjectId: subjId,
                            initialSubjectName: subjName,
                            currentStatus: pStatus,
                          ),
                        ),
                    ],
                  ),
                );
              }).toList(),
            ),
          if (canRequestCorrection) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => context.go('/student/leave-application'),
                    icon: const Icon(Icons.beach_access_outlined, size: 16),
                    label: const Text('Apply Leave'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => _openCorrectionDialog(
                      initialDate: dt,
                      initialScope: 'DAILY',
                      currentStatus: status,
                    ),
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFF4F46E5)),
                    icon: const Icon(Icons.edit_calendar_rounded, size: 16),
                    label: const Text('Request Correction'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTrendsAndWeekdayRow(AttendanceState state, bool isDark, bool isDesktop) {
    final monthlyCard = Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderCol(isDark)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Monthly Attendance Velocity',
            style: TextStyle(
              fontFamily: AppFonts.heading,
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: _txtPrimary(isDark),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Month-by-month cumulative attendance performance against 75% benchmark',
            style: TextStyle(fontSize: 12, color: _txtSecondary(isDark)),
          ),
          const SizedBox(height: 16),
          if (state.monthly.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(
                'No monthly history recorded yet.',
                style: TextStyle(fontSize: 12.5, color: _txtSecondary(isDark)),
              ),
            )
          else
            Column(
              children: state.monthly.map((m) {
                final pct = (m['pct'] as num? ?? 0).toDouble();
                final col = pct >= 75
                    ? const Color(0xFF10B981)
                    : (pct >= 65 ? const Color(0xFFF59E0B) : const Color(0xFFEF4444));
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            m['month']?.toString() ?? '',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _txtPrimary(isDark),
                            ),
                          ),
                          Text(
                            '${m['present']}/${m['total']} days (${pct.toStringAsFixed(1)}%)',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: col),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: (pct / 100.0).clamp(0.0, 1.0),
                          minHeight: 8,
                          backgroundColor: col.withValues(alpha: 0.14),
                          valueColor: AlwaysStoppedAnimation<Color>(col),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );

    final dowCard = Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderCol(isDark)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Day-of-Week Pattern',
            style: TextStyle(
              fontFamily: AppFonts.heading,
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: _txtPrimary(isDark),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Attendance consistency broken down by weekday',
            style: TextStyle(fontSize: 12, color: _txtSecondary(isDark)),
          ),
          const SizedBox(height: 16),
          if (state.dayOfWeek.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(
                'No weekday analytics available yet.',
                style: TextStyle(fontSize: 12.5, color: _txtSecondary(isDark)),
              ),
            )
          else
            SizedBox(
              height: 150,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: state.dayOfWeek.map((d) {
                  final pct = (d['pct'] as num? ?? 0).toDouble();
                  final col = pct >= 75
                      ? const Color(0xFF4F46E5)
                      : (pct >= 65 ? const Color(0xFFF59E0B) : const Color(0xFFEF4444));
                  return Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        Text(
                          '${pct.toStringAsFixed(0)}%',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: _txtPrimary(isDark),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Expanded(
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: FractionallySizedBox(
                              heightFactor: (pct / 100.0).clamp(0.08, 1.0),
                              child: Container(
                                width: 26,
                                decoration: BoxDecoration(
                                  color: col,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          d['day']?.toString() ?? '',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: _txtSecondary(isDark),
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

    if (isDesktop) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: monthlyCard),
          const SizedBox(width: 18),
          Expanded(child: dowCard),
        ],
      );
    }

    return Column(
      children: [
        monthlyCard,
        const SizedBox(height: 16),
        dowCard,
      ],
    );
  }

  // ===========================================================================
  // TAB 1: SUBJECT-WISE ATTENDANCE MATRIX
  // ===========================================================================
  Widget _buildSubjectWiseTab(AttendanceState state, bool isDark, bool isDesktop) {
    final subjects = state.subjectWise;

    if (subjects.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(36),
        decoration: BoxDecoration(
          color: _cardBg(isDark),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _borderCol(isDark)),
        ),
        child: Column(
          children: [
            Icon(Icons.menu_book_outlined, size: 42, color: _txtSecondary(isDark)),
            const SizedBox(height: 10),
            Text(
              'No Subject-Wise Attendance Recorded Yet',
              style: TextStyle(
                fontFamily: AppFonts.heading,
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: _txtPrimary(isDark),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Subject breakdowns populate automatically when teachers mark period-wise attendance.',
              style: TextStyle(fontSize: 13, color: _txtSecondary(isDark)),
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 1050 ? 3 : (constraints.maxWidth >= 660 ? 2 : 1);
        final cardW = (constraints.maxWidth - (16 * (cols - 1))) / cols;
        return Wrap(
          spacing: 16,
          runSpacing: 16,
          children: subjects.map((sub) {
            final pct = (sub['pct'] as num? ?? 0).toDouble();
            final total = (sub['total'] as num? ?? 0).toInt();
            final present = (sub['present'] as num? ?? 0).toInt();
            final absent = (sub['absent'] as num? ?? 0).toInt();
            final late = (sub['late'] as num? ?? 0).toInt();
            final accent = _parseHexColor(sub['subject_color']?.toString());
            final stColor = pct >= 75
                ? const Color(0xFF10B981)
                : (pct >= 65 ? const Color(0xFFF59E0B) : const Color(0xFFEF4444));
            final subId = sub['subject_id']?.toString();

            return Container(
              width: cardW,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: _cardBg(isDark),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: _borderCol(isDark)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.menu_book_rounded, size: 19, color: accent),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              sub['subject']?.toString() ?? 'Subject',
                              style: TextStyle(
                                fontFamily: AppFonts.heading,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: _txtPrimary(isDark),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              'Faculty: ${sub['teacher_name'] ?? 'Teacher'}',
                              style: TextStyle(fontSize: 12, color: _txtSecondary(isDark)),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: stColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Text(
                          '${pct.toStringAsFixed(1)}%',
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: stColor),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: (pct / 100.0).clamp(0.0, 1.0),
                      minHeight: 8,
                      backgroundColor: stColor.withValues(alpha: 0.14),
                      valueColor: AlwaysStoppedAnimation<Color>(stColor),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Present: $present/$total', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _txtPrimary(isDark))),
                      Text('Absent: $absent • Late: $late', style: TextStyle(fontSize: 12, color: _txtSecondary(isDark))),
                    ],
                  ),
                  if (subId != null && subId.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: () {
                          setState(() => _activeTab = 2);
                          ref.read(attendanceProvider.notifier).fetchAttendance(
                                subjectId: subId,
                                statusFilter: 'ALL',
                                page: 1,
                              );
                        },
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                        ),
                        child: const Text('Inspect Period Logs →', style: TextStyle(fontSize: 12)),
                      ),
                    ),
                  ],
                ],
              ),
            );
          }).toList(),
        );
      },
    );
  }

  // ===========================================================================
  // TAB 2: PREMIUM DETAILED ATTENDANCE DATA GRID WITH FILTERS & PAGINATION
  // ===========================================================================
  Widget _buildDetailedGridTab(AttendanceState state, bool isDark, bool isCompact) {
    final pagination = state.pagination;
    final totalCount = (pagination['total_count'] as num? ?? state.records.length).toInt();
    final page = (pagination['page'] as num? ?? state.page).toInt();

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderCol(isDark)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Filter Bar
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: isCompact ? double.infinity : 260,
                child: TextField(
                  controller: _searchCtrl,
                  onSubmitted: (v) => ref.read(attendanceProvider.notifier).fetchAttendance(search: v, page: 1),
                  decoration: InputDecoration(
                    hintText: 'Search subject, remarks, date, faculty...',
                    hintStyle: TextStyle(fontSize: 13, color: _txtSecondary(isDark)),
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 16),
                            onPressed: () {
                              _searchCtrl.clear();
                              ref.read(attendanceProvider.notifier).fetchAttendance(search: '', page: 1);
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: _canvasBg(isDark),
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: _borderCol(isDark)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: _borderCol(isDark)),
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: 175,
                child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: state.statusFilter,
                  decoration: InputDecoration(
                    labelText: 'Status',
                    isDense: true,
                    filled: true,
                    fillColor: _canvasBg(isDark),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'ALL', child: Text('All Status', overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(value: 'PRESENT', child: Text('Present', overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(value: 'ABSENT', child: Text('Absent', overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(value: 'LATE', child: Text('Late', overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(value: 'HALF_DAY', child: Text('Half Day', overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(value: 'ON_LEAVE', child: Text('On Leave', overflow: TextOverflow.ellipsis)),
                    DropdownMenuItem(value: 'VOID', child: Text('Void / Holiday', overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (val) {
                    if (val != null) {
                      ref.read(attendanceProvider.notifier).fetchAttendance(statusFilter: val, page: 1);
                    }
                  },
                ),
              ),
              if (state.availableSubjects.isNotEmpty)
                SizedBox(
                  width: 210,
                  child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: state.subjectIdFilter ?? '',
                    decoration: InputDecoration(
                      labelText: 'Subject / Scope',
                      isDense: true,
                      filled: true,
                      fillColor: _canvasBg(isDark),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('All Daily & Subjects', overflow: TextOverflow.ellipsis),
                      ),
                      ...state.availableSubjects.map(
                        (s) => DropdownMenuItem(
                          value: s['id']?.toString() ?? '',
                          child: Text(
                            s['name']?.toString() ?? 'Subject',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                    onChanged: (val) {
                      ref.read(attendanceProvider.notifier).fetchAttendance(
                            subjectId: (val == null || val.isEmpty) ? null : val,
                            clearSubject: val == null || val.isEmpty,
                            page: 1,
                          );
                    },
                  ),
                ),
              if (state.statusFilter != 'ALL' ||
                  state.subjectIdFilter != null ||
                  state.searchQuery.isNotEmpty)
                TextButton.icon(
                  onPressed: () {
                    _searchCtrl.clear();
                    ref.read(attendanceProvider.notifier).fetchAttendance(
                          statusFilter: 'ALL',
                          clearSubject: true,
                          search: '',
                          clearDates: true,
                          page: 1,
                        );
                  },
                  icon: const Icon(Icons.filter_alt_off_rounded, size: 17),
                  label: const Text('Reset Filters'),
                ),
            ],
          ),
          const SizedBox(height: 16),

          if (state.records.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 20),
              decoration: BoxDecoration(
                color: _canvasBg(isDark),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _borderCol(isDark)),
              ),
              child: Column(
                children: [
                  Icon(Icons.event_busy_rounded, size: 40, color: _txtSecondary(isDark)),
                  const SizedBox(height: 10),
                  Text(
                    'No Attendance Records Found',
                    style: TextStyle(
                      fontFamily: AppFonts.heading,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: _txtPrimary(isDark),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Try adjusting your filters or wait for faculty to mark attendance.',
                    style: TextStyle(fontSize: 12.5, color: _txtSecondary(isDark)),
                  ),
                ],
              ),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: isCompact ? 760 : math.max(880, MediaQuery.of(context).size.width - 110),
                ),
                child: ResizableDataTable(
                  headingRowColor: WidgetStateProperty.all(_canvasBg(isDark)),
                  dataRowMinHeight: 54,
                  dataRowMaxHeight: 68,
                  columnSpacing: 22,
                  columns: [
                    DataColumn(label: Text('DATE', style: _colHdrStyle(isDark))),
                    DataColumn(label: Text('SCOPE / SUBJECT', style: _colHdrStyle(isDark))),
                    DataColumn(label: Text('STATUS', style: _colHdrStyle(isDark))),
                    DataColumn(label: Text('MARKED BY', style: _colHdrStyle(isDark))),
                    DataColumn(label: Text('REMARKS & AUDIT', style: _colHdrStyle(isDark))),
                    DataColumn(label: Text('ACTION', style: _colHdrStyle(isDark))),
                  ],
                  rows: state.records.map((r) => _buildDataRow(r, isDark)).toList(),
                ),
              ),
            ),

          const SizedBox(height: 16),
          AppPaginationBar(
            currentPage: page,
            totalItems: totalCount,
            pageSize: state.pageSize,
            currentItemCount: state.records.length,
            pageSizes: const [10, 15, 25, 50],
            itemLabel: 'records',
            showContainer: false,
            onPageChanged: (p) =>
                ref.read(attendanceProvider.notifier).fetchAttendance(page: p),
            onPageSizeChanged: (s) => ref
                .read(attendanceProvider.notifier)
                .fetchAttendance(page: 1, pageSize: s),
          ),
        ],
      ),
    );
  }

  TextStyle _colHdrStyle(bool isDark) => TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w800,
        letterSpacing: 0.6,
        color: _txtSecondary(isDark),
      );

  DataRow _buildDataRow(AttendanceRecord r, bool isDark) {
    final stColor = _statusColor(r.status);
    final isDaily = r.recordScope == 'DAILY';

    return DataRow(
      cells: [
        DataCell(
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                r.formattedDate ?? DateFormatter.formatDate(r.date),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _txtPrimary(isDark)),
              ),
              Text(
                r.dayName ?? DateFormat('EEE').format(r.date),
                style: TextStyle(fontSize: 11, color: _txtSecondary(isDark)),
              ),
            ],
          ),
        ),
        DataCell(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: (isDaily ? const Color(0xFF4F46E5) : _parseHexColor(r.subjectColor))
                      .withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  isDaily ? 'DAILY' : 'P${r.periodNumber ?? 1}',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: isDaily ? const Color(0xFF4F46E5) : _parseHexColor(r.subjectColor),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                r.rawSubjectName ?? r.subjectName ?? 'Full Day',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _txtPrimary(isDark)),
              ),
            ],
          ),
        ),
        DataCell(
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: stColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: stColor.withValues(alpha: 0.28)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(_statusIcon(r.status), size: 13, color: stColor),
                const SizedBox(width: 5),
                Text(
                  _statusLabel(r.status),
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: stColor),
                ),
              ],
            ),
          ),
        ),
        DataCell(
          Text(
            r.markedByName ?? 'Admin',
            style: TextStyle(fontSize: 12.5, color: _txtPrimary(isDark)),
          ),
        ),
        DataCell(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (r.isOverridden)
                const Padding(
                  padding: EdgeInsets.only(right: 6),
                  child: Tooltip(
                    message: 'Overridden / Corrected by Admin',
                    child: Icon(Icons.verified_user_rounded, size: 15, color: Color(0xFF8B5CF6)),
                  ),
                ),
              if (r.isLocked)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Tooltip(
                    message: 'Locked Master Record',
                    child: Icon(Icons.lock_outline_rounded, size: 14, color: _txtSecondary(isDark)),
                  ),
                ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 230),
                child: Text(
                  (r.overrideReason ?? '').isNotEmpty
                      ? r.overrideReason!
                      : ((r.remarks ?? '').isNotEmpty ? r.remarks! : '—'),
                  style: TextStyle(fontSize: 12, color: _txtSecondary(isDark)),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        DataCell(
          r.canRequestCorrection
              ? TextButton.icon(
                  onPressed: () => _openCorrectionDialog(
                    initialDate: r.date,
                    initialScope: r.recordScope,
                    initialPeriodNumber: r.periodNumber,
                    initialSubjectId: r.subjectId,
                    initialSubjectName: r.rawSubjectName ?? r.subjectName,
                    currentStatus: r.status,
                  ),
                  icon: const Icon(Icons.edit_calendar_rounded, size: 15),
                  label: const Text('Correct', style: TextStyle(fontSize: 12)),
                )
              : Text('—', style: TextStyle(color: _txtSecondary(isDark))),
        ),
      ],
    );
  }

  // ===========================================================================
  // TAB 3: CORRECTIONS & SYNCED LEAVE APPLICATIONS
  // ===========================================================================
  Widget _buildCorrectionsAndLeavesTab(AttendanceState state, bool isDark, bool isDesktop) {
    final corrCard = Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderCol(isDark)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Attendance Correction Requests',
                      style: TextStyle(
                        fontFamily: AppFonts.heading,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: _txtPrimary(isDark),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Submitted directly to Admin Attendance Management for instant sync upon approval',
                      style: TextStyle(fontSize: 12, color: _txtSecondary(isDark)),
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                onPressed: () => _openCorrectionDialog(),
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF4F46E5)),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('New Request'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (state.correctionRequests.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: _canvasBg(isDark),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _borderCol(isDark)),
              ),
              child: Column(
                children: [
                  Icon(Icons.rule_folder_outlined, size: 36, color: _txtSecondary(isDark)),
                  const SizedBox(height: 8),
                  Text(
                    'No Correction Requests Submitted',
                    style: TextStyle(fontWeight: FontWeight.w700, color: _txtPrimary(isDark)),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Spot a discrepancy in Daily or Period attendance? Submit a request to Admin anytime.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: _txtSecondary(isDark)),
                  ),
                ],
              ),
            )
          else
            Column(
              children: state.correctionRequests.map((c) {
                final st = c['status']?.toString() ?? 'PENDING';
                final col = _statusColor(st);
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: _canvasBg(isDark),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _borderCol(isDark)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFF4F46E5).withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              c['request_code']?.toString() ?? 'REQ',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF4F46E5),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${c['formatted_date'] ?? c['attendance_date']} • ${c['scope'] == 'PERIOD' ? 'P${c['period_number'] ?? 1} ${c['subject_name']}' : 'Full Day'}',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: _txtPrimary(isDark),
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                            decoration: BoxDecoration(
                              color: col.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Text(
                              _statusLabel(st),
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: col),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${_statusLabel(c['current_status']?.toString() ?? '')} → Requested: ${_statusLabel(c['requested_status']?.toString() ?? '')}',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _txtSecondary(isDark)),
                      ),
                      const SizedBox(height: 4),
                      Text(c['reason']?.toString() ?? '', style: TextStyle(fontSize: 12.5, color: _txtPrimary(isDark))),
                      if ((c['admin_remarks']?.toString() ?? '').isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Admin Remarks: ${c['admin_remarks']}',
                          style: TextStyle(fontSize: 12, fontStyle: FontStyle.italic, color: col),
                        ),
                      ],
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );

    final leavesCard = Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _cardBg(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderCol(isDark)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Synced Leave Applications',
                      style: TextStyle(
                        fontFamily: AppFonts.heading,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: _txtPrimary(isDark),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Approved leaves automatically reflect as On Leave in Admin & Student attendance',
                      style: TextStyle(fontSize: 12, color: _txtSecondary(isDark)),
                    ),
                  ],
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => context.go('/student/leave-application'),
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text('Leave Portal'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (state.recentLeaves.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: _canvasBg(isDark),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _borderCol(isDark)),
              ),
              child: Text(
                'No recent leave applications.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: _txtSecondary(isDark)),
              ),
            )
          else
            Column(
              children: state.recentLeaves.map((l) {
                final st = l['status']?.toString() ?? 'PENDING';
                final col = _statusColor(st);
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: _canvasBg(isDark),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _borderCol(isDark)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${l['leave_type'] ?? 'Leave'} • ${l['duration_days'] ?? 1} day(s)',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: _txtPrimary(isDark),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${l['start_date']} → ${l['end_date']}',
                              style: TextStyle(fontSize: 12, color: _txtSecondary(isDark)),
                            ),
                            if ((l['reason']?.toString() ?? '').isNotEmpty)
                              Text(
                                l['reason'].toString(),
                                style: TextStyle(fontSize: 12, color: _txtSecondary(isDark)),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: col.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          _statusLabel(st),
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: col),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );

    if (isDesktop) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: corrCard),
          const SizedBox(width: 18),
          Expanded(child: leavesCard),
        ],
      );
    }

    return Column(
      children: [
        corrCard,
        const SizedBox(height: 16),
        leavesCard,
      ],
    );
  }

  // ===========================================================================
  // 4. INTERACTIVE CORRECTION REQUEST MODAL (STUDENT -> ADMIN MANAGEMENT)
  // ===========================================================================
  Future<void> _openCorrectionDialog({
    DateTime? initialDate,
    String initialScope = 'DAILY',
    int? initialPeriodNumber,
    String? initialSubjectId,
    String? initialSubjectName,
    String? currentStatus,
  }) async {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    DateTime selectedDate = initialDate ?? DateTime.now();
    if (selectedDate.isAfter(DateTime.now())) {
      selectedDate = DateTime.now();
    }
    String scope = initialScope;
    String requestedStatus = 'PRESENT';
    int periodNo = initialPeriodNumber ?? 1;
    String? selectedSubjectId = initialSubjectId;
    final reasonCtrl = TextEditingController();
    final stateSubjects = ref.read(attendanceProvider).availableSubjects;
    bool submitting = false;

    await showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDlgState) {
            return AlertDialog(
              backgroundColor: _cardBg(isDark),
              insetPadding: const ResponsiveInsetPadding(),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF4F46E5).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.edit_calendar_rounded, color: Color(0xFF4F46E5), size: 20),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'Request Attendance Correction',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
              content: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 460,
                  maxHeight: MediaQuery.sizeOf(dialogCtx).height * 0.72,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Requests are routed directly to Admin Attendance Management for review.',
                        style: TextStyle(fontSize: 12.5, color: _txtSecondary(isDark)),
                      ),
                      const SizedBox(height: 16),
                      if (currentStatus != null)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: _statusColor(currentStatus).withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'Current Recorded Status: ${_statusLabel(currentStatus)}${initialSubjectName != null ? ' • $initialSubjectName' : ''}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: _statusColor(currentStatus),
                            ),
                          ),
                        ),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                final picked = await showDatePicker(
                                  context: ctx,
                                  initialDate: selectedDate,
                                  firstDate: DateTime.now().subtract(const Duration(days: 180)),
                                  lastDate: DateTime.now(),
                                );
                                if (picked != null) {
                                  setDlgState(() => selectedDate = picked);
                                }
                              },
                              icon: const Icon(Icons.calendar_today_rounded, size: 16),
                              label: Text(DateFormatter.formatDate(selectedDate)),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              isExpanded: true,
                              initialValue: scope,
                              decoration: const InputDecoration(labelText: 'Scope', isDense: true),
                              items: SystemLookupService.instance
                                  .cachedOptions(
                                    'ATTENDANCE_MODE',
                                    platformMode: false,
                                    fallback: const [
                                      SystemLookupOption(code: 'DAILY', label: 'Full Day'),
                                      SystemLookupOption(code: 'PERIOD', label: 'Specific Period'),
                                    ],
                                  )
                                  .map((o) => DropdownMenuItem(value: o.code, child: Text(o.label, overflow: TextOverflow.ellipsis)))
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) setDlgState(() => scope = v);
                              },
                            ),
                          ),
                        ],
                      ),
                      if (scope == 'PERIOD') ...[
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            SizedBox(
                              width: 120,
                              child: DropdownButtonFormField<int>(
                                isExpanded: true,
                                initialValue: periodNo,
                                decoration: const InputDecoration(labelText: 'Period', isDense: true),
                                items: List.generate(
                                  8,
                                  (i) => DropdownMenuItem(value: i + 1, child: Text('Period ${i + 1}', overflow: TextOverflow.ellipsis)),
                                ),
                                onChanged: (v) {
                                  if (v != null) setDlgState(() => periodNo = v);
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            if (stateSubjects.isNotEmpty)
                              Expanded(
                                child: DropdownButtonFormField<String>(
                                  isExpanded: true,
                                  initialValue: selectedSubjectId ?? '',
                                  decoration: const InputDecoration(labelText: 'Subject', isDense: true),
                                  items: [
                                    const DropdownMenuItem(value: '', child: Text('Optional Subject', overflow: TextOverflow.ellipsis)),
                                    ...stateSubjects.map(
                                      (s) => DropdownMenuItem(
                                        value: s['id']?.toString() ?? '',
                                        child: Text(
                                          s['name']?.toString() ?? 'Subject',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ),
                                  ],
                                  onChanged: (v) => setDlgState(() => selectedSubjectId = v),
                                ),
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: requestedStatus,
                        decoration: const InputDecoration(labelText: 'Requested Status', isDense: true),
                        items: SystemLookupService.instance
                            .cachedOptions(
                              'ATTENDANCE_MARK_STATUS',
                              platformMode: false,
                              fallback: const [
                                SystemLookupOption(code: 'PRESENT', label: 'Mark Present'),
                                SystemLookupOption(code: 'LATE', label: 'Mark Late (Excused)'),
                                SystemLookupOption(code: 'HALF_DAY', label: 'Mark Half Day'),
                                SystemLookupOption(code: 'ON_LEAVE', label: 'Approved Leave / Duty'),
                              ],
                            )
                            .map((o) => DropdownMenuItem(value: o.code, child: Text(o.label, overflow: TextOverflow.ellipsis)))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setDlgState(() => requestedStatus = v);
                        },
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: reasonCtrl,
                        maxLines: 3,
                        decoration: const InputDecoration(
                          labelText: 'Reason / Supporting Details *',
                          hintText: 'e.g., Attended Robotics Lab / Submitted medical certificate...',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: submitting ? null : () => Navigator.of(dialogCtx).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xFF4F46E5)),
                  onPressed: submitting
                      ? null
                      : () async {
                          if (reasonCtrl.text.trim().length < 5) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Please enter a reason (minimum 5 characters).'),
                              ),
                            );
                            return;
                          }
                          setDlgState(() => submitting = true);
                          try {
                            final res = await ref.read(attendanceProvider.notifier).submitCorrectionRequest(
                                  attendanceDate: selectedDate,
                                  scope: scope,
                                  periodNumber: scope == 'PERIOD' ? periodNo : null,
                                  subjectId: (scope == 'PERIOD' && (selectedSubjectId ?? '').isNotEmpty)
                                      ? selectedSubjectId
                                      : null,
                                  requestedStatus: requestedStatus,
                                  reason: reasonCtrl.text.trim(),
                                );
                            if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                            if (mounted) {
                              setState(() => _activeTab = 3);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    res['data']?['message']?.toString() ??
                                        'Correction request submitted to Admin.',
                                  ),
                                  backgroundColor: const Color(0xFF10B981),
                                ),
                              );
                            }
                          } catch (e) {
                            setDlgState(() => submitting = false);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('Failed: $e'),
                                  backgroundColor: const Color(0xFFEF4444),
                                ),
                              );
                            }
                          }
                        },
                  child: submitting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Text('Submit to Admin'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _KpiDef {
  final String label;
  final String value;
  final String sub;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _KpiDef({
    required this.label,
    required this.value,
    required this.sub,
    required this.icon,
    required this.color,
    required this.onTap,
  });
}

class _AttendanceRingPainter extends CustomPainter {
  final double progress;
  final Color trackColor;
  final Color progressColor;

  const _AttendanceRingPainter({
    required this.progress,
    required this.trackColor,
    required this.progressColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 8.5;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - stroke) / 2;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;

    final progPaint = Paint()
      ..color = progressColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, trackPaint);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      progPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _AttendanceRingPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.progressColor != progressColor;
}
