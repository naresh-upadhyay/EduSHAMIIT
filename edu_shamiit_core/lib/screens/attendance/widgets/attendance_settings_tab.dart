import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../constants/app_fonts.dart';
import '../../../../widgets/app_gradient_switch.dart';
import '../models/attendance_models.dart';
import '../providers/attendance_provider.dart';
import '../../../../utils/date_formatter.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
class AttendanceSettingsTab extends ConsumerStatefulWidget {
  const AttendanceSettingsTab({super.key});

  @override
  ConsumerState<AttendanceSettingsTab> createState() =>
      _AttendanceSettingsTabState();
}

class _AttendanceSettingsTabState extends ConsumerState<AttendanceSettingsTab> {
  late bool _allowLate;
  late int _lateCutoffMinutes;
  late bool _requireAbsentRemark;
  late bool _requireLateRemark;
  late bool _autoMarkApprovedLeave;
  late int _lockAfterHours;
  late bool _allowTeacherOverride;
  late bool _enableNotifications;
  bool _initialized = false;

  void _syncFromState(AttendanceSettingsModel s) {
    _allowLate = s.allowLate;
    _lateCutoffMinutes = s.lateCutoffMinutes.clamp(5, 60);
    _requireAbsentRemark = s.requireAbsentRemark;
    _requireLateRemark = s.requireLateRemark;
    _autoMarkApprovedLeave = s.autoMarkApprovedLeave;
    _lockAfterHours = s.lockAfterHours.clamp(0, 72);
    _allowTeacherOverride = s.allowTeacherOverrideLocked;
    _enableNotifications = s.enableNotifications;
    _initialized = true;
  }

