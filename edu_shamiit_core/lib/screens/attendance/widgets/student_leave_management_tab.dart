import 'dart:math' as math;
import 'dart:ui';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:edu_shamiit_core/theme/app_scroll_behavior.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../config/app_config.dart';
import '../../../../constants/app_fonts.dart';
import '../models/attendance_models.dart';
import '../providers/attendance_provider.dart';
import 'leave_dialogs.dart';
import '../../../../utils/date_formatter.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
class StudentLeaveManagementTab extends ConsumerStatefulWidget {
  const StudentLeaveManagementTab({super.key});

  @override
  ConsumerState<StudentLeaveManagementTab> createState() =>
      _StudentLeaveManagementTabState();
}

class _StudentLeaveManagementTabState
    extends ConsumerState<StudentLeaveManagementTab> {
  final _searchCtrl = TextEditingController();
  final _requestsScrollCtrl = ScrollController();
  final _balancesScrollCtrl = ScrollController();

  String _classFilter = 'ALL';
  String _sectionFilter = 'ALL';
  String _status = 'ALL';
  String _leaveType = 'ALL';
  DateTime? _fromDate;
  DateTime? _toDate;
  bool _balanceViewAsCards = false;
  bool _isSwitchingSubTab = false;
  final Set<String> _selectedRequestIds = <String>{};
  bool _selectAllAcrossPages = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final notifier = ref.read(attendanceProvider.notifier);
      await Future.wait([
        notifier.fetchStudentLeaveDashboard(),
        notifier.fetchLeaveTypes(),
        notifier.fetchLeaveHolidays(),
      ]);
      if (mounted) {
        notifier.fetchStudentLeaveBalances(background: true);
      }
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _requestsScrollCtrl.dispose();
    _balancesScrollCtrl.dispose();
    super.dispose();
  }

  void _applyFilters() {
    ref.read(attendanceProvider.notifier).setStudentLeaveFilters(
          classFilter: _classFilter,
          sectionFilter: _sectionFilter,
          status: _status,
          leaveType: _leaveType,
          search: _searchCtrl.text.trim(),
          fromDate: _fromDate,
          toDate: _toDate,
          clearDates: _fromDate == null && _toDate == null,
        );
  }

  void _resetFilters() {
    setState(() {
      _searchCtrl.clear();
      _classFilter = 'ALL';
      _sectionFilter = 'ALL';
      _status = 'ALL';
      _leaveType = 'ALL';
      _fromDate = null;
      _toDate = null;
      _selectedRequestIds.clear();
      _selectAllAcrossPages = false;
    });
    ref.read(attendanceProvider.notifier).resetStudentLeaveFilters();
  }

  List<LeaveTypeModel> _studentLeaveTypes(AttendanceState state) {
    return state.leaveTypes.where((t) {
      if (!t.isActive) return false;
      if (t.applicableRoles.isEmpty) return true;
      final lower = t.applicableRoles.map((r) => r.toLowerCase()).toList();
      return lower.contains('all') || lower.contains('student');
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(attendanceProvider);
    final notifier = ref.read(attendanceProvider.notifier);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dash = state.studentLeaveDashboard;
    final kpi = dash.kpi;
    final isWide = MediaQuery.of(context).size.width >= 1150;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildKpiMetricsRow(kpi, isDark),
          const SizedBox(height: 16),
          _buildFilterBar(state, isDark),
          const SizedBox(height: 18),
          if (isWide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 72,
                  child: _buildLeftPane(state, notifier, isDark),
                ),
                const SizedBox(width: 20),
                Expanded(
                  flex: 28,
                  child: _buildRightSidebar(state, notifier, isDark),
                ),
              ],
            )
          else ...[
            _buildLeftPane(state, notifier, isDark),
            const SizedBox(height: 24),
            _buildRightSidebar(state, notifier, isDark),
          ],
          const SizedBox(height: 36),
        ],
      ),
    );
  }

  // ==========================================================================
  // 1. KPI METRICS ROW (5 Student Leave Cards)
  // ==========================================================================
  Widget _buildKpiMetricsRow(StudentLeaveKpiModel kpi, bool isDark) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        int crossAxisCount = 5;
        if (totalWidth < 700) {
          crossAxisCount = 2;
        } else if (totalWidth < 1050) {
          crossAxisCount = 3;
        }

        final primary = Theme.of(context).colorScheme.primary;
        final cards = [
          _buildKpiCard(
            title: 'Student Leave Requests',
            value: '${kpi.totalRequests}',
            subtitle: 'All Student Applications',
            icon: Icons.school_outlined,
            iconColor: primary,
            bgColor: primary.withValues(alpha: 0.1),
            isDark: isDark,
          ),
          _buildKpiCard(
            title: 'Approved Leaves',
            value: '${kpi.approvedLeaves}',
            subtitle: '${kpi.approvedPercentage.toStringAsFixed(1)}% of Total',
            icon: Icons.check_circle_outline_rounded,
            iconColor: const Color(0xFF10B981),
            bgColor: const Color(0xFF10B981).withValues(alpha: 0.1),
            isDark: isDark,
          ),
          _buildKpiCard(
            title: 'Pending Review',
            value: '${kpi.pendingRequests}',
            subtitle: '${kpi.pendingPercentage.toStringAsFixed(1)}% awaiting action',
            icon: Icons.hourglass_top_rounded,
            iconColor: const Color(0xFFF59E0B),
            bgColor: const Color(0xFFF59E0B).withValues(alpha: 0.1),
            isDark: isDark,
          ),
          _buildKpiCard(
            title: 'Rejected Leaves',
            value: '${kpi.rejectedLeaves}',
            subtitle: '${kpi.rejectedPercentage.toStringAsFixed(1)}% of Total',
            icon: Icons.cancel_outlined,
            iconColor: const Color(0xFFEF4444),
            bgColor: const Color(0xFFEF4444).withValues(alpha: 0.1),
            isDark: isDark,
          ),
          _buildKpiCard(
            title: 'On Leave Today',
            value: '${kpi.onLeaveToday}',
            subtitle: '${kpi.cancelledLeaves} Cancelled',
            icon: Icons.event_available_rounded,
            iconColor: const Color(0xFF06B6D4),
            bgColor: const Color(0xFF06B6D4).withValues(alpha: 0.1),
            isDark: isDark,
          ),
        ];

        if (crossAxisCount == 5) {
          return Row(
            children: cards
                .map((c) => Expanded(
                    child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: c)))
                .toList(),
          );
        }

        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: cards.map((c) {
            final w =
                (totalWidth - ((crossAxisCount - 1) * 10)) / crossAxisCount;
            return SizedBox(width: w, child: c);
          }).toList(),
        );
      },
    );
  }

  Widget _buildKpiCard({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color iconColor,
    required Color bgColor,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: 0.02),
              blurRadius: 4,
              offset: const Offset(0, 1)),
        ],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: iconColor, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 19,
                    fontFamily: AppFonts.heading,
                    fontWeight: FontWeight.w800,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: iconColor,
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
  // 2. FILTER BAR (Class, Section, Status, Leave Type, Dates, Search)
  // ==========================================================================
  Widget _buildFilterBar(AttendanceState state, bool isDark) {
    final dash = state.studentLeaveDashboard;
    final classes = dash.availableClasses;
    final sections = dash.availableSections.where((s) {
      if (_classFilter == 'ALL') return true;
      return s.parentId == _classFilter;
    }).toList();

    final leaveTypes = _studentLeaveTypes(state)
        .map((t) => t.name)
        .where((n) => n.isNotEmpty)
        .toSet()
        .toList()
      ..sort();

    final bool hasActiveFilters = _searchCtrl.text.isNotEmpty ||
        _classFilter != 'ALL' ||
        _sectionFilter != 'ALL' ||
        _status != 'ALL' ||
        _leaveType != 'ALL' ||
        _fromDate != null ||
        _toDate != null;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.03),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          // Search Input
          SizedBox(
            width: 220,
            height: 36,
            child: TextField(
              controller: _searchCtrl,
              onChanged: (val) {
                setState(() {});
                if (val.isEmpty) _applyFilters();
              },
              onSubmitted: (_) => _applyFilters(),
              style: TextStyle(
                  fontSize: 12,
                  color: isDark ? Colors.white : const Color(0xFF0F172A)),
              decoration: InputDecoration(
                hintText: 'Search student, roll no, ID...',
                hintStyle: TextStyle(
                    fontSize: 12,
                    color: isDark
                        ? const Color(0xFF64748B)
                        : const Color(0xFF94A3B8)),
                prefixIcon: const Icon(Icons.search_rounded,
                    size: 16, color: Color(0xFF64748B)),
                suffixIcon: _searchCtrl.text.isNotEmpty
                    ? InkWell(
                        onTap: () {
                          _searchCtrl.clear();
                          setState(() {});
                          _applyFilters();
                        },
                        borderRadius: BorderRadius.circular(12),
                        child: const Icon(Icons.close_rounded,
                            size: 14, color: Color(0xFF94A3B8)),
                      )
                    : null,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                filled: true,
                fillColor:
                    isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(
                        color: isDark
                            ? const Color(0xFF334155)
                            : const Color(0xFFE2E8F0))),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(
                        color: isDark
                            ? const Color(0xFF334155)
                            : const Color(0xFFE2E8F0))),
                focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide(
                        color: Theme.of(context).colorScheme.primary,
                        width: 1.5)),
              ),
            ),
          ),

          // Class Dropdown
          _buildFilterDropdown(
            value: _classFilter,
            isDark: isDark,
            width: 140,
            items: [
              const DropdownMenuItem(value: 'ALL', child: Text('All Classes')),
              ...classes.map(
                  (c) => DropdownMenuItem(value: c.id, child: Text(c.name))),
            ],
            onChanged: (v) {
              setState(() {
                _classFilter = v ?? 'ALL';
                _sectionFilter = 'ALL';
              });
            },
          ),

          // Section Dropdown
          _buildFilterDropdown(
            value: _sectionFilter,
            isDark: isDark,
            width: 130,
            items: [
              const DropdownMenuItem(value: 'ALL', child: Text('All Sections')),
              ...sections.map(
                  (s) => DropdownMenuItem(value: s.id, child: Text(s.name))),
            ],
            onChanged: (v) => setState(() => _sectionFilter = v ?? 'ALL'),
          ),

          // Status Dropdown
          _buildFilterDropdown(
            value: _status,
            isDark: isDark,
            width: 125,
            items: const [
              DropdownMenuItem(value: 'ALL', child: Text('All Status')),
              DropdownMenuItem(value: 'PENDING', child: Text('Pending')),
              DropdownMenuItem(value: 'APPROVED', child: Text('Approved')),
              DropdownMenuItem(value: 'REJECTED', child: Text('Rejected')),
              DropdownMenuItem(value: 'CANCELLED', child: Text('Cancelled')),
            ],
            onChanged: (v) => setState(() => _status = v ?? 'ALL'),
          ),

          // Leave Type Dropdown
          _buildFilterDropdown(
            value: _leaveType,
            isDark: isDark,
            width: 145,
            items: [
              const DropdownMenuItem(value: 'ALL', child: Text('All Types')),
              ...leaveTypes
                  .map((t) => DropdownMenuItem(value: t, child: Text(t))),
            ],
            onChanged: (v) => setState(() => _leaveType = v ?? 'ALL'),
          ),

          // From Date
          _buildDatePickerPill(
            label: _fromDate != null
                ? DateFormatter.formatDate(_fromDate!)
                : 'From Date',
            isDark: isDark,
            isSelected: _fromDate != null,
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: _fromDate ?? DateTime.now(),
                firstDate: DateTime.now().subtract(const Duration(days: 365)),
                lastDate: DateTime.now().add(const Duration(days: 365)),
              );
              if (picked != null) setState(() => _fromDate = picked);
            },
            onClear: _fromDate != null
                ? () => setState(() => _fromDate = null)
                : null,
          ),

          // To Date
          _buildDatePickerPill(
            label: _toDate != null
                ? DateFormatter.formatDate(_toDate!)
                : 'To Date',
            isDark: isDark,
            isSelected: _toDate != null,
            onTap: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: _toDate ?? (_fromDate ?? DateTime.now()),
                firstDate:
                    _fromDate ?? DateTime.now().subtract(const Duration(days: 365)),
                lastDate: DateTime.now().add(const Duration(days: 365)),
              );
              if (picked != null) setState(() => _toDate = picked);
            },
            onClear:
                _toDate != null ? () => setState(() => _toDate = null) : null,
          ),

          if (hasActiveFilters)
            SizedBox(
              height: 36,
              child: TextButton.icon(
                onPressed: _resetFilters,
                icon: const Icon(Icons.refresh_rounded,
                    size: 14, color: Color(0xFFEF4444)),
                label: const Text(
                  'Reset',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFEF4444)),
                ),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  backgroundColor:
                      const Color(0xFFEF4444).withValues(alpha: 0.08),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ),

          SizedBox(
            height: 36,
            child: ElevatedButton.icon(
              onPressed: _applyFilters,
              icon: const Icon(Icons.filter_list_rounded, size: 15),
              label: const Text('Apply Filters',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              style: ElevatedButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
                elevation: 0,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterDropdown({
    required String value,
    required bool isDark,
    required List<DropdownMenuItem<String>> items,
    required ValueChanged<String?> onChanged,
    double width = 135,
  }) {
    final uniqueItems = <DropdownMenuItem<String>>[];
    final seen = <String>{};
    for (final it in items) {
      final val = it.value?.trim() ?? '';
      if (val.isNotEmpty && !seen.contains(val)) {
        seen.add(val);
        uniqueItems.add(it);
      }
    }

    final trimmedValue = value.trim();
    final effectiveValue = seen.contains(trimmedValue)
        ? trimmedValue
        : (uniqueItems.isNotEmpty ? uniqueItems.first.value : null);

    final isNonDefault = effectiveValue != null && effectiveValue != 'ALL';

    return Container(
      width: width,
      height: 36,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isNonDefault
              ? Theme.of(context).colorScheme.primary
              : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
          width: isNonDefault ? 1.2 : 1.0,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: AppSearchableDropdown<String>.fromMenuItems(
          value: effectiveValue,
          width: width,
          isExpanded: false,
          compact: true,
          isDense: true,
          itemHeight: 32,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
          dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isNonDefault ? FontWeight.w600 : FontWeight.w500,
            color: isDark
                ? (isNonDefault ? Colors.white : const Color(0xFFCBD5E1))
                : (isNonDefault
                    ? const Color(0xFF0F172A)
                    : const Color(0xFF334155)),
          ),
          items: uniqueItems.map((item) {
            final text = item.child is Text
                ? (item.child as Text).data ?? item.value ?? ''
                : item.value ?? '';
            return DropdownMenuItem<String>(
              value: item.value,
              child: Text(
                text,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color:
                      isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155),
                ),
              ),
            );
          }).toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _buildDatePickerPill({
    required String label,
    required bool isDark,
    required VoidCallback onTap,
    bool isSelected = false,
    VoidCallback? onClear,
  }) {
    return Container(
      height: 36,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isSelected
              ? Theme.of(context).colorScheme.primary
              : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
          width: isSelected ? 1.2 : 1.0,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.calendar_today_rounded,
                size: 14,
                color: isSelected
                    ? Theme.of(context).colorScheme.primary
                    : (isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B)),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  color: isSelected
                      ? (isDark ? Colors.white : const Color(0xFF0F172A))
                      : (isDark
                          ? const Color(0xFFCBD5E1)
                          : const Color(0xFF334155)),
                ),
              ),
              if (onClear != null) ...[
                const SizedBox(width: 4),
                InkWell(
                  onTap: onClear,
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.all(2.0),
                    child: Icon(Icons.close_rounded,
                        size: 13,
                        color: isDark ? Colors.white70 : Colors.black54),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ==========================================================================
  // 3. LEFT PANE (Sub-Tabs + Data Views + Pagination)
  // ==========================================================================
  Widget _buildLeftPane(
      AttendanceState state, AttendanceNotifier notifier, bool isDark) {
    final totalRequests = state.studentLeaveDashboard.totalCount;
    final totalBalances = state.studentBalancesTotalCount;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 10,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Student Leave Management',
                      style: TextStyle(
                        fontFamily: AppFonts.heading,
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Tooltip(
                      message:
                          'Review, approve, reject, and track student leave applications across all classes & sections',
                      child: Icon(Icons.info_outline,
                          size: 16,
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B)),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => notifier.exportStudentLeaveRequestsCsv(),
                      icon: const Icon(Icons.file_download_outlined, size: 15),
                      label: const Text('Export CSV',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w700)),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        side: BorderSide(
                            color: isDark
                                ? const Color(0xFF334155)
                                : const Color(0xFFE2E8F0)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => showDialog(
                          context: context,
                          builder: (_) => const LeaveCalendarViewDialog()),
                      icon:
                          const Icon(Icons.calendar_month_outlined, size: 15),
                      label: const Text('Calendar View',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w700)),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        side: BorderSide(
                            color: isDark
                                ? const Color(0xFF334155)
                                : const Color(0xFFE2E8F0)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: _openApplyStudentLeaveDialog,
                      icon: const Icon(Icons.add, size: 15, color: Colors.white),
                      label: const Text('Apply Student Leave',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w700)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                        elevation: 0,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Sub-Tabs
          Container(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                    color: isDark
                        ? const Color(0xFF334155)
                        : const Color(0xFFE2E8F0)),
                bottom: BorderSide(
                    color: isDark
                        ? const Color(0xFF334155)
                        : const Color(0xFFE2E8F0)),
              ),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildSubTabItem('REQUESTS', 'Student Requests ($totalRequests)',
                      state.studentLeaveSubTab, notifier, isDark),
                  _buildSubTabItem(
                      'BALANCES',
                      totalBalances > 0
                          ? 'Student Leave Balances ($totalBalances)'
                          : 'Student Leave Balances',
                      state.studentLeaveSubTab,
                      notifier,
                      isDark),
                  _buildSubTabItem('POLICIES', 'Student Leave Policies',
                      state.studentLeaveSubTab, notifier, isDark),
                ],
              ),
            ),
          ),

          if (state.isStudentLeaveLoading &&
              state.studentLeaveSubTab == 'REQUESTS')
            LinearProgressIndicator(
              backgroundColor: Colors.transparent,
              valueColor: AlwaysStoppedAnimation<Color>(
                  Theme.of(context).colorScheme.primary),
              minHeight: 2.5,
            ),

          if (_isSwitchingSubTab)
            _buildSkeleton(isDark)
          else if (state.studentLeaveSubTab == 'REQUESTS')
            _buildRequestsDataTable(state, notifier, isDark)
          else if (state.studentLeaveSubTab == 'BALANCES')
            _buildStudentBalancesSection(state, notifier, isDark)
          else
            _buildStudentPoliciesView(state, isDark),
        ],
      ),
    );
  }

  Widget _buildSubTabItem(String key, String title, String currentKey,
      AttendanceNotifier notifier, bool isDark) {
    final isSelected = key == currentKey;
    return InkWell(
      onTap: () {
        if (key == currentKey) return;
        setState(() => _isSwitchingSubTab = true);
        notifier.setStudentLeaveSubTab(key);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _isSwitchingSubTab = false);
        });
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
        child: Text(
          title,
          style: TextStyle(
            fontSize: 13,
            fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
            color: isSelected
                ? Theme.of(context).colorScheme.primary
                : (isDark
                    ? const Color(0xFF94A3B8)
                    : const Color(0xFF64748B)),
          ),
        ),
      ),
    );
  }

  Widget _buildSkeleton(bool isDark) {
    final shimmerColor = isDark
        ? const Color(0xFF334155).withValues(alpha: 0.35)
        : const Color(0xFFE2E8F0);
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: List.generate(
          5,
          (_) => Container(
            margin: const EdgeInsets.only(bottom: 12),
            height: 48,
            decoration: BoxDecoration(
                color: shimmerColor, borderRadius: BorderRadius.circular(8)),
          ),
        ),
      ),
    );
  }

  // --------------------------------------------------------------------------
  // A. STUDENT LEAVE REQUESTS DATA TABLE
  // --------------------------------------------------------------------------
  Widget _buildRequestsDataTable(
      AttendanceState state, AttendanceNotifier notifier, bool isDark) {
    final requests = state.studentLeaveRequests;
    final totalCount = state.studentLeaveDashboard.totalCount;

    if (requests.isEmpty && !state.isStudentLeaveLoading) {
      return Container(
        padding: const EdgeInsets.all(48),
        alignment: Alignment.center,
        child: Column(
          children: [
            Icon(Icons.school_outlined,
                size: 48,
                color: isDark ? Colors.white38 : Colors.grey.shade400),
            const SizedBox(height: 12),
            Text(
              'No student leave requests match the selected filters',
              style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : const Color(0xFF0F172A)),
            ),
            const SizedBox(height: 4),
            const Text(
              'Try resetting filters or applying leave on behalf of a student',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
      );
    }

    final startIdx = requests.isEmpty
        ? 0
        : ((state.studentLeavePage - 1) * state.studentLeavePageSize) + 1;
    final endIdx = requests.isEmpty
        ? 0
        : math.min(
            state.studentLeavePage * state.studentLeavePageSize, totalCount);

    return Column(
      children: [
        if (_selectedRequestIds.isNotEmpty || _selectAllAcrossPages)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: _buildBatchActionBar(
              selectedCount: _selectAllAcrossPages
                  ? totalCount
                  : _selectedRequestIds.length,
              totalCount: totalCount,
              isDark: isDark,
              onSelectAll: () => setState(() {
                _selectedRequestIds.addAll(requests.map((r) => r.id));
                _selectAllAcrossPages = true;
              }),
              onClear: () => setState(() {
                _selectedRequestIds.clear();
                _selectAllAcrossPages = false;
              }),
              onApprove: () => _confirmBatchAction('APPROVE', notifier, totalCount),
              onReject: () => _confirmBatchAction('REJECT', notifier, totalCount),
              onCancel: () => _confirmBatchAction('CANCEL', notifier, totalCount),
            ),
          ),

        LayoutBuilder(
          builder: (context, constraints) {
            return ScrollConfiguration(
              behavior: ScrollConfiguration.of(context).copyWith(
                dragDevices: {
                  PointerDeviceKind.touch,
                  PointerDeviceKind.mouse,
                  PointerDeviceKind.trackpad,
                },
              ),
              child: DesktopHorizontalScrollbar(
                controller: _requestsScrollCtrl,
                trackVisibility: true,
                child: SingleChildScrollView(
                  controller: _requestsScrollCtrl,
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: constraints.maxWidth),
                    child: ResizableDataTable(
                      showCheckboxColumn: true,
                      sortColumnIndex: switch (state.studentLeaveSortBy) {
                        'request_code' => 0,
                        'student_name' => 1,
                        'class_name' => 2,
                        'leave_type' => 3,
                        'start_date' => 4,
                        'days_count' => 5,
                        'status' => 6,
                        'reason' => 7,
                        _ => null,
                      },
                      sortAscending: state.studentLeaveSortOrder == 'ASC',
                      onSelectAll: (val) {
                        setState(() {
                          if (val == true) {
                            _selectedRequestIds
                                .addAll(requests.map((req) => req.id));
                          } else {
                            _selectedRequestIds
                                .removeAll(requests.map((req) => req.id));
                            _selectAllAcrossPages = false;
                          }
                        });
                      },
                      horizontalMargin: 12,
                      columnSpacing: 12,
                      headingRowHeight: 44,
                      dataRowMinHeight: 56,
                      dataRowMaxHeight: 62,
                      headingRowColor: WidgetStateProperty.all(isDark
                          ? const Color(0xFF0F172A)
                          : const Color(0xFFF8FAFC)),
                      columns: [
                        DataColumn(
                            onSort: (_, asc) =>
                                notifier.setStudentLeaveSort('request_code', asc),
                            label: const SizedBox(
                                width: 85,
                                child: Text('ID',
                                    style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12)))),
                        DataColumn(
                            onSort: (_, asc) =>
                                notifier.setStudentLeaveSort('student_name', asc),
                            label: const SizedBox(
                                width: 165,
                                child: Text('Student',
                                    style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12)))),
                        DataColumn(
                            onSort: (_, asc) =>
                                notifier.setStudentLeaveSort('class_name', asc),
                            label: const SizedBox(
                                width: 115,
                                child: Text('Class & Sec',
                                    style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12)))),
                        DataColumn(
                            onSort: (_, asc) =>
                                notifier.setStudentLeaveSort('leave_type', asc),
                            label: const SizedBox(
                                width: 110,
                                child: Text('Leave Type',
                                    style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12)))),
                        DataColumn(
                            onSort: (_, asc) =>
                                notifier.setStudentLeaveSort('start_date', asc),
                            label: const SizedBox(
                                width: 135,
                                child: Text('Period',
                                    style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12)))),
                        DataColumn(
                            numeric: true,
                            onSort: (_, asc) =>
                                notifier.setStudentLeaveSort('days_count', asc),
                            label: const SizedBox(
                                width: 48,
                                child: Text('Days',
                                    style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12)))),
                        DataColumn(
                            onSort: (_, asc) =>
                                notifier.setStudentLeaveSort('status', asc),
                            label: const SizedBox(
                                width: 85,
                                child: Text('Status',
                                    style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12)))),
                        DataColumn(
                            onSort: (_, asc) =>
                                notifier.setStudentLeaveSort('reason', asc),
                            label: const SizedBox(
                                width: 130,
                                child: Text('Reason & Proof',
                                    style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12)))),
                        const DataColumn(
                            label: SizedBox(
                                width: 140,
                                child: Text('Actions',
                                    style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12)))),
                      ],
                      rows: requests.map((req) {
                        final isSelected = _selectedRequestIds.contains(req.id);
                        final isPending = req.status.toLowerCase() == 'pending';
                        final isApproved = req.status.toLowerCase() == 'approved';

                        return DataRow(
                          selected: isSelected,
                          onSelectChanged: (val) {
                            setState(() {
                              if (val == true) {
                                _selectedRequestIds.add(req.id);
                              } else {
                                _selectedRequestIds.remove(req.id);
                                _selectAllAcrossPages = false;
                              }
                            });
                          },
                          cells: [
                            // Request ID
                            DataCell(
                              InkWell(
                                onTap: () => _openStudentLeaveDrawer(req),
                                child: SizedBox(
                                  width: 85,
                                  child: Text(
                                    req.requestCode.isNotEmpty
                                        ? req.requestCode
                                        : 'LV-${req.id.substring(0, math.min(4, req.id.length)).toUpperCase()}',
                                    style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                        decoration: TextDecoration.underline),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ),
                            // Student Name + Roll No
                            DataCell(
                              InkWell(
                                onTap: () => _openStudentLeaveDrawer(req),
                                child: SizedBox(
                                  width: 165,
                                  child: Row(
                                    children: [
                                      CircleAvatar(
                                        radius: 14,
                                        backgroundColor: Theme.of(context)
                                            .colorScheme
                                            .primary
                                            .withValues(alpha: 0.14),
                                        backgroundImage:
                                            AppConfig.resolveUrl(req.avatarUrl)
                                                    .isNotEmpty
                                                ? NetworkImage(
                                                    AppConfig.resolveUrl(
                                                        req.avatarUrl))
                                                : null,
                                        child:
                                            AppConfig.resolveUrl(req.avatarUrl)
                                                    .isEmpty
                                            ? Text(
                                                req.studentName.isNotEmpty
                                                    ? req.studentName[0]
                                                        .toUpperCase()
                                                    : 'S',
                                                style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w800,
                                                    color: Theme.of(context)
                                                        .colorScheme
                                                        .primary))
                                            : null,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Text(
                                              req.studentName,
                                              style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w700,
                                                  color: isDark
                                                      ? Colors.white
                                                      : const Color(0xFF0F172A)),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            Text(
                                              req.rollNumber.isNotEmpty
                                                  ? 'Roll #${req.rollNumber}'
                                                  : (req.admissionNumber.isNotEmpty
                                                      ? req.admissionNumber
                                                      : 'Student'),
                                              style: TextStyle(
                                                  fontSize: 10,
                                                  color: isDark
                                                      ? const Color(0xFF94A3B8)
                                                      : const Color(0xFF64748B)),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            // Class & Section
                            DataCell(
                              SizedBox(
                                width: 115,
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: isDark
                                          ? const Color(0xFF0F172A)
                                          : const Color(0xFFF1F5F9),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                          color: isDark
                                              ? const Color(0xFF334155)
                                              : const Color(0xFFE2E8F0)),
                                    ),
                                    child: Text(
                                      req.sectionName != '—' &&
                                              req.sectionName.isNotEmpty
                                          ? '${req.className} • ${req.sectionName}'
                                          : req.className,
                                      style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w700,
                                          color: isDark
                                              ? const Color(0xFFCBD5E1)
                                              : const Color(0xFF334155)),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            // Leave Type
                            DataCell(
                              SizedBox(
                                width: 110,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 7, vertical: 2.5),
                                      decoration: BoxDecoration(
                                        color: req.leaveTypeColor
                                            .withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Text(
                                        req.leaveType,
                                        style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            color: req.leaveTypeColor),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (req.halfDayType != 'FULL_DAY')
                                      Padding(
                                        padding: const EdgeInsets.only(top: 2),
                                        child: Text(
                                          req.halfDayType == 'FIRST_HALF'
                                              ? 'Morning Half'
                                              : 'Afternoon Half',
                                          style: const TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w600,
                                              color: Color(0xFF6366F1)),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            // Period (From -> To)
                            DataCell(
                              SizedBox(
                                width: 135,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      req.startDate == req.endDate
                                          ? DateFormatter.formatDate(req.startDate)
                                          : '${DateFormatter.formatShortDate(req.startDate)} → ${DateFormatter.formatDate(req.endDate)}',
                                      style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Text(
                                      'Applied ${DateFormatter.formatShortDate(req.appliedAt)}',
                                      style: TextStyle(
                                          fontSize: 10,
                                          color: isDark
                                              ? const Color(0xFF94A3B8)
                                              : const Color(0xFF64748B)),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            // Billable Days
                            DataCell(
                              SizedBox(
                                width: 48,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 3),
                                  decoration: BoxDecoration(
                                      color: isDark
                                          ? const Color(0xFF334155)
                                          : const Color(0xFFF1F5F9),
                                      borderRadius: BorderRadius.circular(5)),
                                  child: Text(
                                    req.billableDays % 1 == 0
                                        ? '${req.billableDays.toInt()}d'
                                        : '${req.billableDays}d',
                                    style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800),
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ),
                            ),
                            // Status
                            DataCell(
                              SizedBox(
                                width: 85,
                                child: _buildStatusChip(req.status),
                              ),
                            ),
                            // Reason & Attachment
                            DataCell(
                              SizedBox(
                                width: 130,
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        req.reason,
                                        style: TextStyle(
                                            fontSize: 11,
                                            color: isDark
                                                ? const Color(0xFF94A3B8)
                                                : const Color(0xFF64748B)),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (req.attachmentUrl != null &&
                                        req.attachmentUrl!.isNotEmpty)
                                      Tooltip(
                                        message: 'View Attachment',
                                        child: InkWell(
                                          onTap: () => launchUrl(
                                              Uri.parse(req.attachmentUrl!)),
                                          child: const Padding(
                                            padding: EdgeInsets.only(left: 4),
                                            child: Icon(Icons.attach_file_rounded,
                                                size: 15,
                                                color: Color(0xFF3B82F6)),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            // Actions
                            DataCell(
                              SizedBox(
                                width: 140,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (isPending) ...[
                                      Tooltip(
                                        message: 'Quick Approve',
                                        child: InkWell(
                                          onTap: () => notifier.handleLeaveAction(
                                              req.id, 'APPROVE'),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          child: Container(
                                            padding: const EdgeInsets.all(5),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF10B981)
                                                  .withValues(alpha: 0.14),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: const Icon(
                                                Icons.check_rounded,
                                                size: 14,
                                                color: Color(0xFF10B981)),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Tooltip(
                                        message: 'Quick Reject',
                                        child: InkWell(
                                          onTap: () =>
                                              _promptSingleActionWithRemarks(
                                                  req, 'REJECT', notifier),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          child: Container(
                                            padding: const EdgeInsets.all(5),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFEF4444)
                                                  .withValues(alpha: 0.14),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: const Icon(
                                                Icons.close_rounded,
                                                size: 14,
                                                color: Color(0xFFEF4444)),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                    ],
                                    IconButton(
                                      icon: Icon(Icons.visibility_outlined,
                                          size: 16,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .primary),
                                      tooltip: 'View Details',
                                      padding: EdgeInsets.zero,
                                      visualDensity: VisualDensity.compact,
                                      constraints: const BoxConstraints(
                                          minWidth: 26,
                                          minHeight: 26,
                                          maxWidth: 28),
                                      style: IconButton.styleFrom(
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      onPressed: () =>
                                          _openStudentLeaveDrawer(req),
                                    ),
                                    PopupMenuButton<String>(
                                      icon: const Icon(Icons.more_vert,
                                          size: 16),
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(minWidth: 168, maxWidth: 280),
                                      style: IconButton.styleFrom(
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      onSelected: (val) async {
                                        if (val == 'VIEW') {
                                          _openStudentLeaveDrawer(req);
                                        } else if (val == 'APPROVE') {
                                          await notifier.handleLeaveAction(
                                              req.id, 'APPROVE');
                                        } else if (val == 'REJECT') {
                                          await _promptSingleActionWithRemarks(
                                              req, 'REJECT', notifier);
                                        } else if (val == 'CANCEL') {
                                          await _promptSingleActionWithRemarks(
                                              req, 'CANCEL', notifier);
                                        }
                                      },
                                      itemBuilder: (ctx) => [
                                        const PopupMenuItem(
                                            value: 'VIEW',
                                            child: Text('View Full Details')),
                                        if (isPending) ...[
                                          const PopupMenuItem(
                                              value: 'APPROVE',
                                              child: Text('Approve Leave',
                                                  style: TextStyle(
                                                      color:
                                                          Color(0xFF10B981)))),
                                          const PopupMenuItem(
                                              value: 'REJECT',
                                              child: Text('Reject Leave',
                                                  style: TextStyle(
                                                      color:
                                                          Color(0xFFEF4444)))),
                                          const PopupMenuItem(
                                              value: 'CANCEL',
                                              child: Text('Cancel Leave',
                                                  style: TextStyle(
                                                      color:
                                                          Color(0xFFF59E0B)))),
                                        ],
                                        if (isApproved)
                                          const PopupMenuItem(
                                              value: 'CANCEL',
                                              child: Text('Withdraw / Cancel',
                                                  style: TextStyle(
                                                      color:
                                                          Color(0xFFF59E0B)))),
                                      ],
                                    ),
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
        ),

        // Pagination Footer
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            border: Border(
                top: BorderSide(
                    color: isDark
                        ? const Color(0xFF334155)
                        : const Color(0xFFE2E8F0))),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: [
              Text(
                'Showing $startIdx to $endIdx of $totalCount student requests',
                style: TextStyle(
                    fontSize: 12,
                    color: isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B)),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Rows per page:',
                      style: TextStyle(
                          fontSize: 11.5,
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B))),
                  const SizedBox(width: 6),
                  DropdownButtonHideUnderline(
                    child: AppSearchableDropdown<int>.fromMenuItems(
                      value: const [10, 25, 50, 100]
                              .contains(state.studentLeavePageSize)
                          ? state.studentLeavePageSize
                          : 10,
                      isDense: true,
                      style: TextStyle(
                          fontSize: 12,
                          color:
                              isDark ? Colors.white : const Color(0xFF0F172A)),
                      dropdownColor:
                          isDark ? const Color(0xFF1E293B) : Colors.white,
                      items: const [
                        DropdownMenuItem(value: 10, child: Text('10')),
                        DropdownMenuItem(value: 25, child: Text('25')),
                        DropdownMenuItem(value: 50, child: Text('50')),
                        DropdownMenuItem(value: 100, child: Text('100')),
                      ],
                      onChanged: (v) {
                        if (v != null) notifier.setStudentLeavePageSize(v);
                      },
                    ),
                  ),
                  const SizedBox(width: 16),
                  IconButton(
                    icon: const Icon(Icons.chevron_left, size: 18),
                    onPressed: state.studentLeavePage > 1
                        ? () =>
                            notifier.setStudentLeavePage(state.studentLeavePage - 1)
                        : null,
                  ),
                  ..._buildPageNumbers(
                      state.studentLeavePage,
                      state.studentLeaveDashboard.totalPages,
                      (p) => notifier.setStudentLeavePage(p)),
                  IconButton(
                    icon: const Icon(Icons.chevron_right, size: 18),
                    onPressed: state.studentLeavePage <
                            state.studentLeaveDashboard.totalPages
                        ? () =>
                            notifier.setStudentLeavePage(state.studentLeavePage + 1)
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  // --------------------------------------------------------------------------
  // B. STUDENT LEAVE BALANCES SECTION
  // --------------------------------------------------------------------------
  Widget _buildStudentBalancesSection(
      AttendanceState state, AttendanceNotifier notifier, bool isDark) {
    if (state.isStudentBalancesLoading && state.studentLeaveBalances.isEmpty) {
      return _buildSkeleton(isDark);
    }

    final students = state.studentLeaveBalances;
    final total = state.studentBalancesTotalCount;

    if (students.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(40),
        alignment: Alignment.center,
        child: const Text('No student leave balances found for selected filters',
            style: TextStyle(fontWeight: FontWeight.w600)),
      );
    }

    final startIdx = students.isEmpty
        ? 0
        : ((state.studentBalancesPage - 1) * state.studentBalancesPageSize) + 1;
    final endIdx = students.isEmpty
        ? 0
        : math.min(
            state.studentBalancesPage * state.studentBalancesPageSize, total);

    return Column(
      children: [
        if (state.isStudentBalancesLoading)
          LinearProgressIndicator(
            backgroundColor: Colors.transparent,
            valueColor: AlwaysStoppedAnimation<Color>(
                Theme.of(context).colorScheme.primary),
            minHeight: 2.5,
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Student Quotas & Balances ($total)',
                style:
                    const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              ),
              Row(
                children: [
                  IconButton(
                    icon: Icon(Icons.table_rows_rounded,
                        size: 18,
                        color: !_balanceViewAsCards
                            ? Theme.of(context).colorScheme.primary
                            : Colors.grey),
                    tooltip: 'Table View',
                    onPressed: () =>
                        setState(() => _balanceViewAsCards = false),
                  ),
                  IconButton(
                    icon: Icon(Icons.grid_view_rounded,
                        size: 18,
                        color: _balanceViewAsCards
                            ? Theme.of(context).colorScheme.primary
                            : Colors.grey),
                    tooltip: 'Cards View',
                    onPressed: () =>
                        setState(() => _balanceViewAsCards = true),
                  ),
                ],
              ),
            ],
          ),
        ),

        if (_balanceViewAsCards)
          _buildStudentBalanceCards(students, isDark)
        else
          _buildStudentBalanceTable(students, isDark),

        Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            border: Border(
                top: BorderSide(
                    color: isDark
                        ? const Color(0xFF334155)
                        : const Color(0xFFE2E8F0))),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: [
              Text(
                'Showing $startIdx to $endIdx of $total students',
                style: TextStyle(
                    fontSize: 12,
                    color: isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B)),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Rows per page:',
                      style: TextStyle(
                          fontSize: 11.5,
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B))),
                  const SizedBox(width: 6),
                  DropdownButtonHideUnderline(
                    child: AppSearchableDropdown<int>.fromMenuItems(
                      value: const [10, 25, 50]
                              .contains(state.studentBalancesPageSize)
                          ? state.studentBalancesPageSize
                          : 10,
                      isDense: true,
                      style: TextStyle(
                          fontSize: 12,
                          color:
                              isDark ? Colors.white : const Color(0xFF0F172A)),
                      dropdownColor:
                          isDark ? const Color(0xFF1E293B) : Colors.white,
                      items: const [
                        DropdownMenuItem(value: 10, child: Text('10')),
                        DropdownMenuItem(value: 25, child: Text('25')),
                        DropdownMenuItem(value: 50, child: Text('50')),
                      ],
                      onChanged: (v) {
                        if (v != null) notifier.setStudentBalancesPageSize(v);
                      },
                    ),
                  ),
                  const SizedBox(width: 16),
                  IconButton(
                    icon: const Icon(Icons.chevron_left, size: 18),
                    onPressed: state.studentBalancesPage > 1
                        ? () => notifier
                            .setStudentBalancesPage(state.studentBalancesPage - 1)
                        : null,
                  ),
                  ..._buildPageNumbers(
                      state.studentBalancesPage,
                      state.studentBalancesTotalPages,
                      (p) => notifier.setStudentBalancesPage(p)),
                  IconButton(
                    icon: const Icon(Icons.chevron_right, size: 18),
                    onPressed: state.studentBalancesPage <
                            state.studentBalancesTotalPages
                        ? () => notifier
                            .setStudentBalancesPage(state.studentBalancesPage + 1)
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStudentBalanceCards(
      List<StudentLeaveBalanceModel> students, bool isDark) {
    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      itemCount: students.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final s = students[index];
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: isDark
                    ? const Color(0xFF334155)
                    : const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: Theme.of(context)
                        .colorScheme
                        .primary
                        .withValues(alpha: 0.15),
                    backgroundImage: AppConfig.resolveUrl(s.avatarUrl).isNotEmpty
                        ? NetworkImage(AppConfig.resolveUrl(s.avatarUrl))
                        : null,
                    child: AppConfig.resolveUrl(s.avatarUrl).isEmpty
                        ? Text(
                            s.fullName.isNotEmpty
                                ? s.fullName[0].toUpperCase()
                                : 'S',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: Theme.of(context).colorScheme.primary))
                        : null,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.fullName,
                            style: TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF0F172A))),
                        Text(
                          '${s.className}${s.sectionName != '—' ? ' (${s.sectionName})' : ''} • Roll #${s.rollNumber}',
                          style: TextStyle(
                              fontSize: 11,
                              color: isDark
                                  ? const Color(0xFF94A3B8)
                                  : const Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF10B981).withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Available: ${s.totalAvailable.toStringAsFixed(1)} / ${s.totalAllocated.toStringAsFixed(0)}d',
                      style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF10B981)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: s.balances.map((b) {
                  return Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF1E293B) : Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      border:
                          Border.all(color: b.color.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                                color: b.color, shape: BoxShape.circle)),
                        const SizedBox(width: 6),
                        Text(b.leaveTypeName,
                            style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF0F172A))),
                        const SizedBox(width: 6),
                        Text(
                          '${b.availableDays.toStringAsFixed(1)}/${b.allocatedDays.toStringAsFixed(0)}',
                          style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: b.color),
                        ),
                        const SizedBox(width: 8),
                        InkWell(
                          onTap: () => showDialog(
                              context: context,
                              builder: (_) =>
                                  BalanceAdjustmentDialog(balanceRow: b)),
                          child: Icon(Icons.edit,
                              size: 13,
                              color: isDark
                                  ? const Color(0xFF94A3B8)
                                  : const Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildStudentBalanceTable(
      List<StudentLeaveBalanceModel> students, bool isDark) {
    final flat = students.expand((s) => s.balances.map((b) => (s, b))).toList();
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
          child: DesktopHorizontalScrollbar(
            controller: _balancesScrollCtrl,
            trackVisibility: true,
            child: SingleChildScrollView(
              controller: _balancesScrollCtrl,
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: constraints.maxWidth),
                child: ResizableDataTable(
                  horizontalMargin: 12,
                  columnSpacing: 12,
                  headingRowHeight: 44,
                  dataRowMinHeight: 48,
                  dataRowMaxHeight: 54,
                  sortColumnIndex: switch (ref.watch(attendanceProvider).studentBalanceSortBy) {
                    'full_name' => 0,
                    'class_name' => 1,
                    _ => null,
                  },
                  sortAscending: ref.watch(attendanceProvider).studentBalanceSortOrder == 'ASC',
                  headingRowColor: WidgetStateProperty.all(isDark
                      ? const Color(0xFF0F172A)
                      : const Color(0xFFF8FAFC)),
                  columns: [
                    DataColumn(
                        onSort: (_, asc) => ref
                            .read(attendanceProvider.notifier)
                            .setStudentBalanceSort('full_name', asc),
                        label: const SizedBox(
                            width: 170,
                            child: Text('Student',
                                style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12)))),
                    DataColumn(
                        onSort: (_, asc) => ref
                            .read(attendanceProvider.notifier)
                            .setStudentBalanceSort('class_name', asc),
                        label: const SizedBox(
                            width: 115,
                            child: Text('Class & Sec',
                                style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12)))),
                    const DataColumn(
                        label: SizedBox(
                            width: 120,
                            child: Text('Leave Type',
                                style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12)))),
                    const DataColumn(
                        label: SizedBox(
                            width: 65,
                            child: Text('Quota',
                                style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12)))),
                    const DataColumn(
                        label: SizedBox(
                            width: 60,
                            child: Text('Used',
                                style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12)))),
                    const DataColumn(
                        label: SizedBox(
                            width: 65,
                            child: Text('Pending',
                                style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12)))),
                    const DataColumn(
                        label: SizedBox(
                            width: 75,
                            child: Text('Available',
                                style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12)))),
                    const DataColumn(
                        label: SizedBox(
                            width: 90,
                            child: Text('Actions',
                                style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12)))),
                  ],
                  rows: flat.map((pair) {
                    final s = pair.$1;
                    final b = pair.$2;
                    return DataRow(
                      cells: [
                        DataCell(SizedBox(
                            width: 170,
                            child: Text(
                              '${s.fullName} (#${s.rollNumber})',
                              style: const TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.w700),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ))),
                        DataCell(SizedBox(
                            width: 115,
                            child: Text(
                              s.sectionName != '—'
                                  ? '${s.className} • ${s.sectionName}'
                                  : s.className,
                              style: const TextStyle(fontSize: 11.5),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ))),
                        DataCell(SizedBox(
                            width: 120,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                    color: b.color.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(6)),
                                child: Text(b.leaveTypeName,
                                    style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: b.color),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis),
                              ),
                            ))),
                        DataCell(SizedBox(
                            width: 65,
                            child: Text(b.allocatedDays.toStringAsFixed(0),
                                style: const TextStyle(fontSize: 12)))),
                        DataCell(SizedBox(
                            width: 60,
                            child: Text(b.usedDays.toStringAsFixed(1),
                                style: const TextStyle(
                                    fontSize: 12, color: Color(0xFFEF4444))))),
                        DataCell(SizedBox(
                            width: 65,
                            child: Text(b.pendingDays.toStringAsFixed(1),
                                style: const TextStyle(
                                    fontSize: 12, color: Color(0xFFF59E0B))))),
                        DataCell(SizedBox(
                            width: 75,
                            child: Text(b.availableDays.toStringAsFixed(1),
                                style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF10B981))))),
                        DataCell(SizedBox(
                            width: 90,
                            child: ElevatedButton.icon(
                              onPressed: () => showDialog(
                                  context: context,
                                  builder: (_) =>
                                      BalanceAdjustmentDialog(balanceRow: b)),
                              icon: const Icon(Icons.tune, size: 13),
                              label: const Text('Adjust',
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor:
                                    Theme.of(context).colorScheme.primary,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 5),
                                elevation: 0,
                              ),
                            ))),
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

  // --------------------------------------------------------------------------
  // C. STUDENT LEAVE POLICIES VIEW
  // --------------------------------------------------------------------------
  Widget _buildStudentPoliciesView(AttendanceState state, bool isDark) {
    final types = _studentLeaveTypes(state);
    return Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Student Applicable Leave Policies (${types.length})',
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w800)),
              ElevatedButton.icon(
                onPressed: () => showDialog(
                    context: context, builder: (_) => const LeaveTypeDialog()),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add Student Leave Type',
                    style:
                        TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF8B5CF6),
                    foregroundColor: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 16,
            runSpacing: 16,
            children: types.map((t) {
              return Container(
                width: 270,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF0F172A)
                      : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: t.color.withValues(alpha: 0.3)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(t.name,
                              style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 13.5,
                                  color: t.color),
                              overflow: TextOverflow.ellipsis),
                        ),
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: 16),
                          onPressed: () => showDialog(
                              context: context,
                              builder: (_) => LeaveTypeDialog(initialData: t)),
                        ),
                      ],
                    ),
                    Text('Code: ${t.code} • ${t.category}',
                        style: TextStyle(
                            fontSize: 11.5,
                            color: isDark ? Colors.white60 : Colors.black54)),
                    const SizedBox(height: 8),
                    _policyRow('Annual Quota', '${t.annualEntitlement} Days'),
                    _policyRow(
                        'Doc Required',
                        t.docRequired
                            ? 'After ${t.docRequiredAfterDays} Days'
                            : 'Optional'),
                    _policyRow(
                        'Half-Day Allowed', t.allowHalfDay ? 'Yes' : 'No'),
                  ],
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _policyRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: const TextStyle(fontSize: 11.5, color: Colors.grey)),
          Text(value,
              style:
                  const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }

  // ==========================================================================
  // 4. RIGHT SIDEBAR (Donut + Class Breakdown + Students On Leave + Shortcuts)
  // ==========================================================================
  Widget _buildRightSidebar(
      AttendanceState state, AttendanceNotifier notifier, bool isDark) {
    final dash = state.studentLeaveDashboard;
    final kpi = dash.kpi;
    final classes = dash.classBreakdown;
    final upcoming = dash.upcomingLeaves;

    return Column(
      children: [
        // Card 1: Leave Status Distribution
        _buildSidebarCard(
          title: 'Student Leave Statistics',
          tooltip: 'Distribution of student leave applications by status',
          isDark: isDark,
          child: Column(
            children: [
              Center(
                child: SizedBox(
                  width: 140,
                  height: 140,
                  child: CustomPaint(
                    painter: _StudentDonutChartPainter(
                      approved: kpi.approvedLeaves.toDouble(),
                      pending: kpi.pendingRequests.toDouble(),
                      rejected: kpi.rejectedLeaves.toDouble(),
                      cancelled: kpi.cancelledLeaves.toDouble(),
                      isDark: isDark,
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${kpi.totalRequests}',
                            style: TextStyle(
                              fontSize: 22,
                              fontFamily: AppFonts.heading,
                              fontWeight: FontWeight.w900,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF0F172A),
                            ),
                          ),
                          Text(
                            'Total',
                            style: TextStyle(
                              fontSize: 11,
                              color: isDark
                                  ? const Color(0xFF94A3B8)
                                  : const Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              _legendRow('Approved', kpi.approvedLeaves, kpi.approvedPercentage,
                  const Color(0xFF10B981), isDark),
              _legendRow('Pending', kpi.pendingRequests, kpi.pendingPercentage,
                  const Color(0xFFF59E0B), isDark),
              _legendRow('Rejected', kpi.rejectedLeaves, kpi.rejectedPercentage,
                  const Color(0xFFEF4444), isDark),
              _legendRow('Cancelled', kpi.cancelledLeaves,
                  kpi.cancelledPercentage, const Color(0xFF06B6D4), isDark),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Card 2: Class-wise Leave Breakdown
        _buildSidebarCard(
          title: 'Class-wise Leave Volume',
          tooltip: 'Click a class to filter requests',
          isDark: isDark,
          child: classes.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(12),
                  child: Center(
                      child: Text('No class data yet',
                          style: TextStyle(fontSize: 12, color: Colors.grey))),
                )
              : Column(
                  children: classes.map((c) {
                    final maxTotal = classes.first.totalRequests > 0
                        ? classes.first.totalRequests
                        : 1;
                    final pct = (c.totalRequests / maxTotal).clamp(0.0, 1.0);
                    return InkWell(
                      onTap: () {
                        setState(() {
                          _classFilter = c.className;
                          _sectionFilter = 'ALL';
                        });
                        notifier.setStudentLeaveFilters(
                          classFilter: c.className,
                          sectionFilter: 'ALL',
                        );
                      },
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(c.className,
                                    style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: isDark
                                            ? Colors.white
                                            : const Color(0xFF0F172A))),
                                Row(
                                  children: [
                                    if (c.pendingCount > 0)
                                      Container(
                                        margin: const EdgeInsets.only(right: 6),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 1),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF59E0B)
                                              .withValues(alpha: 0.14),
                                          borderRadius:
                                              BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                            '${c.pendingCount} pending',
                                            style: const TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFFD97706))),
                                      ),
                                    Text('${c.totalRequests}',
                                        style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primary)),
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: pct,
                                minHeight: 5,
                                backgroundColor: isDark
                                    ? const Color(0xFF334155)
                                    : const Color(0xFFE2E8F0),
                                valueColor: AlwaysStoppedAnimation<Color>(
                                    Theme.of(context).colorScheme.primary),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
        ),
        const SizedBox(height: 16),

        // Card 3: Quick Actions
        _buildSidebarCard(
          title: 'Quick Actions',
          tooltip: 'Shortcuts for student leave operations',
          isDark: isDark,
          child: GridView.count(
            crossAxisCount: 2,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            childAspectRatio: 2.1,
            children: [
              _quickTile(
                  'Apply Leave',
                  Icons.add_circle_outline,
                  Theme.of(context).colorScheme.primary,
                  _openApplyStudentLeaveDialog,
                  isDark),
              _quickTile('Pending Queue', Icons.pending_actions_rounded,
                  const Color(0xFFF59E0B), () {
                setState(() => _status = 'PENDING');
                notifier.setStudentLeaveSubTab('REQUESTS');
                notifier.setStudentLeaveFilters(status: 'PENDING');
              }, isDark),
              _quickTile(
                  'Student Quotas',
                  Icons.account_balance_wallet_outlined,
                  const Color(0xFF10B981),
                  () => notifier.setStudentLeaveSubTab('BALANCES'),
                  isDark),
              _quickTile(
                  'Export Report',
                  Icons.download_rounded,
                  const Color(0xFF06B6D4),
                  () => notifier.exportStudentLeaveRequestsCsv(),
                  isDark),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Card 4: Students On Leave Today / Upcoming
        _buildSidebarCard(
          title: 'Active & Upcoming Leaves',
          tooltip: 'Students with approved leaves today or next 30 days',
          isDark: isDark,
          child: upcoming.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(14),
                  child: Center(
                      child: Text('No approved upcoming student leaves',
                          style: TextStyle(fontSize: 12, color: Colors.grey))),
                )
              : Column(
                  children: upcoming.map((u) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 14,
                            backgroundColor: u.color.withValues(alpha: 0.15),
                            backgroundImage:
                                AppConfig.resolveUrl(u.avatarUrl).isNotEmpty
                                    ? NetworkImage(
                                        AppConfig.resolveUrl(u.avatarUrl))
                                    : null,
                            child: AppConfig.resolveUrl(u.avatarUrl).isEmpty
                                ? Text(
                                    u.studentName.isNotEmpty
                                        ? u.studentName[0].toUpperCase()
                                        : 'S',
                                    style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: u.color))
                                : null,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        u.studentName,
                                        style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: isDark
                                                ? Colors.white
                                                : const Color(0xFF0F172A)),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (u.isOnLeaveToday)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 5, vertical: 1),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF06B6D4)
                                              .withValues(alpha: 0.15),
                                          borderRadius:
                                              BorderRadius.circular(4),
                                        ),
                                        child: const Text('TODAY',
                                            style: TextStyle(
                                                fontSize: 9,
                                                fontWeight: FontWeight.w800,
                                                color: Color(0xFF0891B2))),
                                      ),
                                  ],
                                ),
                                Text(
                                  '${u.className} • ${u.leaveType} • ${u.dateRangeFormatted}',
                                  style: TextStyle(
                                      fontSize: 10.5,
                                      color: isDark
                                          ? const Color(0xFF94A3B8)
                                          : const Color(0xFF64748B)),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
      ],
    );
  }

  Widget _buildSidebarCard({
    required String title,
    required String tooltip,
    required Widget child,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                title,
                style: TextStyle(
                  fontFamily: AppFonts.heading,
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(width: 4),
              Tooltip(
                message: tooltip,
                child: Icon(Icons.info_outline,
                    size: 14,
                    color: isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B)),
              ),
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }

  Widget _legendRow(
      String label, int count, double pct, Color color, bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Expanded(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 11.5,
                      color: isDark
                          ? const Color(0xFFCBD5E1)
                          : const Color(0xFF475569)))),
          const SizedBox(width: 8),
          Flexible(
            child: Text('$count (${pct.toStringAsFixed(1)}%)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : const Color(0xFF0F172A))),
          ),
        ],
      ),
    );
  }

  Widget _quickTile(String title, IconData icon, Color color,
      VoidCallback onTap, bool isDark) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
              color:
                  isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12), shape: BoxShape.circle),
              child: Icon(icon, color: color, size: 16),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : const Color(0xFF0F172A)),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusChip(String status) {
    Color bg;
    Color fg;
    switch (status.toUpperCase()) {
      case 'APPROVED':
        bg = const Color(0xFF10B981).withValues(alpha: 0.15);
        fg = const Color(0xFF10B981);
        break;
      case 'PENDING':
        bg = const Color(0xFFF59E0B).withValues(alpha: 0.15);
        fg = const Color(0xFFD97706);
        break;
      case 'REJECTED':
        bg = const Color(0xFFEF4444).withValues(alpha: 0.12);
        fg = const Color(0xFFEF4444);
        break;
      case 'CANCELLED':
        bg = const Color(0xFF06B6D4).withValues(alpha: 0.15);
        fg = const Color(0xFF0891B2);
        break;
      default:
        bg = Colors.grey.withValues(alpha: 0.15);
        fg = Colors.grey;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(
        status.toUpperCase(),
        style:
            TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: fg),
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget _buildBatchActionBar({
    required int selectedCount,
    required int totalCount,
    required bool isDark,
    required VoidCallback onSelectAll,
    required VoidCallback onClear,
    required VoidCallback onApprove,
    required VoidCallback onReject,
    required VoidCallback onCancel,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color: isDark
                ? const Color(0xFF3B82F6).withValues(alpha: 0.3)
                : const Color(0xFFBFDBFE)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 10,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                    color: const Color(0xFF3B82F6),
                    borderRadius: BorderRadius.circular(20)),
                child: Text('$selectedCount selected',
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: Colors.white)),
              ),
              const SizedBox(width: 8),
              TextButton(
                  onPressed: onSelectAll,
                  child: Text('Select All ($totalCount)',
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF3B82F6)))),
              TextButton(
                  onPressed: onClear,
                  child: const Text('Clear', style: TextStyle(fontSize: 12))),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FilledButton.icon(
                onPressed: onApprove,
                icon: const Icon(Icons.check_circle_rounded, size: 15),
                label: Text('Approve ($selectedCount)',
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w700)),
                style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981)),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: onReject,
                icon: const Icon(Icons.cancel_rounded, size: 15),
                label: Text('Reject ($selectedCount)',
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w700)),
                style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFEF4444)),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: onCancel,
                icon: const Icon(Icons.remove_circle_outline, size: 15),
                label: Text('Cancel ($selectedCount)',
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w700)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFF59E0B),
                  side: const BorderSide(color: Color(0xFFF59E0B)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmBatchAction(
      String action, AttendanceNotifier notifier, int totalCount) async {
    final remarksCtrl = TextEditingController();
    final count =
        _selectAllAcrossPages ? totalCount : _selectedRequestIds.length;
    final color = action == 'APPROVE'
        ? const Color(0xFF10B981)
        : (action == 'REJECT'
            ? const Color(0xFFEF4444)
            : const Color(0xFFF59E0B));

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text('Bulk $action ($count student requests)',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                'Are you sure you want to $action $count selected student leave requests? Daily attendance and leave balances will synchronize automatically.'),
            const SizedBox(height: 12),
            TextField(
              controller: remarksCtrl,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: 'Remarks (Optional)',
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Close')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: color),
            onPressed: () async {
              Navigator.of(ctx).pop();
              final ok = await notifier.handleBatchLeaveAction(
                requestIds: _selectedRequestIds.toList(),
                selectAll: _selectAllAcrossPages,
                action: action,
                remarks: remarksCtrl.text.trim().isNotEmpty
                    ? remarksCtrl.text.trim()
                    : null,
                userTypeOverride: 'STUDENT',
                statusOverride: _status,
              );
              if (ok && mounted) {
                setState(() {
                  _selectedRequestIds.clear();
                  _selectAllAcrossPages = false;
                });
              }
            },
            child: Text('Confirm $action'),
          ),
        ],
      ),
    );
  }

  Future<void> _promptSingleActionWithRemarks(StudentLeaveRequestModel req,
      String action, AttendanceNotifier notifier) async {
    final remarksCtrl = TextEditingController();
    final isReject = action == 'REJECT';
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text('${isReject ? 'Reject' : 'Cancel'} ${req.studentName}\'s Leave',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
                'Request ${req.requestCode} (${req.leaveType}, ${req.billableDays}d)'),
            const SizedBox(height: 12),
            TextField(
              controller: remarksCtrl,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: isReject ? 'Rejection Reason' : 'Cancellation Remarks',
                hintText: 'Enter note for student/parent...',
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Back')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: isReject
                    ? const Color(0xFFEF4444)
                    : const Color(0xFFF59E0B)),
            onPressed: () async {
              Navigator.of(ctx).pop();
              await notifier.handleLeaveAction(
                req.id,
                action,
                remarks: remarksCtrl.text.trim().isNotEmpty
                    ? remarksCtrl.text.trim()
                    : null,
              );
            },
            child: Text(isReject ? 'Confirm Reject' : 'Confirm Cancel'),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildPageNumbers(
      int currentPage, int totalPages, ValueChanged<int> onPageSelected) {
    if (totalPages <= 1) {
      return [_buildPageBtn(1, true, () {})];
    }
    final List<Widget> items = [];
    const maxButtons = 5;
    int start = math.max(1, currentPage - 2);
    int end = math.min(totalPages, start + maxButtons - 1);
    if (end - start < maxButtons - 1) {
      start = math.max(1, end - maxButtons + 1);
    }
    if (start > 1) {
      items.add(_buildPageBtn(1, currentPage == 1, () => onPageSelected(1)));
      if (start > 2) {
        items.add(const Padding(
            padding: EdgeInsets.symmetric(horizontal: 2), child: Text('...')));
      }
    }
    for (int p = start; p <= end; p++) {
      items.add(_buildPageBtn(p, currentPage == p, () => onPageSelected(p)));
    }
    if (end < totalPages) {
      if (end < totalPages - 1) {
        items.add(const Padding(
            padding: EdgeInsets.symmetric(horizontal: 2), child: Text('...')));
      }
      items.add(_buildPageBtn(totalPages, currentPage == totalPages,
          () => onPageSelected(totalPages)));
    }
    return items;
  }

  Widget _buildPageBtn(int page, bool isSelected, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: isSelected
              ? Theme.of(context).colorScheme.primary
              : Colors.transparent,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          '$page',
          style: TextStyle(
              fontSize: 12,
              fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
              color: isSelected ? Colors.white : null),
        ),
      ),
    );
  }

  void _openStudentLeaveDrawer(StudentLeaveRequestModel request) {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'StudentLeaveDetails',
      pageBuilder: (ctx, _, __) => Align(
        alignment: Alignment.centerRight,
        child: LeaveDetailDrawer(request: request.toAttendanceLeaveRequest()),
      ),
    );
  }

  void _openApplyStudentLeaveDialog() {
    showDialog(
      context: context,
      builder: (_) => const _ApplyStudentLeaveDialog(),
    );
  }
}

