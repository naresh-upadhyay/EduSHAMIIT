import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/leaderboard_xp_models.dart';
import '../services/leaderboard_xp_api_service.dart';

class LeaderboardXpState {
  final int activeTab; // 0..7
  final String recipientSubTab; // ALL, STUDENT, TEACHER, NON_TEACHING_STAFF, STAFF_ALL
  final bool isLoadingOptions;
  final bool isLoadingTab;
  final String? errorMessage;

  final XpFilterOptions options;

  // Global / Shared Filters
  final String? institutionId;
  final String? campusId;
  final String? academicYear;
  final String financialYear;
  final String? department;
  final String? className;
  final String? sectionName;
  final String? designation;
  final String? categoryCode;
  final String? levelName;
  final String period;
  final String sortMode; // total_xp, improvers, consistent
  final String sortBy; // DB column key
  final String sortOrder; // ASC or DESC
  final String searchQuery;
  final String statusFilter;
  final bool myCompetitionsOnly;
  final int page;
  final int pageSize;

  // Tab Data
  final Map<String, dynamic> overviewData;
  final Map<String, dynamic> leaderboardData;
  final Map<String, dynamic> competitionsData;
  final Map<String, dynamic> goalsData;
  final Map<String, dynamic> achievementsData;
  final Map<String, dynamic> rewardsData;
  final Map<String, dynamic> walletData;
  final Map<String, dynamic> analyticsData;
  final Map<String, dynamic> settingsData;
  final Map<String, dynamic> approvalsData;
  final List<Map<String, dynamic>> appealsList;
  final List<Map<String, dynamic>> redemptionsList;

  bool get hasDataForActiveTab {
    switch (activeTab) {
      case 0:
        return overviewData.isNotEmpty;
      case 1:
        return leaderboardData.isNotEmpty;
      case 2:
        return competitionsData.isNotEmpty;
      case 3:
        return goalsData.isNotEmpty;
      case 4:
        return achievementsData.isNotEmpty;
      case 5:
        return rewardsData.isNotEmpty;
      case 6:
        return analyticsData.isNotEmpty;
      case 7:
        return settingsData.isNotEmpty;
      default:
        return overviewData.isNotEmpty;
    }
  }

  bool get hasActiveFilters =>
      searchQuery.isNotEmpty ||
      (categoryCode != null && categoryCode!.isNotEmpty) ||
      (className != null && className!.isNotEmpty) ||
      (department != null && department!.isNotEmpty) ||
      (levelName != null && levelName!.isNotEmpty) ||
      (academicYear != null && academicYear!.isNotEmpty) ||
      statusFilter != 'ALL' ||
      myCompetitionsOnly ||
      financialYear != defaultFinancialYear ||
      period != 'CURRENT_TERM';

  String get defaultFinancialYear {
    final academic = options.lookup('ACADEMIC_YEAR');
    final years = academic.isNotEmpty ? academic : options.lookup('FINANCIAL_YEAR');
    return years.isNotEmpty ? years.first.label : '2026-27';
  }

  const LeaderboardXpState({
    this.activeTab = 0,
    this.recipientSubTab = 'STUDENT',
    this.isLoadingOptions = false,
    this.isLoadingTab = false,
    this.errorMessage,
    this.options = const XpFilterOptions(),
    this.institutionId,
    this.campusId,
    this.academicYear,
    this.financialYear = '2026-27',
    this.department,
    this.className,
    this.sectionName,
    this.designation,
    this.categoryCode,
    this.levelName,
    this.period = 'CURRENT_TERM',
    this.sortMode = 'total_xp',
    this.sortBy = 'rank',
    this.sortOrder = 'ASC',
    this.searchQuery = '',
    this.statusFilter = 'ALL',
    this.myCompetitionsOnly = false,
    this.page = 1,
    this.pageSize = 10,
    this.overviewData = const {},
    this.leaderboardData = const {},
    this.competitionsData = const {},
    this.goalsData = const {},
    this.achievementsData = const {},
    this.rewardsData = const {},
    this.walletData = const {},
    this.analyticsData = const {},
    this.settingsData = const {},
    this.approvalsData = const {},
    this.appealsList = const [],
    this.redemptionsList = const [],
  });

