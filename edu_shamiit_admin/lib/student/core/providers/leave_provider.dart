import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:edu_shamiit_core/providers/api_provider.dart';

// ─────────────────────────────────────────────────────────────────────────────
// MODELS
// ─────────────────────────────────────────────────────────────────────────────

class LeaveApplication {
  final String id;
  final String requestCode;
  final String leaveType;
  final String? leaveTypeId;
  final Color color;
  final String startDate;
  final String endDate;
  final String reason;
  final String status;
  final double? billableDays;
  final int? durationDays;
  final int holidaysCount;
  final int overlapDaysCount;
  final String halfDayType;
  final String? attachmentUrl;
  final String? contactNumber;
  final String? rejectionReason;
  final String? remarks;
  final String? approvedByName;
  final DateTime appliedAt;
  final DateTime createdAt;

  LeaveApplication({
    required this.id,
    this.requestCode = '',
    required this.leaveType,
    this.leaveTypeId,
    this.color = const Color(0xFF4F46E5),
    required this.startDate,
    required this.endDate,
    required this.reason,
    required this.status,
    this.billableDays,
    this.durationDays,
    this.holidaysCount = 0,
    this.overlapDaysCount = 0,
    this.halfDayType = 'FULL_DAY',
    this.attachmentUrl,
    this.contactNumber,
    this.rejectionReason,
    this.remarks,
    this.approvedByName,
    required this.appliedAt,
    required this.createdAt,
  });

  factory LeaveApplication.fromJson(Map<String, dynamic> json) {
    Color parsedColor = const Color(0xFF4F46E5);
    final hex = json['color_hex']?.toString() ?? '';
    if (hex.startsWith('#') && hex.length >= 7) {
      try {
        parsedColor = Color(int.parse(hex.replaceFirst('#', '0xFF')));
      } catch (_) {}
    }

    final rawBillable = json['billable_days'];
    final parsedBillable = rawBillable is num
        ? rawBillable.toDouble()
        : double.tryParse(rawBillable?.toString() ?? '');

    final rawDuration = json['duration_days'];
    final parsedDuration = rawDuration is num
        ? rawDuration.toInt()
        : int.tryParse(rawDuration?.toString() ?? '');

    final created = _parseDateTime(json['created_at']);
    final applied = json['applied_at'] != null
        ? _parseDateTime(json['applied_at'])
        : created;

    return LeaveApplication(
      id: json['id']?.toString() ?? '',
      requestCode: json['request_code']?.toString() ?? '',
      leaveType: (json['leave_type']?.toString() ?? 'Others').trim(),
      leaveTypeId: json['leave_type_id']?.toString(),
      color: parsedColor,
      startDate: json['start_date']?.toString() ?? '',
      endDate: json['end_date']?.toString() ?? '',
      reason: json['reason']?.toString() ?? '',
      status: (json['status']?.toString() ?? 'pending').toLowerCase(),
      billableDays: parsedBillable,
      durationDays: parsedDuration,
      holidaysCount: (json['holidays_count'] as num?)?.toInt() ?? 0,
      overlapDaysCount: (json['overlap_days_count'] as num?)?.toInt() ?? 0,
      halfDayType: json['half_day_type']?.toString() ?? 'FULL_DAY',
      attachmentUrl: json['attachment_url']?.toString(),
      contactNumber: json['contact_number']?.toString(),
      rejectionReason: (json['rejection_reason']?.toString()) ??
          (json['remarks']?.toString()),
      remarks: json['remarks']?.toString(),
      approvedByName: json['approved_by_name']?.toString(),
      appliedAt: applied,
      createdAt: created,
    );
  }

  static DateTime _parseDateTime(dynamic value) {
    if (value == null) return DateTime.now();
    try {
      return DateTime.parse(value.toString());
    } catch (_) {
      return DateTime.now();
    }
  }

  DateTime? get startDateParsed => DateTime.tryParse(startDate);
  DateTime? get endDateParsed => DateTime.tryParse(endDate);

