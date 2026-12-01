import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'studio_api_service.dart';
import 'studio_models.dart';

enum StudioAutosaveStatus { idle, saving, saved, error, conflict }

class StudioTabMeta {
  final String label;
  final String subtitle;
  const StudioTabMeta(this.label, this.subtitle);
}

const kStudioTabs = [
  StudioTabMeta('Template Library',
      'Browse, create, clone, import, export and organize templates'),
  StudioTabMeta('Template Builder',
      'Visual drag-and-drop report card & academic document studio'),
  StudioTabMeta('Theme Studio',
      'Design and apply custom institutional color & typography themes'),
  StudioTabMeta('Layout & Components',
      'Manage page geometry, headers, footers & reusable blocks'),
  StudioTabMeta(
      'Data Binding', 'Connect ERP student, exam, marks and attendance fields'),
  StudioTabMeta('Template Assignment',
      'Assign templates by class, section, exam, programme & priority'),
  StudioTabMeta('Version History',
      'Track revisions, visually compare changes and restore versions'),
  StudioTabMeta('Approval & Publishing',
      'Run preflight checks, approve workflows and publish templates'),
  StudioTabMeta('Print & PDF Settings',
      'Configure PDF output rules & run background bulk generation'),
  StudioTabMeta('Template Analytics',
      'Track template adoption, PDF generation success rates & metrics'),
  StudioTabMeta('Template Settings',
      'Manage institutional defaults, verification QR & portal rules'),
];

class StudioState {
  final int activeStudioTab;
  final bool isFullScreen;
  final bool isLoading;
  final bool isBusy;
  final String? error;

  // Lookups & Library
  final Map<String, dynamic> lookups;
  final List<Map<String, dynamic>> templates;
  final int templatesTotal;
  final int templatesPage;
  final int templatesPageSize;
  final Map<String, dynamic> libraryKpis;
  final String libSearch;
  final String libCategory;
  final String libStatus;
  final String libTier;
  final bool libFavoritesOnly;
  final bool libIncludeArchived;
  final String libSortBy;
  final String libSortOrder;
  final bool libGridView;

  // Active Template & Builder
  final Map<String, dynamic>? activeTemplate;
  final Map<String, dynamic>? activeSchema;
  final int activePageIndex;
  final Set<String> selectedComponentIds;
  final List<Map<String, dynamic>> clipboardComponents;
  final String? editingTextComponentId;
  final List<Map<String, dynamic>> undoStack;
  final List<Map<String, dynamic>> redoStack;
  final double zoom;
  final bool showGrid;
  final bool snapToGrid;
  final bool showRuler;
  final bool showGuides;
  final String previewDevice; // desktop, tablet, mobile
  final bool previewUseRealStudent;
  final String? previewResultId;
  final Map<String, dynamic> previewSampleDetail;
  final Map<String, dynamic> previewResolvedFields;

  // Autosave & Concurrency
  final StudioAutosaveStatus autosaveStatus;
  final DateTime? lastSavedAt;
  final bool hasUnsavedChanges;
  final String? conflictMessage;

  // Detail & Modules
  final List<Map<String, dynamic>> activeVersions;
  final List<Map<String, dynamic>> activeApprovals;
  final List<Map<String, dynamic>> activeTemplateAssignments;
  final List<Map<String, dynamic>> themes;
  final List<Map<String, dynamic>> reusableBlocks;
  final List<Map<String, dynamic>> assignments;
  final List<Map<String, dynamic>> documentJobs;
  final Map<String, dynamic> analytics;
  final Map<String, dynamic> templateSettings;
  final Map<String, dynamic> printPdfSettings;

  const StudioState({
    this.activeStudioTab = 0,
    this.isFullScreen = false,
    this.isLoading = false,
    this.isBusy = false,
    this.error,
    this.lookups = const {},
    this.templates = const [],
    this.templatesTotal = 0,
    this.templatesPage = 1,
    this.templatesPageSize = 12,
    this.libraryKpis = const {},
    this.libSearch = '',
    this.libCategory = 'ALL',
    this.libStatus = 'ALL',
    this.libTier = 'ALL',
    this.libFavoritesOnly = false,
    this.libIncludeArchived = false,
    this.libSortBy = 'updated_at',
    this.libSortOrder = 'desc',
    this.libGridView = true,
    this.activeTemplate,
    this.activeSchema,
    this.activePageIndex = 0,
    this.selectedComponentIds = const {},
    this.clipboardComponents = const [],
    this.editingTextComponentId,
    this.undoStack = const [],
    this.redoStack = const [],
    this.zoom = 0.85,
    this.showGrid = true,
    this.snapToGrid = true,
    this.showRuler = true,
    this.showGuides = true,
    this.previewDevice = 'desktop',
    this.previewUseRealStudent = false,
    this.previewResultId,
    this.previewSampleDetail = const {},
    this.previewResolvedFields = const {},
    this.autosaveStatus = StudioAutosaveStatus.idle,
    this.lastSavedAt,
    this.hasUnsavedChanges = false,
    this.conflictMessage,
    this.activeVersions = const [],
    this.activeApprovals = const [],
    this.activeTemplateAssignments = const [],
    this.themes = const [],
    this.reusableBlocks = const [],
    this.assignments = const [],
    this.documentJobs = const [],
    this.analytics = const {},
    this.templateSettings = const {},
    this.printPdfSettings = const {},
  });

