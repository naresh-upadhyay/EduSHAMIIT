import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';
import 'package:edu_shamiit_academic/core/providers/leave_provider.dart';
import 'package:edu_shamiit_academic/core/utils/download_helper_stub.dart'
    if (dart.library.js) 'package:edu_shamiit_academic/core/utils/download_helper_web.dart'
    if (dart.library.io) 'package:edu_shamiit_academic/core/utils/download_helper_mobile.dart';
import 'package:edu_shamiit_academic/shared/widgets/nav_helper.dart';
import 'package:edu_shamiit_core/constants/app_fonts.dart';
import 'package:edu_shamiit_core/constants/student_colors.dart';
import 'package:edu_shamiit_core/utils/responsive.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

const _fallbackStudentLeaveTypes = [
  'Sick Leave',
  'Casual Leave',
  'Family Event',
  'Urgent Work',
  'Sports Competition',
  'Others',
];

String _leaveEmoji(String type) {
  switch (type.toLowerCase()) {
    case 'sick leave':
    case 'sick':
      return '🤒';
    case 'medical leave':
      return '🏥';
    case 'casual leave':
      return '☀️';
    case 'family event':
      return '👨‍👩‍👧';
    case 'urgent work':
      return '⚡';
    case 'sports competition':
      return '🏅';
    default:
      return '📋';
  }
}

class LeaveScreen extends ConsumerStatefulWidget {
  const LeaveScreen({super.key});

  @override
  ConsumerState<LeaveScreen> createState() => _LeaveScreenState();
}

