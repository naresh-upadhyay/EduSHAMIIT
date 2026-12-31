import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import '../../../utils/nav_helper.dart';
import '../services/lms_api_service.dart';
import '../widgets/lms_palette.dart';
import 'lms_course_editor_screen.dart';
import 'lms_report_tabs_1_to_4.dart';
import 'lms_report_tabs_5_to_7.dart';
import 'lms_studio_shared_widgets.dart';

/// Modules 4–10: Central Progress & Reporting Hub hosting all 7 independent Report Screens
/// (Course Progress, Student Progress, Lesson & Module Progress, Assignment Reports,
/// Quiz & Assessment Reports, Engagement & Activity, Completion & Certificates).
/// Works both embedded in LMS Studio > Progress & Reports AND as standalone deep-linked routes.
class LmsProgressReportsHubView extends StatefulWidget {
  final Map<String, dynamic>? filters;
  final String initialReportKind;
  final String? initialStudentId;
  final String? initialCourseId;
  final bool isStandaloneRoute;
  final String courseRoutePrefix;
  final String? studioRoutePrefix;

  const LmsProgressReportsHubView({
    super.key,
    this.filters,
    this.initialReportKind = 'course_progress',
    this.initialStudentId,
    this.initialCourseId,
    this.isStandaloneRoute = false,
    this.courseRoutePrefix = '/admin/lms/courses',
    this.studioRoutePrefix,
  });

  @override
  State<LmsProgressReportsHubView> createState() => _LmsProgressReportsHubViewState();
}

class _LmsProgressReportsHubViewState extends State<LmsProgressReportsHubView> {
  final LmsApiService _api = LmsApiService.instance;
  Map<String, dynamic> _filters = {};
  bool _loadingFilters = false;

  late String _activeReport;
  String? _session;
  String? _courseId;
  String? _classId;
  String? _sectionId;
  String? _subjectId;

  static const _reportTabs = [
    ('course_progress', Icons.school_outlined, 'Course Progress', 'Track learning completion & performance across courses.'),
    ('student_progress', Icons.person_outline_rounded, 'Student Progress', 'Track individual student learning journeys, assignments & XP.'),
    ('lesson_module_progress', Icons.layers_outlined, 'Lesson & Module Progress', 'Content-level aggregate completion & drop-off analytics.'),
    ('assignment_reports', Icons.assignment_outlined, 'Assignment Reports', 'Track assignment distribution, submissions & evaluation marks.'),
    ('quiz_reports', Icons.quiz_outlined, 'Quiz & Assessment Reports', 'Analyze assessment scores, pass rates & question accuracy.'),
    ('engagement_activity', Icons.show_chart_rounded, 'Engagement & Activity', 'Analyze active learners, learning time & real content views.'),
    ('completion_certificates', Icons.workspace_premium_outlined, 'Completion & Certificates', 'Track course completion, eligibility rules & certificate issuance.'),
  ];

  @override
  void initState() {
    super.initState();
    _activeReport = widget.initialReportKind;
    _courseId = widget.initialCourseId;
    if (widget.filters != null && widget.filters!.isNotEmpty) {
      _filters = widget.filters!;
    } else {
      _fetchFilters();
    }
  }