// ============================================================================
// APPLY STUDENT LEAVE DIALOG (With Student Picker + Holidays + Balances)
// ============================================================================
class _ApplyStudentLeaveDialog extends ConsumerStatefulWidget {
  const _ApplyStudentLeaveDialog();

  @override
  ConsumerState<_ApplyStudentLeaveDialog> createState() =>
      _ApplyStudentLeaveDialogState();
}

class _ApplyStudentLeaveDialogState
    extends ConsumerState<_ApplyStudentLeaveDialog> {
  final _formKey = GlobalKey<FormState>();
  String? _selectedStudentId;
  String _leaveType = 'Sick Leave';
  DateTime _startDate = DateTime.now();
  DateTime _endDate = DateTime.now();
  String _halfDayType = 'FULL_DAY';
  final _reasonCtrl = TextEditingController();
  final _contactCtrl = TextEditingController();
  String? _uploadedFileUrl;
  String? _uploadedFileName;
  bool _isUploading = false;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(attendanceProvider.notifier).fetchStudentsForLeavePicker();
    });
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    _contactCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickAndUpload() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png', 'doc', 'docx'],
      withData: true,
    );
    if (result != null && result.files.isNotEmpty) {
      final f = result.files.first;
      if (f.bytes == null) return;
      setState(() {
        _isUploading = true;
        _uploadedFileName = f.name;
      });
      final res = await ref
          .read(attendanceProvider.notifier)
          .uploadLeaveDocument(f.bytes!, f.name);
      if (mounted) {
        setState(() {
          _isUploading = false;
          if (res['success'] == true && res['data'] != null) {
            _uploadedFileUrl = res['data']['file_url']?.toString();
          }
        });
      }
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedStudentId == null || _selectedStudentId!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Please select a student'),
            backgroundColor: Color(0xFFEF4444)),
      );
      return;
    }
    setState(() => _isSubmitting = true);
    final ok = await ref.read(attendanceProvider.notifier).applyLeave(
          applicantId: _selectedStudentId,
          leaveType: _leaveType,
          startDate: DateFormat('yyyy-MM-dd').format(_startDate),
          endDate: DateFormat('yyyy-MM-dd').format(_endDate),
          reason: _reasonCtrl.text.trim(),
          halfDayType: _halfDayType,
          contactNumber: _contactCtrl.text.trim().isNotEmpty
              ? _contactCtrl.text.trim()
              : null,
          attachmentUrl: _uploadedFileUrl,
        );
    if (mounted) {
      setState(() => _isSubmitting = false);
      if (ok) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(attendanceProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final students = state.studentPickerList;
    final studentTypes = state.leaveTypes
        .where((t) {
          if (!t.isActive) return false;
          if (t.applicableRoles.isEmpty) return true;
          final r = t.applicableRoles.map((e) => e.toLowerCase()).toList();
          return r.contains('all') || r.contains('student');
        })
        .map((t) => t.name)
        .toList();
    if (studentTypes.isEmpty) {
      studentTypes.addAll([
        'Sick Leave',
        'Casual Leave',
        'Family Event',
        'Urgent Work',
        'Sports Competition',
        'Others',
      ]);
    }
    if (!studentTypes.contains(_leaveType)) {
      _leaveType = studentTypes.first;
    }

    final totalDays =
        _halfDayType != 'FULL_DAY' ? 0.5 : (_endDate.difference(_startDate).inDays + 1).toDouble();

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: 0.12),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(Icons.school_outlined,
                            color: Theme.of(context).colorScheme.primary,
                            size: 20),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Apply Student Leave',
                                style: TextStyle(
                                    fontFamily: AppFonts.heading,
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800)),
                            Text(
                                'Submit leave on behalf of a student with auto-sync',
                                style: TextStyle(
                                    fontSize: 11.5, color: Colors.grey)),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ],
                  ),
                  const Divider(height: 20),
                  const Text('Select Student *',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  AppSearchableDropdownFormField<String>.fromMenuItems(
                    initialValue: _selectedStudentId,
                    isExpanded: true,
                    hint: const Text('Choose student...',
                        style: TextStyle(fontSize: 12.5)),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.person_search_outlined,
                          size: 18),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8)),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                    ),
                    items: students
                        .map((s) => DropdownMenuItem<String>(
                              value: s.id,
                              child: Text(
                                '${s.fullName} • ${s.className}${s.sectionName != '—' ? ' (${s.sectionName})' : ''}${s.rollNumber.isNotEmpty ? ' • Roll #${s.rollNumber}' : ''}',
                                style: const TextStyle(fontSize: 12.5),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ))
                        .toList(),
                    onChanged: (v) {
                      setState(() {
                        _selectedStudentId = v;
                        final match = students.where((s) => s.id == v);
                        if (match.isNotEmpty &&
                            match.first.guardianPhone.isNotEmpty &&
                            _contactCtrl.text.isEmpty) {
                          _contactCtrl.text = match.first.guardianPhone;
                        }
                      });
                    },
                    validator: (v) =>
                        (v == null || v.isEmpty) ? 'Student is required' : null,
                  ),
                  const SizedBox(height: 14),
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
                              initialValue: _leaveType,
                              isExpanded: true,
                              decoration: InputDecoration(
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8)),
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                              ),
                              items: studentTypes
                                  .map((t) => DropdownMenuItem(
                                      value: t,
                                      child: Text(t,
                                          style:
                                              const TextStyle(fontSize: 12.5))))
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) setState(() => _leaveType = v);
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
                                    borderRadius: BorderRadius.circular(8)),
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                              ),
                              items: const [
                                DropdownMenuItem(
                                    value: 'FULL_DAY',
                                    child: Text('Full Day',
                                        style: TextStyle(fontSize: 12.5))),
                                DropdownMenuItem(
                                    value: 'FIRST_HALF',
                                    child: Text('First Half (Morning)',
                                        style: TextStyle(fontSize: 12.5))),
                                DropdownMenuItem(
                                    value: 'SECOND_HALF',
                                    child: Text('Second Half (Afternoon)',
                                        style: TextStyle(fontSize: 12.5))),
                              ],
                              onChanged: (v) {
                                setState(() {
                                  _halfDayType = v ?? 'FULL_DAY';
                                  if (_halfDayType != 'FULL_DAY') {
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
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          onTap: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _startDate,
                              firstDate: DateTime.now()
                                  .subtract(const Duration(days: 30)),
                              lastDate:
                                  DateTime.now().add(const Duration(days: 180)),
                            );
                            if (picked != null) {
                              setState(() {
                                _startDate = picked;
                                if (_endDate.isBefore(picked) ||
                                    _halfDayType != 'FULL_DAY') {
                                  _endDate = picked;
                                }
                              });
                            }
                          },
                          child: InputDecorator(
                            decoration: InputDecoration(
                              labelText: 'From Date',
                              prefixIcon: const Icon(
                                  Icons.calendar_today_rounded,
                                  size: 16),
                              border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8)),
                            ),
                            child: Text(
                                DateFormatter.formatDate(_startDate),
                                style: const TextStyle(fontSize: 12.5)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: InkWell(
                          onTap: _halfDayType != 'FULL_DAY'
                              ? null
                              : () async {
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: _endDate.isBefore(_startDate)
                                        ? _startDate
                                        : _endDate,
                                    firstDate: _startDate,
                                    lastDate: DateTime.now()
                                        .add(const Duration(days: 180)),
                                  );
                                  if (picked != null) {
                                    setState(() => _endDate = picked);
                                  }
                                },
                          child: InputDecorator(
                            decoration: InputDecoration(
                              labelText: 'To Date',
                              prefixIcon: const Icon(
                                  Icons.calendar_today_rounded,
                                  size: 16),
                              border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8)),
                            ),
                            child: Text(
                                DateFormatter.formatDate(_endDate),
                                style: const TextStyle(fontSize: 12.5)),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Duration Selected:',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w600)),
                        Text('$totalDays Day(s)',
                            style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                color: Theme.of(context).colorScheme.primary)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: _reasonCtrl,
                    maxLines: 2,
                    validator: (v) => (v == null || v.trim().length < 3)
                        ? 'Enter valid reason (min 3 chars)'
                        : null,
                    decoration: InputDecoration(
                      labelText: 'Reason *',
                      hintText: 'Medical issue, family event, etc.',
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _contactCtrl,
                          decoration: InputDecoration(
                            labelText: 'Guardian Contact',
                            prefixIcon:
                                const Icon(Icons.phone_outlined, size: 16),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      OutlinedButton.icon(
                        onPressed: _isUploading ? null : _pickAndUpload,
                        icon: Icon(
                          _uploadedFileUrl != null
                              ? Icons.check_circle
                              : Icons.cloud_upload_outlined,
                          size: 16,
                          color: _uploadedFileUrl != null
                              ? const Color(0xFF10B981)
                              : null,
                        ),
                        label: Text(
                          _isUploading
                              ? 'Uploading...'
                              : (_uploadedFileName ?? 'Attach Proof'),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                          onPressed: _isSubmitting
                              ? null
                              : () => Navigator.of(context).pop(),
                          child: const Text('Cancel')),
                      const SizedBox(width: 10),
                      ElevatedButton(
                        onPressed: _isSubmitting ? null : _submit,
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                              Theme.of(context).colorScheme.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 11),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8)),
                        ),
                        child: _isSubmitting
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white))
                            : const Text('Submit Student Leave',
                                style: TextStyle(fontWeight: FontWeight.w700)),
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
}

