import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/ra_models.dart';
import '../services/ra_api_service.dart';

class ResultsAssessmentState {
  final int activeTab;
  final int activeSettingsSubTab;
  final bool isLoadingFilters;
  final bool isLoadingTab;
  final bool isSaving;
  final String? error;
  final RaFilterOptions filterOptions;

  // Shared context filters (persistent across tabs, smooth filtering)
  final String? institutionId;
  final String academicYear;
  final String termCode;
  final String className;
  final String sectionName;
  final String subjectName;
  final String assessmentTypeCode;
  final String searchQuery;
  final String? examId;

  // Evaluation tab state
  final String assessmentSourceFilter; // ALL, EXAM, WORK_ASSIGNMENT
  final List<RaAssessment> assessments;
  final int assessmentsTotal;
  final int assessmentsPage;
  final int assessmentsPageSize;
  final String assessmentsSortBy;
  final String assessmentsSortOrder;
  final Map<String, dynamic> evaluationKpis;
  final Map<String, dynamic> evaluationCharts;
  final String? selectedAssessmentId;
  final Map<String, dynamic> marksPayload;
  final List<RaStudentMark> studentMarks;
  final int marksTotal;
  final int marksPage;
  final int marksPageSize;
  final String marksSortBy;
  final String marksSortOrder;
  final String marksStatusFilter;

  // Results & Reports tab state
  final List<RaResultRecord> results;
  final int resultsTotal;
  final int resultsPage;
  final int resultsPageSize;
  final String resultsSortBy;
  final String resultsSortOrder;
  final String resultsStatusFilter;
  final String resultsPubFilter;
  final Map<String, dynamic> resultsKpis;
  final Map<String, dynamic> resultsCharts;

  // Analysis & Insights tab state
  final Map<String, dynamic> analyticsData;

  // Gradebook tab state
  final Map<String, dynamic> gradebookData;
  final int gradebookPage;
  final int gradebookPageSize;
  final String gradebookSortBy;
  final String gradebookSortOrder;

  // Moderation & Approval tab state
  final List<Map<String, dynamic>> moderationQueue;
  final int moderationTotal;
  final int moderationPage;
  final int moderationPageSize;
  final String moderationSortBy;
  final String moderationSortOrder;
  final Map<String, dynamic> moderationKpis;
  final List<Map<String, dynamic>> moderationWorkflowStages;
  final String moderationStatusFilter;
  final String? selectedModerationId;

  // Publish Results tab state
  final Map<String, dynamic> publicationValidation;
  final List<Map<String, dynamic>> publicationBatches;
  final int publicationBatchesTotal;
  final int publicationBatchesPage;
  final int publicationBatchesPageSize;
  final String publicationBatchesSortBy;
  final String publicationBatchesSortOrder;
  final Map<String, dynamic> publicationKpis;

  // Revaluation / Appeal tab state
  final List<RaRevaluationRequest> revaluationRequests;
  final int revalTotal;
  final int revalPage;
  final int revalPageSize;
  final String revalSortBy;
  final String revalSortOrder;
  final String revalTypeFilter;
  final String revalStatusFilter;
  final Map<String, dynamic> revalKpis;
  final Map<String, dynamic> revalCharts;
  final String? selectedRevalId;

  // Settings module state
  final List<Map<String, dynamic>> weightageRules;
  final double totalWeightage;
  final List<Map<String, dynamic>> gradingSchemes;
  final Map<String, dynamic> remedialData;
  final List<Map<String, dynamic>> reportTemplates;
  final List<Map<String, dynamic>> notificationRules;
  final Map<String, dynamic> notificationStats;
  final List<Map<String, dynamic>> roleScopes;
  final Map<String, dynamic> auditLogsData;
  final int auditPage;
  final int auditPageSize;
  final String auditSortBy;
  final String auditSortOrder;