  @override
  void didUpdateWidget(covariant LmsProgressReportsHubView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialReportKind != widget.initialReportKind) {
      setState(() => _activeReport = widget.initialReportKind);
    }
    if (widget.filters != null && widget.filters!.isNotEmpty) {
      _filters = widget.filters!;
    }
  }

  Future<void> _fetchFilters() async {
    setState(() => _loadingFilters = true);
    try {
      final res = await _api.getFilters();
      if (!mounted) return;
      setState(() {
        _filters = res;
        _loadingFilters = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingFilters = false);
    }
  }

  Map<String, dynamic> get _globalPayload => {
        if (_session != null) 'academic_session': _session,
        if (_courseId != null) 'course_id': _courseId,
        if (_classId != null) 'class_id': _classId,
        if (_sectionId != null) 'section_id': _sectionId,
        if (_subjectId != null) 'subject_id': _subjectId,
      };

  List<Map<String, dynamic>> _flt(String k) =>
      ((_filters[k] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

  void _selectReport(String kind) {
    setState(() => _activeReport = kind);
    if (widget.isStandaloneRoute && widget.studioRoutePrefix != null) {
      final slug = {
        'course_progress': 'reports',
        'student_progress': 'reports/students',
        'lesson_module_progress': 'reports/modules',
        'assignment_reports': 'reports/assignments',
        'quiz_reports': 'reports/quizzes',
        'engagement_activity': 'reports/engagement',
        'completion_certificates': 'reports/certificates',
      }[kind] ?? 'reports';
      context.go('${widget.studioRoutePrefix}/$slug');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final activeMeta = _reportTabs.firstWhere((r) => r.$1 == _activeReport, orElse: () => _reportTabs.first);
    final sessions = _flt('academic_sessions');
    final courses = _flt('courses');
    final classes = _flt('classes');
    final sections = _flt('sections');
    final subjects = _flt('subjects');
    final filteredSecs = _classId == null ? sections : sections.where((s) => s['class_id']?.toString() == _classId).toList();

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Breadcrumb & Header + Global Filters + Export Report
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.isStandaloneRoute && canPopRoute(context))
                    IconButton(onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.arrow_back_rounded)),
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(gradient: p.primaryGradient, borderRadius: BorderRadius.circular(12)),
                    child: Icon(activeMeta.$2, color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Progress & Reports  >  ${activeMeta.$3}', style: TextStyle(color: p.primary, fontSize: 11.5, fontWeight: FontWeight.w700)),
                      Text(activeMeta.$3, style: TextStyle(color: p.text, fontSize: 19, fontWeight: FontWeight.w900)),
                      Text(activeMeta.$4, style: TextStyle(color: p.textMuted, fontSize: 12)),
                    ],
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 155,
                    child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                      key: ValueKey('rep_sess_${_session ?? 'all'}'),
                      initialValue: _session,
                      isDense: true,
                      allowClear: true,
                      decoration: InputDecoration(labelText: 'Session', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                      items: [const DropdownMenuItem(value: null, child: Text('All Sessions')), ...sessions.map((s) => DropdownMenuItem(value: s['label'].toString(), child: Text(s['label'].toString())))],
                      onChanged: (v) => setState(() => _session = v),
                    ),
                  ),
                  SizedBox(
                    width: 210,
                    child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                      key: ValueKey('rep_c_${_courseId ?? 'all'}'),
                      initialValue: _courseId,
                      isDense: true,
                      allowClear: true,
                      decoration: InputDecoration(labelText: 'Course', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                      items: [const DropdownMenuItem(value: null, child: Text('All Courses')), ...courses.map((cr) => DropdownMenuItem(value: cr['id'].toString(), child: Text(cr['title'].toString(), overflow: TextOverflow.ellipsis)))],
                      onChanged: (v) => setState(() => _courseId = v),
                    ),
                  ),
                  SizedBox(
                    width: 165,
                    child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                      key: ValueKey('rep_cls_${_classId ?? 'all'}'),
                      initialValue: _classId,
                      isDense: true,
                      allowClear: true,
                      decoration: InputDecoration(labelText: 'Class', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                      items: [const DropdownMenuItem(value: null, child: Text('All Classes')), ...classes.map((cl) => DropdownMenuItem(value: cl['id'].toString(), child: Text(cl['name'].toString())))],
                      onChanged: (v) => setState(() { _classId = v; _sectionId = null; }),
                    ),
                  ),
                  SizedBox(
                    width: 150,
                    child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                      key: ValueKey('rep_sec_${_classId ?? 'all'}_${_sectionId ?? 'all'}'),
                      initialValue: _sectionId,
                      isDense: true,
                      allowClear: true,
                      decoration: InputDecoration(labelText: 'Section', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                      items: [const DropdownMenuItem(value: null, child: Text('All Sections')), ...filteredSecs.map((sc) => DropdownMenuItem(value: sc['id'].toString(), child: Text(sc['name'].toString())))],
                      onChanged: (v) => setState(() => _sectionId = v),
                    ),
                  ),
                  SizedBox(
                    width: 165,
                    child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                      key: ValueKey('rep_sub_${_subjectId ?? 'all'}'),
                      initialValue: _subjectId,
                      isDense: true,
                      allowClear: true,
                      decoration: InputDecoration(labelText: 'Subject', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                      items: [const DropdownMenuItem(value: null, child: Text('All Subjects')), ...subjects.map((sb) => DropdownMenuItem(value: sb['id'].toString(), child: Text(sb['name'].toString())))],
                      onChanged: (v) => setState(() => _subjectId = v),
                    ),
                  ),
                  LmsExportDropdownButton(
                    label: 'Export Report',
                    onExportXlsx: () => _api.exportEnterpriseReport(_activeReport, 'xlsx', payload: _globalPayload),
                    onExportCsv: () => _api.exportEnterpriseReport(_activeReport, 'csv', payload: _globalPayload),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 7 Report Navigation Tabs (matching Screenshots 3–9)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _reportTabs.map((t) {
                final active = _activeReport == t.$1;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: InkWell(
                    onTap: () => _selectReport(t.$1),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                      decoration: BoxDecoration(color: active ? p.primary : Colors.transparent, borderRadius: BorderRadius.circular(10)),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(t.$2, size: 16, color: active ? Colors.white : p.textMuted),
                          const SizedBox(width: 6),
                          Text(t.$3, style: TextStyle(color: active ? Colors.white : p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
                        ],
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
        const SizedBox(height: 14),

        if (_loadingFilters)
          const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
        else if (_activeReport == 'course_progress')
          LmsCourseProgressReportTab(filters: _filters, globalFilterPayload: _globalPayload, onSwitchReport: _selectReport)
        else if (_activeReport == 'student_progress')
          LmsStudentProgressReportTab(filters: _filters, globalFilterPayload: _globalPayload, initialStudentId: widget.initialStudentId)
        else if (_activeReport == 'lesson_module_progress')
          LmsModuleLessonProgressReportTab(
            filters: _filters,
            globalFilterPayload: _globalPayload,
            onOpenCourseEditor: (cid) => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => LmsCourseEditorScreen(courseId: cid, filters: _filters, courseRoutePrefix: widget.courseRoutePrefix)),
            ),
          )
        else if (_activeReport == 'assignment_reports')
          LmsAssignmentReportsTab(filters: _filters, globalFilterPayload: _globalPayload)
        else if (_activeReport == 'quiz_reports')
          LmsQuizReportsTab(filters: _filters, globalFilterPayload: _globalPayload)
        else if (_activeReport == 'engagement_activity')
          LmsEngagementReportsTab(filters: _filters, globalFilterPayload: _globalPayload)
        else
          LmsCompletionCertificatesTab(filters: _filters, globalFilterPayload: _globalPayload),
      ],
    );

    if (!widget.isStandaloneRoute) return content;

    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1440),
              child: content,
            ),
          ),
        ),
      ),
    );
  }
}
