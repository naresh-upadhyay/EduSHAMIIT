import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import '../services/lms_api_service.dart';
import '../widgets/lms_palette.dart';
import 'lms_studio_shared_widgets.dart';
import '../../../utils/date_formatter.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
/// Module 11: Enterprise LMS Discussions, Doubt Solving & Moderation Workspace.
class StudioDiscussionsView extends StatefulWidget {
  final Map<String, dynamic> filters;
  const StudioDiscussionsView({super.key, required this.filters});

  @override
  State<StudioDiscussionsView> createState() => _StudioDiscussionsViewState();
}

class _StudioDiscussionsViewState extends State<StudioDiscussionsView> {
  final LmsApiService _api = LmsApiService.instance;
  final TextEditingController _searchCtrl = TextEditingController();

  bool _loading = true;
  String _scope = 'all';
  int _page = 1;
  int _totalPages = 1;
  int _totalCount = 0;
  String? _sortBy;
  bool _sortAsc = false;

  String? _courseId;
  String? _subjectId;
  String? _classId;
  String? _sectionId;
  String? _discussionType;
  String? _statusFilter;

  Map<String, dynamic> _kpis = {};
  List<Map<String, dynamic>> _posts = [];
  List<Map<String, dynamic>> _issues = [];
  final Set<String> _selectedIds = {};

  static const _scopeTabs = [
    ('all', 'All Discussions'),
    ('my', 'My Discussions'),
    ('course', 'Course Discussions'),
    ('class', 'Class Discussions'),
    ('qa', 'Q&A (Doubt Solving)'),
    ('unanswered', 'Unanswered'),
    ('pinned', 'Pinned'),
    ('moderation', 'Moderation'),
  ];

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