  const ResultsAssessmentState({
    this.activeTab = 0,
    this.activeSettingsSubTab = 0,
    this.isLoadingFilters = false,
    this.isLoadingTab = false,
    this.isSaving = false,
    this.error,
    this.filterOptions = const RaFilterOptions(),
    this.institutionId,
    this.academicYear = '2026-27',
    this.termCode = 'ALL',
    this.className = 'All Classes',
    this.sectionName = 'All',
    this.subjectName = 'All Subjects',
    this.assessmentTypeCode = 'ALL',
    this.searchQuery = '',
    this.examId,
    this.assessmentSourceFilter = 'ALL',
    this.assessments = const [],
    this.assessmentsTotal = 0,
    this.assessmentsPage = 1,
    this.assessmentsPageSize = 10,
    this.assessmentsSortBy = 'assessment_date',
    this.assessmentsSortOrder = 'desc',
    this.evaluationKpis = const {},
    this.evaluationCharts = const {},
    this.selectedAssessmentId,
    this.marksPayload = const {},
    this.studentMarks = const [],
    this.marksTotal = 0,
    this.marksPage = 1,
    this.marksPageSize = 10,
    this.marksSortBy = 'roll_number',
    this.marksSortOrder = 'asc',
    this.marksStatusFilter = 'ALL',
    this.results = const [],
    this.resultsTotal = 0,
    this.resultsPage = 1,
    this.resultsPageSize = 10,
    this.resultsSortBy = 'percentage',
    this.resultsSortOrder = 'desc',
    this.resultsStatusFilter = 'ALL',
    this.resultsPubFilter = 'ALL',
    this.resultsKpis = const {},
    this.resultsCharts = const {},
    this.analyticsData = const {},
    this.gradebookData = const {},
    this.gradebookPage = 1,
    this.gradebookPageSize = 10,
    this.gradebookSortBy = 'roll_number',
    this.gradebookSortOrder = 'asc',
    this.moderationQueue = const [],
    this.moderationTotal = 0,
    this.moderationPage = 1,
    this.moderationPageSize = 10,
    this.moderationSortBy = 'updated_at',
    this.moderationSortOrder = 'desc',
    this.moderationKpis = const {},
    this.moderationWorkflowStages = const [],
    this.moderationStatusFilter = 'ALL',
    this.selectedModerationId,
    this.publicationValidation = const {},
    this.publicationBatches = const [],
    this.publicationBatchesTotal = 0,
    this.publicationBatchesPage = 1,
    this.publicationBatchesPageSize = 10,
    this.publicationBatchesSortBy = 'created_at',
    this.publicationBatchesSortOrder = 'desc',
    this.publicationKpis = const {},
    this.revaluationRequests = const [],
    this.revalTotal = 0,
    this.revalPage = 1,
    this.revalPageSize = 10,
    this.revalSortBy = 'submitted_at',
    this.revalSortOrder = 'desc',
    this.revalTypeFilter = 'ALL',
    this.revalStatusFilter = 'ALL',
    this.revalKpis = const {},
    this.revalCharts = const {},
    this.selectedRevalId,
    this.weightageRules = const [],
    this.totalWeightage = 100.0,
    this.gradingSchemes = const [],
    this.remedialData = const {},
    this.reportTemplates = const [],
    this.notificationRules = const [],
    this.notificationStats = const {},
    this.roleScopes = const [],
    this.auditLogsData = const {},
    this.auditPage = 1,
    this.auditPageSize = 25,
    this.auditSortBy = 'occurred_at',
    this.auditSortOrder = 'desc',
  });

