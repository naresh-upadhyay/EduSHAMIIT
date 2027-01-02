import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import '../models/calendar_models.dart';
import '../../../utils/date_formatter.dart';

class CalendarState {
  final bool isLoading;
  final String? error;
  final CalendarViewMode viewMode;
  final DateTime selectedDate;
  final List<CalendarModel> calendars;
  final List<ScheduleModel> rawSchedules;
  final List<ScheduleModel> schedules;
  final List<CalendarResourceModel> resources;
  final CalendarSummaryModel summary;
  final String searchQuery;
  final String selectedCategory;
  final String selectedStatus;
  final String selectedPriority;
  final String? activeCalendarId;
  final Set<String> activeFilterPills;
  final bool onlyAssignedToMe;
  final bool isRightPanelOpen;
  final List<Map<String, dynamic>> scheduleCategories;

  CalendarState({
    this.isLoading = false,
    this.error,
    this.viewMode = CalendarViewMode.week,
    required this.selectedDate,
    this.calendars = const [],
    this.rawSchedules = const [],
    this.schedules = const [],
    this.resources = const [],
    required this.summary,
    this.searchQuery = '',
    this.selectedCategory = 'All',
    this.selectedStatus = 'All',
    this.selectedPriority = 'All',
    this.activeCalendarId,
    this.activeFilterPills = const {'my_schedule', 'assigned_to_me', 'team_schedule', 'department', 'public_holidays'},
    this.onlyAssignedToMe = false,
    this.isRightPanelOpen = true,
    this.scheduleCategories = const [],
  });

  CalendarState copyWith({
    bool? isLoading,
    String? error,
    CalendarViewMode? viewMode,
    DateTime? selectedDate,
    List<CalendarModel>? calendars,
    List<ScheduleModel>? rawSchedules,
    List<ScheduleModel>? schedules,
    List<CalendarResourceModel>? resources,
    CalendarSummaryModel? summary,
    String? searchQuery,
    String? selectedCategory,
    String? selectedStatus,
    String? selectedPriority,
    String? activeCalendarId,
    bool clearActiveCalendarId = false,
    Set<String>? activeFilterPills,
    bool? onlyAssignedToMe,
    bool? isRightPanelOpen,
    List<Map<String, dynamic>>? scheduleCategories,
  }) {
    return CalendarState(
      isLoading: isLoading ?? this.isLoading,
      error: error,
      viewMode: viewMode ?? this.viewMode,
      selectedDate: selectedDate ?? this.selectedDate,
      calendars: calendars ?? this.calendars,
      rawSchedules: rawSchedules ?? this.rawSchedules,
      schedules: schedules ?? this.schedules,
      resources: resources ?? this.resources,
      summary: summary ?? this.summary,
      searchQuery: searchQuery ?? this.searchQuery,
      selectedCategory: selectedCategory ?? this.selectedCategory,
      selectedStatus: selectedStatus ?? this.selectedStatus,
      selectedPriority: selectedPriority ?? this.selectedPriority,
      activeCalendarId: clearActiveCalendarId ? null : (activeCalendarId ?? this.activeCalendarId),
      activeFilterPills: activeFilterPills ?? this.activeFilterPills,
      onlyAssignedToMe: onlyAssignedToMe ?? this.onlyAssignedToMe,
      isRightPanelOpen: isRightPanelOpen ?? this.isRightPanelOpen,
      scheduleCategories: scheduleCategories ?? this.scheduleCategories,
    );
  }


