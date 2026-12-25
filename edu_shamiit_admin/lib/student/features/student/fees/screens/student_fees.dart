import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:url_launcher/url_launcher.dart';
import 'package:edu_shamiit_core/constants/app_fonts.dart';
import 'package:edu_shamiit_core/theme/responsive_dialog_padding.dart';
import 'package:edu_shamiit_core/utils/responsive.dart';
import 'package:edu_shamiit_core/utils/date_formatter.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:edu_shamiit_core/screens/library/widgets/dialogs/premium_date_range_dialog.dart';
import 'package:edu_shamiit_core/widgets/pagination/app_pagination_bar.dart';
import 'package:edu_shamiit_core/widgets/upi_qr_code_view.dart';
import 'package:edu_shamiit_core/services/system_lookup_service.dart';
import 'package:edu_shamiit_admin/student/core/providers/student_fees_provider.dart';
import 'package:edu_shamiit_core/utils/nav_helper.dart';
import 'package:edu_shamiit_admin/student/core/utils/download_helper_stub.dart'
    if (dart.library.js) 'package:edu_shamiit_admin/student/core/utils/download_helper_web.dart'
    if (dart.library.io) 'package:edu_shamiit_admin/student/core/utils/download_helper_mobile.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
class StudentFees extends ConsumerStatefulWidget {
  final String? initialInvoiceId;
  const StudentFees({super.key, this.initialInvoiceId});

  @override
  ConsumerState<StudentFees> createState() => _StudentFeesState();
}