  double get effectiveDays {
    if (billableDays != null) return billableDays!;
    if (halfDayType == 'FIRST_HALF' || halfDayType == 'SECOND_HALF') return 0.5;
    if (durationDays != null) return durationDays!.toDouble();
    final s = startDateParsed;
    final e = endDateParsed;
    if (s != null && e != null) {
      return (e.difference(s).inDays + 1).clamp(1, 365).toDouble();
    }
    return 1.0;
  }

  /// True if the leave end date is today or in the future.
  bool get isUpcoming {
    final end = endDateParsed ?? startDateParsed;
    if (end == null) return false;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final cleanEnd = DateTime(end.year, end.month, end.day);
    return !cleanEnd.isBefore(today);
  }

  bool get isPending => status == 'pending';
  bool get isApproved => status == 'approved';
  bool get isRejected => status == 'rejected';
  bool get isCancelled => status == 'cancelled';
}

class StudentLeaveTypeOption {
  final String id;
  final String name;
  final String code;
  final String category;
  final double annualEntitlement;
  final bool allowHalfDay;
  final bool docRequired;
  final double docRequiredAfterDays;
  final Color color;

  StudentLeaveTypeOption({
    required this.id,
    required this.name,
    required this.code,
    this.category = 'PAID',
    this.annualEntitlement = 12.0,
    this.allowHalfDay = true,
    this.docRequired = false,
    this.docRequiredAfterDays = 2.0,
    this.color = const Color(0xFF4F46E5),
  });

  factory StudentLeaveTypeOption.fromJson(Map<String, dynamic> json) {
    Color parsedColor = const Color(0xFF4F46E5);
    final hex = json['color_hex']?.toString() ?? '';
    if (hex.startsWith('#') && hex.length >= 7) {
      try {
        parsedColor = Color(int.parse(hex.replaceFirst('#', '0xFF')));
      } catch (_) {}
    }
    return StudentLeaveTypeOption(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      code: json['code']?.toString() ?? '',
      category: json['category']?.toString() ?? 'PAID',
      annualEntitlement:
          (json['annual_entitlement'] as num?)?.toDouble() ?? 12.0,
      allowHalfDay: json['allow_half_day'] != false,
      docRequired: json['doc_required'] == true,
      docRequiredAfterDays:
          (json['doc_required_after_days'] as num?)?.toDouble() ?? 2.0,
      color: parsedColor,
    );
  }
}

class StudentLeaveBalanceItem {
  final String leaveTypeId;
  final String leaveTypeName;
  final String leaveTypeCode;
  final Color color;
  final double allocatedDays;
  final double usedDays;
  final double pendingDays;
  final double availableDays;

  StudentLeaveBalanceItem({
    required this.leaveTypeId,
    required this.leaveTypeName,
    required this.leaveTypeCode,
    this.color = const Color(0xFF4F46E5),
    this.allocatedDays = 12.0,
    this.usedDays = 0.0,
    this.pendingDays = 0.0,
    this.availableDays = 12.0,
  });

