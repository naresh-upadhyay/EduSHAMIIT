import 'dart:convert';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/screens/exams/screens/exam_paper_builder_screen.dart';
import 'package:edu_shamiit_core/screens/exams/screens/question_bank_screen.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import '../../../utils/download_helper.dart';
import '../services/lms_api_service.dart';
import '../widgets/lms_palette.dart';
import 'lms_course_editor_screen.dart';

/// 1. Overview Dashboard + Health Checks + Recent Activity + Quick Actions
class StudioOverviewView extends StatelessWidget {
  final Map<String, dynamic> dashboard;
  final Map<String, dynamic> filters;
  final String courseRoutePrefix;
  final String discoverRoute;
  final void Function(String scopeFilter) onNavigateToCoursesScope;
  final VoidCallback onOpenAssignments;
  final VoidCallback onOpenEnrolments;
  final VoidCallback onRefresh;

  const StudioOverviewView({
    super.key,
    required this.dashboard,
    required this.filters,
    required this.courseRoutePrefix,
    required this.discoverRoute,
    required this.onNavigateToCoursesScope,
    required this.onOpenAssignments,
    required this.onOpenEnrolments,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final kpis = Map<String, dynamic>.from(dashboard['kpis'] as Map? ?? {});
    final recentCourses = ((dashboard['recent_courses'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final activity = ((dashboard['recent_activity'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final healthAlerts = ((dashboard['content_health'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

    final kpiCards = [
      ('Total Courses', '${kpis['total_courses'] ?? 0}', Icons.menu_book_rounded, p.primary, () => onNavigateToCoursesScope('all')),
      ('Published', '${kpis['published_courses'] ?? 0}', Icons.check_circle_outline, p.success, () => onNavigateToCoursesScope('published')),
      ('Draft Courses', '${kpis['draft_courses'] ?? 0}', Icons.edit_note_rounded, p.warning, () => onNavigateToCoursesScope('draft')),
      ('Under Review', '${kpis['under_review_courses'] ?? 0}', Icons.hourglass_top_rounded, p.purple, () => onNavigateToCoursesScope('under_review')),
      ('Total Modules', '${kpis['total_modules'] ?? 0}', Icons.folder_outlined, p.primary, () => onNavigateToCoursesScope('all')),
      ('Total Lessons', '${kpis['total_lessons'] ?? 0}', Icons.play_lesson_outlined, p.teal, () => onNavigateToCoursesScope('all')),
      ('Resources', '${kpis['total_resources'] ?? 0}', Icons.description_outlined, p.primary, () => onNavigateToCoursesScope('all')),
      ('Enrolments', '${kpis['total_enrolled'] ?? 0}', Icons.groups_outlined, p.success, onOpenEnrolments),
      ('Active Learners', '${kpis['active_learners'] ?? 0}', Icons.person_outline, p.teal, onOpenEnrolments),
      ('Completed', '${kpis['completed_courses'] ?? 0}', Icons.emoji_events_outlined, p.xpGold, onOpenEnrolments),
      ('Pending Assignments', '${kpis['pending_assignments'] ?? 0}', Icons.assignment_outlined, p.warning, onOpenAssignments),
      ('Avg Completion', '${kpis['avg_completion_pct'] ?? 0}%', Icons.trending_up_rounded, p.primary, () => onNavigateToCoursesScope('all')),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Quick Actions Bar
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Quick Actions:', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 13)),
              ElevatedButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LmsCourseEditorScreen(filters: filters, courseRoutePrefix: courseRoutePrefix))).then((_) => onRefresh()),
                style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('Create Course'),
              ),
              OutlinedButton.icon(onPressed: () => onNavigateToCoursesScope('all'), icon: const Icon(Icons.account_tree_outlined, size: 17), label: const Text('Manage Curriculum')),
              OutlinedButton.icon(onPressed: onOpenAssignments, icon: const Icon(Icons.assignment_add, size: 17), label: const Text('Create Assignment')),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ExamPaperBuilderScreen())),
                icon: const Icon(Icons.design_services_outlined, size: 17),
                label: const Text('Paper Builder Quiz'),
              ),
              OutlinedButton.icon(
                onPressed: () => context.go(discoverRoute),
                icon: const Icon(Icons.visibility_outlined, size: 17),
                label: const Text('Preview Student LMS'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // 12 KPI Cards Grid
        LayoutBuilder(
          builder: (ctx, c) {
            final cols = c.maxWidth >= 1000 ? 4 : (c.maxWidth >= 600 ? 3 : 2);
            return GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: kpiCards.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                mainAxisExtent: 84,
              ),
              itemBuilder: (_, i) {
                final k = kpiCards[i];
                return Card(
                  color: p.surface,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
                  child: InkWell(
                    onTap: k.$5,
                    borderRadius: BorderRadius.circular(14),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(color: k.$4.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(10)),
                            child: Icon(k.$3, color: k.$4, size: 20),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(k.$2, style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 18)),
                                Text(k.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.textMuted, fontSize: 11.5, fontWeight: FontWeight.w600)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
        const SizedBox(height: 16),
        // Recent Courses + Content Health Alerts + Recent Activity
        LayoutBuilder(
          builder: (ctx, c) {
            final isWide = c.maxWidth >= 900;
            final left = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Recent Courses', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 15)),
                      const SizedBox(height: 10),
                      ...recentCourses.map((rc) => ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: CircleAvatar(backgroundColor: p.primary.withValues(alpha: 0.12), child: Icon(Icons.menu_book_rounded, color: p.primary, size: 18)),
                            title: Text(rc['title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13.5)),
                            subtitle: Text('${rc['subject_name']} • ${rc['module_count']} Modules • ${rc['lesson_count']} Lessons • ${rc['enrolled_count']} learners', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                            trailing: OutlinedButton(
                              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LmsCourseEditorScreen(courseId: rc['id'].toString(), filters: filters, courseRoutePrefix: courseRoutePrefix))).then((_) => onRefresh()),
                              child: const Text('Edit'),
                            ),
                          )),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Content Completion Health (${healthAlerts.length})', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 15)),
                      const SizedBox(height: 8),
                      if (healthAlerts.isEmpty)
                        Text('All courses have complete descriptions, objectives, thumbnails & lessons.', style: TextStyle(color: p.success, fontWeight: FontWeight.w600, fontSize: 12.5))
                      else
                        ...healthAlerts.take(5).map((h) {
                          final issues = <String>[];
                          if (h['missing_thumbnail'] == true) issues.add('Missing cover');
                          if (h['missing_objectives'] == true) issues.add('No objectives');
                          if (h['empty_curriculum'] == true) issues.add('Empty curriculum');
                          if (h['awaiting_approval'] == true) issues.add('Awaiting approval');
                          if (((h['empty_lessons_count'] as num?)?.toInt() ?? 0) > 0) issues.add('${h['empty_lessons_count']} empty lessons');
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.warning_amber_rounded, color: p.warning, size: 19),
                            title: Text(h['course_title'].toString(), style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
                            subtitle: Text(issues.join(' • '), style: TextStyle(color: p.warning, fontSize: 11.5)),
                            trailing: TextButton(
                              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LmsCourseEditorScreen(courseId: h['course_id'].toString(), filters: filters, courseRoutePrefix: courseRoutePrefix))).then((_) => onRefresh()),
                              child: const Text('Fix'),
                            ),
                          );
                        }),
                    ],
                  ),
                ),
              ],
            );

            final right = Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Recent Studio Activity', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 15)),
                  const SizedBox(height: 10),
                  if (activity.isEmpty)
                    Text('Recent course, module, lesson & publishing events appear here.', style: TextStyle(color: p.textMuted, fontSize: 12.5))
                  else
                    ...activity.map((a) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: CircleAvatar(radius: 14, backgroundColor: p.surfaceAlt, child: Icon(Icons.history_rounded, size: 15, color: p.primary)),
                          title: Text('${a['action']} • ${a['target_name']}', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
                          subtitle: Text('${a['actor_name']} — ${a['details']}', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                        )),
                ],
              ),
            );

            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 6, child: left),
                  const SizedBox(width: 14),
                  Expanded(flex: 4, child: right),
                ],
              );
            }
            return Column(children: [left, const SizedBox(height: 14), right]);
          },
        ),
      ],
    );
  }
}

