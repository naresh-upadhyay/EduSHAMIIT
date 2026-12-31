import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../utils/nav_helper.dart';
import '../services/lms_api_service.dart';
import '../studio/lms_content_health_view.dart';
import '../studio/lms_content_hub_container.dart';
import '../studio/lms_course_editor_screen.dart';
import '../studio/lms_reports_hub_view.dart';
import '../studio/lms_studio_assignments_view.dart';
import '../studio/lms_studio_courses_view.dart';
import '../studio/lms_studio_discussions_view.dart';
import '../studio/lms_studio_enrolments_view.dart';
import '../studio/lms_studio_operations_tabs.dart'
    hide StudioAssignmentsView, StudioEnrolmentsView, StudioDiscussionsView, StudioOverviewView, StudioContentLibraryView;
import '../widgets/lms_palette.dart';

/// Complete Enterprise LMS Studio Screen uniting:
/// Content Management (Courses & Publishing, Overview & Content Health, Content Library, Question Bank, Paper / Quiz Builder),
/// Work-Management-Synced Assignments, Enrolments + CSV/XLSX Import,
/// Progress & 7 Independent Reports, Discussions & Q&A, XP & Achievements, and Settings.
class LmsTeacherStudioScreen extends StatefulWidget {
  final String courseRoutePrefix;
  final String discoverRoute;
  final int initialMainTab;
  final int initialContentSubView;
  final int initialHubMode;
  final String initialReportKind;

  const LmsTeacherStudioScreen({
    super.key,
    this.courseRoutePrefix = '/teacher/lms/courses',
    this.discoverRoute = '/teacher/lms',
    this.initialMainTab = 0,
    this.initialContentSubView = 0,
    this.initialHubMode = 0,
    this.initialReportKind = 'course_progress',
  });

  @override
  State<LmsTeacherStudioScreen> createState() => _LmsTeacherStudioScreenState();
}

class _LmsTeacherStudioScreenState extends State<LmsTeacherStudioScreen> {
  final LmsApiService _api = LmsApiService.instance;

  bool _loading = true;
  String? _error;
  Map<String, dynamic> _filters = {};
  Map<String, dynamic> _dashboard = {};

  // Primary Studio Tab (0..6): Content Management, Assignments, Enrolments, Progress & Reports, Discussions, XP & Achievements, Settings
  int _activeMainTab = 0;
  // Content Management Sub-view (0: Courses Catalog, 1: Overview & Health, 2: Content Library, QB & Paper Builder)
  int _contentSubView = 0;
  int _hubMode = 0;
  String _coursesInitialScope = 'all';
  String? _analyticsCourseId;
  String _activeReportKind = 'course_progress';
  String? _inspectStudentId;

  @override
  void initState() {
    super.initState();
    _activeMainTab = widget.initialMainTab;
    _contentSubView = widget.initialContentSubView;
    _hubMode = widget.initialHubMode;
    _activeReportKind = widget.initialReportKind;
    _loadStudio();
  }