  factory StudentLeaveBalanceItem.fromJson(Map<String, dynamic> json) {
    Color parsedColor = const Color(0xFF4F46E5);
    final hex = json['color_hex']?.toString() ?? '';
    if (hex.startsWith('#') && hex.length >= 7) {
      try {
        parsedColor = Color(int.parse(hex.replaceFirst('#', '0xFF')));
      } catch (_) {}
    }
    return StudentLeaveBalanceItem(
      leaveTypeId: json['leave_type_id']?.toString() ?? '',
      leaveTypeName: json['leave_type_name']?.toString() ?? 'Leave',
      leaveTypeCode: json['leave_type_code']?.toString() ?? 'LV',
      color: parsedColor,
      allocatedDays: (json['allocated_days'] as num?)?.toDouble() ?? 12.0,
      usedDays: (json['used_days'] as num?)?.toDouble() ?? 0.0,
      pendingDays: (json['pending_days'] as num?)?.toDouble() ?? 0.0,
      availableDays: (json['available_days'] as num?)?.toDouble() ?? 12.0,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// STATE
// ─────────────────────────────────────────────────────────────────────────────

class LeaveState {
  final bool isLoading;
  final String? error;
  final List<LeaveApplication> applications;
  final Map<String, dynamic> stats;
  final List<StudentLeaveTypeOption> leaveTypes;
  final List<StudentLeaveBalanceItem> balances;

  // Interactive Filters & Sort State
  final String scopeFilter; // ALL, UPCOMING, PENDING, PAST
  final String statusFilter; // ALL, pending, approved, rejected, cancelled
  final String leaveTypeFilter; // ALL or type name
  final String searchQuery;
  final DateTime? fromDate;
  final DateTime? toDate;
  final String sortColumn; // appliedAt, startDate, leaveType, days, status
  final bool sortAscending;

  LeaveState({
    this.isLoading = false,
    this.error,
    this.applications = const [],
    this.stats = const {},
    this.leaveTypes = const [],
    this.balances = const [],
    this.scopeFilter = 'ALL',
    this.statusFilter = 'ALL',
    this.leaveTypeFilter = 'ALL',
    this.searchQuery = '',
    this.fromDate,
    this.toDate,
    this.sortColumn = 'appliedAt',
    this.sortAscending = false,
  });

  LeaveState copyWith({
    bool? isLoading,
    String? error,
    bool clearError = false,
    List<LeaveApplication>? applications,
    Map<String, dynamic>? stats,
    List<StudentLeaveTypeOption>? leaveTypes,
    List<StudentLeaveBalanceItem>? balances,
    String? scopeFilter,
    String? statusFilter,
    String? leaveTypeFilter,
    String? searchQuery,
    DateTime? fromDate,
    DateTime? toDate,
    bool clearDates = false,
    String? sortColumn,
    bool? sortAscending,
  }) {
    return LeaveState(
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : (error ?? this.error),
      applications: applications ?? this.applications,
      stats: stats ?? this.stats,
      leaveTypes: leaveTypes ?? this.leaveTypes,
      balances: balances ?? this.balances,
      scopeFilter: scopeFilter ?? this.scopeFilter,
      statusFilter: statusFilter ?? this.statusFilter,
      leaveTypeFilter: leaveTypeFilter ?? this.leaveTypeFilter,
      searchQuery: searchQuery ?? this.searchQuery,
      fromDate: clearDates ? null : (fromDate ?? this.fromDate),
      toDate: clearDates ? null : (toDate ?? this.toDate),
      sortColumn: sortColumn ?? this.sortColumn,
      sortAscending: sortAscending ?? this.sortAscending,
    );
  }

  // Scope lists
  List<LeaveApplication> get upcomingLeaves => applications
      .where((a) => a.isUpcoming && (a.isPending || a.isApproved))
      .toList();

  List<LeaveApplication> get pastLeaves => applications
      .where((a) => !a.isUpcoming || a.isRejected || a.isCancelled)
      .toList();

  List<LeaveApplication> get pendingLeaves =>
      applications.where((a) => a.isPending).toList();

  /// Filtered and sorted list for the Premium Grid & Cards
  List<LeaveApplication> get filteredApplications {
    Iterable<LeaveApplication> items = applications;

    // 1. Scope tab filter
    switch (scopeFilter) {
      case 'UPCOMING':
        items = items.where((a) => a.isUpcoming && (a.isPending || a.isApproved));
        break;
      case 'PENDING':
        items = items.where((a) => a.isPending);
        break;
      case 'PAST':
        items = items.where((a) => !a.isUpcoming || a.isRejected || a.isCancelled);
        break;
      case 'ALL':
      default:
        break;
    }

    // 2. Status filter
    if (statusFilter != 'ALL') {
      final st = statusFilter.toLowerCase();
      items = items.where((a) => a.status == st);
    }

    // 3. Leave type filter
    if (leaveTypeFilter != 'ALL') {
      final lt = leaveTypeFilter.toLowerCase();
      items = items.where((a) => a.leaveType.toLowerCase() == lt);
    }

    // 4. Date range filter
    if (fromDate != null) {
      final f = DateTime(fromDate!.year, fromDate!.month, fromDate!.day);
      items = items.where((a) {
        final e = a.endDateParsed ?? a.startDateParsed;
        if (e == null) return true;
        return !DateTime(e.year, e.month, e.day).isBefore(f);
      });
    }
    if (toDate != null) {
      final t = DateTime(toDate!.year, toDate!.month, toDate!.day);
      items = items.where((a) {
        final s = a.startDateParsed;
        if (s == null) return true;
        return !DateTime(s.year, s.month, s.day).isAfter(t);
      });
    }

    // 5. Search query
    if (searchQuery.trim().isNotEmpty) {
      final q = searchQuery.trim().toLowerCase();
      items = items.where((a) =>
          a.requestCode.toLowerCase().contains(q) ||
          a.leaveType.toLowerCase().contains(q) ||
          a.reason.toLowerCase().contains(q) ||
          a.status.toLowerCase().contains(q) ||
          (a.remarks ?? '').toLowerCase().contains(q) ||
          (a.rejectionReason ?? '').toLowerCase().contains(q));
    }

    final list = items.toList();

    // 6. Sorting
    list.sort((a, b) {
      int cmp;
      switch (sortColumn) {
        case 'leaveType':
          cmp = a.leaveType.toLowerCase().compareTo(b.leaveType.toLowerCase());
          break;
        case 'startDate':
          cmp = (a.startDateParsed ?? a.createdAt)
              .compareTo(b.startDateParsed ?? b.createdAt);
          break;
        case 'days':
          cmp = a.effectiveDays.compareTo(b.effectiveDays);
          break;
        case 'status':
          cmp = a.status.compareTo(b.status);
          break;
        case 'appliedAt':
        default:
          cmp = a.appliedAt.compareTo(b.appliedAt);
          break;
      }
      return sortAscending ? cmp : -cmp;
    });

    return list;
  }

  bool get hasActiveFilters =>
      statusFilter != 'ALL' ||
      leaveTypeFilter != 'ALL' ||
      searchQuery.trim().isNotEmpty ||
      fromDate != null ||
      toDate != null;

  double get totalQuota => (stats['total_quota'] as num?)?.toDouble() ?? 15.0;
  double get usedDays => (stats['used'] as num?)?.toDouble() ?? 0.0;
  double get pendingDays => (stats['pending_days'] as num?)?.toDouble() ?? 0.0;
  int get pendingCount => (stats['pending'] as num?)?.toInt() ?? pendingLeaves.length;
  int get approvedCount => (stats['approved_count'] as num?)?.toInt() ??
      applications.where((a) => a.isApproved).length;
  int get rejectedCount => (stats['rejected_count'] as num?)?.toInt() ??
      applications.where((a) => a.isRejected).length;
  int get cancelledCount => (stats['cancelled_count'] as num?)?.toInt() ??
      applications.where((a) => a.isCancelled).length;
  double get balanceDays =>
      (stats['balance'] as num?)?.toDouble() ?? totalQuota;
  String get academicYear =>
      stats['academic_year']?.toString() ?? '2026-2027';
}

// ─────────────────────────────────────────────────────────────────────────────
// NOTIFIER
// ─────────────────────────────────────────────────────────────────────────────

class LeaveNotifier extends StateNotifier<LeaveState> {
  final ApiService _api;

  LeaveNotifier(this._api) : super(LeaveState());

  Future<void> fetchLeaves({bool forceRefresh = false}) async {
    if (!forceRefresh && state.applications.isNotEmpty) return;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final response = await _api.get('/leave', useCache: !forceRefresh);
      final data = response['data'] ?? response;
      final apps = (data['applications'] as List? ?? [])
          .map((a) => LeaveApplication.fromJson(a as Map<String, dynamic>))
          .toList();
      final statsRaw = data['stats'] as Map<String, dynamic>? ?? {};
      final typesRaw = (data['leave_types'] as List? ?? [])
          .map((t) => StudentLeaveTypeOption.fromJson(t as Map<String, dynamic>))
          .toList();
      final balancesRaw = (data['balances'] as List? ?? [])
          .map((b) => StudentLeaveBalanceItem.fromJson(b as Map<String, dynamic>))
          .toList();

      state = state.copyWith(
        isLoading: false,
        applications: apps,
        stats: statsRaw,
        leaveTypes: typesRaw,
        balances: balancesRaw,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  void setScopeFilter(String scope) =>
      state = state.copyWith(scopeFilter: scope);

  void setStatusFilter(String status) =>
      state = state.copyWith(statusFilter: status);

  void setLeaveTypeFilter(String leaveType) =>
      state = state.copyWith(leaveTypeFilter: leaveType);

  void setSearchQuery(String q) =>
      state = state.copyWith(searchQuery: q);

  void setDateRange(DateTime? from, DateTime? to) =>
      state = state.copyWith(
        fromDate: from,
        toDate: to,
        clearDates: from == null && to == null,
      );

  void setSort(String column) {
    if (state.sortColumn == column) {
      state = state.copyWith(sortAscending: !state.sortAscending);
    } else {
      state = state.copyWith(sortColumn: column, sortAscending: true);
    }
  }

  void resetFilters() {
    state = state.copyWith(
      scopeFilter: 'ALL',
      statusFilter: 'ALL',
      leaveTypeFilter: 'ALL',
      searchQuery: '',
      clearDates: true,
    );
  }

  Future<bool> submitLeave({
    required String leaveType,
    required String startDate,
    required String endDate,
    required String reason,
    String halfDayType = 'FULL_DAY',
    String? contactNumber,
    String? attachmentUrl,
    double? billableDays,
  }) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      await _api.post('/leave', {
        'leave_type': leaveType,
        'start_date': startDate,
        'end_date': endDate,
        'reason': reason,
        'half_day_type': halfDayType,
        if (contactNumber != null && contactNumber.isNotEmpty)
          'contact_number': contactNumber,
        if (attachmentUrl != null && attachmentUrl.isNotEmpty)
          'attachment_url': attachmentUrl,
        if (billableDays != null) 'billable_days': billableDays,
      });
      await fetchLeaves(forceRefresh: true);
      return true;
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
      return false;
    }
  }

  Future<bool> editLeave({
    required String leaveId,
    String? leaveType,
    String? startDate,
    String? endDate,
    String? reason,
    String? halfDayType,
    String? contactNumber,
    String? attachmentUrl,
  }) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      await _api.patch('/leave/$leaveId', {
        if (leaveType != null) 'leave_type': leaveType,
        if (startDate != null) 'start_date': startDate,
        if (endDate != null) 'end_date': endDate,
        if (reason != null) 'reason': reason,
        if (halfDayType != null) 'half_day_type': halfDayType,
        if (contactNumber != null) 'contact_number': contactNumber,
        if (attachmentUrl != null) 'attachment_url': attachmentUrl,
      });
      await fetchLeaves(forceRefresh: true);
      return true;
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
      return false;
    }
  }

  Future<bool> cancelOrDeleteLeave(String leaveId) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      await _api.delete('/leave/$leaveId');
      await fetchLeaves(forceRefresh: true);
      return true;
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
      return false;
    }
  }

  Future<String?> uploadAttachment(List<int> bytes, String filename) async {
    try {
      final response = await _api.multipartPostBytes(
        '/leave/upload',
        bytes,
        filename,
        'file',
      );
      final data = response['data'] as Map<String, dynamic>?;
      return data?['file_url'] as String?;
    } catch (e) {
      state = state.copyWith(error: e.toString());
      return null;
    }
  }
}

final leaveProvider =
    StateNotifierProvider<LeaveNotifier, LeaveState>((ref) {
  return LeaveNotifier(ref.watch(apiServiceProvider));
});
