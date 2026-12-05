import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import '../services/lms_api_service.dart';
import '../widgets/lms_palette.dart';
import 'lms_course_editor_screen.dart';
import 'lms_module_lesson_modals.dart';

/// Main Content Management -> Courses Catalog View matching Screenshot 1:
/// Scope Pills + "+ Create Course v" CTA + Left Filters Sidebar + Search/Sort/Grid-List
/// + Bulk Selection Actions + Rich Course Rows + Server-side Pagination.
class StudioCoursesCatalogView extends StatefulWidget {
  final Map<String, dynamic> filters;
  final String courseRoutePrefix;
  final String initialScope;
  final VoidCallback onDataChanged;
  final ValueChanged<String> onOpenAnalyticsForCourse;

  const StudioCoursesCatalogView({
    super.key,
    required this.filters,
    required this.courseRoutePrefix,
    this.initialScope = 'all',
    required this.onDataChanged,
    required this.onOpenAnalyticsForCourse,
  });

  @override
  State<StudioCoursesCatalogView> createState() => _StudioCoursesCatalogViewState();
}

class _StudioCoursesCatalogViewState extends State<StudioCoursesCatalogView> {
  final LmsApiService _api = LmsApiService.instance;
  final _searchCtrl = TextEditingController();

  String _scope = 'all';
  String? _session;
  String? _classId;
  String? _sectionId;
  String? _subjectId;
  String? _category;
  String? _difficulty;
  String? _status;
  String _sort = 'recently_added';
  bool _isGrid = false;
  int _page = 1;
  final int _pageSize = 8;

  bool _loading = true;
  List<Map<String, dynamic>> _items = [];
  int _totalCount = 0;
  int _totalPages = 1;
  Map<String, dynamic> _scopeCounts = {};
  final Set<String> _selectedIds = {};

  @override
  void initState() {
    super.initState();
    _scope = widget.initialScope;
    _fetchCourses();
  }