class _LeaveScreenState extends ConsumerState<LeaveScreen> {
  final _searchCtrl = TextEditingController();
  final _gridScrollCtrl = ScrollController();
  int _page = 1;
  int _pageSize = 10;
  bool _forceCardsView = false;
  bool _showQuotaStrip = true;

  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(leaveProvider.notifier).fetchLeaves(forceRefresh: true),
    );
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _gridScrollCtrl.dispose();
    super.dispose();
  }

  List<String> _availableLeaveTypeNames(LeaveState state) {
    final names = <String>{};
    for (final t in state.leaveTypes) {
      if (t.name.isNotEmpty) names.add(t.name);
    }
    for (final a in state.applications) {
      if (a.leaveType.isNotEmpty) names.add(a.leaveType);
    }
    if (names.isEmpty) {
      names.addAll(_fallbackStudentLeaveTypes);
    }
    return names.toList()..sort();
  }

  Future<void> _exportCsv(List<LeaveApplication> items) async {
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No leave records to export'),
          backgroundColor: StudentColors.warning,
        ),
      );
      return;
    }
    final buf = StringBuffer();
    buf.write('\uFEFF');
    buf.writeln(
        'Request ID,Leave Type,From Date,To Date,Billable Days,Half Day,Status,Reason,Applied On,Remarks');
    for (final a in items) {
      final code = a.requestCode.isNotEmpty ? a.requestCode : a.id.substring(0, math.min(8, a.id.length));
      final type = '"${a.leaveType.replaceAll('"', '""')}"';
      final reason = '"${a.reason.replaceAll('"', '""')}"';
      final remarks = '"${(a.rejectionReason ?? a.remarks ?? '').replaceAll('"', '""')}"';
      final applied = DateFormat('yyyy-MM-dd').format(a.appliedAt);
      buf.writeln(
          '$code,$type,${a.startDate},${a.endDate},${a.effectiveDays.toStringAsFixed(1)},${a.halfDayType},${a.status.toUpperCase()},$reason,$applied,$remarks');
    }
    try {
      final bytes = utf8.encode(buf.toString());
      final filename =
          'my_leaves_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.csv';
      await getDownloadHelper().downloadBytes(bytes, filename);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Exported ${items.length} leave records to $filename'),
            backgroundColor: StudentColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Export failed: $e'),
            backgroundColor: StudentColors.error,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(leaveProvider);
    final notifier = ref.read(leaveProvider.notifier);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final isWide = MediaQuery.of(context).size.width >= 960;

    final filtered = state.filteredApplications;
    final totalPages =
        math.max(1, (filtered.length / _pageSize).ceil());
    final currentPage = _page.clamp(1, totalPages);
    final startIdx = filtered.isEmpty ? 0 : (currentPage - 1) * _pageSize;
    final endIdx =
        filtered.isEmpty ? 0 : math.min(startIdx + _pageSize, filtered.length);
    final pageItems =
        filtered.isEmpty ? <LeaveApplication>[] : filtered.sublist(startIdx, endIdx);

    return Scaffold(
      backgroundColor:
          isDark ? StudentColors.darkBackground : const Color(0xFFF4F6FB),
      body: RefreshIndicator(
        onRefresh: () => notifier.fetchLeaves(forceRefresh: true),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. PREMIUM HEADER
              _buildHeader(context, state, notifier, filtered, primary, isDark),

              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: isWide ? 24 : 14,
                  vertical: 18,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 2. ALWAYS-VISIBLE KPI METRIC CARDS
                    _buildKpiStrip(state, primary, isDark),
                    const SizedBox(height: 14),

                    // 3. PER-TYPE QUOTA PROGRESS STRIP (Collapsible)
                    if (state.balances.isNotEmpty) ...[
                      _buildQuotaBreakdownCard(state, primary, isDark),
                      const SizedBox(height: 16),
                    ],

                    // 4. MAIN CARD: SCOPE TABS + FILTER BAR + PREMIUM GRID / CARDS
                    Container(
                      decoration: BoxDecoration(
                        color: isDark ? StudentColors.darkSurface : Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isDark
                              ? StudentColors.darkBorder
                              : StudentColors.border,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black
                                .withValues(alpha: isDark ? 0.25 : 0.04),
                            blurRadius: 14,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Scope Tabs + View Toggle
                          _buildScopeHeader(
                              state, notifier, primary, isDark, isWide),

                          const Divider(height: 1),

                          // Comprehensive Filter Bar
                          _buildFilterBar(state, notifier, primary, isDark),

                          if (state.isLoading)
                            LinearProgressIndicator(
                              minHeight: 2.5,
                              backgroundColor: Colors.transparent,
                              valueColor:
                                  AlwaysStoppedAnimation<Color>(primary),
                            ),

                          // Error Banner
                          if (state.error != null)
                            _buildErrorBanner(state.error!, notifier),

                          // Content (Grid or Cards)
                          if (state.isLoading && state.applications.isEmpty)
                            _buildLoadingSkeleton(isDark)
                          else if (pageItems.isEmpty)
                            _buildEmptyState(state, notifier, primary, isDark)
                          else if (isWide && !_forceCardsView)
                            _buildPremiumGrid(
                                pageItems, state, notifier, primary, isDark)
                          else
                            _buildPremiumCardsList(
                                pageItems, notifier, primary, isDark),

                          // Pagination Footer
                          if (filtered.isNotEmpty)
                            _buildPaginationFooter(
                              totalItems: filtered.length,
                              startIdx: startIdx + 1,
                              endIdx: endIdx,
                              currentPage: currentPage,
                              totalPages: totalPages,
                              primary: primary,
                              isDark: isDark,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 48),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ==========================================================================
  // 1. HEADER
  // ==========================================================================
  Widget _buildHeader(
    BuildContext context,
    LeaveState state,
    LeaveNotifier notifier,
    List<LeaveApplication> filtered,
    Color primary,
    bool isDark,
  ) {
    final isCompact = MediaQuery.of(context).size.width < 680;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(
        20,
        Responsive.headerTopPadding(context),
        20,
        20,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            primary,
            const Color(0xFF4338CA),
            const Color(0xFF0891B2),
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: primary.withValues(alpha: 0.25),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 12,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (shouldShowScreenBackButton(context)) ...[
                _HeaderGlassIconBtn(
                  icon: Icons.arrow_back_ios_new_rounded,
                  tooltip: 'Back to Dashboard',
                  onTap: () => safeGoBack(context, '/student/dashboard'),
                ),
                const SizedBox(width: 14),
              ],
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!hasShellTopBar(context)) ...[
                      const Text(
                        'Leave Management',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AppFonts.heading,
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 2),
                    ],
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        'AY ${state.academicYear}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _HeaderGlassIconBtn(
                icon: Icons.download_rounded,
                tooltip: 'Export Filtered CSV',
                onTap: () => _exportCsv(filtered),
              ),
              _HeaderGlassIconBtn(
                icon: Icons.refresh_rounded,
                tooltip: 'Refresh',
                onTap: () => notifier.fetchLeaves(forceRefresh: true),
              ),
              ElevatedButton.icon(
                onPressed: () => _showApplySheet(context),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(
                  isCompact ? 'Apply' : 'Apply for Leave',
                  style: const TextStyle(
                    fontFamily: AppFonts.heading,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: primary,
                  elevation: 0,
                  padding: EdgeInsets.symmetric(
                    horizontal: isCompact ? 14 : 18,
                    vertical: 11,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ==========================================================================
  // 2. KPI STRIP (5 CARDS)
  // ==========================================================================
  Widget _buildKpiStrip(LeaveState state, Color primary, bool isDark) {
    final usedPct = state.totalQuota > 0
        ? (state.usedDays / state.totalQuota).clamp(0.0, 1.0)
        : 0.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        int cols = 5;
        if (w < 640) {
          cols = 2;
        } else if (w < 1020) {
          cols = 3;
        }

        final cards = [
          _KpiCard(
            title: 'Total Quota',
            value: _fmtNum(state.totalQuota),
            unit: 'days',
            subtitle: 'AY ${state.academicYear}',
            icon: Icons.calendar_month_rounded,
            color: primary,
            isDark: isDark,
          ),
          _KpiCard(
            title: 'Used Leaves',
            value: _fmtNum(state.usedDays),
            unit: 'days',
            subtitle: '${state.approvedCount} approved',
            icon: Icons.check_circle_rounded,
            color: StudentColors.success,
            progress: usedPct,
            isDark: isDark,
          ),
          _KpiCard(
            title: 'Pending Review',
            value: '${state.pendingCount}',
            unit: state.pendingCount == 1 ? 'req' : 'reqs',
            subtitle: '${_fmtNum(state.pendingDays)} days awaiting',
            icon: Icons.hourglass_top_rounded,
            color: StudentColors.warning,
            isDark: isDark,
          ),
          _KpiCard(
            title: 'Available Balance',
            value: _fmtNum(state.balanceDays),
            unit: 'days',
            subtitle: 'Remaining quota',
            icon: Icons.account_balance_wallet_rounded,
            color: const Color(0xFF0891B2),
            isDark: isDark,
          ),
          _KpiCard(
            title: 'History Summary',
            value: '${state.applications.length}',
            unit: 'total',
            subtitle:
                '${state.rejectedCount} rejected • ${state.cancelledCount} cancelled',
            icon: Icons.history_edu_rounded,
            color: const Color(0xFF8B5CF6),
            isDark: isDark,
          ),
        ];

        if (cols == 5) {
          return Row(
            children: cards
                .map((c) => Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        child: c,
                      ),
                    ))
                .toList(),
          );
        }

        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: cards
              .map((c) => SizedBox(
                    width: (w - (cols - 1) * 10) / cols,
                    child: c,
                  ))
              .toList(),
        );
      },
    );
  }

  // ==========================================================================
  // 3. PER-TYPE QUOTA BREAKDOWN STRIP
  // ==========================================================================
  Widget _buildQuotaBreakdownCard(
      LeaveState state, Color primary, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? StudentColors.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: isDark ? StudentColors.darkBorder : StudentColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _showQuotaStrip = !_showQuotaStrip),
            child: Row(
              children: [
                Icon(Icons.pie_chart_outline_rounded, size: 17, color: primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Leave Balance Breakdown by Category',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AppFonts.heading,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: isDark ? StudentColors.darkText : StudentColors.text,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _showQuotaStrip ? 'Hide' : 'Show',
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: primary),
                ),
                Icon(
                  _showQuotaStrip
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: primary,
                ),
              ],
            ),
          ),
          if (_showQuotaStrip) ...[
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final availW = constraints.maxWidth;
                final cols = availW >= 960
                    ? 4
                    : (availW >= 620 ? 3 : (availW >= 340 ? 2 : 1));
                final cardW = (availW - (10 * (cols - 1))) / cols;
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: state.balances.map((b) {
                    final ratio = b.allocatedDays > 0
                        ? (b.availableDays / b.allocatedDays).clamp(0.0, 1.0)
                        : 1.0;
                    return Container(
                      width: cardW,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: isDark
                            ? StudentColors.darkBackground
                            : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: b.color.withValues(alpha: 0.28)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(_leaveEmoji(b.leaveTypeName),
                                  style: const TextStyle(fontSize: 13)),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  b.leaveTypeName,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: isDark
                                        ? StudentColors.darkText
                                        : StudentColors.text,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Text(
                                '${_fmtNum(b.availableDays)}/${_fmtNum(b.allocatedDays)}',
                                style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: b.color),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: ratio,
                              minHeight: 5,
                              backgroundColor: isDark
                                  ? const Color(0xFF334155)
                                  : const Color(0xFFE2E8F0),
                              valueColor: AlwaysStoppedAnimation<Color>(b.color),
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  // ==========================================================================
  // 4. SCOPE TABS + VIEW TOGGLE HEADER
  // ==========================================================================
  Widget _buildScopeHeader(
    LeaveState state,
    LeaveNotifier notifier,
    Color primary,
    bool isDark,
    bool isWide,
  ) {
    final scopes = [
      ('ALL', 'All Applications', state.applications.length),
      ('UPCOMING', 'Upcoming & Active', state.upcomingLeaves.length),
      ('PENDING', 'Pending', state.pendingLeaves.length),
      ('PAST', 'Past & History', state.pastLeaves.length),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 10,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: scopes.map((s) {
                final selected = state.scopeFilter == s.$1;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: InkWell(
                    onTap: () {
                      setState(() => _page = 1);
                      notifier.setScopeFilter(s.$1);
                    },
                    borderRadius: BorderRadius.circular(10),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: selected
                            ? primary
                            : (isDark
                                ? StudentColors.darkBackground
                                : const Color(0xFFF1F5F9)),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: selected
                              ? primary
                              : (isDark
                                  ? StudentColors.darkBorder
                                  : const Color(0xFFE2E8F0)),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            s.$2,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: selected
                                  ? Colors.white
                                  : (isDark
                                      ? StudentColors.darkText2
                                      : StudentColors.text2),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 1.5),
                            decoration: BoxDecoration(
                              color: selected
                                  ? Colors.white.withValues(alpha: 0.22)
                                  : primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '${s.$3}',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: selected ? Colors.white : primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          if (isWide)
            Container(
              decoration: BoxDecoration(
                color: isDark
                    ? StudentColors.darkBackground
                    : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                    color: isDark
                        ? StudentColors.darkBorder
                        : const Color(0xFFE2E8F0)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: Icon(Icons.table_chart_rounded,
                        size: 18,
                        color: !_forceCardsView ? primary : Colors.grey),
                    tooltip: 'Premium Table Grid',
                    padding: const EdgeInsets.all(6),
                    constraints: const BoxConstraints(),
                    onPressed: () => setState(() => _forceCardsView = false),
                  ),
                  IconButton(
                    icon: Icon(Icons.view_agenda_rounded,
                        size: 18,
                        color: _forceCardsView ? primary : Colors.grey),
                    tooltip: 'Cards View',
                    padding: const EdgeInsets.all(6),
                    constraints: const BoxConstraints(),
                    onPressed: () => setState(() => _forceCardsView = true),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // ==========================================================================
  // 5. FILTER & SEARCH BAR
  // ==========================================================================
  Widget _buildFilterBar(
      LeaveState state, LeaveNotifier notifier, Color primary, bool isDark) {
    final typeNames = _availableLeaveTypeNames(state);
    final bgField =
        isDark ? StudentColors.darkBackground : const Color(0xFFF8FAFC);
    final borderCol = isDark ? StudentColors.darkBorder : StudentColors.border;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      color: isDark
          ? const Color(0xFF0F172A).withValues(alpha: 0.4)
          : const Color(0xFFFAFBFD),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          // Search Input
          SizedBox(
            width: 240,
            height: 38,
            child: TextField(
              controller: _searchCtrl,
              onChanged: (v) {
                setState(() => _page = 1);
                notifier.setSearchQuery(v);
              },
              style: TextStyle(
                  fontSize: 12.5,
                  color: isDark ? Colors.white : StudentColors.text),
              decoration: InputDecoration(
                hintText: 'Search ID, leave type, reason...',
                hintStyle: const TextStyle(fontSize: 12, color: Colors.grey),
                prefixIcon:
                    const Icon(Icons.search_rounded, size: 17, color: Colors.grey),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded, size: 15),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _page = 1);
                          notifier.setSearchQuery('');
                        },
                      )
                    : null,
                filled: true,
                fillColor: bgField,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(9),
                    borderSide: BorderSide(color: borderCol)),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(9),
                    borderSide: BorderSide(color: borderCol)),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(9),
                    borderSide: BorderSide(color: primary, width: 1.5)),
              ),
            ),
          ),

          // Status Filter
          _buildDropdownFilter(
            value: state.statusFilter,
            width: 140,
            isDark: isDark,
            primary: primary,
            items: const [
              DropdownMenuItem(value: 'ALL', child: Text('All Status')),
              DropdownMenuItem(value: 'pending', child: Text('Pending')),
              DropdownMenuItem(value: 'approved', child: Text('Approved')),
              DropdownMenuItem(value: 'rejected', child: Text('Rejected')),
              DropdownMenuItem(value: 'cancelled', child: Text('Cancelled')),
            ],
            onChanged: (v) {
              setState(() => _page = 1);
              notifier.setStatusFilter(v ?? 'ALL');
            },
          ),

          // Leave Type Filter
          _buildDropdownFilter(
            value: state.leaveTypeFilter,
            width: 165,
            isDark: isDark,
            primary: primary,
            items: [
              const DropdownMenuItem(value: 'ALL', child: Text('All Leave Types')),
              ...typeNames.map((t) => DropdownMenuItem(value: t, child: Text(t))),
            ],
            onChanged: (v) {
              setState(() => _page = 1);
              notifier.setLeaveTypeFilter(v ?? 'ALL');
            },
          ),

          // From Date Pill
          _buildDatePill(
            label: state.fromDate != null
                ? DateFormat('dd MMM yyyy').format(state.fromDate!)
                : 'From Date',
            isSelected: state.fromDate != null,
            isDark: isDark,
            primary: primary,
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: state.fromDate ?? DateTime.now(),
                firstDate: DateTime(2024),
                lastDate: DateTime(2030),
              );
              if (picked != null) {
                setState(() => _page = 1);
                notifier.setDateRange(picked, state.toDate);
              }
            },
            onClear: state.fromDate != null
                ? () {
                    setState(() => _page = 1);
                    notifier.setDateRange(null, state.toDate);
                  }
                : null,
          ),

          // To Date Pill
          _buildDatePill(
            label: state.toDate != null
                ? DateFormat('dd MMM yyyy').format(state.toDate!)
                : 'To Date',
            isSelected: state.toDate != null,
            isDark: isDark,
            primary: primary,
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate:
                    state.toDate ?? (state.fromDate ?? DateTime.now()),
                firstDate: state.fromDate ?? DateTime(2024),
                lastDate: DateTime(2030),
              );
              if (picked != null) {
                setState(() => _page = 1);
                notifier.setDateRange(state.fromDate, picked);
              }
            },
            onClear: state.toDate != null
                ? () {
                    setState(() => _page = 1);
                    notifier.setDateRange(state.fromDate, null);
                  }
                : null,
          ),

          if (state.hasActiveFilters)
            TextButton.icon(
              onPressed: () {
                _searchCtrl.clear();
                setState(() => _page = 1);
                notifier.resetFilters();
              },
              icon: const Icon(Icons.filter_alt_off_rounded,
                  size: 15, color: StudentColors.error),
              label: const Text(
                'Reset Filters',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: StudentColors.error),
              ),
              style: TextButton.styleFrom(
                backgroundColor: StudentColors.error.withValues(alpha: 0.08),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDropdownFilter({
    required String value,
    required double width,
    required bool isDark,
    required Color primary,
    required List<DropdownMenuItem<String>> items,
    required ValueChanged<String?> onChanged,
  }) {
    final seen = <String>{};
    final unique = <DropdownMenuItem<String>>[];
    for (final it in items) {
      final v = it.value ?? '';
      if (v.isNotEmpty && seen.add(v)) unique.add(it);
    }
    final activeVal = seen.contains(value) ? value : unique.first.value;
    final isFiltered = activeVal != null && activeVal != 'ALL';

    return Container(
      width: width,
      height: 38,
      decoration: BoxDecoration(
        color: isDark ? StudentColors.darkBackground : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: isFiltered
              ? primary
              : (isDark ? StudentColors.darkBorder : StudentColors.border),
          width: isFiltered ? 1.3 : 1.0,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: AppSearchableDropdown<String>.fromMenuItems(
          value: activeVal,
          width: width,
          isExpanded: false,
          compact: true,
          isDense: true,
          itemHeight: 34,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
          dropdownColor: isDark ? StudentColors.darkSurface : Colors.white,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: isFiltered ? FontWeight.w700 : FontWeight.w500,
            color: isDark ? Colors.white : StudentColors.text,
          ),
          items: unique,
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _buildDatePill({
    required String label,
    required bool isSelected,
    required bool isDark,
    required Color primary,
    required VoidCallback onTap,
    VoidCallback? onClear,
  }) {
    return Container(
      height: 38,
      decoration: BoxDecoration(
        color: isDark ? StudentColors.darkBackground : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: isSelected
              ? primary
              : (isDark ? StudentColors.darkBorder : StudentColors.border),
          width: isSelected ? 1.3 : 1.0,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.calendar_today_rounded,
                  size: 14, color: isSelected ? primary : Colors.grey),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected
                      ? (isDark ? Colors.white : StudentColors.text)
                      : (isDark ? StudentColors.darkText2 : StudentColors.text2),
                ),
              ),
              if (onClear != null) ...[
                const SizedBox(width: 4),
                InkWell(
                  onTap: onClear,
                  child: const Icon(Icons.close_rounded,
                      size: 14, color: Colors.grey),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ==========================================================================
  // 6. PREMIUM DATA GRID (DESKTOP / TABLET)
  // ==========================================================================
  Widget _buildPremiumGrid(
    List<LeaveApplication> items,
    LeaveState state,
    LeaveNotifier notifier,
    Color primary,
    bool isDark,
  ) {
    Widget sortHeader(String label, String colKey, double width) {
      final isSorted = state.sortColumn == colKey;
      return InkWell(
        onTap: () => notifier.setSort(colKey),
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: width,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: isSorted
                        ? primary
                        : (isDark
                            ? StudentColors.darkText
                            : const Color(0xFF334155)),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                isSorted
                    ? (state.sortAscending
                        ? Icons.arrow_upward_rounded
                        : Icons.arrow_downward_rounded)
                    : Icons.unfold_more_rounded,
                size: 14,
                color: isSorted ? primary : Colors.grey.shade400,
              ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        return ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(
            dragDevices: {
              PointerDeviceKind.touch,
              PointerDeviceKind.mouse,
              PointerDeviceKind.trackpad,
            },
          ),
          child: Scrollbar(
            controller: _gridScrollCtrl,
            thumbVisibility: true,
            trackVisibility: true,
            child: SingleChildScrollView(
              controller: _gridScrollCtrl,
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: constraints.maxWidth),
                child: DataTable(
                  horizontalMargin: 16,
                  columnSpacing: 14,
                  headingRowHeight: 46,
                  dataRowMinHeight: 58,
                  dataRowMaxHeight: 68,
                  headingRowColor: WidgetStateProperty.all(
                    isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                  ),
                  dividerThickness: 0.7,
                  columns: [
                    const DataColumn(
                      label: SizedBox(
                        width: 96,
                        child: Text('Request ID',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w800)),
                      ),
                    ),
                    DataColumn(
                        label: sortHeader('Leave Type', 'leaveType', 145)),
                    DataColumn(
                        label: sortHeader('Dates & Duration', 'startDate', 195)),
                    const DataColumn(
                      label: SizedBox(
                        width: 210,
                        child: Text('Reason',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w800)),
                      ),
                    ),
                    const DataColumn(
                      label: SizedBox(
                        width: 90,
                        child: Text('Proof',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w800)),
                      ),
                    ),
                    DataColumn(
                        label: sortHeader('Applied On', 'appliedAt', 100)),
                    DataColumn(label: sortHeader('Status', 'status', 115)),
                    const DataColumn(
                      label: SizedBox(
                        width: 120,
                        child: Text('Actions',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w800)),
                      ),
                    ),
                  ],
                  rows: items.map((leave) {
                    final code = leave.requestCode.isNotEmpty
                        ? leave.requestCode
                        : 'LV-${leave.id.substring(0, math.min(6, leave.id.length)).toUpperCase()}';

                    return DataRow(
                      cells: [
                        // Request ID
                        DataCell(
                          InkWell(
                            onTap: () => _openDetailSheet(leave),
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: primary.withValues(alpha: 0.09),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                code,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: primary,
                                ),
                              ),
                            ),
                          ),
                        ),
                        // Leave Type
                        DataCell(
                          SizedBox(
                            width: 145,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: leave.color.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(_leaveEmoji(leave.leaveType),
                                          style: const TextStyle(fontSize: 12)),
                                      const SizedBox(width: 5),
                                      Flexible(
                                        child: Text(
                                          leave.leaveType,
                                          style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: leave.color),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (leave.halfDayType != 'FULL_DAY')
                                  Padding(
                                    padding: const EdgeInsets.only(top: 3),
                                    child: Text(
                                      leave.halfDayType == 'FIRST_HALF'
                                          ? 'Morning Half'
                                          : 'Afternoon Half',
                                      style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF6366F1)),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        // Dates & Duration
                        DataCell(
                          SizedBox(
                            width: 195,
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        leave.startDate == leave.endDate
                                            ? _fmtDate(leave.startDate)
                                            : '${_fmtDate(leave.startDate)} → ${_fmtDate(leave.endDate)}',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: isDark
                                              ? Colors.white
                                              : StudentColors.text,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      if (leave.holidaysCount > 0)
                                        Text(
                                          '${leave.holidaysCount} holiday(s) excluded',
                                          style: const TextStyle(
                                              fontSize: 10,
                                              color: StudentColors.success,
                                              fontWeight: FontWeight.w600),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 7, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? const Color(0xFF334155)
                                        : const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '${_fmtNum(leave.effectiveDays)}d',
                                    style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        // Reason
                        DataCell(
                          InkWell(
                            onTap: () => _openDetailSheet(leave),
                            child: SizedBox(
                              width: 210,
                              child: Text(
                                leave.reason,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: isDark
                                      ? StudentColors.darkText2
                                      : StudentColors.text2,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                        // Attachment
                        DataCell(
                          SizedBox(
                            width: 90,
                            child: (leave.attachmentUrl != null &&
                                    leave.attachmentUrl!.isNotEmpty)
                                ? InkWell(
                                    onTap: () => launchUrl(
                                        Uri.parse(leave.attachmentUrl!)),
                                    borderRadius: BorderRadius.circular(6),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF3B82F6)
                                            .withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.attach_file_rounded,
                                              size: 13,
                                              color: Color(0xFF3B82F6)),
                                          SizedBox(width: 3),
                                          Text('View',
                                              style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: Color(0xFF3B82F6))),
                                        ],
                                      ),
                                    ),
                                  )
                                : Text('—',
                                    style: TextStyle(
                                        color: Colors.grey.shade400)),
                          ),
                        ),
                        // Applied On
                        DataCell(
                          SizedBox(
                            width: 100,
                            child: Text(
                              DateFormat('dd MMM yyyy').format(leave.appliedAt),
                              style: TextStyle(
                                  fontSize: 11.5,
                                  color: isDark
                                      ? StudentColors.darkText2
                                      : StudentColors.text2),
                            ),
                          ),
                        ),
                        // Status
                        DataCell(
                          SizedBox(
                            width: 115,
                            child: _StatusBadge(status: leave.status),
                          ),
                        ),
                        // Actions
                        DataCell(
                          SizedBox(
                            width: 120,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Tooltip(
                                  message: 'View Details',
                                  child: InkWell(
                                    onTap: () => _openDetailSheet(leave),
                                    borderRadius: BorderRadius.circular(6),
                                    child: Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: BoxDecoration(
                                        color: primary.withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Icon(Icons.visibility_outlined,
                                          size: 15, color: primary),
                                    ),
                                  ),
                                ),
                                if (leave.isPending) ...[
                                  const SizedBox(width: 6),
                                  Tooltip(
                                    message: 'Edit Application',
                                    child: InkWell(
                                      onTap: () => _showApplySheet(context,
                                          editLeave: leave),
                                      borderRadius: BorderRadius.circular(6),
                                      child: Container(
                                        padding: const EdgeInsets.all(6),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF0891B2)
                                              .withValues(alpha: 0.1),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: const Icon(Icons.edit_outlined,
                                            size: 15, color: Color(0xFF0891B2)),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Tooltip(
                                    message: 'Cancel Leave',
                                    child: InkWell(
                                      onTap: () => _confirmCancelOrDelete(
                                          context, leave, true),
                                      borderRadius: BorderRadius.circular(6),
                                      child: Container(
                                        padding: const EdgeInsets.all(6),
                                        decoration: BoxDecoration(
                                          color: StudentColors.error
                                              .withValues(alpha: 0.1),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: const Icon(
                                            Icons.cancel_outlined,
                                            size: 15,
                                            color: StudentColors.error),
                                      ),
                                    ),
                                  ),
                                ] else if (leave.isRejected ||
                                    leave.isCancelled) ...[
                                  const SizedBox(width: 6),
                                  Tooltip(
                                    message: 'Delete Record',
                                    child: InkWell(
                                      onTap: () => _confirmCancelOrDelete(
                                          context, leave, false),
                                      borderRadius: BorderRadius.circular(6),
                                      child: Container(
                                        padding: const EdgeInsets.all(6),
                                        decoration: BoxDecoration(
                                          color: StudentColors.error
                                              .withValues(alpha: 0.1),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: const Icon(
                                            Icons.delete_outline_rounded,
                                            size: 15,
                                            color: StudentColors.error),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // ==========================================================================
  // 7. PREMIUM CARDS LIST (MOBILE OR CARD MODE)
  // ==========================================================================
  Widget _buildPremiumCardsList(
    List<LeaveApplication> items,
    LeaveNotifier notifier,
    Color primary,
    bool isDark,
  ) {
    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(14),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final leave = items[index];
        final code = leave.requestCode.isNotEmpty
            ? leave.requestCode
            : 'LV-${leave.id.substring(0, math.min(6, leave.id.length)).toUpperCase()}';

        return InkWell(
          onTap: () => _openDetailSheet(leave),
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark
                  ? StudentColors.darkBackground
                  : const Color(0xFFFAFBFD),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                  color: leave.isPending
                      ? StudentColors.warning.withValues(alpha: 0.35)
                      : (isDark
                          ? StudentColors.darkBorder
                          : StudentColors.border)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: leave.color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Center(
                        child: Text(_leaveEmoji(leave.leaveType),
                            style: const TextStyle(fontSize: 20)),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  leave.leaveType,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: AppFonts.heading,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: isDark
                                        ? Colors.white
                                        : StudentColors.text,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(code,
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: primary)),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${_fmtDate(leave.startDate)} → ${_fmtDate(leave.endDate)} • ${_fmtNum(leave.effectiveDays)} day(s)',
                            style: TextStyle(
                                fontSize: 11.5,
                                color: isDark
                                    ? StudentColors.darkText2
                                    : StudentColors.text2),
                          ),
                        ],
                      ),
                    ),
                    _StatusBadge(status: leave.status),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: isDark ? StudentColors.darkSurface : Colors.white,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    leave.reason,
                    style: TextStyle(
                        fontSize: 12,
                        color: isDark
                            ? StudentColors.darkText2
                            : StudentColors.text2),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (leave.isRejected &&
                    leave.rejectionReason != null &&
                    leave.rejectionReason!.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: StudentColors.errorBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Rejection Reason: ${leave.rejectionReason}',
                      style: const TextStyle(
                          fontSize: 11,
                          color: StudentColors.error,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    Text(
                      'Applied ${DateFormat('dd MMM yyyy').format(leave.appliedAt)}',
                      style: const TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        if (leave.isPending) ...[
                          TextButton.icon(
                            onPressed: () =>
                                _showApplySheet(context, editLeave: leave),
                            icon: const Icon(Icons.edit_outlined, size: 14),
                            label: const Text('Edit',
                                style: TextStyle(fontSize: 12)),
                          ),
                          TextButton.icon(
                            onPressed: () =>
                                _confirmCancelOrDelete(context, leave, true),
                            icon: const Icon(Icons.cancel_outlined,
                                size: 14, color: StudentColors.error),
                            label: const Text('Cancel',
                                style: TextStyle(
                                    fontSize: 12, color: StudentColors.error)),
                          ),
                        ] else if (leave.isRejected || leave.isCancelled)
                          TextButton.icon(
                            onPressed: () =>
                                _confirmCancelOrDelete(context, leave, false),
                            icon: const Icon(Icons.delete_outline,
                                size: 14, color: StudentColors.error),
                            label: const Text('Delete',
                                style: TextStyle(
                                    fontSize: 12, color: StudentColors.error)),
                          ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ==========================================================================
  // 8. PAGINATION FOOTER
  // ==========================================================================
  Widget _buildPaginationFooter({
    required int totalItems,
    required int startIdx,
    required int endIdx,
    required int currentPage,
    required int totalPages,
    required Color primary,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
              color: isDark ? StudentColors.darkBorder : StudentColors.border),
        ),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 10,
        children: [
          Text(
            'Showing $startIdx to $endIdx of $totalItems applications',
            style: TextStyle(
                fontSize: 12,
                color:
                    isDark ? StudentColors.darkText2 : StudentColors.text2),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Rows:',
                  style: TextStyle(
                      fontSize: 12,
                      color: isDark
                          ? StudentColors.darkText2
                          : StudentColors.text2)),
              const SizedBox(width: 6),
              DropdownButtonHideUnderline(
                child: AppSearchableDropdown<int>.fromMenuItems(
                  value: [10, 25, 50].contains(_pageSize) ? _pageSize : 10,
                  isDense: true,
                  dropdownColor:
                      isDark ? StudentColors.darkSurface : Colors.white,
                  style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.white : StudentColors.text),
                  items: const [
                    DropdownMenuItem(value: 10, child: Text('10')),
                    DropdownMenuItem(value: 25, child: Text('25')),
                    DropdownMenuItem(value: 50, child: Text('50')),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setState(() {
                        _pageSize = v;
                        _page = 1;
                      });
                    }
                  },
                ),
              ),
              const SizedBox(width: 12),
              IconButton(
                icon: const Icon(Icons.chevron_left_rounded, size: 18),
                onPressed: currentPage > 1
                    ? () => setState(() => _page = currentPage - 1)
                    : null,
              ),
              for (int p = 1; p <= totalPages; p++)
                if (p == 1 ||
                    p == totalPages ||
                    (p - currentPage).abs() <= 1)
                  InkWell(
                    onTap: () => setState(() => _page = p),
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 5),
                      decoration: BoxDecoration(
                        color: p == currentPage ? primary : Colors.transparent,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '$p',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: p == currentPage
                              ? Colors.white
                              : (isDark
                                  ? StudentColors.darkText2
                                  : StudentColors.text2),
                        ),
                      ),
                    ),
                  ),
              IconButton(
                icon: const Icon(Icons.chevron_right_rounded, size: 18),
                onPressed: currentPage < totalPages
                    ? () => setState(() => _page = currentPage + 1)
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(String msg, LeaveNotifier notifier) {
    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: StudentColors.errorBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: StudentColors.error.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: StudentColors.error, size: 18),
          const SizedBox(width: 10),
          Expanded(
              child: Text(msg,
                  style: const TextStyle(
                      fontSize: 12, color: StudentColors.error))),
          TextButton(
            onPressed: () => notifier.fetchLeaves(forceRefresh: true),
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadingSkeleton(bool isDark) {
    final c = isDark
        ? const Color(0xFF334155).withValues(alpha: 0.4)
        : const Color(0xFFE2E8F0);
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: List.generate(
          5,
          (_) => Container(
            margin: const EdgeInsets.only(bottom: 12),
            height: 52,
            decoration:
                BoxDecoration(color: c, borderRadius: BorderRadius.circular(10)),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState(
      LeaveState state, LeaveNotifier notifier, Color primary, bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 56, horizontal: 24),
      child: Center(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.event_note_rounded, size: 36, color: primary),
            ),
            const SizedBox(height: 14),
            Text(
              state.hasActiveFilters
                  ? 'No leave applications match your filters'
                  : 'No leave applications yet',
              style: TextStyle(
                fontFamily: AppFonts.heading,
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: isDark ? Colors.white : StudentColors.text,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              state.hasActiveFilters
                  ? 'Try clearing filters or changing the search query'
                  : 'Click "Apply for Leave" to submit your first leave request',
              style: TextStyle(
                  fontSize: 12.5,
                  color:
                      isDark ? StudentColors.darkText2 : StudentColors.text2),
            ),
            const SizedBox(height: 16),
            if (state.hasActiveFilters)
              OutlinedButton.icon(
                onPressed: () {
                  _searchCtrl.clear();
                  notifier.resetFilters();
                },
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Reset All Filters'),
              )
            else
              ElevatedButton.icon(
                onPressed: () => _showApplySheet(context),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('Apply for Leave'),
                style: ElevatedButton.styleFrom(
                    backgroundColor: primary, foregroundColor: Colors.white),
              ),
          ],
        ),
      ),
    );
  }

  // ==========================================================================
  // 9. DETAIL SHEET / MODAL + CANCEL / EDIT
  // ==========================================================================
  void _openDetailSheet(LeaveApplication leave) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final code = leave.requestCode.isNotEmpty
        ? leave.requestCode
        : 'LV-${leave.id.substring(0, math.min(6, leave.id.length)).toUpperCase()}';

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        backgroundColor: isDark ? StudentColors.darkSurface : Colors.white,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: leave.color.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Center(
                          child: Text(_leaveEmoji(leave.leaveType),
                              style: const TextStyle(fontSize: 22)),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${leave.leaveType} ($code)',
                              style: const TextStyle(
                                fontFamily: AppFonts.heading,
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              'Applied on ${DateFormat('dd MMM yyyy, hh:mm a').format(leave.appliedAt)}',
                              style: const TextStyle(
                                  fontSize: 11.5, color: Colors.grey),
                            ),
                          ],
                        ),
                      ),
                      _StatusBadge(status: leave.status),
                      const SizedBox(width: 6),
                      IconButton(
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ],
                  ),
                  const Divider(height: 22),
                  _detailRow('From Date', _fmtDate(leave.startDate)),
                  _detailRow('To Date', _fmtDate(leave.endDate)),
                  _detailRow('Net Billable Days',
                      '${_fmtNum(leave.effectiveDays)} day(s)'),
                  if (leave.halfDayType != 'FULL_DAY')
                    _detailRow('Session', leave.halfDayType.replaceAll('_', ' ')),
                  if (leave.holidaysCount > 0)
                    _detailRow(
                        'Holidays Excluded', '${leave.holidaysCount} day(s)'),
                  if (leave.contactNumber != null &&
                      leave.contactNumber!.isNotEmpty)
                    _detailRow('Contact Number', leave.contactNumber!),
                  if (leave.approvedByName != null &&
                      leave.approvedByName!.isNotEmpty)
                    _detailRow('Reviewed By', leave.approvedByName!),
                  const SizedBox(height: 12),
                  const Text('Reason',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isDark
                          ? StudentColors.darkBackground
                          : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: isDark
                              ? StudentColors.darkBorder
                              : StudentColors.border),
                    ),
                    child: Text(leave.reason,
                        style: const TextStyle(fontSize: 12.5, height: 1.4)),
                  ),
                  if (leave.rejectionReason != null &&
                      leave.rejectionReason!.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: leave.isRejected
                            ? StudentColors.errorBg
                            : StudentColors.infoBg,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${leave.isRejected ? 'Rejection Reason' : 'Reviewer Remarks'}: ${leave.rejectionReason}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: leave.isRejected
                              ? StudentColors.error
                              : StudentColors.info,
                        ),
                      ),
                    ),
                  ],
                  if (leave.attachmentUrl != null &&
                      leave.attachmentUrl!.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: () =>
                          launchUrl(Uri.parse(leave.attachmentUrl!)),
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: const Text('Open Supporting Document'),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (leave.isPending) ...[
                        OutlinedButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            _showApplySheet(context, editLeave: leave);
                          },
                          icon: const Icon(Icons.edit_outlined, size: 15),
                          label: const Text('Edit'),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            _confirmCancelOrDelete(context, leave, true);
                          },
                          icon: const Icon(Icons.cancel_outlined, size: 15),
                          label: const Text('Cancel Leave'),
                          style: ElevatedButton.styleFrom(
                              backgroundColor: StudentColors.error,
                              foregroundColor: Colors.white),
                        ),
                      ] else if (leave.isRejected || leave.isCancelled)
                        ElevatedButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            _confirmCancelOrDelete(context, leave, false);
                          },
                          icon: const Icon(Icons.delete_outline, size: 15),
                          label: const Text('Delete Record'),
                          style: ElevatedButton.styleFrom(
                              backgroundColor: StudentColors.error,
                              foregroundColor: Colors.white),
                        )
                      else
                        ElevatedButton(
                          onPressed: () => Navigator.pop(ctx),
                          style: ElevatedButton.styleFrom(
                              backgroundColor: primary,
                              foregroundColor: Colors.white),
                          child: const Text('Close'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _detailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          Text(value,
              style:
                  const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }

  void _confirmCancelOrDelete(
      BuildContext context, LeaveApplication leave, bool isPending) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          isPending ? 'Cancel Leave Application?' : 'Delete Leave Record?',
          style: const TextStyle(
              fontFamily: AppFonts.heading, fontWeight: FontWeight.w800),
        ),
        content: Text(
          isPending
              ? 'Are you sure you want to cancel this pending leave application? Any reserved quota days will be released.'
              : 'This will permanently delete this past leave record.',
          style: const TextStyle(fontSize: 13, color: Color(0xFF64748B)),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Keep')),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              final ok = await ref
                  .read(leaveProvider.notifier)
                  .cancelOrDeleteLeave(leave.id);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text(ok
                      ? (isPending
                          ? 'Leave cancelled successfully'
                          : 'Record deleted')
                      : (ref.read(leaveProvider).error ?? 'Operation failed')),
                  backgroundColor:
                      ok ? StudentColors.success : StudentColors.error,
                ));
              }
            },
            style: ElevatedButton.styleFrom(
                backgroundColor: StudentColors.error,
                foregroundColor: Colors.white),
            child: Text(isPending ? 'Cancel Leave' : 'Delete'),
          ),
        ],
      ),
    );
  }

  void _showApplySheet(BuildContext context,
      {LeaveApplication? editLeave}) async {
    final primary = Theme.of(context).colorScheme.primary;
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ApplyLeaveSheet(
        primary: primary,
        editLeave: editLeave,
      ),
    );
    if (result == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(editLeave != null
            ? 'Leave application updated successfully!'
            : 'Leave application submitted for approval!'),
        backgroundColor: StudentColors.success,
      ));
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// APPLY / EDIT LEAVE SHEET
// ─────────────────────────────────────────────────────────────────────────────
class _ApplyLeaveSheet extends ConsumerStatefulWidget {
  final Color primary;
  final LeaveApplication? editLeave;

  const _ApplyLeaveSheet({required this.primary, this.editLeave});

  @override
  ConsumerState<_ApplyLeaveSheet> createState() => _ApplyLeaveSheetState();
}

class _ApplyLeaveSheetState extends ConsumerState<_ApplyLeaveSheet> {
  final _formKey = GlobalKey<FormState>();
  late String _selectedType;
  DateTime? _startDate;
  DateTime? _endDate;
  String _halfDayType = 'FULL_DAY';
  final _reasonCtrl = TextEditingController();
  final _contactCtrl = TextEditingController();
  String? _attachmentUrl;
  String? _attachmentName;
  bool _isUploading = false;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    final e = widget.editLeave;
    final types = ref.read(leaveProvider).leaveTypes;
    _selectedType = e?.leaveType ??
        (types.isNotEmpty ? types.first.name : _fallbackStudentLeaveTypes.first);
    if (e != null) {
      _startDate = DateTime.tryParse(e.startDate);
      _endDate = DateTime.tryParse(e.endDate);
      _halfDayType = e.halfDayType;
      _reasonCtrl.text = e.reason;
      _contactCtrl.text = e.contactNumber ?? '';
      _attachmentUrl = e.attachmentUrl;
      if (_attachmentUrl != null && _attachmentUrl!.isNotEmpty) {
        _attachmentName = _attachmentUrl!.split('/').last.split('?').first;
      }
    }
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    _contactCtrl.dispose();
    super.dispose();
  }

  bool get _isEditing => widget.editLeave != null;

  double get _leaveDays {
    if (_startDate == null || _endDate == null) return 0;
    if (_halfDayType != 'FULL_DAY') return 0.5;
    return (_endDate!.difference(_startDate!).inDays + 1).toDouble();
  }

  Future<void> _pickDate(bool isStart) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final initial = isStart
        ? (_startDate ?? today)
        : (_endDate ?? (_startDate ?? today));
    final first = isStart ? today : (_startDate ?? today);
    final last = today.add(const Duration(days: 180));

    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(first) ? first : initial,
      firstDate: first,
      lastDate: last,
    );
    if (picked != null) {
      setState(() {
        if (isStart) {
          _startDate = picked;
          if (_endDate == null ||
              _endDate!.isBefore(picked) ||
              _halfDayType != 'FULL_DAY') {
            _endDate = picked;
          }
        } else {
          _endDate = picked;
        }
      });
    }
  }

  Future<void> _pickAttachment() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'pdf', 'doc', 'docx'],
        withData: true,
      );
      if (result != null && result.files.isNotEmpty) {
        final f = result.files.first;
        if (f.bytes == null) return;
        setState(() => _isUploading = true);
        final url = await ref
            .read(leaveProvider.notifier)
            .uploadAttachment(f.bytes!, f.name);
        if (mounted) {
          setState(() {
            _isUploading = false;
            if (url != null) {
              _attachmentUrl = url;
              _attachmentName = f.name;
            }
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isUploading = false);
        _showErr('Upload error: $e');
      }
    }
  }

  void _showErr(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: StudentColors.error),
    );
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_startDate == null || _endDate == null) {
      _showErr('Please select both start and end dates.');
      return;
    }
    if (_endDate!.isBefore(_startDate!)) {
      _showErr('End date must be on or after start date.');
      return;
    }

    setState(() => _isSubmitting = true);
    final fmt = DateFormat('yyyy-MM-dd');
    final notifier = ref.read(leaveProvider.notifier);

    bool ok;
    if (_isEditing) {
      ok = await notifier.editLeave(
        leaveId: widget.editLeave!.id,
        leaveType: _selectedType,
        startDate: fmt.format(_startDate!),
        endDate: fmt.format(_endDate!),
        reason: _reasonCtrl.text.trim(),
        halfDayType: _halfDayType,
        contactNumber: _contactCtrl.text.trim().isNotEmpty
            ? _contactCtrl.text.trim()
            : null,
        attachmentUrl: _attachmentUrl ?? '',
      );
    } else {
      ok = await notifier.submitLeave(
        leaveType: _selectedType,
        startDate: fmt.format(_startDate!),
        endDate: fmt.format(_endDate!),
        reason: _reasonCtrl.text.trim(),
        halfDayType: _halfDayType,
        contactNumber: _contactCtrl.text.trim().isNotEmpty
            ? _contactCtrl.text.trim()
            : null,
        attachmentUrl: _attachmentUrl,
      );
    }

    if (!mounted) return;
    setState(() => _isSubmitting = false);
    if (ok) {
      Navigator.pop(context, true);
    } else {
      _showErr(ref.read(leaveProvider).error ?? 'Submission failed');
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(leaveProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottom = MediaQuery.of(context).viewInsets.bottom;

    final typeOptions = state.leaveTypes.isNotEmpty
        ? state.leaveTypes.map((t) => t.name).toList()
        : _fallbackStudentLeaveTypes;
    if (!typeOptions.contains(_selectedType)) {
      _selectedType = typeOptions.first;
    }

    final matchedBalance = state.balances
        .where((b) =>
            b.leaveTypeName.toLowerCase() == _selectedType.toLowerCase())
        .toList();
    final selectedBal =
        matchedBalance.isNotEmpty ? matchedBalance.first : null;

    return Center(
      child: Container(
        constraints: BoxConstraints(
          maxWidth: 560,
          maxHeight: MediaQuery.of(context).size.height * 0.9,
        ),
        margin: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: isDark ? StudentColors.darkSurface : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(22, 16, 22, 22 + bottom),
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Text(
                      _isEditing
                          ? 'Edit Leave Application'
                          : 'Apply for Leave',
                      style: const TextStyle(
                        fontFamily: AppFonts.heading,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close, size: 18),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Leave Type + Half Day
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Leave Type *',
                              style: TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 6),
                          AppSearchableDropdownFormField<String>.fromMenuItems(
                            initialValue: _selectedType,
                            isExpanded: true,
                            decoration: InputDecoration(
                              border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10)),
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 10),
                            ),
                            items: typeOptions
                                .map((t) => DropdownMenuItem(
                                      value: t,
                                      child: Row(
                                        children: [
                                          Text(_leaveEmoji(t),
                                              style: const TextStyle(
                                                  fontSize: 15)),
                                          const SizedBox(width: 8),
                                          Flexible(
                                              child: Text(t,
                                                  overflow:
                                                      TextOverflow.ellipsis)),
                                        ],
                                      ),
                                    ))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setState(() => _selectedType = v);
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Duration Mode',
                              style: TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 6),
                          AppSearchableDropdownFormField<String>.fromMenuItems(
                            initialValue: _halfDayType,
                            isExpanded: true,
                            decoration: InputDecoration(
                              border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10)),
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 10),
                            ),
                            items: const [
                              DropdownMenuItem(
                                  value: 'FULL_DAY', child: Text('Full Day')),
                              DropdownMenuItem(
                                  value: 'FIRST_HALF',
                                  child: Text('First Half')),
                              DropdownMenuItem(
                                  value: 'SECOND_HALF',
                                  child: Text('Second Half')),
                            ],
                            onChanged: (v) {
                              setState(() {
                                _halfDayType = v ?? 'FULL_DAY';
                                if (_halfDayType != 'FULL_DAY' &&
                                    _startDate != null) {
                                  _endDate = _startDate;
                                }
                              });
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                // Balance indicator for selected type
                if (selectedBal != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: selectedBal.color.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: selectedBal.color.withValues(alpha: 0.25)),
                    ),
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          '${selectedBal.leaveTypeName} Balance:',
                          style: const TextStyle(
                              fontSize: 11.5, fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '${_fmtNum(selectedBal.availableDays)} / ${_fmtNum(selectedBal.allocatedDays)} days left (Used: ${_fmtNum(selectedBal.usedDays)}, Pending: ${_fmtNum(selectedBal.pendingDays)})',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: selectedBal.color,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 14),

                // Dates
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () => _pickDate(true),
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: 'From Date *',
                            prefixIcon: const Icon(
                                Icons.calendar_month_rounded,
                                size: 17),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10)),
                          ),
                          child: Text(
                            _startDate != null
                                ? DateFormat('dd MMM yyyy').format(_startDate!)
                                : 'Select Date',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: InkWell(
                        onTap: _halfDayType != 'FULL_DAY'
                            ? null
                            : () => _pickDate(false),
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: 'To Date *',
                            prefixIcon: const Icon(
                                Icons.calendar_month_rounded,
                                size: 17),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10)),
                          ),
                          child: Text(
                            _endDate != null
                                ? DateFormat('dd MMM yyyy').format(_endDate!)
                                : 'Select Date',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),

                if (_leaveDays > 0) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: widget.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '📅 ${_fmtNum(_leaveDays)} ${_leaveDays == 1 ? "day" : "days"} selected (holidays excluded automatically on submit)',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: widget.primary,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),

                // Reason
                TextFormField(
                  controller: _reasonCtrl,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: 'Reason for Leave *',
                    hintText: 'Explain the reason for your leave...',
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) {
                      return 'Please provide a reason';
                    }
                    if (v.trim().length < 5) {
                      return 'Reason should be at least 5 characters';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),

                // Contact & Document
                LayoutBuilder(
                  builder: (context, constraints) {
                    final contactField = TextFormField(
                      controller: _contactCtrl,
                      decoration: InputDecoration(
                        labelText: 'Parent / Emergency Contact',
                        prefixIcon:
                            const Icon(Icons.phone_outlined, size: 17),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                    );
                    final proofButton = ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 180),
                      child: OutlinedButton.icon(
                        onPressed: _isUploading ? null : _pickAttachment,
                        icon: Icon(
                          _attachmentUrl != null
                              ? Icons.check_circle
                              : Icons.attach_file_rounded,
                          size: 16,
                          color: _attachmentUrl != null
                              ? StudentColors.success
                              : null,
                        ),
                        label: Text(
                          _isUploading
                              ? 'Uploading...'
                              : (_attachmentName ?? 'Attach Proof'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    );
                    if (constraints.maxWidth < 380) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          contactField,
                          const SizedBox(height: 10),
                          proofButton,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: contactField),
                        const SizedBox(width: 12),
                        proofButton,
                      ],
                    );
                  },
                ),
                const SizedBox(height: 20),

                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: _isSubmitting ? null : _submit,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: widget.primary,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    child: _isSubmitting
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white),
                          )
                        : Text(
                            _isEditing
                                ? 'Update Application'
                                : 'Submit Leave Application',
                            style: const TextStyle(
                              fontFamily: AppFonts.heading,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                            ),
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

// ─────────────────────────────────────────────────────────────────────────────
// SMALL REUSABLE UI WIDGETS
// ─────────────────────────────────────────────────────────────────────────────

class _HeaderGlassIconBtn extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _HeaderGlassIconBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
          ),
          child: Icon(icon, color: Colors.white, size: 18),
        ),
      ),
    );
  }
}

