import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:edu_shamiit_core/widgets/bulk_data_transfer_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../providers/permission_provider.dart';
import '../../../../providers/role_provider.dart';
import '../../providers/student_fee_provider.dart';
import '../shared/notification_channel_selector.dart';
import 'dialogs/generate_student_invoice_dialog.dart';
import 'dialogs/bulk_and_scheduled_invoice_dialog.dart';
import 'dialogs/collect_student_payment_dialog.dart';
import 'dialogs/edit_student_fee_structure_dialog.dart';

class StudentFeeFilterBar extends ConsumerWidget {
  const StudentFeeFilterBar({super.key});

  static const List<String> _subTabPermissionKeys = [
    'fee_management.screen.student_fees.tab.all_fees.view',
    'fee_management.screen.student_fees.tab.paid.view',
    'fee_management.screen.student_fees.tab.partial.view',
    'fee_management.screen.student_fees.tab.pending.view',
    'fee_management.screen.student_fees.tab.overdue.view',
    'fee_management.screen.student_fees.tab.advance_credit.view',
    'fee_management.screen.student_fees.tab.fee_structure.view',
    'fee_management.screen.student_fees.tab.invoices.view',
    'fee_management.screen.student_fees.tab.payments.view',
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(studentFeeProvider);
    final notifier = ref.read(studentFeeProvider.notifier);
    final perm = ref.watch(permissionProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final kpis = state.kpis;
    final canCreate = perm.canCreate('fee_management.screen.student_fees');
    final canUpdate = perm.canUpdate('fee_management.screen.student_fees');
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
          notifier.setSubTab(2, statusFilter: 'Partial');
        } else if (fallback == 3) {
          notifier.setSubTab(3, statusFilter: 'Pending');
        } else if (fallback == 4) {
          notifier.setSubTab(4, statusFilter: 'Overdue');
        } else if (fallback == 5) {
          notifier.setSubTab(5, statusFilter: 'Overpaid');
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
                  title: 'All Fees',
                  count: '${kpis.totalStudents}',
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
                  count: '${kpis.paidStudentsCount}',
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
                  title: 'Partial',
                  count: '${kpis.partialStudentsCount}',
                  isSelected: state.subTab == 2,
                  badgeColor: const Color(0xFFD97706),
                  onTap: () {
                    notifier.setSubTab(2, statusFilter: 'Partial');
                  },
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
              ],
              if (visibleTabIndices.contains(3)) ...[
                _buildSubTab(
                  context,
                  title: 'Pending',
                  count: '${kpis.pendingStudentsCount}',
                  isSelected: state.subTab == 3,
                  badgeColor: const Color(0xFF64748B),
                  onTap: () {
                    notifier.setSubTab(3, statusFilter: 'Pending');
                  },
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
              ],
              if (visibleTabIndices.contains(4)) ...[
                _buildSubTab(
                  context,
                  title: 'Overdue',
                  count: '${kpis.overdueStudentsCount}',
                  isSelected: state.subTab == 4,
                  badgeColor: const Color(0xFFDC2626),
                  onTap: () {
                    notifier.setSubTab(4, statusFilter: 'Overdue');
                  },
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
              ],
              if (visibleTabIndices.contains(5)) ...[
                _buildSubTab(
                  context,
                  title: 'Advance / Credit',
                  count: '${kpis.overpaidStudentsCount}',
                  isSelected: state.subTab == 5,
                  badgeColor: Theme.of(context).colorScheme.primary,
                  onTap: () {
                    notifier.setSubTab(5, statusFilter: 'Overpaid');
                  },
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
              ],
              if (visibleTabIndices.contains(6)) ...[
                _buildSubTab(
                  context,
                  title: 'Fee Structure',
                  count:
                      '${kpis.feeStructuresCount > 0 ? kpis.feeStructuresCount : state.feeStructures.length}',
                  isSelected: state.subTab == 6,
                  badgeColor: const Color(0xFF8B5CF6),
                  onTap: () {
                    notifier.setSubTab(6);
                  },
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
              ],
              if (visibleTabIndices.contains(7)) ...[
                _buildSubTab(
                  context,
                  title: 'Invoices',
                  count:
                      '${kpis.invoicesCount > 0 ? kpis.invoicesCount : state.invoicesList.length}',
                  isSelected: state.subTab == 7,
                  badgeColor: Theme.of(context).colorScheme.primary,
                  onTap: () {
                    notifier.setSubTab(7);
                  },
                  isDark: isDark,
                ),
                const SizedBox(width: 8),
              ],
              if (visibleTabIndices.contains(8))
                _buildSubTab(
                  context,
                  title: state.pendingVerificationCount > 0
                      ? 'Payments • ${state.pendingVerificationCount} Verify'
                      : 'Payments',
                  count:
                      '${kpis.paymentsCount > 0 ? kpis.paymentsCount : state.paymentsList.length}',
                  isSelected: state.subTab == 8,
                  badgeColor: state.pendingVerificationCount > 0
                      ? const Color(0xFFD97706)
                      : const Color(0xFF059669),
                  onTap: () {
                    notifier.setSubTab(8);
                  },
                  isDark: isDark,
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. Bulk Selection Action Toolbar (Appears when rows are checked)
        if (state.selectedStudentIds.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: Theme.of(context)
                  .colorScheme
                  .primary
                  .withValues(alpha: isDark ? 0.25 : 0.12),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                  color: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.4)),
            ),
            child: Row(
              children: [
                Icon(Icons.check_circle_outline_rounded,
                    size: 18, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  '${state.selectedStudentIds.length} Students Selected',
                  style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: Theme.of(context).colorScheme.primary),
                ),
                const Spacer(),
                if (canUpdate) ...[
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.primary,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(Icons.notifications_active_outlined,
                        size: 16),
                    label: const Text('Send Reminders',
                        style: TextStyle(fontSize: 12)),
                    onPressed: () async {
                      final picked = await showNotificationChannelPickerDialog(
                        context,
                        title: 'Queue Bulk Fee Reminders',
                        subtitle:
                            'Dispatch fee reminders to selected students & parents through Announcements > Message Queue.',
                      );
                      if (picked == null) return;
                      final ok = await notifier.executeBulkAction(
                        'send_reminder',
                        notifyChannels: picked.channels,
                        customMessage: picked.customMessage,
                      );
                      if (context.mounted && ok) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                              content: Text(
                                  'Payment reminders queued via ${picked.channels.join(", ")}!'),
                              backgroundColor: const Color(0xFF16A34A)),
                        );
                      }
                    },
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF16A34A),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(Icons.done_all_rounded, size: 16),
                    label:
                        const Text('Mark Paid', style: TextStyle(fontSize: 12)),
                    onPressed: () async {
                      final ok = await notifier.executeBulkAction('mark_paid');
                      if (ok && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                              content:
                                  Text('Selected invoices marked as Paid!'),
                              backgroundColor: Color(0xFF16A34A)),
                        );
                      }
                    },
                  ),
                  const SizedBox(width: 8),
                ],
                TextButton(
                  onPressed: () => notifier.toggleSelectAll(false),
                  child: const Text('Clear Selection',
                      style: TextStyle(fontSize: 12, color: Color(0xFFDC2626))),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // 3. Search and Dynamic Filter Bar
        LayoutBuilder(
          builder: (context, constraints) {
            final isNarrow = constraints.maxWidth < 700;

            if (isNarrow) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildSearchField(state, notifier, isDark),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                          child: _buildClassDropdown(state, notifier, isDark)),
                      const SizedBox(width: 8),
                      Expanded(
                          child: _buildStatusDropdown(state, notifier, isDark)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (canCreate)
                    Row(
                      children: [
                        Expanded(
                            child: _buildBulkAndScheduleButton(
                                context, ref, isDark)),
                        const SizedBox(width: 8),
                        Expanded(
                            child: _buildActionButton(
                                context, ref, state, isDark)),
                        const SizedBox(width: 6),
                        _buildMoreMenu(context, ref, isDark),
                      ],
                    )
                  else
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [_buildMoreMenu(context, ref, isDark)],
                    ),
                ],
              );
            }

            return Row(
              children: [
                Expanded(
                  flex: 3,
                  child: _buildSearchField(state, notifier, isDark),
                ),
                const SizedBox(width: 10),
                _buildClassDropdown(state, notifier, isDark),
                const SizedBox(width: 10),
                _buildStatusDropdown(state, notifier, isDark),
                if (canCreate) ...[
                  const SizedBox(width: 10),
                  _buildBulkAndScheduleButton(context, ref, isDark),
                  const SizedBox(width: 8),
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
    final effectiveBadgeColor =
        badgeColor ?? Theme.of(context).colorScheme.primary;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? (isDark
                  ? const Color(0xFF1E3A8A).withValues(alpha: 0.5)
                  : const Color(0xFFDBEAFE))
              : (isDark ? const Color(0xFF1E293B) : Colors.white),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected
                ? Theme.of(context).colorScheme.primary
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
                    ? (isDark ? Colors.white : const Color(0xFF1E40AF))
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
      StudentFeeState state, StudentFeeNotifier notifier, bool isDark) {
    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
      ),
      child: TextField(
        style: TextStyle(
            fontSize: 13,
            color: isDark ? Colors.white : const Color(0xFF0F172A)),
        decoration: InputDecoration(
          hintText: 'Search student name, roll number, invoice...',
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
        onChanged: notifier.setSearchQuery,
      ),
    );
  }

  Widget _buildClassDropdown(
      StudentFeeState state, StudentFeeNotifier notifier, bool isDark) {
    final classes = {'All Classes', ...state.classesList}.toList();
    final effectiveClass = classes.contains(state.selectedClass)
        ? state.selectedClass
        : 'All Classes';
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
          key: ValueKey('fee_filter_class_$effectiveClass'),
          value: effectiveClass,
          dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.white : const Color(0xFF0F172A)),
          items: classes
              .map((c) => DropdownMenuItem(value: c, child: Text(c)))
              .toList(),
          onChanged: (val) {
            if (val != null) notifier.setClassFilter(val);
          },
        ),
      ),
    );
  }

  Widget _buildStatusDropdown(
      StudentFeeState state, StudentFeeNotifier notifier, bool isDark) {
    const statuses = [
      'All Status',
      'Paid',
      'Partial',
      'Pending',
      'Overdue',
      'Overpaid',
      'Unbilled'
    ];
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
          key: ValueKey('fee_filter_status_$effectiveStatus'),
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

  Widget _buildActionButton(
      BuildContext context, WidgetRef ref, StudentFeeState state, bool isDark) {
    String label = 'Generate Invoice';
    IconData icon = Icons.add_rounded;
    VoidCallback onTap = () {
      showDialog(
        context: context,
        builder: (ctx) => const GenerateStudentInvoiceDialog(),
      );
    };

    if (state.subTab == 6) {
      label = 'Add Fee Structure';
      icon = Icons.rule_rounded;
      onTap = () {
        showDialog(
          context: context,
          builder: (ctx) => const EditStudentFeeStructureDialog(),
        );
      };
    } else if (state.subTab == 7) {
      label = 'Generate Invoice';
      icon = Icons.receipt_long_rounded;
      onTap = () {
        showDialog(
          context: context,
          builder: (ctx) => const GenerateStudentInvoiceDialog(),
        );
      };
    } else if (state.subTab == 8) {
      label = 'Collect Payment';
      icon = Icons.payment_rounded;
      onTap = () {
        showDialog(
          context: context,
          builder: (ctx) => const CollectStudentPaymentDialog(),
        );
      };
    }

    return ElevatedButton.icon(
      style: ElevatedButton.styleFrom(
        backgroundColor: Theme.of(context).colorScheme.primary,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        elevation: 0,
      ),
      icon: Icon(icon, size: 18),
      label: Text(
        label,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      onPressed: onTap,
    );
  }

  Widget _buildBulkAndScheduleButton(
      BuildContext context, WidgetRef ref, bool isDark) {
    return ElevatedButton.icon(
      style: ElevatedButton.styleFrom(
        backgroundColor: Theme.of(context).colorScheme.primary,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        elevation: 0,
      ),
      icon: const Icon(Icons.schedule_send_rounded, size: 17),
      label: const Text(
        'Bulk & Scheduling',
        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      onPressed: () {
        showDialog(
          context: context,
          builder: (ctx) => const BulkAndScheduledInvoiceDialog(),
        );
      },
    );
  }

  Widget _buildMoreMenu(BuildContext context, WidgetRef ref, bool isDark) {
    final canCreate =
        ref.watch(permissionProvider).canCreate('fee_management.screen.student_fees');
    return PopupMenuButton<String>(
      icon: Icon(
        Icons.more_vert_rounded,
        size: 20,
        color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
      ),
      color: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      itemBuilder: (ctx) => [
        if (canCreate) ...[
          PopupMenuItem(
            value: 'bulk_invoice',
            child: Row(
              children: [
                Icon(Icons.dynamic_feed_rounded,
                    size: 18, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 8),
                const Text('Bulk Generate Invoices',
                    style: TextStyle(fontSize: 13)),
              ],
            ),
          ),
          PopupMenuItem(
            value: 'scheduled_rules',
            child: Row(
              children: [
                Icon(Icons.schedule_send_rounded,
                    size: 18, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 8),
                const Text('Invoice Automation & Rules',
                    style: TextStyle(fontSize: 13)),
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
        const PopupMenuItem(
          value: 'export_csv',
          child: Row(
            children: [
              Icon(Icons.file_download_outlined,
                  size: 18, color: Color(0xFF059669)),
              SizedBox(width: 8),
              Text('Export Roster to CSV', style: TextStyle(fontSize: 13)),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'refresh',
          child: Row(
            children: [
              Icon(Icons.refresh_rounded, size: 18, color: Color(0xFF16A34A)),
              SizedBox(width: 8),
              Text('Refresh Records', style: TextStyle(fontSize: 13)),
            ],
          ),
        ),
      ],
      onSelected: (val) {
        if (val == 'bulk_invoice') {
          showDialog(
            context: context,
            builder: (ctx) =>
                const BulkAndScheduledInvoiceDialog(initialTab: 0),
          );
        } else if (val == 'scheduled_rules') {
          showDialog(
            context: context,
            builder: (ctx) =>
                const BulkAndScheduledInvoiceDialog(initialTab: 1),
          );
        } else if (val == 'bulk_upload_export') {
          final acadYear = ref.read(studentFeeProvider).selectedAcademicYear;
          showDialog(
            context: context,
            builder: (_) => BulkDataTransferDialog(
              title: 'Student Fees — Bulk Upload & Export',
              subtitle:
                  'Import or export Fee Structures and Student Invoices tagged to your institute.',
              icon: Icons.school_rounded,
              accentColor: Theme.of(context).colorScheme.primary,
              entities: [
                BulkTransferEntityConfig(
                  key: 'structures',
                  label: 'Fee Structures',
                  templateEndpoint: '/payment-management/student-fees/template',
                  uploadEndpoint:
                      '/payment-management/student-fees/bulk-import/upload',
                  exportEndpoint: '/payment-management/student-fees/export',
                  templateBaseFileName: 'student_fee_structures_template',
                  exportBaseFileName: 'student_fee_structures_export',
                  extraFormFields: const {'entity': 'structures'},
                  extraExportQuery: {
                    'entity': 'structures',
                    'academic_year': acadYear
                  },
                  sampleCsvText:
                      'Fee Name,Fee Type,Class Grade,Section Name,Frequency Type,Billing Cycle,Amount,Due Day,Grace Period Days,Late Fine Amount,Late Fine Type,Academic Year,Mandatory,Refundable,Description\nTuition Fee Class 10,Tuition,10,All Sections,Monthly,Monthly,4500,10,5,100,FLAT,$acadYear,true,false,Monthly tuition fee',
                ),
                BulkTransferEntityConfig(
                  key: 'invoices',
                  label: 'Student Invoices',
                  templateEndpoint: '/payment-management/student-fees/template',
                  uploadEndpoint:
                      '/payment-management/student-fees/bulk-import/upload',
                  exportEndpoint: '/payment-management/student-fees/export',
                  templateBaseFileName: 'student_fee_invoices_template',
                  exportBaseFileName: 'student_fee_invoices_export',
                  extraFormFields: const {'entity': 'invoices'},
                  extraExportQuery: {
                    'entity': 'invoices',
                    'academic_year': acadYear
                  },
                  sampleCsvText:
                      'Student Email,Admission Number,Roll Number,Title,Fee Type,Fee Plan,Academic Year,Amount,Due Date,Notes\naarav@shamiit.com,,,Term 1 Tuition,Tuition,Quarterly,$acadYear,12500,2026-07-10,Q1 Fee',
                ),
              ],
              onImportSuccess: () =>
                  ref.read(studentFeeProvider.notifier).loadAllData(),
            ),
          );
        } else if (val == 'export_csv') {
          ref.read(studentFeeProvider.notifier).exportCsv();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('Downloading Student Fees CSV...'),
                backgroundColor: Color(0xFF16A34A)),
          );
        } else if (val == 'refresh') {
          ref.read(studentFeeProvider.notifier).loadAllData();
        }
      },
    );
  }
}