class _StudentFeesState extends ConsumerState<StudentFees> {
  final TextEditingController _searchController = TextEditingController();
  bool _showCategoryBreakdown = true;
  int _page = 1;
  int _pageSize = 10;
  bool _handledInitialInvoice = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await ref.read(studentFeesProvider.notifier).fetchPortal(forceRefresh: true);
      final invId = widget.initialInvoiceId?.trim() ?? '';
      if (mounted && !_handledInitialInvoice && invId.isNotEmpty) {
        _handledInitialInvoice = true;
        final st = ref.read(studentFeesProvider);
        final notifier = ref.read(studentFeesProvider.notifier);
        final match = st.invoices.where((i) => i.id == invId).firstOrNull ??
            st.pendingInvoices.where((i) => i.id == invId).firstOrNull;
        if (match != null) {
          _showInvoiceDetailDialog(context, match, st, notifier);
        }
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _fmtCurrency(num value) {
    final d = value.toDouble();
    final hasPaise = (d * 100).round() % 100 != 0;
    if (hasPaise) {
      return '₹ ${NumberFormat('#,##,##0.00').format(d)}';
    }
    return '₹ ${NumberFormat('#,##,##0').format(d.round())}';
  }

  String _fmtDate(String? raw) {
    if (raw == null || raw.isEmpty) return '-';
    return DateFormatter.formatDate(raw, fallback: raw.length >= 10 ? raw.substring(0, 10) : raw);
  }

  IconData _feeTypeIcon(String feeType) {
    final lower = feeType.toLowerCase();
    if (lower.contains('transport') || lower.contains('bus')) return Icons.directions_bus_rounded;
    if (lower.contains('hostel') || lower.contains('mess')) return Icons.apartment_rounded;
    if (lower.contains('lab') || lower.contains('science')) return Icons.science_rounded;
    if (lower.contains('library')) return Icons.local_library_rounded;
    if (lower.contains('exam')) return Icons.assignment_rounded;
    if (lower.contains('sport')) return Icons.sports_soccer_rounded;
    if (lower.contains('tuition')) return Icons.school_rounded;
    return Icons.receipt_long_rounded;
  }

  Color _statusFg(String status) {
    switch (status.toLowerCase().trim()) {
      case 'paid':
      case 'success':
      case 'completed':
      case 'verified_success':
        return const Color(0xFF047857);
      case 'overpaid':
        return const Color(0xFF4338CA);
      case 'partial':
      case 'waiting_confirmation':
      case 'pending_manual_verification':
        return const Color(0xFFB45309);
      case 'overdue':
      case 'failed':
      case 'rejected':
        return const Color(0xFFDC2626);
      case 'refunded':
        return const Color(0xFF7C3AED);
      default:
        return const Color(0xFF0369A1);
    }
  }

  Color _statusBg(String status) {
    switch (status.toLowerCase().trim()) {
      case 'paid':
      case 'success':
      case 'completed':
      case 'verified_success':
        return const Color(0xFFD1FAE5);
      case 'overpaid':
        return const Color(0xFFE0E7FF);
      case 'partial':
      case 'waiting_confirmation':
      case 'pending_manual_verification':
        return const Color(0xFFFEF3C7);
      case 'overdue':
      case 'failed':
      case 'rejected':
        return const Color(0xFFFEE2E2);
      case 'refunded':
        return const Color(0xFFEDE9FE);
      default:
        return const Color(0xFFE0F2FE);
    }
  }

  String _humanStatus(String raw) {
    switch (raw.toUpperCase().trim()) {
      case 'PENDING_MANUAL_VERIFICATION':
        return 'Pending UTR Review';
      case 'WAITING_CONFIRMATION':
        return 'Waiting UPI Confirm';
      case 'VERIFIED_SUCCESS':
        return 'Verified';
      default:
        return raw;
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(studentFeesProvider);
    final notifier = ref.read(studentFeesProvider.notifier);
    final isWide = MediaQuery.of(context).size.width >= 960;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0B1120) : const Color(0xFFF1F5F9),
      body: Column(
        children: [
          _buildHeader(context, state, notifier, isWide),
          if (state.isLoading && state.invoices.isNotEmpty)
            const LinearProgressIndicator(
              minHeight: 2.5,
              backgroundColor: Colors.transparent,
              valueColor: AlwaysStoppedAnimation(Color(0xFF059669)),
            ),
          Expanded(
            child: state.isLoading && state.invoices.isEmpty && state.feeStructureHeads.isEmpty
                ? const Center(
                    child: CircularProgressIndicator(color: Color(0xFF059669)),
                  )
                : state.error != null && state.invoices.isEmpty
                    ? _buildErrorState(state.error!, () => notifier.fetchPortal(forceRefresh: true))
                    : RefreshIndicator(
                        color: const Color(0xFF059669),
                        onRefresh: () => notifier.fetchPortal(forceRefresh: true),
                        child: SingleChildScrollView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(isWide ? 24 : 14, 18, isWide ? 24 : 14, 32),
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 1440),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _buildKpiStrip(context, state, notifier),
                                  const SizedBox(height: 16),
                                  if (state.summary.advanceAmount > 0) ...[
                                    _buildWalletHighlightBanner(context, state, notifier),
                                    const SizedBox(height: 14),
                                  ],
                                  if (state.summary.waitingVerificationCount > 0) ...[
                                    _buildVerificationBanner(state, notifier),
                                    const SizedBox(height: 14),
                                  ],
                                  if (state.categoryBreakdown.isNotEmpty) ...[
                                    _buildCategoryStrip(state, notifier),
                                    const SizedBox(height: 16),
                                  ],
                                  _buildScopeTabs(state, notifier),
                                  const SizedBox(height: 14),
                                  if (state.scopeTab != 'STRUCTURE' && state.scopeTab != 'LEDGER') ...[
                                    _buildFilterBar(context, state, notifier, isWide),
                                    const SizedBox(height: 12),
                                  ],
                                  if (state.selectedInvoiceIds.isNotEmpty &&
                                      state.scopeTab != 'RECEIPTS' &&
                                      state.scopeTab != 'STRUCTURE' &&
                                      state.scopeTab != 'LEDGER') ...[
                                    _buildSelectionActionBar(context, state, notifier),
                                    const SizedBox(height: 12),
                                  ],
                                  _buildMainWorkspace(context, state, notifier, isWide),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    StudentFeesState state,
    StudentFeesNotifier notifier,
    bool isWide,
  ) {
    final s = state.summary;
    final yearOptions = <String>{'All Years', ...state.academicYears}.toList();

    final showBack = shouldShowScreenBackButton(context);
    final shellBar = hasShellTopBar(context);

    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(
        isWide ? 24 : 14,
        shellBar ? 12 : Responsive.headerTopPadding(context) + 12,
        isWide ? 24 : 14,
        shellBar ? 12 : 16,
      ),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF064E3B), Color(0xFF047857), Color(0xFF059669)],
        ),
        boxShadow: [
          BoxShadow(color: Color(0x1F064E3B), blurRadius: 14, offset: Offset(0, 4)),
        ],
      ),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          spacing: 12,
          runSpacing: 10,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (!shellBar || showBack || s.advanceAmount > 0)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (showBack) ...[
                    IconButton(
                      icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                      tooltip: 'Back to Dashboard',
                      onPressed: () => safeGoBack(context, '/student/dashboard'),
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (!shellBar) ...[
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
                      ),
                      child: const Icon(Icons.account_balance_wallet_rounded, color: Colors.white, size: 22),
                    ),
                    const SizedBox(width: 12),
                    const Text(
                      'Fees & Payments',
                      style: TextStyle(
                        fontFamily: AppFonts.heading,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ],
                  if (s.advanceAmount > 0) ...[
                    if (!shellBar) const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFF7C3AED),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.savings_rounded, size: 13, color: Colors.white),
                          const SizedBox(width: 5),
                          Text(
                            'Wallet ${_fmtCurrency(s.advanceAmount)}',
                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  // Academic Year Dropdown
                  Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: yearOptions.contains(state.academicYearFilter)
                            ? state.academicYearFilter
                            : 'All Years',
                        dropdownColor: const Color(0xFF064E3B),
                        iconEnabledColor: Colors.white,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white),
                        items: yearOptions
                            .map((y) => DropdownMenuItem(value: y, child: Text('AY $y')))
                            .toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() => _page = 1);
                            notifier.setAcademicYearFilter(val);
                          }
                        },
                      ),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _exportCsvStatement(state),
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: const Text('Export CSV', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(color: Colors.white.withValues(alpha: 0.45)),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                  IconButton(
                    onPressed: () => notifier.fetchPortal(forceRefresh: true),
                    icon: const Icon(Icons.refresh_rounded, color: Colors.white, size: 20),
                    tooltip: 'Sync with Admin Fee Ledger',
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.15),
                    ),
                  ),
                  if (s.advanceAmount > 0 && s.balanceAmount > 0)
                    ElevatedButton.icon(
                      onPressed: state.isSubmittingPayment
                          ? null
                          : () => _confirmAdvanceSettle(context, notifier, s.advanceAmount),
                      icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                      label: Text(
                        'Apply Advance (${_fmtCurrency(s.advanceAmount)})',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF4F46E5),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  if (state.settings.allowStudentSelfPay)
                    ElevatedButton.icon(
                      onPressed: () => _openPayDialog(
                        context,
                        invoices: state.pendingInvoices,
                        defaultAmount: s.balanceAmount > 0 ? s.balanceAmount : 1000.0,
                        title: s.balanceAmount > 0 ? 'Pay Total Outstanding Dues' : 'Add Advance Credit to Wallet',
                      ),
                      icon: Icon(s.balanceAmount > 0 ? Icons.payment_rounded : Icons.savings_rounded, size: 16),
                      label: Text(
                        s.balanceAmount > 0 ? 'Pay All Dues (${_fmtCurrency(s.balanceAmount)})' : 'Add to Wallet',
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: const Color(0xFF065F46),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildKpiStrip(
    BuildContext context,
    StudentFeesState state,
    StudentFeesNotifier notifier,
  ) {
    final s = state.summary;
    final cards = [
      _KpiCardData(
        title: 'Total Billed',
        value: _fmtCurrency(s.totalBilled),
        subtitle: s.totalConcessions > 0
            ? '${s.invoicesCount} invoices • ${_fmtCurrency(s.totalConcessions)} concession'
            : '${s.invoicesCount} invoices issued',
        icon: Icons.receipt_long_rounded,
        color: const Color(0xFF2563EB),
        onTap: () => notifier.setScopeTab('ALL'),
      ),
      _KpiCardData(
        title: 'Total Paid',
        value: _fmtCurrency(s.totalPaid),
        subtitle: '${s.collectionRate.toStringAsFixed(1)}% cleared • ${s.paymentsCount} receipts',
        icon: Icons.verified_rounded,
        color: const Color(0xFF059669),
        progress: (s.collectionRate / 100.0).clamp(0.0, 1.0),
        onTap: () => notifier.setScopeTab('RECEIPTS'),
      ),
      _KpiCardData(
        title: 'Pending Balance',
        value: _fmtCurrency(s.balanceAmount),
        subtitle: '${s.pendingCount + s.partialCount + s.overdueCount} open invoices due',
        icon: Icons.account_balance_wallet_outlined,
        color: s.balanceAmount > 0 ? const Color(0xFFD97706) : const Color(0xFF059669),
        onTap: () => notifier.setScopeTab('DUE'),
      ),
      _KpiCardData(
        title: 'Overdue Amount',
        value: _fmtCurrency(s.overdueAmount),
        subtitle: s.overdueCount > 0 ? '${s.overdueCount} past due date!' : 'Zero overdue dues',
        icon: Icons.warning_amber_rounded,
        color: s.overdueCount > 0 ? const Color(0xFFDC2626) : const Color(0xFF64748B),
        onTap: () {
          notifier.setScopeTab('DUE');
          notifier.setStatusFilter(s.overdueCount > 0 ? 'Overdue' : 'ALL');
        },
      ),
      _KpiCardData(
        title: 'Advance / Wallet',
        value: _fmtCurrency(s.advanceAmount),
        subtitle: s.totalRefunded > 0
            ? 'Refunded: ${_fmtCurrency(s.totalRefunded)}'
            : (s.advanceAmount > 0 ? 'Available for auto-settle' : 'No unallocated surplus'),
        icon: Icons.savings_rounded,
        color: const Color(0xFF7C3AED),
        onTap: () => notifier.setScopeTab('LEDGER'),
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final cols = w >= 1120 ? 5 : (w >= 720 ? 3 : 2);
        const spacing = 12.0;
        final itemW = (w - spacing * (cols - 1)) / cols;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: cards
              .map((c) => SizedBox(width: itemW, child: _buildKpiCard(c)))
              .toList(),
        );
      },
    );
  }

  Widget _buildKpiCard(_KpiCardData c) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      onTap: c.onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF111827) : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isDark ? const Color(0xFF1F2937) : const Color(0xFFE2E8F0),
          ),
          boxShadow: [
            if (!isDark)
              const BoxShadow(
                color: Color(0x0A0F172A),
                blurRadius: 8,
                offset: Offset(0, 2),
              ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    c.title,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    color: c.color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(c.icon, size: 17, color: c.color),
                ),
              ],
            ),
            const SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                c.value,
                maxLines: 1,
                style: TextStyle(
                  fontFamily: AppFonts.heading,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
            ),
            const SizedBox(height: 6),
            if (c.progress != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: c.progress,
                  minHeight: 5,
                  backgroundColor:
                      isDark ? const Color(0xFF1F2937) : const Color(0xFFE2E8F0),
                  valueColor: AlwaysStoppedAnimation(c.color),
                ),
              ),
              const SizedBox(height: 5),
            ],
            Text(
              c.subtitle,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: c.color,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWalletHighlightBanner(
    BuildContext context,
    StudentFeesState state,
    StudentFeesNotifier notifier,
  ) {
    final adv = state.summary.advanceAmount;
    final hasDue = state.summary.balanceAmount > 0;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFEEF2FF), Color(0xFFF5F3FF)],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFC4B5FD)),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF7C3AED).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.account_balance_wallet_rounded, color: Color(0xFF6D28D9), size: 20),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Student Wallet Balance: ${_fmtCurrency(adv)}',
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Color(0xFF4C1D95)),
                  ),
                  const Text(
                    'Overpayment surplus is safely stored in your Wallet and automatically adjusted against your next fee invoice.',
                    style: TextStyle(fontSize: 11.5, color: Color(0xFF5B21B6)),
                  ),
                ],
              ),
            ],
          ),
          if (hasDue)
            ElevatedButton.icon(
              onPressed: state.isSubmittingPayment
                  ? null
                  : () => _confirmAdvanceSettle(context, notifier, adv),
              icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
              label: const Text('Apply Wallet to Open Dues', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF6D28D9),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildVerificationBanner(StudentFeesState state, StudentFeesNotifier notifier) {
    final cnt = state.summary.waitingVerificationCount;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFCD34D)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.hourglass_top_rounded, color: Color(0xFFB45309), size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Wrap(
              spacing: 10,
              runSpacing: 4,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '$cnt payment${cnt == 1 ? ' is' : 's are'} awaiting finance / UPI UTR verification. Balances update automatically once verified by Admin.',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF92400E)),
                ),
                TextButton(
                  onPressed: () {
                    notifier.setScopeTab('RECEIPTS');
                    notifier.setPaymentStatusFilter('WAITING');
                  },
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  child: const Text('View Pending Receipts', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryStrip(StudentFeesState state, StudentFeesNotifier notifier) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.donut_large_rounded, size: 17, color: Color(0xFF059669)),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Fee Head Breakdown',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      'Tap any category to filter invoices',
                      style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              TextButton.icon(
                onPressed: () => setState(() => _showCategoryBreakdown = !_showCategoryBreakdown),
                icon: Icon(_showCategoryBreakdown ? Icons.expand_less : Icons.expand_more, size: 18),
                label: Text(_showCategoryBreakdown ? 'Collapse' : 'Expand', style: const TextStyle(fontSize: 12)),
              ),
            ],
          ),
          if (_showCategoryBreakdown) ...[
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: state.categoryBreakdown.map((cat) {
                  final selected = state.feeTypeFilter.toLowerCase() == cat.feeType.toLowerCase();
                  final pct = cat.totalBilled > 0 ? (cat.paidAmount / cat.totalBilled).clamp(0.0, 1.0) : 0.0;
                  return Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: InkWell(
                      onTap: () {
                        notifier.setScopeTab('ALL');
                        notifier.setFeeTypeFilter(selected ? 'ALL' : cat.feeType);
                        setState(() => _page = 1);
                      },
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: 215,
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: selected ? const Color(0xFFECFDF5) : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: selected ? const Color(0xFF059669) : const Color(0xFFE2E8F0),
                            width: selected ? 1.5 : 1.0,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(_feeTypeIcon(cat.feeType), size: 15, color: const Color(0xFF059669)),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    cat.feeType,
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Text(
                                  '${cat.count}',
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Paid ${_fmtCurrency(cat.paidAmount)}',
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF047857), fontWeight: FontWeight.w600),
                                ),
                                Text(
                                  cat.balanceAmount > 0 ? 'Due ${_fmtCurrency(cat.balanceAmount)}' : 'Cleared',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: cat.balanceAmount > 0 ? const Color(0xFFDC2626) : const Color(0xFF047857),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: pct,
                                minHeight: 4,
                                backgroundColor: const Color(0xFFE2E8F0),
                                valueColor: const AlwaysStoppedAnimation(Color(0xFF059669)),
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
          ],
        ],
      ),
    );
  }

  Widget _buildScopeTabs(StudentFeesState state, StudentFeesNotifier notifier) {
    final s = state.summary;
    final dueCount = s.overdueCount + s.pendingCount + s.partialCount;
    final adjCount = state.concessions.length + state.penalties.length + state.refunds.length;

    final tabs = [
      ('ALL', 'All Invoices', state.invoices.length, const Color(0xFF2563EB)),
      ('DUE', 'Pending & Overdue', dueCount, const Color(0xFFDC2626)),
      ('PARTIAL', 'Partial', s.partialCount, const Color(0xFFD97706)),
      ('PAID', 'Paid', s.paidCount, const Color(0xFF059669)),
      ('RECEIPTS', 'Payment Receipts', state.payments.length, const Color(0xFF0F766E)),
      ('STRUCTURE', 'Assigned Fee Structure', state.feeStructureHeads.length, const Color(0xFF7C3AED)),
      ('LEDGER', 'Concessions & Audit', adjCount + state.auditLogs.length, const Color(0xFF475569)),
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: tabs.map((t) {
          final isSelected = state.scopeTab == t.$1;
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: InkWell(
              onTap: () {
                notifier.setScopeTab(t.$1);
                setState(() => _page = 1);
              },
              borderRadius: BorderRadius.circular(10),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                decoration: BoxDecoration(
                  color: isSelected ? const Color(0xFF064E3B) : Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isSelected ? const Color(0xFF064E3B) : const Color(0xFFE2E8F0),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      t.$2,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: isSelected ? Colors.white : const Color(0xFF334155),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: isSelected ? Colors.white.withValues(alpha: 0.2) : t.$4.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${t.$3}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: isSelected ? Colors.white : t.$4,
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
    );
  }

  Widget _buildFilterBar(
    BuildContext context,
    StudentFeesState state,
    StudentFeesNotifier notifier,
    bool isWide,
  ) {
    final isReceipts = state.scopeTab == 'RECEIPTS';
    final statusOptions = isReceipts
        ? const ['ALL', 'SUCCESS', 'WAITING', 'FAILED']
        : const ['ALL', 'Overdue', 'Pending', 'Partial', 'Paid', 'Overpaid'];
    final feeTypeOptions = <String>{'ALL', ...state.feeTypes}.toList();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: isWide ? 280 : double.infinity,
            height: 40,
            child: TextField(
              controller: _searchController,
              onChanged: (v) {
                notifier.setSearchQuery(v);
                setState(() => _page = 1);
              },
              decoration: InputDecoration(
                hintText: isReceipts
                    ? 'Search receipt #, invoice #, UTR reference...'
                    : 'Search invoice #, title, fee head, receipt...',
                hintStyle: const TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
                prefixIcon: const Icon(Icons.search_rounded, size: 18, color: Color(0xFF64748B)),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded, size: 16),
                        onPressed: () {
                          _searchController.clear();
                          notifier.setSearchQuery('');
                          setState(() => _page = 1);
                        },
                      )
                    : null,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(9),
                  borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(9),
                  borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                ),
              ),
              style: const TextStyle(fontSize: 13),
            ),
          ),

          // Status filter
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: const Color(0xFFCBD5E1)),
            ),
            child: DropdownButtonHideUnderline(
              child: AppSearchableDropdown<String>.fromMenuItems(
                value: isReceipts
                    ? (statusOptions.contains(state.paymentStatusFilter) ? state.paymentStatusFilter : 'ALL')
                    : (statusOptions.contains(state.statusFilter) ? state.statusFilter : 'ALL'),
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                items: statusOptions.map((s) {
                  final label = s == 'ALL'
                      ? 'Status: All'
                      : (s == 'WAITING' ? 'Waiting Verification' : s);
                  return DropdownMenuItem(value: s, child: Text(label));
                }).toList(),
                onChanged: (v) {
                  if (v == null) return;
                  if (isReceipts) {
                    notifier.setPaymentStatusFilter(v);
                  } else {
                    notifier.setStatusFilter(v);
                  }
                  setState(() => _page = 1);
                },
              ),
            ),
          ),

          // Fee Type filter
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: const Color(0xFFCBD5E1)),
            ),
            child: DropdownButtonHideUnderline(
              child: AppSearchableDropdown<String>.fromMenuItems(
                value: feeTypeOptions.contains(state.feeTypeFilter) ? state.feeTypeFilter : 'ALL',
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                items: feeTypeOptions
                    .map((t) => DropdownMenuItem(value: t, child: Text(t == 'ALL' ? 'Category: All' : t)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) {
                    notifier.setFeeTypeFilter(v);
                    setState(() => _page = 1);
                  }
                },
              ),
            ),
          ),

          if (!isReceipts)
            OutlinedButton.icon(
              onPressed: () async {
                final res = await PremiumDateRangeDialog.show(
                  context,
                  firstDate: DateTime(2024),
                  lastDate: DateTime(2030),
                  initialDateRange: (state.fromDate != null && state.toDate != null)
                      ? DateTimeRange(start: state.fromDate!, end: state.toDate!)
                      : null,
                  title: 'Due Date Range',
                );
                if (res == null) return;
                if (res.isCleared) {
                  notifier.setDateRange(null, null);
                  setState(() => _page = 1);
                  return;
                }
                final picked = res.toDateTimeRange();
                if (picked != null) {
                  notifier.setDateRange(picked.start, picked.end);
                  setState(() => _page = 1);
                }
              },
              icon: const Icon(Icons.date_range_rounded, size: 16),
              label: Text(
                (state.fromDate != null && state.toDate != null)
                    ? '${DateFormatter.formatShortDate(state.fromDate!)} - ${DateFormatter.formatShortDate(state.toDate!)}'
                    : 'Due Date Range',
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF334155),
                side: const BorderSide(color: Color(0xFFCBD5E1)),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
              ),
            ),

          if (state.hasActiveFilters)
            TextButton.icon(
              onPressed: () {
                _searchController.clear();
                notifier.resetFilters();
                setState(() => _page = 1);
              },
              icon: const Icon(Icons.filter_alt_off_rounded, size: 16),
              label: const Text('Reset Filters', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              style: TextButton.styleFrom(foregroundColor: const Color(0xFFDC2626)),
            ),
        ],
      ),
    );
  }

  Widget _buildSelectionActionBar(
    BuildContext context,
    StudentFeesState state,
    StudentFeesNotifier notifier,
  ) {
    final selectedInvoices = state.invoices
        .where((i) => state.selectedInvoiceIds.contains(i.id) && i.balanceAmount > 0)
        .toList();
    final totalSelected = state.selectedDueTotal;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF059669).withValues(alpha: 0.45)),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.check_circle_rounded, color: Color(0xFF059669), size: 20),
              const SizedBox(width: 8),
              Text(
                '${selectedInvoices.length} Invoice${selectedInvoices.length == 1 ? '' : 's'} Selected • Due Total: ${_fmtCurrency(totalSelected)}',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFF065F46)),
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                onPressed: () => notifier.selectAllVisibleOpen(false),
                child: const Text('Clear Selection', style: TextStyle(fontSize: 12)),
              ),
              const SizedBox(width: 8),
              if (state.settings.allowStudentSelfPay && totalSelected > 0)
                ElevatedButton.icon(
                  onPressed: () => _openPayDialog(
                    context,
                    invoices: selectedInvoices,
                    defaultAmount: totalSelected,
                    title: 'Pay ${selectedInvoices.length} Selected Invoice${selectedInvoices.length == 1 ? '' : 's'}',
                  ),
                  icon: const Icon(Icons.payment_rounded, size: 16),
                  label: Text('Pay ${_fmtCurrency(totalSelected)}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF059669),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMainWorkspace(
    BuildContext context,
    StudentFeesState state,
    StudentFeesNotifier notifier,
    bool isWide,
  ) {
    switch (state.scopeTab) {
      case 'RECEIPTS':
        return _buildReceiptsRegistry(context, state, isWide);
      case 'STRUCTURE':
        return _buildFeeStructureTab(state);
      case 'LEDGER':
        return _buildAdjustmentsAndAuditTab(state);
      default:
        return _buildInvoicesGrid(context, state, notifier, isWide);
    }
  }

  Widget _buildInvoicesGrid(
    BuildContext context,
    StudentFeesState state,
    StudentFeesNotifier notifier,
    bool isWide,
  ) {
    final all = state.filteredInvoices;
    final total = all.length;
    final totalPages = (total / _pageSize).ceil().clamp(1, 9999);
    final curPage = _page.clamp(1, totalPages);
    final startIdx = (curPage - 1) * _pageSize;
    final items = all.skip(startIdx).take(_pageSize).toList();
    final openVisible = items.where((i) => i.balanceAmount > 0).toList();
    final allOpenChecked = openVisible.isNotEmpty &&
        openVisible.every((i) => state.selectedInvoiceIds.contains(i.id));

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: const [
          BoxShadow(color: Color(0x0A0F172A), blurRadius: 8, offset: Offset(0, 2)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Wrap(
              spacing: 10,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Student Fee Invoices',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '$total record${total == 1 ? '' : 's'}',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF475569)),
                      ),
                    ),
                  ],
                ),
                if (openVisible.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => notifier.selectAllVisibleOpen(!allOpenChecked),
                    icon: Icon(allOpenChecked ? Icons.deselect : Icons.select_all_rounded, size: 16),
                    label: Text(allOpenChecked ? 'Unselect Open' : 'Select Open Dues', style: const TextStyle(fontSize: 12)),
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 16),
              child: Column(
                children: [
                  const Icon(Icons.receipt_long_outlined, size: 46, color: Color(0xFF94A3B8)),
                  const SizedBox(height: 10),
                  const Text(
                    'No invoices match your active filters',
                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Try changing the academic year or resetting status/category filters.',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                  ),
                ],
              ),
            )
          else if (!isWide)
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: items.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (ctx, idx) => _buildMobileInvoiceCard(context, items[idx], state, notifier),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 1080),
                child: ResizableDataTable(
                  showCheckboxColumn: false,
                  headingRowHeight: 44,
                  dataRowMinHeight: 58,
                  dataRowMaxHeight: 68,
                  horizontalMargin: 16,
                  columnSpacing: 18,
                  headingRowColor: WidgetStateProperty.all(const Color(0xFFF8FAFC)),
                  columns: [
                    DataColumn(
                      label: Checkbox(
                        tristate: true,
                        value: allOpenChecked
                            ? true
                            : (openVisible.any((inv) =>
                                    state.selectedInvoiceIds.contains(inv.id))
                                ? null
                                : false),
                        onChanged: openVisible.isEmpty
                            ? null
                            : (_) => notifier.selectAllVisibleOpen(!allOpenChecked),
                      ),
                    ),
                    DataColumn(label: _sortHeader('INVOICE & FEE HEAD', 'invoiceNumber', state, notifier)),
                    DataColumn(label: _sortHeader('CATEGORY / PLAN', 'feeType', state, notifier)),
                    DataColumn(label: _sortHeader('DUE DATE', 'dueDate', state, notifier)),
                    DataColumn(label: _sortHeader('BILLED', 'totalBilled', state, notifier)),
                    DataColumn(label: _sortHeader('PAID', 'paidAmount', state, notifier)),
                    DataColumn(label: _sortHeader('BALANCE DUE', 'balanceAmount', state, notifier)),
                    DataColumn(label: _sortHeader('STATUS', 'status', state, notifier)),
                    const DataColumn(
                      label: Text('ACTIONS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
                    ),
                  ],
                  rows: items.map((inv) {
                    final checked = state.selectedInvoiceIds.contains(inv.id);
                    return DataRow(
                      selected: checked,
                      onSelectChanged: inv.balanceAmount > 0 ? (_) => notifier.toggleInvoiceSelection(inv.id) : null,
                      cells: [
                        DataCell(
                          Checkbox(
                            value: checked,
                            onChanged: inv.balanceAmount > 0 ? (_) => notifier.toggleInvoiceSelection(inv.id) : null,
                          ),
                        ),
                        DataCell(
                          InkWell(
                            onTap: () => _showInvoiceDetailDialog(context, inv, state, notifier),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(7),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFECFDF5),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Icon(_feeTypeIcon(inv.feeType), size: 17, color: const Color(0xFF059669)),
                                ),
                                const SizedBox(width: 10),
                                SizedBox(
                                  width: 230,
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        inv.title,
                                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      Text(
                                        '${inv.invoiceNumber} • AY ${inv.academicYear}',
                                        style: const TextStyle(fontSize: 11, fontFamily: 'monospace', color: Color(0xFF64748B)),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        DataCell(
                          Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(inv.feeType, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                              Text(inv.feePlan, style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                            ],
                          ),
                        ),
                        DataCell(
                          Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _fmtDate(inv.dueDate),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: inv.isOverdue ? const Color(0xFFDC2626) : const Color(0xFF0F172A),
                                ),
                              ),
                              if (inv.isOverdue)
                                const Text('Past Due', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFFDC2626))),
                            ],
                          ),
                        ),
                        DataCell(
                          Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_fmtCurrency(inv.totalBilled), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                              if (inv.concessionAmount > 0 || inv.penaltyAmount > 0)
                                Text(
                                  '${inv.concessionAmount > 0 ? '-${_fmtCurrency(inv.concessionAmount)} ' : ''}${inv.penaltyAmount > 0 ? '+${_fmtCurrency(inv.penaltyAmount)}' : ''}',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: inv.penaltyAmount > 0 ? const Color(0xFFDC2626) : const Color(0xFF7C3AED),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        DataCell(
                          Text(
                            _fmtCurrency(inv.paidAmount),
                            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF047857)),
                          ),
                        ),
                        DataCell(
                          Text(
                            _fmtCurrency(inv.balanceAmount),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: inv.balanceAmount > 0 ? const Color(0xFFDC2626) : const Color(0xFF64748B),
                            ),
                          ),
                        ),
                        DataCell(_statusPill(inv.effectiveStatus)),
                        DataCell(
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.visibility_outlined, size: 18, color: Color(0xFF475569)),
                                tooltip: 'Inspect Invoice Breakdown',
                                onPressed: () => _showInvoiceDetailDialog(context, inv, state, notifier),
                              ),
                              if (inv.balanceAmount > 0 && state.settings.allowStudentSelfPay)
                                ElevatedButton.icon(
                                  onPressed: () => _openPayDialog(
                                    context,
                                    invoices: [inv],
                                    defaultAmount: inv.balanceAmount,
                                    title: '${inv.invoiceNumber} • ${inv.title}',
                                  ),
                                  icon: const Icon(Icons.payment_rounded, size: 13),
                                  label: const Text('Pay', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF059669),
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    minimumSize: const Size(0, 30),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
                                  ),
                                )
                              else
                                OutlinedButton.icon(
                                  onPressed: () => _downloadInvoicePdf(state, inv),
                                  icon: const Icon(Icons.picture_as_pdf_rounded, size: 13),
                                  label: const Text('Receipt', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: const Color(0xFF047857),
                                    side: const BorderSide(color: Color(0xFFA7F3D0)),
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                    minimumSize: const Size(0, 30),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
              ),
            ),
          const Divider(height: 1),
          _buildPaginationFooter(total, curPage, totalPages),
        ],
      ),
    );
  }

  Widget _buildMobileInvoiceCard(
    BuildContext context,
    StudentFeeInvoiceModel inv,
    StudentFeesState state,
    StudentFeesNotifier notifier,
  ) {
    final checked = state.selectedInvoiceIds.contains(inv.id);
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (inv.balanceAmount > 0)
                Checkbox(
                  value: checked,
                  onChanged: (_) => notifier.toggleInvoiceSelection(inv.id),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(inv.title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                    Text(
                      '${inv.invoiceNumber} • ${inv.feeType} • Due ${_fmtDate(inv.dueDate)}',
                      style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
              _statusPill(inv.effectiveStatus),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _miniKV('Billed', _fmtCurrency(inv.totalBilled), const Color(0xFF0F172A)),
              _miniKV('Paid', _fmtCurrency(inv.paidAmount), const Color(0xFF047857)),
              _miniKV('Due', _fmtCurrency(inv.balanceAmount),
                  inv.balanceAmount > 0 ? const Color(0xFFDC2626) : const Color(0xFF64748B)),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => _showInvoiceDetailDialog(context, inv, state, notifier),
                child: const Text('Details', style: TextStyle(fontSize: 12)),
              ),
              const SizedBox(width: 6),
              if (inv.balanceAmount > 0 && state.settings.allowStudentSelfPay)
                ElevatedButton(
                  onPressed: () => _openPayDialog(
                    context,
                    invoices: [inv],
                    defaultAmount: inv.balanceAmount,
                    title: inv.title,
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF059669),
                    foregroundColor: Colors.white,
                  ),
                  child: Text('Pay ${_fmtCurrency(inv.balanceAmount)}', style: const TextStyle(fontSize: 12)),
                )
              else
                OutlinedButton(
                  onPressed: () => _downloadInvoicePdf(state, inv),
                  child: const Text('PDF Receipt', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildReceiptsRegistry(BuildContext context, StudentFeesState state, bool isWide) {
    final receipts = state.filteredReceipts;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                const Icon(Icons.receipt_rounded, color: Color(0xFF059669), size: 19),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Payment History & Official Receipts (${receipts.length})',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (receipts.isEmpty)
            const Padding(
              padding: EdgeInsets.all(42),
              child: Center(
                child: Text('No payment receipts found.', style: TextStyle(color: Color(0xFF64748B), fontSize: 13)),
              ),
            )
          else if (!isWide)
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: receipts.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (ctx, idx) {
                final r = receipts[idx];
                return ListTile(
                  title: Text('${r.receiptNumber} • ${_fmtCurrency(r.amountPaid)}',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                  subtitle: Text(
                    '${r.paymentMethod} • Ref: ${r.transactionReference ?? '-'} • ${_fmtDate(r.paymentDate)}',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  trailing: _statusPill(r.status),
                  onTap: () => _downloadReceiptModelPdf(state, r),
                );
              },
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 1020),
                child: ResizableDataTable(
                  headingRowHeight: 42,
                  dataRowMinHeight: 54,
                  dataRowMaxHeight: 62,
                  headingRowColor: WidgetStateProperty.all(const Color(0xFFF8FAFC)),
                  columns: const [
                    DataColumn(label: Text('RECEIPT #', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B)))),
                    DataColumn(label: Text('INVOICE / FEE HEAD', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B)))),
                    DataColumn(label: Text('DATE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B)))),
                    DataColumn(label: Text('MODE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B)))),
                    DataColumn(label: Text('TXN / UTR REF', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B)))),
                    DataColumn(label: Text('AMOUNT', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B)))),
                    DataColumn(label: Text('STATUS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B)))),
                    DataColumn(label: Text('RECEIPT', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF64748B)))),
                  ],
                  rows: receipts.map((r) {
                    return DataRow(
                      cells: [
                        DataCell(Text(r.receiptNumber, style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w800, fontSize: 12))),
                        DataCell(
                          Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(r.invoiceTitle ?? r.feeType, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                              Text(r.invoiceNumber ?? 'General Account', style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                            ],
                          ),
                        ),
                        DataCell(Text(_fmtDate(r.paymentDate), style: const TextStyle(fontSize: 12))),
                        DataCell(Text(r.paymentMethod, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                        DataCell(Text(r.transactionReference ?? '-', style: const TextStyle(fontSize: 11.5, fontFamily: 'monospace'))),
                        DataCell(Text(_fmtCurrency(r.amountPaid), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF047857)))),
                        DataCell(_statusPill(r.status)),
                        DataCell(
                          IconButton(
                            icon: const Icon(Icons.picture_as_pdf_rounded, color: Color(0xFF059669), size: 19),
                            tooltip: 'Download Official PDF Receipt',
                            onPressed: () => _downloadReceiptModelPdf(state, r),
                          ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFeeStructureTab(StudentFeesState state) {
    final heads = state.feeStructureHeads;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.layers_rounded, color: Color(0xFF7C3AED), size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Assigned Class Fee Structure (${state.student.className}${state.student.sectionName.isNotEmpty ? ' • ${state.student.sectionName}' : ''})',
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                    ),
                    Text(
                      'Configured by Administration • Estimated Annual Liability: ${_fmtCurrency(state.feeStructureAnnualLiability)}',
                      style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (heads.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: Text('No class-level fee heads configured for your cohort yet.', style: TextStyle(color: Color(0xFF64748B))),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final availW = constraints.maxWidth;
                final cols = availW >= 980 ? 3 : (availW >= 600 ? 2 : 1);
                final cardW = (availW - (12 * (cols - 1))) / cols;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: heads.map((h) {
                    return Container(
                      width: cardW,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(_feeTypeIcon(h.feeType), size: 18, color: const Color(0xFF7C3AED)),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(h.feeName, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: h.isMandatory ? const Color(0xFFEDE9FE) : const Color(0xFFE2E8F0),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  h.isMandatory ? 'Mandatory' : 'Optional',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: h.isMandatory ? const Color(0xFF6D28D9) : const Color(0xFF475569),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('${h.billingCycle} Installment', style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B))),
                              Text(_fmtCurrency(h.amount), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text('Annual Total', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                              Text(_fmtCurrency(h.annualLiability), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF7C3AED))),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Due Day: ${h.dueDayOfCycle} • Grace: ${h.gracePeriodDays}d${h.lateFineAmount > 0 ? ' • Late Fine: ${_fmtCurrency(h.lateFineAmount)}' : ''}',
                            style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildAdjustmentsAndAuditTab(StudentFeesState state) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final availW = constraints.maxWidth;
            final cols = availW >= 1060 ? 3 : (availW >= 680 ? 2 : 1);
            final cardW = (availW - (14 * (cols - 1))) / cols;
            return Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                _buildAdjustmentCard('Concessions & Scholarships', state.concessions, const Color(0xFF7C3AED), '-', width: cardW),
                _buildAdjustmentCard('Late Penalties & Fines', state.penalties, const Color(0xFFDC2626), '+', width: cardW),
                _buildAdjustmentCard('Refunds Processed', state.refunds, const Color(0xFF059669), '', width: cardW),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.history_rounded, color: Color(0xFF0F172A), size: 19),
                  SizedBox(width: 8),
                  Text('Fee Account Audit Timeline', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                ],
              ),
              const SizedBox(height: 12),
              if (state.auditLogs.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('No financial audit events recorded yet.', style: TextStyle(color: Color(0xFF64748B))),
                )
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: state.auditLogs.length,
                  separatorBuilder: (_, __) => const Divider(height: 12),
                  itemBuilder: (ctx, idx) {
                    final log = state.auditLogs[idx];
                    final amt = (log['amount'] as num?)?.toDouble() ?? 0.0;
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          margin: const EdgeInsets.only(top: 3),
                          width: 9,
                          height: 9,
                          decoration: const BoxDecoration(color: Color(0xFF059669), shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                log['description']?.toString() ?? log['action']?.toString() ?? '',
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'By ${log['performed_by_name'] ?? 'System'} (${log['performed_by_role'] ?? ''}) • ${_fmtDate(log['created_at']?.toString())}',
                                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                              ),
                            ],
                          ),
                        ),
                        if (amt > 0)
                          Text(
                            _fmtCurrency(amt),
                            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Color(0xFF047857)),
                          ),
                      ],
                    );
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAdjustmentCard(
    String title,
    List<Map<String, dynamic>> items,
    Color color,
    String sign, {
    double? width,
  }) {
    return Container(
      width: width ?? 450,
      constraints: const BoxConstraints(maxWidth: 520),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$title (${items.length})', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: color)),
          const SizedBox(height: 10),
          if (items.isEmpty)
            const Text('None recorded', style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8), fontStyle: FontStyle.italic))
          else
            ...items.take(8).map((item) {
              final amt = (item['amount'] as num?)?.toDouble() ?? 0.0;
              final label = item['concession_type'] ?? item['penalty_type'] ?? item['refund_number'] ?? 'Adjustment';
              final reason = item['reason']?.toString() ?? '';
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(label.toString(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                          if (reason.isNotEmpty)
                            Text(reason, style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)), maxLines: 1, overflow: TextOverflow.ellipsis),
                        ],
                      ),
                    ),
                    Text('$sign${_fmtCurrency(amt)}', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: color)),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildPaginationFooter(int total, int curPage, int totalPages) {
    return AppPaginationBar(
      currentPage: curPage,
      totalItems: total,
      pageSize: _pageSize,
      pageSizes: const [10, 20, 50],
      itemLabel: 'invoices',
      showContainer: false,
      onPageChanged: (p) => setState(() => _page = p),
      onPageSizeChanged: (v) => setState(() {
        _pageSize = v;
        _page = 1;
      }),
    );
  }

  Widget _sortHeader(String label, String col, StudentFeesState state, StudentFeesNotifier notifier) {
    final active = state.sortColumn == col;
    return InkWell(
      onTap: () => notifier.toggleSort(col),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: active ? const Color(0xFF065F46) : const Color(0xFF64748B),
            ),
          ),
          const SizedBox(width: 3),
          Icon(
            active ? (state.sortAscending ? Icons.arrow_upward : Icons.arrow_downward) : Icons.unfold_more_rounded,
            size: 13,
            color: active ? const Color(0xFF065F46) : const Color(0xFF94A3B8),
          ),
        ],
      ),
    );
  }

  Widget _statusPill(String status) {
    final fg = _statusFg(status);
    final bg = _statusBg(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Text(
        _humanStatus(status),
        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: fg),
      ),
    );
  }

  Widget _miniKV(String label, String value, Color valColor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
        Text(value, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: valColor)),
      ],
    );
  }

  Widget _buildErrorState(String msg, VoidCallback onRetry) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, size: 46, color: Color(0xFFDC2626)),
            const SizedBox(height: 10),
            Text(msg, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF475569))),
            const SizedBox(height: 14),
            ElevatedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF059669), foregroundColor: Colors.white),
            ),
          ],
        ),
      ),
    );
  }

  // ───────────────────────────────────────────────────────────────────────────
  // DETAIL DIALOG
  // ───────────────────────────────────────────────────────────────────────────

  void _showInvoiceDetailDialog(
    BuildContext context,
    StudentFeeInvoiceModel inv,
    StudentFeesState state,
    StudentFeesNotifier notifier,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Icon(_feeTypeIcon(inv.feeType), color: const Color(0xFF059669)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(inv.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  Text('${inv.invoiceNumber} • AY ${inv.academicYear}',
                      style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B))),
                ],
              ),
            ),
            _statusPill(inv.effectiveStatus),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _detailRow('Fee Category', inv.feeType),
                _detailRow('Billing Plan', inv.feePlan),
                _detailRow('Due Date', _fmtDate(inv.dueDate)),
                const Divider(height: 18),
                _detailRow('Subtotal', _fmtCurrency(inv.subtotal)),
                if (inv.concessionAmount > 0)
                  _detailRow('Concession / Waiver', '- ${_fmtCurrency(inv.concessionAmount)}', valueColor: const Color(0xFF7C3AED)),
                if (inv.penaltyAmount > 0)
                  _detailRow('Late Penalty', '+ ${_fmtCurrency(inv.penaltyAmount)}', valueColor: const Color(0xFFDC2626)),
                _detailRow('Net Total Billed', _fmtCurrency(inv.totalBilled), bold: true),
                _detailRow('Paid So Far', _fmtCurrency(inv.paidAmount), valueColor: const Color(0xFF047857), bold: true),
                _detailRow(
                  'Remaining Balance',
                  _fmtCurrency(inv.balanceAmount),
                  valueColor: inv.balanceAmount > 0 ? const Color(0xFFDC2626) : const Color(0xFF047857),
                  bold: true,
                ),
                if (inv.latestReceiptNumber != null) ...[
                  const Divider(height: 18),
                  _detailRow('Latest Receipt', inv.latestReceiptNumber!),
                  if (inv.latestPaymentMethod != null) _detailRow('Payment Mode', inv.latestPaymentMethod!),
                  if (inv.latestTransactionRef != null) _detailRow('Transaction Ref', inv.latestTransactionRef!),
                ],
                if (inv.notes != null && inv.notes!.trim().isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(8)),
                    child: Text('Remarks: ${inv.notes}', style: const TextStyle(fontSize: 12, color: Color(0xFF475569))),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          OutlinedButton.icon(
            onPressed: () => _downloadInvoicePdf(state, inv),
            icon: const Icon(Icons.picture_as_pdf_rounded, size: 16),
            label: const Text('PDF Statement'),
          ),
          if (inv.balanceAmount > 0 && state.summary.advanceAmount > 0)
            ElevatedButton.icon(
              onPressed: () async {
                Navigator.pop(ctx);
                final res = await notifier.settleFromAdvance(invoiceId: inv.id);
                if (context.mounted) _showResultSnack(context, res);
              },
              icon: const Icon(Icons.account_balance_wallet_rounded, size: 15),
              label: const Text('Settle Credit'),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF4F46E5), foregroundColor: Colors.white),
            ),
          if (inv.balanceAmount > 0 && state.settings.allowStudentSelfPay)
            ElevatedButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                _openPayDialog(
                  context,
                  invoices: [inv],
                  defaultAmount: inv.balanceAmount,
                  title: '${inv.invoiceNumber} • ${inv.title}',
                );
              },
              icon: const Icon(Icons.payment_rounded, size: 16),
              label: Text('Pay ${_fmtCurrency(inv.balanceAmount)}'),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF059669), foregroundColor: Colors.white),
            ),
        ],
      ),
    );
  }

  Widget _detailRow(String label, String value, {Color? valueColor, bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
          Text(
            value,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: valueColor ?? const Color(0xFF0F172A),
            ),
          ),
        ],
      ),
    );
  }

  // ───────────────────────────────────────────────────────────────────────────
  // INTEGRATED MULTI-MODE PAYMENT MODAL (Synced 1:1 with Admin Student Fees)
  // ───────────────────────────────────────────────────────────────────────────

  void _openPayDialog(
    BuildContext context, {
    required List<StudentFeeInvoiceModel> invoices,
    required double defaultAmount,
    required String title,
  }) {
    final notifier = ref.read(studentFeesProvider.notifier);
    final state = ref.read(studentFeesProvider);
    final hasOpenDues = invoices.isNotEmpty && defaultAmount > 0 && state.summary.balanceAmount > 0;
    final initialAmt = defaultAmount > 0 ? defaultAmount : 1000.0;
    final amountController = TextEditingController(
      text: ((initialAmt * 100).round() % 100 != 0)
          ? initialAmt.toStringAsFixed(2)
          : initialAmt.round().toString(),
    );
    final utrController = TextEditingController();
    final refController = TextEditingController(
      text: 'ONLINE-${DateTime.now().millisecondsSinceEpoch.toString().substring(6)}',
    );
    final upiIdController = TextEditingController();

    String mode = 'UPI_QR'; // UPI_QR, INSTANT_UPI, BANK_UTR
    String selectedBank = 'State Bank of India';
    Map<String, dynamic>? intentData;
    Timer? countdownTimer;
    Timer? pollTimer;
    int qrSeconds = 300;
    int graceSeconds = 120;
    String liveStatusText = 'Waiting for UPI confirmation via EduSHAMIIT Payment Bridge...';
    String livePhase = 'QR_ACTIVE'; // QR_ACTIVE, VERIFYING, GRACE_WINDOW, EXPIRED, UNDER_REVIEW
    String? errMsg;
    bool busy = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setM) {
          void cleanupTimers() {
            countdownTimer?.cancel();
            pollTimer?.cancel();
          }

          Future<void> launchUpiApp(String schemePrefix, String appName) async {
            final rawUri = (intentData?['upi_uri'] ?? '').toString().trim();
            if (rawUri.isEmpty) return;

            final queryIdx = rawUri.indexOf('?');
            final queryPart = queryIdx >= 0 ? rawUri.substring(queryIdx) : '';
            final targetUriStr = schemePrefix == 'upi://pay'
                ? rawUri
                : '$schemePrefix$queryPart';

            bool launched = false;
            try {
              final uri = Uri.parse(targetUriStr);
              launched = await launchUrl(
                uri,
                mode: LaunchMode.externalApplication,
              );
              if (!launched && schemePrefix != 'upi://pay') {
                launched = await launchUrl(
                  Uri.parse(rawUri),
                  mode: LaunchMode.externalApplication,
                );
              }
            } catch (_) {
              if (schemePrefix != 'upi://pay') {
                try {
                  launched = await launchUrl(
                    Uri.parse(rawUri),
                    mode: LaunchMode.externalApplication,
                  );
                } catch (_) {}
              }
            }

            if (!launched && ctx.mounted) {
              ScaffoldMessenger.of(ctx).showSnackBar(
                SnackBar(
                  content: Text(
                    'Unable to open $appName. Please install a UPI app or scan the QR / copy the UPI ID above.',
                  ),
                  backgroundColor: const Color(0xFFB45309),
                ),
              );
            }
          }

          Future<void> startQrIntent() async {
            final amt = double.tryParse(amountController.text.trim()) ?? 0.0;
            if (amt < 1) {
              setM(() => errMsg = 'Enter a valid amount of at least ₹1');
              return;
            }
            if (hasOpenDues && !state.settings.allowPartialPayments && amt < defaultAmount - 0.01) {
              setM(() => errMsg = 'Partial payments are disabled. Minimum amount is ${_fmtCurrency(defaultAmount)}');
              return;
            }
            setM(() {
              busy = true;
              errMsg = null;
              liveStatusText = 'Generating live UPI QR & registering intent with Payment Bridge...';
            });
            final res = await notifier.createPaymentIntent(
              invoiceId: invoices.length == 1 ? invoices.first.id : null,
              invoiceIds: invoices.map((i) => i.id).toList(),
              amount: amt,
              notes: 'Student Portal QR Payment ($title)',
            );
            if (!ctx.mounted) return;
            if (res['success'] == true) {
              qrSeconds = (res['qr_timer_seconds'] as num?)?.toInt() ?? 300;
              graceSeconds = (res['grace_timer_seconds'] as num?)?.toInt() ?? 120;
              livePhase = 'QR_ACTIVE';
              liveStatusText = 'Scan QR or tap any UPI app below. Auto-confirmation active via Payment Bridge...';
              setM(() {
                busy = false;
                intentData = res;
              });
              countdownTimer?.cancel();
              countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
                if (!ctx.mounted) {
                  t.cancel();
                  return;
                }
                if (livePhase == 'QR_ACTIVE') {
                  if (qrSeconds > 1) {
                    setM(() => qrSeconds--);
                  } else {
                    setM(() {
                      qrSeconds = 0;
                      livePhase = 'GRACE_WINDOW';
                      liveStatusText = 'QR expired — grace confirmation window active. Waiting for Payment Bridge...';
                    });
                  }
                } else if (livePhase == 'GRACE_WINDOW') {
                  if (graceSeconds > 1) {
                    setM(() => graceSeconds--);
                  } else {
                    t.cancel();
                    setM(() {
                      graceSeconds = 0;
                      livePhase = 'EXPIRED';
                      liveStatusText = 'QR & grace window ended. If you already paid, submit your 12-digit UTR below.';
                    });
                  }
                }
              });
              final iid = res['intent_id']?.toString() ?? '';
              pollTimer?.cancel();
              if (iid.isNotEmpty) {
                pollTimer = Timer.periodic(const Duration(seconds: 3), (_) async {
                  if (!ctx.mounted) return;
                  final st = await notifier.pollPaymentIntentStatus(iid);
                  if (!ctx.mounted || st.isEmpty) return;
                  final statusUpper = (st['status']?.toString() ?? '').toUpperCase();
                  final phaseUpper = (st['phase']?.toString() ?? '').toUpperCase();

                  if (statusUpper == 'VERIFIED_SUCCESS' || statusUpper == 'COMPLETED' || statusUpper == 'PAID') {
                    cleanupTimers();
                    await notifier.fetchPortal(forceRefresh: true);
                    if (ctx.mounted) {
                      Navigator.pop(ctx);
                      final wBal = (st['wallet_balance'] as num?)?.toDouble() ?? 0.0;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            'UPI Payment verified via Payment Bridge! Receipt #${st['receipt_number'] ?? ''}'
                            '${wBal > 0 ? ' • Wallet Balance: ${_fmtCurrency(wBal)}' : ''}',
                          ),
                          backgroundColor: const Color(0xFF059669),
                        ),
                      );
                    }
                  } else if (statusUpper == 'PAYMENT_DETECTED' || phaseUpper == 'VERIFYING') {
                    setM(() {
                      livePhase = 'VERIFYING';
                      liveStatusText = st['message']?.toString() ?? 'Payment detected by Payment Bridge! Finalizing receipt...';
                    });
                  } else if (statusUpper == 'GRACE_PERIOD' || phaseUpper == 'GRACE_WINDOW') {
                    final srvGrace = (st['grace_remaining_seconds'] as num?)?.toInt();
                    setM(() {
                      livePhase = 'GRACE_WINDOW';
                      if (srvGrace != null && srvGrace > 0) {
                        graceSeconds = srvGrace;
                      } else if (graceSeconds <= 0) {
                        graceSeconds = 120;
                      }
                      liveStatusText = st['message']?.toString() ?? 'Checking Payment Bridge confirmation queue...';
                    });
                  } else if (statusUpper == 'PENDING_MANUAL_VERIFICATION') {
                    cleanupTimers();
                    await notifier.fetchPortal(forceRefresh: true);
                    if (ctx.mounted) {
                      Navigator.pop(ctx);
                      _showResultSnack(context, {
                        'success': true,
                        'message': st['message'] ?? 'UTR queued for Admin Finance Verification',
                      });
                    }
                  } else if (statusUpper == 'EXPIRED') {
                    cleanupTimers();
                    setM(() {
                      livePhase = 'EXPIRED';
                      liveStatusText = st['reassurance_message']?.toString() ?? 'QR timed out. If paid, submit your UTR below.';
                    });
                  }
                });
              }
            } else {
              setM(() {
                busy = false;
                errMsg = res['message']?.toString() ?? 'Could not create UPI QR intent';
              });
            }
          }

          final enteredAmt = double.tryParse(amountController.text.trim()) ?? 0.0;
          final excessForWallet = hasOpenDues
              ? (enteredAmt - defaultAmount)
              : enteredAmt;

          return Dialog(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            insetPadding: const ResponsiveInsetPadding(),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 520,
                maxHeight: MediaQuery.sizeOf(context).height * 0.88,
              ),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Modal Header
                    Container(
                      padding: const EdgeInsets.fromLTRB(20, 16, 12, 14),
                      decoration: const BoxDecoration(
                        color: Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
                        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: const Color(0xFFECFDF5),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(Icons.payments_rounded, color: Color(0xFF059669), size: 20),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Checkout & Fee Payment',
                                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                                ),
                                Text(
                                  title,
                                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded, color: Color(0xFF475569)),
                            onPressed: () {
                              cleanupTimers();
                              Navigator.pop(ctx);
                            },
                          ),
                        ],
                      ),
                    ),

                    // Modal Scrollable Body (no IntrinsicWidth conflict!)
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Amount Input
                            TextField(
                              controller: amountController,
                              readOnly: intentData != null,
                              onChanged: (_) => setM(() => errMsg = null),
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              decoration: InputDecoration(
                                labelText: hasOpenDues
                                    ? 'Payment Amount (Open Due: ${_fmtCurrency(defaultAmount)})'
                                    : 'Wallet Advance / Overpayment Amount (₹)',
                                prefixText: '₹ ',
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                helperText: hasOpenDues
                                    ? 'Pay partial, exact due, or pay extra to credit excess to your Wallet'
                                    : 'Credits directly to your Student Wallet and auto-adjusts on next invoice',
                              ),
                            ),

                            if (intentData == null && hasOpenDues) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  ActionChip(
                                    avatar: const Icon(Icons.check_rounded, size: 15, color: Color(0xFF059669)),
                                    label: Text('Exact Due (${_fmtCurrency(defaultAmount)})', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                                    onPressed: () => setM(() {
                                      amountController.text = ((defaultAmount * 100).round() % 100 != 0)
                                          ? defaultAmount.toStringAsFixed(2)
                                          : defaultAmount.round().toString();
                                      errMsg = null;
                                    }),
                                  ),
                                  ActionChip(
                                    avatar: const Icon(Icons.savings_rounded, size: 15, color: Color(0xFF6D28D9)),
                                    label: const Text('+₹500 Extra (Save to Wallet)', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF5B21B6))),
                                    backgroundColor: const Color(0xFFF5F3FF),
                                    onPressed: () => setM(() {
                                      final next = defaultAmount + 500;
                                      amountController.text = ((next * 100).round() % 100 != 0)
                                          ? next.toStringAsFixed(2)
                                          : next.round().toString();
                                      errMsg = null;
                                    }),
                                  ),
                                ],
                              ),
                            ],

                            if (excessForWallet > 0.01) ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF5F3FF),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: const Color(0xFFDDD6FE)),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(Icons.savings_rounded, size: 18, color: Color(0xFF6D28D9)),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        hasOpenDues
                                            ? 'Overpayment Credit: ${_fmtCurrency(excessForWallet)} excess will go to your Student Wallet and auto-adjust on your next invoice.'
                                            : '${_fmtCurrency(excessForWallet)} will be added to your Student Wallet for future invoices.',
                                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF5B21B6)),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            const SizedBox(height: 14),

                            // Mode Selector Chips
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                _modeChip('UPI_QR', 'Dynamic UPI QR', Icons.qr_code_2_rounded, mode, (m) {
                                  if (intentData != null) return;
                                  setM(() {
                                    mode = m;
                                    errMsg = null;
                                  });
                                }),
                                _modeChip('INSTANT_UPI', 'Instant UPI / Card', Icons.flash_on_rounded, mode, (m) {
                                  if (intentData != null) return;
                                  setM(() {
                                    mode = m;
                                    errMsg = null;
                                  });
                                }),
                                _modeChip('BANK_UTR', 'Bank Transfer + UTR', Icons.account_balance_rounded, mode, (m) {
                                  if (intentData != null) return;
                                  setM(() {
                                    mode = m;
                                    errMsg = null;
                                  });
                                }),
                              ],
                            ),
                            const SizedBox(height: 14),

                            if (errMsg != null)
                              Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(color: const Color(0xFFFEE2E2), borderRadius: BorderRadius.circular(8)),
                                child: Text(errMsg!, style: const TextStyle(color: Color(0xFFDC2626), fontSize: 12, fontWeight: FontWeight.w600)),
                              ),

                            if (mode == 'UPI_QR') ...[
                              if (intentData == null)
                                Container(
                                  padding: const EdgeInsets.all(16),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: const Color(0xFFE2E8F0)),
                                  ),
                                  child: Column(
                                    children: [
                                      Text(
                                        'Pay directly to ${state.settings.beneficiaryName}',
                                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFF0F172A)),
                                        textAlign: TextAlign.center,
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        'UPI ID: ${state.settings.upiVpa}',
                                        style: const TextStyle(fontSize: 12, fontFamily: 'monospace', color: Color(0xFF047857), fontWeight: FontWeight.w700),
                                        textAlign: TextAlign.center,
                                      ),
                                      const SizedBox(height: 6),
                                      const Text(
                                        'Generates a unique-paise UPI QR code tracked in real time by EduSHAMIIT Payment Bridge & Admin Finance Office.',
                                        style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                                        textAlign: TextAlign.center,
                                      ),
                                      const SizedBox(height: 14),
                                      ElevatedButton.icon(
                                        onPressed: busy ? null : startQrIntent,
                                        icon: busy
                                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                            : const Icon(Icons.qr_code_rounded, size: 18),
                                        label: Text(busy ? 'Generating QR...' : 'Generate Live UPI QR Code'),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: const Color(0xFF059669),
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              else
                                Container(
                                  padding: const EdgeInsets.all(16),
                                  decoration: BoxDecoration(
                                    color: livePhase == 'EXPIRED' ? const Color(0xFFFFFBEB) : const Color(0xFFF0FDF4),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: livePhase == 'EXPIRED' ? const Color(0xFFFCD34D) : const Color(0xFFBBF7D0),
                                    ),
                                  ),
                                  child: Column(
                                    children: [
                                      if (livePhase == 'QR_ACTIVE') ...[
                                        Center(
                                          child: UpiQrCodeView(
                                            data: intentData!['upi_uri']?.toString() ?? '',
                                            size: 180,
                                          ),
                                        ),
                                        const SizedBox(height: 12),
                                        const Text(
                                          'OR PAY DIRECTLY USING INSTALLED UPI APP',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 0.6,
                                            color: Color(0xFF047857),
                                          ),
                                          textAlign: TextAlign.center,
                                        ),
                                        const SizedBox(height: 8),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          alignment: WrapAlignment.center,
                                          children: [
                                            ElevatedButton.icon(
                                              onPressed: () => launchUpiApp('upi://pay', 'UPI App'),
                                              icon: const Icon(Icons.open_in_new_rounded, size: 15),
                                              label: const Text('Any UPI App', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                                              style: ElevatedButton.styleFrom(
                                                backgroundColor: const Color(0xFF059669),
                                                foregroundColor: Colors.white,
                                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                                minimumSize: const Size(0, 34),
                                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                              ),
                                            ),
                                            OutlinedButton.icon(
                                              onPressed: () => launchUpiApp('tez://upi/pay', 'Google Pay'),
                                              icon: const Icon(Icons.account_balance_wallet_outlined, size: 15, color: Color(0xFF1A73E8)),
                                              label: const Text('GPay', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF1A73E8))),
                                              style: OutlinedButton.styleFrom(
                                                backgroundColor: Colors.white,
                                                side: const BorderSide(color: Color(0xFFBFDBFE)),
                                                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                                                minimumSize: const Size(0, 34),
                                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                              ),
                                            ),
                                            OutlinedButton.icon(
                                              onPressed: () => launchUpiApp('phonepe://pay', 'PhonePe'),
                                              icon: const Icon(Icons.phonelink_ring_rounded, size: 15, color: Color(0xFF5F259F)),
                                              label: const Text('PhonePe', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF5F259F))),
                                              style: OutlinedButton.styleFrom(
                                                backgroundColor: Colors.white,
                                                side: const BorderSide(color: Color(0xFFDDD6FE)),
                                                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                                                minimumSize: const Size(0, 34),
                                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                              ),
                                            ),
                                            OutlinedButton.icon(
                                              onPressed: () => launchUpiApp('paytmmp://pay', 'Paytm'),
                                              icon: const Icon(Icons.payments_outlined, size: 15, color: Color(0xFF00BAF2)),
                                              label: const Text('Paytm', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF0284C7))),
                                              style: OutlinedButton.styleFrom(
                                                backgroundColor: Colors.white,
                                                side: const BorderSide(color: Color(0xFFBAE6FD)),
                                                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                                                minimumSize: const Size(0, 34),
                                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                              ),
                                            ),
                                            OutlinedButton.icon(
                                              onPressed: () => launchUpiApp('bhim://upi/pay', 'BHIM'),
                                              icon: const Icon(Icons.qr_code_scanner_rounded, size: 15, color: Color(0xFFEA580C)),
                                              label: const Text('BHIM', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFFEA580C))),
                                              style: OutlinedButton.styleFrom(
                                                backgroundColor: Colors.white,
                                                side: const BorderSide(color: Color(0xFFFED7AA)),
                                                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                                                minimumSize: const Size(0, 34),
                                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 12),
                                      ] else if (livePhase == 'GRACE_WINDOW') ...[
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFFEF3C7),
                                            borderRadius: BorderRadius.circular(10),
                                            border: Border.all(color: const Color(0xFFFCD34D)),
                                          ),
                                          child: Row(
                                            mainAxisAlignment: MainAxisAlignment.center,
                                            children: [
                                              const Icon(Icons.hourglass_top_rounded, size: 18, color: Color(0xFFB45309)),
                                              const SizedBox(width: 8),
                                              Flexible(
                                                child: Text(
                                                  'Grace Period: ${(graceSeconds ~/ 60).toString().padLeft(2, '0')}:${(graceSeconds % 60).toString().padLeft(2, '0')} remaining for delayed UPI confirmation',
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w800,
                                                    color: Color(0xFF92400E),
                                                  ),
                                                  textAlign: TextAlign.center,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(height: 12),
                                      ],
                                      Text(
                                        'Exact Pay Amount: ₹${intentData!['total_amount']}',
                                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF065F46)),
                                      ),
                                      const SizedBox(height: 4),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 6,
                                        alignment: WrapAlignment.center,
                                        children: [
                                          Chip(
                                            label: Text(
                                              'Ref: ${intentData!['intent_reference']}',
                                              style: const TextStyle(fontSize: 11, fontFamily: 'monospace', fontWeight: FontWeight.w700),
                                            ),
                                            backgroundColor: Colors.white,
                                            side: const BorderSide(color: Color(0xFFD1FAE5)),
                                          ),
                                          ActionChip(
                                            avatar: const Icon(Icons.copy_rounded, size: 14, color: Color(0xFF047857)),
                                            label: Text(
                                              '${intentData!['upi_vpa'] ?? state.settings.upiVpa}',
                                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                                            ),
                                            backgroundColor: Colors.white,
                                            onPressed: () {
                                              Clipboard.setData(ClipboardData(text: (intentData!['upi_vpa'] ?? state.settings.upiVpa).toString()));
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                const SnackBar(content: Text('UPI VPA copied to clipboard'), duration: Duration(seconds: 2)),
                                              );
                                            },
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: Colors.white.withValues(alpha: 0.85),
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Row(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            Icon(
                                              livePhase == 'EXPIRED'
                                                  ? Icons.timer_off_rounded
                                                  : (livePhase == 'GRACE_WINDOW'
                                                      ? Icons.hourglass_bottom_rounded
                                                      : Icons.sync_rounded),
                                              size: 15,
                                              color: livePhase == 'EXPIRED' || livePhase == 'GRACE_WINDOW'
                                                  ? const Color(0xFFB45309)
                                                  : const Color(0xFF059669),
                                            ),
                                            const SizedBox(width: 6),
                                            Flexible(
                                              child: Text(
                                                livePhase == 'QR_ACTIVE'
                                                    ? 'QR valid ${(qrSeconds ~/ 60).toString().padLeft(2, '0')}:${(qrSeconds % 60).toString().padLeft(2, '0')} • $liveStatusText'
                                                    : (livePhase == 'GRACE_WINDOW'
                                                        ? 'Grace ${(graceSeconds ~/ 60).toString().padLeft(2, '0')}:${(graceSeconds % 60).toString().padLeft(2, '0')} • $liveStatusText'
                                                        : liveStatusText),
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: livePhase == 'EXPIRED' || livePhase == 'GRACE_WINDOW'
                                                      ? const Color(0xFF92400E)
                                                      : const Color(0xFF047857),
                                                ),
                                                textAlign: TextAlign.center,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const Divider(height: 20),
                                      TextField(
                                        controller: utrController,
                                        decoration: InputDecoration(
                                          labelText: 'Completed UPI payment? Enter 12-digit UTR / Ref #',
                                          hintText: 'e.g. 633512349876',
                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                          filled: true,
                                          fillColor: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      ElevatedButton.icon(
                                        onPressed: busy
                                            ? null
                                            : () async {
                                                final utr = utrController.text.trim();
                                                if (utr.length < 6) {
                                                  setM(() => errMsg = 'Enter a valid UTR reference (minimum 6 characters)');
                                                  return;
                                                }
                                                setM(() {
                                                  busy = true;
                                                  errMsg = null;
                                                });
                                                final res = await notifier.submitUtr(intentData!['intent_id'].toString(), utr);
                                                if (!ctx.mounted) return;
                                                if (res['success'] == true) {
                                                  cleanupTimers();
                                                  Navigator.pop(ctx);
                                                  _showResultSnack(context, res);
                                                } else {
                                                  setM(() {
                                                    busy = false;
                                                    errMsg = res['message']?.toString() ?? 'Failed to submit UTR';
                                                  });
                                                }
                                              },
                                        icon: const Icon(Icons.verified_user_rounded, size: 16),
                                        label: const Text('Submit UTR for Verification'),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: const Color(0xFF047857),
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ] else if (mode == 'INSTANT_UPI') ...[
                              TextField(
                                controller: upiIdController,
                                decoration: InputDecoration(
                                  labelText: 'Your UPI ID (e.g. name@okaxis) — optional for card/netbanking',
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: refController,
                                decoration: InputDecoration(
                                  labelText: 'Gateway / Transaction Reference',
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                              ),
                            ] else ...[
                              Builder(builder: (_) {
                                final bankItems = SystemLookupService.instance.cachedLabels(
                                  'BANK_NAME',
                                  platformMode: false,
                                  fallback: const [
                                    'State Bank of India',
                                    'HDFC Bank',
                                    'ICICI Bank',
                                    'Axis Bank',
                                    'Kotak Mahindra Bank',
                                  ],
                                );
                                final safeBank = bankItems.contains(selectedBank)
                                    ? selectedBank
                                    : (bankItems.isNotEmpty ? bankItems.first : selectedBank);
                                return DropdownButtonFormField<String>(
                                  isExpanded: true,
                                  initialValue: safeBank,
                                  decoration: InputDecoration(
                                    labelText: 'Remitting Bank',
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                  items: bankItems.map((b) => DropdownMenuItem(value: b, child: Text(b, overflow: TextOverflow.ellipsis))).toList(),
                                  onChanged: (v) {
                                    if (v != null) setM(() => selectedBank = v);
                                  },
                                );
                              }),
                              const SizedBox(height: 10),
                              TextField(
                                controller: utrController,
                                decoration: InputDecoration(
                                  labelText: 'NEFT / RTGS / IMPS UTR Number (Required)',
                                  hintText: 'Enter bank reference number',
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),

                    // Modal Footer Actions
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                      decoration: const BoxDecoration(
                        border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton(
                            onPressed: () {
                              cleanupTimers();
                              Navigator.pop(ctx);
                            },
                            child: const Text('Close'),
                          ),
                          if (mode == 'INSTANT_UPI' || mode == 'BANK_UTR') ...[
                            const SizedBox(width: 8),
                            ElevatedButton.icon(
                              onPressed: busy
                                  ? null
                                  : () async {
                                      final amt = double.tryParse(amountController.text.trim()) ?? 0.0;
                                      if (amt < 1) {
                                        setM(() => errMsg = 'Enter a valid payment amount of at least ₹1');
                                        return;
                                      }
                                      if (hasOpenDues && !state.settings.allowPartialPayments && amt < defaultAmount - 0.01) {
                                        setM(() => errMsg = 'Partial payments disabled. Minimum required: ${_fmtCurrency(defaultAmount)}');
                                        return;
                                      }
                                      final isBankProof = mode == 'BANK_UTR';
                                      final txRef = isBankProof
                                          ? utrController.text.trim()
                                          : (upiIdController.text.trim().isNotEmpty
                                              ? '${refController.text.trim()} (${upiIdController.text.trim()})'
                                              : refController.text.trim());
                                      if (isBankProof && txRef.length < 6) {
                                        setM(() => errMsg = 'Please enter a valid UTR / transaction reference (min 6 characters)');
                                        return;
                                      }
                                      setM(() {
                                        busy = true;
                                        errMsg = null;
                                      });
                                      final res = await notifier.payInvoices(
                                        invoiceIds: invoices.map((i) => i.id).toList(),
                                        amount: amt,
                                        paymentMethod: isBankProof ? 'Direct Bank Transfer (NEFT/RTGS)' : 'UPI',
                                        transactionReference: txRef,
                                        remarks: isBankProof ? 'Bank transfer via $selectedBank' : 'Instant Student Portal payment',
                                        submitForVerification: isBankProof,
                                      );
                                      if (!ctx.mounted) return;
                                      if (res['success'] == true) {
                                        cleanupTimers();
                                        Navigator.pop(ctx);
                                        _showResultSnack(context, res);
                                      } else {
                                        setM(() {
                                          busy = false;
                                          errMsg = res['message']?.toString() ?? 'Payment failed';
                                        });
                                      }
                                    },
                              icon: busy
                                  ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                  : Icon(mode == 'BANK_UTR' ? Icons.upload_file_rounded : Icons.check_circle_rounded, size: 17),
                              label: Text(mode == 'BANK_UTR' ? 'Submit Bank Proof for Verification' : 'Complete Payment'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF059669),
                                foregroundColor: Colors.white,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
        },
      ),
    );
  }

  Widget _modeChip(
    String value,
    String label,
    IconData icon,
    String current,
    ValueChanged<String> onTap,
  ) {
    final active = value == current;
    return ChoiceChip(
      selected: active,
      onSelected: (_) => onTap(value),
      avatar: Icon(icon, size: 16, color: active ? Colors.white : const Color(0xFF059669)),
      label: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: active ? Colors.white : const Color(0xFF0F172A))),
      selectedColor: const Color(0xFF059669),
      backgroundColor: const Color(0xFFF1F5F9),
    );
  }

  Future<void> _confirmAdvanceSettle(
    BuildContext context,
    StudentFeesNotifier notifier,
    double advance,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Apply Advance Credit Wallet'),
        content: Text('Settle open dues automatically using your available advance balance of ${_fmtCurrency(advance)}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF4F46E5), foregroundColor: Colors.white),
            child: const Text('Auto-Settle Now'),
          ),
        ],
      ),
    );
    if (ok == true) {
      final res = await notifier.settleFromAdvance();
      if (context.mounted) _showResultSnack(context, res);
    }
  }

  void _showResultSnack(BuildContext context, Map<String, dynamic> res) {
    final ok = res['success'] == true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res['message']?.toString() ?? (ok ? 'Operation completed successfully!' : 'Action failed')),
        backgroundColor: ok ? const Color(0xFF059669) : const Color(0xFFDC2626),
      ),
    );
  }

  // ───────────────────────────────────────────────────────────────────────────
  // CSV & PDF RECEIPT EXPORTS
  // ───────────────────────────────────────────────────────────────────────────

  Future<void> _exportCsvStatement(StudentFeesState state) async {
    final buf = StringBuffer();
    buf.writeln('Invoice Number,Title,Fee Type,Academic Year,Due Date,Subtotal,Concession,Penalty,Total Billed,Paid Amount,Balance Due,Status,Latest Receipt');
    for (final inv in state.filteredInvoices) {
      buf.writeln(
        '"${inv.invoiceNumber}","${inv.title.replaceAll('"', '""')}","${inv.feeType}","${inv.academicYear}","${inv.dueDate}",${inv.subtotal},${inv.concessionAmount},${inv.penaltyAmount},${inv.totalBilled},${inv.paidAmount},${inv.balanceAmount},"${inv.effectiveStatus}","${inv.latestReceiptNumber ?? ''}"',
      );
    }
    final bytes = Uint8List.fromList(utf8.encode(buf.toString()));
    await getDownloadHelper().downloadBytes(
      bytes,
      'Student_Fee_Statement_${DateTime.now().millisecondsSinceEpoch}.csv',
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Fee statement CSV exported!'), backgroundColor: Color(0xFF059669)),
      );
    }
  }

  Future<void> _downloadInvoicePdf(StudentFeesState state, StudentFeeInvoiceModel inv) async {
    await _generateReceiptPdf(
      student: state.student,
      receiptNumber: inv.latestReceiptNumber ?? inv.invoiceNumber,
      academicYear: inv.academicYear,
      title: inv.title,
      feeType: inv.feeType,
      totalBilled: inv.totalBilled,
      paidAmount: inv.paidAmount,
      balanceAmount: inv.balanceAmount,
      paymentMode: inv.latestPaymentMethod ?? 'Pending / Ledger',
      txRef: inv.latestTransactionRef ?? inv.invoiceNumber,
      dateStr: _fmtDate(inv.latestPaymentDate ?? inv.dueDate),
      status: inv.effectiveStatus,
    );
  }

  Future<void> _downloadReceiptModelPdf(StudentFeesState state, StudentFeeReceiptModel rec) async {
    await _generateReceiptPdf(
      student: state.student,
      receiptNumber: rec.receiptNumber,
      academicYear: rec.academicYear ?? state.summary.academicYear,
      title: rec.invoiceTitle ?? rec.feeType,
      feeType: rec.feeType,
      totalBilled: rec.amountPaid,
      paidAmount: rec.amountPaid,
      balanceAmount: 0,
      paymentMode: rec.paymentMethod,
      txRef: rec.transactionReference ?? '-',
      dateStr: _fmtDate(rec.paymentDate),
      status: _humanStatus(rec.status),
    );
  }

  Future<void> _generateReceiptPdf({
    required StudentFeeProfileSummary student,
    required String receiptNumber,
    required String academicYear,
    required String title,
    required String feeType,
    required double totalBilled,
    required double paidAmount,
    required double balanceAmount,
    required String paymentMode,
    required String txRef,
    required String dateStr,
    required String status,
  }) async {
    final pdf = pw.Document();
    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Container(
              padding: const pw.EdgeInsets.all(18),
              decoration: pw.BoxDecoration(
                color: PdfColor.fromHex('#059669'),
                borderRadius: const pw.BorderRadius.all(pw.Radius.circular(10)),
              ),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(student.instituteName, style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: PdfColors.white)),
                      pw.Text('Official Student Fee Receipt / Statement', style: const pw.TextStyle(fontSize: 11, color: PdfColors.white)),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text(receiptNumber, style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: PdfColors.white)),
                      pw.Text('AY $academicYear', style: const pw.TextStyle(fontSize: 10, color: PdfColors.white)),
                    ],
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 18),
            pw.Text('Student: ${student.fullName} | Class: ${student.className} | Roll: ${student.rollNumber}',
                style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 12),
            pw.Divider(),
            _pdfKV('Fee Description', title),
            _pdfKV('Category', feeType),
            _pdfKV('Payment / Statement Date', dateStr),
            _pdfKV('Payment Mode', paymentMode),
            _pdfKV('Transaction / UTR Reference', txRef),
            _pdfKV('Status', status.toUpperCase()),
            pw.Divider(),
            _pdfKV('Total Billed', 'INR ${totalBilled.toStringAsFixed(2)}'),
            _pdfKV('Amount Paid', 'INR ${paidAmount.toStringAsFixed(2)}'),
            _pdfKV('Remaining Balance', 'INR ${balanceAmount.toStringAsFixed(2)}'),
          ],
        ),
      ),
    );
    final bytes = await pdf.save();
    await getDownloadHelper().downloadBytes(bytes, 'Receipt_$receiptNumber.pdf');
  }

  pw.Widget _pdfKV(String k, String v) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 4),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(k, style: const pw.TextStyle(fontSize: 11, color: PdfColors.grey700)),
          pw.Text(v, style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold)),
        ],
      ),
    );
  }
}

class _KpiCardData {
  final String title;
  final String value;
  final String subtitle;
  final IconData icon;
  final Color color;
  final double? progress;
  final VoidCallback? onTap;

  const _KpiCardData({
    required this.title,
    required this.value,
    required this.subtitle,
    required this.icon,
    required this.color,
    this.progress,
    this.onTap,
  });
}
