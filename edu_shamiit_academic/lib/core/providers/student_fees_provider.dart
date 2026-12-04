import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:edu_shamiit_core/providers/api_provider.dart';

// ─────────────────────────────────────────────────────────────────────────────
// MODELS
// ─────────────────────────────────────────────────────────────────────────────

class StudentFeeProfileSummary {
  final String id;
  final String fullName;
  final String email;
  final String phone;
  final String className;
  final String sectionName;
  final String rollNumber;
  final String admissionNumber;
  final String schoolName;
  final String status;

  const StudentFeeProfileSummary({
    this.id = '',
    this.fullName = 'Student',
    this.email = '',
    this.phone = '',
    this.className = '',
    this.sectionName = '',
    this.rollNumber = '-',
    this.admissionNumber = '',
    this.schoolName = 'EduSHAMIIT Academy',
    this.status = 'Pending',
  });

  factory StudentFeeProfileSummary.fromJson(Map<String, dynamic> json) {
    return StudentFeeProfileSummary(
      id: json['id']?.toString() ?? '',
      fullName: json['full_name']?.toString() ?? 'Student',
      email: json['email']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      className: json['class_name']?.toString() ?? '',
      sectionName: json['section_name']?.toString() ?? '',
      rollNumber: json['roll_number']?.toString() ?? '-',
      admissionNumber: json['admission_number']?.toString() ?? '',
      schoolName: json['school_name']?.toString() ?? 'EduSHAMIIT Academy',
      status: json['status']?.toString() ?? 'Pending',
    );
  }
}

class StudentFeePortalSummary {
  final String academicYear;
  final double totalBilled;
  final double totalPaid;
  final double balanceAmount;
  final double overdueAmount;
  final double advanceAmount;
  final double totalConcessions;
  final double totalPenalties;
  final double totalRefunded;
  final double collectionRate;
  final int invoicesCount;
  final int paidCount;
  final int partialCount;
  final int pendingCount;
  final int overdueCount;
  final int paymentsCount;
  final int waitingVerificationCount;

  const StudentFeePortalSummary({
    this.academicYear = 'All Years',
    this.totalBilled = 0.0,
    this.totalPaid = 0.0,
    this.balanceAmount = 0.0,
    this.overdueAmount = 0.0,
    this.advanceAmount = 0.0,
    this.totalConcessions = 0.0,
    this.totalPenalties = 0.0,
    this.totalRefunded = 0.0,
    this.collectionRate = 0.0,
    this.invoicesCount = 0,
    this.paidCount = 0,
    this.partialCount = 0,
    this.pendingCount = 0,
    this.overdueCount = 0,
    this.paymentsCount = 0,
    this.waitingVerificationCount = 0,
  });