/// 2. Content Library (Lessons + Reusable Resources) & Question Bank / Paper Builder Launchpad
class StudioContentLibraryView extends StatefulWidget {
  final Map<String, dynamic> filters;
  const StudioContentLibraryView({super.key, required this.filters});

  @override
  State<StudioContentLibraryView> createState() => _StudioContentLibraryViewState();
}

class _StudioContentLibraryViewState extends State<StudioContentLibraryView> {
  final LmsApiService _api = LmsApiService.instance;
  final _searchCtrl = TextEditingController();
  int _subMode = 0; // 0: Lessons Bank, 1: Resources Vault, 2: Quiz / QB / Paper Builder
  bool _loading = true;
  List<Map<String, dynamic>> _lessons = [];
  List<Map<String, dynamic>> _resources = [];
  List<Map<String, dynamic>> _exams = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await Future.wait([
        _api.runContentLibraryOp('list_lessons', payload: {'search': _searchCtrl.text.trim()}),
        _api.runContentLibraryOp('list_resources', payload: {'search': _searchCtrl.text.trim()}),
        _api.runQuizBridgeOp('list_exams', payload: {'search': _searchCtrl.text.trim()}),
      ]);
      if (!mounted) return;
      setState(() {
        _lessons = ((res[0]['lessons'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _resources = ((res[1]['resources'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _exams = ((res[2]['exams'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _uploadNewResource() async {
    final picked = await FilePicker.platform.pickFiles(withData: true);
    if (picked == null || picked.files.single.bytes == null) return;
    final f = picked.files.single;
    final coursesRes = await _api.listStudioCourses(pageSize: 30);
    final courses = ((coursesRes['items'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    if (courses.isEmpty || !mounted) return;
    String selectedCourseId = courses.first['id'].toString();
    final titleCtrl = TextEditingController(text: f.name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Upload & Register Learning Resource'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Resource Title')),
            const SizedBox(height: 10),
            AppSearchableDropdownFormField<String>.fromMenuItems(
              key: ValueKey('res_c_$selectedCourseId'),
              initialValue: selectedCourseId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Link to Course'),
              items: courses.map((cr) => DropdownMenuItem(value: cr['id'].toString(), child: Text(cr['title'].toString(), overflow: TextOverflow.ellipsis))).toList(),
              onChanged: (v) { if (v != null) selectedCourseId = v; },
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(c, true), child: const Text('Upload & Save')),
        ],
      ),
    );
    if (ok == true) {
      final url = await _api.uploadLmsFile(f.bytes!, f.name);
      if (url != null) {
        final ext = f.name.split('.').last.toLowerCase();
        await _api.addResource(selectedCourseId, {
          'title': titleCtrl.text.trim(),
          'resource_type': ext == 'pdf' ? 'pdf' : (['png', 'jpg', 'jpeg'].contains(ext) ? 'image' : 'document'),
          'file_url': url,
          'file_name': f.name,
          'file_size_bytes': f.bytes!.length,
        });
        _load();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(label: Text('All Lessons (${_lessons.length})'), selected: _subMode == 0, onSelected: (_) => setState(() => _subMode = 0)),
                ChoiceChip(label: Text('Learning Resources (${_resources.length})'), selected: _subMode == 1, onSelected: (_) => setState(() => _subMode = 1)),
                ChoiceChip(label: Text('Quiz & Question Bank (${_exams.length})'), selected: _subMode == 2, onSelected: (_) => setState(() => _subMode = 2)),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [
                SizedBox(
                  width: 240,
                  child: TextField(
                    controller: _searchCtrl,
                    onSubmitted: (_) => _load(),
                    decoration: InputDecoration(hintText: 'Search library...', isDense: true, prefixIcon: const Icon(Icons.search_rounded, size: 18), border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                  ),
                ),
                ElevatedButton.icon(onPressed: _uploadNewResource, style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white), icon: const Icon(Icons.upload_file_rounded, size: 17), label: const Text('Upload Resource')),
              ],
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (_loading)
          const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
        else if (_subMode == 0)
          Card(
            color: p.surface,
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
            child: Column(
              children: _lessons.map((l) => ListTile(
                    leading: Icon(Icons.play_lesson_outlined, color: p.primary),
                    title: Text(l['title'].toString(), style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                    subtitle: Text('${l['course_title']} > ${l['chapter_title']} • ${l['lesson_type'].toString().toUpperCase()} • ${l['completed_students']} completions', style: TextStyle(color: p.textMuted, fontSize: 12)),
                    trailing: Text('+${l['xp_reward']} XP', style: TextStyle(color: p.xpGold, fontWeight: FontWeight.w800)),
                  )).toList(),
            ),
          )
        else if (_subMode == 1)
          Card(
            color: p.surface,
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
            child: Column(
              children: _resources.map((r) => ListTile(
                    leading: Icon(Icons.description_outlined, color: p.primary),
                    title: Text(r['title'].toString(), style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                    subtitle: Text('${r['course_title']} • ${r['resource_type']} • ${r['file_name']}', style: TextStyle(color: p.textMuted, fontSize: 12)),
                    trailing: Wrap(
                      children: [
                        IconButton(icon: const Icon(Icons.download_rounded), onPressed: () => _api.downloadResourceFile(LmsPalette.resolveUrl(r['file_url']?.toString()), r['file_name']?.toString() ?? 'resource.pdf')),
                        IconButton(
                          icon: Icon(Icons.delete_outline, color: p.danger),
                          onPressed: () async {
                            await _api.runContentLibraryOp('delete_resource', payload: {'resource_id': r['id']});
                            _load();
                          },
                        ),
                      ],
                    ),
                  )).toList(),
            ),
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  ElevatedButton.icon(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const QuestionBankScreen())),
                    style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
                    icon: const Icon(Icons.quiz_outlined, size: 17),
                    label: const Text('Open ERP Question Bank'),
                  ),
                  ElevatedButton.icon(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ExamPaperBuilderScreen())),
                    style: ElevatedButton.styleFrom(backgroundColor: p.purple, foregroundColor: Colors.white),
                    icon: const Icon(Icons.design_services_outlined, size: 17),
                    label: const Text('Open Paper Builder'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Card(
                color: p.surface,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
                child: Column(
                  children: _exams.map((ex) => ListTile(
                        leading: Icon(Icons.fact_check_outlined, color: p.primary),
                        title: Text(ex['title'].toString(), style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                        subtitle: Text('${ex['subject_name']} • ${ex['question_count']} Qs • ${ex['total_marks']} marks • ${ex['paper_type']}', style: TextStyle(color: p.textMuted, fontSize: 12)),
                        trailing: OutlinedButton(
                          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ExamPaperBuilderScreen(examId: ex['id'].toString()))).then((_) => _load()),
                          child: const Text('Edit in Paper Builder'),
                        ),
                      )).toList(),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// 3. Assignments Tab (Create, Edit, Duplicate, Delete + Live Student Completion Analytics)
class StudioAssignmentsView extends StatefulWidget {
  final Map<String, dynamic> filters;
  const StudioAssignmentsView({super.key, required this.filters});

  @override
  State<StudioAssignmentsView> createState() => _StudioAssignmentsViewState();
}

class _StudioAssignmentsViewState extends State<StudioAssignmentsView> {
  final LmsApiService _api = LmsApiService.instance;
  bool _loading = true;
  List<Map<String, dynamic>> _assignments = [];
  List<Map<String, dynamic>> _courses = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await Future.wait([_api.listAssignments(), _api.listStudioCourses(pageSize: 50)]);
      if (!mounted) return;
      setState(() {
        _assignments = res[0] as List<Map<String, dynamic>>;
        _courses = (((res[1] as Map)['items'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openCreateOrEdit({Map<String, dynamic>? existing}) async {
    final p = LmsPalette.of(context);
    final classes = (widget.filters['classes'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final sections = (widget.filters['sections'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final reqTypes = (widget.filters['assignment_types'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final priorities = (widget.filters['priorities'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

    final titleCtrl = TextEditingController(text: existing?['title']?.toString() ?? '');
    final instrCtrl = TextEditingController(text: existing?['instructions']?.toString() ?? '');
    final xpCtrl = TextEditingController(text: (existing?['xp_reward'] ?? 60).toString());
    String? courseId = existing?['course_id']?.toString() ?? (_courses.isNotEmpty ? _courses.first['id']?.toString() : null);
    String? classId = existing?['class_id']?.toString();
    String? sectionId = existing?['section_id']?.toString();
    String reqType = existing?['requirement_type']?.toString() ?? 'mandatory';
    String priority = existing?['priority']?.toString() ?? 'HIGH';

    await showDialog(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          backgroundColor: p.surface,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: Text(existing == null ? 'Assign Learning Content to Class' : 'Edit Assignment', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
          content: SizedBox(
            width: math.min(500.0, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Assignment Title *', border: OutlineInputBorder())),
                  const SizedBox(height: 10),
                  AppSearchableDropdownFormField<String?>.fromMenuItems(
                    key: ValueKey('as_c_${courseId ?? 'none'}'),
                    initialValue: _courses.any((cr) => cr['id']?.toString() == courseId) ? courseId : null,
                    isExpanded: true,
                    allowClear: true,
                    decoration: const InputDecoration(labelText: 'Course', border: OutlineInputBorder()),
                    items: _courses.map((cr) => DropdownMenuItem(value: cr['id']?.toString(), child: Text(cr['title']?.toString() ?? '', overflow: TextOverflow.ellipsis))).toList(),
                    onChanged: (v) => setSt(() => courseId = v),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                          key: ValueKey('as_cl_${classId ?? 'all'}'),
                          initialValue: classes.any((cl) => cl['id']?.toString() == classId) ? classId : null,
                          allowClear: true,
                          decoration: const InputDecoration(labelText: 'Class', border: OutlineInputBorder()),
                          items: [const DropdownMenuItem(value: null, child: Text('All Classes')), ...classes.map((cl) => DropdownMenuItem(value: cl['id']?.toString(), child: Text(cl['name'].toString())))],
                          onChanged: (v) => setSt(() { classId = v; sectionId = null; }),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                          key: ValueKey('as_sec_${classId ?? 'all'}_${sectionId ?? 'all'}'),
                          initialValue: sections.any((s) => s['id']?.toString() == sectionId) ? sectionId : null,
                          allowClear: true,
                          decoration: const InputDecoration(labelText: 'Section', border: OutlineInputBorder()),
                          items: [
                            const DropdownMenuItem(value: null, child: Text('All Sections')),
                            ...sections.where((s) => classId == null || s['class_id']?.toString() == classId).map((s) => DropdownMenuItem(value: s['id']?.toString(), child: Text(s['name'].toString()))),
                          ],
                          onChanged: (v) => setSt(() => sectionId = v),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: AppSearchableDropdownFormField<String>.fromMenuItems(
                          key: ValueKey('as_req_$reqType'),
                          initialValue: reqTypes.any((r) => r['code'] == reqType) ? reqType : null,
                          decoration: const InputDecoration(labelText: 'Requirement', border: OutlineInputBorder()),
                          items: reqTypes.map((r) => DropdownMenuItem(value: r['code'].toString(), child: Text(r['label'].toString()))).toList(),
                          onChanged: (v) => setSt(() => reqType = v ?? reqType),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: AppSearchableDropdownFormField<String>.fromMenuItems(
                          key: ValueKey('as_pri_$priority'),
                          initialValue: priorities.any((pr) => pr['code'] == priority) ? priority : null,
                          decoration: const InputDecoration(labelText: 'Priority', border: OutlineInputBorder()),
                          items: priorities.map((pr) => DropdownMenuItem(value: pr['code'].toString(), child: Text(pr['label'].toString()))).toList(),
                          onChanged: (v) => setSt(() => priority = v ?? priority),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: TextField(controller: xpCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'XP Bonus', border: OutlineInputBorder()))),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: instrCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Instructions', border: OutlineInputBorder())),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (titleCtrl.text.trim().isEmpty) return;
                final body = {
                  'title': titleCtrl.text.trim(),
                  'instructions': instrCtrl.text.trim(),
                  'course_id': courseId,
                  'class_id': classId,
                  'section_id': sectionId,
                  'requirement_type': reqType,
                  'priority': priority,
                  'xp_reward': int.tryParse(xpCtrl.text) ?? 60,
                  'due_date': DateTime.now().add(const Duration(days: 7)).toIso8601String(),
                };
                if (existing == null) {
                  await _api.createAssignment(body);
                } else {
                  await _api.updateAssignment(existing['id'].toString(), body);
                }
                if (c.mounted) Navigator.pop(c);
                _load();
              },
              style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
              child: Text(existing == null ? 'Publish & Notify Students' : 'Save Changes'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showProgress(Map<String, dynamic> a) async {
    final p = LmsPalette.of(context);
    final rows = await _api.getAssignmentProgress(a['id'].toString());
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: p.surface,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: Text('Completion Progress: ${a['title']}', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: math.min(560.0, MediaQuery.sizeOf(c).width - 80),
          height: math.min(360.0, MediaQuery.sizeOf(c).height * 0.65),
          child: rows.isEmpty
              ? const Center(child: Text('No assigned learners found.'))
              : ListView.separated(
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final s = rows[i];
                    return ListTile(
                      dense: true,
                      title: Text(s['student_name'].toString(), style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                      subtitle: Text('Status: ${s['status']}', style: TextStyle(color: p.textMuted, fontSize: 12)),
                      trailing: Text('${s['completion_pct'] ?? 0}%', style: TextStyle(color: p.primary, fontWeight: FontWeight.w800)),
                    );
                  },
                ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            Text('Teacher Learning Assignments (${_assignments.length})', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16)),
            ElevatedButton.icon(onPressed: () => _openCreateOrEdit(), style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white), icon: const Icon(Icons.add_rounded, size: 17), label: const Text('Create Assignment')),
          ],
        ),
        const SizedBox(height: 12),
        if (_loading)
          const Padding(padding: EdgeInsets.all(28), child: Center(child: CircularProgressIndicator()))
        else if (_assignments.isEmpty)
          Card(color: p.surface, child: const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No assignments created yet.'))))
        else
          ..._assignments.map((a) => Card(
                color: p.surface,
                elevation: 0,
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
                child: ListTile(
                  title: Text(a['title'].toString(), style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
                  subtitle: Text('Course: ${a['course_title'] ?? '-'} • Class: ${a['class_name'] ?? 'All'} ${a['section_name'] ?? ''} • Priority: ${a['priority']} • Completed: ${a['completed_count'] ?? 0}/${a['total_assigned'] ?? 0}', style: TextStyle(color: p.textMuted, fontSize: 12)),
                  trailing: Wrap(
                    spacing: 4,
                    children: [
                      OutlinedButton.icon(onPressed: () => _showProgress(a), icon: const Icon(Icons.analytics_outlined, size: 15), label: const Text('Progress')),
                      IconButton(icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _openCreateOrEdit(existing: a)),
                      IconButton(icon: const Icon(Icons.copy_rounded, size: 18), onPressed: () async { await _api.duplicateAssignment(a['id'].toString()); _load(); }),
                      IconButton(icon: Icon(Icons.delete_outline, color: p.danger, size: 18), onPressed: () async { await _api.deleteAssignment(a['id'].toString()); _load(); }),
                    ],
                  ),
                ),
              )),
      ],
    );
  }
}

/// 4. Enrolments Tab (Class/Section Bulk Enrol, Student Picker, Suspend/Reinstate/Remove)
class StudioEnrolmentsView extends StatefulWidget {
  final Map<String, dynamic> filters;
  const StudioEnrolmentsView({super.key, required this.filters});

  @override
  State<StudioEnrolmentsView> createState() => _StudioEnrolmentsViewState();
}

class _StudioEnrolmentsViewState extends State<StudioEnrolmentsView> {
  final LmsApiService _api = LmsApiService.instance;
  final _searchCtrl = TextEditingController();
  String? _courseId;
  bool _loading = true;
  List<Map<String, dynamic>> _enrolments = [];
  List<Map<String, dynamic>> _courses = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await Future.wait([
        _api.runEnrolmentsOp('list', payload: {'course_id': _courseId, 'search': _searchCtrl.text.trim()}),
        _api.listStudioCourses(pageSize: 50),
      ]);
      if (!mounted) return;
      setState(() {
        _enrolments = ((res[0]['enrolments'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _courses = ((res[1]['items'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openEnrollDialog() async {
    if (_courses.isEmpty) return;
    final p = LmsPalette.of(context);
    final classes = (widget.filters['classes'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    String targetCourse = _courseId ?? _courses.first['id'].toString();
    String? classId;
    List<Map<String, dynamic>> students = [];
    final pickedStudents = <String>{};
    bool loadingSt = true;

    await showDialog(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (ctx, setSt) {
          if (loadingSt) {
            _api.runEnrolmentsOp('list_students', payload: {'class_id': classId}).then((res) {
              if (!ctx.mounted) return;
              setSt(() {
                students = ((res['students'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
                loadingSt = false;
              });
            });
          }
          return AlertDialog(
            backgroundColor: p.surface,
            insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            title: Text('Enrol Students in Course', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
            content: SizedBox(
              width: math.min(540.0, MediaQuery.sizeOf(ctx).width - 80),
              height: math.min(400.0, MediaQuery.sizeOf(ctx).height * 0.68),
              child: Column(
                children: [
                  AppSearchableDropdownFormField<String>.fromMenuItems(
                    key: ValueKey('enr_tc_$targetCourse'),
                    initialValue: targetCourse,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Select Course', border: OutlineInputBorder()),
                    items: _courses.map((cr) => DropdownMenuItem(value: cr['id'].toString(), child: Text(cr['title'].toString(), overflow: TextOverflow.ellipsis))).toList(),
                    onChanged: (v) { if (v != null) setSt(() => targetCourse = v); },
                  ),
                  const SizedBox(height: 8),
                  LayoutBuilder(
                    builder: (_, box) {
                      final classDrop = AppSearchableDropdownFormField<String?>.fromMenuItems(
                        key: ValueKey('enr_cl_${classId ?? 'all'}'),
                        initialValue: classId,
                        allowClear: true,
                        decoration: const InputDecoration(labelText: 'Filter by Class', border: OutlineInputBorder(), isDense: true),
                        items: [const DropdownMenuItem(value: null, child: Text('All Classes')), ...classes.map((cl) => DropdownMenuItem(value: cl['id'].toString(), child: Text(cl['name'].toString())))],
                        onChanged: (v) => setSt(() { classId = v; loadingSt = true; }),
                      );
                      final enrolBtn = ElevatedButton(
                        onPressed: () async {
                          final r = await _api.runEnrolmentsOp('enroll_class_section', payload: {'course_id': targetCourse, 'class_id': classId});
                          if (!c.mounted) return;
                          Navigator.pop(c);
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Enrolled ${r['enrolled_count']} students by class')));
                          _load();
                        },
                        child: const Text('Enrol Entire Class'),
                      );
                      if (box.maxWidth < 360) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [classDrop, const SizedBox(height: 8), enrolBtn],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: classDrop),
                          const SizedBox(width: 8),
                          enrolBtn,
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: loadingSt
                        ? const Center(child: CircularProgressIndicator())
                        : ListView.builder(
                            itemCount: students.length,
                            itemBuilder: (_, i) {
                              final st = students[i];
                              final sid = st['id'].toString();
                              return CheckboxListTile(
                                dense: true,
                                value: pickedStudents.contains(sid),
                                onChanged: (v) => setSt(() => v == true ? pickedStudents.add(sid) : pickedStudents.remove(sid)),
                                title: Text(st['full_name'].toString(), style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
                                subtitle: Text('${st['class_name']} ${st['section_name']} • Adm: ${st['admission_number']}', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: pickedStudents.isEmpty
                    ? null
                    : () async {
                        await _api.runEnrolmentsOp('enroll_students', payload: {'course_id': targetCourse, 'student_ids': pickedStudents.toList()});
                        if (ctx.mounted) Navigator.pop(c);
                        _load();
                      },
                style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
                child: Text('Enrol Selected (${pickedStudents.length})'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: 8,
              children: [
                SizedBox(
                  width: 240,
                  child: TextField(
                    controller: _searchCtrl,
                    onSubmitted: (_) => _load(),
                    decoration: InputDecoration(hintText: 'Search student or course...', isDense: true, prefixIcon: const Icon(Icons.search_rounded, size: 18), border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                  ),
                ),
                SizedBox(
                  width: 240,
                  child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                    key: ValueKey('enr_f_${_courseId ?? 'all'}'),
                    initialValue: _courses.any((c) => c['id'].toString() == _courseId) ? _courseId : null,
                    isDense: true,
                    isExpanded: true,
                    allowClear: true,
                    decoration: InputDecoration(labelText: 'Course', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                    items: [const DropdownMenuItem(value: null, child: Text('All Courses')), ..._courses.map((cr) => DropdownMenuItem(value: cr['id'].toString(), child: Text(cr['title'].toString(), overflow: TextOverflow.ellipsis)))],
                    onChanged: (v) { setState(() => _courseId = v); _load(); },
                  ),
                ),
              ],
            ),
            ElevatedButton.icon(onPressed: _openEnrollDialog, style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white), icon: const Icon(Icons.group_add_rounded, size: 17), label: const Text('Enrol Students')),
          ],
        ),
        const SizedBox(height: 12),
        if (_loading)
          const Padding(padding: EdgeInsets.all(28), child: Center(child: CircularProgressIndicator()))
        else if (_enrolments.isEmpty)
          Card(color: p.surface, child: const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No enrolments matched.'))))
        else
          Card(
            color: p.surface,
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
            child: Column(
              children: _enrolments.map((en) => ListTile(
                    leading: CircleAvatar(backgroundColor: p.primary.withValues(alpha: 0.14), child: Text((en['student_name']?.toString() ?? 'S')[0], style: TextStyle(color: p.primary, fontWeight: FontWeight.w800))),
                    title: Text('${en['student_name']} • ${en['course_title']}', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13.5)),
                    subtitle: Text('${en['class_name']} ${en['section_name']} • Source: ${en['enrollment_source']} • Progress: ${en['completion_pct']}% • ${en['status'].toString().toUpperCase()}', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                    trailing: Wrap(
                      spacing: 4,
                      children: [
                        TextButton(
                          onPressed: () async {
                            await _api.runEnrolmentsOp('update_status', payload: {'enrolment_id': en['id'], 'status': en['status'] == 'suspended' ? 'active' : 'suspended'});
                            _load();
                          },
                          child: Text(en['status'] == 'suspended' ? 'Reinstate' : 'Suspend'),
                        ),
                        IconButton(
                          icon: Icon(Icons.person_remove_outlined, color: p.danger, size: 18),
                          onPressed: () async {
                            await _api.runEnrolmentsOp('remove_enrolment', payload: {'enrolment_id': en['id']});
                            _load();
                          },
                        ),
                      ],
                    ),
                  )).toList(),
            ),
          ),
      ],
    );
  }
}

/// 5. Progress & Reports Analytics Tab (Course, Lesson, Quiz & Student Metrics + Export)
class StudioAnalyticsView extends StatefulWidget {
  final String? initialCourseId;
  const StudioAnalyticsView({super.key, this.initialCourseId});

  @override
  State<StudioAnalyticsView> createState() => _StudioAnalyticsViewState();
}

class _StudioAnalyticsViewState extends State<StudioAnalyticsView> {
  final LmsApiService _api = LmsApiService.instance;
  bool _loading = true;
  Map<String, dynamic> _data = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await _api.getStudioAnalytics(courseId: widget.initialCourseId);
      if (mounted) setState(() { _data = res; _loading = false; });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _exportCsv() async {
    final courses = ((_data['course_analytics'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final buf = StringBuffer('Course,Subject,Enrolled,Completed,Avg Progress %,Avg Time (min),Lessons\n');
    for (final c in courses) {
      buf.writeln('"${c['title']}","${c['subject_name']}",${c['enrolled_count']},${c['completed_count']},${c['avg_progress_pct']},${c['avg_time_minutes']},${c['lesson_count']}');
    }
    await getDownloadHelper().downloadBytes(utf8.encode(buf.toString()), 'lms_studio_analytics.csv');
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Analytics exported to CSV')));
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    if (_loading) return const Padding(padding: EdgeInsets.all(36), child: Center(child: CircularProgressIndicator()));

    final courses = ((_data['course_analytics'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final lessons = ((_data['lesson_engagement'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final quizzes = ((_data['quiz_performance'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final students = ((_data['student_analytics'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Real-Time LMS Progress & Analytics', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16)),
            OutlinedButton.icon(onPressed: _exportCsv, icon: const Icon(Icons.download_rounded, size: 17), label: const Text('Export CSV Report')),
          ],
        ),
        const SizedBox(height: 12),
        Card(
          color: p.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(padding: const EdgeInsets.all(14), child: Text('Course Completion & Engagement', style: TextStyle(color: p.text, fontWeight: FontWeight.w800))),
              const Divider(height: 1),
              ...courses.map((c) => ListTile(
                    title: Text(c['title'].toString(), style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13.5)),
                    subtitle: Text('${c['subject_name']} • ${c['enrolled_count']} enrolled • ${c['completed_count']} completed • Avg time: ${c['avg_time_minutes']}m', style: TextStyle(color: p.textMuted, fontSize: 12)),
                    trailing: Text('${c['avg_progress_pct']}%', style: TextStyle(color: p.primary, fontWeight: FontWeight.w800, fontSize: 14)),
                  )),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Card(
          color: p.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(padding: const EdgeInsets.all(14), child: Text('Quiz Performance (Evaluated via Exam Engine)', style: TextStyle(color: p.text, fontWeight: FontWeight.w800))),
              const Divider(height: 1),
              if (quizzes.isEmpty)
                const Padding(padding: EdgeInsets.all(16), child: Text('No quiz attempts recorded yet.'))
              else
                ...quizzes.map((q) => ListTile(
                      title: Text(q['quiz_title'].toString(), style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
                      subtitle: Text('${q['course_title']} • ${q['attempts_count']} attempts • Pass rate: ${q['pass_rate_pct']}%', style: TextStyle(color: p.textMuted, fontSize: 12)),
                      trailing: Text('Avg ${q['avg_score']}/${q['total_marks']}', style: TextStyle(color: p.success, fontWeight: FontWeight.w800)),
                    )),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Card(
          color: p.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(padding: const EdgeInsets.all(14), child: Text('Top Lesson Completions & Student Progress (${students.length} Learners)', style: TextStyle(color: p.text, fontWeight: FontWeight.w800))),
              const Divider(height: 1),
              ...lessons.take(6).map((l) => ListTile(
                    dense: true,
                    title: Text(l['title'].toString(), style: TextStyle(color: p.text, fontWeight: FontWeight.w600)),
                    subtitle: Text('${l['course_title']} • ${l['views_count']} views • ${l['completions_count']} completions'),
                    trailing: Text('${l['avg_time_minutes']}m avg'),
                  )),
            ],
          ),
        ),
      ],
    );
  }
}

/// 6. Discussions & Q&A Moderation Inbox + Content Issue Reports
class StudioDiscussionsView extends StatefulWidget {
  const StudioDiscussionsView({super.key});

  @override
  State<StudioDiscussionsView> createState() => _StudioDiscussionsViewState();
}

class _StudioDiscussionsViewState extends State<StudioDiscussionsView> {
  final LmsApiService _api = LmsApiService.instance;
  bool _loading = true;
  bool _unresolvedOnly = false;
  List<Map<String, dynamic>> _posts = [];
  List<Map<String, dynamic>> _issues = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await _api.runStudioDiscussionsOp('list', payload: {'unresolved_only': _unresolvedOnly});
      if (mounted) {
        setState(() {
          _posts = ((res['posts'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
          _issues = ((res['issue_reports'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _replyToPost(Map<String, dynamic> post) async {
    final ctrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Reply to ${post['author_name']}'),
        content: TextField(controller: ctrl, maxLines: 4, decoration: const InputDecoration(hintText: 'Write authoritative teacher answer...', border: OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (ctrl.text.trim().isEmpty) return;
              await _api.createDiscussion(post['course_id'].toString(), parentId: post['id'].toString(), postKind: post['post_kind'].toString(), body: ctrl.text.trim());
              if (c.mounted) Navigator.pop(c);
              _load();
            },
            child: const Text('Post Reply'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Course Discussions & Q&A Moderation (${_posts.length})', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16)),
            FilterChip(
              label: const Text('Unresolved Q&A Only'),
              selected: _unresolvedOnly,
              onSelected: (v) { setState(() => _unresolvedOnly = v); _load(); },
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_loading)
          const Padding(padding: EdgeInsets.all(28), child: Center(child: CircularProgressIndicator()))
        else ...[
          Card(
            color: p.surface,
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
            child: _posts.isEmpty
                ? const Padding(padding: EdgeInsets.all(20), child: Center(child: Text('No discussion posts found.')))
                : Column(
                    children: _posts.map((d) => ListTile(
                          leading: Icon(d['post_kind'] == 'qa' ? Icons.help_outline_rounded : Icons.forum_outlined, color: d['is_answered'] == true ? p.success : p.primary),
                          title: Text('${d['title'].toString().isNotEmpty ? d['title'] : d['body']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                          subtitle: Text('${d['course_title']} • By ${d['author_name']} • ${d['replies_count']} replies • ${d['is_answered'] == true ? 'Resolved' : 'Open'}', style: TextStyle(color: p.textMuted, fontSize: 12)),
                          trailing: Wrap(
                            spacing: 4,
                            children: [
                              OutlinedButton(onPressed: () => _replyToPost(d), child: const Text('Reply')),
                              IconButton(icon: Icon(Icons.push_pin_outlined, size: 18, color: d['is_pinned'] == true ? p.primary : p.textMuted), tooltip: 'Pin/Unpin', onPressed: () async { await _api.runStudioDiscussionsOp('moderate', payload: {'discussion_id': d['id'], 'mod_op': 'pin'}); _load(); }),
                              IconButton(icon: Icon(Icons.check_circle_outline, size: 18, color: d['is_answered'] == true ? p.success : p.textMuted), tooltip: 'Mark Resolved', onPressed: () async { await _api.runStudioDiscussionsOp('moderate', payload: {'discussion_id': d['id'], 'mod_op': d['is_answered'] == true ? 'reopen' : 'resolve'}); _load(); }),
                            ],
                          ),
                        )).toList(),
                  ),
          ),
          if (_issues.isNotEmpty) ...[
            const SizedBox(height: 14),
            Card(
              color: p.surface,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(padding: const EdgeInsets.all(14), child: Text('Content Issue Reports (${_issues.length})', style: TextStyle(color: p.text, fontWeight: FontWeight.w800))),
                  ..._issues.map((ir) => ListTile(
                        title: Text('${ir['course_title']} > ${ir['topic_title']}', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                        subtitle: Text('${ir['issue_type']}: ${ir['description']} (${ir['status']})'),
                        trailing: ElevatedButton(
                          onPressed: () async {
                            await _api.runStudioDiscussionsOp('resolve_issue', payload: {'issue_id': ir['id'], 'status': 'resolved'});
                            _load();
                          },
                          child: const Text('Resolve'),
                        ),
                      )),
                ],
              ),
            ),
          ],
        ],
      ],
    );
  }
}

/// 7. XP Rules & Achievements Tab (Reuses public.xp_rules & public.achievements)
class StudioXpAchievementsView extends StatefulWidget {
  const StudioXpAchievementsView({super.key});

  @override
  State<StudioXpAchievementsView> createState() => _StudioXpAchievementsViewState();
}

class _StudioXpAchievementsViewState extends State<StudioXpAchievementsView> {
  final LmsApiService _api = LmsApiService.instance;
  bool _loading = true;
  List<Map<String, dynamic>> _rules = [];
  List<Map<String, dynamic>> _achievements = [];
  List<Map<String, dynamic>> _ledger = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await _api.runStudioXpSettingsOp('get_all');
      if (mounted) {
        setState(() {
          _rules = ((res['xp_rules'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
          _achievements = ((res['achievements'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
          _ledger = ((res['xp_ledger'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _editXpRule(Map<String, dynamic> r) async {
    final xpCtrl = TextEditingController(text: r['xp_amount'].toString());
    bool active = r['is_active'] != false;
    await showDialog(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: Text('Edit XP Rule: ${r['activity_name']}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: xpCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'XP Amount')),
              SwitchListTile(value: active, onChanged: (v) => setSt(() => active = v), title: const Text('Rule Active')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                await _api.runStudioXpSettingsOp('update_xp_rule', payload: {'rule_id': r['id'], 'xp_amount': int.tryParse(xpCtrl.text) ?? 50, 'is_active': active});
                if (c.mounted) Navigator.pop(c);
                _load();
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _createBadge() async {
    final nameCtrl = TextEditingController();
    final critCtrl = TextEditingController(text: 'Complete 5 LMS courses');
    final xpCtrl = TextEditingController(text: '200');
    await showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Create LMS Achievement Badge'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Badge Name')),
            const SizedBox(height: 8),
            TextField(controller: critCtrl, decoration: const InputDecoration(labelText: 'Criteria Description')),
            const SizedBox(height: 8),
            TextField(controller: xpCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Bonus XP')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (nameCtrl.text.trim().isEmpty) return;
              await _api.runStudioXpSettingsOp('create_achievement', payload: {'name': nameCtrl.text.trim(), 'criteria': critCtrl.text.trim(), 'xp_reward': int.tryParse(xpCtrl.text) ?? 200});
              if (c.mounted) Navigator.pop(c);
              _load();
            },
            child: const Text('Create Badge'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    if (_loading) return const Padding(padding: EdgeInsets.all(28), child: Center(child: CircularProgressIndicator()));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('XP Engine Rules & Achievements Integration', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16)),
            ElevatedButton.icon(onPressed: _createBadge, style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white), icon: const Icon(Icons.emoji_events_outlined, size: 17), label: const Text('New Achievement Badge')),
          ],
        ),
        const SizedBox(height: 12),
        Card(
          color: p.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
          child: Column(
            children: _rules.map((r) => ListTile(
                  leading: Icon(Icons.star_rounded, color: p.xpGold),
                  title: Text('${r['activity_name']} (${r['rule_code']})', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13.5)),
                  subtitle: Text(r['description']?.toString() ?? '', style: TextStyle(color: p.textMuted, fontSize: 12)),
                  trailing: Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Chip(label: Text('+${r['xp_amount']} XP', style: const TextStyle(fontWeight: FontWeight.w800))),
                      OutlinedButton(onPressed: () => _editXpRule(r), child: const Text('Configure')),
                    ],
                  ),
                )).toList(),
          ),
        ),
        const SizedBox(height: 14),
        Card(
          color: p.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(padding: const EdgeInsets.all(14), child: Text('Achievements (${_achievements.length}) & Recent LMS XP Ledger (${_ledger.length})', style: TextStyle(color: p.text, fontWeight: FontWeight.w800))),
              const Divider(height: 1),
              ..._ledger.take(8).map((tx) => ListTile(
                    dense: true,
                    title: Text('${tx['student_name']} • ${tx['description']}', style: TextStyle(color: p.text, fontWeight: FontWeight.w600)),
                    trailing: Text('+${tx['amount']} XP', style: TextStyle(color: p.success, fontWeight: FontWeight.w800)),
                  )),
            ],
          ),
        ),
      ],
    );
  }
}

/// 8. LMS Studio Settings & Enterprise Audit Logs Tab
class StudioSettingsAuditView extends StatefulWidget {
  const StudioSettingsAuditView({super.key});

  @override
  State<StudioSettingsAuditView> createState() => _StudioSettingsAuditViewState();
}

class _StudioSettingsAuditViewState extends State<StudioSettingsAuditView> {
  final LmsApiService _api = LmsApiService.instance;
  bool _loading = true;
  bool _saving = false;
  Map<String, dynamic> _general = {};
  Map<String, dynamic> _course = {};
  Map<String, dynamic> _quiz = {};
  Map<String, dynamic> _notif = {};
  List<Map<String, dynamic>> _audits = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await _api.runStudioXpSettingsOp('get_all');
      final st = Map<String, dynamic>.from(res['settings'] as Map? ?? {});
      if (mounted) {
        setState(() {
          _general = Map<String, dynamic>.from(st['general_settings'] as Map? ?? {'lms_enabled': true, 'auto_enroll_by_class': true});
          _course = Map<String, dynamic>.from(st['course_settings'] as Map? ?? {'require_approval_for_publish': false, 'allow_course_duplication': true});
          _quiz = Map<String, dynamic>.from(st['quiz_settings'] as Map? ?? {'use_question_bank': true, 'use_paper_builder': true});
          _notif = Map<String, dynamic>.from(st['notification_settings'] as Map? ?? {'on_course_publish': true, 'on_assignment': true, 'on_qa_question': true});
          _audits = ((res['audit_logs'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _saveSettings() async {
    setState(() => _saving = true);
    try {
      await _api.runStudioXpSettingsOp('save_settings', payload: {
        'general_settings': _general,
        'course_settings': _course,
        'quiz_settings': _quiz,
        'notification_settings': _notif,
      });
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('LMS Studio Settings persisted successfully')));
      _load();
    } catch (e) {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    if (_loading) return const Padding(padding: EdgeInsets.all(28), child: Center(child: CircularProgressIndicator()));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          color: p.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Institution LMS Studio Configuration', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16)),
                    ElevatedButton.icon(
                      onPressed: _saving ? null : _saveSettings,
                      style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
                      icon: const Icon(Icons.save_rounded, size: 17),
                      label: Text(_saving ? 'Saving...' : 'Save Settings'),
                    ),
                  ],
                ),
                const Divider(height: 20),
                SwitchListTile(value: _general['lms_enabled'] != false, onChanged: (v) => setState(() => _general['lms_enabled'] = v), title: const Text('Enable LMS Platform')),
                SwitchListTile(value: _general['auto_enroll_by_class'] != false, onChanged: (v) => setState(() => _general['auto_enroll_by_class'] = v), title: const Text('Auto-Enrol Students by Class / Section')),
                SwitchListTile(value: _course['require_approval_for_publish'] == true, onChanged: (v) => setState(() => _course['require_approval_for_publish'] = v), title: const Text('Require Reviewer Approval Before Course Publication')),
                SwitchListTile(value: _quiz['use_question_bank'] != false, onChanged: (v) => setState(() => _quiz['use_question_bank'] = v), title: const Text('Integrate Existing ERP Question Bank & Paper Builder for LMS Quizzes')),
                SwitchListTile(value: _notif['on_course_publish'] != false, onChanged: (v) => setState(() => _notif['on_course_publish'] = v), title: const Text('Send ERP Notifications on Course Publication & Assignments')),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Card(
          color: p.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(padding: const EdgeInsets.all(14), child: Text('Enterprise Audit & Change Logs (${_audits.length})', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 15))),
              const Divider(height: 1),
              if (_audits.isEmpty)
                const Padding(padding: EdgeInsets.all(18), child: Text('No Studio audit events recorded yet.'))
              else
                ..._audits.take(15).map((al) => ListTile(
                      dense: true,
                      leading: Icon(Icons.verified_user_outlined, size: 17, color: p.primary),
                      title: Text('${al['action']} • ${al['target_name']}', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
                      subtitle: Text('${al['actor_name']} (${al['actor_role']}) — ${al['details']}', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                    )),
            ],
          ),
        ),
      ],
    );
  }
}