  List<Map<String, dynamic>> get activePages {
    final pgs = activeSchema?['pages'];
    if (pgs is List) {
      return pgs
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
    return const [];
  }

  Map<String, dynamic>? get currentPage {
    final pgs = activePages;
    if (pgs.isEmpty) return null;
    final idx = activePageIndex.clamp(0, pgs.length - 1);
    return pgs[idx];
  }

  List<Map<String, dynamic>> get currentPageComponents {
    final pg = currentPage;
    if (pg == null) return const [];
    final raw = pg['components'];
    if (raw is List) {
      return raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList()
        ..sort((a, b) => (int.tryParse('${a['z_index'] ?? 1}') ?? 1)
            .compareTo(int.tryParse('${b['z_index'] ?? 1}') ?? 1));
    }
    return const [];
  }

  Map<String, dynamic>? get primarySelectedComponent {
    if (selectedComponentIds.isEmpty) return null;
    final firstId = selectedComponentIds.first;
    return currentPageComponents
        .where((c) => '${c['id']}' == firstId)
        .firstOrNull;
  }

  StudioState copyWith({
    int? activeStudioTab,
    bool? isFullScreen,
    bool? isLoading,
    bool? isBusy,
    String? error,
    bool clearError = false,
    Map<String, dynamic>? lookups,
    List<Map<String, dynamic>>? templates,
    int? templatesTotal,
    int? templatesPage,
    int? templatesPageSize,
    Map<String, dynamic>? libraryKpis,
    String? libSearch,
    String? libCategory,
    String? libStatus,
    String? libTier,
    bool? libFavoritesOnly,
    bool? libIncludeArchived,
    String? libSortBy,
    String? libSortOrder,
    bool? libGridView,
    Map<String, dynamic>? activeTemplate,
    Map<String, dynamic>? activeSchema,
    int? activePageIndex,
    Set<String>? selectedComponentIds,
    List<Map<String, dynamic>>? clipboardComponents,
    String? editingTextComponentId,
    bool clearEditingText = false,
    List<Map<String, dynamic>>? undoStack,
    List<Map<String, dynamic>>? redoStack,
    double? zoom,
    bool? showGrid,
    bool? snapToGrid,
    bool? showRuler,
    bool? showGuides,
    String? previewDevice,
    bool? previewUseRealStudent,
    String? previewResultId,
    Map<String, dynamic>? previewSampleDetail,
    Map<String, dynamic>? previewResolvedFields,
    StudioAutosaveStatus? autosaveStatus,
    DateTime? lastSavedAt,
    bool? hasUnsavedChanges,
    String? conflictMessage,
    bool clearConflict = false,
    List<Map<String, dynamic>>? activeVersions,
    List<Map<String, dynamic>>? activeApprovals,
    List<Map<String, dynamic>>? activeTemplateAssignments,
    List<Map<String, dynamic>>? themes,
    List<Map<String, dynamic>>? reusableBlocks,
    List<Map<String, dynamic>>? assignments,
    List<Map<String, dynamic>>? documentJobs,
    Map<String, dynamic>? analytics,
    Map<String, dynamic>? templateSettings,
    Map<String, dynamic>? printPdfSettings,
  }) {
    return StudioState(
      activeStudioTab: activeStudioTab ?? this.activeStudioTab,
      isFullScreen: isFullScreen ?? this.isFullScreen,
      isLoading: isLoading ?? this.isLoading,
      isBusy: isBusy ?? this.isBusy,
      error: clearError ? null : (error ?? this.error),
      lookups: lookups ?? this.lookups,
      templates: templates ?? this.templates,
      templatesTotal: templatesTotal ?? this.templatesTotal,
      templatesPage: templatesPage ?? this.templatesPage,
      templatesPageSize: templatesPageSize ?? this.templatesPageSize,
      libraryKpis: libraryKpis ?? this.libraryKpis,
      libSearch: libSearch ?? this.libSearch,
      libCategory: libCategory ?? this.libCategory,
      libStatus: libStatus ?? this.libStatus,
      libTier: libTier ?? this.libTier,
      libFavoritesOnly: libFavoritesOnly ?? this.libFavoritesOnly,
      libIncludeArchived: libIncludeArchived ?? this.libIncludeArchived,
      libSortBy: libSortBy ?? this.libSortBy,
      libSortOrder: libSortOrder ?? this.libSortOrder,
      libGridView: libGridView ?? this.libGridView,
      activeTemplate: activeTemplate ?? this.activeTemplate,
      activeSchema: activeSchema ?? this.activeSchema,
      activePageIndex: activePageIndex ?? this.activePageIndex,
      selectedComponentIds: selectedComponentIds ?? this.selectedComponentIds,
      clipboardComponents: clipboardComponents ?? this.clipboardComponents,
      editingTextComponentId: clearEditingText
          ? null
          : (editingTextComponentId ?? this.editingTextComponentId),
      undoStack: undoStack ?? this.undoStack,
      redoStack: redoStack ?? this.redoStack,
      zoom: zoom ?? this.zoom,
      showGrid: showGrid ?? this.showGrid,
      snapToGrid: snapToGrid ?? this.snapToGrid,
      showRuler: showRuler ?? this.showRuler,
      showGuides: showGuides ?? this.showGuides,
      previewDevice: previewDevice ?? this.previewDevice,
      previewUseRealStudent:
          previewUseRealStudent ?? this.previewUseRealStudent,
      previewResultId: previewResultId ?? this.previewResultId,
      previewSampleDetail: previewSampleDetail ?? this.previewSampleDetail,
      previewResolvedFields:
          previewResolvedFields ?? this.previewResolvedFields,
      autosaveStatus: autosaveStatus ?? this.autosaveStatus,
      lastSavedAt: lastSavedAt ?? this.lastSavedAt,
      hasUnsavedChanges: hasUnsavedChanges ?? this.hasUnsavedChanges,
      conflictMessage:
          clearConflict ? null : (conflictMessage ?? this.conflictMessage),
      activeVersions: activeVersions ?? this.activeVersions,
      activeApprovals: activeApprovals ?? this.activeApprovals,
      activeTemplateAssignments:
          activeTemplateAssignments ?? this.activeTemplateAssignments,
      themes: themes ?? this.themes,
      reusableBlocks: reusableBlocks ?? this.reusableBlocks,
      assignments: assignments ?? this.assignments,
      documentJobs: documentJobs ?? this.documentJobs,
      analytics: analytics ?? this.analytics,
      templateSettings: templateSettings ?? this.templateSettings,
      printPdfSettings: printPdfSettings ?? this.printPdfSettings,
    );
  }
}

class StudioNotifier extends StateNotifier<StudioState> {
  StudioNotifier() : super(const StudioState());

  final _api = StudioApiService.instance;
  Timer? _autosaveTimer;
  Timer? _searchTimer;
  Timer? _jobPoller;

