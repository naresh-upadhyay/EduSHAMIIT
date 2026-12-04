import 'dart:async';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import '../services/lms_api_service.dart';
import '../widgets/lms_palette.dart';
import 'lms_module_lesson_modals.dart';

/// Complete Course Editor & Visual Curriculum Builder matching Screenshot 2.
/// Supports Create & Edit modes, all 7 configuration tabs, live Curriculum
/// tree, Drag/Reorder, Resource Library linking, Assignments, Enrolments,
/// XP & Completion Rules, Publishing Checklist, and Version History.
class LmsCourseEditorScreen extends StatefulWidget {
  final String? courseId;
  final Map<String, dynamic> filters;
  final String courseRoutePrefix;
  final VoidCallback? onOpenAnalytics;
  final int initialTab;

  const LmsCourseEditorScreen({
    super.key,
    this.courseId,
    required this.filters,
    required this.courseRoutePrefix,
    this.onOpenAnalytics,
    this.initialTab = 0,
  });

  @override
  State<LmsCourseEditorScreen> createState() => _LmsCourseEditorScreenState();
}

class _LmsCourseEditorScreenState extends State<LmsCourseEditorScreen> with SingleTickerProviderStateMixin {
  final LmsApiService _api = LmsApiService.instance;
  late TabController _tabCtrl;

  String? _courseId;
  bool _loading = true;
  bool _saving = false;
  bool _dirty = false;
  String _autosaveLabel = 'All changes saved';
  Timer? _autosaveTimer;

  Map<String, dynamic> _course = {};
  List<Map<String, dynamic>> _chapters = [];
  List<Map<String, dynamic>> _resources = [];
  List<Map<String, dynamic>> _versions = [];
  List<Map<String, dynamic>> _enrolments = [];
  List<Map<String, dynamic>> _assignments = [];
  Map<String, dynamic> _checklist = {};
  final Set<String> _expandedChapters = {};

  // Form Controllers
  final _titleCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _shortDescCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _thumbCtrl = TextEditingController();
  final _bannerCtrl = TextEditingController();
  final _xpCtrl = TextEditingController(text: '250');
  final _durCtrl = TextEditingController(text: '60');
  final _tagsCtrl = TextEditingController();
  final _prereqCtrl = TextEditingController();
  final _minPctCtrl = TextEditingController(text: '100');
  final _objInputCtrl = TextEditingController();

  List<String> _objectives = [];
  String? _subjectId;
  String? _classId;
  String? _sectionId;
  String? _instructorId;
  String _session = '2026-27';
  String _categoryCode = 'SCIENCE';
  String _difficultyLevel = 'basic';
  String _languageCode = 'EN';
  String _visibility = 'PUBLIC';
  String _pubStatus = 'draft';
  bool _isFeatured = false;
  bool _allowDiscussions = true;
  bool _allowQa = true;
  bool _allowBookmarks = true;
  bool _allowNotes = true;
  bool _allowDownloads = true;
  bool _enableCerts = false;
  bool _enableFeedback = true;
  bool _enableRatings = true;
  bool _requireQuizzes = true;
  bool _seqUnlock = false;

  // Curriculum Builder Selected Node (Module or Lesson)
  Map<String, dynamic>? _selectedNode;
  String _selectedNodeType = 'module';

  @override
  void initState() {
    super.initState();
    _courseId = widget.courseId;
    _tabCtrl = TabController(length: 7, vsync: this, initialIndex: widget.initialTab.clamp(0, 6));
    _loadWorkspace();
  }