  LeaderboardXpState copyWith({
    int? activeTab,
    String? recipientSubTab,
    bool? isLoadingOptions,
    bool? isLoadingTab,
    String? errorMessage,
    bool clearError = false,
    XpFilterOptions? options,
    String? institutionId,
    bool clearInstitution = false,
    String? campusId,
    bool clearCampus = false,
    String? academicYear,
    bool clearAcademicYear = false,
    String? financialYear,
    String? department,
    bool clearDepartment = false,
    String? className,
    bool clearClass = false,
    String? sectionName,
    bool clearSection = false,
    String? designation,
    bool clearDesignation = false,
    String? categoryCode,
    bool clearCategory = false,
    String? levelName,
    bool clearLevel = false,
    String? period,
    String? sortMode,
    String? sortBy,
    String? sortOrder,
    String? searchQuery,
    String? statusFilter,
    bool? myCompetitionsOnly,
    int? page,
    int? pageSize,
    Map<String, dynamic>? overviewData,
    Map<String, dynamic>? leaderboardData,
    Map<String, dynamic>? competitionsData,
    Map<String, dynamic>? goalsData,
    Map<String, dynamic>? achievementsData,
    Map<String, dynamic>? rewardsData,
    Map<String, dynamic>? walletData,
    Map<String, dynamic>? analyticsData,
    Map<String, dynamic>? settingsData,
    Map<String, dynamic>? approvalsData,
    List<Map<String, dynamic>>? appealsList,
    List<Map<String, dynamic>>? redemptionsList,
  }) {
    return LeaderboardXpState(
      activeTab: activeTab ?? this.activeTab,
      recipientSubTab: recipientSubTab ?? this.recipientSubTab,
      isLoadingOptions: isLoadingOptions ?? this.isLoadingOptions,
      isLoadingTab: isLoadingTab ?? this.isLoadingTab,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      options: options ?? this.options,
      institutionId: clearInstitution ? null : (institutionId ?? this.institutionId),
      campusId: clearCampus ? null : (campusId ?? this.campusId),
      academicYear: clearAcademicYear ? null : (academicYear ?? this.academicYear),
      financialYear: financialYear ?? this.financialYear,
      department: clearDepartment ? null : (department ?? this.department),
      className: clearClass ? null : (className ?? this.className),
      sectionName: clearSection ? null : (sectionName ?? this.sectionName),
      designation: clearDesignation ? null : (designation ?? this.designation),
      categoryCode: clearCategory ? null : (categoryCode ?? this.categoryCode),
      levelName: clearLevel ? null : (levelName ?? this.levelName),
      period: period ?? this.period,
      sortMode: sortMode ?? this.sortMode,
      sortBy: sortBy ?? this.sortBy,
      sortOrder: sortOrder ?? this.sortOrder,
      searchQuery: searchQuery ?? this.searchQuery,
      statusFilter: statusFilter ?? this.statusFilter,
      myCompetitionsOnly: myCompetitionsOnly ?? this.myCompetitionsOnly,
      page: page ?? this.page,
      pageSize: pageSize ?? this.pageSize,
      overviewData: overviewData ?? this.overviewData,
      leaderboardData: leaderboardData ?? this.leaderboardData,
      competitionsData: competitionsData ?? this.competitionsData,
      goalsData: goalsData ?? this.goalsData,
      achievementsData: achievementsData ?? this.achievementsData,
      rewardsData: rewardsData ?? this.rewardsData,
      walletData: walletData ?? this.walletData,
      analyticsData: analyticsData ?? this.analyticsData,
      settingsData: settingsData ?? this.settingsData,
      approvalsData: approvalsData ?? this.approvalsData,
      appealsList: appealsList ?? this.appealsList,
      redemptionsList: redemptionsList ?? this.redemptionsList,
    );
  }
}

class LeaderboardXpNotifier extends StateNotifier<LeaderboardXpState> {
  LeaderboardXpNotifier() : super(const LeaderboardXpState());

  final _api = LeaderboardXpApiService.instance;
  int _requestSeq = 0;

  String _sanitizeRecipient(String? raw, {required int forTab}) {
    final upper = (raw ?? '').trim().toUpperCase();
    if (upper.isEmpty || upper == 'INSTITUTION') {
      return (forTab == 1 || forTab == 2) ? 'STUDENT' : 'ALL';
    }
    if ((forTab == 1 || forTab == 2) && upper == 'ALL') {
      return 'STUDENT';
    }
    return upper;
  }