  ResultsAssessmentState copyWith({
    int? activeTab,
    int? activeSettingsSubTab,
    bool? isLoadingFilters,
    bool? isLoadingTab,
    bool? isSaving,
    String? error,
    bool clearError = false,
    RaFilterOptions? filterOptions,
    String? institutionId,
    String? academicYear,
    String? termCode,
    String? className,
    String? sectionName,
    String? subjectName,
    String? assessmentTypeCode,
    String? searchQuery,
    String? examId,
    bool clearExamId = false,
    String? assessmentSourceFilter,
    List<RaAssessment>? assessments,
    int? assessmentsTotal,
    int? assessmentsPage,
    int? assessmentsPageSize,
    String? assessmentsSortBy,
    String? assessmentsSortOrder,
    Map<String, dynamic>? evaluationKpis,
    Map<String, dynamic>? evaluationCharts,
    String? selectedAssessmentId,
    Map<String, dynamic>? marksPayload,
    List<RaStudentMark>? studentMarks,
    int? marksTotal,
    int? marksPage,
    int? marksPageSize,
    String? marksSortBy,
    String? marksSortOrder,
    String? marksStatusFilter,
    List<RaResultRecord>? results,
    int? resultsTotal,
    int? resultsPage,
    int? resultsPageSize,
    String? resultsSortBy,
    String? resultsSortOrder,
    String? resultsStatusFilter,
    String? resultsPubFilter,
    Map<String, dynamic>? resultsKpis,
    Map<String, dynamic>? resultsCharts,
    Map<String, dynamic>? analyticsData,
    Map<String, dynamic>? gradebookData,
    int? gradebookPage,
    int? gradebookPageSize,
    String? gradebookSortBy,
    String? gradebookSortOrder,
    List<Map<String, dynamic>>? moderationQueue,
    int? moderationTotal,
    int? moderationPage,
    int? moderationPageSize,
    String? moderationSortBy,
    String? moderationSortOrder,
    Map<String, dynamic>? moderationKpis,
    List<Map<String, dynamic>>? moderationWorkflowStages,
    String? moderationStatusFilter,
    String? selectedModerationId,
    Map<String, dynamic>? publicationValidation,
    List<Map<String, dynamic>>? publicationBatches,
    int? publicationBatchesTotal,
    int? publicationBatchesPage,
    int? publicationBatchesPageSize,
    String? publicationBatchesSortBy,
    String? publicationBatchesSortOrder,
    Map<String, dynamic>? publicationKpis,
    List<RaRevaluationRequest>? revaluationRequests,
    int? revalTotal,
    int? revalPage,
    int? revalPageSize,
    String? revalSortBy,
    String? revalSortOrder,
    String? revalTypeFilter,
    String? revalStatusFilter,
    Map<String, dynamic>? revalKpis,
    Map<String, dynamic>? revalCharts,
    String? selectedRevalId,
    List<Map<String, dynamic>>? weightageRules,
    double? totalWeightage,
    List<Map<String, dynamic>>? gradingSchemes,
    Map<String, dynamic>? remedialData,
    List<Map<String, dynamic>>? reportTemplates,
    List<Map<String, dynamic>>? notificationRules,
    Map<String, dynamic>? notificationStats,
    List<Map<String, dynamic>>? roleScopes,
    Map<String, dynamic>? auditLogsData,
    int? auditPage,
    int? auditPageSize,
    String? auditSortBy,
    String? auditSortOrder,
  }) {
    return ResultsAssessmentState(
      activeTab: activeTab ?? this.activeTab,
      activeSettingsSubTab: activeSettingsSubTab ?? this.activeSettingsSubTab,
      isLoadingFilters: isLoadingFilters ?? this.isLoadingFilters,
      isLoadingTab: isLoadingTab ?? this.isLoadingTab,
      isSaving: isSaving ?? this.isSaving,
      error: clearError ? null : (error ?? this.error),
      filterOptions: filterOptions ?? this.filterOptions,
      institutionId: institutionId ?? this.institutionId,
      academicYear: academicYear ?? this.academicYear,
      termCode: termCode ?? this.termCode,
      className: className ?? this.className,
      sectionName: sectionName ?? this.sectionName,
      subjectName: subjectName ?? this.subjectName,
      assessmentTypeCode: assessmentTypeCode ?? this.assessmentTypeCode,
      searchQuery: searchQuery ?? this.searchQuery,
      examId: clearExamId ? null : (examId ?? this.examId),
      assessmentSourceFilter: assessmentSourceFilter ?? this.assessmentSourceFilter,
      assessments: assessments ?? this.assessments,
      assessmentsTotal: assessmentsTotal ?? this.assessmentsTotal,
      assessmentsPage: assessmentsPage ?? this.assessmentsPage,
      assessmentsPageSize: assessmentsPageSize ?? this.assessmentsPageSize,
      assessmentsSortBy: assessmentsSortBy ?? this.assessmentsSortBy,
      assessmentsSortOrder: assessmentsSortOrder ?? this.assessmentsSortOrder,
      evaluationKpis: evaluationKpis ?? this.evaluationKpis,
      evaluationCharts: evaluationCharts ?? this.evaluationCharts,
      selectedAssessmentId: selectedAssessmentId ?? this.selectedAssessmentId,
      marksPayload: marksPayload ?? this.marksPayload,
      studentMarks: studentMarks ?? this.studentMarks,
      marksTotal: marksTotal ?? this.marksTotal,
      marksPage: marksPage ?? this.marksPage,
      marksPageSize: marksPageSize ?? this.marksPageSize,
      marksSortBy: marksSortBy ?? this.marksSortBy,
      marksSortOrder: marksSortOrder ?? this.marksSortOrder,
      marksStatusFilter: marksStatusFilter ?? this.marksStatusFilter,
      results: results ?? this.results,
      resultsTotal: resultsTotal ?? this.resultsTotal,
      resultsPage: resultsPage ?? this.resultsPage,
      resultsPageSize: resultsPageSize ?? this.resultsPageSize,
      resultsSortBy: resultsSortBy ?? this.resultsSortBy,
      resultsSortOrder: resultsSortOrder ?? this.resultsSortOrder,
      resultsStatusFilter: resultsStatusFilter ?? this.resultsStatusFilter,
      resultsPubFilter: resultsPubFilter ?? this.resultsPubFilter,
      resultsKpis: resultsKpis ?? this.resultsKpis,
      resultsCharts: resultsCharts ?? this.resultsCharts,
      analyticsData: analyticsData ?? this.analyticsData,
      gradebookData: gradebookData ?? this.gradebookData,
      gradebookPage: gradebookPage ?? this.gradebookPage,
      gradebookPageSize: gradebookPageSize ?? this.gradebookPageSize,
      gradebookSortBy: gradebookSortBy ?? this.gradebookSortBy,
      gradebookSortOrder: gradebookSortOrder ?? this.gradebookSortOrder,
      moderationQueue: moderationQueue ?? this.moderationQueue,
      moderationTotal: moderationTotal ?? this.moderationTotal,
      moderationPage: moderationPage ?? this.moderationPage,
      moderationPageSize: moderationPageSize ?? this.moderationPageSize,
      moderationSortBy: moderationSortBy ?? this.moderationSortBy,
      moderationSortOrder: moderationSortOrder ?? this.moderationSortOrder,
      moderationKpis: moderationKpis ?? this.moderationKpis,
      moderationWorkflowStages: moderationWorkflowStages ?? this.moderationWorkflowStages,
      moderationStatusFilter: moderationStatusFilter ?? this.moderationStatusFilter,
      selectedModerationId: selectedModerationId ?? this.selectedModerationId,
      publicationValidation: publicationValidation ?? this.publicationValidation,
      publicationBatches: publicationBatches ?? this.publicationBatches,
      publicationBatchesTotal: publicationBatchesTotal ?? this.publicationBatchesTotal,
      publicationBatchesPage: publicationBatchesPage ?? this.publicationBatchesPage,
      publicationBatchesPageSize: publicationBatchesPageSize ?? this.publicationBatchesPageSize,
      publicationBatchesSortBy: publicationBatchesSortBy ?? this.publicationBatchesSortBy,
      publicationBatchesSortOrder: publicationBatchesSortOrder ?? this.publicationBatchesSortOrder,
      publicationKpis: publicationKpis ?? this.publicationKpis,
      revaluationRequests: revaluationRequests ?? this.revaluationRequests,
      revalTotal: revalTotal ?? this.revalTotal,
      revalPage: revalPage ?? this.revalPage,
      revalPageSize: revalPageSize ?? this.revalPageSize,
      revalSortBy: revalSortBy ?? this.revalSortBy,
      revalSortOrder: revalSortOrder ?? this.revalSortOrder,
      revalTypeFilter: revalTypeFilter ?? this.revalTypeFilter,
      revalStatusFilter: revalStatusFilter ?? this.revalStatusFilter,
      revalKpis: revalKpis ?? this.revalKpis,
      revalCharts: revalCharts ?? this.revalCharts,
      selectedRevalId: selectedRevalId ?? this.selectedRevalId,
      weightageRules: weightageRules ?? this.weightageRules,
      totalWeightage: totalWeightage ?? this.totalWeightage,
      gradingSchemes: gradingSchemes ?? this.gradingSchemes,
      remedialData: remedialData ?? this.remedialData,
      reportTemplates: reportTemplates ?? this.reportTemplates,
      notificationRules: notificationRules ?? this.notificationRules,
      notificationStats: notificationStats ?? this.notificationStats,
      roleScopes: roleScopes ?? this.roleScopes,
      auditLogsData: auditLogsData ?? this.auditLogsData,
      auditPage: auditPage ?? this.auditPage,
      auditPageSize: auditPageSize ?? this.auditPageSize,
      auditSortBy: auditSortBy ?? this.auditSortBy,
      auditSortOrder: auditSortOrder ?? this.auditSortOrder,
    );
  }
}

