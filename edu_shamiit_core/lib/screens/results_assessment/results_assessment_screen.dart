import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/permission_provider.dart';
import '../../utils/tab_url_sync.dart';
import 'providers/ra_provider.dart';
import 'tabs/analysis_insights_tab.dart';
import 'tabs/evaluation_tab.dart';
import 'tabs/gradebook_tab.dart';
import 'tabs/moderation_approval_tab.dart';
import 'tabs/publish_results_tab.dart';
import 'tabs/results_reports_tab.dart';
import 'tabs/revaluation_appeal_tab.dart';
import 'tabs/settings_tab.dart';
import 'studio/studio_shell.dart';
import 'widgets/ra_shared_components.dart';

/// Unified Enterprise Results & Assessment Management Screen.
/// Hosts all 9 primary horizontal tabs & 11 Settings sub-tabs seamlessly
/// inside the existing EduSHAMIIT ERP shell with zero duplicated containers.
class ResultsAssessmentScreen extends ConsumerStatefulWidget {
  final int initialTabIndex;
  final int initialSettingsSubTab;
  final String? initialExamId;
  final String? initialAcademicYear;
  final String? initialTermCode;
  final String? initialClassName;
  final String? initialSectionName;
  final String? initialSubjectName;
  final String? initialAssessmentTypeCode;
  final String? initialSearchQuery;

  const ResultsAssessmentScreen({
    super.key,
    this.initialTabIndex = 0,
    this.initialSettingsSubTab = 0,
    this.initialExamId,
    this.initialAcademicYear,
    this.initialTermCode,
    this.initialClassName,
    this.initialSectionName,
    this.initialSubjectName,
    this.initialAssessmentTypeCode,
    this.initialSearchQuery,
  });

  @override
  ConsumerState<ResultsAssessmentScreen> createState() => _ResultsAssessmentScreenState();
}

