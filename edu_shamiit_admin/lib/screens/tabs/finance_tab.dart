import 'dart:async';
import 'dart:math' as math;
import 'package:edu_shamiit_admin/core/file_download_helper.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

class FinanceTab extends ConsumerStatefulWidget {
  final int initialTab;
  final String? instituteId;
  final String? initialVoucherId;

  const FinanceTab({
    super.key,
    this.initialTab = 0,
    this.instituteId,
    this.initialVoucherId,
  });

  @override
  ConsumerState<FinanceTab> createState() => _FinanceTabState();
}

class _FinanceTabState extends ConsumerState<FinanceTab>
    with TickerProviderStateMixin {
  static const int _tabCount = 6;
  static const Color _green = Color(0xFF10B981);
  static const Color _red = Color(0xFFEF4444);
  static const Color _amber = Color(0xFFF59E0B);
  static const Color _blue = Color(0xFF3B82F6);
  static const Color _indigo = Color(0xFF6366F1);
  static const Color _teal = Color(0xFF14B8A6);
  static const Color _violet = Color(0xFF8B5CF6);

  late TabController _tabController;
  StreamSubscription<TabSyncEvent>? _tabSyncSub;
  final Set<int> _visitedTabs = {};

  // Global period context
  String _academicYear = 'All';
  DateTime? _fromDate;
  DateTime? _toDate;

  // Loading & Error states
  bool _isLoadingOverview = true;
  bool _isLoadingLedger = false;
  bool _isLoadingBreakdown = false;
  String? _loadError;
  bool _voucherDeepLinkHandled = false;

  // Overview / P&L / Budgets / Analytics payload
  List<String> _academicYears = ['All', '2026-27'];
  Map<String, dynamic> _kpis = {};
  List<dynamic> _monthlyTrend = [];
  List<dynamic> _revenueBreakdown = [];
  List<dynamic> _expenseBreakdown = [];
  List<dynamic> _pnlStatement = [];
  List<dynamic> _ayComparison = [];
  List<dynamic> _receivablesAging = [];
  List<dynamic> _departmentBudgets = [];
  List<dynamic> _profitInsights = [];

  // Unified General Ledger state
  final TextEditingController _ledgerSearchCtrl = TextEditingController();
  String _ledgerDirection = 'All';
  String _ledgerModule = 'All';
  String _ledgerStatus = 'All';
  final int _ledgerLimit = 25;
  int _ledgerPage = 1;
  int _ledgerTotalCount = 0;
  double _ledgerTotalCredit = 0;
  double _ledgerTotalDebit = 0;
  double _ledgerNetCashflow = 0;
  List<dynamic> _ledgerRows = [];
  String _ledgerSortBy = 'txn_date';
  String _ledgerSortDir = 'DESC';

  // Deep breakdown state (Dues, Payroll, Vendors, Payables, Manual Vouchers)
  List<dynamic> _overdueInvoices = [];
  List<dynamic> _feeByClass = [];
  List<dynamic> _payrollByDept = [];
  List<dynamic> _topVendors = [];
  List<dynamic> _pendingPayables = [];
  List<dynamic> _manualEntries = [];
  String _duesSortBy = 'balance';
  String _duesSortDir = 'DESC';
  String _vouchersSortBy = 'entry_date';
  String _vouchersSortDir = 'DESC';
  String _payablesSortBy = 'amount';
  String _payablesSortDir = 'DESC';

  // Interactive P&L Forecast Simulator Sliders
  double _simFeeRecoveryPct = 50;
  double _simOpsReductionPct = 5;
  double _simPayrollEffPct = 3;

  String? get _effectiveInstituteId {
    if (widget.instituteId != null && widget.instituteId!.trim().isNotEmpty) {
      return widget.instituteId!.trim();
    }
    final user = ref.read(authProvider).userData;
    final sid = user?['effective_institute_id'] ??
        user?['selected_institute_id'] ??
        user?['institute_id'];
    return sid?.toString();
  }

  @override
  void initState() {
    super.initState();
    final initIdx = widget.initialTab.clamp(0, _tabCount - 1);
    _visitedTabs.add(initIdx);
    _tabController = TabController(
      length: _tabCount,
      vsync: this,
      initialIndex: initIdx,
    );
    _tabController.addListener(() {
      if (!mounted || _tabController.indexIsChanging) return;
      final idx = _tabController.index;
      _visitedTabs.add(idx);
      if (kIsWeb) {
        Future.microtask(() {
          try {
            updateTabUrl('/admin/finance', idx);
            dispatchTabChanged();
          } catch (_) {}
        });
      }
      if (idx == 2 && _ledgerRows.isEmpty) {
        _loadLedger();
      } else if ((idx == 3 || idx == 4) && _overdueInvoices.isEmpty && _payrollByDept.isEmpty) {
        _loadBreakdown();
      }
      setState(() {});
    });
    _ledgerSearchCtrl.addListener(() {
      if (!mounted) return;
      _ledgerPage = 1;
      _loadLedger();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAllData());
    _tabSyncSub = listenTabSyncForPath('/admin/finance', (tab) {
      if (!mounted) return;
      final idx = tab.clamp(0, _tabCount - 1);
      _visitedTabs.add(idx);
      if (_tabController.index != idx) {
        _tabController.animateTo(idx);
      }
    });
  }

  @override
  void didUpdateWidget(FinanceTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final idx = widget.initialTab.clamp(0, _tabCount - 1);
        _visitedTabs.add(idx);
        if (_tabController.index != idx) {
          _tabController.animateTo(idx);
        }
      });
    }
  }

  @override
  void dispose() {
    _tabSyncSub?.cancel();
    _tabController.dispose();
    _ledgerSearchCtrl.dispose();
    super.dispose();
  }

  String _buildQueryParams(Map<String, String?> params) {
    final clean = <String, String>{};
    params.forEach((k, v) {
      if (v != null && v.trim().isNotEmpty) {
        clean[k] = v.trim();
      }
    });
    return Uri(queryParameters: clean).query;
  }

  Future<void> _loadAllData() async {
    await Future.wait([
      _loadOverview(),
      _loadLedger(),
      _loadBreakdown(),
    ]);
  }

  Future<void> _loadOverview() async {
    if (!mounted) return;
    setState(() {
      _isLoadingOverview = true;
      _loadError = null;
    });
    try {
      final sid = _effectiveInstituteId;
      final q = _buildQueryParams({
        if (sid != null && sid.isNotEmpty) 'institute_id': sid,
        'academic_year': _academicYear,
        if (_fromDate != null)
          'from_date': DateFormat('yyyy-MM-dd').format(_fromDate!),
        if (_toDate != null)
          'to_date': DateFormat('yyyy-MM-dd').format(_toDate!),
      });
      final resp = await ApiService().get('/finance/overview?$q');
      final data = (resp['data'] is Map)
          ? Map<String, dynamic>.from(resp['data'])
          : <String, dynamic>{};
      if (!mounted) return;
      final discoveredAys = List<String>.from(
        (data['academic_years'] as List? ?? [])
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty),
      );
      setState(() {
        _kpis = Map<String, dynamic>.from(data['kpis'] ?? {});
        _monthlyTrend = List<dynamic>.from(data['monthly_trend'] ?? []);
        _revenueBreakdown = List<dynamic>.from(data['revenue_breakdown'] ?? []);
        _expenseBreakdown = List<dynamic>.from(data['expense_breakdown'] ?? []);
        _pnlStatement = List<dynamic>.from(data['pnl_statement'] ?? []);
        _ayComparison =
            List<dynamic>.from(data['academic_year_comparison'] ?? []);
        _receivablesAging =
            List<dynamic>.from(data['receivables_aging'] ?? []);
        _departmentBudgets =
            List<dynamic>.from(data['department_budgets'] ?? []);
        _profitInsights = List<dynamic>.from(data['profit_insights'] ?? []);
        _academicYears = ['All', ...discoveredAys.where((a) => a != 'All')];
        if (!_academicYears.contains(_academicYear)) {
          _academicYear = 'All';
        }
        _isLoadingOverview = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingOverview = false;
        _loadError = _cleanError(e);
      });
    }
  }

  Future<void> _loadLedger() async {
    if (!mounted) return;
    setState(() => _isLoadingLedger = true);
    try {
      final sid = _effectiveInstituteId;
      final q = _buildQueryParams({
        if (sid != null && sid.isNotEmpty) 'institute_id': sid,
        if (_ledgerSearchCtrl.text.trim().isNotEmpty)
          'search': _ledgerSearchCtrl.text.trim(),
        'entry_type': _ledgerDirection,
        'source_module': _ledgerModule,
        'status': _ledgerStatus,
        'academic_year': _academicYear,
        if (_fromDate != null)
          'from_date': DateFormat('yyyy-MM-dd').format(_fromDate!),
        if (_toDate != null)
          'to_date': DateFormat('yyyy-MM-dd').format(_toDate!),
        'limit': _ledgerLimit.toString(),
        'offset': ((_ledgerPage - 1) * _ledgerLimit).toString(),
        'sort_by': _ledgerSortBy,
        'sort_dir': _ledgerSortDir,
      });
      final resp = await ApiService().get('/finance/ledger?$q');
      final data = (resp['data'] is Map)
          ? Map<String, dynamic>.from(resp['data'])
          : <String, dynamic>{};
      if (!mounted) return;
      setState(() {
        _ledgerTotalCount = (data['total_count'] as num?)?.toInt() ?? 0;
        _ledgerTotalCredit = _num(data['total_credit']);
        _ledgerTotalDebit = _num(data['total_debit']);
        _ledgerNetCashflow = _num(data['net_cashflow']);
        _ledgerRows = List<dynamic>.from(data['rows'] ?? []);
        _isLoadingLedger = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoadingLedger = false);
    }
  }

  Future<void> _loadBreakdown() async {
    if (!mounted) return;
    setState(() => _isLoadingBreakdown = true);
    try {
      final sid = _effectiveInstituteId;
      final q = _buildQueryParams({
        if (sid != null && sid.isNotEmpty) 'institute_id': sid,
        'academic_year': _academicYear,
        'dues_sort_by': _duesSortBy,
        'dues_sort_dir': _duesSortDir,
        'vouchers_sort_by': _vouchersSortBy,
        'vouchers_sort_dir': _vouchersSortDir,
        'payables_sort_by': _payablesSortBy,
        'payables_sort_dir': _payablesSortDir,
      });
      final resp = await ApiService().get('/finance/breakdown?$q');
      final data = (resp['data'] is Map)
          ? Map<String, dynamic>.from(resp['data'])
          : <String, dynamic>{};
      if (!mounted) return;
      setState(() {
        _overdueInvoices = List<dynamic>.from(data['overdue_invoices'] ?? []);
        _feeByClass = List<dynamic>.from(data['fee_by_class'] ?? []);
        _payrollByDept = List<dynamic>.from(data['payroll_by_department'] ?? []);
        _topVendors = List<dynamic>.from(data['top_vendors'] ?? []);
        _pendingPayables = List<dynamic>.from(data['pending_payables'] ?? []);
        _manualEntries = List<dynamic>.from(data['manual_entries'] ?? []);
        _isLoadingBreakdown = false;
      });
      final targetVid = widget.initialVoucherId?.trim() ?? '';
      if (!_voucherDeepLinkHandled && targetVid.isNotEmpty) {
        _voucherDeepLinkHandled = true;
        final match = _manualEntries
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .where((e) => '${e['id'] ?? ''}' == targetVid)
            .firstOrNull;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _visitedTabs.add(4);
          if (_tabController.index != 4) _tabController.animateTo(4);
          if (match != null) {
            _showVoucherDialog(match);
          } else {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Finance voucher not found or already settled.'),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoadingBreakdown = false);
    }
  }

  String _cleanError(Object e) => e
      .toString()
      .replaceAll(RegExp(r'^(ApiException:|Exception:)\s*'), '')
      .trim();

  double _num(dynamic v) =>
      v is num ? v.toDouble() : (double.tryParse(v?.toString() ?? '0') ?? 0);

  String _inr(dynamic val, {bool showSign = false}) {
    final d = _num(val);
    final absVal = d.abs();
    final fmt = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
      decimalDigits: absVal % 1 == 0 ? 0 : 2,
    ).format(absVal);
    if (d < 0) return '-$fmt';
    if (showSign && d > 0) return '+$fmt';
    return fmt;
  }

  String _inrCompact(dynamic val) {
    final d = _num(val);
    final sign = d < 0 ? '-' : '';
    final abs = d.abs();
    if (abs >= 10000000) {
      return '$sign₹${(abs / 10000000).toStringAsFixed(2)} Cr';
    }
    if (abs >= 100000) {
      return '$sign₹${(abs / 100000).toStringAsFixed(2)} L';
    }
    if (abs >= 1000) {
      return '$sign₹${(abs / 1000).toStringAsFixed(1)}K';
    }
    return '$sign₹${abs.toStringAsFixed(0)}';
  }

  String _csvCell(dynamic v) {
    final s = (v ?? '').toString().replaceAll('"', '""');
    return '"$s"';
  }

  void _exportPnlCsv() {
    final rev = _num(_kpis['total_revenue']);
    final lines = <String>[
      'Section,Line Item,Amount (INR),% of Revenue,Academic Year',
      ..._pnlStatement.map((r) {
        final amt = _num(r['amount']);
        final pct = rev > 0 ? ((amt / rev) * 100).toStringAsFixed(2) : '0.00';
        return [
          _csvCell(r['section']),
          _csvCell(r['line_item']),
          amt.toStringAsFixed(2),
          '$pct%',
          _csvCell(_academicYear),
        ].join(',');
      }),
    ];
    downloadFile(lines.join('\n'), 'financial_pnl_$_academicYear.csv');
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('P&L statement exported to CSV'),
        backgroundColor: _green,
      ),
    );
  }

  void _exportLedgerCsv() {
    final lines = <String>[
      'Ref No,Date,Direction,Source Module,Category,Party / Vendor,Description,Amount (INR),Method,Status',
      ..._ledgerRows.map((r) => [
            _csvCell(r['ref_no']),
            _csvCell(r['txn_date']),
            _csvCell(r['direction']),
            _csvCell(r['source_module']),
            _csvCell(r['category']),
            _csvCell(r['party_name']),
            _csvCell(r['description']),
            _num(r['amount']).toStringAsFixed(2),
            _csvCell(r['payment_method']),
            _csvCell(r['status']),
          ].join(',')),
    ];
    downloadFile(lines.join('\n'), 'general_ledger_$_academicYear.csv');
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('General Ledger page exported to CSV'),
        backgroundColor: _green,
      ),
    );
  }

  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final res = await PremiumDateRangeDialog.show(
      context,
      firstDate: DateTime(2020, 1, 1),
      lastDate: DateTime(now.year + 2, 12, 31),
      initialDateRange: (_fromDate != null && _toDate != null)
          ? DateTimeRange(start: _fromDate!, end: _toDate!)
          : DateTimeRange(
              start: DateTime(now.year, now.month, 1),
              end: now,
            ),
      title: 'Select Finance Date Range',
    );
    if (res == null) return;
    if (res.isCleared) {
      setState(() {
        _fromDate = null;
        _toDate = null;
      });
      _loadAllData();
      return;
    }
    final picked = res.toDateTimeRange();
    if (picked != null) {
      setState(() {
        _fromDate = picked.start;
        _toDate = picked.end;
      });
      _loadAllData();
    }
  }

  void _switchToTab(int idx) {
    final clamped = idx.clamp(0, _tabCount - 1);
    _visitedTabs.add(clamped);
    if (_tabController.index != clamped) {
      _tabController.animateTo(clamped);
    }
    if (kIsWeb) {
      updateTabUrl('/admin/finance', clamped);
      dispatchTabChanged();
    }
  }

  // Theme tokens
  Color _cardBg(BuildContext context) => Theme.of(context).cardColor;
  Color _border(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? Colors.white.withValues(alpha: 0.1)
          : const Color(0xFFE2E8F0);
  Color _textPrimary(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? Colors.white
          : const Color(0xFF0F172A);
  Color _textMuted(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFF94A3B8)
          : const Color(0xFF64748B);
  Color _surfaceTint(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? Colors.white.withValues(alpha: 0.04)
          : const Color(0xFFF8FAFC);

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final width = MediaQuery.sizeOf(context).width;
    final isMobile = width < 700;
    final padH = isMobile ? 14.0 : 24.0;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(padH, isMobile ? 14 : 20, padH, 0),
            child: _buildHeaderAndFilters(context, primary, isMobile),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: padH),
            child: _buildTabBar(context, primary),
          ),
          const SizedBox(height: 12),
          if (_loadError != null)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: padH, vertical: 4),
              child: _buildErrorBanner(context),
            ),
          Expanded(
            child: _isLoadingOverview && _kpis.isEmpty
                ? Center(child: CircularProgressIndicator(color: primary))
                : _buildTabBody(padH, isMobile),
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderAndFilters(
      BuildContext context, Color primary, bool isMobile) {
    String title = 'Institute Financial Suite';
    String subtitle =
        'Unified Profit & Loss, cross-module cashflow, receivables aging, payroll & budget intelligence.';
    switch (_tabController.index) {
      case 1:
        title = 'Profit & Loss Statement';
        subtitle =
            'Income Statement across all ERP modules with Academic Year profitability comparisons.';
        break;
      case 2:
        title = 'Unified General Ledger';
        subtitle =
            'Real-time chronological audit trail across Fees, Hostel, Payroll, Fleet, Utilities & Inventory.';
        break;
      case 3:
        title = 'Revenue Streams & Dues';
        subtitle =
            'Accounts Receivable aging, class-wise collection rates & pending student/hostel invoices.';
        break;
      case 4:
        title = 'Expenses, Payroll & Vouchers';
        subtitle =
            'Department salary disbursements, supplier POs, utilities, pending payables & institutional vouchers.';
        break;
      case 5:
        title = 'Budgets & Profit Planner';
        subtitle =
            'Department cost-center budget utilization tracking and live Net Profit simulator.';
        break;
    }

    final ayDropdown = Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: _cardBg(context),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _border(context)),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: _academicYears.contains(_academicYear) ? _academicYear : 'All',
          isDense: true,
          icon: const Icon(Icons.keyboard_arrow_down, size: 18),
          style: GoogleFonts.inter(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: _textPrimary(context),
          ),
          items: _academicYears
              .map((ay) => DropdownMenuItem(
                    value: ay,
                    child: Text(ay == 'All' ? 'All Academic Years' : 'AY $ay'),
                  ))
              .toList(),
          onChanged: (val) {
            if (val == null) return;
            setState(() {
              _academicYear = val;
              _ledgerPage = 1;
            });
            _loadAllData();
          },
        ),
      ),
    );

    final dateBtn = OutlinedButton.icon(
      onPressed: _pickDateRange,
      icon: const Icon(Icons.date_range_outlined, size: 16),
      label: Text(
        (_fromDate != null && _toDate != null)
            ? '${DateFormatter.formatShortDate(_fromDate!)} - ${DateFormatter.formatDate(_toDate!)}'
            : 'Custom Dates',
        style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w500),
      ),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        side: BorderSide(color: _border(context)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );

    final actionButtons = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ayDropdown,
        dateBtn,
        if (_fromDate != null || _toDate != null || _academicYear != 'All')
          TextButton.icon(
            onPressed: () {
              setState(() {
                _academicYear = 'All';
                _fromDate = null;
                _toDate = null;
                _ledgerPage = 1;
              });
              _loadAllData();
            },
            icon: const Icon(Icons.filter_alt_off_outlined, size: 15),
            label: const Text('Reset'),
            style: TextButton.styleFrom(minimumSize: const Size(0, 36)),
          ),
        OutlinedButton.icon(
          onPressed: _tabController.index == 2 ? _exportLedgerCsv : _exportPnlCsv,
          icon: const Icon(Icons.download_outlined, size: 16),
          label: Text(
            _tabController.index == 2 ? 'Export Ledger' : 'Export P&L',
            style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 36),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            side: BorderSide(color: _border(context)),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
        ),
        if (ref.watch(permissionProvider).canCreate('fee_management.screen.finance_suite'))
          ElevatedButton.icon(
            onPressed: () => _showVoucherDialog(null),
            icon: const Icon(Icons.add_rounded, size: 17),
            label: Text(
              'Record Entry',
              style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: primary,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape:
                  RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
          ),
        IconButton(
          tooltip: 'Refresh financial telemetry',
          onPressed: _loadAllData,
          icon: const Icon(Icons.refresh_rounded, size: 19),
        ),
      ],
    );

    if (isMobile) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: GoogleFonts.inter(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: _textPrimary(context),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            subtitle,
            style: GoogleFonts.inter(fontSize: 12.5, color: _textMuted(context)),
          ),
          const SizedBox(height: 10),
          actionButtons,
        ],
      );
    }

    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16,
      runSpacing: 12,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: GoogleFonts.inter(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: _textPrimary(context),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style:
                    GoogleFonts.inter(fontSize: 13, color: _textMuted(context)),
              ),
            ],
          ),
        ),
        actionButtons,
      ],
    );
  }

  static const List<String> _financeTabPermKeys = [
    'fee_management.screen.finance_suite.tab.overview.view',
    'fee_management.screen.finance_suite.tab.pnl_statement.view',
    'fee_management.screen.finance_suite.tab.general_ledger.view',
    'fee_management.screen.finance_suite.tab.revenue_dues.view',
    'fee_management.screen.finance_suite.tab.expenses_payroll.view',
    'fee_management.screen.finance_suite.tab.budgets_forecast.view',
  ];

  bool _canViewFinanceTab(PermissionState perm, int idx) {
    if (perm.isSystemRoot) return true;
    if (idx < 0 || idx >= _financeTabPermKeys.length) return false;
    return perm.canViewTab(_financeTabPermKeys[idx]);
  }

  Widget _buildTabBar(BuildContext context, Color primary) {
    final perm = ref.watch(permissionProvider);
    final visibleIndices = [
      for (int i = 0; i < _tabCount; i++)
        if (_canViewFinanceTab(perm, i)) i,
    ];
    final safeVisible = visibleIndices.isEmpty ? [0] : visibleIndices;
    if (!safeVisible.contains(_tabController.index)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !safeVisible.contains(_tabController.index)) {
          _tabController.animateTo(safeVisible.first);
        }
      });
    }
    const allTabs = [
      Tab(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.dashboard_customize_outlined, size: 16),
            SizedBox(width: 6),
            Text('Overview'),
          ],
        ),
      ),
      Tab(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.account_balance_outlined, size: 16),
            SizedBox(width: 6),
            Text('P&L Statement'),
          ],
        ),
      ),
      Tab(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.receipt_long_outlined, size: 16),
            SizedBox(width: 6),
            Text('General Ledger'),
          ],
        ),
      ),
      Tab(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.trending_up_rounded, size: 16),
            SizedBox(width: 6),
            Text('Revenue & Dues'),
          ],
        ),
      ),
      Tab(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.payments_outlined, size: 16),
            SizedBox(width: 6),
            Text('Expenses & Payroll'),
          ],
        ),
      ),
      Tab(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.track_changes_outlined, size: 16),
            SizedBox(width: 6),
            Text('Budgets & Forecast'),
          ],
        ),
      ),
    ];
    final currentPos = safeVisible.indexOf(_tabController.index);
    final activePos = currentPos >= 0 ? currentPos : 0;

    return DefaultTabController(
      key: ValueKey('finance_tabs_${safeVisible.join("_")}_$activePos'),
      length: safeVisible.length,
      initialIndex: activePos,
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: _cardBg(context),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _border(context)),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: primary,
            unselectedLabelColor: _textMuted(context),
            indicatorColor: primary,
            indicatorWeight: 2.5,
            indicatorSize: TabBarIndicatorSize.tab,
            labelStyle:
                GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
            unselectedLabelStyle:
                GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w500),
            onTap: (pos) {
              if (pos >= 0 && pos < safeVisible.length) {
                final orig = safeVisible[pos];
                if (_tabController.index != orig) {
                  _tabController.animateTo(orig);
                }
              }
            },
            tabs: [for (final orig in safeVisible) allTabs[orig]],
          ),
        ),
      ),
    );
  }

  Widget _buildErrorBanner(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: _red.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _red.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: _red, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _loadError ?? 'Failed to load financial metrics',
              style: GoogleFonts.inter(
                  color: _red, fontSize: 12.5, fontWeight: FontWeight.w500),
            ),
          ),
          TextButton(onPressed: _loadAllData, child: const Text('Retry')),
        ],
      ),
    );
  }

  Widget _buildTabBody(double padH, bool isMobile) {
    final idx = _tabController.index.clamp(0, _tabCount - 1);
    _visitedTabs.add(idx);
    return IndexedStack(
      index: idx,
      children: [
        _visitedTabs.contains(0)
            ? _buildOverviewTab(padH, isMobile)
            : const SizedBox.shrink(),
        _visitedTabs.contains(1)
            ? _buildPnlTab(padH, isMobile)
            : const SizedBox.shrink(),
        _visitedTabs.contains(2)
            ? _buildLedgerTab(padH, isMobile)
            : const SizedBox.shrink(),
        _visitedTabs.contains(3)
            ? _buildRevenueAndDuesTab(padH, isMobile)
            : const SizedBox.shrink(),
        _visitedTabs.contains(4)
            ? _buildExpensesAndPayrollTab(padH, isMobile)
            : const SizedBox.shrink(),
        _visitedTabs.contains(5)
            ? _buildBudgetsAndForecastTab(padH, isMobile)
            : const SizedBox.shrink(),
      ],
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // SHARED CARD & TYPOGRAPHY WIDGETS
  // ════════════════════════════════════════════════════════════════════════

  Widget _panel(
    BuildContext context, {
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(18),
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: _cardBg(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _border(context)),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.03),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
      ),
      child: child,
    );
  }

  Widget _kpiCard(
    BuildContext context, {
    required String label,
    required String value,
    required String subtext,
    required IconData icon,
    required Color accent,
    String? badgeText,
    Color? badgeColor,
    VoidCallback? onTap,
  }) {
    final bc = badgeColor ?? accent;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: _panel(
        context,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(icon, size: 18, color: accent),
                ),
                if (badgeText != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: bc.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      badgeText,
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: bc,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: _textMuted(context),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: GoogleFonts.inter(
                fontSize: 21,
                fontWeight: FontWeight.w700,
                color: _textPrimary(context),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Text(
              subtext,
              style: GoogleFonts.inter(
                fontSize: 11.5,
                color: _textMuted(context),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _badge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: GoogleFonts.inter(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // TAB 0: EXECUTIVE OVERVIEW
  // ════════════════════════════════════════════════════════════════════════

  Widget _buildOverviewTab(double padH, bool isMobile) {
    final primary = Theme.of(context).colorScheme.primary;
    final totalRev = _num(_kpis['total_revenue']);
    final invoicedRev = _num(_kpis['total_invoiced_revenue']);
    final totalExp = _num(_kpis['total_expenses']);
    final netProfit = _num(_kpis['net_profit']);
    final marginPct = _num(_kpis['net_margin_pct']);
    final receivables = _num(_kpis['receivables_total']);
    final payables = _num(_kpis['payables_total']);
    final collectionPct = _num(_kpis['collection_rate_pct']);
    final payrollRatio = _num(_kpis['payroll_ratio_pct']);
    final profitable = netProfit >= 0;

    return RefreshIndicator(
      onRefresh: _loadAllData,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(padH, 0, padH, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Executive KPI Grid
            LayoutBuilder(
              builder: (context, c) {
                final cols = c.maxWidth >= 1200
                    ? 5
                    : (c.maxWidth >= 820 ? 3 : (c.maxWidth >= 520 ? 2 : 1));
                const spacing = 12.0;
                final cardW = (c.maxWidth - spacing * (cols - 1)) / cols;
                final cards = [
                  _kpiCard(
                    context,
                    label: 'Total Revenue (Collected)',
                    value: _inr(totalRev),
                    subtext: 'Invoiced Value: ${_inrCompact(invoicedRev)}',
                    icon: Icons.account_balance_wallet_outlined,
                    accent: _green,
                    badgeText: '${collectionPct.toStringAsFixed(1)}% Coll.',
                    onTap: () => _switchToTab(3),
                  ),
                  _kpiCard(
                    context,
                    label: 'Total Expenditure',
                    value: _inr(totalExp),
                    subtext: 'Payroll Share: ${payrollRatio.toStringAsFixed(1)}%',
                    icon: Icons.payments_outlined,
                    accent: _red,
                    badgeText: 'All Cost Centers',
                    onTap: () => _switchToTab(4),
                  ),
                  _kpiCard(
                    context,
                    label: profitable ? 'Net Operating Profit' : 'Net Operating Loss',
                    value: _inr(netProfit, showSign: true),
                    subtext: 'Net Margin: ${marginPct.toStringAsFixed(2)}%',
                    icon: profitable
                        ? Icons.trending_up_rounded
                        : Icons.trending_down_rounded,
                    accent: profitable ? primary : _red,
                    badgeText: profitable
                        ? '▲ ${marginPct.toStringAsFixed(1)}%'
                        : '▼ ${marginPct.toStringAsFixed(1)}%',
                    badgeColor: profitable ? _green : _red,
                    onTap: () => _switchToTab(1),
                  ),
                  _kpiCard(
                    context,
                    label: 'Pending Receivables (Dues)',
                    value: _inr(receivables),
                    subtext:
                        'Fee ${_inrCompact(_kpis['fee_pending'])} • Hostel ${_inrCompact(_kpis['hostel_pending'])}',
                    icon: Icons.hourglass_top_rounded,
                    accent: _amber,
                    badgeText: 'Recoverable',
                    onTap: () => _switchToTab(3),
                  ),
                  _kpiCard(
                    context,
                    label: 'Pending Payables',
                    value: _inr(payables),
                    subtext:
                        'Payroll ${_inrCompact(_kpis['payroll_pending'])} • PO/Util ${_inrCompact(_num(_kpis['utilities_pending']) + _num(_kpis['inventory_po_pending']))}',
                    icon: Icons.receipt_outlined,
                    accent: _blue,
                    badgeText: 'To Settle',
                    onTap: () => _switchToTab(4),
                  ),
                ];
                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: cards
                      .map((w) => SizedBox(width: cardW, child: w))
                      .toList(),
                );
              },
            ),
            const SizedBox(height: 16),

            // Monthly Cashflow & Academic Year P&L Charts
            LayoutBuilder(
              builder: (context, c) {
                final wide = c.maxWidth >= 980;
                final monthlyCard = _buildMonthlyCashflowChartCard(context);
                final ayCard = _buildAcademicYearComparisonCard(context);
                if (wide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 6, child: monthlyCard),
                      const SizedBox(width: 14),
                      Expanded(flex: 5, child: ayCard),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    monthlyCard,
                    const SizedBox(height: 14),
                    ayCard,
                  ],
                );
              },
            ),
            const SizedBox(height: 16),

            // Revenue Stream Donut & Expense Cost Center Donut
            LayoutBuilder(
              builder: (context, c) {
                final wide = c.maxWidth >= 920;
                final revPie = _buildDonutBreakdownCard(
                  context,
                  title: 'Revenue Mix by Channel',
                  subtitle: 'Cash inflows across Tuition, Hostel, Transport & Inventory',
                  items: _revenueBreakdown,
                  palette: [_green, primary, _blue, _teal, _violet],
                );
                final expPie = _buildDonutBreakdownCard(
                  context,
                  title: 'Expenditure Mix by Cost Center',
                  subtitle: 'Payroll, Procurement, Utilities, Fleet & Maintenance spend',
                  items: _expenseBreakdown,
                  palette: [_red, _amber, _indigo, _blue, _violet],
                );
                if (wide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: revPie),
                      const SizedBox(width: 14),
                      Expanded(child: expPie),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    revPie,
                    const SizedBox(height: 14),
                    expPie,
                  ],
                );
              },
            ),
            const SizedBox(height: 16),

            // Management Profit Growth & Loss Minimization Playbook
            _buildProfitPlaybookCard(context, primary),
            const SizedBox(height: 16),

            // Cross-System Departmental Financial Pulse
            _buildCrossModulePulseCard(context, primary),
          ],
        ),
      ),
    );
  }

  Widget _buildMonthlyCashflowChartCard(BuildContext context) {
    final months = _monthlyTrend;
    double maxY = 100000;
    for (final m in months) {
      final r = _num(m['revenue']);
      final e = _num(m['expense']);
      if (r > maxY) maxY = r;
      if (e > maxY) maxY = e;
    }
    maxY = maxY * 1.18;

    return _panel(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Monthly Revenue vs Expenditure',
                    style: GoogleFonts.inter(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      color: _textPrimary(context),
                    ),
                  ),
                  Text(
                    'Cash inflows vs payroll & operational outflows',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: _textMuted(context),
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _legendDot('Revenue', _green),
                  const SizedBox(width: 12),
                  _legendDot('Expense', _red),
                ],
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (months.isEmpty)
            SizedBox(
              height: 230,
              child: Center(
                child: Text(
                  'No monthly cashflow entries recorded for this period yet.',
                  style: GoogleFonts.inter(color: _textMuted(context)),
                ),
              ),
            )
          else
            SizedBox(
              height: 245,
              child: BarChart(
                BarChartData(
                  maxY: maxY,
                  barTouchData: BarTouchData(
                    touchTooltipData: BarTouchTooltipData(
                      tooltipBgColor: const Color(0xFF0F172A),
                      getTooltipItem: (group, groupIndex, rod, rodIndex) {
                        final m = months[group.x.toInt()];
                        final rev = _num(m['revenue']);
                        final exp = _num(m['expense']);
                        final net = rev - exp;
                        return BarTooltipItem(
                          '${m['label']}\n'
                          'Revenue: ${_inr(rev)}\n'
                          'Expense: ${_inr(exp)}\n'
                          'Net: ${_inr(net, showSign: true)}',
                          GoogleFonts.inter(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        );
                      },
                    ),
                  ),
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    getDrawingHorizontalLine: (_) => FlLine(
                      color: _border(context),
                      strokeWidth: 1,
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 60,
                        getTitlesWidget: (v, _) => Text(
                          _inrCompact(v),
                          style: GoogleFonts.inter(
                            fontSize: 10.5,
                            color: _textMuted(context),
                          ),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 28,
                        getTitlesWidget: (v, _) {
                          final i = v.toInt();
                          if (i < 0 || i >= months.length) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              months[i]['label']?.toString() ?? '',
                              style: GoogleFonts.inter(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w500,
                                color: _textMuted(context),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  barGroups: List.generate(months.length, (i) {
                    final m = months[i];
                    final rodW = months.length > 8 ? 8.0 : 14.0;
                    return BarChartGroupData(
                      x: i,
                      barsSpace: 4,
                      barRods: [
                        BarChartRodData(
                          toY: _num(m['revenue']),
                          color: _green,
                          width: rodW,
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(4)),
                        ),
                        BarChartRodData(
                          toY: _num(m['expense']),
                          color: _red,
                          width: rodW,
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(4)),
                        ),
                      ],
                    );
                  }),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildAcademicYearComparisonCard(BuildContext context) {
    final years = _ayComparison;
    double maxY = 100000;
    for (final y in years) {
      final r = _num(y['revenue']);
      final e = _num(y['expenses']);
      if (r > maxY) maxY = r;
      if (e > maxY) maxY = e;
    }
    maxY = maxY * 1.18;

    return _panel(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Profit & Loss by Academic Year',
                      style: GoogleFonts.inter(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: _textPrimary(context),
                      ),
                    ),
                    Text(
                      'Multi-year surplus, invoiced fees & expenditure trajectory',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: _textMuted(context),
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: () => _switchToTab(1),
                child: const Text('Full P&L →'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (years.isEmpty)
            SizedBox(
              height: 220,
              child: Center(
                child: Text(
                  'No academic year comparison data available.',
                  style: GoogleFonts.inter(color: _textMuted(context)),
                ),
              ),
            )
          else ...[
            SizedBox(
              height: 170,
              child: BarChart(
                BarChartData(
                  maxY: maxY,
                  barTouchData: BarTouchData(
                    touchTooltipData: BarTouchTooltipData(
                      tooltipBgColor: const Color(0xFF0F172A),
                      getTooltipItem: (group, groupIndex, rod, rodIndex) {
                        final y = years[group.x.toInt()];
                        return BarTooltipItem(
                          'AY ${y['academic_year']}\n'
                          'Cash Rev: ${_inr(y['revenue'])}\n'
                          'Expenses: ${_inr(y['expenses'])}\n'
                          'Net P&L: ${_inr(y['net_profit'], showSign: true)} (${y['margin_pct']}%)',
                          GoogleFonts.inter(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        );
                      },
                    ),
                  ),
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    getDrawingHorizontalLine: (_) =>
                        FlLine(color: _border(context), strokeWidth: 1),
                  ),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 58,
                        getTitlesWidget: (v, _) => Text(
                          _inrCompact(v),
                          style: GoogleFonts.inter(
                              fontSize: 10.5, color: _textMuted(context)),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 26,
                        getTitlesWidget: (v, _) {
                          final i = v.toInt();
                          if (i < 0 || i >= years.length) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              years[i]['academic_year']?.toString() ?? '',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: _textPrimary(context),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  barGroups: List.generate(years.length, (i) {
                    final y = years[i];
                    return BarChartGroupData(
                      x: i,
                      barsSpace: 4,
                      barRods: [
                        BarChartRodData(
                          toY: _num(y['revenue']),
                          color: _blue,
                          width: 12,
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(4)),
                        ),
                        BarChartRodData(
                          toY: _num(y['expenses']),
                          color: _amber,
                          width: 12,
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(4)),
                        ),
                      ],
                    );
                  }),
                ),
              ),
            ),
            const SizedBox(height: 12),
            ...years.map((y) {
              final net = _num(y['net_profit']);
              final ok = net >= 0;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Text(
                      'AY ${y['academic_year']}',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: _textPrimary(context),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      'Rev ${_inrCompact(y['revenue'])}',
                      style: GoogleFonts.inter(
                          fontSize: 11.5, color: _textMuted(context)),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Exp ${_inrCompact(y['expenses'])}',
                      style: GoogleFonts.inter(
                          fontSize: 11.5, color: _textMuted(context)),
                    ),
                    const SizedBox(width: 10),
                    _badge(
                      '${ok ? '▲' : '▼'} ${_inrCompact(net)}',
                      ok ? _green : _red,
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  Widget _buildDonutBreakdownCard(
    BuildContext context, {
    required String title,
    required String subtitle,
    required List<dynamic> items,
    required List<Color> palette,
  }) {
    final activeItems = items.where((e) => _num(e['amount']) > 0).toList();
    return _panel(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: GoogleFonts.inter(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: _textPrimary(context),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: GoogleFonts.inter(fontSize: 12, color: _textMuted(context)),
          ),
          const SizedBox(height: 16),
          if (activeItems.isEmpty)
            SizedBox(
              height: 180,
              child: Center(
                child: Text(
                  'No recorded amounts for this filter.',
                  style: GoogleFonts.inter(color: _textMuted(context)),
                ),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, c) {
                final sideBySide = c.maxWidth >= 430;
                final pie = SizedBox(
                  height: 170,
                  width: 170,
                  child: PieChart(
                    PieChartData(
                      centerSpaceRadius: 44,
                      sectionsSpace: 2,
                      sections: List.generate(activeItems.length, (i) {
                        final it = activeItems[i];
                        final pct = _num(it['pct']);
                        return PieChartSectionData(
                          color: palette[i % palette.length],
                          value: _num(it['amount']),
                          radius: 34,
                          title: pct >= 7 ? '${pct.toStringAsFixed(0)}%' : '',
                          titleStyle: GoogleFonts.inter(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        );
                      }),
                    ),
                  ),
                );
                final legend = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: List.generate(activeItems.length, (i) {
                    final it = activeItems[i];
                    final col = palette[i % palette.length];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: col,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              it['category']?.toString() ?? '',
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: _textPrimary(context),
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            '${_inrCompact(it['amount'])} (${_num(it['pct']).toStringAsFixed(1)}%)',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: _textPrimary(context),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                );
                if (sideBySide) {
                  return Row(
                    children: [
                      pie,
                      const SizedBox(width: 18),
                      Expanded(child: legend),
                    ],
                  );
                }
                return Column(
                  children: [
                    Center(child: pie),
                    const SizedBox(height: 14),
                    legend,
                  ],
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildProfitPlaybookCard(BuildContext context, Color primary) {
    return _panel(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(Icons.auto_graph_rounded, size: 18, color: primary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Profit Growth & Loss Minimization Playbook',
                      style: GoogleFonts.inter(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: _textPrimary(context),
                      ),
                    ),
                    Text(
                      'Actionable financial opportunities detected from real institute balances',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: _textMuted(context),
                      ),
                    ),
                  ],
                ),
              ),
              TextButton.icon(
                onPressed: () => _switchToTab(5),
                icon: const Icon(Icons.tune_rounded, size: 15),
                label: const Text('Simulate P&L'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (_profitInsights.isEmpty)
            Text(
              'Financial operations look balanced with no major leakage detected.',
              style: GoogleFonts.inter(color: _textMuted(context)),
            )
          else
            LayoutBuilder(
              builder: (context, c) {
                final cols = c.maxWidth >= 1050
                    ? 3
                    : (c.maxWidth >= 650 ? 2 : 1);
                const gap = 12.0;
                final cardW = (c.maxWidth - gap * (cols - 1)) / cols;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: _profitInsights.map((ins) {
                    final sev = (ins['severity'] ?? 'medium').toString();
                    final sevCol = sev == 'high'
                        ? _red
                        : (sev == 'medium' ? _amber : _blue);
                    final targetTab = (ins['action_tab'] as num?)?.toInt() ?? 0;
                    return Container(
                      width: cardW,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: _surfaceTint(context),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: _border(context)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              _badge(
                                '+${_inrCompact(ins['impact_amount'])} Impact',
                                _green,
                              ),
                              _badge(sev.toUpperCase(), sevCol),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            ins['title']?.toString() ?? '',
                            style: GoogleFonts.inter(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: _textPrimary(context),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            ins['recommendation']?.toString() ?? '',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              height: 1.4,
                              color: _textMuted(context),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: () => _switchToTab(targetTab),
                              style: TextButton.styleFrom(
                                  minimumSize: const Size(0, 30)),
                              child: const Text('Take Action →'),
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
      ),
    );
  }

  Widget _buildCrossModulePulseCard(BuildContext context, Color primary) {
    final items = [
      (
        'Tuition & Academic Fees',
        _inr(_kpis['tuition_collected']),
        'Pending ${_inrCompact(_kpis['fee_pending'])}',
        Icons.school_outlined,
        primary,
        3
      ),
      (
        'Hostel Accommodation',
        _inr(_kpis['hostel_collected']),
        'Pending ${_inrCompact(_kpis['hostel_pending'])}',
        Icons.hotel_outlined,
        _indigo,
        3
      ),
      (
        'Staff Payroll & Advances',
        _inr(_kpis['payroll_paid']),
        'Pending ${_inrCompact(_kpis['payroll_pending'])}',
        Icons.badge_outlined,
        _red,
        4
      ),
      (
        'Inventory Sales & POs',
        _inrCompact(_kpis['inventory_sales_invoiced']),
        'PO Spend ${_inrCompact(_kpis['inventory_po_spend'])}',
        Icons.inventory_2_outlined,
        _teal,
        4
      ),
      (
        'Fleet & Transport Ops',
        _inr(_kpis['fleet_spend']),
        'Fee Coll. ${_inrCompact(_kpis['transport_fee_collected'])}',
        Icons.directions_bus_outlined,
        _amber,
        4
      ),
      (
        'Campus Utilities & Maint.',
        _inr(_num(_kpis['utilities_spend']) +
            _num(_kpis['campus_maintenance_spend']) +
            _num(_kpis['hostel_maintenance_spend'])),
        'Pending Bills ${_inrCompact(_kpis['utilities_pending'])}',
        Icons.bolt_outlined,
        _blue,
        4
      ),
    ];

    return _panel(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Institute-Wide Financial Footprint (All ERP Modules)',
            style: GoogleFonts.inter(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: _textPrimary(context),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            'Click any channel card to inspect line-item transactions, dues, or payouts',
            style: GoogleFonts.inter(fontSize: 12, color: _textMuted(context)),
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, c) {
              final cols = c.maxWidth >= 1050
                  ? 3
                  : (c.maxWidth >= 620 ? 2 : 1);
              const gap = 12.0;
              final cardW = (c.maxWidth - gap * (cols - 1)) / cols;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: items.map((it) {
                  return InkWell(
                    onTap: () => _switchToTab(it.$6),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      width: cardW,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: _surfaceTint(context),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: _border(context)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: it.$5.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(it.$4, color: it.$5, size: 20),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  it.$1,
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: _textMuted(context),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  it.$2,
                                  style: GoogleFonts.inter(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: _textPrimary(context),
                                  ),
                                ),
                                Text(
                                  it.$3,
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    color: _textMuted(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.chevron_right_rounded,
                              color: _textMuted(context), size: 18),
                        ],
                      ),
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

  Widget _legendDot(String label, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: _textMuted(context),
          ),
        ),
      ],
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // TAB 1: PROFIT & LOSS STATEMENT (MULTI-YEAR & ACCRUAL VS CASH)
  // ════════════════════════════════════════════════════════════════════════

  Widget _buildPnlTab(double padH, bool isMobile) {
    final totalRev = _num(_kpis['total_revenue']);
    final invoicedRev = _num(_kpis['total_invoiced_revenue']);
    final totalExp = _num(_kpis['total_expenses']);
    final netProfit = _num(_kpis['net_profit']);
    final accrualProfit = invoicedRev - totalExp;
    final primary = Theme.of(context).colorScheme.primary;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(padH, 0, padH, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, c) {
              final cols = c.maxWidth >= 900 ? 4 : (c.maxWidth >= 560 ? 2 : 1);
              const gap = 12.0;
              final w = (c.maxWidth - gap * (cols - 1)) / cols;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  SizedBox(
                    width: w,
                    child: _kpiCard(
                      context,
                      label: 'Cash Basis Revenue',
                      value: _inr(totalRev),
                      subtext: 'Realized receipts & payments',
                      icon: Icons.payments_outlined,
                      accent: _green,
                    ),
                  ),
                  SizedBox(
                    width: w,
                    child: _kpiCard(
                      context,
                      label: 'Accrual Basis (Invoiced)',
                      value: _inr(invoicedRev),
                      subtext: 'Includes pending dues & sales',
                      icon: Icons.description_outlined,
                      accent: _blue,
                    ),
                  ),
                  SizedBox(
                    width: w,
                    child: _kpiCard(
                      context,
                      label: 'Cash Basis Net P&L',
                      value: _inr(netProfit, showSign: true),
                      subtext:
                          'Margin: ${_num(_kpis['net_margin_pct']).toStringAsFixed(2)}%',
                      icon: netProfit >= 0
                          ? Icons.trending_up_rounded
                          : Icons.trending_down_rounded,
                      accent: netProfit >= 0 ? primary : _red,
                    ),
                  ),
                  SizedBox(
                    width: w,
                    child: _kpiCard(
                      context,
                      label: 'Projected Accrual P&L',
                      value: _inr(accrualProfit, showSign: true),
                      subtext: 'If 100% invoiced revenue collected',
                      icon: Icons.insights_rounded,
                      accent: accrualProfit >= 0 ? _teal : _red,
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 16),

          // Audited Income Statement Matrix
          _panel(
            context,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Statement of Profit & Loss (${_academicYear == 'All' ? 'All Academic Years' : 'AY $_academicYear'})',
                          style: GoogleFonts.inter(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: _textPrimary(context),
                          ),
                        ),
                        Text(
                          'Consolidated across Tuition, Hostel, Transport, Inventory, Library, Payroll & Facilities',
                          style: GoogleFonts.inter(
                              fontSize: 12, color: _textMuted(context)),
                        ),
                      ],
                    ),
                    OutlinedButton.icon(
                      onPressed: _exportPnlCsv,
                      icon: const Icon(Icons.download_outlined, size: 16),
                      label: const Text('Download Statement CSV'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                LayoutBuilder(
                  builder: (context, tc) => SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minWidth: math.max(660, tc.maxWidth),
                      ),
                      child: ResizableTable(
                        storageKey: 'finance_pnl_statement_v2',
                        columnWidths: const {
                          0: FlexColumnWidth(3.2),
                          1: FlexColumnWidth(1.2),
                          2: FlexColumnWidth(1.4),
                          3: FlexColumnWidth(1.0),
                        },
                      border: TableBorder(
                        horizontalInside: BorderSide(color: _border(context)),
                      ),
                      children: [
                        TableRow(
                          decoration: BoxDecoration(
                            color: _surfaceTint(context),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          children: [
                            _th('Account / Line Item'),
                            _th('Category'),
                            _th('Amount (INR)'),
                            _th('% of Revenue'),
                          ],
                        ),
                        ..._pnlStatement.map((row) {
                          final isTotal = row['is_total'] == true;
                          final sec = row['section']?.toString() ?? '';
                          final amt = _num(row['amount']);
                          final pct = totalRev > 0
                              ? '${((amt / totalRev) * 100).toStringAsFixed(1)}%'
                              : '0.0%';
                          final secColor = sec == 'REVENUE'
                              ? _green
                              : (sec == 'EXPENSE'
                                  ? _red
                                  : (amt >= 0 ? _green : _red));
                          return TableRow(
                            decoration: isTotal
                                ? BoxDecoration(
                                    color: secColor.withValues(alpha: 0.08),
                                  )
                                : null,
                            children: [
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 12),
                                child: Text(
                                  row['line_item']?.toString() ?? '',
                                  style: GoogleFonts.inter(
                                    fontSize: isTotal ? 13.5 : 13,
                                    fontWeight: isTotal
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: _textPrimary(context),
                                  ),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: _badge(sec, secColor),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 12),
                                child: Text(
                                  _inr(amt, showSign: sec == 'NET'),
                                  style: GoogleFonts.inter(
                                    fontSize: isTotal ? 14 : 13,
                                    fontWeight: isTotal
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    color: isTotal
                                        ? secColor
                                        : _textPrimary(context),
                                  ),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 12),
                                child: Text(
                                  pct,
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: isTotal
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: _textMuted(context),
                                  ),
                                ),
                              ),
                            ],
                          );
                        }),
                      ],
                    ),
                  ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Multi-Academic-Year Comparison Table
          _panel(
            context,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Academic Year-over-Year Profitability Summary',
                  style: GoogleFonts.inter(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: _textPrimary(context),
                  ),
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, tc) => SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minWidth: math.max(660, tc.maxWidth),
                      ),
                      child: ResizableTable(
                        storageKey: 'finance_ay_comparison_v2',
                        columnWidths: const {
                          0: FlexColumnWidth(1.2),
                          1: FlexColumnWidth(1.3),
                          2: FlexColumnWidth(1.3),
                          3: FlexColumnWidth(1.3),
                          4: FlexColumnWidth(1.3),
                          5: FlexColumnWidth(1.0),
                        },
                      border: TableBorder(
                        horizontalInside: BorderSide(color: _border(context)),
                      ),
                      children: [
                        TableRow(
                          decoration:
                              BoxDecoration(color: _surfaceTint(context)),
                          children: [
                            _th('Academic Year'),
                            _th('Cash Revenue'),
                            _th('Invoiced Billed'),
                            _th('Expenditure'),
                            _th('Net Profit / (Loss)'),
                            _th('Net Margin %'),
                          ],
                        ),
                        ..._ayComparison.map((y) {
                          final net = _num(y['net_profit']);
                          final ok = net >= 0;
                          return TableRow(
                            children: [
                              _td(
                                (y['academic_year'] != null &&
                                        y['academic_year'].toString().trim().isNotEmpty &&
                                        y['academic_year'].toString() != 'null')
                                    ? 'AY ${y['academic_year']}'
                                    : 'Current AY',
                                bold: true,
                              ),
                              _td(_inr(y['revenue'])),
                              _td(_inr(y['invoiced'])),
                              _td(_inr(y['expenses'])),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: _badge(
                                    _inr(net, showSign: true),
                                    ok ? _green : _red,
                                  ),
                                ),
                              ),
                              _td(
                                '${_num(y['margin_pct']).toStringAsFixed(1)}%',
                                color: ok ? _green : _red,
                                bold: true,
                              ),
                            ],
                          );
                        }),
                      ],
                    ),
                  ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // TAB 2: UNIFIED GENERAL LEDGER
  // ════════════════════════════════════════════════════════════════════════

  Widget _buildLedgerTab(double padH, bool isMobile) {
    final totalPages =
        (_ledgerTotalCount / _ledgerLimit).ceil().clamp(1, 9999);
    const modules = [
      'All',
      'Student Fees',
      'Hostel',
      'Staff Payroll',
      'Inventory',
      'Fleet & Transport',
      'Campus & Utilities',
      'Library',
      'General Voucher',
    ];
    const directions = ['All', 'Credit', 'Debit'];
    const statuses = [
      'All',
      'Success',
      'Completed',
      'Paid',
      'Pending',
      'Posted',
      'Delivered',
    ];

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(padH, 0, padH, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _panel(
            context,
            padding: const EdgeInsets.all(14),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: isMobile ? double.infinity : 260,
                  height: 38,
                  child: TextField(
                    controller: _ledgerSearchCtrl,
                    decoration: InputDecoration(
                      hintText: 'Search ref, party, category, notes...',
                      hintStyle: GoogleFonts.inter(fontSize: 12.5),
                      prefixIcon: const Icon(Icons.search, size: 17),
                      contentPadding: const EdgeInsets.symmetric(vertical: 0),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ),
                _filterDropdown('Direction', _ledgerDirection, directions, (v) {
                  setState(() {
                    _ledgerDirection = v;
                    _ledgerPage = 1;
                  });
                  _loadLedger();
                }),
                _filterDropdown('Module', _ledgerModule, modules, (v) {
                  setState(() {
                    _ledgerModule = v;
                    _ledgerPage = 1;
                  });
                  _loadLedger();
                }),
                _filterDropdown('Status', _ledgerStatus, statuses, (v) {
                  setState(() {
                    _ledgerStatus = v;
                    _ledgerPage = 1;
                  });
                  _loadLedger();
                }),
                OutlinedButton.icon(
                  onPressed: _exportLedgerCsv,
                  icon: const Icon(Icons.download_outlined, size: 16),
                  label: const Text('CSV'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 38)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Live Filtered Totals Strip
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              _badge('Matching Entries: $_ledgerTotalCount', _blue),
              _badge('Filtered Credits: ${_inr(_ledgerTotalCredit)}', _green),
              _badge('Filtered Debits: ${_inr(_ledgerTotalDebit)}', _red),
              _badge(
                'Filtered Net: ${_inr(_ledgerNetCashflow, showSign: true)}',
                _ledgerNetCashflow >= 0 ? _green : _red,
              ),
            ],
          ),
          const SizedBox(height: 12),

          _panel(
            context,
            padding: const EdgeInsets.all(0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_isLoadingLedger)
                  const LinearProgressIndicator(minHeight: 2),
                if (_ledgerRows.isEmpty && !_isLoadingLedger)
                  Padding(
                    padding: const EdgeInsets.all(36),
                    child: Center(
                      child: Text(
                        'No ledger entries match the current filters.',
                        style: GoogleFonts.inter(color: _textMuted(context)),
                      ),
                    ),
                  )
                else
                  LayoutBuilder(
                    builder: (context, tc) => SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: math.max(960, tc.maxWidth),
                        ),
                        child: ResizableTable(
                          storageKey: 'finance_general_ledger_v2',
                          columnWidths: const {
                            0: FixedColumnWidth(120),
                            1: FixedColumnWidth(120),
                            2: FixedColumnWidth(84),
                            3: FlexColumnWidth(1.2),
                            4: FlexColumnWidth(1.4),
                            5: FlexColumnWidth(1.6),
                            6: FixedColumnWidth(116),
                            7: FixedColumnWidth(100),
                            8: FixedColumnWidth(96),
                          },
                        border: TableBorder(
                          horizontalInside:
                              BorderSide(color: _border(context)),
                        ),
                        children: [
                          TableRow(
                            decoration:
                                BoxDecoration(color: _surfaceTint(context)),
                            children: [
                              _thSort('Ref No', 'ref_no', _ledgerSortBy, _ledgerSortDir, _toggleLedgerSort),
                              _thSort('Date', 'txn_date', _ledgerSortBy, _ledgerSortDir, _toggleLedgerSort),
                              _thSort('Type', 'direction', _ledgerSortBy, _ledgerSortDir, _toggleLedgerSort),
                              _thSort('Source Module', 'source_module', _ledgerSortBy, _ledgerSortDir, _toggleLedgerSort),
                              _thSort('Party / Payee', 'party_name', _ledgerSortBy, _ledgerSortDir, _toggleLedgerSort),
                              _thSort('Description', 'description', _ledgerSortBy, _ledgerSortDir, _toggleLedgerSort),
                              _thSort('Amount', 'amount', _ledgerSortBy, _ledgerSortDir, _toggleLedgerSort),
                              _thSort('Status', 'status', _ledgerSortBy, _ledgerSortDir, _toggleLedgerSort),
                              _th('Actions'),
                            ],
                          ),
                          ..._ledgerRows.map((r) {
                            final isCredit = r['direction'] == 'Credit';
                            final col = isCredit ? _green : _red;
                            final st = (r['status'] ?? 'Posted').toString();
                            final stLower = st.toLowerCase();
                            final stCol = (stLower.contains('success') ||
                                    stLower.contains('paid') ||
                                    stLower.contains('completed') ||
                                    stLower.contains('posted') ||
                                    stLower.contains('delivered'))
                                ? _green
                                : (stLower.contains('pending') ||
                                        stLower.contains('wait') ||
                                        stLower.contains('partial')
                                    ? _amber
                                    : _blue);
                            final editable = r['is_editable'] == true;
                            return TableRow(
                              children: [
                                _td(r['ref_no']?.toString() ?? '—', bold: true),
                                _td(_formatTableDate(r['txn_date']),
                                    tooltip: r['txn_date']?.toString()),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 10),
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: _badge(
                                        isCredit ? 'IN' : 'OUT', col),
                                  ),
                                ),
                                _td('${r['source_module']} • ${r['category']}'),
                                _td(r['party_name']?.toString() ?? '—'),
                                _td(r['description']?.toString() ?? '—'),
                                _td(
                                  _inr(isCredit
                                      ? _num(r['amount'])
                                      : -_num(r['amount']), showSign: true),
                                  color: col,
                                  bold: true,
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 10),
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: _badge(st, stCol),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 6),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        tooltip: 'Inspect details',
                                        style: IconButton.styleFrom(
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                          minimumSize: const Size(30, 30),
                                          maximumSize: const Size(30, 30),
                                          padding: EdgeInsets.zero,
                                        ),
                                        icon: const Icon(
                                            Icons.visibility_outlined,
                                            size: 16),
                                        onPressed: () =>
                                            _showLedgerDetailDialog(r),
                                      ),
                                      if (editable &&
                                          ref.watch(permissionProvider).canDelete('fee_management.screen.finance_suite'))
                                        IconButton(
                                          tooltip: 'Delete voucher',
                                          style: IconButton.styleFrom(
                                            tapTargetSize: MaterialTapTargetSize
                                                .shrinkWrap,
                                            minimumSize: const Size(30, 30),
                                            maximumSize: const Size(30, 30),
                                            padding: EdgeInsets.zero,
                                          ),
                                          icon: const Icon(
                                              Icons.delete_outline_rounded,
                                              size: 16,
                                              color: _red),
                                          onPressed: () =>
                                              _deleteVoucher(r['id'].toString()),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          }),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      Text(
                        'Page $_ledgerPage of $totalPages ($_ledgerTotalCount total)',
                        style: GoogleFonts.inter(
                            fontSize: 12, color: _textMuted(context)),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            onPressed: _ledgerPage > 1
                                ? () {
                                    setState(() => _ledgerPage--);
                                    _loadLedger();
                                  }
                                : null,
                            icon: const Icon(Icons.chevron_left),
                          ),
                          IconButton(
                            onPressed: _ledgerPage < totalPages
                                ? () {
                                    setState(() => _ledgerPage++);
                                    _loadLedger();
                                  }
                                : null,
                            icon: const Icon(Icons.chevron_right),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // TAB 3: REVENUE STREAMS & RECEIVABLES AGING
  // ════════════════════════════════════════════════════════════════════════

  Widget _buildRevenueAndDuesTab(double padH, bool isMobile) {
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(padH, 0, padH, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, c) {
              final cols = c.maxWidth >= 950 ? 4 : (c.maxWidth >= 560 ? 2 : 1);
              const gap = 12.0;
              final w = (c.maxWidth - gap * (cols - 1)) / cols;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  SizedBox(
                    width: w,
                    child: _kpiCard(
                      context,
                      label: 'Student Fee Billed vs Coll.',
                      value: _inr(_kpis['fee_collected']),
                      subtext:
                          'Billed ${_inrCompact(_kpis['fee_billed'])} • Due ${_inrCompact(_kpis['fee_pending'])}',
                      icon: Icons.school_outlined,
                      accent: _green,
                    ),
                  ),
                  SizedBox(
                    width: w,
                    child: _kpiCard(
                      context,
                      label: 'Hostel Billed vs Coll.',
                      value: _inr(_kpis['hostel_collected']),
                      subtext:
                          'Billed ${_inrCompact(_kpis['hostel_billed'])} • Due ${_inrCompact(_kpis['hostel_pending'])}',
                      icon: Icons.hotel_outlined,
                      accent: _indigo,
                    ),
                  ),
                  SizedBox(
                    width: w,
                    child: _kpiCard(
                      context,
                      label: 'Inventory Store Sales',
                      value: _inr(_kpis['inventory_sales_invoiced']),
                      subtext:
                          'Paid ${_inrCompact(_kpis['inventory_sales_collected'])} • Unpaid ${_inrCompact(_kpis['inventory_sales_pending'])}',
                      icon: Icons.storefront_outlined,
                      accent: _amber,
                    ),
                  ),
                  SizedBox(
                    width: w,
                    child: _kpiCard(
                      context,
                      label: 'Concessions & Refunds',
                      value: _inr(_num(_kpis['concessions_total']) +
                          _num(_kpis['refunds_total'])),
                      subtext:
                          'Concessions ${_inrCompact(_kpis['concessions_total'])} • Refunds ${_inrCompact(_kpis['refunds_total'])}',
                      icon: Icons.discount_outlined,
                      accent: _red,
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 16),

          // Receivables Aging & Class Collection Performance
          LayoutBuilder(
            builder: (context, c) {
              final wide = c.maxWidth >= 960;
              final agingCard = _buildReceivablesAgingCard(context);
              final classCard = _buildClassCollectionCard(context);
              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 5, child: agingCard),
                    const SizedBox(width: 14),
                    Expanded(flex: 6, child: classCard),
                  ],
                );
              }
              return Column(
                children: [agingCard, const SizedBox(height: 14), classCard],
              );
            },
          ),
          const SizedBox(height: 16),

          // Priority Overdue Invoices Table
          _panel(
            context,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Priority Pending & Overdue Invoices (Student Fees & Hostel)',
                  style: GoogleFonts.inter(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: _textPrimary(context),
                  ),
                ),
                const SizedBox(height: 12),
                if (_isLoadingBreakdown)
                  const LinearProgressIndicator(minHeight: 2)
                else if (_overdueInvoices.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No pending or overdue invoices for this academic year.',
                      style: GoogleFonts.inter(color: _textMuted(context)),
                    ),
                  )
                else
                  LayoutBuilder(
                    builder: (context, tc) => SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: math.max(760, tc.maxWidth),
                        ),
                        child: ResizableTable(
                          storageKey: 'finance_overdue_invoices_v2',
                        columnWidths: const {
                          0: FixedColumnWidth(135),
                          1: FixedColumnWidth(115),
                          2: FlexColumnWidth(1.4),
                          3: FixedColumnWidth(100),
                          4: FixedColumnWidth(95),
                          5: FixedColumnWidth(115),
                          6: FixedColumnWidth(105),
                        },
                        border: TableBorder(
                          horizontalInside:
                              BorderSide(color: _border(context)),
                        ),
                        children: [
                          TableRow(
                            decoration:
                                BoxDecoration(color: _surfaceTint(context)),
                            children: [
                              _thSort('Invoice #', 'invoice_number', _duesSortBy, _duesSortDir, _toggleDuesSort),
                              _thSort('Source', 'source', _duesSortBy, _duesSortDir, _toggleDuesSort),
                              _thSort('Student', 'student_name', _duesSortBy, _duesSortDir, _toggleDuesSort),
                              _thSort('Class', 'class_name', _duesSortBy, _duesSortDir, _toggleDuesSort),
                              _thSort('Overdue', 'overdue_days', _duesSortBy, _duesSortDir, _toggleDuesSort),
                              _thSort('Balance Due', 'balance', _duesSortBy, _duesSortDir, _toggleDuesSort),
                              _thSort('Status', 'status', _duesSortBy, _duesSortDir, _toggleDuesSort),
                            ],
                          ),
                          ..._overdueInvoices.map((inv) {
                            final days =
                                (inv['overdue_days'] as num?)?.toInt() ?? 0;
                            final dCol = days > 60
                                ? _red
                                : (days > 30 ? _amber : _blue);
                            return TableRow(
                              children: [
                                _td(inv['invoice_number']?.toString() ?? '—',
                                    bold: true),
                                _td(inv['source']?.toString() ?? 'Fee'),
                                _td(inv['student_name']?.toString() ?? '—'),
                                _td(inv['class_name']?.toString() ?? '—'),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 10),
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: _badge('${days}d', dCol),
                                  ),
                                ),
                                _td(_inr(inv['balance']),
                                    color: _red, bold: true),
                                _td(inv['status']?.toString() ?? 'Pending'),
                              ],
                            );
                          }),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReceivablesAgingCard(BuildContext context) {
    double maxY = 10000;
    for (final b in _receivablesAging) {
      final a = _num(b['amount']);
      if (a > maxY) maxY = a;
    }
    maxY *= 1.2;
    const bucketColors = [_blue, _amber, Color(0xFFF97316), _red];

    return _panel(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Accounts Receivable Aging',
            style: GoogleFonts.inter(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: _textPrimary(context),
            ),
          ),
          Text(
            'Unpaid fee & hostel dues grouped by overdue days',
            style: GoogleFonts.inter(fontSize: 12, color: _textMuted(context)),
          ),
          const SizedBox(height: 16),
          if (_receivablesAging.isEmpty)
            SizedBox(
              height: 190,
              child: Center(
                child: Text(
                  'All invoices settled — zero open receivables!',
                  style: GoogleFonts.inter(color: _green),
                ),
              ),
            )
          else ...[
            SizedBox(
              height: 190,
              child: BarChart(
                BarChartData(
                  maxY: maxY,
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    getDrawingHorizontalLine: (_) =>
                        FlLine(color: _border(context), strokeWidth: 1),
                  ),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 56,
                        getTitlesWidget: (v, _) => Text(
                          _inrCompact(v),
                          style: GoogleFonts.inter(
                              fontSize: 10.5, color: _textMuted(context)),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 28,
                        getTitlesWidget: (v, _) {
                          final i = v.toInt();
                          if (i < 0 || i >= _receivablesAging.length) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              _receivablesAging[i]['bucket']?.toString() ?? '',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: _textPrimary(context),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  barGroups: List.generate(_receivablesAging.length, (i) {
                    final b = _receivablesAging[i];
                    return BarChartGroupData(
                      x: i,
                      barRods: [
                        BarChartRodData(
                          toY: _num(b['amount']),
                          color: bucketColors[i % bucketColors.length],
                          width: 24,
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(6)),
                        ),
                      ],
                    );
                  }),
                ),
              ),
            ),
            const SizedBox(height: 10),
            ..._receivablesAging.map((b) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('${b['bucket']} (${b['count']} invoices)',
                          style: GoogleFonts.inter(
                              fontSize: 12.5, color: _textMuted(context))),
                      Text(_inr(b['amount']),
                          style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _textPrimary(context))),
                    ],
                  ),
                )),
          ],
        ],
      ),
    );
  }

  Widget _buildClassCollectionCard(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return _panel(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Fee Collection Progress by Class',
            style: GoogleFonts.inter(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: _textPrimary(context),
            ),
          ),
          Text(
            'Collected vs billed student tuition & fee totals',
            style: GoogleFonts.inter(fontSize: 12, color: _textMuted(context)),
          ),
          const SizedBox(height: 14),
          if (_feeByClass.isEmpty)
            Text('No class-wise fee billing found.',
                style: GoogleFonts.inter(color: _textMuted(context)))
          else
            ..._feeByClass.map((c) {
              final pct = (_num(c['collection_pct']) / 100.0).clamp(0.0, 1.0);
              final col = pct >= 0.8
                  ? _green
                  : (pct >= 0.45 ? primary : _amber);
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${c['class_name']} (${c['students_count']} students)',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: _textPrimary(context),
                          ),
                        ),
                        Text(
                          '${_inrCompact(c['collected'])} / ${_inrCompact(c['billed'])} (${_num(c['collection_pct']).toStringAsFixed(0)}%)',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: col,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: pct,
                        minHeight: 7,
                        backgroundColor: _border(context),
                        valueColor: AlwaysStoppedAnimation(col),
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // TAB 4: EXPENSES, PAYROLL, VENDORS & INSTITUTIONAL VOUCHERS
  // ════════════════════════════════════════════════════════════════════════

  Widget _buildExpensesAndPayrollTab(double padH, bool isMobile) {
    final primary = Theme.of(context).colorScheme.primary;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(padH, 0, padH, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Departmental Payroll & Top Vendors
          LayoutBuilder(
            builder: (context, c) {
              final wide = c.maxWidth >= 960;
              final payrollCard = _panel(
                context,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Staff Payroll by Department',
                      style: GoogleFonts.inter(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: _textPrimary(context),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_payrollByDept.isEmpty)
                      Text('No payroll payouts recorded in this period.',
                          style: GoogleFonts.inter(color: _textMuted(context)))
                    else
                      ..._payrollByDept.map((d) => Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: _surfaceTint(context),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: _border(context)),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        d['department']?.toString() ?? 'Staff',
                                        style: GoogleFonts.inter(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: _textPrimary(context),
                                        ),
                                      ),
                                      Text(
                                        '${d['staff_count']} staff • ${d['payslips_count']} slips • Pending ${_inrCompact(d['pending_amount'])}',
                                        style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            color: _textMuted(context)),
                                      ),
                                    ],
                                  ),
                                ),
                                Text(
                                  _inr(d['total_net']),
                                  style: GoogleFonts.inter(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: _textPrimary(context),
                                  ),
                                ),
                              ],
                            ),
                          )),
                  ],
                ),
              );

              final vendorsCard = _panel(
                context,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Top Vendors & Suppliers Spend',
                      style: GoogleFonts.inter(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: _textPrimary(context),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_topVendors.isEmpty)
                      Text('No vendor purchase orders or bills found.',
                          style: GoogleFonts.inter(color: _textMuted(context)))
                    else
                      ..._topVendors.map((v) => Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: _surfaceTint(context),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: _border(context)),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        v['vendor_name']?.toString() ??
                                            'Supplier',
                                        style: GoogleFonts.inter(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: _textPrimary(context),
                                        ),
                                      ),
                                      Text(
                                        '${v['category']} • ${v['orders_count']} orders/bills',
                                        style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            color: _textMuted(context)),
                                      ),
                                    ],
                                  ),
                                ),
                                Text(
                                  _inr(v['total_spend']),
                                  style: GoogleFonts.inter(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: _red,
                                  ),
                                ),
                              ],
                            ),
                          )),
                  ],
                ),
              );

              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: payrollCard),
                    const SizedBox(width: 14),
                    Expanded(child: vendorsCard),
                  ],
                );
              }
              return Column(
                children: [
                  payrollCard,
                  const SizedBox(height: 14),
                  vendorsCard,
                ],
              );
            },
          ),
          const SizedBox(height: 16),

          // Manual Expense & Income Vouchers CRUD Table
          _panel(
            context,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Institutional Vouchers (OpEx, CapEx & Other Receipts)',
                          style: GoogleFonts.inter(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: _textPrimary(context),
                          ),
                        ),
                        Text(
                          'Record direct expenses, infrastructure CapEx, grants, or miscellaneous income into the P&L',
                          style: GoogleFonts.inter(
                              fontSize: 12, color: _textMuted(context)),
                        ),
                      ],
                    ),
                    if (ref.watch(permissionProvider).canCreate('fee_management.screen.finance_suite'))
                      ElevatedButton.icon(
                        onPressed: () => _showVoucherDialog(null),
                        icon: const Icon(Icons.add_rounded, size: 17),
                        label: const Text('Add Voucher'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: primary,
                          foregroundColor: Colors.white,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                if (_manualEntries.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: _surfaceTint(context),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _border(context)),
                    ),
                    child: Column(
                      children: [
                        Text(
                          'No manual institutional vouchers recorded for this period.',
                          style: GoogleFonts.inter(color: _textMuted(context)),
                        ),
                        if (ref.watch(permissionProvider).canCreate('fee_management.screen.finance_suite')) ...[
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: () => _showVoucherDialog(null),
                            icon: const Icon(Icons.add_rounded, size: 16),
                            label: const Text('Record First Expense / Receipt'),
                          ),
                        ],
                      ],
                    ),
                  )
                else
                  LayoutBuilder(
                    builder: (context, tc) => SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: math.max(840, tc.maxWidth),
                        ),
                        child: ResizableTable(
                          storageKey: 'finance_manual_vouchers_v2',
                          columnWidths: const {
                            0: FixedColumnWidth(100),
                            1: FixedColumnWidth(90),
                            2: FlexColumnWidth(1.6),
                            3: FlexColumnWidth(1.2),
                            4: FlexColumnWidth(1.1),
                            5: FixedColumnWidth(115),
                            6: FixedColumnWidth(95),
                            7: FixedColumnWidth(96),
                          },
                        border: TableBorder(
                          horizontalInside:
                              BorderSide(color: _border(context)),
                        ),
                        children: [
                          TableRow(
                            decoration:
                                BoxDecoration(color: _surfaceTint(context)),
                            children: [
                              _thSort('Date', 'entry_date', _vouchersSortBy, _vouchersSortDir, _toggleVouchersSort),
                              _thSort('Type', 'entry_type', _vouchersSortBy, _vouchersSortDir, _toggleVouchersSort),
                              _thSort('Title & Category', 'title', _vouchersSortBy, _vouchersSortDir, _toggleVouchersSort),
                              _thSort('Department', 'department', _vouchersSortBy, _vouchersSortDir, _toggleVouchersSort),
                              _thSort('Vendor / Party', 'vendor_or_party', _vouchersSortBy, _vouchersSortDir, _toggleVouchersSort),
                              _thSort('Total Amount', 'amount', _vouchersSortBy, _vouchersSortDir, _toggleVouchersSort),
                              _thSort('Status', 'status', _vouchersSortBy, _vouchersSortDir, _toggleVouchersSort),
                              _th('Actions'),
                            ],
                          ),
                          ..._manualEntries.map((e) {
                            final isInc = e['entry_type'] == 'Income';
                            final total =
                                _num(e['amount']) + _num(e['tax_amount']);
                            return TableRow(
                              children: [
                                _td(_formatTableDate(e['entry_date']),
                                    tooltip: e['entry_date']?.toString()),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 10),
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: _badge(
                                      e['is_capex'] == true
                                          ? 'CapEx'
                                          : e['entry_type'].toString(),
                                      isInc ? _green : _red,
                                    ),
                                  ),
                                ),
                                _td('${e['title']}\n${e['category']}'),
                                _td(e['department']?.toString() ?? '—'),
                                _td(e['vendor_or_party']?.toString() ?? '—'),
                                _td(_inr(total),
                                    color: isInc ? _green : _red, bold: true),
                                _td(e['status']?.toString() ?? 'Posted'),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 4, vertical: 6),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (ref.watch(permissionProvider).canUpdate('fee_management.screen.finance_suite'))
                                        IconButton(
                                          tooltip: 'Edit voucher',
                                          style: IconButton.styleFrom(
                                            tapTargetSize:
                                                MaterialTapTargetSize.shrinkWrap,
                                            minimumSize: const Size(30, 30),
                                            maximumSize: const Size(30, 30),
                                            padding: EdgeInsets.zero,
                                          ),
                                          icon: const Icon(Icons.edit_outlined,
                                              size: 16),
                                          onPressed: () => _showVoucherDialog(e),
                                        ),
                                      if (ref.watch(permissionProvider).canDelete('fee_management.screen.finance_suite'))
                                        IconButton(
                                          tooltip: 'Delete voucher',
                                          style: IconButton.styleFrom(
                                            tapTargetSize:
                                                MaterialTapTargetSize.shrinkWrap,
                                            minimumSize: const Size(30, 30),
                                            maximumSize: const Size(30, 30),
                                            padding: EdgeInsets.zero,
                                          ),
                                          icon: const Icon(
                                              Icons.delete_outline_rounded,
                                              size: 16,
                                              color: _red),
                                          onPressed: () =>
                                              _deleteVoucher(e['id'].toString()),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            );
                          }),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Pending Payables Table
          _panel(
            context,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Outstanding Payables Queue (Unpaid Payroll, Utility Bills & Open POs)',
                  style: GoogleFonts.inter(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    color: _textPrimary(context),
                  ),
                ),
                const SizedBox(height: 12),
                if (_pendingPayables.isEmpty)
                  Text('Zero pending payables right now.',
                      style: GoogleFonts.inter(color: _green))
                else
                  LayoutBuilder(
                    builder: (context, tc) => SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: math.max(700, tc.maxWidth),
                        ),
                        child: ResizableTable(
                          storageKey: 'finance_pending_payables_v2',
                        columnWidths: const {
                          0: FixedColumnWidth(130),
                          1: FixedColumnWidth(130),
                          2: FlexColumnWidth(1.5),
                          3: FixedColumnWidth(115),
                          4: FixedColumnWidth(120),
                          5: FixedColumnWidth(100),
                        },
                        border: TableBorder(
                          horizontalInside:
                              BorderSide(color: _border(context)),
                        ),
                        children: [
                          TableRow(
                            decoration:
                                BoxDecoration(color: _surfaceTint(context)),
                            children: [
                              _thSort('Module', 'module', _payablesSortBy, _payablesSortDir, _togglePayablesSort),
                              _thSort('Ref #', 'ref_no', _payablesSortBy, _payablesSortDir, _togglePayablesSort),
                              _thSort('Payee / Supplier', 'payee', _payablesSortBy, _payablesSortDir, _togglePayablesSort),
                              _thSort('Period / Due', 'period_or_due', _payablesSortBy, _payablesSortDir, _togglePayablesSort),
                              _thSort('Amount', 'amount', _payablesSortBy, _payablesSortDir, _togglePayablesSort),
                              _thSort('Status', 'status', _payablesSortBy, _payablesSortDir, _togglePayablesSort),
                            ],
                          ),
                          ..._pendingPayables.map((p) => TableRow(
                                children: [
                                  _td(p['module']?.toString() ?? '—',
                                      bold: true),
                                  _td(p['ref_no']?.toString() ?? '—'),
                                  _td(p['payee']?.toString() ?? '—'),
                                  _td(p['period_or_due']?.toString() ?? '—'),
                                  _td(_inr(p['amount']),
                                      color: _red, bold: true),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 10),
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: _badge(
                                          p['status']?.toString() ?? 'Pending',
                                          _amber),
                                    ),
                                  ),
                                ],
                              )),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // TAB 5: BUDGETS & INTERACTIVE PROFIT / LOSS FORECAST PLANNER
  // ════════════════════════════════════════════════════════════════════════

  Widget _buildBudgetsAndForecastTab(double padH, bool isMobile) {
    final primary = Theme.of(context).colorScheme.primary;
    final currRev = _num(_kpis['total_revenue']);
    final currExp = _num(_kpis['total_expenses']);
    final currNet = _num(_kpis['net_profit']);
    final totalReceivables = _num(_kpis['receivables_total']);
    final payrollSpend = _num(_kpis['payroll_paid']) + _num(_kpis['payroll_pending']);
    final nonPayrollExp = math.max(0.0, currExp - payrollSpend);

    final addedFeeCash = totalReceivables * (_simFeeRecoveryPct / 100.0);
    final savedOps = nonPayrollExp * (_simOpsReductionPct / 100.0);
    final savedPayroll = payrollSpend * (_simPayrollEffPct / 100.0);
    final projRev = currRev + addedFeeCash;
    final projExp = math.max(0.0, currExp - savedOps - savedPayroll);
    final projNet = projRev - projExp;
    final profitGain = projNet - currNet;
    final projMargin = projRev > 0 ? (projNet / projRev) * 100.0 : 0.0;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(padH, 0, padH, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Department Budget Utilization
          _panel(
            context,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Department Cost-Center Budgets vs Actual Spend',
                          style: GoogleFonts.inter(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: _textPrimary(context),
                          ),
                        ),
                        Text(
                          'Monitor budget utilization thresholds across Payroll, Procurement, Fleet, Utilities & Operations',
                          style: GoogleFonts.inter(
                              fontSize: 12, color: _textMuted(context)),
                        ),
                      ],
                    ),
                    if (ref.watch(permissionProvider).canCreate('fee_management.screen.finance_suite') ||
                        ref.watch(permissionProvider).canUpdate('fee_management.screen.finance_suite'))
                      ElevatedButton.icon(
                        onPressed: () => _showBudgetDialog(null),
                        icon: const Icon(Icons.add_rounded, size: 17),
                        label: const Text('Set Budget'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: primary,
                          foregroundColor: Colors.white,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                ..._departmentBudgets.map((b) {
                  final alloc = _num(b['allocated_amount']);
                  final actual = _num(b['actual_amount']);
                  final utilPct = _num(b['utilization_pct']);
                  final status = (b['status'] ?? 'Unbudgeted').toString();
                  final stColor = status == 'Overrun'
                      ? _red
                      : (status == 'Warning'
                          ? _amber
                          : (status == 'Healthy' ? _green : _blue));
                  final barVal = alloc > 0 ? (actual / alloc).clamp(0.0, 1.0) : 0.0;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: _surfaceTint(context),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _border(context)),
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
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          b['department']?.toString() ?? '',
                                          style: GoogleFonts.inter(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                            color: _textPrimary(context),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      _badge(status, stColor),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    alloc > 0
                                        ? 'Actual ${_inr(actual)} / Budget ${_inr(alloc)} (${utilPct.toStringAsFixed(1)}%)'
                                        : 'Actual Spend: ${_inr(actual)} (No annual budget cap set)',
                                    style: GoogleFonts.inter(
                                        fontSize: 12,
                                        color: _textMuted(context)),
                                  ),
                                ],
                              ),
                            ),
                            if (ref.watch(permissionProvider).canUpdate('fee_management.screen.finance_suite'))
                              IconButton(
                                tooltip: 'Configure budget',
                                icon: const Icon(Icons.edit_outlined, size: 17),
                                onPressed: () => _showBudgetDialog(b),
                              ),
                            if (b['id'] != null &&
                                ref.watch(permissionProvider).canDelete('fee_management.screen.finance_suite'))
                              IconButton(
                                tooltip: 'Delete budget',
                                icon: const Icon(Icons.delete_outline_rounded,
                                    size: 17, color: _red),
                                onPressed: () =>
                                    _deleteBudget(b['id'].toString()),
                              ),
                          ],
                        ),
                        if (alloc > 0) ...[
                          const SizedBox(height: 8),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: LinearProgressIndicator(
                              value: barVal,
                              minHeight: 8,
                              backgroundColor: _border(context),
                              valueColor: AlwaysStoppedAnimation(stColor),
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Interactive Profit Growth & Cost Optimization Simulator
          _panel(
            context,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Management Profit Maximization & Loss Reduction Simulator',
                  style: GoogleFonts.inter(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: _textPrimary(context),
                  ),
                ),
                Text(
                  'Model how accelerating pending fee collections and trimming operating/payroll expenses impacts Net Profit',
                  style: GoogleFonts.inter(
                      fontSize: 12, color: _textMuted(context)),
                ),
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (context, c) {
                    final wide = c.maxWidth >= 900;
                    final sliders = Column(
                      children: [
                        _simSlider(
                          context,
                          label:
                              '1. Collect Pending Receivables (${_simFeeRecoveryPct.toStringAsFixed(0)}% of ${_inrCompact(totalReceivables)})',
                          impact: '+${_inr(addedFeeCash)} Cash Revenue',
                          value: _simFeeRecoveryPct,
                          max: 100,
                          color: _green,
                          onChanged: (v) =>
                              setState(() => _simFeeRecoveryPct = v),
                        ),
                        const SizedBox(height: 10),
                        _simSlider(
                          context,
                          label:
                              '2. Procurement, Fleet & Utility Savings (${_simOpsReductionPct.toStringAsFixed(1)}% of ${_inrCompact(nonPayrollExp)})',
                          impact: '-${_inr(savedOps)} Ops Cost',
                          value: _simOpsReductionPct,
                          max: 30,
                          color: _blue,
                          onChanged: (v) =>
                              setState(() => _simOpsReductionPct = v),
                        ),
                        const SizedBox(height: 10),
                        _simSlider(
                          context,
                          label:
                              '3. Payroll Shift / Overtime Efficiency (${_simPayrollEffPct.toStringAsFixed(1)}% of ${_inrCompact(payrollSpend)})',
                          impact: '-${_inr(savedPayroll)} Payroll Cost',
                          value: _simPayrollEffPct,
                          max: 20,
                          color: _indigo,
                          onChanged: (v) =>
                              setState(() => _simPayrollEffPct = v),
                        ),
                      ],
                    );

                    final resultBox = Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            primary.withValues(alpha: 0.12),
                            _green.withValues(alpha: 0.10),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: primary.withValues(alpha: 0.25)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Projected Net Profit',
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: _textMuted(context),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _inr(projNet, showSign: true),
                            style: GoogleFonts.inter(
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                              color: projNet >= 0 ? _green : _red,
                            ),
                          ),
                          const SizedBox(height: 6),
                          _badge(
                            '+${_inr(profitGain)} Surplus Improvement',
                            _green,
                          ),
                          const Divider(height: 22),
                          _simRow('Current Net P&L', _inr(currNet, showSign: true)),
                          _simRow('Projected Revenue', _inr(projRev)),
                          _simRow('Projected Expenses', _inr(projExp)),
                          _simRow('Projected Margin %',
                              '${projMargin.toStringAsFixed(1)}%'),
                        ],
                      ),
                    );

                    if (wide) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 6, child: sliders),
                          const SizedBox(width: 18),
                          Expanded(flex: 4, child: resultBox),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        sliders,
                        const SizedBox(height: 16),
                        resultBox,
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _simSlider(
    BuildContext context, {
    required String label,
    required String impact,
    required double value,
    required double max,
    required Color color,
    required ValueChanged<double> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      decoration: BoxDecoration(
        color: _surfaceTint(context),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  label,
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: _textPrimary(context),
                  ),
                ),
              ),
              _badge(impact, color),
            ],
          ),
          Slider(
            value: value.clamp(0, max),
            min: 0,
            max: max,
            activeColor: color,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Widget _simRow(String label, String val) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style:
                  GoogleFonts.inter(fontSize: 12.5, color: _textMuted(context))),
          Text(val,
              style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: _textPrimary(context))),
        ],
      ),
    );
  }

  // ════════════════════════════════════════════════════════════════════════
  // DIALOGS: VOUCHER CRUD, BUDGET CRUD & LEDGER DETAIL
  // ════════════════════════════════════════════════════════════════════════

  void _showVoucherDialog(dynamic existing) {
    final isEdit = existing != null;
    final formKey = GlobalKey<FormState>();
    final titleCtrl =
        TextEditingController(text: existing?['title']?.toString() ?? '');
    final amountCtrl = TextEditingController(
        text: existing?['amount'] != null ? existing['amount'].toString() : '');
    final taxCtrl = TextEditingController(
        text: existing?['tax_amount'] != null
            ? existing['tax_amount'].toString()
            : '0');
    final vendorCtrl = TextEditingController(
        text: existing?['vendor_or_party']?.toString() ?? '');
    final refCtrl = TextEditingController(
        text: existing?['reference_no']?.toString() ?? '');
    final descCtrl = TextEditingController(
        text: existing?['description']?.toString() ?? '');
    final dateCtrl = TextEditingController(
      text: existing?['entry_date']?.toString() ??
          DateFormat('yyyy-MM-dd').format(DateTime.now()),
    );

    String entryType = existing?['entry_type']?.toString() ?? 'Expense';
    String category = existing?['category']?.toString() ??
        (entryType == 'Income' ? 'Grants & Donations' : 'Vendor & Services');
    String department =
        existing?['department']?.toString() ?? 'General Administration';
    String ay = existing?['academic_year']?.toString() ??
        (_academicYear == 'All' ? '2026-27' : _academicYear);
    String method = existing?['payment_method']?.toString() ?? 'Bank Transfer';
    String status = existing?['status']?.toString() ?? 'Posted';
    bool isCapex = existing?['is_capex'] == true;
    bool saving = false;
    String? err;

    const expenseCats = [
      'Vendor & Services',
      'Infrastructure CapEx',
      'IT & Software',
      'Electricity & Utilities',
      'Lab & Library Supplies',
      'Marketing & Admissions',
      'Sports & Activities',
      'Other',
    ];
    const incomeCats = [
      'Grants & Donations',
      'Event & Sponsorship',
      'Facility Rental',
      'Tuition Misc',
      'Other',
    ];
    const depts = [
      'General Administration',
      'Academics',
      'Hostel',
      'Transport',
      'IT & Labs',
      'Campus & Maintenance',
      'Library',
      'Sports',
    ];

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDs) {
          final cats = entryType == 'Income' ? incomeCats : expenseCats;
          if (!cats.contains(category)) category = cats.first;
          return AlertDialog(
            insetPadding: const ResponsiveInsetPadding(maxWidth: 620),
            title: Text(
              isEdit ? 'Edit Institutional Voucher' : 'Record Expense / Receipt',
              style: GoogleFonts.inter(fontWeight: FontWeight.w700),
            ),
            content: SizedBox(
              width: math.min(580, MediaQuery.sizeOf(context).width - 80),
              height: (MediaQuery.sizeOf(context).height -
                      MediaQuery.viewInsetsOf(context).bottom -
                      160)
                  .clamp(220, 520),
              child: Form(
                key: formKey,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                child: ListView(
                  padding: const EdgeInsets.only(top: 12),
                  children: [
                    if (err != null) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: _red.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                          border:
                              Border.all(color: _red.withValues(alpha: 0.4)),
                        ),
                        child: Text(err!,
                            style: GoogleFonts.inter(
                                color: _red,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500)),
                      ),
                    ],
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: entryType,
                            decoration: const InputDecoration(
                                labelText: 'Entry Type *',
                                border: OutlineInputBorder()),
                            items: SystemLookupService.instance
                                .cachedLabels(
                                  'FINANCE_ENTRY_TYPE',
                                  platformMode: false,
                                  fallback: const ['Expense', 'Income'],
                                )
                                .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                                .toList(),
                            onChanged: (v) => setDs(() {
                              entryType = v!;
                              category = entryType == 'Income'
                                  ? incomeCats.first
                                  : expenseCats.first;
                              if (entryType == 'Income') isCapex = false;
                            }),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: category,
                            decoration: const InputDecoration(
                                labelText: 'Category *',
                                border: OutlineInputBorder()),
                            items: cats
                                .map((c) =>
                                    DropdownMenuItem(value: c, child: Text(c)))
                                .toList(),
                            onChanged: (v) => setDs(() => category = v!),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: titleCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Title / Narration *',
                        hintText: 'e.g. Science Lab Equipment Purchase',
                        border: OutlineInputBorder(),
                      ),
                      validator: (v) {
                        final s = (v ?? '').trim();
                        if (s.length < 3 || s.length > 150) {
                          return 'Title must be 3 to 150 characters';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: amountCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                  RegExp(r'^\d*\.?\d{0,2}')),
                            ],
                            decoration: const InputDecoration(
                              labelText: 'Base Amount (INR) *',
                              border: OutlineInputBorder(),
                            ),
                            validator: (v) {
                              final n = double.tryParse((v ?? '').trim());
                              if (n == null || n <= 0) {
                                return 'Enter amount > 0';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: taxCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                                decimal: true),
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                  RegExp(r'^\d*\.?\d{0,2}')),
                            ],
                            decoration: const InputDecoration(
                              labelText: 'Tax / GST (INR)',
                              border: OutlineInputBorder(),
                            ),
                            validator: (v) {
                              if ((v ?? '').trim().isEmpty) return null;
                              final n = double.tryParse(v!.trim());
                              if (n == null || n < 0) return 'Invalid tax';
                              return null;
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: depts.contains(department)
                                ? department
                                : depts.first,
                            decoration: const InputDecoration(
                                labelText: 'Department',
                                border: OutlineInputBorder()),
                            items: depts
                                .map((d) =>
                                    DropdownMenuItem(value: d, child: Text(d)))
                                .toList(),
                            onChanged: (v) => setDs(() => department = v!),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: dateCtrl,
                            readOnly: true,
                            decoration: InputDecoration(
                              labelText: 'Entry Date *',
                              border: const OutlineInputBorder(),
                              suffixIcon: IconButton(
                                icon: const Icon(Icons.calendar_today, size: 16),
                                onPressed: () async {
                                  final dt = await showDatePicker(
                                    context: context,
                                    initialDate:
                                        DateTime.tryParse(dateCtrl.text) ??
                                            DateTime.now(),
                                    firstDate: DateTime(2020),
                                    lastDate: DateTime(2035),
                                  );
                                  if (dt != null) {
                                    setDs(() => dateCtrl.text =
                                        DateFormat('yyyy-MM-dd').format(dt));
                                  }
                                },
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: vendorCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Vendor / Party Name',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: refCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Invoice / Ref No',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Builder(builder: (_) {
                            final pmItems = SystemLookupService.instance.cachedLabels(
                              'PAYMENT_MODE',
                              platformMode: false,
                              fallback: const ['Bank Transfer', 'UPI', 'Cash', 'Cheque', 'Card'],
                            );
                            final safeMethod = pmItems.contains(method) ? method : (pmItems.isNotEmpty ? pmItems.first : method);
                            return DropdownButtonFormField<String>(
                              initialValue: safeMethod,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                  labelText: 'Payment Mode',
                                  border: OutlineInputBorder()),
                              items: pmItems
                                  .map((m) =>
                                      DropdownMenuItem(value: m, child: Text(m, overflow: TextOverflow.ellipsis)))
                                  .toList(),
                              onChanged: (v) => setDs(() => method = v!),
                            );
                          }),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Builder(builder: (_) {
                            final vsItems = SystemLookupService.instance.cachedLabels(
                              'VOUCHER_STATUS',
                              platformMode: false,
                              fallback: const ['Posted', 'Approved', 'Pending'],
                            );
                            final safeStatus = vsItems.contains(status) ? status : (vsItems.isNotEmpty ? vsItems.first : status);
                            return DropdownButtonFormField<String>(
                              initialValue: safeStatus,
                              decoration: const InputDecoration(
                                  labelText: 'Status',
                                  border: OutlineInputBorder()),
                              items: vsItems
                                  .map((s) =>
                                      DropdownMenuItem(value: s, child: Text(s)))
                                  .toList(),
                              onChanged: (v) => setDs(() => status = v!),
                            );
                          }),
                        ),
                      ],
                    ),
                    if (entryType == 'Expense')
                      AppGradientSwitchListTile(
                        value: isCapex,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          'Mark as Capital Expenditure (CapEx)',
                          style: GoogleFonts.inter(fontSize: 13),
                        ),
                        onChanged: (v) => setDs(() => isCapex = v),
                      ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: descCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Notes / Remarks',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: saving
                    ? null
                    : () async {
                        setDs(() => err = null);
                        if (!(formKey.currentState?.validate() ?? false)) {
                          return;
                        }
                        setDs(() => saving = true);
                        final sid = _effectiveInstituteId;
                        final payload = {
                          if (sid != null && sid.isNotEmpty) 'institute_id': sid,
                          'entry_type': entryType,
                          'category': category,
                          'department': department,
                          'academic_year': ay,
                          'title': titleCtrl.text.trim(),
                          'description': descCtrl.text.trim(),
                          'amount': double.parse(amountCtrl.text.trim()),
                          'tax_amount':
                              double.tryParse(taxCtrl.text.trim()) ?? 0.0,
                          'payment_method': method,
                          'reference_no': refCtrl.text.trim(),
                          'vendor_or_party': vendorCtrl.text.trim(),
                          'entry_date': dateCtrl.text.trim(),
                          'status': status,
                          'is_capex': isCapex,
                        };
                        try {
                          if (isEdit) {
                            await ApiService().put(
                                '/finance/vouchers/${existing['id']}', payload);
                          } else {
                            await ApiService().post('/finance/vouchers', payload);
                          }
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                          _loadAllData();
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(isEdit
                                  ? 'Voucher updated cleanly'
                                  : 'Financial entry posted'),
                              backgroundColor: _green,
                            ),
                          );
                        } catch (e) {
                          setDs(() {
                            saving = false;
                            err = _cleanError(e);
                          });
                        }
                      },
                child: saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(isEdit ? 'Save Voucher' : 'Post Entry'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _deleteVoucher(String id) async {
    try {
      await ApiService().delete('/finance/vouchers/$id');
      _loadAllData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Voucher deleted'),
          backgroundColor: _green,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Delete failed: ${_cleanError(e)}'),
          backgroundColor: _red,
        ),
      );
    }
  }

  void _showBudgetDialog(dynamic existing) {
    final formKey = GlobalKey<FormState>();
    const departments = [
      'Staff Payroll',
      'Inventory & Procurement',
      'Campus Utilities & Maintenance',
      'Fleet & Transport',
      'Hostel Operations',
      'General Administration & CapEx',
    ];
    String dept = existing?['department']?.toString() ?? departments.first;
    String ay = existing?['academic_year']?.toString() ??
        (_academicYear == 'All' ? '2026-27' : _academicYear);
    final allocCtrl = TextEditingController(
      text: _num(existing?['allocated_amount']) > 0
          ? _num(existing?['allocated_amount']).toStringAsFixed(0)
          : '',
    );
    final threshCtrl = TextEditingController(
      text: (existing?['alert_threshold_pct'] ?? 85).toString(),
    );
    final notesCtrl =
        TextEditingController(text: existing?['notes']?.toString() ?? '');
    bool saving = false;
    String? err;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDs) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(maxWidth: 480),
          title: Text(
            'Configure Department Budget',
            style: GoogleFonts.inter(fontWeight: FontWeight.w700),
          ),
          content: SizedBox(
            width: math.min(440, MediaQuery.sizeOf(context).width - 80),
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (err != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(err!,
                          style:
                              GoogleFonts.inter(color: _red, fontSize: 12.5)),
                    ),
                  DropdownButtonFormField<String>(
                    initialValue:
                        departments.contains(dept) ? dept : departments.first,
                    decoration: const InputDecoration(
                        labelText: 'Department / Cost Center *',
                        border: OutlineInputBorder()),
                    items: departments
                        .map((d) => DropdownMenuItem(value: d, child: Text(d)))
                        .toList(),
                    onChanged: (v) => setDs(() => dept = v!),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: allocCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(
                          RegExp(r'^\d*\.?\d{0,2}')),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Annual Budget Cap (INR) *',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) {
                      final n = double.tryParse((v ?? '').trim());
                      if (n == null || n < 0) return 'Enter valid budget >= 0';
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: threshCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(3),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Warning Threshold (%)',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) {
                      final n = int.tryParse((v ?? '').trim());
                      if (n == null || n < 50 || n > 100) {
                        return 'Must be between 50% and 100%';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: notesCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Notes',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: saving
                  ? null
                  : () async {
                      setDs(() => err = null);
                      if (!(formKey.currentState?.validate() ?? false)) return;
                      setDs(() => saving = true);
                      final sid = _effectiveInstituteId;
                      final payload = {
                        if (sid != null && sid.isNotEmpty) 'institute_id': sid,
                        if (existing?['id'] != null) 'id': existing['id'],
                        'academic_year': ay,
                        'department': dept,
                        'budget_type': 'Expense',
                        'allocated_amount':
                            double.parse(allocCtrl.text.trim()),
                        'alert_threshold_pct':
                            int.parse(threshCtrl.text.trim()),
                        'notes': notesCtrl.text.trim(),
                      };
                      try {
                        await ApiService().post('/finance/budgets', payload);
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        _loadOverview();
                      } catch (e) {
                        setDs(() {
                          saving = false;
                          err = _cleanError(e);
                        });
                      }
                    },
              child: const Text('Save Budget'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteBudget(String id) async {
    try {
      await ApiService().delete('/finance/budgets/$id');
      _loadOverview();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to remove budget: ${_cleanError(e)}'),
          backgroundColor: _red,
        ),
      );
    }
  }

  void _showLedgerDetailDialog(dynamic r) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(maxWidth: 460),
        title: Text(
          'Transaction ${r['ref_no'] ?? ''}',
          style: GoogleFonts.inter(fontWeight: FontWeight.w700),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _simRow('Date', r['txn_date']?.toString() ?? '—'),
            _simRow('Direction', r['direction']?.toString() ?? '—'),
            _simRow('Module', r['source_module']?.toString() ?? '—'),
            _simRow('Category', r['category']?.toString() ?? '—'),
            _simRow('Party', r['party_name']?.toString() ?? '—'),
            _simRow('Amount', _inr(r['amount'])),
            _simRow('Payment Method', r['payment_method']?.toString() ?? '—'),
            _simRow('Status', r['status']?.toString() ?? '—'),
            const SizedBox(height: 8),
            Text(
              r['description']?.toString() ?? '',
              style:
                  GoogleFonts.inter(fontSize: 12.5, color: _textMuted(context)),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _filterDropdown(String label, String value, List<String> options,
      ValueChanged<String> onChanged) {
    return Container(
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: _cardBg(context),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _border(context)),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: options.contains(value) ? value : options.first,
          isDense: true,
          style: GoogleFonts.inter(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: _textPrimary(context)),
          items: options
              .map((o) => DropdownMenuItem(
                    value: o,
                    child: Text(o == 'All' ? 'All $label' : o),
                  ))
              .toList(),
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    );
  }

  void _toggleLedgerSort(String key) {
    setState(() {
      if (_ledgerSortBy == key) {
        _ledgerSortDir = _ledgerSortDir == 'ASC' ? 'DESC' : 'ASC';
      } else {
        _ledgerSortBy = key;
        _ledgerSortDir = key == 'txn_date' || key == 'amount' ? 'DESC' : 'ASC';
      }
      _ledgerPage = 1;
    });
    _loadLedger();
  }

  void _toggleDuesSort(String key) {
    setState(() {
      if (_duesSortBy == key) {
        _duesSortDir = _duesSortDir == 'ASC' ? 'DESC' : 'ASC';
      } else {
        _duesSortBy = key;
        _duesSortDir = key == 'balance' || key == 'overdue_days' ? 'DESC' : 'ASC';
      }
    });
    _loadBreakdown();
  }

  void _toggleVouchersSort(String key) {
    setState(() {
      if (_vouchersSortBy == key) {
        _vouchersSortDir = _vouchersSortDir == 'ASC' ? 'DESC' : 'ASC';
      } else {
        _vouchersSortBy = key;
        _vouchersSortDir = key == 'entry_date' || key == 'amount' ? 'DESC' : 'ASC';
      }
    });
    _loadBreakdown();
  }

  void _togglePayablesSort(String key) {
    setState(() {
      if (_payablesSortBy == key) {
        _payablesSortDir = _payablesSortDir == 'ASC' ? 'DESC' : 'ASC';
      } else {
        _payablesSortBy = key;
        _payablesSortDir = key == 'amount' ? 'DESC' : 'ASC';
      }
    });
    _loadBreakdown();
  }

  Widget _thSort(
    String text,
    String sortKey,
    String activeSortBy,
    String activeSortDir,
    void Function(String) onSort,
  ) {
    final isActive = activeSortBy == sortKey;
    final asc = activeSortDir == 'ASC';
    return InkWell(
      onTap: () => onSort(sortKey),
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                text,
                textAlign: TextAlign.left,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: isActive ? _indigo : _textMuted(context),
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              isActive
                  ? (asc ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded)
                  : Icons.unfold_more_rounded,
              size: 13,
              color: isActive ? _indigo : _textMuted(context).withValues(alpha: 0.65),
            ),
          ],
        ),
      ),
    );
  }

  Widget _th(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      child: Text(
        text,
        textAlign: TextAlign.left,
        style: GoogleFonts.inter(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: _textMuted(context),
        ),
      ),
    );
  }

  String _formatTableDate(dynamic raw) {
    final s = (raw ?? '').toString().trim();
    if (s.isEmpty) return '—';
    final dt = DateTime.tryParse(s);
    if (dt != null) {
      return DateFormat('dd MMM yyyy').format(dt.toLocal());
    }
    return s;
  }

  Widget _td(
    String text, {
    Color? color,
    bool bold = false,
    String? tooltip,
    int maxLines = 2,
  }) {
    final widget = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      child: Text(
        text,
        textAlign: TextAlign.left,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        style: GoogleFonts.inter(
          fontSize: 12.5,
          fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
          color: color ?? _textPrimary(context),
        ),
      ),
    );
    if (tooltip != null && tooltip.trim().isNotEmpty) {
      return Tooltip(message: tooltip, child: widget);
    }
    if (text.length > 36) {
      return Tooltip(message: text, child: widget);
    }
    return widget;
  }
}