class ResultsAssessmentNotifier extends StateNotifier<ResultsAssessmentState> {
  final RaApiService _api = RaApiService.instance;
  Timer? _searchDebounce;

  ResultsAssessmentNotifier() : super(const ResultsAssessmentState());

  static String _normalizeFy(String? raw) {
    final s = (raw ?? '').trim().replaceAll('_', '-').toUpperCase();
    final m = RegExp(r'(\d{4})-(\d{2,4})').firstMatch(s);
    if (m != null) {
      final y1 = m.group(1)!;
      final y2 = m.group(2)!;
      return '$y1-${y2.length >= 2 ? y2.substring(y2.length - 2) : y2}';
    }
    return (raw ?? '').trim();
  }

  Future<void> initialize({
    int initialTab = 0,
    int initialSettingsTab = 0,
    String? initialExamId,
    String? initialAcademicYear,
    String? initialTermCode,
    String? initialClassName,
    String? initialSectionName,
    String? initialSubjectName,
    String? initialAssessmentTypeCode,
    String? initialSearchQuery,
  }) async {
    final hasDeepLink = (initialExamId != null && initialExamId.trim().isNotEmpty);
    final reqYear = (initialAcademicYear != null && initialAcademicYear.trim().isNotEmpty)
        ? _normalizeFy(initialAcademicYear)
        : state.academicYear;
    state = state.copyWith(
      activeTab: initialTab,
      activeSettingsSubTab: initialSettingsTab,
      examId: hasDeepLink ? initialExamId.trim() : null,
      clearExamId: !hasDeepLink,
      academicYear: reqYear,
      termCode: (initialTermCode != null && initialTermCode.trim().isNotEmpty)
          ? initialTermCode.trim()
          : (hasDeepLink ? 'ALL' : state.termCode),
      className: (initialClassName != null && initialClassName.trim().isNotEmpty)
          ? initialClassName.trim()
          : state.className,
      sectionName: (initialSectionName != null && initialSectionName.trim().isNotEmpty)
          ? initialSectionName.trim()
          : state.sectionName,
      subjectName: (initialSubjectName != null && initialSubjectName.trim().isNotEmpty)
          ? initialSubjectName.trim()
          : state.subjectName,
      assessmentTypeCode: (initialAssessmentTypeCode != null && initialAssessmentTypeCode.trim().isNotEmpty)
          ? initialAssessmentTypeCode.trim()
          : state.assessmentTypeCode,
      searchQuery: initialSearchQuery ?? (hasDeepLink ? '' : state.searchQuery),
      isLoadingFilters: true,
      clearError: true,
    );
    try {
      final opts = await _api.getFilterOptions(institutionId: state.institutionId);
      final defYear = opts.financialYears.isNotEmpty ? _normalizeFy(opts.financialYears.first.code) : state.academicYear;
      final normStateYear = _normalizeFy(state.academicYear);
      final yrExists = opts.financialYears.any((y) => _normalizeFy(y.code) == normStateYear || _normalizeFy(y.label) == normStateYear);
      state = state.copyWith(
        filterOptions: opts,
        academicYear: (hasDeepLink && initialAcademicYear != null && initialAcademicYear.isNotEmpty)
            ? normStateYear
            : (yrExists ? normStateYear : defYear),
        isLoadingFilters: false,
      );
      await loadCurrentTab();
    } catch (e) {
      state = state.copyWith(isLoadingFilters: false, error: e.toString());
    }
  }

  void setTab(int index) {
    final safeIdx = index.clamp(0, 8);
    state = state.copyWith(activeTab: safeIdx, clearError: true);
    loadCurrentTab();
  }

  void setSettingsSubTab(int subIndex) {
    final safeIdx = subIndex.clamp(0, 10);
    state = state.copyWith(activeSettingsSubTab: safeIdx, clearError: true);
    loadSettingsSubTab(safeIdx);
  }