class _StudentDonutChartPainter extends CustomPainter {
  final double approved;
  final double pending;
  final double rejected;
  final double cancelled;
  final bool isDark;

  _StudentDonutChartPainter({
    required this.approved,
    required this.pending,
    required this.rejected,
    required this.cancelled,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    const strokeWidth = 16.0;
    final radius =
        (math.min(size.width, size.height) / 2) - (strokeWidth / 2) - 4;

    final basePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    canvas.drawCircle(center, radius, basePaint);

    final sum = approved + pending + rejected + cancelled;
    if (sum <= 0) return;

    final slices = [
      (approved, const Color(0xFF10B981)),
      (pending, const Color(0xFFF59E0B)),
      (rejected, const Color(0xFFEF4444)),
      (cancelled, const Color(0xFF06B6D4)),
    ];

    double startAngle = -math.pi / 2;
    for (final s in slices) {
      if (s.$1 <= 0) continue;
      final sweep = (s.$1 / sum) * 2 * math.pi;
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.butt
        ..color = s.$2;
      canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius),
          startAngle,
          sweep,
          false,
          p);
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _StudentDonutChartPainter oldDelegate) =>
      oldDelegate.approved != approved ||
      oldDelegate.pending != pending ||
      oldDelegate.rejected != rejected ||
      oldDelegate.cancelled != cancelled ||
      oldDelegate.isDark != isDark;
}