  factory StudentFeePortalSummary.fromJson(Map<String, dynamic> json) {
    return StudentFeePortalSummary(
      academicYear: json['academic_year']?.toString() ?? 'All Years',
      totalBilled: (json['total_billed'] as num?)?.toDouble() ?? 0.0,
      totalPaid: (json['total_paid'] as num?)?.toDouble() ?? 0.0,
      balanceAmount: (json['balance_amount'] ?? json['total_outstanding'] as num?)?.toDouble() ?? 0.0,
      overdueAmount: (json['overdue_amount'] as num?)?.toDouble() ?? 0.0,
      advanceAmount: (json['advance_amount'] as num?)?.toDouble() ?? 0.0,
      totalConcessions: (json['total_concessions'] as num?)?.toDouble() ?? 0.0,
      totalPenalties: (json['total_penalties'] as num?)?.toDouble() ?? 0.0,
      totalRefunded: (json['total_refunded'] as num?)?.toDouble() ?? 0.0,
      collectionRate: (json['collection_rate'] as num?)?.toDouble() ?? 0.0,
      invoicesCount: (json['invoices_count'] as num?)?.toInt() ?? 0,
      paidCount: (json['paid_count'] as num?)?.toInt() ?? 0,
      partialCount: (json['partial_count'] as num?)?.toInt() ?? 0,
      pendingCount: (json['pending_count'] as num?)?.toInt() ?? 0,
      overdueCount: (json['overdue_count'] as num?)?.toInt() ?? 0,
      paymentsCount: (json['payments_count'] as num?)?.toInt() ?? 0,
      waitingVerificationCount: (json['waiting_verification_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class StudentFeePaymentSettings {
  final bool onlineCollectionEnabled;
  final bool allowPartialPayments;
  final bool allowAdvancePayments;
  final bool allowStudentSelfPay;
  final bool directBankTransferEnabled;
  final int qrValidityMinutes;
  final int gracePeriodMinutes;
  final int refundPolicyDays;
  final String upiVpa;
  final String beneficiaryName;

  const StudentFeePaymentSettings({
    this.onlineCollectionEnabled = true,
    this.allowPartialPayments = true,
    this.allowAdvancePayments = false,
    this.allowStudentSelfPay = true,
    this.directBankTransferEnabled = true,
    this.qrValidityMinutes = 5,
    this.gracePeriodMinutes = 2,
    this.refundPolicyDays = 7,
    this.upiVpa = 'edushamiit@okaxis',
    this.beneficiaryName = 'EduSHAMIIT Academy',
  });

  factory StudentFeePaymentSettings.fromJson(Map<String, dynamic> json) {
    return StudentFeePaymentSettings(
      onlineCollectionEnabled: json['online_collection_enabled'] != false,
      allowPartialPayments: json['allow_partial_payments'] != false,
      allowAdvancePayments: json['allow_advance_payments'] == true,
      allowStudentSelfPay: json['allow_student_self_pay'] != false,
      directBankTransferEnabled: json['direct_bank_transfer_enabled'] != false,
      qrValidityMinutes: (json['qr_validity_minutes'] as num?)?.toInt() ?? 5,
      gracePeriodMinutes: (json['grace_period_minutes'] as num?)?.toInt() ?? 2,
      refundPolicyDays: (json['refund_policy_days'] as num?)?.toInt() ?? 7,
      upiVpa: json['upi_vpa']?.toString() ?? 'edushamiit@okaxis',
      beneficiaryName: json['beneficiary_name']?.toString() ?? 'EduSHAMIIT Academy',
    );
  }
}

class StudentFeeCategoryBreakdown {
  final String feeType;
  final int count;
  final double totalBilled;
  final double paidAmount;
  final double balanceAmount;

  const StudentFeeCategoryBreakdown({
    required this.feeType,
    this.count = 0,
    this.totalBilled = 0.0,
    this.paidAmount = 0.0,
    this.balanceAmount = 0.0,
  });

  factory StudentFeeCategoryBreakdown.fromJson(Map<String, dynamic> json) {
    return StudentFeeCategoryBreakdown(
      feeType: json['fee_type']?.toString() ?? 'Tuition Fee',
      count: (json['count'] as num?)?.toInt() ?? 0,
      totalBilled: (json['total_billed'] as num?)?.toDouble() ?? 0.0,
      paidAmount: (json['paid_amount'] as num?)?.toDouble() ?? 0.0,
      balanceAmount: (json['balance_amount'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class StudentFeeInvoiceModel {
  final String id;
  final String invoiceNumber;
  final String title;
  final String feeType;
  final String feePlan;
  final String academicYear;
  final String? billingDate;
  final String dueDate;
  final double subtotal;
  final double concessionAmount;
  final double penaltyAmount;
  final double totalBilled;
  final double paidAmount;
  final double balanceAmount;
  final String status;
  final String effectiveStatus;
  final String? notes;
  final String? paymentToken;
  final String? structureFeeName;
  final String? latestReceiptNumber;
  final String? latestPaymentMethod;
  final String? latestTransactionRef;
  final String? latestPaymentDate;
  final String? latestPaymentStatus;

  const StudentFeeInvoiceModel({
    required this.id,
    required this.invoiceNumber,
    required this.title,
    required this.feeType,
    this.feePlan = 'Monthly',
    this.academicYear = '2026 - 2027',
    this.billingDate,
    this.dueDate = '',
    this.subtotal = 0.0,
    this.concessionAmount = 0.0,
    this.penaltyAmount = 0.0,
    this.totalBilled = 0.0,
    this.paidAmount = 0.0,
    this.balanceAmount = 0.0,
    this.status = 'Pending',
    this.effectiveStatus = 'Pending',
    this.notes,
    this.paymentToken,
    this.structureFeeName,
    this.latestReceiptNumber,
    this.latestPaymentMethod,
    this.latestTransactionRef,
    this.latestPaymentDate,
    this.latestPaymentStatus,
  });

  bool get isPaid => balanceAmount <= 0 && totalBilled > 0;
  bool get isOverdue => effectiveStatus.toLowerCase() == 'overdue';
  bool get isPartial => effectiveStatus.toLowerCase() == 'partial';
  bool get isPending => !isPaid;

  DateTime? get dueDateTime => dueDate.isNotEmpty ? DateTime.tryParse(dueDate) : null;

  factory StudentFeeInvoiceModel.fromJson(Map<String, dynamic> json) {
    final lp = json['latest_payment'] as Map<String, dynamic>?;
    return StudentFeeInvoiceModel(
      id: json['id']?.toString() ?? '',
      invoiceNumber: json['invoice_number']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Fee Invoice',
      feeType: json['fee_type']?.toString() ?? 'Tuition Fee',
      feePlan: json['fee_plan']?.toString() ?? 'Monthly',
      academicYear: json['academic_year']?.toString() ?? '2026 - 2027',
      billingDate: json['billing_date']?.toString(),
      dueDate: json['due_date']?.toString() ?? '',
      subtotal: (json['subtotal'] as num?)?.toDouble() ?? 0.0,
      concessionAmount: (json['concession_amount'] as num?)?.toDouble() ?? 0.0,
      penaltyAmount: (json['penalty_amount'] as num?)?.toDouble() ?? 0.0,
      totalBilled: (json['total_billed'] as num?)?.toDouble() ?? 0.0,
      paidAmount: (json['paid_amount'] as num?)?.toDouble() ?? 0.0,
      balanceAmount: (json['balance_amount'] as num?)?.toDouble() ?? 0.0,
      status: json['status']?.toString() ?? 'Pending',
      effectiveStatus: json['effective_status']?.toString() ?? json['status']?.toString() ?? 'Pending',
      notes: json['notes']?.toString(),
      paymentToken: json['payment_token']?.toString(),
      structureFeeName: json['structure_fee_name']?.toString(),
      latestReceiptNumber: lp?['receipt_number']?.toString(),
      latestPaymentMethod: lp?['payment_method']?.toString(),
      latestTransactionRef: lp?['transaction_reference']?.toString(),
      latestPaymentDate: lp?['payment_date']?.toString(),
      latestPaymentStatus: lp?['status']?.toString(),
    );
  }
}

class StudentFeeReceiptModel {
  final String id;
  final String? invoiceId;
  final String? invoiceNumber;
  final String? invoiceTitle;
  final String feeType;
  final String? academicYear;
  final String receiptNumber;
  final double amountPaid;
  final String paymentMethod;
  final String? transactionReference;
  final String paymentDate;
  final String status;
  final String? statusRemarks;
  final String? remarks;
  final String recordedByName;

  const StudentFeeReceiptModel({
    required this.id,
    this.invoiceId,
    this.invoiceNumber,
    this.invoiceTitle,
    this.feeType = 'Fee Payment',
    this.academicYear,
    required this.receiptNumber,
    this.amountPaid = 0.0,
    this.paymentMethod = 'UPI',
    this.transactionReference,
    this.paymentDate = '',
    this.status = 'SUCCESS',
    this.statusRemarks,
    this.remarks,
    this.recordedByName = 'System',
  });

  bool get isSuccess {
    final s = status.toUpperCase();
    return s == 'SUCCESS' || s == 'COMPLETED' || s == 'VERIFIED_SUCCESS' || s == 'PAID';
  }

  bool get isWaitingVerification {
    final s = status.toUpperCase();
    return s == 'WAITING_CONFIRMATION' || s == 'PENDING_MANUAL_VERIFICATION';
  }

  factory StudentFeeReceiptModel.fromJson(Map<String, dynamic> json) {
    return StudentFeeReceiptModel(
      id: json['id']?.toString() ?? '',
      invoiceId: json['invoice_id']?.toString(),
      invoiceNumber: json['invoice_number']?.toString(),
      invoiceTitle: json['invoice_title']?.toString(),
      feeType: json['fee_type']?.toString() ?? 'Fee Payment',
      academicYear: json['academic_year']?.toString(),
      receiptNumber: json['receipt_number']?.toString() ?? '',
      amountPaid: (json['amount_paid'] as num?)?.toDouble() ?? 0.0,
      paymentMethod: json['payment_method']?.toString() ?? 'UPI',
      transactionReference: json['transaction_reference']?.toString(),
      paymentDate: json['payment_date']?.toString() ?? json['created_at']?.toString() ?? '',
      status: json['status']?.toString() ?? 'SUCCESS',
      statusRemarks: json['status_remarks']?.toString(),
      remarks: json['remarks']?.toString(),
      recordedByName: json['recorded_by_name']?.toString() ?? 'System',
    );
  }
}

class StudentFeeHeadModel {
  final String id;
  final String feeName;
  final String feeType;
  final String billingCycle;
  final String frequencyType;
  final double amount;
  final double annualLiability;
  final int dueDayOfCycle;
  final int gracePeriodDays;
  final double lateFineAmount;
  final bool isMandatory;
  final String? description;

  const StudentFeeHeadModel({
    required this.id,
    required this.feeName,
    required this.feeType,
    this.billingCycle = 'Monthly',
    this.frequencyType = 'MONTHLY',
    this.amount = 0.0,
    this.annualLiability = 0.0,
    this.dueDayOfCycle = 10,
    this.gracePeriodDays = 5,
    this.lateFineAmount = 0.0,
    this.isMandatory = true,
    this.description,
  });

  factory StudentFeeHeadModel.fromJson(Map<String, dynamic> json) {
    return StudentFeeHeadModel(
      id: json['id']?.toString() ?? '',
      feeName: json['fee_name']?.toString() ?? json['fee_type']?.toString() ?? 'Fee Head',
      feeType: json['fee_type']?.toString() ?? 'Tuition Fee',
      billingCycle: json['billing_cycle']?.toString() ?? 'Monthly',
      frequencyType: json['frequency_type']?.toString() ?? 'MONTHLY',
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      annualLiability: (json['annual_liability'] as num?)?.toDouble() ?? (json['amount'] as num?)?.toDouble() ?? 0.0,
      dueDayOfCycle: (json['due_day_of_cycle'] as num?)?.toInt() ?? 10,
      gracePeriodDays: (json['grace_period_days'] as num?)?.toInt() ?? 5,
      lateFineAmount: (json['late_fine_amount'] as num?)?.toDouble() ?? 0.0,
      isMandatory: json['is_mandatory'] != false,
      description: json['description']?.toString(),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// STATE
// ─────────────────────────────────────────────────────────────────────────────

class StudentFeesState {
  final bool isLoading;
  final bool isSubmittingPayment;
  final String? error;
  final StudentFeeProfileSummary student;
  final StudentFeePortalSummary summary;
  final StudentFeePaymentSettings settings;
  final List<String> academicYears;
  final List<String> feeTypes;
  final List<StudentFeeCategoryBreakdown> categoryBreakdown;
  final List<StudentFeeInvoiceModel> invoices;
  final List<StudentFeeInvoiceModel> pendingInvoices;
  final List<StudentFeeReceiptModel> payments;
  final List<Map<String, dynamic>> concessions;
  final List<Map<String, dynamic>> penalties;
  final List<Map<String, dynamic>> refunds;
  final List<Map<String, dynamic>> auditLogs;
  final List<StudentFeeHeadModel> feeStructureHeads;
  final double feeStructureAnnualLiability;

  // Filters & UI controls
  final String academicYearFilter; // 'All Years' or e.g. '2026 - 2027'
  final String scopeTab; // ALL, DUE, PARTIAL, PAID, RECEIPTS, STRUCTURE, LEDGER
  final String statusFilter; // ALL, Overdue, Pending, Partial, Paid, Overpaid
  final String feeTypeFilter; // ALL or specific type
  final String paymentStatusFilter; // ALL, SUCCESS, WAITING, FAILED
  final String searchQuery;
  final DateTime? fromDate;
  final DateTime? toDate;
  final String sortColumn; // dueDate, invoiceNumber, feeType, totalBilled, paidAmount, balanceAmount, status
  final bool sortAscending;
  final Set<String> selectedInvoiceIds;

  const StudentFeesState({
    this.isLoading = false,
    this.isSubmittingPayment = false,
    this.error,
    this.student = const StudentFeeProfileSummary(),
    this.summary = const StudentFeePortalSummary(),
    this.settings = const StudentFeePaymentSettings(),
    this.academicYears = const ['2026 - 2027', '2025 - 2026'],
    this.feeTypes = const [],
    this.categoryBreakdown = const [],
    this.invoices = const [],
    this.pendingInvoices = const [],
    this.payments = const [],
    this.concessions = const [],
    this.penalties = const [],
    this.refunds = const [],
    this.auditLogs = const [],
    this.feeStructureHeads = const [],
    this.feeStructureAnnualLiability = 0.0,
    this.academicYearFilter = 'All Years',
    this.scopeTab = 'ALL',
    this.statusFilter = 'ALL',
    this.feeTypeFilter = 'ALL',
    this.paymentStatusFilter = 'ALL',
    this.searchQuery = '',
    this.fromDate,
    this.toDate,
    this.sortColumn = 'dueDate',
    this.sortAscending = true,
    this.selectedInvoiceIds = const {},
  });

  StudentFeesState copyWith({
    bool? isLoading,
    bool? isSubmittingPayment,
    String? error,
    bool clearError = false,
    StudentFeeProfileSummary? student,
    StudentFeePortalSummary? summary,
    StudentFeePaymentSettings? settings,
    List<String>? academicYears,
    List<String>? feeTypes,
    List<StudentFeeCategoryBreakdown>? categoryBreakdown,
    List<StudentFeeInvoiceModel>? invoices,
    List<StudentFeeInvoiceModel>? pendingInvoices,
    List<StudentFeeReceiptModel>? payments,
    List<Map<String, dynamic>>? concessions,
    List<Map<String, dynamic>>? penalties,
    List<Map<String, dynamic>>? refunds,
    List<Map<String, dynamic>>? auditLogs,
    List<StudentFeeHeadModel>? feeStructureHeads,
    double? feeStructureAnnualLiability,
    String? academicYearFilter,
    String? scopeTab,
    String? statusFilter,
    String? feeTypeFilter,
    String? paymentStatusFilter,
    String? searchQuery,
    DateTime? fromDate,
    DateTime? toDate,
    bool clearDates = false,
    String? sortColumn,
    bool? sortAscending,
    Set<String>? selectedInvoiceIds,
  }) {
    return StudentFeesState(
      isLoading: isLoading ?? this.isLoading,
      isSubmittingPayment: isSubmittingPayment ?? this.isSubmittingPayment,
      error: clearError ? null : (error ?? this.error),
      student: student ?? this.student,
      summary: summary ?? this.summary,
      settings: settings ?? this.settings,
      academicYears: academicYears ?? this.academicYears,
      feeTypes: feeTypes ?? this.feeTypes,
      categoryBreakdown: categoryBreakdown ?? this.categoryBreakdown,
      invoices: invoices ?? this.invoices,
      pendingInvoices: pendingInvoices ?? this.pendingInvoices,
      payments: payments ?? this.payments,
      concessions: concessions ?? this.concessions,
      penalties: penalties ?? this.penalties,
      refunds: refunds ?? this.refunds,
      auditLogs: auditLogs ?? this.auditLogs,
      feeStructureHeads: feeStructureHeads ?? this.feeStructureHeads,
      feeStructureAnnualLiability: feeStructureAnnualLiability ?? this.feeStructureAnnualLiability,
      academicYearFilter: academicYearFilter ?? this.academicYearFilter,
      scopeTab: scopeTab ?? this.scopeTab,
      statusFilter: statusFilter ?? this.statusFilter,
      feeTypeFilter: feeTypeFilter ?? this.feeTypeFilter,
      paymentStatusFilter: paymentStatusFilter ?? this.paymentStatusFilter,
      searchQuery: searchQuery ?? this.searchQuery,
      fromDate: clearDates ? null : (fromDate ?? this.fromDate),
      toDate: clearDates ? null : (toDate ?? this.toDate),
      sortColumn: sortColumn ?? this.sortColumn,
      sortAscending: sortAscending ?? this.sortAscending,
      selectedInvoiceIds: selectedInvoiceIds ?? this.selectedInvoiceIds,
    );
  }

  List<StudentFeeInvoiceModel> get filteredInvoices {
    final q = searchQuery.trim().toLowerCase();
    final list = invoices.where((inv) {
      if (scopeTab == 'DUE' && !inv.isPending) return false;
      if (scopeTab == 'PARTIAL' && !inv.isPartial) return false;
      if (scopeTab == 'PAID' && !inv.isPaid) return false;

      if (statusFilter != 'ALL' &&
          inv.effectiveStatus.toLowerCase() != statusFilter.toLowerCase()) {
        return false;
      }

      if (feeTypeFilter != 'ALL' &&
          inv.feeType.toLowerCase() != feeTypeFilter.toLowerCase()) {
        return false;
      }

      if (fromDate != null && inv.dueDateTime != null) {
        final d = inv.dueDateTime!;
        if (d.isBefore(DateTime(fromDate!.year, fromDate!.month, fromDate!.day))) {
          return false;
        }
      }
      if (toDate != null && inv.dueDateTime != null) {
        final d = inv.dueDateTime!;
        if (d.isAfter(DateTime(toDate!.year, toDate!.month, toDate!.day, 23, 59, 59))) {
          return false;
        }
      }

      if (q.isNotEmpty) {
        final hay = [
          inv.invoiceNumber,
          inv.title,
          inv.feeType,
          inv.academicYear,
          inv.effectiveStatus,
          inv.notes ?? '',
          inv.latestReceiptNumber ?? '',
          inv.latestTransactionRef ?? '',
        ].join(' ').toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    list.sort((a, b) {
      int cmp;
      switch (sortColumn) {
        case 'invoiceNumber':
          cmp = a.invoiceNumber.compareTo(b.invoiceNumber);
          break;
        case 'feeType':
          cmp = a.feeType.compareTo(b.feeType);
          break;
        case 'totalBilled':
          cmp = a.totalBilled.compareTo(b.totalBilled);
          break;
        case 'paidAmount':
          cmp = a.paidAmount.compareTo(b.paidAmount);
          break;
        case 'balanceAmount':
          cmp = a.balanceAmount.compareTo(b.balanceAmount);
          break;
        case 'status':
          cmp = a.effectiveStatus.compareTo(b.effectiveStatus);
          break;
        case 'dueDate':
        default:
          cmp = a.dueDate.compareTo(b.dueDate);
          break;
      }
      return sortAscending ? cmp : -cmp;
    });

    return list;
  }

  List<StudentFeeReceiptModel> get filteredReceipts {
    final q = searchQuery.trim().toLowerCase();
    return payments.where((p) {
      if (paymentStatusFilter == 'SUCCESS' && !p.isSuccess) return false;
      if (paymentStatusFilter == 'WAITING' && !p.isWaitingVerification) return false;
      if (paymentStatusFilter == 'FAILED' && p.status.toUpperCase() != 'FAILED' && p.status.toUpperCase() != 'REFUNDED') {
        return false;
      }
      if (feeTypeFilter != 'ALL' && p.feeType.toLowerCase() != feeTypeFilter.toLowerCase()) {
        return false;
      }
      if (q.isNotEmpty) {
        final hay = [
          p.receiptNumber,
          p.invoiceNumber ?? '',
          p.invoiceTitle ?? '',
          p.paymentMethod,
          p.transactionReference ?? '',
          p.remarks ?? '',
        ].join(' ').toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();
  }

  bool get hasActiveFilters =>
      statusFilter != 'ALL' ||
      feeTypeFilter != 'ALL' ||
      paymentStatusFilter != 'ALL' ||
      searchQuery.trim().isNotEmpty ||
      fromDate != null ||
      toDate != null;

  double get selectedDueTotal {
    return invoices
        .where((i) => selectedInvoiceIds.contains(i.id) && i.balanceAmount > 0)
        .fold<double>(0.0, (sum, i) => sum + i.balanceAmount);
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// NOTIFIER
// ─────────────────────────────────────────────────────────────────────────────

class StudentFeesNotifier extends StateNotifier<StudentFeesState> {
  final ApiService _api;

  StudentFeesNotifier(this._api) : super(const StudentFeesState());

  Future<void> fetchPortal({bool forceRefresh = false}) async {
    if (!forceRefresh && state.invoices.isNotEmpty && state.error == null) return;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final query = <String, String>{};
      if (state.academicYearFilter != 'All Years') {
        query['academic_year'] = state.academicYearFilter;
      }
      final res = await _api.get(
        '/student/fees',
        query: query.isEmpty ? null : query,
        useCache: false,
      );
      final data = res['data'] as Map<String, dynamic>? ?? res;

      final student = StudentFeeProfileSummary.fromJson(
        data['student'] as Map<String, dynamic>? ?? {},
      );
      final summary = StudentFeePortalSummary.fromJson(
        data['summary'] as Map<String, dynamic>? ?? {},
      );
      final settings = StudentFeePaymentSettings.fromJson(
        data['payment_settings'] as Map<String, dynamic>? ?? {},
      );

      final yearsRaw = (data['academic_years'] as List? ?? [])
          .map((e) => e.toString())
          .where((e) => e.trim().isNotEmpty)
          .toList();
      final typesRaw = (data['fee_types'] as List? ?? [])
          .map((e) => e.toString())
          .where((e) => e.trim().isNotEmpty)
          .toList();
      final breakdownRaw = (data['category_breakdown'] as List? ?? [])
          .map((e) => StudentFeeCategoryBreakdown.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final invoicesRaw = (data['invoices'] as List? ?? [])
          .map((e) => StudentFeeInvoiceModel.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final pendingRaw = (data['pending_invoices'] as List? ?? [])
          .map((e) => StudentFeeInvoiceModel.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final paymentsRaw = (data['payments'] as List? ?? [])
          .map((e) => StudentFeeReceiptModel.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();

      final concessionsRaw = (data['concessions'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final penaltiesRaw = (data['penalties'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final refundsRaw = (data['refunds'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      final auditRaw = (data['audit_logs'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();

      final appStruct = data['applicable_fee_structure'] as Map<String, dynamic>? ?? {};
      final headsRaw = (appStruct['fee_heads'] as List? ?? [])
          .map((e) => StudentFeeHeadModel.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      final annualLiability = (appStruct['total_annual_liability'] as num?)?.toDouble() ?? 0.0;

      // Drop selected IDs that are no longer open
      final openIds = invoicesRaw.where((i) => i.balanceAmount > 0).map((i) => i.id).toSet();
      final cleanedSelection = state.selectedInvoiceIds.where(openIds.contains).toSet();

      state = state.copyWith(
        isLoading: false,
        student: student,
        summary: summary,
        settings: settings,
        academicYears: yearsRaw.isNotEmpty ? yearsRaw : const ['2026 - 2027', '2025 - 2026'],
        feeTypes: typesRaw,
        categoryBreakdown: breakdownRaw,
        invoices: invoicesRaw,
        pendingInvoices: pendingRaw,
        payments: paymentsRaw,
        concessions: concessionsRaw,
        penalties: penaltiesRaw,
        refunds: refundsRaw,
        auditLogs: auditRaw,
        feeStructureHeads: headsRaw,
        feeStructureAnnualLiability: annualLiability,
        selectedInvoiceIds: cleanedSelection,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  void setAcademicYearFilter(String year) {
    state = state.copyWith(academicYearFilter: year, selectedInvoiceIds: {});
    fetchPortal(forceRefresh: true);
  }

  void setScopeTab(String tab) {
    state = state.copyWith(scopeTab: tab);
  }

  void setStatusFilter(String status) {
    state = state.copyWith(statusFilter: status);
  }

  void setFeeTypeFilter(String feeType) {
    state = state.copyWith(feeTypeFilter: feeType);
  }

  void setPaymentStatusFilter(String pStatus) {
    state = state.copyWith(paymentStatusFilter: pStatus);
  }

  void setSearchQuery(String q) {
    state = state.copyWith(searchQuery: q);
  }

  void setDateRange(DateTime? from, DateTime? to) {
    if (from == null && to == null) {
      state = state.copyWith(clearDates: true);
    } else {
      state = state.copyWith(fromDate: from, toDate: to);
    }
  }

  void resetFilters() {
    state = state.copyWith(
      statusFilter: 'ALL',
      feeTypeFilter: 'ALL',
      paymentStatusFilter: 'ALL',
      searchQuery: '',
      clearDates: true,
    );
  }

  void toggleSort(String column) {
    if (state.sortColumn == column) {
      state = state.copyWith(sortAscending: !state.sortAscending);
    } else {
      state = state.copyWith(sortColumn: column, sortAscending: true);
    }
  }

  void toggleInvoiceSelection(String invoiceId) {
    final next = Set<String>.from(state.selectedInvoiceIds);
    if (next.contains(invoiceId)) {
      next.remove(invoiceId);
    } else {
      next.add(invoiceId);
    }
    state = state.copyWith(selectedInvoiceIds: next);
  }

  void selectAllVisibleOpen(bool select) {
    if (!select) {
      state = state.copyWith(selectedInvoiceIds: {});
      return;
    }
    final openVisible = state.filteredInvoices
        .where((i) => i.balanceAmount > 0)
        .map((i) => i.id)
        .toSet();
    state = state.copyWith(selectedInvoiceIds: openVisible);
  }

  Future<Map<String, dynamic>> payInvoices({
    required List<String> invoiceIds,
    required double amount,
    required String paymentMethod,
    String? transactionReference,
    String? remarks,
    bool submitForVerification = false,
  }) async {
    state = state.copyWith(isSubmittingPayment: true);
    try {
      final res = await _api.post('/student/fees/pay', {
        'invoice_ids': invoiceIds,
        'amount': amount,
        'payment_method': paymentMethod,
        if (transactionReference != null && transactionReference.trim().isNotEmpty)
          'transaction_reference': transactionReference.trim(),
        if (remarks != null && remarks.trim().isNotEmpty) 'remarks': remarks.trim(),
        'submit_for_verification': submitForVerification,
      });
      state = state.copyWith(isSubmittingPayment: false, selectedInvoiceIds: {});
      await fetchPortal(forceRefresh: true);
      return Map<String, dynamic>.from(res);
    } catch (e) {
      state = state.copyWith(isSubmittingPayment: false);
      return {'success': false, 'message': e.toString().replaceAll('Exception: ', '')};
    }
  }

  Future<Map<String, dynamic>> settleFromAdvance({String? invoiceId}) async {
    state = state.copyWith(isSubmittingPayment: true);
    try {
      final res = await _api.post('/student/fees/settle-advance', {
        if (invoiceId != null && invoiceId.isNotEmpty) 'invoice_id': invoiceId,
      });
      state = state.copyWith(isSubmittingPayment: false, selectedInvoiceIds: {});
      await fetchPortal(forceRefresh: true);
      return Map<String, dynamic>.from(res);
    } catch (e) {
      state = state.copyWith(isSubmittingPayment: false);
      return {'success': false, 'message': e.toString().replaceAll('Exception: ', '')};
    }
  }

  Future<Map<String, dynamic>> createPaymentIntent({
    String? invoiceId,
    List<String>? invoiceIds,
    required double amount,
    String? notes,
  }) async {
    try {
      final res = await _api.post('/student/fees/payment-intents', {
        if (invoiceId != null && invoiceId.isNotEmpty) 'invoice_id': invoiceId,
        if (invoiceIds != null && invoiceIds.isNotEmpty) 'invoice_ids': invoiceIds,
        'amount': amount,
        'payment_method': 'UPI',
        'notes': notes ?? 'Student Portal Online Fee Payment',
      });
      return Map<String, dynamic>.from(res);
    } catch (e) {
      return {'success': false, 'message': e.toString().replaceAll('Exception: ', '')};
    }
  }

  Future<Map<String, dynamic>> pollPaymentIntentStatus(String intentId) async {
    try {
      final res = await _api.get('/student/fees/payment-intents/$intentId/status', useCache: false);
      return Map<String, dynamic>.from(res);
    } catch (_) {
      return {};
    }
  }

  Future<Map<String, dynamic>> submitUtr(String intentId, String utrNumber) async {
    state = state.copyWith(isSubmittingPayment: true);
    try {
      final res = await _api.post('/student/fees/payment-intents/$intentId/submit-utr', {
        'utr_number': utrNumber.trim(),
      });
      state = state.copyWith(isSubmittingPayment: false);
      await fetchPortal(forceRefresh: true);
      return Map<String, dynamic>.from(res);
    } catch (e) {
      state = state.copyWith(isSubmittingPayment: false);
      return {'success': false, 'message': e.toString().replaceAll('Exception: ', '')};
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// PROVIDER
// ─────────────────────────────────────────────────────────────────────────────

final studentFeesProvider =
    StateNotifierProvider<StudentFeesNotifier, StudentFeesState>((ref) {
  final api = ref.watch(apiServiceProvider);
  return StudentFeesNotifier(api);
});