  Future<void> initialize({int initialTab = 0, String? initialRecipient, String? userId}) async {
    final tab = initialTab.clamp(0, 7);
    final nextSub = _sanitizeRecipient(initialRecipient, forTab: tab);
    state = state.copyWith(
      activeTab: tab,
      recipientSubTab: nextSub,
      clearInstitution: true,
      clearCampus: true,
      sortBy: tab == 1 ? 'rank' : 'featured',
      sortOrder: tab == 1 ? 'ASC' : 'DESC',
      isLoadingOptions: true,
      clearError: true,
    );
    try {
      final opts = await _api.getFilterOptions(forceRefresh: true);
      final fys = opts.lookup('ACADEMIC_YEAR');
      final defPeriod = opts.settings['default_ranking_period']?.toString();
      state = state.copyWith(
        options: opts,
        financialYear: fys.isNotEmpty && !fys.any((f) => f.label == state.financialYear)
            ? fys.first.label
            : state.financialYear,
        period: (defPeriod != null && defPeriod.isNotEmpty) ? defPeriod : state.period,
        isLoadingOptions: false,
      );
    } catch (e) {
      state = state.copyWith(isLoadingOptions: false, errorMessage: e.toString());
    }
    await loadCurrentTab(userId: userId);
  }

  Future<void> setTab(int index, {String? recipientOverride, String? userId}) async {
    final clamped = index.clamp(0, 7);
    final nextSub = _sanitizeRecipient(recipientOverride ?? state.recipientSubTab, forTab: clamped);
    state = state.copyWith(
      activeTab: clamped,
      recipientSubTab: nextSub,
      clearInstitution: true,
      clearCampus: true,
      page: 1,
      statusFilter: 'ALL',
      myCompetitionsOnly: false,
      sortBy: clamped == 1 ? 'rank' : 'featured',
      sortOrder: clamped == 1 ? 'ASC' : 'DESC',
      clearError: true,
    );
    await loadCurrentTab(userId: userId);
  }

  Future<void> setRecipientSubTab(String subTab, {String? userId}) async {
    final safeSub = _sanitizeRecipient(subTab, forTab: state.activeTab);
    state = state.copyWith(recipientSubTab: safeSub, page: 1, clearError: true);
    await loadCurrentTab(userId: userId);
  }

  Future<void> toggleSort(String columnKey, {String? userId, String defaultOrder = 'DESC'}) async {
    final isSame = state.sortBy == columnKey;
    final nextOrder = isSame ? (state.sortOrder == 'ASC' ? 'DESC' : 'ASC') : defaultOrder;
    await updateFilters(sortBy: columnKey, sortOrder: nextOrder, page: 1, userId: userId);
  }

  Future<void> updateFilters({
    String? institutionId,
    bool clearInstitution = false,
    String? campusId,
    bool clearCampus = false,
    String? academicYear,
    bool clearAcademicYear = false,
    String? financialYear,
    String? department,
    bool clearDepartment = false,
    String? className,
    bool clearClass = false,
    String? sectionName,
    bool clearSection = false,
    String? designation,
    bool clearDesignation = false,
    String? categoryCode,
    bool clearCategory = false,
    String? levelName,
    bool clearLevel = false,
    String? period,
    String? sortMode,
    String? sortBy,
    String? sortOrder,
    String? searchQuery,
    String? statusFilter,
    bool? myCompetitionsOnly,
    int? page,
    int? pageSize,
    String? userId,
  }) async {
    state = state.copyWith(
      institutionId: institutionId,
      clearInstitution: clearInstitution,
      campusId: campusId,
      clearCampus: clearCampus,
      academicYear: academicYear,
      clearAcademicYear: clearAcademicYear,
      financialYear: financialYear,
      department: department,
      clearDepartment: clearDepartment,
      className: className,
      clearClass: clearClass,
      sectionName: sectionName,
      clearSection: clearSection,
      designation: designation,
      clearDesignation: clearDesignation,
      categoryCode: categoryCode,
      clearCategory: clearCategory,
      levelName: levelName,
      clearLevel: clearLevel,
      period: period,
      sortMode: sortMode,
      sortBy: sortBy,
      sortOrder: sortOrder,
      searchQuery: searchQuery,
      statusFilter: statusFilter,
      myCompetitionsOnly: myCompetitionsOnly,
      page: page ?? 1,
      pageSize: pageSize,
      clearError: true,
    );
    await loadCurrentTab(userId: userId);
  }

