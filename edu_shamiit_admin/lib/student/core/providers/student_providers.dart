import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:edu_shamiit_core/providers/api_provider.dart';
import 'package:edu_shamiit_core/models/student_models.dart';
// Leave types are now in the shared leave_provider.dart
export 'package:edu_shamiit_admin/student/core/providers/leave_provider.dart';
// Messaging types & provider are now centralized in edu_shamiit_core
export 'package:edu_shamiit_core/providers/messaging_provider.dart';

// ============================================================================
// DATA MODELS
// ============================================================================

/// Attendance record model (matches unified backend SP response)
class AttendanceRecord {
  final String id;
  final String status; // present, absent, late, half_day, on_leave, void
  final String? subjectName;
  final String? rawSubjectName;
  final String? subjectId;
  final String? subjectColor;
  final String? remarks;
  final String? markedByName;
  final String recordScope; // DAILY or PERIOD
  final int? periodNumber;
  final bool isLocked;
  final bool isOverridden;
  final String? overrideReason;
  final String? source;
  final String? formattedDate;
  final String? dayName;
  final bool canRequestCorrection;
  final DateTime date;
  final bool present;

  AttendanceRecord({
    this.id = '',
    required this.status,
    this.subjectName,
    this.rawSubjectName,
    this.subjectId,
    this.subjectColor,
    this.remarks,
    this.markedByName,
    this.recordScope = 'DAILY',
    this.periodNumber,
    this.isLocked = false,
    this.isOverridden = false,
    this.overrideReason,
    this.source,
    this.formattedDate,
    this.dayName,
    this.canRequestCorrection = false,
    required this.date,
    required this.present,
  });

  factory AttendanceRecord.fromJson(Map<String, dynamic> json) {
    final statusVal = (json['status']?.toString() ?? 'present').toLowerCase();
    return AttendanceRecord(
      id: json['id']?.toString() ?? '',
      status: statusVal,
      subjectName: json['subject_name']?.toString() ??
          (json['subjects']?['name'] ?? json['subject'])?.toString(),
      rawSubjectName: json['raw_subject_name']?.toString(),
      subjectId: json['subject_id']?.toString(),
      subjectColor: json['subject_color']?.toString(),
      remarks: json['remarks']?.toString(),
      markedByName: json['marked_by_name']?.toString() ?? 'Admin / Teacher',
      recordScope: json['record_scope']?.toString() ?? 'DAILY',
      periodNumber: (json['period_number'] as num?)?.toInt(),
      isLocked: json['is_locked'] == true,
      isOverridden: json['is_overridden'] == true,
      overrideReason: json['override_reason']?.toString(),
      source: json['source']?.toString(),
      formattedDate: json['formatted_date']?.toString(),
      dayName: json['day_name']?.toString(),
      canRequestCorrection: json['can_request_correction'] == true,
      date: DateTime.tryParse(json['date']?.toString() ?? '') ?? DateTime.now(),
      present: statusVal == 'present' || statusVal == 'late',
    );
  }
}

/// Library borrow model (matches backend response)
class LibraryBorrow {
  final String id;
  final String bookId;
  final String bookTitle;
  final String bookAuthor;
  final String coverUrl;
  final DateTime borrowedAt;
  final DateTime? dueDate;
  final DateTime? returnedAt;
  final String status;
  final int renewalsUsed;
  final int maxRenewals;
  final double fineAmount;

  LibraryBorrow({
    required this.id,
    required this.bookId,
    required this.bookTitle,
    required this.bookAuthor,
    required this.coverUrl,
    required this.borrowedAt,
    this.dueDate,
    this.returnedAt,
    required this.status,
    required this.renewalsUsed,
    required this.maxRenewals,
    required this.fineAmount,
  });

  bool get isReturned => status == 'returned' || returnedAt != null;