  /// Formatted date range label for the header (e.g., '26 May – 1 Jun 2025')
  String get formattedDateRange {
    switch (viewMode) {
      case CalendarViewMode.day:
        return DateFormatter.formatWallDate(selectedDate);
      case CalendarViewMode.threeDay:
        final end3 = selectedDate.add(const Duration(days: 2));
        if (selectedDate.month == end3.month) {
          return '${selectedDate.day} – ${end3.day} ${DateFormat('MMMM yyyy').format(selectedDate)}';
        }
        return '${DateFormatter.formatWallShortDate(selectedDate)} – ${DateFormatter.formatWallDate(end3)}';
      case CalendarViewMode.week:
        final monday = selectedDate.subtract(Duration(days: selectedDate.weekday - 1));
        final sunday = monday.add(const Duration(days: 6));
        if (monday.month == sunday.month) {
          return '${monday.day} – ${sunday.day} ${DateFormat('MMMM yyyy').format(monday)}';
        } else if (monday.year == sunday.year) {
          return '${DateFormatter.formatWallShortDate(monday)} – ${DateFormatter.formatWallDate(sunday)}';
        }
        return '${DateFormatter.formatWallDate(monday)} – ${DateFormatter.formatWallDate(sunday)}';
      case CalendarViewMode.month:
        return DateFormat('MMMM yyyy').format(selectedDate);
      case CalendarViewMode.year:
        return DateFormat('yyyy').format(selectedDate);
      case CalendarViewMode.agenda:
      case CalendarViewMode.timeline:
        final startW = selectedDate.subtract(Duration(days: selectedDate.weekday - 1));
        final endW = startW.add(const Duration(days: 6));
        return '${DateFormatter.formatWallShortDate(startW)} – ${DateFormatter.formatWallDate(endW)}';
    }
  }
}

class CalendarNotifier extends StateNotifier<CalendarState> {
  CalendarNotifier()
      : super(
          CalendarState(
            selectedDate: DateFormatter.wallNowInConfig(),
            summary: CalendarSummaryModel(),
          ),
        ) {
    loadAll();
  }

  final ApiService _api = ApiService();
  List<ScheduleModel> _rawSchedules = [];
  Future<void>? _loadAllInFlight;

  /// Build current view range & filter query params for /schedules and /calendar/bootstrap
  Map<String, dynamic> _buildScheduleQueryParams() {
    DateTime start;
    DateTime end;

    switch (state.viewMode) {
      case CalendarViewMode.day:
        start = DateTime(state.selectedDate.year, state.selectedDate.month, state.selectedDate.day, 0, 0, 0);
        end = DateTime(state.selectedDate.year, state.selectedDate.month, state.selectedDate.day, 23, 59, 59);
        break;
      case CalendarViewMode.threeDay:
        start = DateTime(state.selectedDate.year, state.selectedDate.month, state.selectedDate.day, 0, 0, 0);
        end = start.add(const Duration(days: 3, microseconds: -1));
        break;
      case CalendarViewMode.week:
      case CalendarViewMode.timeline:
      case CalendarViewMode.agenda:
        final monday = state.selectedDate.subtract(Duration(days: state.selectedDate.weekday - 1));
        start = DateTime(monday.year, monday.month, monday.day, 0, 0, 0);
        end = start.add(const Duration(days: 7, microseconds: -1));
        break;
      case CalendarViewMode.month:
        start = DateTime(state.selectedDate.year, state.selectedDate.month, 1, 0, 0, 0)
            .subtract(const Duration(days: 7));
        end = DateTime(state.selectedDate.year, state.selectedDate.month + 1, 0, 23, 59, 59)
            .add(const Duration(days: 7));
        break;
      case CalendarViewMode.year:
        start = DateTime(state.selectedDate.year, 1, 1, 0, 0, 0);
        end = DateTime(state.selectedDate.year, 12, 31, 23, 59, 59);
        break;
    }

    final startUtc = DateTime.utc(
      start.year, start.month, start.day, start.hour, start.minute, start.second,
    ).subtract(DateFormatter.timezoneOffset);
    final endUtc = DateTime.utc(
      end.year, end.month, end.day, end.hour, end.minute, end.second,
    ).subtract(DateFormatter.timezoneOffset);

    final queryParams = <String, dynamic>{
      'start_date': startUtc.toIso8601String(),
      'end_date': endUtc.toIso8601String(),
      'limit': 500,
    };
    if (state.activeCalendarId != null &&
        state.activeCalendarId!.isNotEmpty &&
        state.activeCalendarId != 'all' &&
        state.activeCalendarId != 'All Calendars') {
      queryParams['calendar_id'] = state.activeCalendarId;
    }
    if (state.onlyAssignedToMe) queryParams['assigned_to_me'] = 'true';
    return queryParams;
  }