class _KpiCard extends StatelessWidget {
  final String title;
  final String value;
  final String unit;
  final String subtitle;
  final IconData icon;
  final Color color;
  final double? progress;
  final bool isDark;

  const _KpiCard({
    required this.title,
    required this.value,
    required this.unit,
    required this.subtitle,
    required this.icon,
    required this.color,
    this.progress,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? StudentColors.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: isDark ? StudentColors.darkBorder : StudentColors.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: color, size: 18),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color:
                        isDark ? StudentColors.darkText2 : StudentColors.text2,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                style: TextStyle(
                  fontFamily: AppFonts.heading,
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                  color: isDark ? Colors.white : StudentColors.text,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                unit,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (progress != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 4,
                backgroundColor: isDark
                    ? const Color(0xFF334155)
                    : const Color(0xFFE2E8F0),
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            ),
            const SizedBox(height: 4),
          ],
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: isDark ? StudentColors.darkText3 : StudentColors.text3,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final String status;

  const _StatusBadge({required this.status});

  @override
  Widget build(BuildContext context) {
    Color fg;
    Color bg;
    String label;
    switch (status.toLowerCase()) {
      case 'approved':
        fg = StudentColors.success;
        bg = StudentColors.successBg;
        label = 'Approved';
        break;
      case 'rejected':
        fg = StudentColors.error;
        bg = StudentColors.errorBg;
        label = 'Rejected';
        break;
      case 'cancelled':
        fg = const Color(0xFF64748B);
        bg = const Color(0xFFF1F5F9);
        label = 'Cancelled';
        break;
      case 'pending':
      default:
        fg = const Color(0xFFD97706);
        bg = StudentColors.warningBg;
        label = 'Pending';
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: fg.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: fg, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
                fontSize: 11, fontWeight: FontWeight.w800, color: fg),
          ),
        ],
      ),
    );
  }
}

String _fmtDate(String iso) {
  try {
    final d = DateTime.parse(iso);
    return DateFormat('dd MMM yyyy').format(d);
  } catch (_) {
    return iso;
  }
}

String _fmtNum(double v) =>
    v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(1);