class _ResultsAssessmentScreenState extends ConsumerState<ResultsAssessmentScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  StreamSubscription<TabSyncEvent>? _tabSyncSub;

  @override
  void initState() {
    super.initState();
    if (widget.initialSearchQuery != null && widget.initialSearchQuery!.isNotEmpty) {
      _searchCtrl.text = widget.initialSearchQuery!;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      updateTabUrl('/admin/results-assessment', widget.initialTabIndex);
      ref.read(resultsAssessmentProvider.notifier).initialize(
            initialTab: widget.initialTabIndex,
            initialSettingsTab: widget.initialSettingsSubTab,
            initialExamId: widget.initialExamId,
            initialAcademicYear: widget.initialAcademicYear,
            initialTermCode: widget.initialTermCode,
            initialClassName: widget.initialClassName,
            initialSectionName: widget.initialSectionName,
            initialSubjectName: widget.initialSubjectName,
            initialAssessmentTypeCode: widget.initialAssessmentTypeCode,
            initialSearchQuery: widget.initialSearchQuery,
          );
    });
    _tabSyncSub = listenTabSyncForPath('/admin/results-assessment', (tab) {
      if (!mounted) return;
      if (ref.read(resultsAssessmentProvider).activeTab != tab) {
        ref.read(resultsAssessmentProvider.notifier).setTab(tab);
      }
    });
  }

  @override
  void didUpdateWidget(covariant ResultsAssessmentScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialExamId != widget.initialExamId) {
      if ((widget.initialSearchQuery ?? '').isNotEmpty) {
        _searchCtrl.text = widget.initialSearchQuery!;
      } else {
        _searchCtrl.clear();
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(resultsAssessmentProvider.notifier).initialize(
              initialTab: widget.initialTabIndex,
              initialSettingsTab: widget.initialSettingsSubTab,
              initialExamId: widget.initialExamId,
              initialAcademicYear: widget.initialAcademicYear,
              initialTermCode: widget.initialTermCode,
              initialClassName: widget.initialClassName,
              initialSectionName: widget.initialSectionName,
              initialSubjectName: widget.initialSubjectName,
              initialAssessmentTypeCode: widget.initialAssessmentTypeCode,
              initialSearchQuery: widget.initialSearchQuery,
            );
      });
      return;
    }
    if (oldWidget.initialTabIndex != widget.initialTabIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(resultsAssessmentProvider.notifier).setTab(widget.initialTabIndex);
      });
    }
    if (oldWidget.initialSettingsSubTab != widget.initialSettingsSubTab) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(resultsAssessmentProvider.notifier).setSettingsSubTab(widget.initialSettingsSubTab);
      });
    }
  }

  @override
  void dispose() {
    _tabSyncSub?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(resultsAssessmentProvider);
    final t = RaThemeColors.of(context);
    final perm = ref.watch(permissionProvider);
    final visibleTabs = perm.isLoaded
        ? <int>[
            for (int i = 0; i < kRaTabPermissionKeys.length; i++)
              if (perm.canViewTab(kRaTabPermissionKeys[i])) i,
          ]
        : [for (int i = 0; i < kRaTabPermissionKeys.length; i++) i];
    final effectiveTab = visibleTabs.isNotEmpty && !visibleTabs.contains(st.activeTab)
        ? visibleTabs.first
        : st.activeTab;
    if (visibleTabs.isNotEmpty && !visibleTabs.contains(st.activeTab)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(resultsAssessmentProvider.notifier).setTab(effectiveTab);
        updateTabUrl('/admin/results-assessment', effectiveTab);
      });
    }

    return Container(
      color: t.bg,
      child: RefreshIndicator(
        onRefresh: () => ref.read(resultsAssessmentProvider.notifier).loadCurrentTab(),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 92),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              RaHeaderAndTabs(
                activeTab: st.activeTab,
                onTabSelect: (idx) {
                  ref.read(resultsAssessmentProvider.notifier).setTab(idx);
                  updateTabUrl('/admin/results-assessment', idx);
                },
                assessmentSource: st.assessmentSourceFilter,
                onSourceToggle: (src) => ref.read(resultsAssessmentProvider.notifier).updateFilters(assessmentSourceFilter: src),
              ),
              const SizedBox(height: 12),

              // Shared Context Filter Bar (Shown cleanly on operational tabs 0..6 without hard refresh)
              if (st.activeTab < 7) ...[
                RaFilterBar(
                  options: st.filterOptions,
                  academicYear: st.academicYear,
                  termCode: st.termCode,
                  className: st.className,
                  sectionName: st.sectionName,
                  subjectName: st.subjectName,
                  assessmentTypeCode: st.assessmentTypeCode,
                  showSubjectFilter: st.activeTab != 3,
                  searchController: _searchCtrl,
                  onSearchChanged: (q) => ref.read(resultsAssessmentProvider.notifier).setSearchQueryDebounced(q),
                  onApply: () => ref.read(resultsAssessmentProvider.notifier).loadCurrentTab(),
                  onReset: () {
                    _searchCtrl.clear();
                    ref.read(resultsAssessmentProvider.notifier).clearAllFilters();
                  },
                  onFilterChange: ({academicYear, termCode, className, sectionName, subjectName, assessmentTypeCode}) {
                    ref.read(resultsAssessmentProvider.notifier).updateFilters(
                          academicYear: academicYear,
                          termCode: termCode,
                          className: className,
                          sectionName: sectionName,
                          subjectName: subjectName,
                          assessmentTypeCode: assessmentTypeCode,
                        );
                  },
                ),
                const SizedBox(height: 10),
                if (st.examId != null && st.examId!.isNotEmpty)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: RaPalette.indigo.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: RaPalette.indigo.withValues(alpha: 0.35)),
                    ),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.filter_center_focus_rounded, size: 16, color: RaPalette.indigo),
                            const SizedBox(width: 8),
                            Text(
                              'Focused on Selected Exam (${st.academicYear} • ${st.className} • ${st.subjectName})',
                              style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: t.textPrimary),
                            ),
                          ],
                        ),
                        TextButton.icon(
                          onPressed: () {
                            _searchCtrl.clear();
                            ref.read(resultsAssessmentProvider.notifier).clearExamFocus();
                          },
                          icon: const Icon(Icons.close_rounded, size: 15),
                          label: const Text('Show All Assessments'),
                        ),
                      ],
                    ),
                  ),
              ],

              // Smooth non-blocking progress indicator (never blanks existing data during search/filter!)
              if (st.isLoadingFilters || st.isLoadingTab)
                const Padding(
                  padding: EdgeInsets.only(bottom: 10),
                  child: LinearProgressIndicator(minHeight: 3),
                ),

              if (st.error != null)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: RaPalette.rose.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: RaPalette.rose.withValues(alpha: 0.35)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline, color: RaPalette.rose),
                      const SizedBox(width: 8),
                      Expanded(child: Text(st.error!, style: const TextStyle(color: RaPalette.rose, fontSize: 12.5))),
                      TextButton(
                        onPressed: () => ref.read(resultsAssessmentProvider.notifier).loadCurrentTab(),
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),

              _buildActiveTabView(effectiveTab),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActiveTabView(int tab) {
    switch (tab) {
      case 0:
        return const RaEvaluationTab();
      case 1:
        return const RaGradebookTab();
      case 2:
        return const RaModerationApprovalTab();
      case 3:
        return const RaResultsReportsTab();
      case 4:
        return const RaPublishResultsTab();
      case 5:
        return const RaRevaluationAppealTab();
      case 6:
        return const RaAnalysisInsightsTab();
      case 7:
        return const RaSettingsTab();
      case 8:
      default:
        return const ReportsTemplatesStudioShell();
    }
  }
}