  Future<void> resetFilters({String? userId}) async {
    final isLb = state.activeTab == 1;
    state = state.copyWith(
      clearInstitution: true,
      clearCampus: true,
      clearAcademicYear: true,
      financialYear: state.defaultFinancialYear,
      clearDepartment: true,
      clearClass: true,
      clearSection: true,
      clearDesignation: true,
      clearCategory: true,
      clearLevel: true,
      period: 'CURRENT_TERM',
      sortMode: 'total_xp',
      sortBy: isLb ? 'rank' : 'featured',
      sortOrder: isLb ? 'ASC' : 'DESC',
      searchQuery: '',
      statusFilter: 'ALL',
      myCompetitionsOnly: false,
      page: 1,
      clearError: true,
    );
    await loadCurrentTab(userId: userId);
  }

  Future<void> refreshOptionsAndTab({String? userId}) async {
    _api.invalidateLookups();
    try {
      final opts = await _api.getFilterOptions(forceRefresh: true);
      state = state.copyWith(options: opts);
    } catch (_) {}
    await loadCurrentTab(userId: userId);
  }

  Future<void> loadCurrentTab({String? userId}) async {
    final reqId = ++_requestSeq;
    state = state.copyWith(isLoadingTab: true, clearError: true);
    try {
      switch (state.activeTab) {
        case 0:
          final data = await _api.getOverview(
            academicYear: state.academicYear ?? state.financialYear,
            recipientType: state.recipientSubTab,
            department: state.department,
            className: state.className,
            categoryCode: state.categoryCode,
          );
          if (reqId != _requestSeq) return;
          state = state.copyWith(overviewData: data, isLoadingTab: false);
          break;

        case 1:
          final results = await Future.wait([
            _api.getLeaderboard(
              recipientType: state.recipientSubTab,
              className: state.className,
              sectionName: state.sectionName,
              department: state.department,
              designation: state.designation,
              categoryCode: state.categoryCode,
              levelName: state.levelName,
              financialYear: state.financialYear,
              period: state.period,
              sortMode: state.sortMode,
              sortBy: state.sortBy,
              sortOrder: state.sortOrder,
              search: state.searchQuery,
              page: state.page,
              pageSize: state.pageSize,
            ),
            if (state.overviewData.isEmpty)
              _api.getOverview(
                recipientType: state.recipientSubTab,
                academicYear: state.financialYear,
              ).catchError((_) => <String, dynamic>{})
            else
              Future.value(state.overviewData),
          ]);
          if (reqId != _requestSeq) return;
          state = state.copyWith(
            leaderboardData: results[0],
            overviewData: results[1],
            isLoadingTab: false,
          );
          break;

        case 2:
          final results = await Future.wait([
            _api.getCompetitions(
              recipientType: state.recipientSubTab,
              status: state.statusFilter,
              categoryCode: state.categoryCode,
              financialYear: state.financialYear,
              search: state.searchQuery,
              myOnly: state.myCompetitionsOnly,
              page: state.page,
              pageSize: state.pageSize,
              sortBy: state.sortBy,
              sortOrder: state.sortOrder,
            ),
            _api.getLeaderboard(
              recipientType: state.recipientSubTab,
              financialYear: state.financialYear,
              pageSize: 5,
            ).catchError((_) => <String, dynamic>{}),
            _api.getAnalyticsSummary(
              recipientType: state.recipientSubTab,
              financialYear: state.financialYear,
            ).catchError((_) => <String, dynamic>{}),
          ]);
          if (reqId != _requestSeq) return;
          state = state.copyWith(
            competitionsData: results[0],
            leaderboardData: results[1],
            analyticsData: results[2],
            isLoadingTab: false,
          );
          break;

        case 3:
          final results = await Future.wait([
            _api.getGoals(
              recipientType: state.recipientSubTab,
              statusCode: state.statusFilter,
              categoryCode: state.categoryCode,
              financialYear: state.financialYear,
              search: state.searchQuery,
              page: state.page,
              pageSize: state.pageSize,
              sortBy: state.sortBy,
              sortOrder: state.sortOrder,
            ),
            _api.getAnalyticsSummary(
              recipientType: state.recipientSubTab,
              financialYear: state.financialYear,
            ).catchError((_) => <String, dynamic>{}),
            _api.getLeaderboard(
              recipientType: state.recipientSubTab == 'ALL' ? 'STUDENT' : state.recipientSubTab,
              financialYear: state.financialYear,
              pageSize: 5,
            ).catchError((_) => <String, dynamic>{}),
          ]);
          if (reqId != _requestSeq) return;
          state = state.copyWith(
            goalsData: results[0],
            analyticsData: results[1],
            leaderboardData: results[2],
            isLoadingTab: false,
          );
          break;

        case 4:
          final results = await Future.wait([
            _api.getAchievements(
              recipientType: state.recipientSubTab,
              categoryCode: state.categoryCode,
              search: state.searchQuery,
              page: state.page,
              pageSize: state.pageSize,
              sortBy: state.sortBy,
              sortOrder: state.sortOrder,
            ),
            _api.getAnalyticsSummary(
              recipientType: state.recipientSubTab,
              financialYear: state.financialYear,
            ).catchError((_) => <String, dynamic>{}),
            _api.getLeaderboard(
              recipientType: state.recipientSubTab == 'ALL' ? 'STUDENT' : state.recipientSubTab,
              financialYear: state.financialYear,
              pageSize: 5,
            ).catchError((_) => <String, dynamic>{}),
          ]);
          if (reqId != _requestSeq) return;
          state = state.copyWith(
            achievementsData: results[0],
            analyticsData: results[1],
            leaderboardData: results[2],
            isLoadingTab: false,
          );
          break;

        case 5:
          final futures = await Future.wait([
            _api.getRewards(
              recipientType: state.recipientSubTab,
              categoryCode: state.categoryCode,
              search: state.searchQuery,
              page: state.page,
              pageSize: state.pageSize,
              sortBy: state.sortBy,
              sortOrder: state.sortOrder,
            ),
            if (userId != null && userId.isNotEmpty) _api.getWallet(userId) else Future.value(<String, dynamic>{}),
            _api.getRedemptions(statusCode: 'ALL'),
            _api.getAnalyticsSummary(
              recipientType: state.recipientSubTab,
              financialYear: state.financialYear,
            ).catchError((_) => <String, dynamic>{}),
          ]);
          if (reqId != _requestSeq) return;
          state = state.copyWith(
            rewardsData: futures[0] as Map<String, dynamic>,
            walletData: futures[1] as Map<String, dynamic>,
            redemptionsList: futures[2] as List<Map<String, dynamic>>,
            analyticsData: futures[3] as Map<String, dynamic>,
            isLoadingTab: false,
          );
          break;

        case 6:
          final results = await Future.wait([
            _api.getAnalyticsSummary(
              recipientType: state.recipientSubTab,
              financialYear: state.financialYear,
            ),
            _api.getOverview(
              recipientType: state.recipientSubTab,
              academicYear: state.financialYear,
            ).catchError((_) => <String, dynamic>{}),
          ]);
          if (reqId != _requestSeq) return;
          state = state.copyWith(analyticsData: results[0], overviewData: results[1], isLoadingTab: false);
          break;

        case 7:
          final futures = await Future.wait([
            _api.getSettings(),
            _api.getApprovals().catchError((_) => <String, dynamic>{}),
            _api.getAppeals().catchError((_) => <Map<String, dynamic>>[]),
          ]);
          if (reqId != _requestSeq) return;
          state = state.copyWith(
            settingsData: futures[0] as Map<String, dynamic>,
            approvalsData: futures[1] as Map<String, dynamic>,
            appealsList: futures[2] as List<Map<String, dynamic>>,
            isLoadingTab: false,
          );
          break;
      }
    } catch (e) {
      if (reqId != _requestSeq) return;
      state = state.copyWith(
        isLoadingTab: false,
        errorMessage: e.toString().replaceAll('Exception: ', ''),
      );
    }
  }
}

final leaderboardXpProvider =
    StateNotifierProvider<LeaderboardXpNotifier, LeaderboardXpState>((ref) {
  return LeaderboardXpNotifier();
});