  void updateFilters({
    String? academicYear,
    String? termCode,
    String? className,
    String? sectionName,
    String? subjectName,
    String? assessmentTypeCode,
    String? assessmentSourceFilter,
  }) {
    final nextYear = academicYear ?? state.academicYear;
    final nextClass = className ?? state.className;
    final nextSection = sectionName ?? state.sectionName;
    var nextSubject = subjectName ?? state.subjectName;
    // Validate cascading Subject against new Class & Section offerings
    if (subjectName == null && (className != null || sectionName != null)) {
      final allowed = state.filterOptions.subjectsFor(nextClass, nextSection, academicYear: nextYear, includeAllOption: true);
      if (!allowed.contains(nextSubject)) {
        nextSubject = 'All Subjects';
      }
    }

    state = state.copyWith(
      academicYear: nextYear,
      termCode: termCode ?? state.termCode,
      className: nextClass,
      sectionName: nextSection,
      subjectName: nextSubject,
      assessmentTypeCode: assessmentTypeCode ?? state.assessmentTypeCode,
      assessmentSourceFilter: assessmentSourceFilter ?? state.assessmentSourceFilter,
      assessmentsPage: 1,
      marksPage: 1,
      resultsPage: 1,
      gradebookPage: 1,
      moderationPage: 1,
      publicationBatchesPage: 1,
      revalPage: 1,
    );
    loadCurrentTab();
  }

  void clearExamFocus() {
    state = state.copyWith(clearExamId: true, assessmentsPage: 1, resultsPage: 1);
    loadCurrentTab();
  }

  void clearAllFilters() {
    final defYear = state.filterOptions.financialYears.isNotEmpty ? state.filterOptions.financialYears.first.code : '2026-27';
    state = state.copyWith(
      academicYear: defYear,
      termCode: 'ALL',
      className: 'All Classes',
      sectionName: 'All',
      subjectName: 'All Subjects',
      assessmentTypeCode: 'ALL',
      assessmentSourceFilter: 'ALL',
      searchQuery: '',
      clearExamId: true,
      marksStatusFilter: 'ALL',
      resultsStatusFilter: 'ALL',
      resultsPubFilter: 'ALL',
      moderationStatusFilter: 'ALL',
      revalTypeFilter: 'ALL',
      revalStatusFilter: 'ALL',
      assessmentsPage: 1,
      marksPage: 1,
      resultsPage: 1,
      gradebookPage: 1,
      revalPage: 1,
    );
    loadCurrentTab();
  }