  /// Initial full sync using 1-call /calendar/bootstrap (with 5-call fallback)
  Future<void> loadAll({bool force = false}) {
    if (!force && _loadAllInFlight != null) {
      return _loadAllInFlight!;
    }
    final fut = _loadAllInternal();
    _loadAllInFlight = fut.whenComplete(() {
      if (identical(_loadAllInFlight, fut)) {
        _loadAllInFlight = null;
      }
    });
    return _loadAllInFlight!;
  }

  Future<void> _loadAllInternal() async {
    _api.clearCache();
    _rawSchedules = [];
    state = state.copyWith(isLoading: true, error: null, rawSchedules: [], schedules: []);
    bool bootstrapped = false;
    try {
      final res = await _api.get('/calendar/bootstrap', query: _buildScheduleQueryParams(), useCache: false);
      if (res['success'] == true && res['data'] is Map) {
        final data = Map<String, dynamic>.from(res['data'] as Map);
        final cals = (data['calendars'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map((c) => CalendarModel.fromJson(c))
            .toList();
        final allCalIds = cals.map((c) => c.id).toSet();
        final newActivePills = Set<String>.from(state.activeFilterPills)..addAll(allCalIds);
        final cats = (data['categories'] as List? ?? []).whereType<Map<String, dynamic>>().toList();
        final scheds = (data['schedules'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map((s) => ScheduleModel.fromJson(s))
            .toList();
        final sum = data['summary'] is Map<String, dynamic>
            ? CalendarSummaryModel.fromJson(data['summary'] as Map<String, dynamic>)
            : CalendarSummaryModel();
        final resources = (data['resources'] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map((r) => CalendarResourceModel.fromJson(r))
            .toList();

        _rawSchedules = scheds;
        state = state.copyWith(
          calendars: cals,
          activeFilterPills: newActivePills,
          scheduleCategories: cats,
          rawSchedules: scheds,
          schedules: _filterSchedules(_rawSchedules),
          summary: sum,
          resources: resources,
        );
        bootstrapped = true;
      }
    } catch (_) {}

    if (!bootstrapped) {
      await fetchCalendars();
      await Future.wait([
        fetchScheduleCategories(),
        fetchSchedules(),
        fetchSummary(),
        fetchResources(),
      ]);
    }
    state = state.copyWith(isLoading: false);
  }

  /// Apply local filters over raw schedules for 0ms instantaneous UI updates
  List<ScheduleModel> _filterSchedules(List<ScheduleModel> raw) {
    return raw.where((s) {
      // 1. Specific Calendar Filter (Dropdown)
      if (state.activeCalendarId != null &&
          state.activeCalendarId!.isNotEmpty &&
          state.activeCalendarId != 'all' &&
          state.activeCalendarId != 'All Calendars') {
        if (s.calendarId != state.activeCalendarId) return false;
      }

      // 2. Priority Filter
      if (state.selectedPriority != 'All' && state.selectedPriority.isNotEmpty) {
        final targetP = state.selectedPriority.toLowerCase();
        final schedP = s.priority.toLowerCase();
        final isMedMatch = (targetP == 'medium' || targetP == 'normal') &&
            (schedP == 'medium' || schedP == 'normal');
        if (!isMedMatch && schedP != targetP) return false;
      }

      // 3. Status Filter
      if (state.selectedStatus != 'All' && state.selectedStatus.isNotEmpty) {
        if (s.status.toLowerCase() != state.selectedStatus.toLowerCase()) return false;
      }

      // 4. Category Filter
      if (state.selectedCategory != 'All' && state.selectedCategory.isNotEmpty) {
        final cat = state.selectedCategory.toLowerCase();
        final schedCat = s.category.toLowerCase();
        final schedType = s.scheduleType.toLowerCase();
        final match = schedCat == cat ||
            schedType == cat ||
            schedCat.contains(cat) ||
            schedType.contains(cat);
        if (!match) return false;
      }

      // 5. Search Query
      if (state.searchQuery.isNotEmpty) {
        final q = state.searchQuery.toLowerCase();
        final match = s.title.toLowerCase().contains(q) ||
            (s.description ?? '').toLowerCase().contains(q) ||
            (s.locationName ?? '').toLowerCase().contains(q);
        if (!match) return false;
      }

      // 6. Header Filter Pills & Assigned-to-Me Filter:
      if (state.onlyAssignedToMe &&
          ApiService.platformUser != null &&
          !s.isAssignedToUser(ApiService.platformUser)) {
        return false;
      }
      if (state.activeFilterPills.isEmpty) return false;

      // Enforce activeFilterPills state if calendarId is mapped
      if (s.calendarId.isNotEmpty) {
        final isKnownCalendar = state.calendars.any((c) => c.id == s.calendarId);
        if (isKnownCalendar) {
          return state.activeFilterPills.contains(s.calendarId);
        }
      }

      return true;
    }).toList();
  }


  /// Change Calendar View Mode
  void setViewMode(CalendarViewMode mode) {
    state = state.copyWith(viewMode: mode);
    fetchSchedules();
  }

  /// Date Navigation Controls
  void goToToday() {
    state = state.copyWith(selectedDate: DateFormatter.wallNowInConfig());
    fetchSchedules();
  }

  void selectDate(DateTime date) {
    state = state.copyWith(selectedDate: date);
    fetchSchedules();
  }

  /// Focus the calendar viewport, active calendar pills, and date on a deep-linked schedule.
  Future<void> focusSchedule(ScheduleModel target) async {
    final updatedPills = Set<String>.from(state.activeFilterPills);
    if (target.calendarId.isNotEmpty) {
      updatedPills.add(target.calendarId);
    }
    if (updatedPills.isEmpty) {
      updatedPills.addAll(state.calendars.map((c) => c.id));
    }
    final mergedRaw = List<ScheduleModel>.from(_rawSchedules);
    if (!mergedRaw.any((s) => s.id == target.id)) {
      mergedRaw.add(target);
    }
    _rawSchedules = mergedRaw;

    state = state.copyWith(
      selectedDate: DateTime(
        target.startTime.year,
        target.startTime.month,
        target.startTime.day,
      ),
      activeFilterPills: updatedPills,
      searchQuery: '',
      selectedStatus: 'All',
      selectedPriority: 'All',
      clearActiveCalendarId: true,
      rawSchedules: mergedRaw,
    );
    state = state.copyWith(schedules: _filterSchedules(mergedRaw));
    await fetchSchedules();
    if (!_rawSchedules.any((s) => s.id == target.id)) {
      _rawSchedules = [..._rawSchedules, target];
      state = state.copyWith(
        rawSchedules: _rawSchedules,
        schedules: _filterSchedules(_rawSchedules),
      );
    }
  }

  void previousPeriod() {
    DateTime next;
    switch (state.viewMode) {
      case CalendarViewMode.day:
        next = state.selectedDate.subtract(const Duration(days: 1));
        break;
      case CalendarViewMode.threeDay:
        next = state.selectedDate.subtract(const Duration(days: 3));
        break;
      case CalendarViewMode.week:
      case CalendarViewMode.timeline:
      case CalendarViewMode.agenda:
        next = state.selectedDate.subtract(const Duration(days: 7));
        break;
      case CalendarViewMode.month:
        next = DateTime(state.selectedDate.year, state.selectedDate.month - 1, state.selectedDate.day);
        break;
      case CalendarViewMode.year:
        next = DateTime(state.selectedDate.year - 1, state.selectedDate.month, state.selectedDate.day);
        break;
    }
    state = state.copyWith(selectedDate: next);
    fetchSchedules();
  }

  void nextPeriod() {
    DateTime next;
    switch (state.viewMode) {
      case CalendarViewMode.day:
        next = state.selectedDate.add(const Duration(days: 1));
        break;
      case CalendarViewMode.threeDay:
        next = state.selectedDate.add(const Duration(days: 3));
        break;
      case CalendarViewMode.week:
      case CalendarViewMode.timeline:
      case CalendarViewMode.agenda:
        next = state.selectedDate.add(const Duration(days: 7));
        break;
      case CalendarViewMode.month:
        next = DateTime(state.selectedDate.year, state.selectedDate.month + 1, state.selectedDate.day);
        break;
      case CalendarViewMode.year:
        next = DateTime(state.selectedDate.year + 1, state.selectedDate.month, state.selectedDate.day);
        break;
    }
    state = state.copyWith(selectedDate: next);
    fetchSchedules();
  }

  /// Toggle Filter Pills (My Schedule, Assigned to Me, Team Schedule, Department, Public Holidays)
  void toggleFilterPill(String pillId) {
    final updated = Set<String>.from(state.activeFilterPills);
    if (updated.contains(pillId)) {
      updated.remove(pillId);
    } else {
      updated.add(pillId);
    }
    final onlyAssigned = updated.contains('assigned_to_me') && updated.length == 1;
    state = state.copyWith(activeFilterPills: updated, onlyAssignedToMe: onlyAssigned);
    // Instant local filter update
    state = state.copyWith(schedules: _filterSchedules(_rawSchedules));
    fetchSchedules();
  }

  /// Select All or Deselect All calendar filter pills
  void selectAllCalendars(bool selectAll) {
    if (selectAll) {
      final allIds = state.calendars.map((c) => c.id).toSet();
      allIds.addAll({'my_schedule', 'assigned_to_me', 'team_schedule', 'department', 'public_holidays'});
      state = state.copyWith(activeFilterPills: allIds);
    } else {
      state = state.copyWith(activeFilterPills: <String>{});
    }
    state = state.copyWith(schedules: _filterSchedules(_rawSchedules));
    fetchSchedules();
  }


  /// Set Active Specific Calendar Filter
  void setActiveCalendarId(String? calId) {
    final shouldClear = calId == null || calId == 'all' || calId == 'All Calendars' || calId.isEmpty;
    state = state.copyWith(
      activeCalendarId: shouldClear ? null : calId,
      clearActiveCalendarId: shouldClear,
    );
    state = state.copyWith(schedules: _filterSchedules(_rawSchedules));
    fetchSchedules();
  }

  /// Search & Filter Settings
  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
    state = state.copyWith(schedules: _filterSchedules(_rawSchedules));
  }

  void setCategoryFilter(String category) {
    state = state.copyWith(selectedCategory: category);
    state = state.copyWith(schedules: _filterSchedules(_rawSchedules));
  }

  void setStatusFilter(String status) {
    state = state.copyWith(selectedStatus: status);
    state = state.copyWith(schedules: _filterSchedules(_rawSchedules));
  }

  void setPriorityFilter(String priority) {
    state = state.copyWith(selectedPriority: priority);
    state = state.copyWith(schedules: _filterSchedules(_rawSchedules));
  }

  void toggleAssignedToMe() {
    state = state.copyWith(onlyAssignedToMe: !state.onlyAssignedToMe);
    fetchSchedules();
  }

  void clearAllFilters() {
    final hadAssignedFilter = state.onlyAssignedToMe;
    state = state.copyWith(
      selectedCategory: 'All',
      selectedPriority: 'All',
      selectedStatus: 'All',
      searchQuery: '',
      onlyAssignedToMe: false,
      clearActiveCalendarId: true,
    );
    state = state.copyWith(schedules: _filterSchedules(_rawSchedules));
    if (hadAssignedFilter) {
      fetchSchedules();
    }
  }

  void toggleRightPanel() {
    state = state.copyWith(isRightPanelOpen: !state.isRightPanelOpen);
  }

  // ==========================================================================
  // API INTEGRATIONS
  // ==========================================================================

  /// Fetch dynamic schedule categories/types from public.schedule_categories database table
  Future<void> fetchScheduleCategories() async {
    try {
      final res = await _api.get('/calendar/categories', query: {'type': 'schedule'}, useCache: false);
      if (res['success'] == true && res['data'] is List) {
        final list = (res['data'] as List).whereType<Map<String, dynamic>>().toList();
        state = state.copyWith(scheduleCategories: list);
      }
    } catch (e) {
      debugPrint('[CalendarProvider] fetchScheduleCategories error: $e');
    }
  }

  /// Fetch list of accessible calendars
  Future<void> fetchCalendars() async {

    try {
      final res = await _api.get('/calendars', useCache: false);
      if (res['success'] == true && res['data'] is List) {
        final list = (res['data'] as List)
            .whereType<Map<String, dynamic>>()
            .map((c) => CalendarModel.fromJson(c))
            .toList();

        final allCalIds = list.map((c) => c.id).toSet();
        final newActivePills = Set<String>.from(state.activeFilterPills)..addAll(allCalIds);

        state = state.copyWith(
          calendars: list,
          activeFilterPills: newActivePills,
        );
      }
    } catch (e) {
      debugPrint('[CalendarProvider] fetchCalendars error: $e');
    }
  }

  /// Delete custom calendar (only enabled when eventCount == 0)
  Future<Map<String, dynamic>> deleteCalendar(String calendarId) async {
    try {
      final res = await _api.delete('/calendars/$calendarId');
      if (res['success'] == true) {
        final newActivePills = Set<String>.from(state.activeFilterPills)..remove(calendarId);
        state = state.copyWith(activeFilterPills: newActivePills);
        await fetchCalendars();
        await fetchSchedules();
        return {'success': true, 'message': res['message'] ?? 'Calendar deleted successfully.'};
      } else {
        return {'success': false, 'error': res['error'] ?? 'Failed to delete calendar.'};
      }
    } catch (e) {
      debugPrint('[CalendarProvider] deleteCalendar error: $e');
      return {'success': false, 'error': e.toString().replaceAll('Exception: ', '')};
    }
  }


  /// Fetch schedules for current active view and date range
  Future<void> fetchSchedules() async {
    try {
      DateTime start;
      DateTime end;

      switch (state.viewMode) {
        case CalendarViewMode.day:
          start = DateTime(state.selectedDate.year, state.selectedDate.month, state.selectedDate.day, 0, 0, 0);
          end = DateTime(state.selectedDate.year, state.selectedDate.month, state.selectedDate.day, 23, 59, 59);
          break;
        case CalendarViewMode.threeDay:
          start = DateTime(state.selectedDate.year, state.selectedDate.month, state.selectedDate.day, 0, 0, 0);
          end = start.add(const Duration(days: 3, microseconds: -1));
          break;
        case CalendarViewMode.week:
        case CalendarViewMode.timeline:
        case CalendarViewMode.agenda:
          final monday = state.selectedDate.subtract(Duration(days: state.selectedDate.weekday - 1));
          start = DateTime(monday.year, monday.month, monday.day, 0, 0, 0);
          end = start.add(const Duration(days: 7, microseconds: -1));
          break;
        case CalendarViewMode.month:
          start = DateTime(state.selectedDate.year, state.selectedDate.month, 1, 0, 0, 0)
              .subtract(const Duration(days: 7));
          end = DateTime(state.selectedDate.year, state.selectedDate.month + 1, 0, 23, 59, 59)
              .add(const Duration(days: 7));
          break;
        case CalendarViewMode.year:
          start = DateTime(state.selectedDate.year, 1, 1, 0, 0, 0);
          end = DateTime(state.selectedDate.year, 12, 31, 23, 59, 59);
          break;
      }

      final startUtc = DateTime.utc(
        start.year,
        start.month,
        start.day,
        start.hour,
        start.minute,
        start.second,
      ).subtract(DateFormatter.timezoneOffset);
      final endUtc = DateTime.utc(
        end.year,
        end.month,
        end.day,
        end.hour,
        end.minute,
        end.second,
      ).subtract(DateFormatter.timezoneOffset);

      Map<String, dynamic> queryParams = {
        'start_date': startUtc.toIso8601String(),
        'end_date': endUtc.toIso8601String(),
        'limit': 500,
      };

      if (state.activeCalendarId != null &&
          state.activeCalendarId!.isNotEmpty &&
          state.activeCalendarId != 'all' &&
          state.activeCalendarId != 'All Calendars') {
        queryParams['calendar_id'] = state.activeCalendarId;
      }
      if (state.onlyAssignedToMe) {
        queryParams['assigned_to_me'] = 'true';
      }

      final res = await _api.get('/schedules', query: queryParams, useCache: false);
      if (res['success'] == true && res['data'] is List) {
        final list = (res['data'] as List)
            .whereType<Map<String, dynamic>>()
            .map((s) => ScheduleModel.fromJson(s))
            .toList();
        _rawSchedules = list;
        state = state.copyWith(
          rawSchedules: list,
          schedules: _filterSchedules(_rawSchedules),
        );
      }
    } catch (e) {
      debugPrint('[CalendarProvider] fetchSchedules error: $e');
    }
  }

  /// Fetch summary counters for right-hand intelligence panel
  Future<void> fetchSummary() async {
    try {
      final res = await _api.get('/calendar/summary', useCache: false);
      if (res['success'] == true && res['data'] is Map<String, dynamic>) {
        final sum = CalendarSummaryModel.fromJson(res['data']);
        state = state.copyWith(summary: sum);
      }
    } catch (e) {
      debugPrint('[CalendarProvider] fetchSummary error: $e');
    }
  }

  /// Fetch bookable resources
  Future<void> fetchResources() async {
    try {
      final res = await _api.get('/calendar/resources', useCache: false);
      if (res['success'] == true && res['data'] is List) {
        final list = (res['data'] as List)
            .whereType<Map<String, dynamic>>()
            .map((r) => CalendarResourceModel.fromJson(r))
            .toList();
        state = state.copyWith(resources: list);
      }
    } catch (e) {
      debugPrint('[CalendarProvider] fetchResources error: $e');
    }
  }

  /// Create new schedule
  Future<Map<String, dynamic>> createSchedule(Map<String, dynamic> payload) async {
    try {
      final res = await _api.post('/schedules', payload);
      if (res['success'] == true) {
        await Future.wait([fetchSchedules(), fetchCalendars(), fetchSummary()]);
        return {
          'success': true,
          'message': 'Schedule created successfully',
          'data': res['data'],
        };
      }
      return {'success': false, 'error': res['error'] ?? res['detail'] ?? 'Failed to create schedule'};
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Update existing schedule (supports drag/drop and modal edit with Google Calendar scopes)
  Future<Map<String, dynamic>> updateSchedule(
    String scheduleId,
    Map<String, dynamic> payload, {
    String recurrenceScope = 'entire_series',
    String? targetInstanceDate,
  }) async {
    try {
      String query = '?recurrence_scope=$recurrenceScope';
      if (targetInstanceDate != null && targetInstanceDate.isNotEmpty) {
        query += '&target_instance_date=$targetInstanceDate';
      }
      final res = await _api.patch('/schedules/$scheduleId$query', payload);
      if (res['success'] == true) {
        await Future.wait([fetchSchedules(), fetchCalendars(), fetchSummary()]);
        return {'success': true, 'message': 'Schedule updated successfully'};
      }
      return {'success': false, 'error': res['error'] ?? res['detail'] ?? 'Failed to update schedule'};
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Soft delete schedule with Google Calendar recurrence scopes
  Future<bool> deleteSchedule(
    String scheduleId, {
    String recurrenceScope = 'entire_series',
    String? targetInstanceDate,
  }) async {
    try {
      String query = '?recurrence_scope=$recurrenceScope';
      if (targetInstanceDate != null && targetInstanceDate.isNotEmpty) {
        query += '&target_instance_date=$targetInstanceDate';
      }
      final res = await _api.delete('/schedules/$scheduleId$query');
      if (res['success'] == true) {
        await Future.wait([fetchSchedules(), fetchCalendars(), fetchSummary()]);
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('[CalendarProvider] deleteSchedule error: $e');
      return false;
    }
  }

  /// Cancel schedule with a required reason
  Future<bool> cancelSchedule(
    String scheduleId, {
    required String reason,
    String recurrenceScope = 'entire_series',
    String? targetInstanceDate,
  }) async {
    try {
      String query = '?recurrence_scope=$recurrenceScope';
      if (targetInstanceDate != null && targetInstanceDate.isNotEmpty) {
        query += '&target_instance_date=$targetInstanceDate';
      }

      Map<String, dynamic> res;
      try {
        res = await _api.post('/schedules/$scheduleId/cancel', {
          'cancellation_reason': reason,
          'recurrence_scope': recurrenceScope,
          if (targetInstanceDate != null && targetInstanceDate.isNotEmpty)
            'target_instance_date': targetInstanceDate,
        });
      } catch (_) {
        // Fallback to PATCH endpoint if POST sub-route is not exposed on gateway
        res = await _api.patch('/schedules/$scheduleId$query', {
          'status': 'cancelled',
          'cancellation_reason': reason,
        });
      }

      if (res['success'] == true) {
        await Future.wait([fetchSchedules(), fetchCalendars(), fetchSummary()]);
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('[CalendarProvider] cancelSchedule error: $e');
      return false;
    }
  }

  /// Duplicate schedule
  Future<bool> duplicateSchedule(String scheduleId) async {
    try {
      final res = await _api.post('/schedules/$scheduleId/duplicate', {});
      if (res['success'] == true) {
        await Future.wait([fetchSchedules(), fetchCalendars(), fetchSummary()]);
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('[CalendarProvider] duplicateSchedule error: $e');
      return false;
    }
  }

  /// Respond to RSVP (Accept, Decline, Tentative)
  Future<bool> submitRSVP(String scheduleId, String status, {String? declineReason}) async {
    try {
      final res = await _api.post('/schedules/$scheduleId/rsvp', {
        'status': status,
        if (declineReason != null) 'decline_reason': declineReason,
      });
      if (res['success'] == true) {
        await Future.wait([fetchSchedules(), fetchCalendars(), fetchSummary()]);
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('[CalendarProvider] submitRSVP error: $e');
      return false;
    }
  }

  /// Add Discussion Comment
  Future<ScheduleCommentModel?> addComment(String scheduleId, String commentText) async {
    try {
      final res = await _api.post('/schedules/$scheduleId/comments', {
        'comment_text': commentText,
      });
      if (res['success'] == true && res['data'] != null) {
        final comment = ScheduleCommentModel.fromJson(res['data']);
        final parentId = scheduleId.split('_inst_')[0];
        final updatedList = state.schedules.map((s) {
          if (s.id == scheduleId || s.id == parentId) {
            final updatedComments = List<ScheduleCommentModel>.from(s.comments)..add(comment);
            return s.copyWith(comments: updatedComments);
          }
          return s;
        }).toList();
        state = state.copyWith(schedules: updatedList);
        return comment;
      }
      return null;
    } catch (e) {
      debugPrint('[CalendarProvider] addComment error: $e');
      return null;
    }
  }

  /// Fetch fresh schedule details including live RSVPs and discussion comments
  Future<ScheduleModel?> fetchScheduleDetails(String scheduleId) async {
    try {
      final res = await _api.get('/schedules/$scheduleId');
      if (res['success'] == true && res['data'] != null) {
        final liveSchedule = ScheduleModel.fromJson(res['data']);
        final parentId = scheduleId.split('_inst_')[0];
        final updatedList = state.schedules.map((s) {
          if (s.id == scheduleId || s.id == parentId) {
            return liveSchedule;
          }
          return s;
        }).toList();
        state = state.copyWith(schedules: updatedList);
        return liveSchedule;
      }
      return null;
    } catch (e) {
      debugPrint('[CalendarProvider] fetchScheduleDetails error: $e');
      return null;
    }
  }

  /// Create new custom calendar with structured result & error reporting
  Future<Map<String, dynamic>> createCalendarWithResult(
    String name,
    String color,
    String type,
  ) async {
    try {
      final cleanName = name.trim();
      final res = await _api.post('/calendars', {
        'name': cleanName,
        'color': color,
        'type': type,
        'visibility': 'shared',
      });
      if (res['success'] == true) {
        await fetchCalendars();
        return {'success': true, 'data': res['data']};
      }
      return {
        'success': false,
        'error': res['error'] ?? res['detail'] ?? 'Failed to create calendar.',
      };
    } catch (e) {
      debugPrint('[CalendarProvider] createCalendar error: $e');
      return {
        'success': false,
        'error': e.toString().replaceAll('Exception: ', ''),
      };
    }
  }

  /// Create new custom calendar
  Future<bool> createCalendar(String name, String color, String type) async {
    final res = await createCalendarWithResult(name, color, type);
    return res['success'] == true;
  }
}

/// Main Provider instance
final calendarProvider = StateNotifierProvider<CalendarNotifier, CalendarState>((ref) {
  return CalendarNotifier();
});