  factory LibraryBorrow.fromJson(Map<String, dynamic> json) {
    final book = json['library_books'] as Map<String, dynamic>? ?? {};
    return LibraryBorrow(
      id: json['id'] as String,
      bookId: json['book_id'] as String? ?? (book['id'] as String? ?? ''),
      bookTitle: book['title'] as String? ?? 'Unknown',
      bookAuthor: book['author'] as String? ?? 'Unknown',
      coverUrl: book['cover_url'] as String? ?? '',
      borrowedAt: _parseDateTime(json['borrowed_at']),
      dueDate: _parseDateTimeNullable(json['due_at'] ?? json['due_date']),
      returnedAt: _parseDateTimeNullable(json['returned_at']),
      status: json['status'] as String,
      renewalsUsed: json['renewals_used'] as int? ?? 0,
      maxRenewals: json['max_renewals'] as int? ?? 2,
      fineAmount: (json['fine_amount'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

/// Library book request model for new acquisitions
class LibraryBookRequest {
  final String id;
  final String title;
  final String author;
  final String? isbn;
  final String? reason;
  final String status;
  final DateTime createdAt;

  LibraryBookRequest({
    required this.id,
    required this.title,
    required this.author,
    this.isbn,
    this.reason,
    required this.status,
    required this.createdAt,
  });

  factory LibraryBookRequest.fromJson(Map<String, dynamic> json) {
    return LibraryBookRequest(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      author: json['author'] as String? ?? '',
      isbn: json['isbn'] as String?,
      reason: json['reason'] as String?,
      status: json['status'] as String? ?? 'pending',
      createdAt: _parseDateTime(json['created_at']),
    );
  }
}

/// Course model (matches backend response)
class Course {
  final String id;
  final String name;
  final String? description;
  final String? schedule;
  final String? room;
  final String? credits;
  final Map<String, dynamic>? subject;

  Course({
    required this.id,
    required this.name,
    this.description,
    this.schedule,
    this.room,
    this.credits,
    this.subject,
  });

  factory Course.fromJson(Map<String, dynamic> json) {
    return Course(
      id: json['id'] as String,
      name: json['name'] as String? ?? 'Unknown',
      description: json['description'] as String?,
      schedule: json['schedule'] as String?,
      room: json['room'] as String?,
      credits: json['credits'] as String?,
      subject: json['subjects'] as Map<String, dynamic>?,
    );
  }
}

DateTime _parseDateTime(dynamic value) {
  if (value == null) return DateTime.now();
  if (value is DateTime) return value;
  final str = value.toString().trim();
  if (str.isEmpty) return DateTime.now();

  String cleaned = str;
  if (cleaned.endsWith('+00')) {
    cleaned = '${cleaned.substring(0, cleaned.length - 3)}Z';
  } else if (cleaned.contains('+') &&
      !cleaned.substring(cleaned.indexOf('+')).contains(':')) {
    final plusIndex = cleaned.lastIndexOf('+');
    final offset = cleaned.substring(plusIndex + 1);
    if (offset.length == 2) {
      cleaned = '${cleaned.substring(0, plusIndex)}+$offset:00';
    } else if (offset.length == 4) {
      cleaned =
          '${cleaned.substring(0, plusIndex)}+${offset.substring(0, 2)}:${offset.substring(2)}';
    }
  } else if (cleaned.contains('-') &&
      cleaned.lastIndexOf('-') > cleaned.lastIndexOf(':') &&
      !cleaned.substring(cleaned.lastIndexOf('-')).contains(':')) {
    final minusIndex = cleaned.lastIndexOf('-');
    final offset = cleaned.substring(minusIndex + 1);
    if (offset.length == 2) {
      cleaned = '${cleaned.substring(0, minusIndex)}-$offset:00';
    } else if (offset.length == 4) {
      cleaned =
          '${cleaned.substring(0, minusIndex)}-${offset.substring(0, 2)}:${offset.substring(2)}';
    }
  }
  cleaned = cleaned.replaceAll(' ', 'T');
  return DateTime.tryParse(cleaned) ?? DateTime.tryParse(str) ?? DateTime.now();
}

DateTime? _parseDateTimeNullable(dynamic value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  final str = value.toString().trim();
  if (str.isEmpty) return null;

  String cleaned = str;
  if (cleaned.endsWith('+00')) {
    cleaned = '${cleaned.substring(0, cleaned.length - 3)}Z';
  } else if (cleaned.contains('+') &&
      !cleaned.substring(cleaned.indexOf('+')).contains(':')) {
    final plusIndex = cleaned.lastIndexOf('+');
    final offset = cleaned.substring(plusIndex + 1);
    if (offset.length == 2) {
      cleaned = '${cleaned.substring(0, plusIndex)}+$offset:00';
    } else if (offset.length == 4) {
      cleaned =
          '${cleaned.substring(0, plusIndex)}+${offset.substring(0, 2)}:${offset.substring(2)}';
    }
  } else if (cleaned.contains('-') &&
      cleaned.lastIndexOf('-') > cleaned.lastIndexOf(':') &&
      !cleaned.substring(cleaned.lastIndexOf('-')).contains(':')) {
    final minusIndex = cleaned.lastIndexOf('-');
    final offset = cleaned.substring(minusIndex + 1);
    if (offset.length == 2) {
      cleaned = '${cleaned.substring(0, minusIndex)}-$offset:00';
    } else if (offset.length == 4) {
      cleaned =
          '${cleaned.substring(0, minusIndex)}-${offset.substring(0, 2)}:${offset.substring(2)}';
    }
  }
  cleaned = cleaned.replaceAll(' ', 'T');
  return DateTime.tryParse(cleaned) ?? DateTime.tryParse(str);
}

/// Notification model (matches backend response)
class NotificationItem {
  final String id;
  final String title;
  final String message;
  final String type;
  final String? referenceId;
  final String? referenceType;
  final String? actionUrl;
  final String? category;
  final Map<String, dynamic>? metadata;
  final DateTime createdAt;
  final bool isRead;

  NotificationItem({
    required this.id,
    required this.title,
    required this.message,
    required this.type,
    this.referenceId,
    this.referenceType,
    this.actionUrl,
    this.category,
    this.metadata,
    required this.createdAt,
    required this.isRead,
  });

  factory NotificationItem.fromJson(Map<String, dynamic> json) {
    final meta = json['metadata'];
    return NotificationItem(
      id: (json['id'] ?? '').toString(),
      title: json['title'] as String? ?? '',
      message: json['message'] as String? ?? json['body'] as String? ?? '',
      type: json['type'] as String? ?? 'general',
      referenceId: json['reference_id']?.toString(),
      referenceType: json['reference_type']?.toString(),
      actionUrl: json['action_url']?.toString(),
      category: json['category']?.toString(),
      metadata: meta is Map ? Map<String, dynamic>.from(meta) : null,
      createdAt: _parseDateTime(json['created_at']),
      isRead: json['is_read'] as bool? ?? false,
    );
  }
}

/// Live class model (matches backend response)
class LiveClass {
  final String id;
  final String title;
  final String? teacherName;
  final DateTime scheduledAt;
  final String? joinUrl;
  final String status; // live, scheduled, ended
  final Map<String, dynamic>? subject;

  LiveClass({
    required this.id,
    required this.title,
    this.teacherName,
    required this.scheduledAt,
    this.joinUrl,
    required this.status,
    this.subject,
  });

  factory LiveClass.fromJson(Map<String, dynamic> json) {
    final profile = json['profiles'] as Map<String, dynamic>? ?? {};
    return LiveClass(
      id: json['id'] as String,
      title: json['title'] as String? ?? 'Unknown',
      teacherName: profile['full_name'] as String?,
      scheduledAt: _parseDateTime(json['scheduled_at']),
      joinUrl: json['join_url'] as String?,
      status: json['status'] as String,
      subject: json['subjects'] as Map<String, dynamic>?,
    );
  }
}

/// Leaderboard entry model (matches backend response)
class LeaderboardEntry {
  final int rank;
  final String studentId;
  final String studentName;
  final String? avatarUrl;
  final int xpPoints;
  final int learningStreak;

  LeaderboardEntry({
    required this.rank,
    required this.studentId,
    required this.studentName,
    this.avatarUrl,
    required this.xpPoints,
    required this.learningStreak,
  });

  factory LeaderboardEntry.fromJson(Map<String, dynamic> json, int index) {
    return LeaderboardEntry(
      rank: index + 1,
      studentId: json['id']?.toString() ?? '',
      studentName: json['full_name']?.toString() ?? 'Student',
      avatarUrl: json['avatar_url']?.toString(),
      xpPoints: json['xp_points'] as int? ?? 0,
      learningStreak: json['learning_streak'] as int? ?? 0,
    );
  }
}

/// Exam model (matches backend response)
class ExamItem {
  final String id;
  final String title;
  final String? description;
  final String examDate;
  final String? startTime;
  final String? endTime;
  final String status; // upcoming, ongoing, completed
  final Map<String, dynamic>? subject;

  ExamItem({
    required this.id,
    required this.title,
    this.description,
    required this.examDate,
    this.startTime,
    this.endTime,
    required this.status,
    this.subject,
  });

  factory ExamItem.fromJson(Map<String, dynamic> json) {
    return ExamItem(
      id: json['id'] as String,
      title: json['title'] as String,
      description: json['description'] as String?,
      examDate: json['exam_date'] as String,
      startTime: json['start_time'] as String?,
      endTime: json['end_time'] as String?,
      status: json['status'] as String,
      subject: json['subjects'] as Map<String, dynamic>?,
    );
  }
}

// ============================================================================
// ATTENDANCE PROVIDER
// ============================================================================

class AttendanceState {
  final bool isLoading;
  final bool isSubmitting;
  final String? error;
  final Map<String, dynamic> profile;
  final Map<String, dynamic> settings;
  final Map<String, dynamic> today;
  final List<AttendanceRecord> records;
  final Map<String, dynamic> summary;
  final List<Map<String, dynamic>> subjectWise;
  final List<Map<String, dynamic>> availableSubjects;
  final List<Map<String, dynamic>> monthly;
  final List<Map<String, dynamic>> dayOfWeek;
  final List<Map<String, dynamic>> calendarDays;
  final int calendarMonth;
  final int calendarYear;
  final Map<String, dynamic> pagination;
  final List<Map<String, dynamic>> correctionRequests;
  final List<Map<String, dynamic>> recentLeaves;

  // Active Query Filters
  final String statusFilter;
  final String? subjectIdFilter;
  final String searchQuery;
  final DateTime? startDate;
  final DateTime? endDate;
  final int page;
  final int pageSize;

  AttendanceState({
    this.isLoading = false,
    this.isSubmitting = false,
    this.error,
    this.profile = const {},
    this.settings = const {},
    this.today = const {},
    this.records = const [],
    this.summary = const {},
    this.subjectWise = const [],
    this.availableSubjects = const [],
    this.monthly = const [],
    this.dayOfWeek = const [],
    this.calendarDays = const [],
    int? calendarMonth,
    int? calendarYear,
    this.pagination = const {},
    this.correctionRequests = const [],
    this.recentLeaves = const [],
    this.statusFilter = 'ALL',
    this.subjectIdFilter,
    this.searchQuery = '',
    this.startDate,
    this.endDate,
    this.page = 1,
    this.pageSize = 15,
  })  : calendarMonth = calendarMonth ?? DateTime.now().month,
        calendarYear = calendarYear ?? DateTime.now().year;

  AttendanceState copyWith({
    bool? isLoading,
    bool? isSubmitting,
    String? error,
    Map<String, dynamic>? profile,
    Map<String, dynamic>? settings,
    Map<String, dynamic>? today,
    List<AttendanceRecord>? records,
    Map<String, dynamic>? summary,
    List<Map<String, dynamic>>? subjectWise,
    List<Map<String, dynamic>>? availableSubjects,
    List<Map<String, dynamic>>? monthly,
    List<Map<String, dynamic>>? dayOfWeek,
    List<Map<String, dynamic>>? calendarDays,
    int? calendarMonth,
    int? calendarYear,
    Map<String, dynamic>? pagination,
    List<Map<String, dynamic>>? correctionRequests,
    List<Map<String, dynamic>>? recentLeaves,
    String? statusFilter,
    String? subjectIdFilter,
    bool clearSubjectFilter = false,
    String? searchQuery,
    DateTime? startDate,
    DateTime? endDate,
    bool clearDateRange = false,
    int? page,
    int? pageSize,
  }) {
    return AttendanceState(
      isLoading: isLoading ?? this.isLoading,
      isSubmitting: isSubmitting ?? this.isSubmitting,
      error: error,
      profile: profile ?? this.profile,
      settings: settings ?? this.settings,
      today: today ?? this.today,
      records: records ?? this.records,
      summary: summary ?? this.summary,
      subjectWise: subjectWise ?? this.subjectWise,
      availableSubjects: availableSubjects ?? this.availableSubjects,
      monthly: monthly ?? this.monthly,
      dayOfWeek: dayOfWeek ?? this.dayOfWeek,
      calendarDays: calendarDays ?? this.calendarDays,
      calendarMonth: calendarMonth ?? this.calendarMonth,
      calendarYear: calendarYear ?? this.calendarYear,
      pagination: pagination ?? this.pagination,
      correctionRequests: correctionRequests ?? this.correctionRequests,
      recentLeaves: recentLeaves ?? this.recentLeaves,
      statusFilter: statusFilter ?? this.statusFilter,
      subjectIdFilter: clearSubjectFilter
          ? null
          : (subjectIdFilter ?? this.subjectIdFilter),
      searchQuery: searchQuery ?? this.searchQuery,
      startDate: clearDateRange ? null : (startDate ?? this.startDate),
      endDate: clearDateRange ? null : (endDate ?? this.endDate),
      page: page ?? this.page,
      pageSize: pageSize ?? this.pageSize,
    );
  }
}

class AttendanceNotifier extends StateNotifier<AttendanceState> {
  final ApiService _apiService;

  AttendanceNotifier(this._apiService) : super(AttendanceState());

  String _fmtDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> fetchAttendance({
    int? month,
    int? year,
    String? statusFilter,
    String? subjectId,
    bool clearSubject = false,
    String? search,
    DateTime? startDate,
    DateTime? endDate,
    bool clearDates = false,
    int? page,
    int? pageSize,
  }) async {
    final targetMonth = month ?? state.calendarMonth;
    final targetYear = year ?? state.calendarYear;
    final targetStatus = statusFilter ?? state.statusFilter;
    final targetSubject =
        clearSubject ? null : (subjectId ?? state.subjectIdFilter);
    final targetSearch = search ?? state.searchQuery;
    final targetStart = clearDates ? null : (startDate ?? state.startDate);
    final targetEnd = clearDates ? null : (endDate ?? state.endDate);
    final targetPage = page ?? state.page;
    final targetSize = pageSize ?? state.pageSize;

    if (state.records.isEmpty && state.summary.isEmpty) {
      state = state.copyWith(isLoading: true, error: null);
    }

    try {
      final qp = <String>[
        'month=$targetMonth',
        'year=$targetYear',
        'status_filter=${Uri.encodeQueryComponent(targetStatus)}',
        'page=$targetPage',
        'page_size=$targetSize',
      ];
      if (targetSubject != null && targetSubject.isNotEmpty) {
        qp.add('subject_id=${Uri.encodeQueryComponent(targetSubject)}');
      }
      if (targetSearch.trim().isNotEmpty) {
        qp.add('search=${Uri.encodeQueryComponent(targetSearch.trim())}');
      }
      if (targetStart != null) {
        qp.add('start_date=${_fmtDate(targetStart)}');
      }
      if (targetEnd != null) {
        qp.add('end_date=${_fmtDate(targetEnd)}');
      }

      final response =
          await _apiService.get('/student/attendance?${qp.join('&')}');
      final data = response.containsKey('data') && response['data'] is Map
          ? Map<String, dynamic>.from(response['data'])
          : Map<String, dynamic>.from(response);

      final rawRecords = data['records'] as List? ?? [];
      final recordsList = rawRecords
          .map((r) => AttendanceRecord.fromJson(Map<String, dynamic>.from(r)))
          .toList();

      List<Map<String, dynamic>> mapList(dynamic raw) =>
          (raw as List? ?? []).map((e) => Map<String, dynamic>.from(e)).toList();

      final calObj = data['calendar'] as Map<String, dynamic>? ?? {};

      state = state.copyWith(
        isLoading: false,
        profile: Map<String, dynamic>.from(data['profile'] ?? {}),
        settings: Map<String, dynamic>.from(data['settings'] ?? {}),
        today: Map<String, dynamic>.from(data['today'] ?? {}),
        records: recordsList,
        summary: Map<String, dynamic>.from(data['summary'] ?? {}),
        subjectWise: mapList(data['subject_wise']),
        availableSubjects: mapList(data['available_subjects']),
        monthly: mapList(data['monthly']),
        dayOfWeek: mapList(data['day_of_week']),
        calendarDays: mapList(calObj['days']),
        calendarMonth: (calObj['month'] as num?)?.toInt() ?? targetMonth,
        calendarYear: (calObj['year'] as num?)?.toInt() ?? targetYear,
        pagination: Map<String, dynamic>.from(data['pagination'] ?? {}),
        correctionRequests: mapList(data['correction_requests']),
        recentLeaves: mapList(data['recent_leaves']),
        statusFilter: targetStatus,
        subjectIdFilter: targetSubject,
        clearSubjectFilter: targetSubject == null,
        searchQuery: targetSearch,
        startDate: targetStart,
        endDate: targetEnd,
        clearDateRange: targetStart == null && targetEnd == null,
        page: targetPage,
        pageSize: targetSize,
      );
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        error: e.toString(),
      );
    }
  }

  Future<Map<String, dynamic>> submitCorrectionRequest({
    required DateTime attendanceDate,
    String scope = 'DAILY',
    int? periodNumber,
    String? subjectId,
    required String requestedStatus,
    required String reason,
  }) async {
    state = state.copyWith(isSubmitting: true, error: null);
    try {
      final res = await _apiService.post(
        '/student/attendance/correction-requests',
        {
          'attendance_date': _fmtDate(attendanceDate),
          'scope': scope,
          if (periodNumber != null) 'period_number': periodNumber,
          if (subjectId != null && subjectId.isNotEmpty) 'subject_id': subjectId,
          'requested_status': requestedStatus,
          'reason': reason,
        },
      );
      state = state.copyWith(isSubmitting: false);
      await fetchAttendance();
      return Map<String, dynamic>.from(res);
    } catch (e) {
      state = state.copyWith(isSubmitting: false);
      rethrow;
    }
  }
}

final attendanceProvider =
    StateNotifierProvider<AttendanceNotifier, AttendanceState>((ref) {
  return AttendanceNotifier(ref.watch(apiServiceProvider));
});

// LeaveState, LeaveNotifier and leaveProvider are now in:
//   lib/core/providers/leave_provider.dart
// (exported at the top of this file via the re-export line)

// ============================================================================
// LIBRARY PROVIDER
// ============================================================================

class LibraryState {
  final bool isLoading;
  final String? error;
  final List<LibraryBorrow> borrows;
  final List<LibraryBook> books;
  final List<LibraryBookRequest> requests;
  final List<LibraryBook> recommendations;
  final int totalBorrows;
  final int activeBorrows;
  final int overdueBooks;
  final String searchQuery;

  LibraryState({
    this.isLoading = false,
    this.error,
    this.borrows = const [],
    this.books = const [],
    this.requests = const [],
    this.recommendations = const [],
    this.totalBorrows = 0,
    this.activeBorrows = 0,
    this.overdueBooks = 0,
    this.searchQuery = '',
  });

  LibraryState copyWith({
    bool? isLoading,
    String? error,
    List<LibraryBorrow>? borrows,
    List<LibraryBook>? books,
    List<LibraryBookRequest>? requests,
    List<LibraryBook>? recommendations,
    int? totalBorrows,
    int? activeBorrows,
    int? overdueBooks,
    String? searchQuery,
  }) {
    return LibraryState(
      isLoading: isLoading ?? this.isLoading,
      error: error,
      borrows: borrows ?? this.borrows,
      books: books ?? this.books,
      requests: requests ?? this.requests,
      recommendations: recommendations ?? this.recommendations,
      totalBorrows: totalBorrows ?? this.totalBorrows,
      activeBorrows: activeBorrows ?? this.activeBorrows,
      overdueBooks: overdueBooks ?? this.overdueBooks,
      searchQuery: searchQuery ?? this.searchQuery,
    );
  }
}

class LibraryNotifier extends StateNotifier<LibraryState> {
  final ApiService _apiService;

  LibraryNotifier(this._apiService) : super(LibraryState());

  Future<void> fetchLibraryData() async {
    state = state.copyWith(isLoading: true, error: null);
    try {
      final response =
          await _apiService.get('/student/library', useCache: false);
      final data = response.containsKey('data') ? response['data'] : response;

      final List<dynamic> borrowsData = data['borrows'] as List? ?? [];
      final List<dynamic> requestsData = data['requests'] as List? ?? [];
      final List<dynamic> booksData = data['books'] as List? ?? [];

      final borrowsList = borrowsData
          .map((b) => LibraryBorrow.fromJson(b as Map<String, dynamic>))
          .toList();

      final requestsList = requestsData
          .map((r) => LibraryBookRequest.fromJson(r as Map<String, dynamic>))
          .toList();

      List<LibraryBook> booksList = booksData
          .map((b) => LibraryBook.fromJson(b as Map<String, dynamic>))
          .toList();

      // Re-run search if searchQuery is active
      if (state.searchQuery.isNotEmpty) {
        try {
          final searchResponse = await _apiService.get('/student/library/books',
              query: {'search': state.searchQuery}, useCache: false);
          final searchData = searchResponse.containsKey('data')
              ? searchResponse['data']
              : searchResponse;
          booksList = (searchData as List? ?? [])
              .map((b) => LibraryBook.fromJson(b as Map<String, dynamic>))
              .toList();
        } catch (_) {
          // Fallback to default books list if search fails
        }
      }

      final active = borrowsList.where((b) => b.status == 'borrowed').length;
      final overdue = borrowsList
          .where((b) =>
              b.dueDate != null &&
              b.dueDate!.isBefore(DateTime.now()) &&
              !b.isReturned)
          .length;

      state = state.copyWith(
        isLoading: false,
        borrows: borrowsList,
        requests: requestsList,
        books: booksList,
        totalBorrows: borrowsList.length,
        activeBorrows: active,
        overdueBooks: overdue,
      );

      // Asynchronously fetch AI recommendations to avoid blocking dashboard load
      fetchRecommendations();
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  Future<void> fetchRecommendations() async {
    try {
      final response = await _apiService.get('/student/library/recommendations',
          useCache: false);
      final data = response.containsKey('data') ? response['data'] : response;
      final list = (data as List? ?? [])
          .map((b) => LibraryBook.fromJson(b as Map<String, dynamic>))
          .toList();
      state = state.copyWith(recommendations: list);
    } catch (_) {}
  }

  Future<void> searchBooks(String query) async {
    state = state.copyWith(searchQuery: query, isLoading: true, error: null);
    try {
      final response = await _apiService.get('/student/library/books',
          query: {'search': query}, useCache: false);
      final data = response.containsKey('data') ? response['data'] : response;
      final list = (data as List? ?? [])
          .map((b) => LibraryBook.fromJson(b as Map<String, dynamic>))
          .toList();
      state = state.copyWith(isLoading: false, books: list);
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  Future<bool> borrowBook(String bookId) async {
    try {
      final res = await _apiService
          .post('/student/library/borrow', {'book_id': bookId});
      await fetchLibraryData();
      return res['success'] == true;
    } catch (e) {
      state = state.copyWith(error: e.toString());
      return false;
    }
  }

  Future<bool> renewBook(String borrowId) async {
    try {
      final res = await _apiService
          .post('/student/library/borrows/$borrowId/renew', {});
      await fetchLibraryData();
      return res['success'] == true;
    } catch (e) {
      state = state.copyWith(error: e.toString());
      return false;
    }
  }

  Future<bool> returnBook(String borrowId) async {
    try {
      final res = await _apiService
          .post('/student/library/borrows/$borrowId/return', {});
      await fetchLibraryData();
      return res['success'] == true;
    } catch (e) {
      state = state.copyWith(error: e.toString());
      return false;
    }
  }

  Future<bool> submitBookRequest(
      String title, String author, String isbn, String reason) async {
    try {
      final res = await _apiService.post('/student/library/requests', {
        'title': title,
        'author': author,
        'isbn': isbn,
        'reason': reason,
      });
      await fetchLibraryData();
      return res['success'] == true;
    } catch (e) {
      state = state.copyWith(error: e.toString());
      return false;
    }
  }

  Future<bool> cancelBorrowRequest(String borrowId) async {
    try {
      final res = await _apiService
          .post('/student/library/borrows/$borrowId/cancel', {});
      await fetchLibraryData();
      return res['success'] == true;
    } catch (e) {
      state = state.copyWith(error: e.toString());
      return false;
    }
  }

  Future<bool> cancelBookRequest(String requestId) async {
    try {
      final res = await _apiService
          .post('/student/library/requests/$requestId/cancel', {});
      await fetchLibraryData();
      return res['success'] == true;
    } catch (e) {
      state = state.copyWith(error: e.toString());
      return false;
    }
  }
}

final libraryProvider =
    StateNotifierProvider<LibraryNotifier, LibraryState>((ref) {
  return LibraryNotifier(ref.watch(apiServiceProvider));
});

// ============================================================================
// COURSES PROVIDER
// ============================================================================

class CoursesState {
  final bool isLoading;
  final String? error;
  final List<Course> courses;
  final int totalCredits;
  final double averageProgress;

  CoursesState({
    this.isLoading = false,
    this.error,
    this.courses = const [],
    this.totalCredits = 0,
    this.averageProgress = 0.0,
  });

  CoursesState copyWith({
    bool? isLoading,
    String? error,
    List<Course>? courses,
    int? totalCredits,
    double? averageProgress,
  }) {
    return CoursesState(
      isLoading: isLoading ?? this.isLoading,
      error: error,
      courses: courses ?? this.courses,
      totalCredits: totalCredits ?? this.totalCredits,
      averageProgress: averageProgress ?? this.averageProgress,
    );
  }
}

class CoursesNotifier extends StateNotifier<CoursesState> {
  final ApiService _apiService;

  CoursesNotifier(this._apiService) : super(CoursesState());

  Future<void> fetchCourses() async {
    if (state.courses.isEmpty) {
      state = state.copyWith(isLoading: true, error: null);
    }
    try {
      final response = await _apiService.get('/student/courses');
      final data = response.containsKey('data') ? response['data'] : response;
      final coursesList =
          (data['courses'] ?? []).map((c) => Course.fromJson(c)).toList();
      state = state.copyWith(
        isLoading: false,
        courses: coursesList,
        totalCredits: data['total_credits'] as int? ?? 0,
        averageProgress: (data['average_progress'] as num?)?.toDouble() ?? 0.0,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }
}

final coursesProvider =
    StateNotifierProvider<CoursesNotifier, CoursesState>((ref) {
  return CoursesNotifier(ref.watch(apiServiceProvider));
});

// ============================================================================
// ============================================================================
// NOTIFICATIONS PROVIDER
// ============================================================================

class NotificationsState {
  final bool isLoading;
  final String? error;
  final List<NotificationItem> notifications;
  final int unreadCount;

  NotificationsState({
    this.isLoading = false,
    this.error,
    this.notifications = const [],
    this.unreadCount = 0,
  });

  NotificationsState copyWith({
    bool? isLoading,
    String? error,
    List<NotificationItem>? notifications,
    int? unreadCount,
  }) {
    return NotificationsState(
      isLoading: isLoading ?? this.isLoading,
      error: error,
      notifications: notifications ?? this.notifications,
      unreadCount: unreadCount ?? this.unreadCount,
    );
  }
}

class NotificationsNotifier extends StateNotifier<NotificationsState> {
  final ApiService _apiService;

  NotificationsNotifier(this._apiService) : super(NotificationsState());

  /// Always fetch fresh data (no isEmpty guard) so badge stays current.
  Future<void> fetchNotifications({bool useCache = true}) async {
    if (state.notifications.isEmpty) {
      state = state.copyWith(isLoading: true, error: null);
    }
    try {
      final response =
          await _apiService.get('/student/notifications', useCache: useCache);
      final data = response.containsKey('data') ? response['data'] : response;
      final rawList = (data['notifications'] as List? ?? []);
      final notificationsList = rawList
          .map((n) => NotificationItem.fromJson(n as Map<String, dynamic>))
          .toList();
      final unread = notificationsList.where((n) => !n.isRead).length;
      state = state.copyWith(
        isLoading: false,
        notifications: notificationsList,
        unreadCount: unread,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  /// Apply an incoming WebSocket `notification.created` / `notification.updated` event without DB polling.
  void applyRealtimeEvent(Map<String, dynamic> event) {
    final evType = (event['type'] ?? '').toString().toLowerCase();
    final rawPayload = event['payload'];
    final data = rawPayload is Map
        ? Map<String, dynamic>.from(rawPayload)
        : Map<String, dynamic>.from(event);

    if (evType == 'notification.updated') {
      final nid = (data['id'] ?? '').toString();
      if (nid.isEmpty) return;
      final markRead = data['is_read'] == true;
      final updated = state.notifications.map((n) {
        if (n.id == nid) {
          return NotificationItem(
            id: n.id,
            title: n.title,
            message: n.message,
            type: n.type,
            referenceId: n.referenceId,
            referenceType: n.referenceType,
            actionUrl: n.actionUrl,
            category: n.category,
            metadata: n.metadata,
            createdAt: n.createdAt,
            isRead: markRead ? true : n.isRead,
          );
        }
        return n;
      }).toList();
      state = state.copyWith(
        notifications: updated,
        unreadCount: updated.where((n) => !n.isRead).length,
      );
      return;
    }

    final title = (data['title'] ?? '').toString().trim();
    if (title.isEmpty) {
      forceRefresh();
      return;
    }
    final nid = (data['id'] ?? '').toString().trim();
    if (nid.isNotEmpty && state.notifications.any((n) => n.id == nid)) {
      return;
    }
    final item = NotificationItem.fromJson(data);
    final updated = [item, ...state.notifications];
    state = state.copyWith(
      notifications: updated,
      unreadCount: updated.where((n) => !n.isRead).length,
    );
  }

  /// Force-refresh ignoring cache (fallback sync).
  Future<void> forceRefresh() async {
    try {
      final response =
          await _apiService.get('/student/notifications', useCache: false);
      final data = response.containsKey('data') ? response['data'] : response;
      final rawList = (data['notifications'] as List? ?? []);
      final notificationsList = rawList
          .map((n) => NotificationItem.fromJson(n as Map<String, dynamic>))
          .toList();
      final unread = notificationsList.where((n) => !n.isRead).length;
      state = state.copyWith(
        isLoading: false,
        notifications: notificationsList,
        unreadCount: unread,
      );
    } catch (_) {}
  }

  Future<void> markAsRead(String notificationId) async {
    try {
      await _apiService.put('/student/notifications/$notificationId/read', {});
      // Update local state immediately
      final updated = state.notifications.map((n) {
        if (n.id == notificationId) {
          return NotificationItem(
            id: n.id,
            title: n.title,
            message: n.message,
            type: n.type,
            referenceId: n.referenceId,
            referenceType: n.referenceType,
            actionUrl: n.actionUrl,
            category: n.category,
            metadata: n.metadata,
            createdAt: n.createdAt,
            isRead: true,
          );
        }
        return n;
      }).toList();
      state = state.copyWith(
        notifications: updated,
        unreadCount: updated.where((n) => !n.isRead).length,
      );
    } catch (e) {
      state = state.copyWith(error: e.toString());
    }
  }

  Future<void> markAllAsRead() async {
    try {
      await _apiService.patch('/student/notifications/read-all', {});
      final updated = state.notifications
          .map((n) => NotificationItem(
                id: n.id,
                title: n.title,
                message: n.message,
                type: n.type,
                referenceId: n.referenceId,
                referenceType: n.referenceType,
                actionUrl: n.actionUrl,
                category: n.category,
                metadata: n.metadata,
                createdAt: n.createdAt,
                isRead: true,
              ))
          .toList();
      state = state.copyWith(notifications: updated, unreadCount: 0);
    } catch (e) {
      state = state.copyWith(error: e.toString());
    }
  }

  Future<bool> deleteNotification(String notificationId) async {
    try {
      await _apiService.delete('/student/notifications/$notificationId');
      final updated =
          state.notifications.where((n) => n.id != notificationId).toList();
      state = state.copyWith(
        notifications: updated,
        unreadCount: updated.where((n) => !n.isRead).length,
      );
      return true;
    } catch (e) {
      state = state.copyWith(error: e.toString());
      return false;
    }
  }
}

final notificationsProvider =
    StateNotifierProvider<NotificationsNotifier, NotificationsState>((ref) {
  return NotificationsNotifier(ref.watch(apiServiceProvider));
});

// ============================================================================
// LIVE CLASSES PROVIDER
// ============================================================================

class LiveClassesState {
  final bool isLoading;
  final String? error;
  final List<LiveClass> classes;
  final int liveCount;
  final int upcomingCount;

  LiveClassesState({
    this.isLoading = false,
    this.error,
    this.classes = const [],
    this.liveCount = 0,
    this.upcomingCount = 0,
  });

  LiveClassesState copyWith({
    bool? isLoading,
    String? error,
    List<LiveClass>? classes,
    int? liveCount,
    int? upcomingCount,
  }) {
    return LiveClassesState(
      isLoading: isLoading ?? this.isLoading,
      error: error,
      classes: classes ?? this.classes,
      liveCount: liveCount ?? this.liveCount,
      upcomingCount: upcomingCount ?? this.upcomingCount,
    );
  }
}

class LiveClassesNotifier extends StateNotifier<LiveClassesState> {
  final ApiService _apiService;

  LiveClassesNotifier(this._apiService) : super(LiveClassesState());

  Future<void> fetchLiveClasses() async {
    if (state.classes.isEmpty) {
      state = state.copyWith(isLoading: true, error: null);
    }
    try {
      final response = await _apiService.get('/student/live-classes');
      final data = response.containsKey('data') ? response['data'] : response;
      final classesList =
          (data['classes'] ?? []).map((c) => LiveClass.fromJson(c)).toList();
      state = state.copyWith(
        isLoading: false,
        classes: classesList,
        liveCount: data['live_count'] as int? ?? 0,
        upcomingCount: data['upcoming_count'] as int? ?? 0,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }
}

final liveClassesProvider =
    StateNotifierProvider<LiveClassesNotifier, LiveClassesState>((ref) {
  return LiveClassesNotifier(ref.watch(apiServiceProvider));
});

// ============================================================================
// LEADERBOARD PROVIDER
// ============================================================================

class LeaderboardState {
  final bool isLoading;
  final String? error;
  final List<LeaderboardEntry> entries;
  final int userRank;
  final double userCgpa;

  LeaderboardState({
    this.isLoading = false,
    this.error,
    this.entries = const [],
    this.userRank = 0,
    this.userCgpa = 0.0,
  });

  LeaderboardState copyWith({
    bool? isLoading,
    String? error,
    List<LeaderboardEntry>? entries,
    int? userRank,
    double? userCgpa,
  }) {
    return LeaderboardState(
      isLoading: isLoading ?? this.isLoading,
      error: error,
      entries: entries ?? this.entries,
      userRank: userRank ?? this.userRank,
      userCgpa: userCgpa ?? this.userCgpa,
    );
  }
}

class LeaderboardNotifier extends StateNotifier<LeaderboardState> {
  final ApiService _apiService;

  LeaderboardNotifier(this._apiService) : super(LeaderboardState());

  Future<void> fetchLeaderboard() async {
    if (state.entries.isEmpty) {
      state = state.copyWith(isLoading: true, error: null);
    }
    try {
      final response = await _apiService.get('/student/leaderboard');
      final data = response.containsKey('data') ? response['data'] : response;
      final rawEntries = data['entries'] ?? data['leaderboard'] ?? [];

      List<LeaderboardEntry> entriesList = [];
      for (int i = 0; i < (rawEntries as List).length; i++) {
        entriesList.add(LeaderboardEntry.fromJson(rawEntries[i], i));
      }

      state = state.copyWith(
        isLoading: false,
        entries: entriesList,
        userRank: data['user_rank'] as int? ?? 0,
        userCgpa: (data['user_cgpa'] as num?)?.toDouble() ?? 0.0,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }
}

final leaderboardProvider =
    StateNotifierProvider<LeaderboardNotifier, LeaderboardState>((ref) {
  return LeaderboardNotifier(ref.watch(apiServiceProvider));
});

// ============================================================================
// ONLINE EXAM PROVIDER
// ============================================================================

class OnlineExamState {
  final bool isLoading;
  final String? error;
  final List<ExamItem> exams;
  final int upcomingCount;
  final int ongoingCount;
  final int completedCount;

  OnlineExamState({
    this.isLoading = false,
    this.error,
    this.exams = const [],
    this.upcomingCount = 0,
    this.ongoingCount = 0,
    this.completedCount = 0,
  });

  OnlineExamState copyWith({
    bool? isLoading,
    String? error,
    List<ExamItem>? exams,
    int? upcomingCount,
    int? ongoingCount,
    int? completedCount,
  }) {
    return OnlineExamState(
      isLoading: isLoading ?? this.isLoading,
      error: error,
      exams: exams ?? this.exams,
      upcomingCount: upcomingCount ?? this.upcomingCount,
      ongoingCount: ongoingCount ?? this.ongoingCount,
      completedCount: completedCount ?? this.completedCount,
    );
  }
}

class OnlineExamNotifier extends StateNotifier<OnlineExamState> {
  final ApiService _apiService;

  OnlineExamNotifier(this._apiService) : super(OnlineExamState());

  Future<void> fetchExams() async {
    if (state.exams.isEmpty) {
      state = state.copyWith(isLoading: true, error: null);
    }
    try {
      final response = await _apiService.get('/student/exams');
      final data = response.containsKey('data') ? response['data'] : response;
      final examsList =
          (data['exams'] ?? []).map((e) => ExamItem.fromJson(e)).toList();
      final upcoming = examsList.where((e) => e.status == 'upcoming').length;
      final ongoing = examsList.where((e) => e.status == 'ongoing').length;
      final completed = examsList.where((e) => e.status == 'completed').length;
      state = state.copyWith(
        isLoading: false,
        exams: examsList,
        upcomingCount: upcoming,
        ongoingCount: ongoing,
        completedCount: completed,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }
}

final onlineExamProvider =
    StateNotifierProvider<OnlineExamNotifier, OnlineExamState>((ref) {
  return OnlineExamNotifier(ref.watch(apiServiceProvider));
});

// ============================================================================
// UNIFIED STUDENT RESULTS & ACADEMIC PERFORMANCE PORTAL PROVIDER
// ============================================================================

class StudentResultsPortalState {
  final bool isLoading;
  final String? error;
  final Map<String, dynamic> profile;
  final Map<String, dynamic> summary;
  final Map<String, dynamic> filters;
  final List<Map<String, dynamic>> subjectWise;
  final List<Map<String, dynamic>> termTrend;
  final List<Map<String, dynamic>> categoryBreakdown;
  final List<Map<String, dynamic>> gradeDistribution;
  final List<Map<String, dynamic>> items;
  final Map<String, dynamic> pagination;
  final List<Map<String, dynamic>> publishedResults;
  final List<Map<String, dynamic>> revaluations;
  final List<Map<String, dynamic>> remedial;

  // Active filters
  final String academicYear;
  final String termCode;
  final String sourceFilter;
  final String subjectName;
  final String searchQuery;
  final int page;
  final int pageSize;

  StudentResultsPortalState({
    this.isLoading = false,
    this.error,
    this.profile = const {},
    this.summary = const {},
    this.filters = const {},
    this.subjectWise = const [],
    this.termTrend = const [],
    this.categoryBreakdown = const [],
    this.gradeDistribution = const [],
    this.items = const [],
    this.pagination = const {},
    this.publishedResults = const [],
    this.revaluations = const [],
    this.remedial = const [],
    this.academicYear = 'ALL',
    this.termCode = 'ALL',
    this.sourceFilter = 'ALL',
    this.subjectName = '',
    this.searchQuery = '',
    this.page = 1,
    this.pageSize = 20,
  });

  StudentResultsPortalState copyWith({
    bool? isLoading,
    String? error,
    Map<String, dynamic>? profile,
    Map<String, dynamic>? summary,
    Map<String, dynamic>? filters,
    List<Map<String, dynamic>>? subjectWise,
    List<Map<String, dynamic>>? termTrend,
    List<Map<String, dynamic>>? categoryBreakdown,
    List<Map<String, dynamic>>? gradeDistribution,
    List<Map<String, dynamic>>? items,
    Map<String, dynamic>? pagination,
    List<Map<String, dynamic>>? publishedResults,
    List<Map<String, dynamic>>? revaluations,
    List<Map<String, dynamic>>? remedial,
    String? academicYear,
    String? termCode,
    String? sourceFilter,
    String? subjectName,
    String? searchQuery,
    int? page,
    int? pageSize,
  }) {
    return StudentResultsPortalState(
      isLoading: isLoading ?? this.isLoading,
      error: error,
      profile: profile ?? this.profile,
      summary: summary ?? this.summary,
      filters: filters ?? this.filters,
      subjectWise: subjectWise ?? this.subjectWise,
      termTrend: termTrend ?? this.termTrend,
      categoryBreakdown: categoryBreakdown ?? this.categoryBreakdown,
      gradeDistribution: gradeDistribution ?? this.gradeDistribution,
      items: items ?? this.items,
      pagination: pagination ?? this.pagination,
      publishedResults: publishedResults ?? this.publishedResults,
      revaluations: revaluations ?? this.revaluations,
      remedial: remedial ?? this.remedial,
      academicYear: academicYear ?? this.academicYear,
      termCode: termCode ?? this.termCode,
      sourceFilter: sourceFilter ?? this.sourceFilter,
      subjectName: subjectName ?? this.subjectName,
      searchQuery: searchQuery ?? this.searchQuery,
      page: page ?? this.page,
      pageSize: pageSize ?? this.pageSize,
    );
  }
}

class StudentResultsPortalNotifier
    extends StateNotifier<StudentResultsPortalState> {
  final ApiService _apiService;

  StudentResultsPortalNotifier(this._apiService)
      : super(StudentResultsPortalState());

  Future<void> fetchPortal({
    String? academicYear,
    String? termCode,
    String? sourceFilter,
    String? subjectName,
    String? search,
    int? page,
    int? pageSize,
  }) async {
    final fy = academicYear ?? state.academicYear;
    final tm = termCode ?? state.termCode;
    final src = sourceFilter ?? state.sourceFilter;
    final sub = subjectName ?? state.subjectName;
    final q = search ?? state.searchQuery;
    final pg = page ?? state.page;
    final ps = pageSize ?? state.pageSize;

    if (state.summary.isEmpty) {
      state = state.copyWith(isLoading: true, error: null);
    }

    try {
      final params = <String>[
        'academic_year=${Uri.encodeQueryComponent(fy)}',
        'term_code=${Uri.encodeQueryComponent(tm)}',
        'source_filter=${Uri.encodeQueryComponent(src)}',
        'subject_name=${Uri.encodeQueryComponent(sub)}',
        'search=${Uri.encodeQueryComponent(q)}',
        'page=$pg',
        'page_size=$ps',
      ];
      final res =
          await _apiService.get('/student/results/portal?${params.join('&')}');
      final data = res.containsKey('data') && res['data'] is Map
          ? Map<String, dynamic>.from(res['data'])
          : Map<String, dynamic>.from(res);

      List<Map<String, dynamic>> mapList(dynamic raw) =>
          (raw as List? ?? []).map((e) => Map<String, dynamic>.from(e)).toList();

      state = state.copyWith(
        isLoading: false,
        profile: Map<String, dynamic>.from(data['profile'] ?? {}),
        summary: Map<String, dynamic>.from(data['summary'] ?? {}),
        filters: Map<String, dynamic>.from(data['filters'] ?? {}),
        subjectWise: mapList(data['subject_wise']),
        termTrend: mapList(data['term_trend']),
        categoryBreakdown: mapList(data['category_breakdown']),
        gradeDistribution: mapList(data['grade_distribution']),
        items: mapList(data['items']),
        pagination: Map<String, dynamic>.from(data['pagination'] ?? {}),
        publishedResults: mapList(data['published_results']),
        revaluations: mapList(data['revaluations']),
        remedial: mapList(data['remedial']),
        academicYear: fy,
        termCode: tm,
        sourceFilter: src,
        subjectName: sub,
        searchQuery: q,
        page: pg,
        pageSize: ps,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }
}

final studentResultsPortalProvider = StateNotifierProvider<
    StudentResultsPortalNotifier, StudentResultsPortalState>((ref) {
  return StudentResultsPortalNotifier(ref.watch(apiServiceProvider));
});