  void setSearchQueryDebounced(String query) {
    state = state.copyWith(
      searchQuery: query,
      assessmentsPage: 1,
      marksPage: 1,
      resultsPage: 1,
      gradebookPage: 1,
      revalPage: 1,
    );
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      loadCurrentTab();
    });
  }

  Future<void> loadCurrentTab() async {
    switch (state.activeTab) {
      case 0:
        await loadEvaluationTab();
        break;
      case 1:
        await loadGradebookTab();
        break;
      case 2:
        await loadModerationTab();
        break;
      case 3:
        await loadResultsTab();
        break;
      case 4:
        await loadPublishTab();
        break;
      case 5:
        await loadRevaluationTab();
        break;
      case 6:
        await loadAnalyticsTab();
        break;
      case 7:
        await loadSettingsSubTab(state.activeSettingsSubTab);
        break;
      case 8:
        // Reports & Templates Studio manages its own rich state in studioProvider.
        break;
    }
  }

  Future<void> loadEvaluationTab({int? page, int? pageSize, String? sortBy, String? sortOrder}) async {
    state = state.copyWith(
      isLoadingTab: true,
      clearError: true,
      assessmentsPage: page ?? (sortBy != null ? 1 : state.assessmentsPage),
      assessmentsPageSize: pageSize ?? state.assessmentsPageSize,
      assessmentsSortBy: sortBy ?? state.assessmentsSortBy,
      assessmentsSortOrder: sortOrder ?? state.assessmentsSortOrder,
    );
    try {
      final data = await _api.listAssessments(
        institutionId: state.institutionId,
        academicYear: state.academicYear,
        termCode: state.termCode,
        assessmentSource: state.assessmentSourceFilter,
        assessmentTypeCode: state.assessmentTypeCode == 'ALL' ? null : state.assessmentTypeCode,
        className: state.className == 'All Classes' ? null : state.className,
        sectionName: state.sectionName == 'All' ? null : state.sectionName,
        subjectName: state.subjectName == 'All Subjects' ? null : state.subjectName,
        search: state.searchQuery,
        examId: state.examId,
        sortBy: state.assessmentsSortBy,
        sortOrder: state.assessmentsSortOrder,
        page: state.assessmentsPage,
        pageSize: state.assessmentsPageSize,
      );
      final rawItems = (data['items'] as List? ?? []).whereType<Map>().map((e) => RaAssessment.fromJson(Map<String, dynamic>.from(e))).toList();
      final selectedId = (state.selectedAssessmentId != null && rawItems.any((a) => a.id == state.selectedAssessmentId))
          ? state.selectedAssessmentId
          : (rawItems.isNotEmpty ? rawItems.first.id : null);

      state = state.copyWith(
        assessments: rawItems,
        assessmentsTotal: int.tryParse((data['total_count'] ?? 0).toString()) ?? 0,
        evaluationKpis: data['kpis'] is Map ? Map<String, dynamic>.from(data['kpis'] as Map) : const {},
        evaluationCharts: data['charts'] is Map ? Map<String, dynamic>.from(data['charts'] as Map) : const {},
        selectedAssessmentId: selectedId,
        isLoadingTab: false,
      );

      if (selectedId != null) {
        await loadMarksRoster(selectedId);
      } else {
        state = state.copyWith(studentMarks: const [], marksTotal: 0);
      }
    } catch (e) {
      state = state.copyWith(isLoadingTab: false, error: e.toString());
    }
  }

  Future<void> selectAssessmentForMarking(String assessmentId) async {
    state = state.copyWith(selectedAssessmentId: assessmentId, marksPage: 1);
    await loadMarksRoster(assessmentId);
  }

  Future<void> loadMarksRoster(String assessmentId, {int? page, int? pageSize, String? sortBy, String? sortOrder, String? statusFilter}) async {
    final p = page ?? (sortBy != null ? 1 : state.marksPage);
    final ps = pageSize ?? state.marksPageSize;
    final sb = sortBy ?? state.marksSortBy;
    final so = sortOrder ?? state.marksSortOrder;
    final sf = statusFilter ?? state.marksStatusFilter;
    state = state.copyWith(marksPage: p, marksPageSize: ps, marksSortBy: sb, marksSortOrder: so, marksStatusFilter: sf);
    try {
      final res = await _api.listStudentMarks(
        assessmentId,
        search: state.searchQuery,
        statusFilter: sf == 'ALL' ? null : sf,
        sortBy: sb,
        sortOrder: so,
        page: p,
        pageSize: ps,
      );
      final marks = (res['items'] as List? ?? []).whereType<Map>().map((e) => RaStudentMark.fromJson(Map<String, dynamic>.from(e))).toList();
      state = state.copyWith(
        marksPayload: res,
        studentMarks: marks,
        marksTotal: int.tryParse((res['total_count'] ?? 0).toString()) ?? 0,
      );
    } catch (e) {
      state = state.copyWith(error: e.toString());
    }
  }

  Future<void> loadResultsTab({int? page, int? pageSize, String? sortBy, String? sortOrder, String? statusFilter, String? pubFilter}) async {
    state = state.copyWith(
      isLoadingTab: true,
      clearError: true,
      resultsPage: page ?? (sortBy != null ? 1 : state.resultsPage),
      resultsPageSize: pageSize ?? state.resultsPageSize,
      resultsSortBy: sortBy ?? state.resultsSortBy,
      resultsSortOrder: sortOrder ?? state.resultsSortOrder,
      resultsStatusFilter: statusFilter ?? state.resultsStatusFilter,
      resultsPubFilter: pubFilter ?? state.resultsPubFilter,
    );
    try {
      final res = await _api.listResults(
        institutionId: state.institutionId,
        academicYear: state.academicYear,
        termCode: state.termCode,
        className: state.className == 'All Classes' ? null : state.className,
        sectionName: state.sectionName == 'All' ? null : state.sectionName,
        // Overall candidate results are aggregated across all assigned subjects for the candidate
        subjectName: null,
        resultStatus: state.resultsStatusFilter == 'ALL' ? null : state.resultsStatusFilter,
        publicationFilter: state.resultsPubFilter == 'ALL' ? null : state.resultsPubFilter,
        search: state.searchQuery,
        examId: state.examId,
        sortBy: state.resultsSortBy,
        sortOrder: state.resultsSortOrder,
        page: state.resultsPage,
        pageSize: state.resultsPageSize,
      );
      final items = (res['items'] as List? ?? []).whereType<Map>().map((e) => RaResultRecord.fromJson(Map<String, dynamic>.from(e))).toList();
      state = state.copyWith(
        results: items,
        resultsTotal: int.tryParse((res['total_count'] ?? 0).toString()) ?? 0,
        resultsKpis: res['kpis'] is Map ? Map<String, dynamic>.from(res['kpis'] as Map) : const {},
        resultsCharts: {
          'grade_distribution': res['grade_distribution'] ?? const [],
          'subject_summary': res['subject_summary'] ?? const [],
          'term_trend': res['term_trend'] ?? const [],
        },
        isLoadingTab: false,
      );
    } catch (e) {
      state = state.copyWith(isLoadingTab: false, error: e.toString());
    }
  }

  Future<void> loadAnalyticsTab() async {
    state = state.copyWith(isLoadingTab: true, clearError: true);
    try {
      final data = await _api.getAnalyticsInsights(
        institutionId: state.institutionId,
        academicYear: state.academicYear,
        termCode: state.termCode,
        className: state.className == 'All Classes' ? null : state.className,
        sectionName: state.sectionName == 'All' ? null : state.sectionName,
        subjectName: state.subjectName == 'All Subjects' ? null : state.subjectName,
      );
      state = state.copyWith(analyticsData: data, isLoadingTab: false);
    } catch (e) {
      state = state.copyWith(isLoadingTab: false, error: e.toString());
    }
  }

  Future<void> loadGradebookTab({int? page, int? pageSize, String? sortBy, String? sortOrder}) async {
    state = state.copyWith(
      isLoadingTab: true,
      clearError: true,
      gradebookPage: page ?? (sortBy != null ? 1 : state.gradebookPage),
      gradebookPageSize: pageSize ?? state.gradebookPageSize,
      gradebookSortBy: sortBy ?? state.gradebookSortBy,
      gradebookSortOrder: sortOrder ?? state.gradebookSortOrder,
    );
    try {
      final data = await _api.getGradebookGrid(
        institutionId: state.institutionId,
        academicYear: state.academicYear,
        termCode: state.termCode,
        className: state.className == 'All Classes' ? null : state.className,
        sectionName: state.sectionName == 'All' ? null : state.sectionName,
        subjectName: state.subjectName == 'All Subjects' ? null : state.subjectName,
        assessmentTypeCode: state.assessmentTypeCode == 'ALL' ? null : state.assessmentTypeCode,
        search: state.searchQuery,
        sortBy: state.gradebookSortBy,
        sortOrder: state.gradebookSortOrder,
        page: state.gradebookPage,
        pageSize: state.gradebookPageSize,
      );
      state = state.copyWith(gradebookData: data, isLoadingTab: false);
    } catch (e) {
      state = state.copyWith(isLoadingTab: false, error: e.toString());
    }
  }

  void selectModerationItem(String assessmentId) {
    state = state.copyWith(selectedModerationId: assessmentId);
    loadMarksRoster(assessmentId);
  }

  Future<void> loadModerationTab({
    String? statusFilter,
    int? page,
    int? pageSize,
    String? sortBy,
    String? sortOrder,
  }) async {
    state = state.copyWith(
      isLoadingTab: true,
      clearError: true,
      moderationStatusFilter: statusFilter ?? state.moderationStatusFilter,
      moderationPage: page ?? (sortBy != null ? 1 : state.moderationPage),
      moderationPageSize: pageSize ?? state.moderationPageSize,
      moderationSortBy: sortBy ?? state.moderationSortBy,
      moderationSortOrder: sortOrder ?? state.moderationSortOrder,
    );
    try {
      final data = await _api.getModerationQueue(
        institutionId: state.institutionId,
        academicYear: state.academicYear,
        termCode: state.termCode,
        className: state.className == 'All Classes' ? null : state.className,
        sectionName: state.sectionName == 'All' ? null : state.sectionName,
        subjectName: state.subjectName == 'All Subjects' ? null : state.subjectName,
        statusFilter: state.moderationStatusFilter == 'ALL' ? null : state.moderationStatusFilter,
        search: state.searchQuery,
        sortBy: state.moderationSortBy,
        sortOrder: state.moderationSortOrder,
        page: state.moderationPage,
        pageSize: state.moderationPageSize,
      );
      final q = (data['items'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      final selId = (state.selectedModerationId != null && q.any((e) => e['id'].toString() == state.selectedModerationId))
          ? state.selectedModerationId
          : (q.isNotEmpty ? q.first['id'].toString() : null);

      state = state.copyWith(
        moderationQueue: q,
        moderationTotal: int.tryParse((data['total_count'] ?? q.length).toString()) ?? q.length,
        moderationKpis: data['kpis'] is Map ? Map<String, dynamic>.from(data['kpis'] as Map) : const {},
        moderationWorkflowStages: (data['workflow_stages'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList(),
        selectedModerationId: selId,
        isLoadingTab: false,
      );
      if (selId != null) {
        await loadMarksRoster(selId);
      }
    } catch (e) {
      state = state.copyWith(isLoadingTab: false, error: e.toString());
    }
  }

  Future<void> loadPublishTab({int? batchesPage, int? batchesPageSize, String? sortBy, String? sortOrder}) async {
    final bp = batchesPage ?? (sortBy != null ? 1 : state.publicationBatchesPage);
    final bps = batchesPageSize ?? state.publicationBatchesPageSize;
    final bsb = sortBy ?? state.publicationBatchesSortBy;
    final bso = sortOrder ?? state.publicationBatchesSortOrder;
    state = state.copyWith(
      isLoadingTab: true,
      clearError: true,
      publicationBatchesPage: bp,
      publicationBatchesPageSize: bps,
      publicationBatchesSortBy: bsb,
      publicationBatchesSortOrder: bso,
    );
    try {
      final futures = await Future.wait([
        _api.validatePublication(
          academicYear: state.academicYear,
          termCode: state.termCode,
          className: state.className == 'All Classes' ? null : state.className,
          sectionName: state.sectionName == 'All' ? null : state.sectionName,
        ),
        _api.listPublicationBatches(
          academicYear: state.academicYear,
          sortBy: bsb,
          sortOrder: bso,
          page: bp,
          pageSize: bps,
        ),
      ]);
      final val = futures[0];
      final batchesRes = futures[1];
      final batchesList = (batchesRes['items'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      state = state.copyWith(
        publicationValidation: val,
        publicationBatches: batchesList,
        publicationBatchesTotal: int.tryParse((batchesRes['total_count'] ?? batchesList.length).toString()) ?? batchesList.length,
        publicationKpis: batchesRes['kpis'] is Map ? Map<String, dynamic>.from(batchesRes['kpis'] as Map) : const {},
        isLoadingTab: false,
      );
    } catch (e) {
      state = state.copyWith(isLoadingTab: false, error: e.toString());
    }
  }

  void selectRevaluationRequest(String requestId) {
    state = state.copyWith(selectedRevalId: requestId);
  }

  Future<void> loadRevaluationTab({
    int? page,
    int? pageSize,
    String? typeFilter,
    String? statusFilter,
    String? sortBy,
    String? sortOrder,
  }) async {
    state = state.copyWith(
      isLoadingTab: true,
      clearError: true,
      revalPage: page ?? (sortBy != null ? 1 : state.revalPage),
      revalPageSize: pageSize ?? state.revalPageSize,
      revalTypeFilter: typeFilter ?? state.revalTypeFilter,
      revalStatusFilter: statusFilter ?? state.revalStatusFilter,
      revalSortBy: sortBy ?? state.revalSortBy,
      revalSortOrder: sortOrder ?? state.revalSortOrder,
    );
    try {
      final data = await _api.listRevaluationRequests(
        academicYear: state.academicYear,
        termCode: state.termCode,
        className: state.className == 'All Classes' ? null : state.className,
        sectionName: state.sectionName == 'All' ? null : state.sectionName,
        subjectName: state.subjectName == 'All Subjects' ? null : state.subjectName,
        requestType: state.revalTypeFilter == 'ALL' ? null : state.revalTypeFilter,
        status: state.revalStatusFilter == 'ALL' ? null : state.revalStatusFilter,
        search: state.searchQuery,
        sortBy: state.revalSortBy,
        sortOrder: state.revalSortOrder,
        page: state.revalPage,
        pageSize: state.revalPageSize,
      );
      final items = (data['items'] as List? ?? []).whereType<Map>().map((e) => RaRevaluationRequest.fromJson(Map<String, dynamic>.from(e))).toList();
      final selId = (state.selectedRevalId != null && items.any((r) => r.id == state.selectedRevalId))
          ? state.selectedRevalId
          : (items.isNotEmpty ? items.first.id : null);
      state = state.copyWith(
        revaluationRequests: items,
        revalTotal: int.tryParse((data['total_count'] ?? 0).toString()) ?? 0,
        revalKpis: data['kpis'] is Map ? Map<String, dynamic>.from(data['kpis'] as Map) : const {},
        revalCharts: {'by_type': data['by_type'] ?? const [], 'by_status': data['by_status'] ?? const []},
        selectedRevalId: selId,
        isLoadingTab: false,
      );
    } catch (e) {
      state = state.copyWith(isLoadingTab: false, error: e.toString());
    }
  }

  Future<void> loadAuditLogsTab({int? page, int? pageSize, String? category, String? status, String? sortBy, String? sortOrder}) async {
    final ap = page ?? (sortBy != null ? 1 : state.auditPage);
    final aps = pageSize ?? state.auditPageSize;
    final asb = sortBy ?? state.auditSortBy;
    final aso = sortOrder ?? state.auditSortOrder;
    state = state.copyWith(isLoadingTab: true, clearError: true, auditPage: ap, auditPageSize: aps, auditSortBy: asb, auditSortOrder: aso);
    try {
      final res = await _api.listAuditLogs(
        search: state.searchQuery,
        category: (category == null || category == 'ALL') ? null : category,
        status: (status == null || status == 'ALL') ? null : status,
        sortBy: asb,
        sortOrder: aso,
        page: ap,
        pageSize: aps,
      );
      state = state.copyWith(auditLogsData: res, isLoadingTab: false);
    } catch (e) {
      state = state.copyWith(isLoadingTab: false, error: e.toString());
    }
  }

  Future<void> loadSettingsSubTab(int subTab) async {
    state = state.copyWith(isLoadingTab: true, clearError: true);
    try {
      if (subTab == 1) {
        final opts = await _api.getFilterOptions(institutionId: state.institutionId);
        state = state.copyWith(filterOptions: opts, isLoadingTab: false);
      } else if (subTab == 2) {
        final res = await _api.listWeightageRules(academicYear: state.academicYear);
        state = state.copyWith(
          weightageRules: (res['items'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList(),
          totalWeightage: double.tryParse((res['total_included_weightage'] ?? 0).toString()) ?? 0.0,
          isLoadingTab: false,
        );
      } else if (subTab == 3) {
        final res = await _api.listGradingSchemes();
        state = state.copyWith(
          gradingSchemes: (res['items'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList(),
          isLoadingTab: false,
        );
      } else if (subTab == 7) {
        final res = await _api.listRemedialData();
        state = state.copyWith(remedialData: res, isLoadingTab: false);
      } else if (subTab == 8) {
        final res = await _api.listNotificationRules();
        state = state.copyWith(
          notificationRules: (res['items'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList(),
          notificationStats: res['delivery_stats'] is Map ? Map<String, dynamic>.from(res['delivery_stats'] as Map) : const {},
          isLoadingTab: false,
        );
      } else if (subTab == 9) {
        final res = await _api.listRoleScopes();
        state = state.copyWith(
          roleScopes: (res['items'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList(),
          isLoadingTab: false,
        );
      } else if (subTab == 10) {
        final res = await _api.listAuditLogs(
          search: state.searchQuery,
          sortBy: state.auditSortBy,
          sortOrder: state.auditSortOrder,
          page: state.auditPage,
          pageSize: state.auditPageSize,
        );
        state = state.copyWith(auditLogsData: res, isLoadingTab: false);
      } else {
        final opts = await _api.getFilterOptions(institutionId: state.institutionId);
        state = state.copyWith(filterOptions: opts, isLoadingTab: false);
      }
    } catch (e) {
      state = state.copyWith(isLoadingTab: false, error: e.toString());
    }
  }
}

final resultsAssessmentProvider = StateNotifierProvider<ResultsAssessmentNotifier, ResultsAssessmentState>((ref) {
  return ResultsAssessmentNotifier();
});
