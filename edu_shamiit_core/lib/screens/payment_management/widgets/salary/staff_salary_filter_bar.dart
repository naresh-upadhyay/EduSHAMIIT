import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:edu_shamiit_core/widgets/bulk_data_transfer_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../providers/permission_provider.dart';
import '../../../../providers/role_provider.dart';
import '../../providers/staff_salary_provider.dart';
import '../shared/notification_channel_selector.dart';
import 'dialogs/process_staff_payout_dialog.dart';
import 'dialogs/bulk_staff_payroll_dialog.dart';
import 'dialogs/request_salary_advance_dialog.dart';
import 'dialogs/edit_staff_salary_structure_dialog.dart';
import 'dialogs/automated_payroll_dialog.dart';

class StaffSalaryFilterBar extends ConsumerWidget {
  const StaffSalaryFilterBar({super.key});

  static const List<String> _subTabPermissionKeys = [
    'staff_payroll.screen.staff_salary.tab.all_staff.view',
    'staff_payroll.screen.staff_salary.tab.paid.view',
    'staff_payroll.screen.staff_salary.tab.pending.view',
    'staff_payroll.screen.staff_salary.tab.on_hold.view',
    'staff_payroll.screen.staff_salary.tab.salary_structures.view',
    'staff_payroll.screen.staff_salary.tab.monthly_payslips.view',
    'staff_payroll.screen.staff_salary.tab.salary_advances.view',
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(staffSalaryProvider);
    final notifier = ref.read(staffSalaryProvider.notifier);
    final perm = ref.watch(permissionProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final kpis = state.kpis;
    final canCreate = perm.canCreate('staff_payroll.screen.staff_salary');
    final canUpdate = perm.canUpdate('staff_payroll.screen.staff_salary');
    final visibleTabIndices = <int>[
      for (int i = 0; i < _subTabPermissionKeys.length; i++)
        if (perm.canViewTab(_subTabPermissionKeys[i])) i,
    ];
    if (visibleTabIndices.isNotEmpty &&
        !visibleTabIndices.contains(state.subTab)) {
      final fallback = visibleTabIndices.first;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (fallback == 0) {
          notifier.setSubTab(0, statusFilter: 'All Status');
        } else if (fallback == 1) {
          notifier.setSubTab(1, statusFilter: 'Paid');
        } else if (fallback == 2) {
          notifier.setSubTab(2, statusFilter: 'Pending');
        } else if (fallback == 3) {
          notifier.setSubTab(3, statusFilter: 'On Hold');
        } else {
          notifier.setSubTab(fallback);
        }
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Sub-Tabs Bar matching Screenshot exactly
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              if (visibleTabIndices.contains(0)) ...[
                _buildSubTab(
                  context,
                  title: 'All Staff',
                  count: '${kpis.totalStaff}',
                  isSelected: state.subTab == 0,
                  onTap: () {
                    notifier.setSubTab(0, statusFilter: 'All Status');
                  },
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
              ],
              if (visibleTabIndices.contains(1)) ...[
                _buildSubTab(
                  context,
                  title: 'Paid',
                  count: '${kpis.paidStaffCount}',
                  isSelected: state.subTab == 1,
                  badgeColor: const Color(0xFF16A34A),
                  onTap: () {
                    notifier.setSubTab(1, statusFilter: 'Paid');
                  },
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
              ],
              if (visibleTabIndices.contains(2)) ...[
                _buildSubTab(
                  context,
                  title: 'Pending',
                  count: '${kpis.pendingStaffCount}',
                  isSelected: state.subTab == 2,
                  badgeColor: const Color(0xFFD97706),
                  onTap: () {
                    notifier.setSubTab(2, statusFilter: 'Pending');
                  },
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
              ],
              if (visibleTabIndices.contains(3)) ...[
                _buildSubTab(
                  context,
                  title: 'On Hold',
                  count: '${kpis.onHoldStaffCount}',
                  isSelected: state.subTab == 3,
                  badgeColor: const Color(0xFFDC2626),
                  onTap: () {
                    notifier.setSubTab(3, statusFilter: 'On Hold');
                  },
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
              ],
              if (visibleTabIndices.contains(4)) ...[
                _buildSubTab(
                  context,
                  title: 'Salary Structures',
                  count:
                      '${state.structuresTotal > 0 ? state.structuresTotal : (state.salaryStructures.isNotEmpty ? state.salaryStructures.length : kpis.totalStaff)}',
                  isSelected: state.subTab == 4,
                  badgeColor: const Color(0xFF8B5CF6),
                  onTap: () {
                    notifier.setSubTab(4);
                  },
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
              ],
              if (visibleTabIndices.contains(5)) ...[
                _buildSubTab(
                  context,
                  title: 'Monthly Payslips',
                  count:
                      '${state.payslipsTotal > 0 ? state.payslipsTotal : (state.payslipsList.isNotEmpty ? state.payslipsList.length : kpis.paidStaffCount)}',
                  isSelected: state.subTab == 5,
                  badgeColor: Theme.of(context).colorScheme.primary,
                  onTap: () {
                    notifier.setSubTab(5);
                  },
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
              ],
              if (visibleTabIndices.contains(6))
                _buildSubTab(
                  context,
                  title: 'Salary Advances',
                  count:
                      '${state.advancesTotal > 0 ? state.advancesTotal : state.advancesList.length}',
                  isSelected: state.subTab == 6,
                  badgeColor: const Color(0xFF059669),
                  onTap: () {
                    notifier.setSubTab(6);
                  },
                  isDark: isDark,
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. Bulk Selection Action Toolbar
        if (state.selectedStaffIds.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF16A34A)
                  .withValues(alpha: isDark ? 0.25 : 0.12),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                  color: const Color(0xFF16A34A).withValues(alpha: 0.4)),
            ),
            child: Row(
              children: [
                const Icon(Icons.check_circle_outline_rounded,
                    size: 18, color: Color(0xFF16A34A)),
                const SizedBox(width: 8),
                Text(
                  '${state.selectedStaffIds.length} Staff Selected',
                  style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: Color(0xFF16A34A)),
                ),
                const Spacer(),
                if (canUpdate) ...[
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF16A34A),
                    foregroundColor: Colors.white,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.payments_rounded, size: 16),
                  label: const Text('Disburse Selected',
                      style: TextStyle(fontSize: 12)),
                  onPressed: () async {
                    final picked = await showNotificationChannelPickerDialog(
                      context,
                      title: 'Disburse & Notify Selected Staff',
                      subtitle:
                          'Salary payouts will be disbursed and queued in Announcements > Message Queue.',
                    );
                    if (picked == null) return;
                    final ok = await notifier.executeBulkAction(
                      'disburse_selected',
                      notifyChannels: picked.channels,
                      customMessage: picked.customMessage,
                    );
                    if (ok && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                            content: Text(
                                'Salaries disbursed & queued via ${picked.channels.join(", ")}!'),
                            backgroundColor: const Color(0xFF16A34A)),
                      );
                    }
                  },
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.primary,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    visualDensity: VisualDensity.compact,
                  ),
                  icon:
                      const Icon(Icons.notifications_active_outlined, size: 16),
                  label: const Text('Notify Staff',
                      style: TextStyle(fontSize: 12)),
                  onPressed: () async {
                    final picked = await showNotificationChannelPickerDialog(
                      context,
                      title: 'Queue Staff Salary Notification',
                      subtitle:
                          'Send salary status & payslip notifications for ${state.selectedStaffIds.length} selected staff.',
                    );
                    if (picked == null) return;
                    final ok = await notifier.executeBulkAction(
                      'send_notification',
                      notifyChannels: picked.channels,
                      customMessage: picked.customMessage,
                    );
                    if (ok && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                            content: Text(
                                'Salary notifications queued via ${picked.channels.join(", ")}!'),
                            backgroundColor:
                                Theme.of(context).colorScheme.primary),
                      );
                    }
                  },
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFDC2626),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    visualDensity: VisualDensity.compact,
                  ),
                  icon:
                      const Icon(Icons.pause_circle_outline_rounded, size: 16),
                  label: const Text('Hold Selected',
                      style: TextStyle(fontSize: 12)),
                  onPressed: () async {
                    final ok =
                        await notifier.executeBulkAction('hold_selected');
                    if (ok && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                            content: Text('Selected payouts put on hold!'),
                            backgroundColor: Color(0xFFDC2626)),
                      );
                    }
                  },
                ),
                ],
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => notifier.toggleSelectAll(false),
                  child: const Text('Clear', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // 3. Search and Dropdown Filter Controls
        LayoutBuilder(
          builder: (context, constraints) {
            final isNarrow = constraints.maxWidth < 800;

            if (isNarrow) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildSearchField(state, notifier, isDark),
                  const SizedBox(height: 8),
                  if (state.subTab < 4) ...[
                    Row(
                      children: [
                        Expanded(
                            child: _buildDepartmentDropdown(
                                state, notifier, isDark)),
                        const SizedBox(width: 8),
                        Expanded(
                            child: _buildRoleDropdown(state, notifier, isDark)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                            child:
                                _buildStatusDropdown(state, notifier, isDark)),
                        if (canCreate) ...[
                          const SizedBox(width: 8),
                          Expanded(
                              child: _buildActionButton(
                                  context, ref, state, isDark)),
                        ],
                        const SizedBox(width: 6),
                        _buildMoreMenu(context, ref, isDark),
                      ],
                    ),
                  ] else ...[
                    Row(
                      children: [
                        if (state.subTab != 6) ...[
                          Expanded(
                              child: _buildDepartmentDropdown(
                                  state, notifier, isDark)),
                          const SizedBox(width: 8),
                        ],
                        if (canCreate)
                          Expanded(
                              child: _buildActionButton(
                                  context, ref, state, isDark)),
                        const SizedBox(width: 6),
                        _buildMoreMenu(context, ref, isDark),
                      ],
                    ),
                  ],
                ],
              );
            }

            return Row(
              children: [
                Expanded(
                  flex: 3,
                  child: _buildSearchField(state, notifier, isDark),
                ),
                if (state.subTab != 6) ...[
                  const SizedBox(width: 10),
                  _buildDepartmentDropdown(state, notifier, isDark),
                ],
                if (state.subTab < 4) ...[
                  const SizedBox(width: 10),
                  _buildRoleDropdown(state, notifier, isDark),
                  const SizedBox(width: 10),
                  _buildStatusDropdown(state, notifier, isDark),
                ],
                if (canCreate) ...[
                  const SizedBox(width: 10),
                  _buildActionButton(context, ref, state, isDark),
                ],
                const SizedBox(width: 6),
                _buildMoreMenu(context, ref, isDark),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildSubTab(
    BuildContext context, {
    required String title,
    required String count,
    required bool isSelected,
    required VoidCallback onTap,
    required bool isDark,
    Color? badgeColor,
  }) {
    final effectiveBadgeColor = badgeColor ?? const Color(0xFF16A34A);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? (isDark
                  ? const Color(0xFF14532D).withValues(alpha: 0.5)
                  : const Color(0xFFDCFCE7))
              : (isDark ? const Color(0xFF1E293B) : Colors.white),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected
                ? const Color(0xFF16A34A)
                : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected
                    ? (isDark ? Colors.white : const Color(0xFF166534))
                    : (isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B)),
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color:
                    effectiveBadgeColor.withValues(alpha: isDark ? 0.25 : 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                count,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: effectiveBadgeColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchField(
      StaffSalaryState state, StaffSalaryNotifier notifier, bool isDark) {
    String hint = 'Search staff name, employee ID, role...';
    ValueChanged<String> onChanged = notifier.setSearchQuery;

    if (state.subTab == 4) {
      hint = 'Search configured structures, staff, ID...';
      onChanged = notifier.setStructuresSearch;
    } else if (state.subTab == 5) {
      hint = 'Search payslip #, staff, ID...';
      onChanged = notifier.setPayslipsSearch;
    } else if (state.subTab == 6) {
      hint = 'Search staff, purpose in advances...';
      onChanged = notifier.setAdvancesSearch;
    }

    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
      ),
      child: TextField(
        key: ValueKey('filter_search_subtab_${state.subTab}'),
        style: TextStyle(
            fontSize: 13,
            color: isDark ? Colors.white : const Color(0xFF0F172A)),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(
              fontSize: 13,
              color:
                  isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8)),
          prefixIcon: Icon(Icons.search_rounded,
              size: 18,
              color:
                  isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8)),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 10),
          isDense: true,
        ),
        onChanged: onChanged,
      ),
    );
  }

  Widget _buildDepartmentDropdown(
      StaffSalaryState state, StaffSalaryNotifier notifier, bool isDark) {
    final departments = {'All Departments', ...state.departmentsList}.toList();
    String currentDept = state.selectedDepartment;
    ValueChanged<String?> onSelect = (val) {
      if (val != null) notifier.setDepartmentFilter(val);
    };

    if (state.subTab == 4) {
      currentDept = state.structuresDept;
      onSelect = (val) {
        if (val != null) notifier.setStructuresDept(val);
      };
    } else if (state.subTab == 5) {
      currentDept = state.payslipsDept;
      onSelect = (val) {
        if (val != null) notifier.setPayslipsDept(val);
      };
    }

    final effectiveDept =
        departments.contains(currentDept) ? currentDept : 'All Departments';
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
      ),
      child: DropdownButtonHideUnderline(
        child: AppSearchableDropdown<String>.fromMenuItems(
          key: ValueKey('salary_filter_dept_${state.subTab}_$effectiveDept'),
          value: effectiveDept,
          dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.white : const Color(0xFF0F172A)),
          items: departments
              .map((d) => DropdownMenuItem(value: d, child: Text(d)))
              .toList(),
          onChanged: onSelect,
        ),
      ),
    );
  }

  Widget _buildRoleDropdown(
      StaffSalaryState state, StaffSalaryNotifier notifier, bool isDark) {
    final roles = {'All Roles', ...state.rolesList}.toList();
    final effectiveRole =
        roles.contains(state.selectedRole) ? state.selectedRole : 'All Roles';
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
      ),
      child: DropdownButtonHideUnderline(
        child: AppSearchableDropdown<String>.fromMenuItems(
          key: ValueKey('salary_filter_role_$effectiveRole'),
          value: effectiveRole,
          dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.white : const Color(0xFF0F172A)),
          items: roles
              .map((r) => DropdownMenuItem(
                  value: r,
                  child: Text(r == 'All Roles'
                      ? r
                      : r[0].toUpperCase() + r.substring(1))))
              .toList(),
          onChanged: (val) {
            if (val != null) notifier.setRoleFilter(val);
          },
        ),
      ),
    );
  }

  Widget _buildStatusDropdown(
      StaffSalaryState state, StaffSalaryNotifier notifier, bool isDark) {
    const statuses = ['All Status', 'Paid', 'Pending', 'On Hold'];
    final effectiveStatus = statuses.contains(state.selectedStatus)
        ? state.selectedStatus
        : 'All Status';
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
      ),
      child: DropdownButtonHideUnderline(
        child: AppSearchableDropdown<String>.fromMenuItems(
          key: ValueKey('salary_filter_status_$effectiveStatus'),
          value: effectiveStatus,
          dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.white : const Color(0xFF0F172A)),
          items: statuses
              .map((s) => DropdownMenuItem(value: s, child: Text(s)))
              .toList(),
          onChanged: (val) {
            if (val != null) notifier.setStatusFilter(val);
          },
        ),
      ),
    );
  }

  Widget _buildActionButton(BuildContext context, WidgetRef ref,
      StaffSalaryState state, bool isDark) {
    if (state.subTab == 4) {
      return ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF8B5CF6),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          elevation: 0,
        ),
        icon: const Icon(Icons.add_rounded, size: 18),
        label: const Text('Add Structure',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        onPressed: () {
          showDialog(
            context: context,
            builder: (ctx) => const EditStaffSalaryStructureDialog(),
          );
        },
      );
    }

    if (state.subTab == 5) {
      return ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF16A34A),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          elevation: 0,
        ),
        icon: const Icon(Icons.auto_mode_rounded, size: 18),
        label: const Text('Automate Payroll Run',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        onPressed: () {
          showDialog(
            context: context,
            builder: (ctx) => const AutomatedPayrollDialog(),
          );
        },
      );
    }

    if (state.subTab == 6) {
      return ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF059669),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          elevation: 0,
        ),
        icon: const Icon(Icons.request_quote_rounded, size: 18),
        label: const Text('New Advance Request',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        onPressed: () {
          final firstStaff = state.staffRoster.firstOrNull;
          if (firstStaff != null) {
            showDialog(
              context: context,
              builder: (ctx) => RequestSalaryAdvanceDialog(
                staffId: firstStaff.staffId,
                staffName: firstStaff.staffName,
              ),
            );
          }
        },
      );
    }

    return ElevatedButton.icon(
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF16A34A),
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        elevation: 0,
      ),
      icon: const Icon(Icons.check_circle_rounded, size: 18),
      label: const Text('Process Payout',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      onPressed: () {
        showDialog(
          context: context,
          builder: (ctx) => const ProcessStaffPayoutDialog(),
        );
      },
    );
  }

  Widget _buildMoreMenu(BuildContext context, WidgetRef ref, bool isDark) {
    final perm = ref.watch(permissionProvider);
    final canMutate = perm.canCreate('staff_payroll.screen.staff_salary') ||
        perm.canUpdate('staff_payroll.screen.staff_salary');
    return PopupMenuButton<String>(
      icon: Icon(
        Icons.more_vert_rounded,
        size: 20,
        color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
      ),
      color: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      itemBuilder: (ctx) => [
        if (canMutate) ...[
          const PopupMenuItem(
            value: 'bulk_payroll',
            child: Row(
              children: [
                Icon(Icons.hub_rounded, size: 18, color: Color(0xFF16A34A)),
                SizedBox(width: 8),
                Text('Bulk Disburse Month', style: TextStyle(fontSize: 13)),
              ],
            ),
          ),
          if (ref.watch(isBulkAdminProvider))
            PopupMenuItem(
              value: 'bulk_upload_export',
              child: Row(
                children: [
                  Icon(Icons.cloud_upload_outlined,
                      size: 18, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 8),
                  const Text('Bulk Upload / Templates (.xlsx/.csv)',
                      style: TextStyle(fontSize: 13)),
                ],
              ),
            ),
        ],
        PopupMenuItem(
          value: 'export_csv',
          child: Row(
            children: [
              Icon(Icons.file_download_outlined,
                  size: 18, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              const Text('Export Salary Sheet (CSV)',
                  style: TextStyle(fontSize: 13)),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'refresh',
          child: Row(
            children: [
              Icon(Icons.refresh_rounded, size: 18, color: Color(0xFF059669)),
              SizedBox(width: 8),
              Text('Refresh Records', style: TextStyle(fontSize: 13)),
            ],
          ),
        ),
      ],
      onSelected: (val) {
        if (val == 'bulk_payroll') {
          showDialog(
            context: context,
            builder: (ctx) => const BulkStaffPayrollDialog(),
          );
        } else if (val == 'bulk_upload_export') {
          final monthStr = ref.read(staffSalaryProvider).selectedMonthStr;
          showDialog(
            context: context,
            builder: (_) => BulkDataTransferDialog(
              title: 'Staff Salary — Bulk Upload & Export',
              subtitle:
                  'Import or export Staff Salary Structures and Monthly Payouts tagged to your institute.',
              icon: Icons.payments_rounded,
              accentColor: const Color(0xFF16A34A),
              entities: [
                const BulkTransferEntityConfig(
                  key: 'structures',
                  label: 'Salary Structures',
                  templateEndpoint: '/payment-management/staff-salary/template',
                  uploadEndpoint:
                      '/payment-management/staff-salary/bulk-import/upload',
                  exportEndpoint: '/payment-management/staff-salary/export',
                  templateBaseFileName: 'staff_salary_structures_template',
                  exportBaseFileName: 'staff_salary_structures_export',
                  extraFormFields: {'entity': 'structures'},
                  extraExportQuery: {'entity': 'structures'},
                  sampleCsvText:
                      'Staff Email,Employee ID,Basic Pay,HRA,DA,TA,Special Allowance,Medical Allowance,PF Deduction,TDS,Professional Tax,Insurance Deduction,Bank Name,Account Number,IFSC Code,PAN Number,Payment Mode\nramesh@shamiit.com,,45000,18000,4500,3000,5000,1500,3600,2500,200,500,HDFC Bank,50100456789123,HDFC0001234,ABCDE1234F,Direct Bank Transfer (NEFT/RTGS)',
                ),
                BulkTransferEntityConfig(
                  key: 'payouts',
                  label: 'Monthly Payouts',
                  templateEndpoint: '/payment-management/staff-salary/template',
                  uploadEndpoint:
                      '/payment-management/staff-salary/bulk-import/upload',
                  exportEndpoint: '/payment-management/staff-salary/export',
                  templateBaseFileName: 'staff_salary_payouts_template',
                  exportBaseFileName: 'staff_salary_roster_export',
                  extraFormFields: const {'entity': 'payouts'},
                  extraExportQuery: {'entity': 'roster', 'month_str': monthStr},
                  sampleCsvText:
                      'Staff Email,Employee ID,Month,Bonus,Other Deductions,Payment Status,Payment Mode,Transaction Reference,Remarks\nramesh@shamiit.com,,2026-11,2500,0,Paid,Direct Bank Transfer (NEFT/RTGS),NEFT-001,Monthly salary',
                ),
              ],
              onImportSuccess: () =>
                  ref.read(staffSalaryProvider.notifier).loadAllData(),
            ),
          );
        } else if (val == 'export_csv') {
          ref.read(staffSalaryProvider.notifier).exportCsv();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('Downloading Staff Salary CSV...'),
                backgroundColor: Color(0xFF16A34A)),
          );
        } else if (val == 'refresh') {
          ref.read(staffSalaryProvider.notifier).loadAllData();
        }
      },
    );
  }
}