  List<Map<String, dynamic>> _flt(String k) =>
      ((widget.filters[k] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await _api.runStudioDiscussionsOp('list', payload: {
        'scope': _scope,
        'page': _page,
        'page_size': 15,
        if (_sortBy != null) 'sort_by': _sortBy,
        if (_sortBy != null) 'sort_dir': _sortAsc ? 'ASC' : 'DESC',
        if (_sortBy != null) 'sort_order': _sortAsc ? 'ASC' : 'DESC',
        if (_searchCtrl.text.trim().isNotEmpty) 'search': _searchCtrl.text.trim(),
        if (_courseId != null) 'course_id': _courseId,
        if (_subjectId != null) 'subject_id': _subjectId,
        if (_classId != null) 'class_id': _classId,
        if (_sectionId != null) 'section_id': _sectionId,
        if (_discussionType != null) 'discussion_type': _discussionType,
        if (_statusFilter != null) 'status': _statusFilter,
      });
      if (!mounted) return;
      setState(() {
        _kpis = Map<String, dynamic>.from(res['kpis'] as Map? ?? {});
        _posts = ((res['posts'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _issues = ((res['issue_reports'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _totalCount = (res['total_count'] as num?)?.toInt() ?? _posts.length;
        _totalPages = (res['total_pages'] as num?)?.toInt() ?? 1;
        _selectedIds.clear();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  Future<void> _openCreateDiscussion() async {
    final p = LmsPalette.of(context);
    final courses = _flt('courses');
    final subjects = _flt('subjects');
    final classes = _flt('classes');
    final sections = _flt('sections');
    final dTypes = _flt('discussion_types');
    if (courses.isEmpty) return;

    final titleCtrl = TextEditingController();
    final bodyCtrl = TextEditingController();
    String selCourse = _courseId ?? courses.first['id'].toString();
    String? selSubject;
    String? selClass;
    String? selSection;
    String selType = 'general';
    bool isPinned = false;
    bool saving = false;

    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (ctx, setSt) {
          final filteredSecs = selClass == null ? sections : sections.where((s) => s['class_id']?.toString() == selClass).toList();
          return AlertDialog(
            backgroundColor: p.surface,
            insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Text('Create New Discussion / Q&A Thread', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
            content: SizedBox(
              width: math.min(580.0, MediaQuery.sizeOf(ctx).width - 80),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: titleCtrl, decoration: InputDecoration(labelText: 'Discussion Title *', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)))),
                    const SizedBox(height: 10),
                    LayoutBuilder(
                      builder: (_, box) {
                        final stacked = box.maxWidth < 400;
                        final courseDrop = AppSearchableDropdownFormField<String>.fromMenuItems(
                          key: ValueKey('d_c_$selCourse'),
                          initialValue: selCourse,
                          isDense: true,
                          decoration: InputDecoration(labelText: 'Course *', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                          items: courses.map((cr) => DropdownMenuItem(value: cr['id'].toString(), child: Text(cr['title'].toString(), overflow: TextOverflow.ellipsis))).toList(),
                          onChanged: (v) { if (v != null) setSt(() => selCourse = v); },
                        );
                        final typeDrop = AppSearchableDropdownFormField<String>.fromMenuItems(
                          key: ValueKey('d_tp_$selType'),
                          initialValue: selType,
                          isDense: true,
                          decoration: InputDecoration(labelText: 'Discussion Type', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                          items: (dTypes.isEmpty
                                  ? [{'code': 'general', 'label': 'General Discussion'}, {'code': 'doubt_qa', 'label': 'Doubt / Q&A'}]
                                  : dTypes)
                              .map((t) => DropdownMenuItem(value: t['code'].toString(), child: Text(t['label'].toString())))
                              .toList(),
                          onChanged: (v) { if (v != null) setSt(() => selType = v); },
                        );
                        if (stacked) {
                          return Column(children: [courseDrop, const SizedBox(height: 10), typeDrop]);
                        }
                        return Row(
                          children: [
                            Expanded(child: courseDrop),
                            const SizedBox(width: 10),
                            Expanded(child: typeDrop),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    LayoutBuilder(
                      builder: (_, box) {
                        final stacked = box.maxWidth < 460;
                        final subjDrop = AppSearchableDropdownFormField<String?>.fromMenuItems(
                          key: ValueKey('d_sub_${selSubject ?? 'none'}'),
                          initialValue: selSubject,
                          isDense: true,
                          allowClear: true,
                          decoration: InputDecoration(labelText: 'Subject (Optional)', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                          items: [const DropdownMenuItem(value: null, child: Text('Course Subject')), ...subjects.map((sb) => DropdownMenuItem(value: sb['id'].toString(), child: Text(sb['name'].toString())))],
                          onChanged: (v) => setSt(() => selSubject = v),
                        );
                        final clsDrop = AppSearchableDropdownFormField<String?>.fromMenuItems(
                          key: ValueKey('d_cls_${selClass ?? 'all'}'),
                          initialValue: selClass,
                          isDense: true,
                          allowClear: true,
                          decoration: InputDecoration(labelText: 'Class (Optional)', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                          items: [const DropdownMenuItem(value: null, child: Text('All Classes')), ...classes.map((cl) => DropdownMenuItem(value: cl['id'].toString(), child: Text(cl['name'].toString())))],
                          onChanged: (v) => setSt(() { selClass = v; selSection = null; }),
                        );
                        final secDrop = AppSearchableDropdownFormField<String?>.fromMenuItems(
                          key: ValueKey('d_sec_${selClass ?? 'all'}_${selSection ?? 'all'}'),
                          initialValue: selSection,
                          isDense: true,
                          allowClear: true,
                          decoration: InputDecoration(labelText: 'Section', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                          items: [const DropdownMenuItem(value: null, child: Text('All Sections')), ...filteredSecs.map((sc) => DropdownMenuItem(value: sc['id'].toString(), child: Text(sc['name'].toString())))],
                          onChanged: (v) => setSt(() => selSection = v),
                        );
                        if (stacked) {
                          return Column(children: [subjDrop, const SizedBox(height: 10), clsDrop, const SizedBox(height: 10), secDrop]);
                        }
                        return Row(
                          children: [
                            Expanded(child: subjDrop),
                            const SizedBox(width: 10),
                            Expanded(child: clsDrop),
                            const SizedBox(width: 10),
                            Expanded(child: secDrop),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(controller: bodyCtrl, maxLines: 5, decoration: InputDecoration(labelText: 'Prompt / Question / Discussion Body *', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)))),
                    SwitchListTile(contentPadding: EdgeInsets.zero, value: isPinned, onChanged: (v) => setSt(() => isPinned = v), title: const Text('Pin to top of course & studio feed')),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: saving ? null : () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              ElevatedButton.icon(
                onPressed: saving
                    ? null
                    : () async {
                        if (titleCtrl.text.trim().isEmpty || bodyCtrl.text.trim().isEmpty) return;
                        setSt(() => saving = true);
                        await _api.runStudioDiscussionsOp('create', payload: {
                          'course_id': selCourse,
                          'subject_id': selSubject,
                          'class_id': selClass,
                          'section_id': selSection,
                          'discussion_type': selType,
                          'title': titleCtrl.text.trim(),
                          'body': bodyCtrl.text.trim(),
                          'is_pinned': isPinned,
                        });
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx, true);
                      },
                style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
                icon: const Icon(Icons.send_rounded, size: 17),
                label: const Text('Post Discussion'),
              ),
            ],
          );
        },
      ),
    );
    if (ok == true) _load();
  }

  Future<void> _openThreadDetail(Map<String, dynamic> post) async {
    final p = LmsPalette.of(context);
    final did = post['id'].toString();
    final res = await _api.runStudioDiscussionsOp('detail', payload: {'discussion_id': did});
    if (!mounted) return;

    var thread = Map<String, dynamic>.from(res['thread'] as Map? ?? post);
    var replies = ((res['replies'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final replyCtrl = TextEditingController();

    await showDialog(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          backgroundColor: p.surface,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              Icon(Icons.forum_rounded, color: p.primary),
              const SizedBox(width: 8),
              Expanded(child: Text(thread['title']?.toString() ?? 'Discussion Thread', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16))),
              IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(ctx)),
            ],
          ),
          content: SizedBox(
            width: math.min(700.0, MediaQuery.sizeOf(ctx).width - 80),
            height: math.min(460.0, MediaQuery.sizeOf(ctx).height * 0.68),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    LmsStatusBadge(thread['course_title']?.toString() ?? '', p.primary),
                    LmsStatusBadge((thread['discussion_type'] ?? 'general').toString().toUpperCase(), p.purple),
                    LmsStatusBadge(thread['is_answered'] == true ? 'RESOLVED' : 'OPEN', thread['is_answered'] == true ? p.success : p.warning),
                    if (thread['is_pinned'] == true) LmsStatusBadge('PINNED', p.teal, icon: Icons.push_pin_rounded),
                    if (thread['is_locked'] == true) LmsStatusBadge('LOCKED', p.danger, icon: Icons.lock_rounded),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(12), border: Border.all(color: p.border)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${thread['author_name']} (${thread['author_role']})', style: TextStyle(color: p.primary, fontWeight: FontWeight.w700, fontSize: 12.5)),
                      const SizedBox(height: 6),
                      Text(thread['body']?.toString() ?? '', style: TextStyle(color: p.text, fontSize: 13.5, height: 1.45)),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Text('Replies (${replies.length})', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 13.5)),
                const SizedBox(height: 6),
                Expanded(
                  child: replies.isEmpty
                      ? Center(child: Text('No replies yet. Start helping your learners below!', style: TextStyle(color: p.textMuted, fontSize: 12.5)))
                      : ListView.separated(
                          itemCount: replies.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final r = replies[i];
                            return Container(
                              padding: const EdgeInsets.all(11),
                              decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.border)),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text('${r['author_name']} (${r['author_role']})', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12)),
                                      const Spacer(),
                                      Text(DateFormatter.formatDateTime(r['created_at'], fallback: ''), style: TextStyle(color: p.textMuted, fontSize: 11)),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(r['body']?.toString() ?? '', style: TextStyle(color: p.text, fontSize: 13)),
                                ],
                              ),
                            );
                          },
                        ),
                ),
                if (thread['is_locked'] != true) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: replyCtrl,
                          decoration: InputDecoration(hintText: 'Write an authoritative reply...', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        onPressed: () async {
                          if (replyCtrl.text.trim().isEmpty) return;
                          await _api.runStudioDiscussionsOp('reply', payload: {'discussion_id': did, 'body': replyCtrl.text.trim()});
                          replyCtrl.clear();
                          final upd = await _api.runStudioDiscussionsOp('detail', payload: {'discussion_id': did});
                          setSt(() {
                            replies = ((upd['replies'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
                          });
                        },
                        style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
                        icon: const Icon(Icons.reply_rounded, size: 17),
                        label: const Text('Reply'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton.icon(
              onPressed: () async {
                await _api.runStudioDiscussionsOp('moderate', payload: {'discussion_id': did, 'mod_op': 'pin'});
                setSt(() => thread['is_pinned'] = !(thread['is_pinned'] == true));
              },
              icon: const Icon(Icons.push_pin_outlined, size: 16),
              label: Text(thread['is_pinned'] == true ? 'Unpin' : 'Pin'),
            ),
            TextButton.icon(
              onPressed: () async {
                await _api.runStudioDiscussionsOp('moderate', payload: {'discussion_id': did, 'mod_op': 'lock'});
                setSt(() => thread['is_locked'] = !(thread['is_locked'] == true));
              },
              icon: const Icon(Icons.lock_outline_rounded, size: 16),
              label: Text(thread['is_locked'] == true ? 'Unlock' : 'Lock'),
            ),
            ElevatedButton.icon(
              onPressed: () async {
                final op = thread['is_answered'] == true ? 'reopen' : 'resolve';
                await _api.runStudioDiscussionsOp('moderate', payload: {'discussion_id': did, 'mod_op': op});
                setSt(() => thread['is_answered'] = op == 'resolve');
              },
              style: ElevatedButton.styleFrom(backgroundColor: p.success, foregroundColor: Colors.white),
              icon: const Icon(Icons.check_circle_outline_rounded, size: 16),
              label: Text(thread['is_answered'] == true ? 'Reopen' : 'Mark Resolved'),
            ),
          ],
        ),
      ),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final courses = _flt('courses');
    final subjects = _flt('subjects');
    final classes = _flt('classes');
    final sections = _flt('sections');
    final dTypes = _flt('discussion_types');
    final dStatuses = _flt('discussion_statuses');
    final filteredSecs = _classId == null ? sections : sections.where((s) => s['class_id']?.toString() == _classId).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LmsStudioKpiStrip(
          items: [
            LmsKpiItem(icon: Icons.chat_bubble_outline_rounded, value: '${_kpis['total_threads'] ?? 0}', label: 'Total Threads', color: p.purple, onTap: () { setState(() { _scope = 'all'; _page = 1; }); _load(); }),
            LmsKpiItem(icon: Icons.forum_outlined, value: '${_kpis['total_replies'] ?? 0}', label: 'Total Replies', color: p.primary),
            LmsKpiItem(icon: Icons.groups_outlined, value: '${_kpis['participants'] ?? 0}', label: 'Participants', color: p.teal),
            LmsKpiItem(icon: Icons.visibility_outlined, value: '${_kpis['total_views'] ?? 0}', label: 'Total Views', color: p.warning),
            LmsKpiItem(icon: Icons.check_circle_outline_rounded, value: '${_kpis['response_rate'] ?? 100}%', label: 'Response Rate', color: p.success, sublabel: '${_kpis['unanswered_count'] ?? 0} unanswered'),
          ],
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: _scopeTabs.map((t) {
                    final active = _scope == t.$1;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(t.$2),
                        selected: active,
                        onSelected: (_) { setState(() { _scope = t.$1; _page = 1; }); _load(); },
                        selectedColor: p.primary,
                        backgroundColor: p.surface,
                        side: BorderSide(color: active ? p.primary : p.border),
                        labelStyle: TextStyle(color: active ? Colors.white : p.text, fontWeight: FontWeight.w700, fontSize: 12),
                        showCheckmark: false,
                      ),
                    );
                  }).toList(),
                ),
              ),
              Wrap(
                spacing: 8,
                children: [
                  if (_selectedIds.isNotEmpty)
                    PopupMenuButton<String>(
                      onSelected: (op) async {
                        for (final id in _selectedIds) {
                          await _api.runStudioDiscussionsOp('moderate', payload: {'discussion_id': id, 'mod_op': op});
                        }
                        _load();
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'pin', child: Text('Pin / Unpin Selected')),
                        PopupMenuItem(value: 'resolve', child: Text('Mark Selected Resolved')),
                        PopupMenuItem(value: 'lock', child: Text('Lock / Unlock Selected')),
                        PopupMenuItem(value: 'hide', child: Text('Hide / Restore Selected')),
                      ],
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.primary)),
                        child: Text('Bulk Actions (${_selectedIds.length}) ▾', style: TextStyle(color: p.primary, fontWeight: FontWeight.w700, fontSize: 12.5)),
                      ),
                    ),
                  ElevatedButton.icon(
                    onPressed: _openCreateDiscussion,
                    style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Create Discussion'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (ctx, c) {
            final wide = c.maxWidth >= 960;
            final sidebar = Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Filters', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14.5)),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            _searchCtrl.clear();
                            _courseId = null;
                            _subjectId = null;
                            _classId = null;
                            _sectionId = null;
                            _discussionType = null;
                            _statusFilter = null;
                            _page = 1;
                          });
                          _load();
                        },
                        child: const Text('Reset All'),
                      ),
                    ],
                  ),
                  LmsSearchableFilterDropdown(
                    label: 'Course',
                    value: _courseId,
                    items: courses.map((cr) => (cr['id'].toString(), cr['title'].toString())).toList(),
                    onChanged: (v) { setState(() { _courseId = v; _page = 1; }); _load(); },
                  ),
                  LmsSearchableFilterDropdown(
                    label: 'Subject',
                    value: _subjectId,
                    items: subjects.map((sb) => (sb['id'].toString(), sb['name'].toString())).toList(),
                    onChanged: (v) { setState(() { _subjectId = v; _page = 1; }); _load(); },
                  ),
                  LmsSearchableFilterDropdown(
                    label: 'Class / Grade',
                    value: _classId,
                    items: classes.map((cl) => (cl['id'].toString(), cl['name'].toString())).toList(),
                    onChanged: (v) { setState(() { _classId = v; _sectionId = null; _page = 1; }); _load(); },
                  ),
                  LmsSearchableFilterDropdown(
                    label: 'Section',
                    value: _sectionId,
                    items: filteredSecs.map((sc) => (sc['id'].toString(), sc['name'].toString())).toList(),
                    onChanged: (v) { setState(() { _sectionId = v; _page = 1; }); _load(); },
                  ),
                  Text('Discussion Type', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
                  for (final dt in dTypes)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _discussionType == dt['code'].toString(),
                      onChanged: (_) {
                        final code = dt['code'].toString();
                        setState(() { _discussionType = _discussionType == code ? null : code; _page = 1; });
                        _load();
                      },
                      title: Text(dt['label'].toString(), style: TextStyle(color: p.text, fontSize: 12)),
                    ),
                  const SizedBox(height: 6),
                  Text('Status', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
                  for (final ds in dStatuses)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _statusFilter == ds['code'].toString(),
                      onChanged: (_) {
                        final code = ds['code'].toString();
                        setState(() { _statusFilter = _statusFilter == code ? null : code; _page = 1; });
                        _load();
                      },
                      title: Text(ds['label'].toString(), style: TextStyle(color: p.text, fontSize: 12)),
                    ),
                ],
              ),
            );