  @override
  void dispose() {
    _autosaveTimer?.cancel();
    _tabCtrl.dispose();
    _titleCtrl.dispose();
    _codeCtrl.dispose();
    _shortDescCtrl.dispose();
    _descCtrl.dispose();
    _thumbCtrl.dispose();
    _bannerCtrl.dispose();
    _xpCtrl.dispose();
    _durCtrl.dispose();
    _tagsCtrl.dispose();
    _prereqCtrl.dispose();
    _minPctCtrl.dispose();
    _objInputCtrl.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _filterList(String key) =>
      (widget.filters[key] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

  Future<void> _loadWorkspace() async {
    if (_courseId == null || _courseId!.isEmpty) {
      final subjects = _filterList('subjects');
      setState(() {
        _loading = false;
        _subjectId = subjects.isNotEmpty ? subjects.first['id']?.toString() : null;
        _thumbCtrl.text = '/api/lms/assets/image/lungs_respiratory.png';
        _objectives = ['Understand core concepts step-by-step'];
      });
      return;
    }

    setState(() => _loading = true);
    try {
      final res = await Future.wait([
        _api.getStudioCourseWorkspace(_courseId!),
        _api.runEnrolmentsOp('list', payload: {'course_id': _courseId}),
        _api.listAssignments(),
      ]);
      if (!mounted) return;
      final ws = res[0] as Map<String, dynamic>;
      final cr = Map<String, dynamic>.from(ws['course'] as Map? ?? {});
      final chs = ((ws['chapters'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      final resList = ((ws['resources'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      final vers = ((ws['versions'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      final enrs = (((res[1] as Map)['enrolments'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      final allAssgn = (res[2] as List<Map<String, dynamic>>).where((a) => a['course_id']?.toString() == _courseId).toList();

      _titleCtrl.text = cr['title']?.toString() ?? '';
      _codeCtrl.text = cr['course_code']?.toString() ?? '';
      _shortDescCtrl.text = cr['short_description']?.toString() ?? '';
      _descCtrl.text = cr['description']?.toString() ?? '';
      _thumbCtrl.text = cr['thumbnail_url']?.toString() ?? '';
      _bannerCtrl.text = cr['banner_url']?.toString() ?? '';
      _xpCtrl.text = (cr['xp_reward'] ?? 250).toString();
      _durCtrl.text = (cr['estimated_duration_minutes'] ?? 60).toString();
      _tagsCtrl.text = ((cr['tags'] as List?) ?? []).join(', ');
      _prereqCtrl.text = ((cr['prerequisites'] as List?) ?? []).join(', ');
      final comp = Map<String, dynamic>.from(cr['completion_criteria'] as Map? ?? {});
      _minPctCtrl.text = (comp['min_completion_pct'] ?? 100).toString();
      _requireQuizzes = comp['require_quizzes'] != false;
      _seqUnlock = comp['sequential_unlock'] == true;
      _objectives = ((cr['learning_objectives'] as List?) ?? []).map((e) => e.toString()).toList();

      setState(() {
        _course = cr;
        _chapters = chs;
        _resources = resList;
        _versions = vers;
        _enrolments = enrs;
        _assignments = allAssgn;
        _checklist = Map<String, dynamic>.from(ws['checklist'] as Map? ?? {});
        if (_expandedChapters.isEmpty && chs.isNotEmpty) {
          _expandedChapters.add(chs.first['id'].toString());
        }
        _subjectId = cr['subject_id']?.toString();
        _classId = cr['class_id']?.toString();
        _sectionId = cr['section_id']?.toString();
        _instructorId = cr['instructor_id']?.toString();
        _session = cr['academic_session']?.toString() ?? '2026-27';
        _categoryCode = cr['category_code']?.toString() ?? 'SCIENCE';
        _difficultyLevel = cr['difficulty_level']?.toString() ?? 'basic';
        _languageCode = cr['language_code']?.toString() ?? 'EN';
        _visibility = cr['visibility']?.toString() ?? 'PUBLIC';
        _pubStatus = cr['publication_status']?.toString() ?? 'draft';
        _isFeatured = cr['is_featured'] == true;
        _allowDiscussions = cr['allow_discussions'] != false;
        _allowQa = cr['allow_qa'] != false;
        _allowBookmarks = cr['allow_bookmarks'] != false;
        _allowNotes = cr['allow_notes'] != false;
        _allowDownloads = cr['allow_downloads'] != false;
        _enableCerts = cr['enable_certificates'] == true;
        _enableFeedback = cr['enable_feedback'] != false;
        _enableRatings = cr['enable_ratings'] != false;
        _loading = false;
        _dirty = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  void _markDirty() {
    _dirty = true;
    _autosaveTimer?.cancel();
    if (_courseId == null) return;
    setState(() => _autosaveLabel = 'Pending changes...');
    _autosaveTimer = Timer(const Duration(seconds: 2), () => _saveCourse(asDraft: null, silent: true));
  }

  Map<String, dynamic> _buildSavePayload({String? overrideStatus, bool saveVersion = false, String? summary}) {
    return {
      if (_courseId != null) 'course_id': _courseId,
      'title': _titleCtrl.text.trim().isEmpty ? 'Untitled Course' : _titleCtrl.text.trim(),
      if (_codeCtrl.text.trim().isNotEmpty) 'course_code': _codeCtrl.text.trim(),
      'short_description': _shortDescCtrl.text.trim(),
      'description': _descCtrl.text.trim(),
      'thumbnail_url': _thumbCtrl.text.trim(),
      'banner_url': _bannerCtrl.text.trim(),
      'subject_id': _subjectId,
      'class_id': _classId,
      'section_id': _sectionId,
      'instructor_id': _instructorId,
      'academic_session': _session,
      'category_code': _categoryCode,
      'difficulty_level': _difficultyLevel,
      'language_code': _languageCode,
      'visibility': _visibility,
      'publication_status': overrideStatus ?? _pubStatus,
      'is_featured': _isFeatured,
      'estimated_duration_minutes': int.tryParse(_durCtrl.text) ?? 60,
      'xp_reward': int.tryParse(_xpCtrl.text) ?? 250,
      'learning_objectives': _objectives,
      'prerequisites': _prereqCtrl.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
      'tags': _tagsCtrl.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
      'completion_criteria': {
        'min_completion_pct': int.tryParse(_minPctCtrl.text) ?? 100,
        'require_quizzes': _requireQuizzes,
        'sequential_unlock': _seqUnlock,
      },
      'allow_discussions': _allowDiscussions,
      'allow_qa': _allowQa,
      'allow_bookmarks': _allowBookmarks,
      'allow_notes': _allowNotes,
      'allow_downloads': _allowDownloads,
      'enable_certificates': _enableCerts,
      'enable_feedback': _enableFeedback,
      'enable_ratings': _enableRatings,
      if (saveVersion) 'save_version': true,
      if (summary != null) 'change_summary': summary,
    };
  }

  Future<bool> _saveCourse({bool? asDraft, bool silent = false, bool saveVersion = false, String? summary}) async {
    if (_titleCtrl.text.trim().isEmpty && !silent) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Course Title is required')));
      return false;
    }
    if (!silent) setState(() => _saving = true);
    if (silent) setState(() => _autosaveLabel = 'Saving...');
    try {
      final status = asDraft == true ? 'draft' : (asDraft == false ? _pubStatus : null);
      final res = await _api.saveStudioCourseFull(_buildSavePayload(overrideStatus: status, saveVersion: saveVersion, summary: summary));
      final cid = res['course_id']?.toString();
      if (!mounted) return false;
      setState(() {
        if (cid != null && cid.isNotEmpty) _courseId = cid;
        if (status != null) _pubStatus = status;
        _saving = false;
        _dirty = false;
        _autosaveLabel = 'Saved just now';
      });
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(asDraft == true ? 'Saved as draft' : 'Course saved successfully!')));
        await _loadWorkspace();
      }
      return true;
    } catch (e) {
      if (!mounted) return false;
      setState(() {
        _saving = false;
        _autosaveLabel = 'Autosave retry needed';
      });
      if (!silent) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
      return false;
    }
  }

  Future<void> _ensureCourseExistsBeforeChildOp(Future<void> Function() action) async {
    if (_courseId == null || _courseId!.isEmpty) {
      final ok = await _saveCourse(asDraft: true, silent: false);
      if (!ok) return;
    }
    await action();
  }

  Future<void> _pickAndUploadImage(TextEditingController targetCtrl) async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
    if (picked == null || picked.files.single.bytes == null) return;
    final f = picked.files.single;
    final url = await _api.uploadLmsFile(f.bytes!, f.name);
    if (url != null && mounted) {
      setState(() => targetCtrl.text = url);
      _markDirty();
    }
  }

  Future<void> _runLifecycle(String action, {Map<String, dynamic>? payload}) async {
    if (_courseId == null) return;
    try {
      await _api.runCourseLifecycle(_courseId!, action, payload: payload);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Workflow action "$action" completed')));
      await _loadWorkspace();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  Future<void> _handleBackWithGuard() async {
    if (_dirty) {
      final choice = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Unsaved Changes'),
          content: const Text('You have unsaved changes in this course. Save before leaving?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, 'discard'), child: const Text('Discard')),
            TextButton(onPressed: () => Navigator.pop(c, 'stay'), child: const Text('Keep Editing')),
            ElevatedButton(onPressed: () => Navigator.pop(c, 'save'), child: const Text('Save & Exit')),
          ],
        ),
      );
      if (choice == 'stay' || choice == null) return;
      if (choice == 'save') {
        final ok = await _saveCourse(asDraft: _courseId == null ? true : null);
        if (!ok) return;
      }
    }
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final isWide = MediaQuery.of(context).size.width >= 980;

    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBackWithGuard();
      },
      child: Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  // Top Breadcrumb & Course Action Header (Screenshot 2)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 10),
                    decoration: BoxDecoration(color: p.surface, border: Border(bottom: BorderSide(color: p.border))),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.home_outlined, size: 15, color: p.textMuted),
                                  Flexible(
                                    child: Text(
                                      '  >  LMS Studio  >  Courses  >  ${_courseId == null ? 'Create Course' : 'Edit Course'}',
                                      style: TextStyle(color: p.textMuted, fontSize: 12, fontWeight: FontWeight.w600),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: p.surfaceAlt,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: p.border),
                                ),
                                child: Text(_autosaveLabel, style: TextStyle(color: p.textMuted, fontSize: 11, fontWeight: FontWeight.w600)),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            spacing: 12,
                            runSpacing: 10,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: SizedBox(
                                      width: 64,
                                      height: 44,
                                      child: Image.network(
                                        LmsPalette.resolveUrl(_thumbCtrl.text),
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) => Container(color: p.primary.withValues(alpha: 0.14), child: Icon(Icons.menu_book_rounded, color: p.primary)),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _courseId == null ? 'Create New Course' : 'Edit Course: ${_titleCtrl.text}',
                                        style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 18),
                                      ),
                                      const SizedBox(height: 3),
                                      Wrap(
                                        spacing: 6,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          _StatusChip(_course['subject_name']?.toString() ?? 'Subject', p.primary, p.primary.withValues(alpha: 0.12)),
                                          _StatusChip(_course['class_name']?.toString() ?? 'All Classes', p.text, p.surfaceAlt),
                                          _StatusChip(_pubStatus.toUpperCase(), p.success, p.success.withValues(alpha: 0.14)),
                                          if (_courseId != null) Text('v${_course['current_version_number'] ?? 1}', style: TextStyle(color: p.textMuted, fontSize: 11.5, fontWeight: FontWeight.w600)),
                                        ],
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  if (_courseId != null) ...[
                                    OutlinedButton.icon(
                                      onPressed: () => context.push('${widget.courseRoutePrefix}/$_courseId'),
                                      icon: const Icon(Icons.visibility_outlined, size: 16),
                                      label: const Text('Preview as Student'),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed: () => _runLifecycle('duplicate_course'),
                                      icon: const Icon(Icons.copy_rounded, size: 16),
                                      label: const Text('Duplicate'),
                                    ),
                                    if (widget.onOpenAnalytics != null)
                                      OutlinedButton.icon(
                                        onPressed: () {
                                          Navigator.pop(context);
                                          widget.onOpenAnalytics!();
                                        },
                                        icon: const Icon(Icons.analytics_outlined, size: 16),
                                        label: const Text('Course Analytics'),
                                      ),
                                  ],
                                  OutlinedButton.icon(
                                    onPressed: _handleBackWithGuard,
                                    icon: const Icon(Icons.arrow_back_rounded, size: 16),
                                    label: const Text('Back'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        TabBar(
                          controller: _tabCtrl,
                          isScrollable: true,
                          tabAlignment: TabAlignment.start,
                          labelColor: Colors.white,
                          unselectedLabelColor: p.textMuted,
                          labelPadding: const EdgeInsets.symmetric(horizontal: 14),
                          indicatorSize: TabBarIndicatorSize.tab,
                          dividerColor: Colors.transparent,
                          indicator: BoxDecoration(
                            color: p.primary,
                            borderRadius: BorderRadius.circular(10),
                            boxShadow: [
                              BoxShadow(
                                color: p.primary.withValues(alpha: 0.28),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          tabs: const [
                            Tab(height: 36, child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.info_outline_rounded, size: 16), SizedBox(width: 6), Text('Course Details', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))])),
                            Tab(height: 36, child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.account_tree_outlined, size: 16), SizedBox(width: 6), Text('Curriculum & Lessons', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))])),
                            Tab(height: 36, child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.folder_copy_outlined, size: 16), SizedBox(width: 6), Text('Resources', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))])),
                            Tab(height: 36, child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.assignment_outlined, size: 16), SizedBox(width: 6), Text('Assignments', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))])),
                            Tab(height: 36, child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.groups_outlined, size: 16), SizedBox(width: 6), Text('Enrolments', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))])),
                            Tab(height: 36, child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.emoji_events_outlined, size: 16), SizedBox(width: 6), Text('Completion, XP & Publish', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))])),
                            Tab(height: 36, child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.settings_outlined, size: 16), SizedBox(width: 6), Text('Settings', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))])),
                          ],
                        ),
                      ],
                    ),
                  ),

                  // Main Tab Body
                  Expanded(
                    child: TabBarView(
                      controller: _tabCtrl,
                      children: [
                        _buildCourseDetailsTab(p, isWide),
                        _buildCurriculumBuilderTab(p, isWide),
                        _buildResourcesTab(p),
                        _buildAssignmentsTab(p),
                        _buildEnrolmentsTab(p),
                        _buildCompletionPublishTab(p),
                        _buildSettingsTab(p),
                      ],
                    ),
                  ),

                  // Bottom Footer Bar (Cancel / Save as Draft / Update Course)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    decoration: BoxDecoration(color: p.surface, border: Border(top: BorderSide(color: p.border))),
                    child: Row(
                      children: [
                        OutlinedButton(onPressed: _handleBackWithGuard, child: const Text('Cancel')),
                        const Spacer(),
                        OutlinedButton.icon(
                          onPressed: _saving ? null : () => _saveCourse(asDraft: true),
                          icon: const Icon(Icons.save_outlined, size: 17),
                          label: const Text('Save as Draft'),
                        ),
                        const SizedBox(width: 10),
                        ElevatedButton.icon(
                          onPressed: _saving ? null : () => _saveCourse(asDraft: false, saveVersion: _courseId != null, summary: 'Updated via Studio'),
                          style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12)),
                          icon: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.check_rounded, size: 17),
                          label: Text(_courseId == null ? 'Create Course' : 'Update Course'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    ),
    );
  }

  Widget _buildCourseDetailsTab(LmsPalette p, bool isWide) {
    final subjects = _filterList('subjects');
    final classes = _filterList('classes');
    final sections = _filterList('sections').where((s) => _classId == null || s['class_id']?.toString() == _classId).toList();
    final categories = _filterList('categories');
    final levels = _filterList('levels');
    final languages = _filterList('languages');
    final sessions = _filterList('academic_sessions');
    final instructors = _filterList('instructors');

    final colLeft = Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Course Information', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 15.5)),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _titleCtrl,
                  onChanged: (_) => _markDirty(),
                  decoration: InputDecoration(labelText: 'Course Title *', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _codeCtrl,
                  onChanged: (_) => _markDirty(),
                  decoration: InputDecoration(labelText: 'Code', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                  key: ValueKey('ed_sub_${_subjectId ?? 'none'}'),
                  initialValue: subjects.any((s) => s['id']?.toString() == _subjectId) ? _subjectId : null,
                  isDense: true,
                  isExpanded: true,
                  allowClear: true,
                  decoration: InputDecoration(labelText: 'Subject *', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                  items: subjects.map((s) => DropdownMenuItem(value: s['id']?.toString(), child: Text(s['name']?.toString() ?? '', overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (v) => setState(() { _subjectId = v; _markDirty(); }),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                  key: ValueKey('ed_cls_${_classId ?? 'none'}'),
                  initialValue: classes.any((c) => c['id']?.toString() == _classId) ? _classId : null,
                  isDense: true,
                  isExpanded: true,
                  allowClear: true,
                  decoration: InputDecoration(labelText: 'Class / Grade', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('All Classes')),
                    ...classes.map((c) => DropdownMenuItem(value: c['id']?.toString(), child: Text(c['name']?.toString() ?? '', overflow: TextOverflow.ellipsis))),
                  ],
                  onChanged: (v) => setState(() { _classId = v; _sectionId = null; _markDirty(); }),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppSearchableDropdownFormField<String>.fromMenuItems(
                  key: ValueKey('ed_lvl_$_difficultyLevel'),
                  initialValue: levels.any((l) => l['code']?.toString() == _difficultyLevel) ? _difficultyLevel : null,
                  isDense: true,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: 'Difficulty Level *', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                  items: levels.map((l) => DropdownMenuItem(value: l['code']?.toString(), child: Text(l['label']?.toString() ?? '', overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (v) => setState(() { if (v != null) _difficultyLevel = v; _markDirty(); }),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: AppSearchableDropdownFormField<String>.fromMenuItems(
                  key: ValueKey('ed_cat_$_categoryCode'),
                  initialValue: categories.any((c) => c['code']?.toString() == _categoryCode) ? _categoryCode : null,
                  isDense: true,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: 'Course Category *', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                  items: categories.map((c) => DropdownMenuItem(value: c['code']?.toString(), child: Text(c['label']?.toString() ?? '', overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (v) => setState(() { if (v != null) _categoryCode = v; _markDirty(); }),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppSearchableDropdownFormField<String>.fromMenuItems(
                  key: ValueKey('ed_lang_$_languageCode'),
                  initialValue: languages.any((l) => l['code']?.toString() == _languageCode) ? _languageCode : null,
                  isDense: true,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: 'Language *', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                  items: languages.map((l) => DropdownMenuItem(value: l['code']?.toString(), child: Text(l['label']?.toString() ?? '', overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (v) => setState(() { if (v != null) _languageCode = v; _markDirty(); }),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                  key: ValueKey('ed_sec_${_classId ?? 'all'}_${_sectionId ?? 'none'}'),
                  initialValue: sections.any((s) => s['id']?.toString() == _sectionId) ? _sectionId : null,
                  isDense: true,
                  isExpanded: true,
                  allowClear: true,
                  decoration: InputDecoration(labelText: 'Section', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('All Sections')),
                    ...sections.map((s) => DropdownMenuItem(value: s['id']?.toString(), child: Text(s['name']?.toString() ?? '', overflow: TextOverflow.ellipsis))),
                  ],
                  onChanged: (v) => setState(() { _sectionId = v; _markDirty(); }),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: AppSearchableDropdownFormField<String>.fromMenuItems(
                  key: ValueKey('ed_sess_$_session'),
                  initialValue: sessions.any((s) => s['label']?.toString() == _session) ? _session : null,
                  isDense: true,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: 'Academic Session', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                  items: sessions.map((s) => DropdownMenuItem(value: s['label']?.toString(), child: Text(s['label']?.toString() ?? '', overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (v) => setState(() { if (v != null) _session = v; _markDirty(); }),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                  key: ValueKey('ed_inst_${_instructorId ?? 'none'}'),
                  initialValue: instructors.any((i) => i['id']?.toString() == _instructorId) ? _instructorId : null,
                  isDense: true,
                  isExpanded: true,
                  allowClear: true,
                  decoration: InputDecoration(labelText: 'Primary Instructor', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                  items: instructors.map((i) => DropdownMenuItem(value: i['id']?.toString(), child: Text(i['name']?.toString() ?? '', overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (v) => setState(() { _instructorId = v; _markDirty(); }),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _durCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (_) => _markDirty(),
                  decoration: InputDecoration(labelText: 'Duration (Mins)', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text('Course Description *', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
          const SizedBox(height: 6),
          Builder(builder: (ctx) {
            void applyFmt(String before, String after, String placeholder) {
              final val = _descCtrl.value;
              final sel = val.selection;
              final text = val.text;
              final start = sel.isValid ? sel.start : text.length;
              final end = sel.isValid ? sel.end : text.length;
              final selected = start < end ? text.substring(start, end) : placeholder;
              final inserted = '$before$selected$after';
              _descCtrl.value = TextEditingValue(
                text: text.replaceRange(start, end, inserted),
                selection: TextSelection.collapsed(offset: start + inserted.length),
              );
              _markDirty();
            }
            Widget fmtBtn(Widget child, String tip, VoidCallback onTap) => Tooltip(
              message: tip,
              child: InkWell(
                onTap: onTap,
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  width: 28,
                  height: 26,
                  alignment: Alignment.center,
                  child: child,
                ),
              ),
            );
            return Container(
              decoration: BoxDecoration(
                color: p.surfaceAlt,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    decoration: BoxDecoration(
                      color: p.surface.withValues(alpha: 0.7),
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(11)),
                      border: Border(bottom: BorderSide(color: p.border)),
                    ),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          fmtBtn(Text('B', style: TextStyle(color: p.text, fontWeight: FontWeight.w900, fontSize: 13)), 'Bold', () => applyFmt('**', '**', 'bold text')),
                          fmtBtn(Text('I', style: TextStyle(color: p.text, fontStyle: FontStyle.italic, fontWeight: FontWeight.w700, fontSize: 13)), 'Italic', () => applyFmt('*', '*', 'italic text')),
                          fmtBtn(Text('U', style: TextStyle(color: p.text, decoration: TextDecoration.underline, fontWeight: FontWeight.w700, fontSize: 13)), 'Underline', () => applyFmt('<u>', '</u>', 'underlined')),
                          Container(width: 1, height: 16, margin: const EdgeInsets.symmetric(horizontal: 4), color: p.border),
                          fmtBtn(Icon(Icons.format_list_bulleted_rounded, size: 16, color: p.textMuted), 'Bulleted list', () => applyFmt('\n- ', '', 'list item')),
                          fmtBtn(Icon(Icons.format_list_numbered_rounded, size: 16, color: p.textMuted), 'Numbered list', () => applyFmt('\n1. ', '', 'list item')),
                          Container(width: 1, height: 16, margin: const EdgeInsets.symmetric(horizontal: 4), color: p.border),
                          fmtBtn(Icon(Icons.link_rounded, size: 16, color: p.textMuted), 'Insert link', () => applyFmt('[', '](https://)', 'link text')),
                          fmtBtn(Icon(Icons.image_outlined, size: 16, color: p.textMuted), 'Insert image markdown', () => applyFmt('![', '](https://)', 'image caption')),
                          fmtBtn(Icon(Icons.table_chart_outlined, size: 15.5, color: p.textMuted), 'Insert table', () => applyFmt('\n| Column A | Column B |\n| --- | --- |\n| ', ' | Value |\n', 'Item')),
                        ],
                      ),
                    ),
                  ),
                  TextField(
                    controller: _descCtrl,
                    maxLines: 4,
                    minLines: 4,
                    onChanged: (_) => _markDirty(),
                    style: TextStyle(color: p.text, fontSize: 13, height: 1.4),
                    decoration: InputDecoration(
                      hintText: 'Describe concepts, scope and outcomes...',
                      hintStyle: TextStyle(color: p.textMuted, fontSize: 12.5),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.all(12),
                    ),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Learning Objectives (${_objectives.length})', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
              TextButton.icon(
                onPressed: () {
                  if (_objInputCtrl.text.trim().isNotEmpty) {
                    setState(() {
                      _objectives.add(_objInputCtrl.text.trim());
                      _objInputCtrl.clear();
                    });
                    _markDirty();
                  }
                },
                icon: const Icon(Icons.add_circle_outline, size: 17),
                label: const Text('Add Objective'),
              ),
            ],
          ),
          TextField(
            controller: _objInputCtrl,
            onSubmitted: (v) {
              if (v.trim().isNotEmpty) {
                setState(() {
                  _objectives.add(v.trim());
                  _objInputCtrl.clear();
                });
                _markDirty();
              }
            },
            decoration: InputDecoration(hintText: 'Type an objective and press Enter...', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
          ),
          const SizedBox(height: 8),
          ..._objectives.asMap().entries.map((entry) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.check_circle_outline_rounded, size: 17, color: p.success),
                title: Text(entry.value, style: TextStyle(color: p.text, fontSize: 12.5)),
                trailing: IconButton(
                  icon: Icon(Icons.close_rounded, size: 16, color: p.textMuted),
                  onPressed: () {
                    setState(() => _objectives.removeAt(entry.key));
                    _markDirty();
                  },
                ),
              )),
        ],
      ),
    );

    Widget compactToggleRow(IconData icon, String label, bool value, ValueChanged<bool> onChanged) {
      return InkWell(
        onTap: () => onChanged(!value),
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5.5, horizontal: 2),
          child: Row(
            children: [
              Icon(icon, size: 16, color: value ? p.primary : p.textMuted),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(color: p.text, fontSize: 12.5, fontWeight: FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 38,
                height: 21,
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  color: value ? p.primary : p.border,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: AnimatedAlign(
                  duration: const Duration(milliseconds: 160),
                  alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    width: 16,
                    height: 16,
                    decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    Widget squareDangerBtn(VoidCallback onTap, String tooltip) => Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: p.danger.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: p.danger.withValues(alpha: 0.28)),
          ),
          child: Icon(Icons.delete_outline_rounded, size: 18, color: p.danger),
        ),
      ),
    );

    final colMid = Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Course Thumbnail *', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.border),
              color: p.surfaceAlt,
            ),
            clipBehavior: Clip.antiAlias,
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: _thumbCtrl.text.trim().isEmpty
                  ? Center(child: Icon(Icons.image_outlined, size: 38, color: p.textMuted))
                  : Image.network(
                      LmsPalette.resolveUrl(_thumbCtrl.text),
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Center(child: Icon(Icons.image_outlined, size: 38, color: p.textMuted)),
                    ),
            ),
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 38,
                  child: OutlinedButton.icon(
                    onPressed: () => _pickAndUploadImage(_thumbCtrl),
                    icon: Icon(Icons.upload_rounded, size: 16, color: p.primary),
                    label: Text('Change Image', style: TextStyle(color: p.primary, fontWeight: FontWeight.w700, fontSize: 12.5)),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: p.border),
                      backgroundColor: p.surfaceAlt,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              squareDangerBtn(() {
                setState(() => _thumbCtrl.clear());
                _markDirty();
              }, 'Remove thumbnail'),
            ],
          ),
          const SizedBox(height: 5),
          Text('JPG, PNG (Max 5 MB)', style: TextStyle(color: p.textMuted, fontSize: 11)),
          const SizedBox(height: 14),
          Text('Course Cover (Banner)', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
          const SizedBox(height: 8),
          Container(
            height: 82,
            width: double.infinity,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.border),
              color: p.surfaceAlt,
            ),
            clipBehavior: Clip.antiAlias,
            child: _bannerCtrl.text.trim().isEmpty
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.panorama_outlined, size: 22, color: p.textMuted),
                      const SizedBox(width: 8),
                      Text('Wide cover banner (16:5)', style: TextStyle(color: p.textMuted, fontSize: 11.5, fontWeight: FontWeight.w600)),
                    ],
                  )
                : Image.network(
                    LmsPalette.resolveUrl(_bannerCtrl.text),
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Center(child: Icon(Icons.panorama_outlined, size: 26, color: p.textMuted)),
                  ),
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 38,
                  child: OutlinedButton.icon(
                    onPressed: () => _pickAndUploadImage(_bannerCtrl),
                    icon: Icon(Icons.upload_rounded, size: 16, color: p.primary),
                    label: Text(
                      _bannerCtrl.text.isEmpty ? 'Upload Cover' : 'Change Cover',
                      style: TextStyle(color: p.primary, fontWeight: FontWeight.w700, fontSize: 12.5),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: p.border),
                      backgroundColor: p.surfaceAlt,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
              ),
              if (_bannerCtrl.text.isNotEmpty) ...[
                const SizedBox(width: 8),
                squareDangerBtn(() {
                  setState(() => _bannerCtrl.clear());
                  _markDirty();
                }, 'Remove cover banner'),
              ],
            ],
          ),
          const SizedBox(height: 5),
          Text('JPG, PNG (Max 10 MB)', style: TextStyle(color: p.textMuted, fontSize: 11)),
          Divider(height: 22, color: p.border),
          Text('Course Settings', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 13.5)),
          const SizedBox(height: 6),
          compactToggleRow(Icons.fact_check_outlined, 'Active / Published', _pubStatus == 'published', (v) { setState(() => _pubStatus = v ? 'published' : 'draft'); _markDirty(); }),
          compactToggleRow(Icons.star_outline_rounded, 'Featured Course', _isFeatured, (v) { setState(() => _isFeatured = v); _markDirty(); }),
          compactToggleRow(Icons.forum_outlined, 'Allow Discussions', _allowDiscussions, (v) { setState(() => _allowDiscussions = v); _markDirty(); }),
          compactToggleRow(Icons.help_outline_rounded, 'Allow Q&A', _allowQa, (v) { setState(() => _allowQa = v); _markDirty(); }),
          compactToggleRow(Icons.bookmark_border_rounded, 'Allow Bookmarks', _allowBookmarks, (v) { setState(() => _allowBookmarks = v); _markDirty(); }),
          compactToggleRow(Icons.edit_note_rounded, 'Allow Student Notes', _allowNotes, (v) { setState(() => _allowNotes = v); _markDirty(); }),
          compactToggleRow(Icons.download_outlined, 'Allow Downloads', _allowDownloads, (v) { setState(() => _allowDownloads = v); _markDirty(); }),
        ],
      ),
    );

    final colRight = _buildCurriculumTreeCard(p);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: isWide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 42, child: colLeft),
                const SizedBox(width: 14),
                Expanded(flex: 25, child: colMid),
                const SizedBox(width: 14),
                Expanded(flex: 33, child: colRight),
              ],
            )
          : Column(
              children: [
                colLeft,
                const SizedBox(height: 14),
                colMid,
                const SizedBox(height: 14),
                colRight,
              ],
            ),
    );
  }

  Widget _buildCurriculumTreeCard(LmsPalette p) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Course Curriculum', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 15.5))),
              ElevatedButton.icon(
                onPressed: () => _ensureCourseExistsBeforeChildOp(() async {
                  final ok = await showStudioModuleModal(
                    context,
                    courseId: _courseId!,
                    filters: widget.filters,
                    existingModules: _chapters,
                    onRequestAddLessonAfterCreate: (chapId) async {
                      await showStudioLessonModal(context, courseId: _courseId!, chapterId: chapId, chapterTitle: 'New Module', filters: widget.filters, siblingLessons: const [], subjectId: _subjectId);
                      await _loadWorkspace();
                    },
                  );
                  if (ok == true) await _loadWorkspace();
                }),
                style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('Add Module'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_chapters.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(12)),
              child: Column(
                children: [
                  Icon(Icons.folder_open_outlined, color: p.textMuted, size: 34),
                  const SizedBox(height: 6),
                  Text('No modules added yet', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                  Text('Click + Add Module to structure chapters & lessons.', style: TextStyle(color: p.textMuted, fontSize: 11.5), textAlign: TextAlign.center),
                ],
              ),
            )
          else
            ..._chapters.asMap().entries.map((entry) {
              final cIdx = entry.key;
              final ch = entry.value;
              final chId = ch['id'].toString();
              final lessons = ((ch['lessons'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
              final expanded = _expandedChapters.contains(chId);

              Widget squareActionBtn(IconData icon, Color tint, String tip, VoidCallback onTap) => Tooltip(
                message: tip,
                child: InkWell(
                  onTap: onTap,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: tint.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: tint.withValues(alpha: 0.22)),
                    ),
                    child: Icon(icon, size: 14, color: tint),
                  ),
                ),
              );

              Color lessonAccent(String type) {
                switch (type.toLowerCase()) {
                  case 'quiz':
                    return const Color(0xFF8B5CF6);
                  case 'pdf':
                    return p.danger;
                  case 'audio':
                    return p.success;
                  case 'presentation':
                    return p.warning;
                  case 'interactive':
                    return Theme.of(context).colorScheme.primary;
                  case 'text':
                    return const Color(0xFF0EA5E9);
                  default:
                    return p.primary;
                }
              }

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: p.surfaceAlt,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: expanded ? p.primary.withValues(alpha: 0.35) : p.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    InkWell(
                      onTap: () => setState(() => expanded ? _expandedChapters.remove(chId) : _expandedChapters.add(chId)),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
                        child: Row(
                          children: [
                            Icon(Icons.drag_indicator_rounded, size: 16, color: p.textMuted.withValues(alpha: 0.7)),
                            const SizedBox(width: 6),
                            Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: p.primary.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(Icons.folder_outlined, size: 16.5, color: p.primary),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    ch['title']?.toString() ?? '',
                                    style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 1.5),
                                  Text(
                                    '${lessons.length} ${lessons.length == 1 ? 'Lesson' : 'Lessons'} • ${ch['estimated_duration_minutes'] ?? 0} mins',
                                    style: TextStyle(color: p.textMuted, fontSize: 11.5, fontWeight: FontWeight.w500),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            if (cIdx > 0) ...[
                              squareActionBtn(Icons.arrow_upward_rounded, p.textMuted, 'Move Up', () async {
                                final ids = _chapters.map((x) => x['id'].toString()).toList();
                                final tmp = ids[cIdx - 1];
                                ids[cIdx - 1] = ids[cIdx];
                                ids[cIdx] = tmp;
                                await _api.runCurriculumOp('reorder_chapters', {'chapter_ids': ids});
                                _loadWorkspace();
                              }),
                              const SizedBox(width: 5),
                            ],
                            InkWell(
                              onTap: () => setState(() => expanded ? _expandedChapters.remove(chId) : _expandedChapters.add(chId)),
                              borderRadius: BorderRadius.circular(8),
                              child: SizedBox(
                                width: 28,
                                height: 28,
                                child: Icon(expanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded, size: 19, color: p.textMuted),
                              ),
                            ),
                            const SizedBox(width: 4),
                            squareActionBtn(Icons.edit_outlined, p.primary, 'Edit Module', () async {
                              final ok = await showStudioModuleModal(context, courseId: _courseId!, filters: widget.filters, existingModules: _chapters, existingModule: ch);
                              if (ok == true) _loadWorkspace();
                            }),
                            const SizedBox(width: 5),
                            squareActionBtn(Icons.delete_outline_rounded, p.danger, 'Delete Module', () async {
                              final confirmed = await showDialog<bool>(
                                context: context,
                                builder: (c) => AlertDialog(
                                  title: const Text('Delete Module'),
                                  content: Text('Delete "${ch['title'] ?? 'this module'}" and its lessons? This cannot be undone.'),
                                  actions: [
                                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                                    ElevatedButton(
                                      style: ElevatedButton.styleFrom(backgroundColor: p.danger, foregroundColor: Colors.white),
                                      onPressed: () => Navigator.pop(c, true),
                                      child: const Text('Delete'),
                                    ),
                                  ],
                                ),
                              );
                              if (confirmed != true) return;
                              try {
                                await _api.runCurriculumOp('delete_chapter', {'chapter_id': chId});
                                _loadWorkspace();
                              } catch (e) {
                                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
                              }
                            }),
                          ],
                        ),
                      ),
                    ),
                    if (expanded) ...[
                      Container(
                        color: p.surface,
                        padding: const EdgeInsets.fromLTRB(12, 6, 10, 6),
                        child: Column(
                          children: [
                            ...lessons.asMap().entries.map((lEntry) {
                              final lIdx = lEntry.key;
                              final l = lEntry.value;
                              final lType = (l['lesson_type'] ?? 'text').toString();
                              final accent = lessonAccent(lType);
                              final isQuiz = lType.toLowerCase() == 'quiz';
                              final isPub = l['is_published'] != false;
                              return InkWell(
                                onTap: () => setState(() {
                                  _selectedNode = l;
                                  _selectedNodeType = 'lesson';
                                }),
                                borderRadius: BorderRadius.circular(10),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 12,
                                        height: 22,
                                        alignment: Alignment.centerLeft,
                                        child: Container(
                                          width: 10,
                                          height: 1.5,
                                          color: p.border,
                                        ),
                                      ),
                                      Container(
                                        width: 28,
                                        height: 28,
                                        decoration: BoxDecoration(
                                          color: accent.withValues(alpha: 0.12),
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(color: accent.withValues(alpha: 0.25)),
                                        ),
                                        child: Icon(_lessonIcon(lType), size: 15, color: accent),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              l['title']?.toString() ?? '',
                                              style: TextStyle(color: p.text, fontWeight: FontWeight.w600, fontSize: 12.5),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            Text(
                                              '${lType.isEmpty ? 'Lesson' : '${lType[0].toUpperCase()}${lType.substring(1)}'} • ${l['duration_minutes'] ?? 10} mins • +${l['xp_reward'] ?? 50} XP',
                                              style: TextStyle(color: p.textMuted, fontSize: 11),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Icon(
                                        isPub ? Icons.check_circle_outline_rounded : Icons.schedule_rounded,
                                        size: 16,
                                        color: isQuiz ? const Color(0xFF8B5CF6) : (isPub ? p.success : p.warning),
                                      ),
                                      const SizedBox(width: 8),
                                      squareActionBtn(Icons.edit_outlined, p.primary, 'Edit Lesson ${lIdx + 1}', () async {
                                        final ok = await showStudioLessonModal(
                                          context,
                                          courseId: _courseId!,
                                          chapterId: chId,
                                          chapterTitle: ch['title'].toString(),
                                          filters: widget.filters,
                                          siblingLessons: lessons,
                                          subjectId: _subjectId,
                                          existingLesson: l,
                                        );
                                        if (ok == true) _loadWorkspace();
                                      }),
                                      const SizedBox(width: 5),
                                      squareActionBtn(Icons.delete_outline_rounded, p.danger, 'Delete Lesson', () async {
                                        final confirmed = await showDialog<bool>(
                                          context: context,
                                          builder: (c) => AlertDialog(
                                            title: const Text('Delete Lesson'),
                                            content: Text('Delete "${l['title'] ?? 'this lesson'}"? This cannot be undone.'),
                                            actions: [
                                              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                                              ElevatedButton(
                                                style: ElevatedButton.styleFrom(backgroundColor: p.danger, foregroundColor: Colors.white),
                                                onPressed: () => Navigator.pop(c, true),
                                                child: const Text('Delete'),
                                              ),
                                            ],
                                          ),
                                        );
                                        if (confirmed != true) return;
                                        try {
                                          await _api.deleteLesson(l['id'].toString());
                                          _loadWorkspace();
                                        } catch (e) {
                                          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
                                        }
                                      }),
                                    ],
                                  ),
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
                        child: Wrap(
                          spacing: 6,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () async {
                                final ok = await showStudioLessonModal(
                                  context,
                                  courseId: _courseId!,
                                  chapterId: chId,
                                  chapterTitle: ch['title'].toString(),
                                  filters: widget.filters,
                                  siblingLessons: lessons,
                                  subjectId: _subjectId,
                                );
                                if (ok == true) _loadWorkspace();
                              },
                              icon: const Icon(Icons.add_rounded, size: 15),
                              label: const Text('Add Lesson'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () async {
                                final ok = await showImportExistingLessonsDialog(context, courseId: _courseId!, chapterId: chId);
                                if (ok == true) _loadWorkspace();
                              },
                              icon: const Icon(Icons.layers_outlined, size: 15),
                              label: const Text('From Library'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildCurriculumBuilderTab(LmsPalette p, bool isWide) {
    final leftLib = Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Curriculum Tools', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14)),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () => _ensureCourseExistsBeforeChildOp(() async {
                final ok = await showStudioModuleModal(context, courseId: _courseId!, filters: widget.filters, existingModules: _chapters);
                if (ok == true) _loadWorkspace();
              }),
              style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
              icon: const Icon(Icons.create_new_folder_outlined, size: 17),
              label: const Text('Add Module'),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _ensureCourseExistsBeforeChildOp(() async {
                final ok = await showImportCourseCurriculumDialog(context, targetCourseId: _courseId!);
                if (ok == true) _loadWorkspace();
              }),
              icon: const Icon(Icons.download_for_offline_outlined, size: 17),
              label: const Text('Import From Course'),
            ),
          ),
          const Divider(height: 20),
          Text('Modules (${_chapters.length})', style: TextStyle(color: p.textMuted, fontWeight: FontWeight.w700, fontSize: 12)),
          const SizedBox(height: 6),
          ..._chapters.map((ch) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.folder_outlined, color: p.primary, size: 18),
                title: Text(ch['title'].toString(), style: TextStyle(color: p.text, fontSize: 12.5, fontWeight: FontWeight.w600), maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => setState(() {
                  _selectedNode = ch;
                  _selectedNodeType = 'module';
                  _expandedChapters.add(ch['id'].toString());
                }),
              )),
        ],
      ),
    );

    final rightInspector = Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
      child: _selectedNode == null
          ? Column(
              children: [
                Icon(Icons.touch_app_outlined, color: p.textMuted, size: 36),
                const SizedBox(height: 8),
                Text('Properties Inspector', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                Text('Select any module or lesson to inspect details, prerequisites, XP & status.', style: TextStyle(color: p.textMuted, fontSize: 12), textAlign: TextAlign.center),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${_selectedNodeType.toUpperCase()} PROPERTIES', style: TextStyle(color: p.primary, fontWeight: FontWeight.w800, fontSize: 11.5)),
                const SizedBox(height: 8),
                Text(_selectedNode!['title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 15)),
                const SizedBox(height: 8),
                _PropRow('Duration', '${_selectedNode!['duration_minutes'] ?? _selectedNode!['estimated_duration_minutes'] ?? 0} mins', p),
                _PropRow('XP Reward', '+${_selectedNode!['xp_reward'] ?? 50} XP', p),
                _PropRow('Published', _selectedNode!['is_published'] != false ? 'Yes' : 'Draft', p),
                if (_selectedNodeType == 'lesson')
                  _PropRow('Type', (_selectedNode!['lesson_type'] ?? 'text').toString().toUpperCase(), p),
                const SizedBox(height: 12),
                if (_selectedNodeType == 'lesson')
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () async {
                        await _api.runCurriculumOp('duplicate_lesson', {'topic_id': _selectedNode!['id']});
                        _loadWorkspace();
                      },
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('Duplicate Lesson'),
                    ),
                  )
                else
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () async {
                        await _api.runCurriculumOp('duplicate_chapter', {'chapter_id': _selectedNode!['id']});
                        _loadWorkspace();
                      },
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('Duplicate Module'),
                    ),
                  ),
              ],
            ),
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: isWide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 240, child: leftLib),
                const SizedBox(width: 14),
                Expanded(child: _buildCurriculumTreeCard(p)),
                const SizedBox(width: 14),
                SizedBox(width: 260, child: rightInspector),
              ],
            )
          : Column(
              children: [
                leftLib,
                const SizedBox(height: 14),
                _buildCurriculumTreeCard(p),
                const SizedBox(height: 14),
                rightInspector,
              ],
            ),
    );
  }

  Widget _buildResourcesTab(LmsPalette p) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text('Course Resources (${_resources.length})', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16))),
                ElevatedButton.icon(
                  onPressed: () => _ensureCourseExistsBeforeChildOp(() async {
                    final picked = await FilePicker.platform.pickFiles(withData: true);
                    if (picked == null || picked.files.single.bytes == null) return;
                    final f = picked.files.single;
                    final url = await _api.uploadLmsFile(f.bytes!, f.name);
                    if (url != null) {
                      final ext = f.name.split('.').last.toLowerCase();
                      await _api.addResource(_courseId!, {
                        'title': f.name,
                        'resource_type': ext == 'pdf' ? 'pdf' : (['png', 'jpg', 'jpeg'].contains(ext) ? 'image' : 'document'),
                        'file_url': url,
                        'file_name': f.name,
                        'file_size_bytes': f.bytes!.length,
                      });
                      _loadWorkspace();
                    }
                  }),
                  style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
                  icon: const Icon(Icons.upload_file_rounded, size: 17),
                  label: const Text('Upload & Attach Resource'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_resources.isEmpty)
              Padding(padding: const EdgeInsets.all(24), child: Center(child: Text('No resources attached yet.', style: TextStyle(color: p.textMuted))))
            else
              ..._resources.map((r) => ListTile(
                    leading: Icon(Icons.description_outlined, color: p.primary),
                    title: Text(r['title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                    subtitle: Text('${r['resource_type'].toString().toUpperCase()} • ${r['file_name']}'),
                    trailing: Wrap(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.download_rounded),
                          onPressed: () => _api.downloadResourceFile(LmsPalette.resolveUrl(r['file_url']?.toString()), r['file_name']?.toString() ?? 'resource.pdf'),
                        ),
                        IconButton(
                          icon: Icon(Icons.delete_outline_rounded, color: p.danger),
                          onPressed: () async {
                            await _api.runContentLibraryOp('delete_resource', payload: {'resource_id': r['id']});
                            _loadWorkspace();
                          },
                        ),
                      ],
                    ),
                  )),
          ],
        ),
      ),
    );
  }

  Widget _buildAssignmentsTab(LmsPalette p) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text('Course Assignments (${_assignments.length})', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16))),
                ElevatedButton.icon(
                  onPressed: () => _ensureCourseExistsBeforeChildOp(() async {
                    final titleC = TextEditingController(text: '${_titleCtrl.text} Practice Assignment');
                    final xpC = TextEditingController(text: '60');
                    await showDialog(
                      context: context,
                      builder: (c) => AlertDialog(
                        title: const Text('Assign Course to Class'),
                        content: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextField(controller: titleC, decoration: const InputDecoration(labelText: 'Title')),
                            const SizedBox(height: 8),
                            TextField(controller: xpC, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'XP Reward')),
                          ],
                        ),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
                          ElevatedButton(
                            onPressed: () async {
                              await _api.createAssignment({'title': titleC.text, 'course_id': _courseId, 'class_id': _classId, 'section_id': _sectionId, 'xp_reward': int.tryParse(xpC.text) ?? 60});
                              if (c.mounted) Navigator.pop(c);
                              _loadWorkspace();
                            },
                            child: const Text('Assign'),
                          ),
                        ],
                      ),
                    );
                  }),
                  style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
                  icon: const Icon(Icons.assignment_add, size: 17),
                  label: const Text('Create Assignment'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_assignments.isEmpty)
              Padding(padding: const EdgeInsets.all(24), child: Center(child: Text('No class assignments linked to this course yet.', style: TextStyle(color: p.textMuted))))
            else
              ..._assignments.map((a) => ListTile(
                    title: Text(a['title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                    subtitle: Text('Class: ${a['class_name'] ?? 'All'} ${a['section_name'] ?? ''} • Completed: ${a['completed_count'] ?? 0}/${a['total_assigned'] ?? 0}'),
                    trailing: IconButton(
                      icon: Icon(Icons.delete_outline, color: p.danger),
                      onPressed: () async {
                        await _api.deleteAssignment(a['id'].toString());
                        _loadWorkspace();
                      },
                    ),
                  )),
          ],
        ),
      ),
    );
  }

  Widget _buildEnrolmentsTab(LmsPalette p) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Course Enrolments (${_enrolments.length})', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16)),
                ElevatedButton.icon(
                  onPressed: () => _ensureCourseExistsBeforeChildOp(() async {
                    final res = await _api.runEnrolmentsOp('enroll_class_section', payload: {'course_id': _courseId, 'class_id': _classId, 'section_id': _sectionId});
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Enrolled ${res['enrolled_count'] ?? 0} students')));
                    _loadWorkspace();
                  }),
                  style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
                  icon: const Icon(Icons.group_add_rounded, size: 17),
                  label: const Text('Enrol Eligible Class / Section'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_enrolments.isEmpty)
              Padding(padding: const EdgeInsets.all(24), child: Center(child: Text('No learners enrolled yet.', style: TextStyle(color: p.textMuted))))
            else
              ..._enrolments.map((en) => ListTile(
                    leading: CircleAvatar(backgroundColor: p.primary.withValues(alpha: 0.14), child: Text((en['student_name']?.toString() ?? 'S')[0], style: TextStyle(color: p.primary, fontWeight: FontWeight.w800))),
                    title: Text('${en['student_name']} (${en['class_name']} ${en['section_name']})', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13.5)),
                    subtitle: Text('Progress: ${en['completion_pct'] ?? 0}% • Status: ${en['status'].toString().toUpperCase()}', style: TextStyle(color: p.textMuted, fontSize: 12)),
                    trailing: Wrap(
                      spacing: 4,
                      children: [
                        TextButton(
                          onPressed: () async {
                            final nextStatus = en['status'] == 'suspended' ? 'active' : 'suspended';
                            await _api.runEnrolmentsOp('update_status', payload: {'enrolment_id': en['id'], 'status': nextStatus});
                            _loadWorkspace();
                          },
                          child: Text(en['status'] == 'suspended' ? 'Reinstate' : 'Suspend'),
                        ),
                        IconButton(
                          icon: Icon(Icons.person_remove_outlined, color: p.danger, size: 18),
                          onPressed: () async {
                            await _api.runEnrolmentsOp('remove_enrolment', payload: {'enrolment_id': en['id']});
                            _loadWorkspace();
                          },
                        ),
                      ],
                    ),
                  )),
          ],
        ),
      ),
    );
  }

  Widget _buildCompletionPublishTab(LmsPalette p) {
    final canPublish = _checklist['can_publish'] == true;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Completion Criteria & XP Integration', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 15.5)),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _xpCtrl, keyboardType: TextInputType.number, onChanged: (_) => _markDirty(), decoration: InputDecoration(labelText: 'Course Completion XP', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))))),
                    const SizedBox(width: 12),
                    Expanded(child: TextField(controller: _minPctCtrl, keyboardType: TextInputType.number, onChanged: (_) => _markDirty(), decoration: InputDecoration(labelText: 'Minimum Completion %', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))))),
                  ],
                ),
                const SizedBox(height: 8),
                SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, value: _requireQuizzes, onChanged: (v) { setState(() => _requireQuizzes = v); _markDirty(); }, title: const Text('Require linked Quiz passes for completion')),
                SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, value: _seqUnlock, onChanged: (v) { setState(() => _seqUnlock = v); _markDirty(); }, title: const Text('Enforce sequential lesson unlock')),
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
                Text('Publication Readiness Checklist & Approval Workflow', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 15.5)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    _CheckPill('Course Title', _checklist['has_title'] == true, p),
                    _CheckPill('Description', _checklist['has_description'] == true, p),
                    _CheckPill('Subject Mapped', _checklist['has_subject'] == true, p),
                    _CheckPill('Thumbnail Cover', _checklist['has_thumbnail'] == true, p),
                    _CheckPill('Learning Objectives', _checklist['has_objectives'] == true, p),
                    _CheckPill('Modules Created', _checklist['has_modules'] == true, p),
                    _CheckPill('Lessons Created', _checklist['has_lessons'] == true, p),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(onPressed: _courseId == null ? null : () => _runLifecycle('submit_review'), icon: const Icon(Icons.rate_review_outlined, size: 17), label: const Text('Submit for Review')),
                    OutlinedButton.icon(onPressed: _courseId == null ? null : () => _runLifecycle('approve_course'), icon: const Icon(Icons.verified_outlined, size: 17), label: const Text('Approve')),
                    OutlinedButton.icon(onPressed: _courseId == null ? null : () => _runLifecycle('request_changes', payload: {'notes': 'Please refine lesson objectives'}), icon: const Icon(Icons.feedback_outlined, size: 17), label: const Text('Request Changes')),
                    ElevatedButton.icon(
                      onPressed: _courseId == null || !canPublish ? null : () => _runLifecycle('publish_course'),
                      style: ElevatedButton.styleFrom(backgroundColor: p.success, foregroundColor: Colors.white),
                      icon: const Icon(Icons.publish_rounded, size: 17),
                      label: const Text('Publish Now'),
                    ),
                    OutlinedButton.icon(onPressed: _courseId == null ? null : () => _runLifecycle('unpublish_course'), icon: const Icon(Icons.unpublished_outlined, size: 17), label: const Text('Unpublish')),
                    OutlinedButton.icon(onPressed: _courseId == null ? null : () => _runLifecycle('archive_course'), icon: const Icon(Icons.archive_outlined, size: 17), label: const Text('Archive')),
                  ],
                ),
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
                Row(
                  children: [
                    Expanded(child: Text('Version History (${_versions.length})', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 15.5))),
                    OutlinedButton.icon(
                      onPressed: _courseId == null ? null : () => _saveCourse(asDraft: null, saveVersion: true, summary: 'Manual snapshot'),
                      icon: const Icon(Icons.history_edu_rounded, size: 17),
                      label: const Text('Save Version Snapshot'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_versions.isEmpty)
                  Text('No saved version snapshots yet — click Publish or Save Version Snapshot.', style: TextStyle(color: p.textMuted, fontSize: 12.5))
                else
                  ..._versions.map((v) => ListTile(
                        dense: true,
                        leading: CircleAvatar(radius: 14, backgroundColor: p.primary.withValues(alpha: 0.14), child: Text('v${v['version_number']}', style: TextStyle(color: p.primary, fontSize: 11, fontWeight: FontWeight.w800))),
                        title: Text(v['change_summary']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
                        subtitle: Text('By ${v['created_by_name']} • ${(v['publication_status'] ?? 'draft').toString().toUpperCase()}', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                        trailing: TextButton(
                          onPressed: () => _runLifecycle('restore_version', payload: {'version_id': v['id']}),
                          child: const Text('Restore'),
                        ),
                      )),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSettingsTab(LmsPalette p) {
    final visList = _filterList('visibilities');
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Access, Visibility & Feature Controls', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 15.5)),
            const SizedBox(height: 12),
            AppSearchableDropdownFormField<String>.fromMenuItems(
              key: ValueKey('ed_vis_$_visibility'),
              initialValue: visList.any((v) => v['code']?.toString() == _visibility) ? _visibility : null,
              isDense: true,
              decoration: InputDecoration(labelText: 'Course Visibility Scope', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
              items: visList.map((v) => DropdownMenuItem(value: v['code']?.toString(), child: Text(v['label']?.toString() ?? ''))).toList(),
              onChanged: (v) { setState(() { if (v != null) _visibility = v; _markDirty(); }); },
            ),
            const SizedBox(height: 10),
            TextField(controller: _tagsCtrl, onChanged: (_) => _markDirty(), decoration: InputDecoration(labelText: 'Tags & Keywords (comma separated)', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)))),
            const SizedBox(height: 10),
            TextField(controller: _prereqCtrl, onChanged: (_) => _markDirty(), decoration: InputDecoration(labelText: 'Prerequisites (comma separated)', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)))),
            const SizedBox(height: 10),
            SwitchListTile(contentPadding: EdgeInsets.zero, value: _enableCerts, onChanged: (v) { setState(() => _enableCerts = v); _markDirty(); }, title: const Text('Enable Completion Certificate')),
            SwitchListTile(contentPadding: EdgeInsets.zero, value: _enableFeedback, onChanged: (v) { setState(() => _enableFeedback = v); _markDirty(); }, title: const Text('Enable Course Feedback & Surveys')),
            SwitchListTile(contentPadding: EdgeInsets.zero, value: _enableRatings, onChanged: (v) { setState(() => _enableRatings = v); _markDirty(); }, title: const Text('Enable Student Star Ratings')),
          ],
        ),
      ),
    );
  }

  IconData _lessonIcon(String? type) {
    switch ((type ?? '').toLowerCase()) {
      case 'video': return Icons.play_circle_outline_rounded;
      case 'pdf': return Icons.picture_as_pdf_outlined;
      case 'audio': return Icons.headphones_outlined;
      case 'presentation': return Icons.slideshow_outlined;
      case 'interactive': return Icons.touch_app_outlined;
      case 'quiz': return Icons.quiz_outlined;
      default: return Icons.article_outlined;
    }
  }
}

class _StatusChip extends StatelessWidget {
  final String label;
  final Color fg;
  final Color bg;
  const _StatusChip(this.label, this.fg, this.bg);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 11)),
    );
  }
}

class _PropRow extends StatelessWidget {
  final String k;
  final String v;
  final LmsPalette p;
  const _PropRow(this.k, this.v, this.p);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: TextStyle(color: p.textMuted, fontSize: 12)),
          Text(v, style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12)),
        ],
      ),
    );
  }
}

class _CheckPill extends StatelessWidget {
  final String label;
  final bool ok;
  final LmsPalette p;
  const _CheckPill(this.label, this.ok, this.p);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: (ok ? p.success : p.warning).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: (ok ? p.success : p.warning).withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(ok ? Icons.check_circle_rounded : Icons.error_outline_rounded, size: 15, color: ok ? p.success : p.warning),
          const SizedBox(width: 5),
          Text(label, style: TextStyle(color: ok ? p.success : p.warning, fontWeight: FontWeight.w700, fontSize: 12)),
        ],
      ),
    );
  }
}
