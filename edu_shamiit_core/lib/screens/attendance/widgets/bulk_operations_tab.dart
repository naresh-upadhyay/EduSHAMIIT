import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:edu_shamiit_core/widgets/bulk_data_transfer_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../constants/app_fonts.dart';
import '../../../../providers/role_provider.dart';
import '../models/attendance_models.dart';
import '../providers/attendance_provider.dart';
import '../../../../utils/date_formatter.dart';

class BulkOperationsTab extends ConsumerStatefulWidget {
  const BulkOperationsTab({super.key});

  @override
  ConsumerState<BulkOperationsTab> createState() => _BulkOperationsTabState();
}

class _BulkOperationsTabState extends ConsumerState<BulkOperationsTab> {
  AttendanceStatus _selectedStudentStatus = AttendanceStatus.present;
  AttendanceStatus _selectedStaffStatus = AttendanceStatus.present;
  String _selectedDepartment = 'ALL';
  final TextEditingController _remarksController = TextEditingController();
  final TextEditingController _staffRemarksController = TextEditingController();

  @override
  void dispose() {
    _remarksController.dispose();
    _staffRemarksController.dispose();
    super.dispose();
  }

  Future<bool> _confirmBulkAction({
    required String title,
    required String message,
    required Color accent,
    required String confirmLabel,
  }) async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Row(
          children: [
            Icon(Icons.bolt_rounded, color: accent, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontFamily: AppFonts.heading,
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                ),
              ),
            ),
          ],
        ),
        content: Text(message, style: const TextStyle(fontSize: 13, height: 1.4)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return res == true;
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(attendanceProvider);
    final notifier = ref.read(attendanceProvider.notifier);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final dateDisplay = DateFormatter.formatDateWithWeekday(state.selectedDate);

    final selectedClass = state.availableClasses.where((c) => c.id == state.selectedClassId).firstOrNull;
    final sections = selectedClass?.sections ?? const [];
    final selectedSectionName = sections
            .where((s) => s.id == state.selectedSectionId)
            .map((s) => s.name)
            .firstOrNull ??
        'All Sections';
    final depts = <String>{'ALL', ...state.staffAvailableDepartments};
    if (!depts.contains(_selectedDepartment)) {
      depts.add(_selectedDepartment);
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top Command Banner & Context Scope Selector
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: isDark
                    ? [const Color(0xFF1E293B), const Color(0xFF0F172A)]
                    : [const Color(0xFFEEF2FF), const Color(0xFFF8FAFC)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isDark ? const Color(0xFF334155) : const Color(0xFFE0E7FF),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.bolt_rounded, color: theme.colorScheme.primary, size: 20),
                            const SizedBox(width: 6),
                            Text(
                              'Bulk Operations Command Center',
                              style: TextStyle(
                                fontFamily: AppFonts.heading,
                                fontWeight: FontWeight.w800,
                                fontSize: 18,
                                color: isDark ? Colors.white : const Color(0xFF0F172A),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Execute institute-isolated class-wide student updates, department staff marking, record locks, and batch imports/exports.',
                          style: TextStyle(
                            color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: theme.colorScheme.primary.withValues(alpha: 0.25)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.verified_user_outlined, size: 14, color: theme.colorScheme.primary),
                          const SizedBox(width: 6),
                          Text(
                            'Institute Isolated • $dateDisplay',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                // Live Class / Section Scope Pickers
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _buildScopeDropdown<String>(
                      label: 'Target Class',
                      isDark: isDark,
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: state.selectedClassId ??
                            (state.availableClasses.isNotEmpty ? state.availableClasses.first.id : null),
                        hint: const Text('Select Class', style: TextStyle(fontSize: 12)),
                        items: state.availableClasses
                            .map((c) => DropdownMenuItem<String>(
                                  value: c.id,
                                  child: Text(c.name, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                ))
                            .toList(),
                        onChanged: (val) {
                          if (val != null) notifier.setClass(val);
                        },
                      ),
                    ),
                    _buildScopeDropdown<String?>(
                      label: 'Target Section',
                      isDark: isDark,
                      child: AppSearchableDropdown<String?>.fromMenuItems(
                        value: state.selectedSectionId,
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('All Sections', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                          ),
                          ...sections.map((s) => DropdownMenuItem<String?>(
                                value: s.id,
                                child: Text(s.name, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                              )),
                        ],
                        onChanged: (val) => notifier.setSection(val),
                      ),
                    ),
                    Container(
                      height: 38,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      alignment: Alignment.centerLeft,
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF0F172A) : Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.groups_outlined, size: 15, color: Color(0xFF10B981)),
                          const SizedBox(width: 6),
                          Text(
                            'Scope: ${selectedClass?.name ?? '—'} ($selectedSectionName) • ${state.totalCount > 0 ? state.totalCount : state.roster.length} Students',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: isDark ? Colors.white : const Color(0xFF0F172A),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Responsive 2-Column Desktop / 1-Column Mobile Grid of Bulk Action Cards
          LayoutBuilder(
            builder: (context, constraints) {
              final twoCols = constraints.maxWidth >= 980;
              final studentStatusCard = _buildStudentBulkStatusCard(state, notifier, selectedClass?.name ?? 'Selected Class', selectedSectionName, isDark, theme);
              final lockCard = _buildLockUnlockCard(state, notifier, selectedClass?.name ?? 'Selected Class', isDark, theme);
              final staffBulkCard = state.isManager
                  ? _buildStaffBulkCard(state, notifier, depts.toList()..sort(), isDark, theme)
                  : null;
              final transferCard = _buildExportAndTransferCard(state, notifier, isDark, theme);

              if (!twoCols) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    studentStatusCard,
                    const SizedBox(height: 16),
                    lockCard,
                    if (staffBulkCard != null) ...[
                      const SizedBox(height: 16),
                      staffBulkCard,
                    ],
                    const SizedBox(height: 16),
                    transferCard,
                  ],
                );
              }

              return Column(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: studentStatusCard),
                      const SizedBox(width: 16),
                      Expanded(child: lockCard),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (staffBulkCard != null) ...[
                        Expanded(child: staffBulkCard),
                        const SizedBox(width: 16),
                      ],
                      Expanded(child: transferCard),
                    ],
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 28),
        ],
      ),
    );
  }

  Widget _buildScopeDropdown<T>({
    required String label,
    required bool isDark,
    required Widget child,
  }) {
    return Container(
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$label: ',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
            ),
          ),
          DropdownButtonHideUnderline(child: child),
        ],
      ),
    );
  }

  Widget _buildStudentBulkStatusCard(
    AttendanceState state,
    AttendanceNotifier notifier,
    String className,
    String sectionName,
    bool isDark,
    ThemeData theme,
  ) {
    return _buildCard(
      icon: Icons.how_to_reg_rounded,
      iconColor: theme.colorScheme.primary,
      iconBgColor: const Color(0xFFEEF2FF),
      title: '1. Class-Wide Student Marking',
      subtitle: 'Apply one attendance status across every active student in $className ($sectionName) for ${state.displayDateString}.',
      isDark: isDark,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              AttendanceStatus.present,
              AttendanceStatus.absent,
              AttendanceStatus.late,
              AttendanceStatus.onLeave,
              AttendanceStatus.halfDay,
            ].map((st) {
              final selected = _selectedStudentStatus == st;
              return ChoiceChip(
                selected: selected,
                onSelected: (_) => setState(() => _selectedStudentStatus = st),
                avatar: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: st.color, shape: BoxShape.circle),
                ),
                label: Text(st.label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                selectedColor: st.color.withValues(alpha: 0.14),
                side: BorderSide(
                  color: selected ? st.color : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _remarksController,
            style: TextStyle(fontSize: 12.5, color: isDark ? Colors.white : const Color(0xFF0F172A)),
            decoration: InputDecoration(
              hintText: 'Audit remark (e.g. Sports Day / Rainy Day / Assembly Event)',
              hintStyle: TextStyle(fontSize: 12, color: isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8)),
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              filled: true,
              fillColor: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.5),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                onPressed: state.isSaving
                    ? null
                    : () async {
                        final ok = await _confirmBulkAction(
                          title: 'Apply ${_selectedStudentStatus.label} to Entire Class?',
                          message:
                              'This will mark every active student in $className ($sectionName) on ${state.displayDateString} as "${_selectedStudentStatus.label}".',
                          accent: _selectedStudentStatus.color,
                          confirmLabel: 'Confirm & Apply',
                        );
                        if (!ok) return;
                        await notifier.executeBulkOperation(
                          operation: 'MARK_STATUS',
                          studentIds: const [],
                          targetStatus: _selectedStudentStatus.apiKey,
                          remarks: _remarksController.text.trim(),
                          reason: _remarksController.text.trim().isNotEmpty
                              ? _remarksController.text.trim()
                              : 'Class-wide bulk marking (${_selectedStudentStatus.label})',
                          entityType: 'STUDENT',
                          applyEntireScope: true,
                        );
                      },
                icon: const Icon(Icons.check_rounded, size: 16),
                label: Text('Mark Class as ${_selectedStudentStatus.label}',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: theme.colorScheme.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  elevation: 0,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLockUnlockCard(
    AttendanceState state,
    AttendanceNotifier notifier,
    String className,
    bool isDark,
    ThemeData theme,
  ) {
    return _buildCard(
      icon: Icons.lock_outline_rounded,
      iconColor: const Color(0xFFF59E0B),
      iconBgColor: const Color(0xFFFFFBEB),
      title: '2. Mass Record Freeze & Unlock',
      subtitle: 'Lock daily attendance for $className (${state.displayDateString}) to prevent edits, or reopen records for authorized corrections.',
      isDark: isDark,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
            ),
            child: Row(
              children: [
                Icon(
                  state.isLockedAllDay ? Icons.lock_rounded : Icons.lock_open_rounded,
                  size: 18,
                  color: state.isLockedAllDay ? const Color(0xFFF59E0B) : const Color(0xFF10B981),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    state.isLockedAllDay
                        ? 'Current status: LOCKED${state.lockedByName != null ? ' by ${state.lockedByName}' : ''}'
                        : 'Current status: Open for teacher & admin updates',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              ElevatedButton.icon(
                onPressed: state.isSaving
                    ? null
                    : () async {
                        final ok = await _confirmBulkAction(
                          title: 'Freeze Attendance Records?',
                          message: 'Locking $className records for ${state.displayDateString} prevents teachers from editing unless allowed in Settings.',
                          accent: const Color(0xFFF59E0B),
                          confirmLabel: 'Lock Class Records',
                        );
                        if (!ok) return;
                        await notifier.executeBulkOperation(
                          operation: 'LOCK',
                          studentIds: const [],
                          reason: 'Admin class lock for ${state.dateString}',
                          entityType: 'STUDENT',
                          applyEntireScope: true,
                        );
                      },
                icon: const Icon(Icons.lock_rounded, size: 15),
                label: const Text('Lock Entire Class',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFF59E0B),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  elevation: 0,
                ),
              ),
              OutlinedButton.icon(
                onPressed: state.isSaving
                    ? null
                    : () => notifier.executeBulkOperation(
                          operation: 'UNLOCK',
                          studentIds: const [],
                          reason: 'Admin class unlock for ${state.dateString}',
                          entityType: 'STUDENT',
                          applyEntireScope: true,
                        ),
                icon: const Icon(Icons.lock_open_rounded, size: 15),
                label: const Text('Unlock Entire Class',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155),
                  side: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStaffBulkCard(
    AttendanceState state,
    AttendanceNotifier notifier,
    List<String> depts,
    bool isDark,
    ThemeData theme,
  ) {
    return _buildCard(
      icon: Icons.badge_rounded,
      iconColor: const Color(0xFF8B5CF6),
      iconBgColor: const Color(0xFFF5F3FF),
      title: '3. Department Staff Bulk Attendance',
      subtitle: 'Batch-mark active staff in your institute by department for ${state.displayDateString}.',
      isDark: isDark,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _buildScopeDropdown<String>(
                label: 'Department',
                isDark: isDark,
                child: AppSearchableDropdown<String>.fromMenuItems(
                  value: _selectedDepartment,
                  items: depts
                      .map((d) => DropdownMenuItem<String>(
                            value: d,
                            child: Text(d == 'ALL' ? 'All Departments' : d,
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _selectedDepartment = v);
                  },
                ),
              ),
              _buildScopeDropdown<AttendanceStatus>(
                label: 'Status',
                isDark: isDark,
                child: AppSearchableDropdown<AttendanceStatus>.fromMenuItems(
                  value: _selectedStaffStatus,
                  items: [
                    AttendanceStatus.present,
                    AttendanceStatus.absent,
                    AttendanceStatus.late,
                    AttendanceStatus.halfDay,
                    AttendanceStatus.workFromHome,
                    AttendanceStatus.onLeave,
                  ]
                      .map((st) => DropdownMenuItem<AttendanceStatus>(
                            value: st,
                            child: Text(st.label,
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => _selectedStaffStatus = v);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _staffRemarksController,
            style: TextStyle(fontSize: 12.5, color: isDark ? Colors.white : const Color(0xFF0F172A)),
            decoration: InputDecoration(
              hintText: 'Staff bulk note (e.g. Faculty Seminar / Institute Holiday Duty)',
              hintStyle: TextStyle(fontSize: 12, color: isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8)),
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              filled: true,
              fillColor: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.5),
              ),
            ),
          ),
          const SizedBox(height: 14),
          ElevatedButton.icon(
            onPressed: state.isSaving
                ? null
                : () async {
                    final deptLabel = _selectedDepartment == 'ALL' ? 'All Staff Departments' : _selectedDepartment;
                    final ok = await _confirmBulkAction(
                      title: 'Apply Staff Bulk Attendance?',
                      message:
                          'Mark all active employees under "$deptLabel" as "${_selectedStaffStatus.label}" for ${state.displayDateString}?',
                      accent: const Color(0xFF8B5CF6),
                      confirmLabel: 'Apply to Staff',
                    );
                    if (!ok) return;
                    await notifier.executeBulkOperation(
                      operation: 'MARK_STATUS',
                      studentIds: const [],
                      targetStatus: _selectedStaffStatus.apiKey == 'WORK_FROM_HOME' ? 'WFH' : _selectedStaffStatus.apiKey,
                      remarks: _staffRemarksController.text.trim(),
                      reason: 'Department staff bulk mark ($deptLabel)',
                      entityType: 'STAFF',
                      department: _selectedDepartment,
                      applyEntireScope: true,
                    );
                  },
            icon: const Icon(Icons.group_add_rounded, size: 16),
            label: Text(
              'Mark ${_selectedDepartment == 'ALL' ? 'All Staff' : _selectedDepartment} (${_selectedStaffStatus.label})',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF8B5CF6),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              elevation: 0,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExportAndTransferCard(
    AttendanceState state,
    AttendanceNotifier notifier,
    bool isDark,
    ThemeData theme,
  ) {
    final isBulkAdmin = ref.watch(isBulkAdminProvider);
    final dateStr = state.selectedDate.toIso8601String().split('T').first;
    return _buildCard(
      icon: Icons.cloud_sync_outlined,
      iconColor: const Color(0xFF10B981),
      iconBgColor: const Color(0xFFECFDF5),
      title: '4. CSV Exports, Templates & Bulk Upload',
      subtitle: 'Export formatted class sheets or import Excel/CSV rosters strictly tagged to your institute.',
      isDark: isDark,
      content: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          OutlinedButton.icon(
            onPressed: () => notifier.exportAttendanceCsv(),
            icon: const Icon(Icons.download_rounded, size: 16),
            label: const Text('Download Class CSV',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF10B981),
              backgroundColor: isDark ? const Color(0xFF10B981).withValues(alpha: 0.12) : const Color(0xFFECFDF5),
              side: BorderSide(color: const Color(0xFF10B981).withValues(alpha: 0.35)),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
          ),
          if (isBulkAdmin)
            ElevatedButton.icon(
              onPressed: () {
                showDialog(
                  context: context,
                  builder: (_) => BulkDataTransferDialog(
                    title: 'Attendance — Bulk Upload & Templates',
                    subtitle: 'Import or export Student & Staff attendance records tagged to your institute.',
                    icon: Icons.fact_check_rounded,
                    accentColor: theme.colorScheme.primary,
                    entities: [
                      BulkTransferEntityConfig(
                        key: 'student',
                        label: 'Student Attendance',
                        templateEndpoint: '/attendance/template',
                        uploadEndpoint: '/attendance/bulk-import/upload',
                        exportEndpoint: '/attendance/export/all',
                        templateBaseFileName: 'student_attendance_template',
                        exportBaseFileName: 'student_attendance_export',
                        extraFormFields: const {'entity': 'student'},
                        extraExportQuery: {'entity': 'student', 'attendance_date': dateStr},
                        sampleCsvText: 'Student Email,Admission Number,Roll Number,Class Name,Attendance Date,Status,Remarks\nstudent@institute.edu,,1,10A,$dateStr,PRESENT,',
                      ),
                      BulkTransferEntityConfig(
                        key: 'staff',
                        label: 'Staff Attendance',
                        templateEndpoint: '/attendance/template',
                        uploadEndpoint: '/attendance/bulk-import/upload',
                        exportEndpoint: '/attendance/export/all',
                        templateBaseFileName: 'staff_attendance_template',
                        exportBaseFileName: 'staff_attendance_export',
                        extraFormFields: const {'entity': 'staff'},
                        extraExportQuery: {'entity': 'staff', 'attendance_date': dateStr},
                        sampleCsvText: 'Staff Email,Employee ID,Attendance Date,Status,Check In,Check Out,Is WFH,Remarks\nstaff@institute.edu,,$dateStr,PRESENT,08:45,16:30,false,On time',
                      ),
                    ],
                    onImportSuccess: () => notifier.refreshAllData(),
                  ),
                );
              },
              icon: const Icon(Icons.upload_file_rounded, size: 16),
              label: const Text('Bulk Upload / Templates (.xlsx / .csv)',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              style: ElevatedButton.styleFrom(
                backgroundColor: theme.colorScheme.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                elevation: 0,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCard({
    required IconData icon,
    required Color iconColor,
    required Color iconBgColor,
    required String title,
    required String subtitle,
    required Widget content,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: isDark ? iconColor.withValues(alpha: 0.15) : iconBgColor,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: iconColor, size: 19),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B),
                          fontSize: 11.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          content,
        ],
      ),
    );
  }
}