  @override
  void dispose() {
    _autosaveTimer?.cancel();
    _searchTimer?.cancel();
    _jobPoller?.cancel();
    super.dispose();
  }

  Future<void> initialize({String? institutionId}) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final results = await Future.wait([
        _api.getLookups(institutionId: institutionId),
        _api.listTemplates(
            institutionId: institutionId,
            page: 1,
            pageSize: state.templatesPageSize),
        _api.listThemes(),
        _api.listBlocks(),
        _api.previewBindings(),
      ]);
      final lookups = results[0];
      final lib = results[1];
      final thRes = results[2];
      final blkRes = results[3];
      final prevRes = results[4];

      final tpls = (lib['items'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final defTpl = tpls.where((t) => t['is_default'] == true).firstOrNull ??
          tpls.firstOrNull;

      state = state.copyWith(
        isLoading: false,
        lookups: lookups,
        templates: tpls,
        templatesTotal:
            int.tryParse('${lib['total_count'] ?? tpls.length}') ?? tpls.length,
        libraryKpis: lib['kpis'] is Map
            ? Map<String, dynamic>.from(lib['kpis'] as Map)
            : const {},
        themes: (thRes['items'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
        reusableBlocks: (blkRes['items'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
        previewSampleDetail: prevRes['detail'] is Map
            ? Map<String, dynamic>.from(prevRes['detail'] as Map)
            : const {},
        previewResolvedFields: prevRes['resolved_fields'] is Map
            ? Map<String, dynamic>.from(prevRes['resolved_fields'] as Map)
            : const {},
      );

      if (defTpl != null && state.activeTemplate == null) {
        await openTemplateInBuilder('${defTpl['id']}',
            switchToBuilderTab: false);
      }
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  void setTab(int idx) {
    state =
        state.copyWith(activeStudioTab: idx.clamp(0, kStudioTabs.length - 1));
    loadCurrentTab();
  }

  void toggleFullScreen([bool? force]) {
    state = state.copyWith(isFullScreen: force ?? !state.isFullScreen);
  }

  Future<void> loadCurrentTab() async {
    switch (state.activeStudioTab) {
      case 0:
        await loadTemplates();
        break;
      case 1:
        if (state.previewResolvedFields.isEmpty) {
          await refreshPreviewData();
        }
        break;
      case 2:
        await loadThemes();
        break;
      case 3:
        await loadBlocks();
        break;
      case 4:
        await refreshPreviewData();
        break;
      case 5:
        await loadAssignments();
        break;
      case 6:
      case 7:
        if (state.activeTemplate != null) {
          await openTemplateInBuilder('${state.activeTemplate!['id']}',
              switchToBuilderTab: false);
        }
        break;
      case 8:
        await Future.wait([loadSettings(), loadDocumentJobs()]);
        break;
      case 9:
        await loadAnalytics();
        break;
      case 10:
        await loadSettings();
        break;
    }
  }

  // ── Library Actions ────────────────────────────────────────────────────────
  void updateLibraryFilters({
    String? search,
    String? category,
    String? status,
    String? tier,
    bool? favoritesOnly,
    bool? includeArchived,
    String? sortBy,
    String? sortOrder,
    int? page,
    int? pageSize,
  }) {
    state = state.copyWith(
      libSearch: search ?? state.libSearch,
      libCategory: category ?? state.libCategory,
      libStatus: status ?? state.libStatus,
      libTier: tier ?? state.libTier,
      libFavoritesOnly: favoritesOnly ?? state.libFavoritesOnly,
      libIncludeArchived: includeArchived ?? state.libIncludeArchived,
      libSortBy: sortBy ?? state.libSortBy,
      libSortOrder: sortOrder ?? state.libSortOrder,
      templatesPage: page ?? 1,
      templatesPageSize: pageSize ?? state.templatesPageSize,
    );
    if (search != null) {
      _searchTimer?.cancel();
      _searchTimer = Timer(const Duration(milliseconds: 300), loadTemplates);
    } else {
      loadTemplates();
    }
  }

  void toggleLibraryViewMode() {
    state = state.copyWith(libGridView: !state.libGridView);
  }

  Future<void> loadTemplates({String? institutionId}) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final res = await _api.listTemplates(
        institutionId: institutionId,
        search: state.libSearch,
        category: state.libCategory == 'ALL' ? null : state.libCategory,
        status: state.libStatus == 'ALL' ? null : state.libStatus,
        tier: state.libTier == 'ALL' ? null : state.libTier,
        favoritesOnly: state.libFavoritesOnly,
        includeArchived: state.libIncludeArchived,
        sortBy: state.libSortBy,
        sortOrder: state.libSortOrder,
        page: state.templatesPage,
        pageSize: state.templatesPageSize,
      );
      state = state.copyWith(
        isLoading: false,
        templates: (res['items'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
        templatesTotal: int.tryParse('${res['total_count'] ?? 0}') ?? 0,
        libraryKpis: res['kpis'] is Map
            ? Map<String, dynamic>.from(res['kpis'] as Map)
            : const {},
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  Future<void> openTemplateInBuilder(String templateId,
      {bool switchToBuilderTab = true}) async {
    state = state.copyWith(isBusy: true, clearError: true, clearConflict: true);
    try {
      final det = await _api.getTemplateDetail(templateId);
      final tpl = Map<String, dynamic>.from(det['template'] as Map);
      final rawSchema = tpl['document_schema'] is Map
          ? Map<String, dynamic>.from(tpl['document_schema'] as Map)
          : <String, dynamic>{};
      state = state.copyWith(
        isBusy: false,
        activeTemplate: tpl,
        activeSchema: deepCloneMap(rawSchema),
        activePageIndex: 0,
        selectedComponentIds: const {},
        clearEditingText: true,
        undoStack: const [],
        redoStack: const [],
        hasUnsavedChanges: false,
        autosaveStatus: StudioAutosaveStatus.idle,
        activeVersions: (det['versions'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
        activeApprovals: (det['approvals'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
        activeTemplateAssignments: (det['assignments'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
        activeStudioTab: switchToBuilderTab ? 1 : state.activeStudioTab,
      );
    } catch (e) {
      state = state.copyWith(isBusy: false, error: e.toString());
    }
  }

  Future<Map<String, dynamic>?> createNewTemplate(
      Map<String, dynamic> wizardPayload) async {
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final saved = await _api.saveTemplate(wizardPayload);
      await loadTemplates();
      if (saved['id'] != null) {
        await openTemplateInBuilder('${saved['id']}', switchToBuilderTab: true);
      }
      state = state.copyWith(isBusy: false);
      return saved;
    } catch (e) {
      state = state.copyWith(isBusy: false, error: e.toString());
      return null;
    }
  }

  Future<void> toggleFavorite(String id, bool val) async {
    await _api.toggleFavorite(id, val);
    await loadTemplates();
  }

  Future<void> archiveTemplate(String id) async {
    state = state.copyWith(isBusy: true);
    try {
      await _api.archiveTemplate(id);
      await loadTemplates();
    } finally {
      state = state.copyWith(isBusy: false);
    }
  }

  Future<void> restoreTemplate(String id) async {
    state = state.copyWith(isBusy: true);
    try {
      await _api.restoreTemplate(id);
      await loadTemplates();
    } finally {
      state = state.copyWith(isBusy: false);
    }
  }

  Future<void> deleteTemplate(String id) async {
    await _api.deleteTemplate(id);
    await loadTemplates();
  }

  // ── Visual Builder Canvas Mutations + Undo/Redo + Debounced Autosave ───────
  void _commitSchemaChange(Map<String, dynamic> newSchema,
      {bool recordUndo = true}) {
    final undo = [...state.undoStack];
    if (recordUndo && state.activeSchema != null) {
      undo.add(deepCloneMap(state.activeSchema!));
      if (undo.length > 40) undo.removeAt(0);
    }
    state = state.copyWith(
      activeSchema: newSchema,
      undoStack: undo,
      redoStack: recordUndo ? const [] : state.redoStack,
      hasUnsavedChanges: true,
      autosaveStatus: StudioAutosaveStatus.idle,
    );
    _scheduleAutosave();
  }

  void _scheduleAutosave() {
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(const Duration(milliseconds: 2400), () {
      if (state.hasUnsavedChanges &&
          state.activeTemplate != null &&
          state.activeSchema != null) {
        saveBuilderTemplate(
            createVersion: false, changeSummary: 'Autosaved layout adjustment');
      }
    });
  }

  Future<bool> saveBuilderTemplate(
      {bool createVersion = true,
      String? changeSummary,
      bool forceOverwrite = false}) async {
    final tpl = state.activeTemplate;
    final sch = state.activeSchema;
    if (tpl == null || sch == null) return false;
    _autosaveTimer?.cancel();

    state = state.copyWith(
        autosaveStatus: StudioAutosaveStatus.saving, clearConflict: true);
    try {
      final payload = <String, dynamic>{
        'id': tpl['id'],
        'template_name': tpl['template_name'],
        'report_type': tpl['report_type'],
        'document_category': tpl['document_category'],
        'paper_size': sch['paper_size'] ?? tpl['paper_size'],
        'layout': sch['orientation'] ?? tpl['layout'],
        'theme_id': tpl['theme_id'],
        'branding_config': tpl['branding_config'],
        'content_options': tpl['content_options'],
        'custom_settings': {
          ...(tpl['custom_settings'] is Map
              ? tpl['custom_settings'] as Map
              : {}),
          'studio_designed': true
        },
        'document_schema': sch,
        'create_version': createVersion,
        'change_summary': changeSummary ??
            (createVersion ? 'Saved explicit Studio revision' : 'Autosave'),
        if (!forceOverwrite && tpl['lock_version'] != null)
          'lock_version': tpl['lock_version'],
      };
      final saved = await _api.saveTemplate(payload);
      state = state.copyWith(
        activeTemplate: saved,
        hasUnsavedChanges: false,
        autosaveStatus: StudioAutosaveStatus.saved,
        lastSavedAt: DateTime.now(),
      );
      if (createVersion && saved['id'] != null) {
        final det = await _api.getTemplateDetail('${saved['id']}');
        state = state.copyWith(
          activeVersions: (det['versions'] as List? ?? [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList(),
        );
      }
      return true;
    } catch (e) {
      final msg = e.toString();
      if (msg.contains('409') || msg.contains('CONFLICT_LOCK_VERSION')) {
        state = state.copyWith(
            autosaveStatus: StudioAutosaveStatus.conflict,
            conflictMessage: msg);
      } else {
        state = state.copyWith(
            autosaveStatus: StudioAutosaveStatus.error, error: msg);
      }
      return false;
    }
  }

  void undo() {
    if (state.undoStack.isEmpty || state.activeSchema == null) return;
    final prev = state.undoStack.last;
    final newUndo = state.undoStack.sublist(0, state.undoStack.length - 1);
    final newRedo = [...state.redoStack, deepCloneMap(state.activeSchema!)];
    state = state.copyWith(
      activeSchema: prev,
      undoStack: newUndo,
      redoStack: newRedo,
      hasUnsavedChanges: true,
      selectedComponentIds: const {},
    );
    _scheduleAutosave();
  }

  void redo() {
    if (state.redoStack.isEmpty || state.activeSchema == null) return;
    final next = state.redoStack.last;
    final newRedo = state.redoStack.sublist(0, state.redoStack.length - 1);
    final newUndo = [...state.undoStack, deepCloneMap(state.activeSchema!)];
    state = state.copyWith(
      activeSchema: next,
      undoStack: newUndo,
      redoStack: newRedo,
      hasUnsavedChanges: true,
      selectedComponentIds: const {},
    );
    _scheduleAutosave();
  }

  void updateTemplateMetadata(
      {String? templateName, String? reportType, String? documentCategory}) {
    if (state.activeTemplate == null) return;
    final upd = Map<String, dynamic>.from(state.activeTemplate!);
    if (templateName != null) upd['template_name'] = templateName;
    if (reportType != null) upd['report_type'] = reportType;
    if (documentCategory != null) upd['document_category'] = documentCategory;
    state = state.copyWith(activeTemplate: upd, hasUnsavedChanges: true);
    _scheduleAutosave();
  }

  void setCanvasControls({
    double? zoom,
    bool? showGrid,
    bool? snapToGrid,
    bool? showRuler,
    bool? showGuides,
    String? previewDevice,
  }) {
    state = state.copyWith(
      zoom: zoom?.clamp(0.45, 2.0) ?? state.zoom,
      showGrid: showGrid ?? state.showGrid,
      snapToGrid: snapToGrid ?? state.snapToGrid,
      showRuler: showRuler ?? state.showRuler,
      showGuides: showGuides ?? state.showGuides,
      previewDevice: previewDevice ?? state.previewDevice,
    );
  }

  void selectComponent(String? id, {bool additive = false}) {
    if (id == null) {
      state = state
          .copyWith(selectedComponentIds: const {}, clearEditingText: true);
      return;
    }
    final next = additive ? {...state.selectedComponentIds} : <String>{};
    if (additive && next.contains(id)) {
      next.remove(id);
    } else {
      next.add(id);
    }
    state = state.copyWith(selectedComponentIds: next, clearEditingText: true);
  }

  void startInlineTextEdit(String componentId) {
    state = state.copyWith(
        selectedComponentIds: {componentId},
        editingTextComponentId: componentId);
  }

  void stopInlineTextEdit() {
    state = state.copyWith(clearEditingText: true);
  }

  void addComponentFromMeta(StudioComponentMeta meta, {double? x, double? y}) {
    if (state.activeSchema == null) return;
    final sch = deepCloneMap(state.activeSchema!);
    final pgs = (sch['pages'] as List).cast<Map<String, dynamic>>();
    final idx = state.activePageIndex.clamp(0, pgs.length - 1);
    final comps = (pgs[idx]['components'] as List).cast<Map<String, dynamic>>();

    final maxY = comps.isEmpty
        ? 24.0
        : comps
                .map((c) =>
                    ((c['y'] as num?)?.toDouble() ?? 0) +
                    ((c['h'] as num?)?.toDouble() ?? 0))
                .reduce((a, b) => a > b ? a : b) +
            12;
    final docH = (sch['height_px'] as num?)?.toDouble() ?? 1123.0;
    final docW = (sch['width_px'] as num?)?.toDouble() ?? 794.0;
    final targetX =
        (x ?? 24.0).clamp(0.0, (docW - meta.defaultW).clamp(0.0, docW));
    final targetY = (y ?? (maxY > docH - 60 ? 36.0 : maxY))
        .clamp(0.0, (docH - 40).clamp(0.0, docH));
    final zMax = comps.isEmpty
        ? 1
        : comps
                .map((c) => int.tryParse('${c['z_index'] ?? 1}') ?? 1)
                .reduce((a, b) => a > b ? a : b) +
            1;

    final inst = meta.instantiate(
        x: state.snapToGrid ? (targetX / 8).round() * 8.0 : targetX,
        y: state.snapToGrid ? (targetY / 8).round() * 8.0 : targetY,
        zIndex: zMax);
    comps.add(inst);
    pgs[idx]['components'] = comps;
    sch['pages'] = pgs;
    _commitSchemaChange(sch);
    state = state.copyWith(selectedComponentIds: {'${inst['id']}'});
  }

  void insertReusableBlock(Map<String, dynamic> block) {
    if (state.activeSchema == null) return;
    final sch = deepCloneMap(state.activeSchema!);
    final pgs = (sch['pages'] as List).cast<Map<String, dynamic>>();
    final idx = state.activePageIndex.clamp(0, pgs.length - 1);
    final comps = (pgs[idx]['components'] as List).cast<Map<String, dynamic>>();
    final rawList = (block['block_schema'] as List? ?? []);
    final baseY = comps.isEmpty
        ? 40.0
        : comps
                .map((c) =>
                    ((c['y'] as num?)?.toDouble() ?? 0) +
                    ((c['h'] as num?)?.toDouble() ?? 0))
                .reduce((a, b) => a > b ? a : b) +
            14;
    final newIds = <String>{};
    final gid = 'grp_${DateTime.now().millisecondsSinceEpoch}';

    double? minBlockY;
    for (final raw in rawList.whereType<Map>()) {
      final y = (raw['y'] as num?)?.toDouble() ?? 0;
      if (minBlockY == null || y < minBlockY) minBlockY = y;
    }

    for (final raw in rawList.whereType<Map>()) {
      final c = deepCloneMap(Map<String, dynamic>.from(raw));
      final cid =
          'cmp_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}_${newIds.length}';
      c['id'] = cid;
      c['group_id'] = gid;
      c['y'] = baseY + (((c['y'] as num?)?.toDouble() ?? 0) - (minBlockY ?? 0));
      comps.add(c);
      newIds.add(cid);
    }
    pgs[idx]['components'] = comps;
    sch['pages'] = pgs;
    _commitSchemaChange(sch);
    state = state.copyWith(selectedComponentIds: newIds);
  }

  void updateComponent(String id,
      Map<String, dynamic> Function(Map<String, dynamic> curr) updater,
      {bool snap = false}) {
    if (state.activeSchema == null) return;
    final sch = deepCloneMap(state.activeSchema!);
    final pgs = (sch['pages'] as List).cast<Map<String, dynamic>>();
    final idx = state.activePageIndex.clamp(0, pgs.length - 1);
    final comps = (pgs[idx]['components'] as List).cast<Map<String, dynamic>>();
    for (int i = 0; i < comps.length; i++) {
      if ('${comps[i]['id']}' == id) {
        final next = updater(deepCloneMap(comps[i]));
        if (snap && state.snapToGrid) {
          next['x'] =
              (((next['x'] as num?)?.toDouble() ?? 0) / 8.0).round() * 8.0;
          next['y'] =
              (((next['y'] as num?)?.toDouble() ?? 0) / 8.0).round() * 8.0;
        }
        comps[i] = next;
        break;
      }
    }
    pgs[idx]['components'] = comps;
    sch['pages'] = pgs;
    _commitSchemaChange(sch);
  }

  void deleteSelectedComponents({bool forceUnlock = false}) {
    if (state.activeSchema == null || state.selectedComponentIds.isEmpty) {
      return;
    }
    final sch = deepCloneMap(state.activeSchema!);
    final pgs = (sch['pages'] as List).cast<Map<String, dynamic>>();
    final idx = state.activePageIndex.clamp(0, pgs.length - 1);
    final comps = (pgs[idx]['components'] as List).cast<Map<String, dynamic>>();
    comps.removeWhere((c) =>
        state.selectedComponentIds.contains('${c['id']}') &&
        (forceUnlock || c['locked'] != true));
    pgs[idx]['components'] = comps;
    sch['pages'] = pgs;
    _commitSchemaChange(sch);
    state =
        state.copyWith(selectedComponentIds: const {}, clearEditingText: true);
  }

  void deleteComponentById(String id) {
    if (state.activeSchema == null) return;
    final sch = deepCloneMap(state.activeSchema!);
    final pgs = (sch['pages'] as List).cast<Map<String, dynamic>>();
    final idx = state.activePageIndex.clamp(0, pgs.length - 1);
    final comps = (pgs[idx]['components'] as List).cast<Map<String, dynamic>>();
    comps.removeWhere((c) => '${c['id']}' == id);
    pgs[idx]['components'] = comps;
    sch['pages'] = pgs;
    _commitSchemaChange(sch);
    final nextSel = {...state.selectedComponentIds}..remove(id);
    state = state.copyWith(
      selectedComponentIds: nextSel,
      clearEditingText: state.editingTextComponentId == id,
    );
  }

  void duplicateSelectedComponents() {
    if (state.activeSchema == null || state.selectedComponentIds.isEmpty) {
      return;
    }
    final sch = deepCloneMap(state.activeSchema!);
    final pgs = (sch['pages'] as List).cast<Map<String, dynamic>>();
    final idx = state.activePageIndex.clamp(0, pgs.length - 1);
    final comps = (pgs[idx]['components'] as List).cast<Map<String, dynamic>>();
    final added = <String>{};
    for (final c in comps
        .where((x) => state.selectedComponentIds.contains('${x['id']}'))
        .toList()) {
      final copy = deepCloneMap(c);
      final newId =
          'cmp_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}_${added.length}';
      copy['id'] = newId;
      copy['x'] = ((copy['x'] as num?)?.toDouble() ?? 0) + 18;
      copy['y'] = ((copy['y'] as num?)?.toDouble() ?? 0) + 18;
      comps.add(copy);
      added.add(newId);
    }
    pgs[idx]['components'] = comps;
    sch['pages'] = pgs;
    _commitSchemaChange(sch);
    state = state.copyWith(selectedComponentIds: added);
  }

  void copySelectedToClipboard() {
    final sel = state.currentPageComponents
        .where((c) => state.selectedComponentIds.contains('${c['id']}'))
        .map(deepCloneMap)
        .toList();
    if (sel.isNotEmpty) {
      state = state.copyWith(clipboardComponents: sel);
    }
  }

  void pasteClipboard() {
    if (state.clipboardComponents.isEmpty || state.activeSchema == null) return;
    final sch = deepCloneMap(state.activeSchema!);
    final pgs = (sch['pages'] as List).cast<Map<String, dynamic>>();
    final idx = state.activePageIndex.clamp(0, pgs.length - 1);
    final comps = (pgs[idx]['components'] as List).cast<Map<String, dynamic>>();
    final added = <String>{};
    for (final raw in state.clipboardComponents) {
      final c = deepCloneMap(raw);
      final nid =
          'cmp_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}_${added.length}';
      c['id'] = nid;
      c['x'] = ((c['x'] as num?)?.toDouble() ?? 0) + 20;
      c['y'] = ((c['y'] as num?)?.toDouble() ?? 0) + 20;
      comps.add(c);
      added.add(nid);
    }
    pgs[idx]['components'] = comps;
    sch['pages'] = pgs;
    _commitSchemaChange(sch);
    state = state.copyWith(selectedComponentIds: added);
  }

  void reorderLayer(String componentId, String dir) {
    if (state.activeSchema == null) return;
    final sch = deepCloneMap(state.activeSchema!);
    final pgs = (sch['pages'] as List).cast<Map<String, dynamic>>();
    final idx = state.activePageIndex.clamp(0, pgs.length - 1);
    final comps = (pgs[idx]['components'] as List).cast<Map<String, dynamic>>();
    final zs =
        comps.map((c) => int.tryParse('${c['z_index'] ?? 1}') ?? 1).toList();
    final maxZ = zs.isEmpty ? 1 : zs.reduce((a, b) => a > b ? a : b);
    final minZ = zs.isEmpty ? 1 : zs.reduce((a, b) => a < b ? a : b);
    for (final c in comps) {
      if ('${c['id']}' == componentId) {
        final cur = int.tryParse('${c['z_index'] ?? 1}') ?? 1;
        if (dir == 'front') {
          c['z_index'] = maxZ + 1;
        } else if (dir == 'back')
          c['z_index'] = (minZ - 1).clamp(0, 9999);
        else if (dir == 'forward')
          c['z_index'] = cur + 1;
        else if (dir == 'backward') c['z_index'] = (cur - 1).clamp(0, 9999);
      }
    }
    pgs[idx]['components'] = comps;
    sch['pages'] = pgs;
    _commitSchemaChange(sch);
  }

  void alignSelected(String mode) {
    if (state.activeSchema == null || state.selectedComponentIds.length < 2) {
      return;
    }
    final sch = deepCloneMap(state.activeSchema!);
    final pgs = (sch['pages'] as List).cast<Map<String, dynamic>>();
    final idx = state.activePageIndex.clamp(0, pgs.length - 1);
    final comps = (pgs[idx]['components'] as List).cast<Map<String, dynamic>>();
    final sel = comps
        .where((c) =>
            state.selectedComponentIds.contains('${c['id']}') &&
            c['locked'] != true)
        .toList();
    if (sel.length < 2) return;

    if (mode == 'left') {
      final minX = sel
          .map((c) => (c['x'] as num).toDouble())
          .reduce((a, b) => a < b ? a : b);
      for (final c in sel) {
        c['x'] = minX;
      }
    } else if (mode == 'right') {
      final maxR = sel
          .map((c) => (c['x'] as num).toDouble() + (c['w'] as num).toDouble())
          .reduce((a, b) => a > b ? a : b);
      for (final c in sel) {
        c['x'] = maxR - (c['w'] as num).toDouble();
      }
    } else if (mode == 'center') {
      final avgC = sel
              .map((c) =>
                  (c['x'] as num).toDouble() + (c['w'] as num).toDouble() / 2)
              .reduce((a, b) => a + b) /
          sel.length;
      for (final c in sel) {
        c['x'] = avgC - (c['w'] as num).toDouble() / 2;
      }
    } else if (mode == 'top') {
      final minY = sel
          .map((c) => (c['y'] as num).toDouble())
          .reduce((a, b) => a < b ? a : b);
      for (final c in sel) {
        c['y'] = minY;
      }
    } else if (mode == 'bottom') {
      final maxB = sel
          .map((c) => (c['y'] as num).toDouble() + (c['h'] as num).toDouble())
          .reduce((a, b) => a > b ? a : b);
      for (final c in sel) {
        c['y'] = maxB - (c['h'] as num).toDouble();
      }
    } else if (mode == 'dist_h' && sel.length >= 3) {
      sel.sort((a, b) => (a['x'] as num).compareTo(b['x'] as num));
      final firstX = (sel.first['x'] as num).toDouble();
      final lastX = (sel.last['x'] as num).toDouble();
      final step = (lastX - firstX) / (sel.length - 1);
      for (int i = 1; i < sel.length - 1; i++) {
        sel[i]['x'] = firstX + step * i;
      }
    } else if (mode == 'dist_v' && sel.length >= 3) {
      sel.sort((a, b) => (a['y'] as num).compareTo(b['y'] as num));
      final firstY = (sel.first['y'] as num).toDouble();
      final lastY = (sel.last['y'] as num).toDouble();
      final step = (lastY - firstY) / (sel.length - 1);
      for (int i = 1; i < sel.length - 1; i++) {
        sel[i]['y'] = firstY + step * i;
      }
    }

    pgs[idx]['components'] = comps;
    sch['pages'] = pgs;
    _commitSchemaChange(sch);
  }

  void groupSelected({bool ungroup = false}) {
    if (state.activeSchema == null || state.selectedComponentIds.isEmpty) {
      return;
    }
    final sch = deepCloneMap(state.activeSchema!);
    final pgs = (sch['pages'] as List).cast<Map<String, dynamic>>();
    final idx = state.activePageIndex.clamp(0, pgs.length - 1);
    final comps = (pgs[idx]['components'] as List).cast<Map<String, dynamic>>();
    final gid = 'grp_${DateTime.now().millisecondsSinceEpoch}';
    for (final c in comps
        .where((x) => state.selectedComponentIds.contains('${x['id']}'))) {
      if (ungroup) {
        c.remove('group_id');
      } else {
        c['group_id'] = gid;
      }
    }
    pgs[idx]['components'] = comps;
    sch['pages'] = pgs;
    _commitSchemaChange(sch);
  }

  // ── Multi-page Operations ──────────────────────────────────────────────────
  void selectPage(int idx) {
    final len = state.activePages.length;
    if (len == 0) return;
    state = state.copyWith(
        activePageIndex: idx.clamp(0, len - 1),
        selectedComponentIds: const {},
        clearEditingText: true);
  }

  void addPage({bool duplicateCurrent = false}) {
    if (state.activeSchema == null) return;
    final sch = deepCloneMap(state.activeSchema!);
    final pgs = (sch['pages'] as List).cast<Map<String, dynamic>>();
    final nextIdx = pgs.length + 1;
    final cur = pgs[state.activePageIndex.clamp(0, pgs.length - 1)];
    final newPage = duplicateCurrent
        ? deepCloneMap(cur)
        : <String, dynamic>{
            'id': 'page_$nextIdx',
            'name': 'Page $nextIdx',
            'background': '#FFFFFF',
            'watermark_text': '',
            'watermark_opacity': 0.08,
            'show_header': true,
            'show_footer': true,
            'components': <Map<String, dynamic>>[],
          };
    newPage['id'] = 'page_${DateTime.now().millisecondsSinceEpoch}';
    newPage['name'] =
        duplicateCurrent ? '${cur['name'] ?? 'Page'} (Copy)' : 'Page $nextIdx';
    pgs.add(newPage);
    sch['pages'] = pgs;
    _commitSchemaChange(sch);
    state = state.copyWith(
        activePageIndex: pgs.length - 1, selectedComponentIds: const {});
  }

  void deleteCurrentPage() {
    if (state.activeSchema == null || state.activePages.length <= 1) return;
    final sch = deepCloneMap(state.activeSchema!);
    final pgs = (sch['pages'] as List).cast<Map<String, dynamic>>();
    final idx = state.activePageIndex.clamp(0, pgs.length - 1);
    pgs.removeAt(idx);
    sch['pages'] = pgs;
    _commitSchemaChange(sch);
    state = state.copyWith(
        activePageIndex: (idx - 1).clamp(0, pgs.length - 1),
        selectedComponentIds: const {});
  }

  void updateDocumentPageSettings({
    String? paperSize,
    String? orientation,
    Map<String, dynamic>? margins,
    Map<String, dynamic>? footer,
    Map<String, dynamic>? header,
    String? pageBackground,
    String? watermarkText,
    String? pageName,
  }) {
    if (state.activeSchema == null) return;
    final sch = deepCloneMap(state.activeSchema!);
    if (paperSize != null) sch['paper_size'] = paperSize;
    if (orientation != null) sch['orientation'] = orientation;
    final ps = (sch['paper_size'] ?? 'A4').toString().toUpperCase();
    final isLand =
        (sch['orientation'] ?? 'Portrait').toString().toLowerCase() ==
            'landscape';
    double baseW =
        ps == 'A3' ? 1123 : (ps == 'LETTER' || ps == 'LEGAL' ? 816 : 794);
    double baseH = ps == 'A3'
        ? 1587
        : (ps == 'LETTER' ? 1056 : (ps == 'LEGAL' ? 1344 : 1123));
    sch['width_px'] = isLand ? baseH : baseW;
    sch['height_px'] = isLand ? baseW : baseH;
    if (margins != null) sch['margins'] = margins;
    if (header != null) sch['header'] = header;
    if (footer != null) sch['footer'] = footer;

    final pgs = (sch['pages'] as List).cast<Map<String, dynamic>>();
    final idx = state.activePageIndex.clamp(0, pgs.length - 1);
    if (pageBackground != null) pgs[idx]['background'] = pageBackground;
    if (watermarkText != null) pgs[idx]['watermark_text'] = watermarkText;
    if (pageName != null) pgs[idx]['name'] = pageName;
    sch['pages'] = pgs;
    _commitSchemaChange(sch);
  }

  void applyThemeColorsQuick(Map<String, dynamic> theme) {
    if (state.activeTemplate == null || state.activeSchema == null) return;
    final cfg = theme['theme_config'] is Map
        ? Map<String, dynamic>.from(theme['theme_config'] as Map)
        : const <String, dynamic>{};
    final pCol = '${cfg['primary_color'] ?? '#1D4ED8'}';
    final aCol = '${cfg['accent_color'] ?? '#0EA5E9'}';
    final hdrCol = '${cfg['table_header_color'] ?? pCol}';
    final rowCol = '${cfg['table_row_color'] ?? '#FFFFFF'}';
    final altCol = '${cfg['table_alt_row_color'] ?? '#F8FAFC'}';

    final sch = deepCloneMap(state.activeSchema!);
    sch['theme_key'] = '${theme['theme_code'] ?? theme['theme_name']}';
    for (final pg in (sch['pages'] as List).cast<Map<String, dynamic>>()) {
      for (final cmp
          in (pg['components'] as List).cast<Map<String, dynamic>>()) {
        final st = Map<String, dynamic>.from(
            cmp['style'] is Map ? cmp['style'] as Map : {});
        final t = '${cmp['type']}';
        if (t == 'institution_banner' || t == 'decorative_banner') {
          st['background_color'] = pCol;
          st['accent_color'] = aCol;
        } else if (t == 'subject_table' || t == 'co_scholastic_table') {
          st['header_color'] = hdrCol;
          st['row_color'] = rowCol;
          st['alt_row_color'] = altCol;
        } else if (t == 'signature_block') {
          st['accent_color'] = pCol;
        }
        cmp['style'] = st;
      }
    }
    final nextTpl = Map<String, dynamic>.from(state.activeTemplate!);
    nextTpl['theme_id'] = theme['id'];
    nextTpl['branding_config'] = {
      ...(nextTpl['branding_config'] is Map
          ? nextTpl['branding_config'] as Map
          : {}),
      'primary_color': pCol,
      'accent_color': aCol
    };
    state = state.copyWith(activeTemplate: nextTpl);
    _commitSchemaChange(sch);
  }

  Future<Map<String, dynamic>?> runAiAssist(
      String prompt, String action) async {
    state = state.copyWith(isBusy: true, clearError: true);
    try {
      final res = await _api.aiAssist(
          prompt: prompt, action: action, currentSchema: state.activeSchema);
      if (res['document_schema'] is Map) {
        _commitSchemaChange(
            Map<String, dynamic>.from(res['document_schema'] as Map));
      }
      state = state.copyWith(isBusy: false);
      return res;
    } catch (e) {
      state = state.copyWith(isBusy: false, error: e.toString());
      return null;
    }
  }

  // ── Other Tabs Loaders ─────────────────────────────────────────────────────
  Future<void> refreshPreviewData({String? resultId, bool? useReal}) async {
    final real = useReal ?? state.previewUseRealStudent;
    final resId = real ? (resultId ?? state.previewResultId) : null;
    final out = await _api.previewBindings(resultId: resId);
    state = state.copyWith(
      previewUseRealStudent: real,
      previewResultId: resultId ?? state.previewResultId,
      previewSampleDetail: out['detail'] is Map
          ? Map<String, dynamic>.from(out['detail'] as Map)
          : state.previewSampleDetail,
      previewResolvedFields: out['resolved_fields'] is Map
          ? Map<String, dynamic>.from(out['resolved_fields'] as Map)
          : state.previewResolvedFields,
    );
  }

  Future<void> loadThemes() async {
    final res = await _api.listThemes();
    state = state.copyWith(
        themes: (res['items'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList());
  }

  Future<void> loadBlocks() async {
    final res = await _api.listBlocks();
    state = state.copyWith(
        reusableBlocks: (res['items'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList());
  }

  Future<void> loadAssignments(
      {String sortBy = 'priority_score', String sortOrder = 'desc'}) async {
    final res =
        await _api.listAssignments(sortBy: sortBy, sortOrder: sortOrder);
    state = state.copyWith(
        assignments: (res['items'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList());
  }

  Future<void> loadDocumentJobs() async {
    final res = await _api.listJobs();
    final jobs = (res['items'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    state = state.copyWith(documentJobs: jobs);
    final hasRunning =
        jobs.any((j) => j['status'] == 'QUEUED' || j['status'] == 'PROCESSING');
    _jobPoller?.cancel();
    if (hasRunning) {
      _jobPoller = Timer(const Duration(seconds: 2), loadDocumentJobs);
    }
  }

  Future<void> loadAnalytics(
      {String academicYear = '2026-27',
      String? dateFrom,
      String? dateTo}) async {
    final res = await _api.getAnalytics(
        academicYear: academicYear, dateFrom: dateFrom, dateTo: dateTo);
    state = state.copyWith(analytics: res);
  }

  Future<void> loadSettings({String academicYear = '2026-27'}) async {
    final res = await _api.getSettings(academicYear: academicYear);
    state = state.copyWith(
      templateSettings: res['template_settings'] is Map
          ? Map<String, dynamic>.from(res['template_settings'] as Map)
          : const {},
      printPdfSettings: res['print_pdf_settings'] is Map
          ? Map<String, dynamic>.from(res['print_pdf_settings'] as Map)
          : const {},
    );
  }
}

final studioProvider = StateNotifierProvider<StudioNotifier, StudioState>(
    (ref) => StudioNotifier());