            final feed = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _searchCtrl,
                  onSubmitted: (_) { setState(() => _page = 1); _load(); },
                  decoration: InputDecoration(
                    hintText: 'Search discussions by title, keyword or author...',
                    isDense: true,
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward_rounded, size: 17), onPressed: () { setState(() => _page = 1); _load(); }),
                    filled: true,
                    fillColor: p.surface,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
                  ),
                ),
                const SizedBox(height: 12),
                if (_loading)
                  const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
                else if (_posts.isEmpty)
                  Card(color: p.surface, child: const Padding(padding: EdgeInsets.all(28), child: Center(child: Text('No discussion threads matched your filters.'))))
                else
                  Container(
                    width: double.infinity,
                    decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Builder(builder: (context) {
                        const colKeys = [null, 'title', 'course_title', 'discussion_type', 'author_name', 'replies_count', 'views_count', 'status', null];
                        final sIdx = _sortBy != null ? colKeys.indexOf(_sortBy) : -1;
                        void toggleSort(String key) {
                          setState(() {
                            _sortAsc = _sortBy == key ? !_sortAsc : true;
                            _sortBy = key;
                            _page = 1;
                          });
                          _load();
                        }
                        return ResizableDataTable(
                        sortColumnIndex: sIdx >= 0 ? sIdx : null,
                        sortAscending: _sortAsc,
                        showCheckboxColumn: false,
                        headingRowColor: WidgetStatePropertyAll(p.surfaceAlt),
                        columns: [
                          DataColumn(
                            label: Checkbox(
                              tristate: true,
                              value: _posts.isNotEmpty &&
                                      _posts.every((x) =>
                                          _selectedIds.contains(x['id'].toString()))
                                  ? true
                                  : (_posts.any((x) =>
                                          _selectedIds.contains(x['id'].toString()))
                                      ? null
                                      : false),
                              onChanged: (_) {
                                final allSel = _posts.isNotEmpty &&
                                    _posts.every((x) =>
                                        _selectedIds.contains(x['id'].toString()));
                                setState(() {
                                  if (allSel) {
                                    _selectedIds.removeAll(
                                        _posts.map((x) => x['id'].toString()));
                                  } else {
                                    _selectedIds.addAll(
                                        _posts.map((x) => x['id'].toString()));
                                  }
                                });
                              },
                            ),
                          ),
                          DataColumn(onSort: (_, __) => toggleSort('title'), label: const Text('Discussion Title')),
                          DataColumn(onSort: (_, __) => toggleSort('course_title'), label: const Text('Course / Subject')),
                          DataColumn(onSort: (_, __) => toggleSort('discussion_type'), label: const Text('Type')),
                          DataColumn(onSort: (_, __) => toggleSort('author_name'), label: const Text('Started By')),
                          DataColumn(numeric: true, onSort: (_, __) => toggleSort('replies_count'), label: const Text('Replies')),
                          DataColumn(numeric: true, onSort: (_, __) => toggleSort('views_count'), label: const Text('Views')),
                          DataColumn(onSort: (_, __) => toggleSort('status'), label: const Text('Status')),
                          const DataColumn(label: Text('Actions')),
                        ],
                        rows: _posts.map((post) {
                          final did = post['id'].toString();
                          final st = (post['status'] ?? 'open').toString();
                          final sc = st == 'resolved' ? p.success : (st == 'pending_moderation' ? p.warning : p.primary);
                          return DataRow(
                            cells: [
                              DataCell(Checkbox(value: _selectedIds.contains(did), onChanged: (v) => setState(() => v == true ? _selectedIds.add(did) : _selectedIds.remove(did)))),
                              DataCell(
                                InkWell(
                                  onTap: () => _openThreadDetail(post),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (post['is_pinned'] == true) Padding(padding: const EdgeInsets.only(right: 5), child: Icon(Icons.push_pin_rounded, color: p.danger, size: 15)),
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(maxWidth: 230),
                                        child: Text(post['title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13), overflow: TextOverflow.ellipsis),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              DataCell(
                                Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(post['course_title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w600, fontSize: 12.5)),
                                    Text(post['subject_name']?.toString() ?? '', style: TextStyle(color: p.primary, fontSize: 11)),
                                  ],
                                ),
                              ),
                              DataCell(LmsStatusBadge((post['discussion_type'] ?? 'general').toString().toUpperCase(), p.purple)),
                              DataCell(Text('${post['author_name']} (${post['author_role']})', style: TextStyle(color: p.text, fontSize: 12))),
                              DataCell(Text('${post['replies_count'] ?? 0}', style: TextStyle(color: p.text, fontWeight: FontWeight.w700))),
                              DataCell(Text('${post['views_count'] ?? 0}', style: TextStyle(color: p.textMuted))),
                              DataCell(LmsStatusBadge(st.toUpperCase(), sc)),
                              DataCell(
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(tooltip: 'Open Thread', icon: Icon(Icons.visibility_outlined, size: 18, color: p.primary), onPressed: () => _openThreadDetail(post)),
                                    IconButton(tooltip: 'Pin / Unpin', icon: Icon(Icons.push_pin_outlined, size: 18, color: p.teal), onPressed: () async { await _api.runStudioDiscussionsOp('moderate', payload: {'discussion_id': did, 'mod_op': 'pin'}); _load(); }),
                                    IconButton(tooltip: 'Resolve', icon: Icon(Icons.check_circle_outline_rounded, size: 18, color: p.success), onPressed: () async { await _api.runStudioDiscussionsOp('moderate', payload: {'discussion_id': did, 'mod_op': 'resolve'}); _load(); }),
                                  ],
                                ),
                              ),
                            ],
                          );
                        }).toList(),
                      );
                      }),
                    ),
                  ),
                const SizedBox(height: 12),
                LmsServerPaginationBar(
                  page: _page,
                  totalPages: _totalPages,
                  totalCount: _totalCount,
                  visibleCount: _posts.length,
                  pageSize: 15,
                  itemLabel: 'discussions',
                  onPageChanged: (pg) { setState(() => _page = pg); _load(); },
                ),
                if (_issues.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Text('Reported Lesson / Content Issues (${_issues.length})', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14.5)),
                  const SizedBox(height: 8),
                  ..._issues.map((ir) => Card(
                        color: p.surface,
                        elevation: 0,
                        margin: const EdgeInsets.only(bottom: 8),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: p.border)),
                        child: ListTile(
                          leading: Icon(Icons.flag_outlined, color: ir['status'] == 'resolved' ? p.success : p.danger),
                          title: Text('${ir['course_title']} • ${ir['topic_title']}'),
                          subtitle: Text('${ir['issue_type']}: ${ir['description']} (by ${ir['reporter_name']})'),
                          trailing: ElevatedButton(
                            onPressed: ir['status'] == 'resolved'
                                ? null
                                : () async {
                                    await _api.runStudioDiscussionsOp('resolve_issue', payload: {'issue_id': ir['id'], 'status': 'resolved'});
                                    _load();
                                  },
                            child: Text(ir['status'] == 'resolved' ? 'Resolved' : 'Resolve Issue'),
                          ),
                        ),
                      )),
                ],
              ],
            );

            if (wide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 248, child: sidebar),
                  const SizedBox(width: 16),
                  Expanded(child: feed),
                ],
              );
            }
            return Column(children: [sidebar, const SizedBox(height: 14), feed]);
          },
        ),
      ],
    );
  }
}