  @override
  void didUpdateWidget(covariant StudioCoursesCatalogView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialScope != widget.initialScope) {
      _scope = widget.initialScope;
      _page = 1;
      _fetchCourses();
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _listFrom(String key) =>
      (widget.filters[key] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

  Future<void> _fetchCourses() async {
    setState(() => _loading = true);
    try {
      final res = await _api.listStudioCourses(
        scope: _scope,
        search: _searchCtrl.text.trim(),
        academicSession: _session,
        classId: _classId,
        sectionId: _sectionId,
        subjectId: _subjectId,
        categoryCode: _category,
        difficultyLevel: _difficulty,
        status: _status,
        sort: _sort,
        page: _page,
        pageSize: _pageSize,
      );
      if (!mounted) return;
      setState(() {
        _items = ((res['items'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _totalCount = (res['total_count'] as num?)?.toInt() ?? 0;
        _totalPages = (res['total_pages'] as num?)?.toInt() ?? 1;
        _scopeCounts = Map<String, dynamic>.from(res['scope_counts'] as Map? ?? {});
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  void _resetFilters() {
    _searchCtrl.clear();
    setState(() {
      _session = null;
      _classId = null;
      _sectionId = null;
      _subjectId = null;
      _category = null;
      _difficulty = null;
      _status = null;
      _scope = 'all';
      _page = 1;
    });
    _fetchCourses();
  }

  Future<void> _openCourseEditor({String? courseId}) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => LmsCourseEditorScreen(
          courseId: courseId,
          filters: widget.filters,
          courseRoutePrefix: widget.courseRoutePrefix,
          onOpenAnalytics: courseId != null ? () => widget.onOpenAnalyticsForCourse(courseId) : null,
        ),
      ),
    );
    if (changed == true || mounted) {
      _fetchCourses();
      widget.onDataChanged();
    }
  }

  Future<void> _handleLifecycle(Map<String, dynamic> course, String action) async {
    final cid = course['id'].toString();
    try {
      await _api.runCourseLifecycle(cid, action);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Updated "${course['title']}" ($action)')));
      _fetchCourses();
      widget.onDataChanged();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  Future<void> _confirmDeleteCourse(Map<String, dynamic> course) async {
    final p = LmsPalette.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: p.surface,
        title: const Text('Confirm Delete Course'),
        content: Text('Delete "${course['title']}"? Enrolled learner history is safely preserved.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(c, true),
            style: ElevatedButton.styleFrom(backgroundColor: p.danger, foregroundColor: Colors.white),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _api.deleteCourse(course['id'].toString());
      _fetchCourses();
      widget.onDataChanged();
    }
  }

  Future<void> _runBulk(String bulkOp) async {
    if (_selectedIds.isEmpty) return;
    await _api.bulkStudioCourses({'course_ids': _selectedIds.toList(), 'bulk_op': bulkOp});
    if (!mounted) return;
    setState(() => _selectedIds.clear());
    _fetchCourses();
    widget.onDataChanged();
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final isWide = MediaQuery.of(context).size.width >= 960;
    final sessions = _listFrom('academic_sessions');
    final classes = _listFrom('classes');
    final sections = _listFrom('sections').where((s) => _classId == null || s['class_id']?.toString() == _classId).toList();
    final subjects = _listFrom('subjects');
    final categories = _listFrom('categories');
    final levels = _listFrom('levels');
    final statuses = _listFrom('publication_statuses');
    final sortOptions = _listFrom('sort_options');

    final scopeStrip = SizedBox(
      width: double.infinity,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ('all', 'All Courses (${_scopeCounts['all'] ?? _totalCount})'),
              ('my', 'My Courses (${_scopeCounts['my'] ?? 0})'),
              ('published', 'Published (${_scopeCounts['published'] ?? 0})'),
              ('draft', 'Drafts (${_scopeCounts['draft'] ?? 0})'),
              ('under_review', 'Under Review (${_scopeCounts['under_review'] ?? 0})'),
              ('archived', 'Archived (${_scopeCounts['archived'] ?? 0})'),
            ].map((t) {
              final active = _scope == t.$1;
              return ChoiceChip(
                label: Text(t.$2),
                selected: active,
                selectedColor: p.primary,
                backgroundColor: p.surface,
                side: BorderSide(color: active ? p.primary : p.border),
                labelStyle: TextStyle(color: active ? Colors.white : p.text, fontWeight: FontWeight.w700, fontSize: 12.5),
                showCheckmark: false,
                onSelected: (_) {
                  setState(() {
                    _scope = t.$1;
                    _page = 1;
                  });
                  _fetchCourses();
                },
              );
            }).toList(),
          ),
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'create_course') {
                _openCourseEditor();
              } else if (v == 'quick_lesson' && _items.isNotEmpty) {
                final ws = await _api.getStudioCourseWorkspace(_items.first['id'].toString());
                final chs = ((ws['chapters'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
                if (!mounted) return;
                if (chs.isNotEmpty) {
                  await showStudioLessonModal(
                    context,
                    courseId: _items.first['id'].toString(),
                    chapterId: chs.first['id'].toString(),
                    chapterTitle: chs.first['title'].toString(),
                    filters: widget.filters,
                    siblingLessons: const [],
                    subjectId: _items.first['subject_id']?.toString(),
                  );
                  if (mounted) _fetchCourses();
                } else {
                  _openCourseEditor(courseId: _items.first['id'].toString());
                }
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(color: p.primary, borderRadius: BorderRadius.circular(11)),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add_rounded, color: Colors.white, size: 18),
                  SizedBox(width: 6),
                  Text('Create Course', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
                  SizedBox(width: 4),
                  Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 18),
                ],
              ),
            ),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'create_course', child: Text('Create New Course')),
              PopupMenuItem(value: 'quick_lesson', child: Text('Add Lesson to Latest Course')),
            ],
          ),
        ],
      ),
    );

    final filterSidebar = Material(
      color: p.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: p.border)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
          Row(
            children: [
              Expanded(child: Text('Filters', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14.5))),
              TextButton(onPressed: _resetFilters, child: const Text('Reset All')),
            ],
          ),
          const SizedBox(height: 6),
          _FilterDropdown(
            label: 'Academic Session',
            value: sessions.any((s) => s['label']?.toString() == _session) ? _session : null,
            items: sessions.map((s) => (s['label'].toString(), s['label'].toString())).toList(),
            onChanged: (v) { setState(() { _session = v; _page = 1; }); _fetchCourses(); },
          ),
          _FilterDropdown(
            label: 'Class / Grade',
            value: classes.any((c) => c['id']?.toString() == _classId) ? _classId : null,
            items: classes.map((c) => (c['id'].toString(), c['name'].toString())).toList(),
            onChanged: (v) { setState(() { _classId = v; _sectionId = null; _page = 1; }); _fetchCourses(); },
          ),
          _FilterDropdown(
            label: 'Section',
            value: sections.any((s) => s['id']?.toString() == _sectionId) ? _sectionId : null,
            items: sections.map((s) => (s['id'].toString(), s['name'].toString())).toList(),
            onChanged: (v) { setState(() { _sectionId = v; _page = 1; }); _fetchCourses(); },
          ),
          _FilterDropdown(
            label: 'Subject',
            value: subjects.any((s) => s['id']?.toString() == _subjectId) ? _subjectId : null,
            items: subjects.map((s) => (s['id'].toString(), s['name'].toString())).toList(),
            onChanged: (v) { setState(() { _subjectId = v; _page = 1; }); _fetchCourses(); },
          ),
          _FilterDropdown(
            label: 'Category',
            value: categories.any((c) => c['code']?.toString() == _category) ? _category : null,
            items: categories.map((c) => (c['code'].toString(), c['label'].toString())).toList(),
            onChanged: (v) { setState(() { _category = v; _page = 1; }); _fetchCourses(); },
          ),
          const Divider(height: 18),
          Text('Difficulty Level', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
          ...levels.map((lvl) {
            final code = lvl['code'].toString();
            return CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _difficulty == code,
              onChanged: (v) {
                setState(() {
                  _difficulty = v == true ? code : null;
                  _page = 1;
                });
                _fetchCourses();
              },
              title: Text(lvl['label'].toString(), style: TextStyle(color: p.text, fontSize: 12.5)),
            );
          }),
          const Divider(height: 14),
          Text('Status', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
          ...statuses.take(5).map((st) {
            final code = st['code'].toString();
            return CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _status == code,
              onChanged: (v) {
                setState(() {
                  _status = v == true ? code : null;
                  _page = 1;
                });
                _fetchCourses();
              },
              title: Text(st['label'].toString(), style: TextStyle(color: p.text, fontSize: 12.5)),
            );
          }),
        ],
      ),
      ),
    );

    final mainCatalog = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Search + Sort + Grid/List Controls
        SizedBox(
          width: double.infinity,
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440, minWidth: 220),
                child: TextField(
                  controller: _searchCtrl,
                  onSubmitted: (_) { _page = 1; _fetchCourses(); },
                  onChanged: (v) {
                    if (v.isEmpty) { _page = 1; _fetchCourses(); }
                  },
                  decoration: InputDecoration(
                    hintText: 'Search courses by title, subject or tag...',
                    isDense: true,
                    prefixIcon: const Icon(Icons.search_rounded, size: 19),
                    suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward_rounded, size: 17), onPressed: () { _page = 1; _fetchCourses(); }),
                    filled: true,
                    fillColor: p.surface,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
                  ),
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 225,
                    child: AppSearchableDropdown<String>(
                      value: sortOptions.any((o) => o['code'] == _sort) ? _sort : 'recently_added',
                      items: sortOptions.map((o) => o['code'].toString()).toList(),
                      itemLabel: (code) {
                        final found = sortOptions.cast<Map>().firstWhere(
                              (o) => o['code'].toString() == code,
                              orElse: () => {'label': code},
                            );
                        return 'Sort by: ${found['label']}';
                      },
                      compact: true,
                      isDense: true,
                      onChanged: (v) {
                        if (v != null) {
                          setState(() { _sort = v; _page = 1; });
                          _fetchCourses();
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: Icon(_isGrid ? Icons.view_list_rounded : Icons.grid_view_rounded, color: p.primary),
                    tooltip: _isGrid ? 'List View' : 'Grid View',
                    onPressed: () => setState(() => _isGrid = !_isGrid),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_selectedIds.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(color: p.primary.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(10), border: Border.all(color: p.primary.withValues(alpha: 0.35))),
            child: Wrap(
              spacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('${_selectedIds.length} selected', style: TextStyle(color: p.primary, fontWeight: FontWeight.w800)),
                ElevatedButton(onPressed: () => _runBulk('publish'), child: const Text('Bulk Publish')),
                OutlinedButton(onPressed: () => _runBulk('archive'), child: const Text('Bulk Archive')),
                OutlinedButton(onPressed: () => _runBulk('restore'), child: const Text('Bulk Restore')),
                TextButton(onPressed: () => setState(() => _selectedIds.clear()), child: const Text('Clear')),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (_loading)
          const Padding(padding: EdgeInsets.all(36), child: Center(child: CircularProgressIndicator()))
        else if (_items.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(32),
            decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
            child: Column(
              children: [
                Icon(Icons.menu_book_outlined, size: 42, color: p.textMuted),
                const SizedBox(height: 8),
                Text('No courses found for active filters', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                ElevatedButton.icon(onPressed: () => _openCourseEditor(), icon: const Icon(Icons.add_rounded), label: const Text('Create First Course')),
              ],
            ),
          )
        else if (_isGrid)
          LayoutBuilder(
            builder: (ctx, c) {
              final cols = c.maxWidth >= 980 ? 3 : (c.maxWidth >= 600 ? 2 : 1);
              final cardW = (c.maxWidth - (12 * (cols - 1))) / cols;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: _items.map((cr) => SizedBox(width: cardW, child: _buildCourseGridCard(cr, p))).toList(),
              );
            },
          )
        else
          Column(
            children: _items.map((cr) => _buildCourseRowCard(cr, p)).toList(),
          ),
        const SizedBox(height: 14),
        // Pagination Footer matching Screenshot 1
        SizedBox(
          width: double.infinity,
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Showing ${_items.isEmpty ? 0 : ((_page - 1) * _pageSize + 1)}–${((_page - 1) * _pageSize + _items.length)} of $_totalCount courses', style: TextStyle(color: p.textMuted, fontSize: 12.5)),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(icon: const Icon(Icons.chevron_left_rounded), onPressed: _page > 1 ? () { setState(() => _page--); _fetchCourses(); } : null),
                  Text('Page $_page / $_totalPages', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
                  IconButton(icon: const Icon(Icons.chevron_right_rounded), onPressed: _page < _totalPages ? () { setState(() => _page++); _fetchCourses(); } : null),
                ],
              ),
            ],
          ),
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        scopeStrip,
        const SizedBox(height: 14),
        if (isWide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 248, child: filterSidebar),
              const SizedBox(width: 16),
              Expanded(child: mainCatalog),
            ],
          )
        else
          Column(
            children: [
              filterSidebar,
              const SizedBox(height: 14),
              mainCatalog,
            ],
          ),
      ],
    );
  }

  Widget _buildCourseRowCard(Map<String, dynamic> cr, LmsPalette p) {
    final cid = cr['id'].toString();
    final selected = _selectedIds.contains(cid);
    final pubStatus = (cr['publication_status'] ?? 'draft').toString().toLowerCase();
    final diff = (cr['difficulty_level'] ?? 'basic').toString().toLowerCase();
    final avgPct = (cr['avg_completion_pct'] as num?)?.toInt() ?? 0;

    Color statusColor = p.textMuted;
    if (pubStatus == 'published') statusColor = p.success;
    if (pubStatus == 'pending_approval' || pubStatus == 'in_review') statusColor = p.warning;
    if (pubStatus == 'archived') statusColor = p.danger;

    return Card(
      color: p.surface,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: selected ? p.primary : p.border, width: selected ? 1.5 : 1)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: LayoutBuilder(
          builder: (ctx, c) {
            final isCompact = c.maxWidth < 700;
            final thumb = ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: isCompact ? double.infinity : 104,
                height: isCompact ? 110 : 68,
                child: Image.network(
                  LmsPalette.resolveUrl(cr['thumbnail_url']?.toString()),
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Container(color: p.surfaceAlt, child: Icon(Icons.menu_book_rounded, color: p.primary)),
                ),
              ),
            );

            final info = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(cr['title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 15)),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    _TagBadge(cr['subject_name']?.toString() ?? 'General', p.primary),
                    _TagBadge(cr['class_name']?.toString() ?? 'All Classes', p.textMuted),
                    _TagBadge(diff.toUpperCase(), p.levelFg(diff)),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    Text('📖 ${cr['lesson_count'] ?? 0} Lessons', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                    Text('⏱ ${cr['estimated_duration_minutes'] ?? 60} mins', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                    Text('👥 ${cr['enrolled_count'] ?? 0} Enrolled', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                    Text('⭐ ${cr['rating_avg'] ?? 4.8}', style: TextStyle(color: p.textMuted, fontSize: 11.5, fontWeight: FontWeight.w700)),
                  ],
                ),
              ],
            );

            final statusAndProgress = SizedBox(
              width: 138,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: statusColor.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(999)),
                    child: Text(pubStatus.replaceAll('_', ' ').toUpperCase(), style: TextStyle(color: statusColor, fontWeight: FontWeight.w800, fontSize: 10.5)),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: (avgPct / 100.0).clamp(0.0, 1.0),
                            minHeight: 6,
                            backgroundColor: p.border,
                            valueColor: AlwaysStoppedAnimation(statusColor),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text('$avgPct%', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 11)),
                    ],
                  ),
                ],
              ),
            );

            final actionBtns = Wrap(
              spacing: 4,
              children: [
                IconButton(icon: Icon(pubStatus == 'published' ? Icons.unpublished_outlined : Icons.publish_rounded, size: 18, color: p.primary), tooltip: pubStatus == 'published' ? 'Unpublish' : 'Publish Course', onPressed: () => _handleLifecycle(cr, pubStatus == 'published' ? 'unpublish_course' : 'publish_course')),
                IconButton(icon: const Icon(Icons.bar_chart_rounded, size: 18), tooltip: 'View Analytics', onPressed: () => widget.onOpenAnalyticsForCourse(cid)),
                IconButton(icon: Icon(Icons.edit_outlined, size: 18, color: p.primary), tooltip: 'Edit Course', onPressed: () => _openCourseEditor(courseId: cid)),
                IconButton(icon: const Icon(Icons.copy_rounded, size: 18), tooltip: 'Duplicate Course', onPressed: () => _handleLifecycle(cr, 'duplicate_course')),
                IconButton(icon: const Icon(Icons.visibility_outlined, size: 18), tooltip: 'Preview as Student', onPressed: () => context.push('${widget.courseRoutePrefix}/$cid')),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_horiz_rounded, size: 18),
                  onSelected: (op) {
                    if (op == 'delete') {
                      _confirmDeleteCourse(cr);
                    } else {
                      _handleLifecycle(cr, op);
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'submit_review', child: Text('Submit for Review')),
                    const PopupMenuItem(value: 'approve_course', child: Text('Approve Course')),
                    PopupMenuItem(value: pubStatus == 'archived' ? 'restore_course' : 'archive_course', child: Text(pubStatus == 'archived' ? 'Restore Course' : 'Archive Course')),
                    const PopupMenuItem(value: 'delete', child: Text('Delete Course')),
                  ],
                ),
              ],
            );

            if (isCompact) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  thumb,
                  const SizedBox(height: 10),
                  info,
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [statusAndProgress, actionBtns],
                  ),
                ],
              );
            }

            return Row(
              children: [
                Checkbox(
                  value: selected,
                  onChanged: (v) => setState(() => v == true ? _selectedIds.add(cid) : _selectedIds.remove(cid)),
                ),
                thumb,
                const SizedBox(width: 14),
                Expanded(child: info),
                const SizedBox(width: 12),
                statusAndProgress,
                const SizedBox(width: 12),
                actionBtns,
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildCourseGridCard(Map<String, dynamic> cr, LmsPalette p) {
    final cid = cr['id'].toString();
    final selected = _selectedIds.contains(cid);
    final pubStatus = (cr['publication_status'] ?? 'draft').toString().toLowerCase();
    final avgPct = (cr['avg_completion_pct'] as num?)?.toInt() ?? 0;

    Color statusColor = p.textMuted;
    if (pubStatus == 'published') statusColor = p.success;
    if (pubStatus == 'pending_approval' || pubStatus == 'in_review') statusColor = p.warning;
    if (pubStatus == 'archived') statusColor = p.danger;

    return Card(
      color: p.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: selected ? p.primary : p.border, width: selected ? 1.5 : 1)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: double.infinity,
                    height: 118,
                    child: Image.network(
                      LmsPalette.resolveUrl(cr['thumbnail_url']?.toString()),
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(color: p.surfaceAlt, child: Icon(Icons.menu_book_rounded, color: p.primary, size: 32)),
                    ),
                  ),
                ),
                Positioned(
                  top: 6,
                  left: 6,
                  child: Container(
                    decoration: BoxDecoration(color: p.surface.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(6)),
                    child: Checkbox(
                      value: selected,
                      visualDensity: VisualDensity.compact,
                      onChanged: (v) => setState(() => v == true ? _selectedIds.add(cid) : _selectedIds.remove(cid)),
                    ),
                  ),
                ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: statusColor.withValues(alpha: 0.92), borderRadius: BorderRadius.circular(999)),
                    child: Text(pubStatus.replaceAll('_', ' ').toUpperCase(), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 10)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(cr['title']?.toString() ?? '', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14.5)),
            const SizedBox(height: 4),
            Text('${cr['subject_name'] ?? 'General'} • ${cr['class_name'] ?? 'All Classes'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.textMuted, fontSize: 11.5)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(value: (avgPct / 100.0).clamp(0.0, 1.0), minHeight: 5, backgroundColor: p.border, valueColor: AlwaysStoppedAnimation(statusColor)),
                  ),
                ),
                const SizedBox(width: 6),
                Text('$avgPct%', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 11)),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('📖 ${cr['lesson_count'] ?? 0}  •  👥 ${cr['enrolled_count'] ?? 0}', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(icon: Icon(Icons.edit_outlined, size: 17, color: p.primary), visualDensity: VisualDensity.compact, tooltip: 'Edit Course', onPressed: () => _openCourseEditor(courseId: cid)),
                    IconButton(icon: const Icon(Icons.visibility_outlined, size: 17), visualDensity: VisualDensity.compact, tooltip: 'Preview as Student', onPressed: () => context.push('${widget.courseRoutePrefix}/$cid')),
                    IconButton(icon: const Icon(Icons.bar_chart_rounded, size: 17), visualDensity: VisualDensity.compact, tooltip: 'View Analytics', onPressed: () => widget.onOpenAnalyticsForCourse(cid)),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterDropdown extends StatelessWidget {
  final String label;
  final String? value;
  final List<(String, String)> items;
  final ValueChanged<String?> onChanged;
  const _FilterDropdown({required this.label, required this.value, required this.items, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppSearchableDropdownFormField<String?>.fromMenuItems(
        key: ValueKey('fdrop_${label}_${value ?? 'all'}'),
        initialValue: value,
        isDense: true,
        isExpanded: true,
        allowClear: true,
        decoration: InputDecoration(labelText: label, isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(9))),
        items: [
          DropdownMenuItem(value: null, child: Text('All $label', overflow: TextOverflow.ellipsis)),
          ...items.map((e) => DropdownMenuItem(value: e.$1, child: Text(e.$2, overflow: TextOverflow.ellipsis))),
        ],
        onChanged: onChanged,
      ),
    );
  }
}

class _TagBadge extends StatelessWidget {
  final String label;
  final Color color;
  const _TagBadge(this.label, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(6)),
      child: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 11)),
    );
  }
}