  bool _isDirty(AttendanceSettingsModel s) {
    return _allowLate != s.allowLate ||
        _lateCutoffMinutes != s.lateCutoffMinutes.clamp(5, 60) ||
        _requireAbsentRemark != s.requireAbsentRemark ||
        _requireLateRemark != s.requireLateRemark ||
        _autoMarkApprovedLeave != s.autoMarkApprovedLeave ||
        _lockAfterHours != s.lockAfterHours.clamp(0, 72) ||
        _allowTeacherOverride != s.allowTeacherOverrideLocked ||
        _enableNotifications != s.enableNotifications;
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(attendanceProvider);
    final notifier = ref.read(attendanceProvider.notifier);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    if (!_initialized) {
      _syncFromState(state.settings);
    }

    final dirty = _isDirty(state.settings);

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header Banner
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: isDark
                    ? [const Color(0xFF1E293B), const Color(0xFF0F172A)]
                    : [const Color(0xFFF0FDF4), const Color(0xFFF8FAFC)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isDark ? const Color(0xFF334155) : const Color(0xFFD1FAE5),
              ),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.tune_rounded, color: theme.colorScheme.primary, size: 20),
                        const SizedBox(width: 8),
                        Text(
                          'Institute Attendance Rules & Governance',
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
                      'Rules apply strictly to your institute: late cutoffs, mandatory justifications, lock automation, notifications, and live audit log.',
                      style: TextStyle(
                        color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (dirty)
                      OutlinedButton.icon(
                        onPressed: () => setState(() => _syncFromState(state.settings)),
                        icon: const Icon(Icons.undo_rounded, size: 15),
                        label: const Text('Reset', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ElevatedButton.icon(
                      onPressed: state.isSaving
                          ? null
                          : () {
                              final updated = state.settings.copyWith(
                                allowLate: _allowLate,
                                lateCutoffMinutes: _lateCutoffMinutes,
                                requireAbsentRemark: _requireAbsentRemark,
                                requireLateRemark: _requireLateRemark,
                                autoMarkApprovedLeave: _autoMarkApprovedLeave,
                                lockAfterHours: _lockAfterHours,
                                allowTeacherOverrideLocked: _allowTeacherOverride,
                                enableNotifications: _enableNotifications,
                              );
                              notifier.updateSettings(updated);
                            },
                      icon: state.isSaving
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.save_rounded, size: 16),
                      label: Text(state.isSaving ? 'Saving...' : 'Save Institute Rules',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: theme.colorScheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        elevation: 0,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Organized 2-Column Policy Sections
          LayoutBuilder(
            builder: (context, constraints) {
              final twoCols = constraints.maxWidth >= 980;
              final timingCard = _buildPolicyCard(
                icon: Icons.access_time_filled_rounded,
                accent: const Color(0xFFF59E0B),
                title: 'Timing & Late Thresholds',
                subtitle: 'Configure grace windows before a check-in is flagged Late.',
                isDark: isDark,
                children: [
                  _buildSwitchTile(
                    'Allow Late Attendance Marking',
                    'Permits marking students and staff as Late entries after session start time.',
                    _allowLate,
                    (val) => setState(() => _allowLate = val),
                    isDark,
                  ),
                  const SizedBox(height: 12),
                  _buildSliderTile(
                    title: 'Late Entry Cutoff Window',
                    subtitle: 'Grace period after scheduled start time before automatic Late classification.',
                    valueLabel: '$_lateCutoffMinutes mins',
                    value: _lateCutoffMinutes.toDouble(),
                    min: 5,
                    max: 60,
                    divisions: 11,
                    presets: const [10, 15, 30, 45],
                    presetSuffix: 'm',
                    onChanged: _allowLate ? (v) => setState(() => _lateCutoffMinutes = v.round()) : null,
                    isDark: isDark,
                  ),
                ],
              );

              final validationCard = _buildPolicyCard(
                icon: Icons.verified_outlined,
                accent: const Color(0xFF10B981),
                title: 'Validation & Leave Synchronization',
                subtitle: 'Mandate remarks and sync approved leave applications automatically.',
                isDark: isDark,
                children: [
                  _buildSwitchTile(
                    'Require Remark for Absent Students',
                    'Mandates a reason note whenever marking a student Absent.',
                    _requireAbsentRemark,
                    (val) => setState(() => _requireAbsentRemark = val),
                    isDark,
                  ),
                  _buildHairlineDivider(isDark),
                  _buildSwitchTile(
                    'Require Remark for Late Entries',
                    'Mandates a reason note when marking a student or staff member Late.',
                    _requireLateRemark,
                    (val) => setState(() => _requireLateRemark = val),
                    isDark,
                  ),
                  _buildHairlineDivider(isDark),
                  _buildSwitchTile(
                    'Auto-Mark Approved Leave',
                    'Approved leave applications sync directly into daily attendance rosters as On Leave (O).',
                    _autoMarkApprovedLeave,
                    (val) => setState(() => _autoMarkApprovedLeave = val),
                    isDark,
                  ),
                ],
              );

              final lockCard = _buildPolicyCard(
                icon: Icons.admin_panel_settings_outlined,
                accent: const Color(0xFF6366F1),
                title: 'Record Locking & Override Governance',
                subtitle: 'Control automated lock deadlines and teacher override authority.',
                isDark: isDark,
                children: [
                  _buildSliderTile(
                    title: 'Auto-Lock Attendance After',
                    subtitle: _lockAfterHours == 0
                        ? 'Disabled: records remain open until manually locked.'
                        : 'Records automatically lock $_lockAfterHours hours after the attendance date closes.',
                    valueLabel: _lockAfterHours == 0 ? 'Manual' : '${_lockAfterHours}h',
                    value: _lockAfterHours.toDouble(),
                    min: 0,
                    max: 72,
                    divisions: 12,
                    presets: const [0, 12, 24, 48, 72],
                    presetSuffix: 'h',
                    onChanged: (v) => setState(() => _lockAfterHours = v.round()),
                    isDark: isDark,
                  ),
                  _buildHairlineDivider(isDark),
                  _buildSwitchTile(
                    'Allow Teachers to Override Locked Records',
                    'If disabled, only Super Admins, Directors, and Principals can override locked attendance.',
                    _allowTeacherOverride,
                    (val) => setState(() => _allowTeacherOverride = val),
                    isDark,
                  ),
                ],
              );

              final notificationCard = _buildPolicyCard(
                icon: Icons.notifications_active_outlined,
                accent: const Color(0xFF0EA5E9),
                title: 'Automated Parent & Staff Alerts',
                subtitle: 'Instant alert dispatch when absence or late marks are saved.',
                isDark: isDark,
                children: [
                  _buildSwitchTile(
                    'Enable Automated Notifications to Parents',
                    'Send immediate Push / SMS / In-App alerts to parents when their child is marked Absent or Late.',
                    _enableNotifications,
                    (val) => setState(() => _enableNotifications = val),
                    isDark,
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Active Policy Snapshot',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            _statusPill(_allowLate ? 'Late: ${_lateCutoffMinutes}m cutoff' : 'Late Disabled',
                                _allowLate ? const Color(0xFFF59E0B) : const Color(0xFF64748B)),
                            _statusPill(_lockAfterHours == 0 ? 'Manual Lock' : 'Auto-Lock: ${_lockAfterHours}h',
                                const Color(0xFF6366F1)),
                            _statusPill(_enableNotifications ? 'Alerts ON' : 'Alerts OFF',
                                _enableNotifications ? const Color(0xFF10B981) : const Color(0xFFEF4444)),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              );

              if (!twoCols) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    timingCard,
                    const SizedBox(height: 16),
                    validationCard,
                    const SizedBox(height: 16),
                    lockCard,
                    const SizedBox(height: 16),
                    notificationCard,
                  ],
                );
              }

              return Column(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: timingCard),
                      const SizedBox(width: 16),
                      Expanded(child: validationCard),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: lockCard),
                      const SizedBox(width: 16),
                      Expanded(child: notificationCard),
                    ],
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 20),

          // Live Institute Audit Log Section
          _buildAuditLogSection(state, notifier, isDark),
          const SizedBox(height: 28),
        ],
      ),
    );
  }

  Widget _statusPill(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color),
      ),
    );
  }

  Widget _buildHairlineDivider(bool isDark) {
    return Divider(
      height: 22,
      color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
    );
  }

  Widget _buildPolicyCard({
    required IconData icon,
    required Color accent,
    required String title,
    required String subtitle,
    required bool isDark,
    required List<Widget> children,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.025),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: accent, size: 19),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontFamily: AppFonts.heading,
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    );
  }

  Widget _buildAuditLogSection(
    AttendanceState state,
    AttendanceNotifier notifier,
    bool isDark,
  ) {
    final logs = state.auditLogs;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 14, 12),
            child: Row(
              children: [
                const Icon(Icons.history_rounded, size: 18, color: Color(0xFF6366F1)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Institute Attendance Governance & Audit Trail',
                    style: TextStyle(
                      fontFamily: AppFonts.heading,
                      fontWeight: FontWeight.w800,
                      fontSize: 14.5,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => notifier.fetchSettings(),
                  icon: const Icon(Icons.refresh_rounded, size: 15),
                  label: const Text('Refresh', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
          if (logs.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Text(
                  'No recent rule or bulk audit events recorded for this institute.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                  ),
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: math.max(constraints.maxWidth, 720.0)),
                  child: ResizableDataTable(
                    horizontalMargin: 16,
                    columnSpacing: 20,
                    headingRowHeight: 42,
                    dataRowMinHeight: 44,
                    dataRowMaxHeight: 52,
                    headingRowColor: WidgetStateProperty.all(
                      isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
                    ),
                    headingTextStyle: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
                    ),
                    columns: const [
                      DataColumn(label: Text('Action')),
                      DataColumn(label: Text('Scope')),
                      DataColumn(label: Text('Actor')),
                      DataColumn(label: Text('Reason / Details')),
                      DataColumn(label: Text('Timestamp')),
                    ],
                    rows: logs.take(10).map((log) {
                      return DataRow(cells: [
                        DataCell(Text(log.action,
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700))),
                        DataCell(Text(log.recordType, style: const TextStyle(fontSize: 12))),
                        DataCell(Text(log.userName ?? 'System', style: const TextStyle(fontSize: 12))),
                        DataCell(Text(log.reason?.isNotEmpty == true ? log.reason! : '—',
                            style: const TextStyle(fontSize: 12))),
                        DataCell(Text(
                          DateFormatter.formatDateTime(log.createdAt),
                          style: const TextStyle(fontSize: 11.5),
                        )),
                      ]);
                    }).toList(),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSwitchTile(
    String title,
    String subtitle,
    bool value,
    ValueChanged<bool> onChanged,
    bool isDark,
  ) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: isDark ? Colors.white : const Color(0xFF0F172A)),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(
                    fontSize: 11.5,
                    color: isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B)),
              ),
            ],
          ),
        ),
        AppGradientSwitch(
          value: value,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _buildSliderTile({
    required String title,
    required String subtitle,
    required String valueLabel,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required List<int> presets,
    required String presetSuffix,
    required ValueChanged<double>? onChanged,
    required bool isDark,
  }) {
    final primary = Theme.of(context).colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: isDark ? Colors.white : const Color(0xFF0F172A)),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                valueLabel,
                style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 11.5,
                    color: primary),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          style: TextStyle(
              fontSize: 11.5,
              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          label: valueLabel,
          activeColor: primary,
          onChanged: onChanged,
        ),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: presets.map((p) {
            final isSel = value.round() == p;
            final label = p == 0 ? 'Manual' : '$p$presetSuffix';
            return ChoiceChip(
              selected: isSel,
              onSelected: onChanged != null ? (_) => onChanged(p.toDouble()) : null,
              label: Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
              selectedColor: primary.withValues(alpha: 0.14),
            );
          }).toList(),
        ),
      ],
    );
  }
}