  @override
  void didUpdateWidget(covariant LmsTeacherStudioScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialMainTab != oldWidget.initialMainTab ||
        widget.initialContentSubView != oldWidget.initialContentSubView ||
        widget.initialHubMode != oldWidget.initialHubMode ||
        widget.initialReportKind != oldWidget.initialReportKind) {
      setState(() {
        _activeMainTab = widget.initialMainTab;
        _contentSubView = widget.initialContentSubView;
        _hubMode = widget.initialHubMode;
        _activeReportKind = widget.initialReportKind;
      });
    }
  }

  Future<void> _loadStudio() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await Future.wait([
        _api.getFilters(),
        _api.getStudioDashboard(),
      ]);
      if (!mounted) return;
      setState(() {
        _filters = res[0];
        _dashboard = res[1];
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final kpis = Map<String, dynamic>.from(_dashboard['kpis'] as Map? ?? {});

    const mainTabs = [
      (Icons.layers_outlined, 'Content Management'),
      (Icons.assignment_outlined, 'Assignments'),
      (Icons.groups_outlined, 'Enrolments'),
      (Icons.analytics_outlined, 'Progress & Reports'),
      (Icons.forum_outlined, 'Discussions'),
      (Icons.emoji_events_outlined, 'XP & Achievements'),
      (Icons.settings_outlined, 'Settings'),
    ];

    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _loadStudio,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Top Full-Width Glassmorphic Header + 4 Live KPI Badges
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: p.border),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: p.isDark ? 0.24 : 0.04),
                        blurRadius: 14,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: LayoutBuilder(
                    builder: (ctx, c) {
                      final isCompact = c.maxWidth < 860;
                      final showStudioBack = shouldShowScreenBackButton(
                        context,
                        isNestedScreen:
                            !(AppShellNavigationScope.maybeOf(context)?.isTopLevelDrawerRoute ?? false),
                      );
                      final titleSection = Row(
                        mainAxisSize: isCompact ? MainAxisSize.max : MainAxisSize.min,
                        children: [
                          if (showStudioBack)
                            IconButton(
                              onPressed: () => canPopRoute(context)
                                  ? safeGoBack(context, widget.discoverRoute)
                                  : context.go(widget.discoverRoute),
                              icon: Icon(Icons.arrow_back_rounded, color: p.text),
                              tooltip: 'Back to LMS Learning Hub',
                            ),
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              gradient: p.primaryGradient,
                              borderRadius: BorderRadius.circular(14),
                              boxShadow: [
                                BoxShadow(
                                  color: p.primary.withValues(alpha: 0.3),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: const Icon(Icons.layers_rounded, color: Colors.white, size: 25),
                          ),
                          const SizedBox(width: 12),
                          Flexible(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('LMS Studio', style: TextStyle(color: p.text, fontSize: 21, fontWeight: FontWeight.w900, letterSpacing: -0.3)),
                                Text(
                                  'Create, manage and publish courses, lessons, quizzes and learning resources for your students.',
                                  style: TextStyle(color: p.textMuted, fontSize: 12.5),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );

                      final kpiCluster = Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          _HeaderKpiPill(
                            icon: Icons.menu_book_outlined,
                            value: '${kpis['total_courses'] ?? 0}',
                            label: 'Courses',
                            color: p.purple,
                            p: p,
                            onTap: () => setState(() {
                              _activeMainTab = 0;
                              _contentSubView = 0;
                              _coursesInitialScope = 'all';
                            }),
                          ),
                          _HeaderKpiPill(
                            icon: Icons.play_circle_filled_rounded,
                            value: '${kpis['total_lessons'] ?? 0}',
                            label: 'Lessons',
                            color: p.primary,
                            p: p,
                            onTap: () => setState(() {
                              _activeMainTab = 0;
                              _contentSubView = 2;
                            }),
                          ),
                          _HeaderKpiPill(
                            icon: Icons.groups_rounded,
                            value: '${kpis['total_enrolled'] ?? 0}',
                            label: 'Enrolments',
                            color: p.success,
                            p: p,
                            onTap: () => setState(() => _activeMainTab = 2),
                          ),
                          _HeaderKpiPill(
                            icon: Icons.trending_up_rounded,
                            value: '${kpis['avg_completion_pct'] ?? 0}%',
                            label: 'Avg. Completion',
                            color: p.teal,
                            p: p,
                            onTap: () => setState(() {
                              _analyticsCourseId = null;
                              _activeMainTab = 3;
                            }),
                          ),
                        ],
                      );

                      if (isCompact) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            titleSection,
                            const SizedBox(height: 12),
                            kpiCluster,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: titleSection),
                          const SizedBox(width: 14),
                          kpiCluster,
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(height: 16),

                // 2. Primary Studio Navigation Tabs (Screenshot 1)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: mainTabs.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final t = entry.value;
                        final active = _activeMainTab == idx;
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: InkWell(
                            onTap: () => setState(() {
                              _activeMainTab = idx;
                              if (idx == 3) _analyticsCourseId = null;
                            }),
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                              decoration: BoxDecoration(
                                color: active ? p.primary : Colors.transparent,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(t.$1, size: 17, color: active ? Colors.white : p.textMuted),
                                  const SizedBox(width: 7),
                                  Text(t.$2, style: TextStyle(color: active ? Colors.white : p.text, fontWeight: FontWeight.w700, fontSize: 13)),
                                ],
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),

                // Content Management sub-switcher (Courses Catalog | Overview & Health | Content Library, QB & Paper Builder)
                if (_activeMainTab == 0) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        avatar: Icon(Icons.menu_book_outlined, size: 16, color: _contentSubView == 0 ? Colors.white : p.primary),
                        label: const Text('Courses & Publishing'),
                        selected: _contentSubView == 0,
                        selectedColor: p.primary,
                        labelStyle: TextStyle(color: _contentSubView == 0 ? Colors.white : p.text, fontWeight: FontWeight.w700),
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _contentSubView = 0),
                      ),
                      ChoiceChip(
                        avatar: Icon(Icons.dashboard_outlined, size: 16, color: _contentSubView == 1 ? Colors.white : p.primary),
                        label: const Text('Overview & Content Health'),
                        selected: _contentSubView == 1,
                        selectedColor: p.primary,
                        labelStyle: TextStyle(color: _contentSubView == 1 ? Colors.white : p.text, fontWeight: FontWeight.w700),
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _contentSubView = 1),
                      ),
                      ChoiceChip(
                        avatar: Icon(Icons.perm_media_outlined, size: 16, color: _contentSubView == 2 ? Colors.white : p.primary),
                        label: const Text('Content Library, QB & Paper Builder'),
                        selected: _contentSubView == 2,
                        selectedColor: p.primary,
                        labelStyle: TextStyle(color: _contentSubView == 2 ? Colors.white : p.text, fontWeight: FontWeight.w700),
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _contentSubView = 2),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),

                if (_error != null)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(color: p.danger.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12), border: Border.all(color: p.danger)),
                    child: Text(_error!, style: TextStyle(color: p.danger, fontWeight: FontWeight.w700)),
                  ),

                if (_loading)
                  const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator()))
                else if (_activeMainTab == 0) ...[
                  if (_contentSubView == 0)
                    StudioCoursesCatalogView(
                      filters: _filters,
                      courseRoutePrefix: widget.courseRoutePrefix,
                      initialScope: _coursesInitialScope,
                      onDataChanged: _loadStudio,
                      onOpenAnalyticsForCourse: (cid) => setState(() {
                        _analyticsCourseId = cid;
                        _activeMainTab = 3;
                      }),
                    )
                  else if (_contentSubView == 1)
                    StudioContentHealthView(
                      filters: _filters,
                      courseRoutePrefix: widget.courseRoutePrefix,
                      onOpenContentLibrary: () => setState(() {
                        _contentSubView = 2;
                        _hubMode = 0;
                      }),
                      onDataChanged: _loadStudio,
                    )
                  else
                    StudioContentLibraryQbPaperHub(
                      filters: _filters,
                      courseRoutePrefix: widget.courseRoutePrefix,
                      initialHubMode: _hubMode,
                      onDataChanged: _loadStudio,
                    ),
                ] else if (_activeMainTab == 1)
                  StudioAssignmentsView(
                    filters: _filters,
                    onOpenAssignmentReports: () => setState(() {
                      _activeReportKind = 'assignment_reports';
                      _activeMainTab = 3;
                    }),
                  )
                else if (_activeMainTab == 2)
                  StudioEnrolmentsView(
                    filters: _filters,
                    onInspectStudentProgress: (sid) => setState(() {
                      _inspectStudentId = sid;
                      _activeReportKind = 'student_progress';
                      _activeMainTab = 3;
                    }),
                  )
                else if (_activeMainTab == 3)
                  LmsProgressReportsHubView(
                    filters: _filters,
                    initialReportKind: _activeReportKind,
                    initialCourseId: _analyticsCourseId,
                    initialStudentId: _inspectStudentId,
                    courseRoutePrefix: widget.courseRoutePrefix,
                  )
                else if (_activeMainTab == 4)
                  StudioDiscussionsView(filters: _filters)
                else if (_activeMainTab == 5)
                  const StudioXpAchievementsView()
                else
                  const StudioSettingsAuditView(),
              ],
            ),
          ),
        ),
      ),
      floatingActionButton: _loading
          ? null
          : FloatingActionButton.extended(
              onPressed: () => Navigator.of(context)
                  .push(
                    MaterialPageRoute(
                      builder: (_) => LmsCourseEditorScreen(
                        filters: _filters,
                        courseRoutePrefix: widget.courseRoutePrefix,
                      ),
                    ),
                  )
                  .then((_) => _loadStudio()),
              backgroundColor: p.primary,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add_rounded),
              label: const Text('New Course', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
    );
  }
}

class _HeaderKpiPill extends StatelessWidget {
  final IconData icon;
  final String value;
  final String label;
  final Color color;
  final LmsPalette p;
  final VoidCallback onTap;

  const _HeaderKpiPill({
    required this.icon,
    required this.value,
    required this.label,
    required this.color,
    required this.p,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: p.border)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(color: color.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(8)),
              child: Icon(icon, color: color, size: 17),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(value, style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 15)),
                Text(label, style: TextStyle(color: p.textMuted, fontSize: 11, fontWeight: FontWeight.w600)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
