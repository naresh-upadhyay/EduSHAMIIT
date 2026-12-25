import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/screens/work_management/widgets/dialogs/create_edit_work_item_dialog.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import '../services/lms_api_service.dart';
import '../widgets/lms_palette.dart';
import 'lms_studio_shared_widgets.dart';
import '../../../utils/date_formatter.dart';

import 'package:edu_shamiit_core/services/system_lookup_service.dart';
/// Modules 1 & 2: Unified Assignments + Edit Assignment backed by Work Management (`work_items`).
class StudioAssignmentsView extends StatefulWidget {
  final Map<String, dynamic> filters;
  final VoidCallback? onOpenAssignmentReports;

  const StudioAssignmentsView({
    super.key,
    required this.filters,
    this.onOpenAssignmentReports,
  });

  @override
  State<StudioAssignmentsView> createState() => _StudioAssignmentsViewState();
}

class _StudioAssignmentsViewState extends State<StudioAssignmentsView> {
  final LmsApiService _api = LmsApiService.instance;
  final TextEditingController _searchCtrl = TextEditingController();

  bool _loading = true;
  bool _isGrid = false;
  String _scope = 'all';
  String _sort = 'due_nearest';
  int _page = 1;
  int _totalPages = 1;
  int _totalCount = 0;

  // Filters
  String? _session;
  String? _courseId;
  String? _classId;
  String? _sectionId;
  String? _subjectId;
  String? _assignmentType;
  String? _statusFilter;
  String? _priorityFilter;
  String? _modeFilter;

  Map<String, dynamic> _kpis = {};
  List<Map<String, dynamic>> _items = [];
  final Set<String> _selectedIds = {};

  static const _scopeTabs = [
    ('all', 'All Assignments'),
    ('my', 'My Assignments'),
    ('by_course', 'By Course'),
    ('by_class', 'By Class/Section'),
    ('drafts', 'Drafts'),
    ('scheduled', 'Scheduled'),
    ('ended', 'Ended'),
    ('archived', 'Archived'),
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

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await _api.runWorkAssignmentOp('list', payload: {
        'scope': _scope,
        'sort': _sort,
        'page': _page,
        'page_size': 12,
        if (_searchCtrl.text.trim().isNotEmpty) 'search': _searchCtrl.text.trim(),
        if (_session != null) 'academic_session': _session,
        if (_courseId != null) 'course_id': _courseId,
        if (_classId != null) 'class_id': _classId,
        if (_sectionId != null) 'section_id': _sectionId,
        if (_subjectId != null) 'subject_id': _subjectId,
        if (_assignmentType != null) 'assignment_type': _assignmentType,
        if (_statusFilter != null) 'status_filter': _statusFilter,
        if (_priorityFilter != null) 'priority': _priorityFilter,
        if (_modeFilter != null) 'assignment_mode_code': _modeFilter,
      });
      if (!mounted) return;
      setState(() {
        _kpis = Map<String, dynamic>.from(res['kpis'] as Map? ?? {});
        _items = ((res['assignments'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _totalCount = (res['total_count'] as num?)?.toInt() ?? _items.length;
        _totalPages = (res['total_pages'] as num?)?.toInt() ?? 1;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  void _resetFilters() {
    setState(() {
      _searchCtrl.clear();
      _session = null;
      _courseId = null;
      _classId = null;
      _sectionId = null;
      _subjectId = null;
      _assignmentType = null;
      _statusFilter = null;
      _priorityFilter = null;
      _modeFilter = null;
      _page = 1;
    });
    _load();
  }

  List<Map<String, dynamic>> _flt(String k) =>
      ((widget.filters[k] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

  Future<void> _openCreateOrEditDialog({Map<String, dynamic>? existing}) async {
    final p = LmsPalette.of(context);
    final isEdit = existing != null;
    final wid = existing?['id']?.toString();
    Map<String, dynamic> detailData = Map<String, dynamic>.from(existing ?? {});
    List<Map<String, dynamic>> history = [];
    int existingSubmissionsCount = (existing?['submitted_count'] as num?)?.toInt() ?? 0;

    if (isEdit && wid != null) {
      try {
        final d = await _api.runWorkAssignmentOp('detail', payload: {'work_item_id': wid});
        detailData = Map<String, dynamic>.from(d['assignment'] as Map? ?? detailData);
        history = ((d['history'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        final subs = (d['submissions'] as List?) ?? [];
        existingSubmissionsCount = subs.where((s) => (s as Map)['submission_status'] != 'NOT_SUBMITTED').length;
      } catch (_) {}
    }

    if (!mounted) return;

    final courses = _flt('courses');
    final subjects = _flt('subjects');
    final classes = _flt('classes');
    final sections = _flt('sections');
    final aTypes = _flt('assignment_types');
    final priorities = _flt('priorities');
    final sessions = _flt('academic_sessions');

    final titleCtrl = TextEditingController(text: detailData['title']?.toString() ?? '');
    final descCtrl = TextEditingController(text: detailData['description']?.toString() ?? '');
    final maxMarksCtrl = TextEditingController(text: (detailData['max_marks'] ?? 100).toString());
    final xpCtrl = TextEditingController(text: (detailData['xp_reward'] ?? 75).toString());
    final estMinsCtrl = TextEditingController(text: (detailData['estimated_minutes'] ?? 45).toString());
    final outcomesCtrl = TextEditingController(
      text: ((detailData['learning_outcomes'] as List?) ?? []).join('\n'),
    );
    final rubricCtrl = TextEditingController(
      text: detailData['evaluation_rules_json']?['rubric']?.toString() ?? 'Concept clarity, accuracy, neat presentation',
    );
    final graceCtrl = TextEditingController(text: (detailData['grace_period_hours'] ?? 0).toString());
    final maxAttCtrl = TextEditingController(text: (detailData['max_attempts'] ?? 1).toString());

    String? selSession = detailData['academic_session']?.toString() ?? '2026-27';
    String? selCourse = detailData['course_id']?.toString();
    String? selSubject = detailData['subject_id']?.toString();
    String? selClass = detailData['class_id']?.toString();
    String? selSection = detailData['section_id']?.toString();
    String selType = (detailData['assignment_type_code'] ?? detailData['assignment_type'] ?? 'WORKSHEET').toString().toUpperCase();
    String selPriority = (detailData['priority'] ?? 'MEDIUM').toString().toUpperCase();
    String selMode = (detailData['assignment_mode_code'] ?? detailData['requirement_type'] ?? 'mandatory').toString().toLowerCase();
    String pubStatus = (detailData['publication_status'] ?? 'published').toString().toLowerCase();
    bool countsTowardResult = detailData['counts_toward_result'] != false;
    bool allowLate = detailData['allow_late_submission'] != false;
    bool allowFile = detailData['submission_rules_json']?['allow_file'] != false;
    bool allowText = detailData['submission_rules_json']?['allow_text'] != false;
    bool allowLink = detailData['submission_rules_json']?['allow_link'] == true;
    bool notifyStudents = true;
    DateTime dueDate = DateTime.tryParse(detailData['due_date']?.toString() ?? '') ?? DateTime.now().add(const Duration(days: 7));
    int modalStep = 0; // 0: Details, 1: Instructions & Rules, 2: Evaluation & XP, 3: History/Impact
    bool saving = false;

    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (c, setSt) {
          final filteredSecs = selClass == null ? sections : sections.where((s) => s['class_id']?.toString() == selClass).toList();
          Future<void> saveAs({required String statusOverride}) async {
            if (titleCtrl.text.trim().isEmpty) {
              ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('Assignment title is required')));
              return;
            }
            setSt(() => saving = true);
            try {
              await _api.runWorkAssignmentOp('save', payload: {
                if (wid != null) 'work_item_id': wid,
                'title': titleCtrl.text.trim(),
                'description': descCtrl.text.trim(),
                'academic_session': selSession,
                'course_id': selCourse,
                'subject_id': selSubject,
                'class_id': selClass,
                'section_id': selSection,
                'assignment_type': selType,
                'priority': selPriority,
                'assignment_mode_code': selMode,
                'publication_status': statusOverride,
                'due_date': '${dueDate.year}-${dueDate.month.toString().padLeft(2, '0')}-${dueDate.day.toString().padLeft(2, '0')}',
                'max_marks': double.tryParse(maxMarksCtrl.text) ?? 100,
                'xp_reward': int.tryParse(xpCtrl.text) ?? 75,
                'estimated_minutes': int.tryParse(estMinsCtrl.text) ?? 45,
                'counts_toward_result': countsTowardResult,
                'allow_late_submission': allowLate,
                'grace_period_hours': int.tryParse(graceCtrl.text) ?? 0,
                'max_attempts': int.tryParse(maxAttCtrl.text) ?? 1,
                'learning_outcomes': outcomesCtrl.text.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
                'submission_rules_json': {'allow_file': allowFile, 'allow_text': allowText, 'allow_link': allowLink},
                'evaluation_rules_json': {'rubric': rubricCtrl.text.trim(), 'counts_toward_result': countsTowardResult},
                'xp_rules_json': {'base_xp': int.tryParse(xpCtrl.text) ?? 75, 'on_time_bonus': 20},
                'notify_students': notifyStudents,
              });
              if (!ctx.mounted) return;
              Navigator.pop(ctx, true);
            } catch (e) {
              if (!ctx.mounted) return;
              setSt(() => saving = false);
              ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
            }
          }

          return AlertDialog(
            backgroundColor: p.surface,
            insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: p.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                  child: Icon(isEdit ? Icons.edit_document : Icons.assignment_add, color: p.primary, size: 20),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(isEdit ? 'Edit Assignment (Work Management Synced)' : 'Create New Assignment', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 17)),
                      Text('Backed directly by ERP Work Management & Results Engine', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                    ],
                  ),
                ),
                IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(ctx, false)),
              ],
            ),
            content: SizedBox(
              width: math.min(720.0, MediaQuery.sizeOf(ctx).width - 80),
              height: math.min(470.0, MediaQuery.sizeOf(ctx).height * 0.68),
              child: Column(
                children: [
                  if (isEdit && existingSubmissionsCount > 0)
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: p.warning.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10), border: Border.all(color: p.warning.withValues(alpha: 0.4))),
                      child: Row(
                        children: [
                          Icon(Icons.warning_amber_rounded, color: p.warning, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Impact Notice: $existingSubmissionsCount student submission(s) already exist. Existing marks, feedback & submission timestamps will be strictly preserved.',
                              style: TextStyle(color: p.text, fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ('Details & Allocation', 0),
                        ('Instructions & Submission Rules', 1),
                        ('Evaluation & XP Rules', 2),
                        if (isEdit) ('Change History (${history.length})', 3),
                      ].map((t) {
                        final act = modalStep == t.$2;
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            label: Text(t.$1),
                            selected: act,
                            onSelected: (_) => setSt(() => modalStep = t.$2),
                            selectedColor: p.primary,
                            labelStyle: TextStyle(color: act ? Colors.white : p.text, fontWeight: FontWeight.w700, fontSize: 12),
                            showCheckmark: false,
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: SingleChildScrollView(
                      child: modalStep == 0
                          ? Column(
                              children: [
                                TextField(controller: titleCtrl, decoration: InputDecoration(labelText: 'Assignment Title *', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)))),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                                        key: ValueKey('asg_c_${selCourse ?? 'none'}'),
                                        initialValue: courses.any((x) => x['id']?.toString() == selCourse) ? selCourse : null,
                                        isDense: true,
                                        allowClear: true,
                                        decoration: InputDecoration(labelText: 'Linked Course', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                                        items: [
                                          const DropdownMenuItem(value: null, child: Text('Standalone / Work Item')),
                                          ...courses.map((cr) => DropdownMenuItem(value: cr['id'].toString(), child: Text(cr['title'].toString(), overflow: TextOverflow.ellipsis))),
                                        ],
                                        onChanged: (v) => setSt(() => selCourse = v),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                                        key: ValueKey('asg_sub_${selSubject ?? 'none'}'),
                                        initialValue: subjects.any((x) => x['id']?.toString() == selSubject) ? selSubject : null,
                                        isDense: true,
                                        allowClear: true,
                                        decoration: InputDecoration(labelText: 'Subject', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                                        items: [
                                          const DropdownMenuItem(value: null, child: Text('Select Subject')),
                                          ...subjects.map((s) => DropdownMenuItem(value: s['id'].toString(), child: Text(s['name'].toString(), overflow: TextOverflow.ellipsis))),
                                        ],
                                        onChanged: (v) => setSt(() => selSubject = v),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                                        key: ValueKey('asg_cls_${selClass ?? 'all'}'),
                                        initialValue: classes.any((x) => x['id']?.toString() == selClass) ? selClass : null,
                                        isDense: true,
                                        allowClear: true,
                                        decoration: InputDecoration(labelText: 'Class / Grade', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                                        items: [
                                          const DropdownMenuItem(value: null, child: Text('All Classes')),
                                          ...classes.map((cl) => DropdownMenuItem(value: cl['id'].toString(), child: Text(cl['name'].toString(), overflow: TextOverflow.ellipsis))),
                                        ],
                                        onChanged: (v) => setSt(() { selClass = v; selSection = null; }),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                                        key: ValueKey('asg_sec_${selClass ?? 'all'}_${selSection ?? 'all'}'),
                                        initialValue: filteredSecs.any((x) => x['id']?.toString() == selSection) ? selSection : null,
                                        isDense: true,
                                        allowClear: true,
                                        decoration: InputDecoration(labelText: 'Section', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                                        items: [
                                          const DropdownMenuItem(value: null, child: Text('All Sections')),
                                          ...filteredSecs.map((sc) => DropdownMenuItem(value: sc['id'].toString(), child: Text(sc['name'].toString(), overflow: TextOverflow.ellipsis))),
                                        ],
                                        onChanged: (v) => setSt(() => selSection = v),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: AppSearchableDropdownFormField<String>.fromMenuItems(
                                        key: ValueKey('asg_tp_$selType'),
                                        initialValue: aTypes.any((t) => t['code'].toString().toUpperCase() == selType) ? selType : null,
                                        isDense: true,
                                        decoration: InputDecoration(labelText: 'Assignment Type', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                                        items: (aTypes.isEmpty
                                                ? [{'code': 'WORKSHEET', 'label': 'Worksheet'}, {'code': 'PROJECT', 'label': 'Project'}, {'code': 'PRACTICE', 'label': 'Practice'}]
                                                : aTypes)
                                            .map((t) => DropdownMenuItem(value: t['code'].toString().toUpperCase(), child: Text(t['label'].toString())))
                                            .toList(),
                                        onChanged: (v) => setSt(() => selType = v ?? selType),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: AppSearchableDropdownFormField<String>.fromMenuItems(
                                        key: ValueKey('asg_pri_$selPriority'),
                                        initialValue: priorities.any((t) => t['code'].toString().toUpperCase() == selPriority) ? selPriority : 'MEDIUM',
                                        isDense: true,
                                        decoration: InputDecoration(labelText: 'Priority', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                                        items: SystemLookupService.instance.cachedLabels('SEVERITY_LEVEL', platformMode: false, fallback: const ['HIGH', 'MEDIUM', 'LOW']).map((x) => DropdownMenuItem(value: x, child: Text(x))).toList(),
                                        onChanged: (v) => setSt(() => selPriority = v ?? selPriority),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: AppSearchableDropdownFormField<String>.fromMenuItems(
                                        key: ValueKey('asg_mode_$selMode'),
                                        initialValue: selMode,
                                        isDense: true,
                                        decoration: InputDecoration(labelText: 'Mode', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                                        items: const [
                                          DropdownMenuItem(value: 'mandatory', child: Text('Mandatory')),
                                          DropdownMenuItem(value: 'recommended', child: Text('Recommended')),
                                          DropdownMenuItem(value: 'optional', child: Text('Optional')),
                                        ],
                                        onChanged: (v) => setSt(() => selMode = v ?? selMode),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: InkWell(
                                        onTap: () async {
                                          final picked = await showDatePicker(context: c, initialDate: dueDate, firstDate: DateTime(2024), lastDate: DateTime(2030));
                                          if (picked != null) setSt(() => dueDate = picked);
                                        },
                                        child: InputDecorator(
                                          decoration: InputDecoration(labelText: 'Due Date', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)), suffixIcon: const Icon(Icons.calendar_today_rounded, size: 17)),
                                          child: Text('${dueDate.year}-${dueDate.month.toString().padLeft(2, '0')}-${dueDate.day.toString().padLeft(2, '0')}', style: TextStyle(color: p.text, fontWeight: FontWeight.w600)),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                                        key: ValueKey('asg_sess_${selSession ?? ''}'),
                                        initialValue: selSession,
                                        isDense: true,
                                        decoration: InputDecoration(labelText: 'Academic Session', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
                                        items: (sessions.isEmpty ? [{'label': '2026-27'}] : sessions)
                                            .map((s) => DropdownMenuItem(value: s['label'].toString(), child: Text(s['label'].toString())))
                                            .toList(),
                                        onChanged: (v) => setSt(() => selSession = v),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            )
                          : modalStep == 1
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    TextField(controller: descCtrl, maxLines: 5, decoration: InputDecoration(labelText: 'Assignment Instructions & Guidelines', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)))),
                                    const SizedBox(height: 10),
                                    TextField(controller: outcomesCtrl, maxLines: 3, decoration: InputDecoration(labelText: 'Learning Outcomes (one per line)', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)))),
                                    const SizedBox(height: 10),
                                    Text('Allowed Submission Modes', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
                                    Wrap(
                                      spacing: 8,
                                      children: [
                                        FilterChip(label: const Text('File Upload'), selected: allowFile, onSelected: (v) => setSt(() => allowFile = v)),
                                        FilterChip(label: const Text('Rich Text Entry'), selected: allowText, onSelected: (v) => setSt(() => allowText = v)),
                                        FilterChip(label: const Text('External Link'), selected: allowLink, onSelected: (v) => setSt(() => allowLink = v)),
                                        FilterChip(label: const Text('Allow Late Submission'), selected: allowLate, onSelected: (v) => setSt(() => allowLate = v)),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    Row(
                                      children: [
                                        Expanded(child: TextField(controller: graceCtrl, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'Grace Period (Hrs)', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))))),
                                        const SizedBox(width: 10),
                                        Expanded(child: TextField(controller: maxAttCtrl, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'Max Attempts', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))))),
                                      ],
                                    ),
                                  ],
                                )
                              : modalStep == 2
                                  ? Column(
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(child: TextField(controller: maxMarksCtrl, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'Maximum Marks', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))))),
                                            const SizedBox(width: 10),
                                            Expanded(child: TextField(controller: xpCtrl, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'XP Reward', isDense: true, prefixIcon: const Icon(Icons.star_rounded, color: Color(0xFFF59E0B)), border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))))),
                                            const SizedBox(width: 10),
                                            Expanded(child: TextField(controller: estMinsCtrl, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'Est. Time (Mins)', isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))))),
                                          ],
                                        ),
                                        const SizedBox(height: 10),
                                        TextField(controller: rubricCtrl, maxLines: 3, decoration: InputDecoration(labelText: 'Grading Rubric & Evaluation Criteria', border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)))),
                                        SwitchListTile(contentPadding: EdgeInsets.zero, value: countsTowardResult, onChanged: (v) => setSt(() => countsTowardResult = v), title: const Text('Sync marks with ERP Results & Assessment Matrix')),
                                        SwitchListTile(contentPadding: EdgeInsets.zero, value: notifyStudents, onChanged: (v) => setSt(() => notifyStudents = v), title: const Text('Send Notification to Assigned Learners on Publish')),
                                      ],
                                    )
                                  : Column(
                                      children: history.isEmpty
                                          ? [const Padding(padding: EdgeInsets.all(24), child: Text('No modification history recorded yet.'))]
                                          : history.map((h) => ListTile(
                                                leading: Icon(Icons.history_rounded, color: p.primary),
                                                title: Text(h['details']?.toString() ?? h['action']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w600, fontSize: 13)),
                                                subtitle: Text('${h['actor_name']} • ${DateFormatter.formatDateTime(h['occurred_at'], fallback: '')}', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                                              )).toList(),
                                    ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: saving ? null : () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              OutlinedButton.icon(
                onPressed: saving ? null : () => saveAs(statusOverride: 'draft'),
                icon: const Icon(Icons.save_outlined, size: 17),
                label: const Text('Save Draft'),
              ),
              ElevatedButton.icon(
                onPressed: saving ? null : () => saveAs(statusOverride: pubStatus == 'archived' ? 'archived' : 'published'),
                style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
                icon: const Icon(Icons.publish_rounded, size: 17),
                label: Text(isEdit ? 'Update Assignment' : 'Publish Assignment'),
              ),
            ],
          );
        },
      ),
    );
    if (saved == true) _load();
  }

  Future<void> _openSubmissionsAndEvaluate(Map<String, dynamic> asg) async {
    final p = LmsPalette.of(context);
    final wid = asg['id'].toString();
    final res = await _api.runWorkAssignmentOp('detail', payload: {'work_item_id': wid});
    if (!mounted) return;
    final subs = ((res['submissions'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (c, setSt) => AlertDialog(
          backgroundColor: p.surface,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              Icon(Icons.fact_check_rounded, color: p.primary),
              const SizedBox(width: 8),
              Expanded(child: Text('Submissions & Evaluation — ${asg['title']}', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16))),
              IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(ctx)),
            ],
          ),
          content: SizedBox(
            width: math.min(780.0, MediaQuery.sizeOf(c).width - 80),
            height: math.min(460.0, MediaQuery.sizeOf(c).height * 0.68),
            child: subs.isEmpty
                ? Center(child: Text('No targeted learners found for this class/course.', style: TextStyle(color: p.textMuted)))
                : ListView.separated(
                    itemCount: subs.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, i) {
                      final s = subs[i];
                      final st = (s['submission_status'] ?? 'NOT_SUBMITTED').toString();
                      final isDone = st == 'EVALUATED';
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(12), border: Border.all(color: p.border)),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${s['student_name']} (${s['class_name']} ${s['section_name']})', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Status: $st  •  Marks: ${s['marks_obtained'] ?? '-'} / ${asg['max_marks'] ?? 100}${s['teacher_feedback'] != null ? '  •  Feedback: ${s['teacher_feedback']}' : ''}',
                                    style: TextStyle(color: p.textMuted, fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                            LmsStatusBadge(st, isDone ? p.success : (st == 'NOT_SUBMITTED' ? p.warning : p.primary)),
                            const SizedBox(width: 8),
                            ElevatedButton.icon(
                              onPressed: () async {
                                final mCtrl = TextEditingController(text: (s['marks_obtained'] ?? '').toString());
                                final fCtrl = TextEditingController(text: s['teacher_feedback']?.toString() ?? '');
                                final ok = await showDialog<bool>(
                                  context: c,
                                  builder: (gc) => AlertDialog(
                                    backgroundColor: p.surface,
                                    title: Text('Evaluate ${s['student_name']}'),
                                    content: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        TextField(controller: mCtrl, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: 'Marks (Max ${asg['max_marks'] ?? 100})', border: const OutlineInputBorder())),
                                        const SizedBox(height: 10),
                                        TextField(controller: fCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Teacher Feedback', border: OutlineInputBorder())),
                                      ],
                                    ),
                                    actions: [
                                      TextButton(onPressed: () => Navigator.pop(gc, false), child: const Text('Cancel')),
                                      ElevatedButton(onPressed: () => Navigator.pop(gc, true), child: const Text('Save Evaluation & Award XP')),
                                    ],
                                  ),
                                );
                                if (ok == true) {
                                  await _api.runWorkAssignmentOp('evaluate_submission', payload: {
                                    'work_item_id': wid,
                                    'student_id': s['student_id'],
                                    'marks_obtained': double.tryParse(mCtrl.text) ?? 0,
                                    'teacher_feedback': fCtrl.text.trim(),
                                    'submission_status': 'EVALUATED',
                                  });
                                  setSt(() {
                                    s['marks_obtained'] = double.tryParse(mCtrl.text) ?? 0;
                                    s['teacher_feedback'] = fCtrl.text.trim();
                                    s['submission_status'] = 'EVALUATED';
                                  });
                                }
                              },
                              style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
                              icon: const Icon(Icons.grading_rounded, size: 16),
                              label: Text(isDone ? 'Re-grade' : 'Evaluate'),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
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
    final aTypes = _flt('assignment_types');
    final sessions = _flt('academic_sessions');
    final filteredSecs = _classId == null ? sections : sections.where((s) => s['class_id']?.toString() == _classId).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LmsStudioKpiStrip(
          items: [
            LmsKpiItem(icon: Icons.assignment_rounded, value: '${_kpis['total_assignments'] ?? 0}', label: 'Total', color: p.purple, onTap: () { setState(() { _scope = 'all'; _statusFilter = null; }); _load(); }),
            LmsKpiItem(icon: Icons.check_circle_rounded, value: '${_kpis['completed_assignments'] ?? 0}', label: 'Completed', color: p.success, onTap: () { setState(() { _statusFilter = 'completed'; _page = 1; }); _load(); }),
            LmsKpiItem(icon: Icons.hourglass_bottom_rounded, value: '${_kpis['in_progress_assignments'] ?? 0}', label: 'In Progress', color: p.primary, onTap: () { setState(() { _statusFilter = 'in_progress'; _page = 1; }); _load(); }),
            LmsKpiItem(icon: Icons.schedule_rounded, value: '${_kpis['not_started_assignments'] ?? 0}', label: 'Not Started', color: p.warning, onTap: () { setState(() { _statusFilter = 'not_started'; _page = 1; }); _load(); }),
            LmsKpiItem(icon: Icons.warning_amber_rounded, value: '${_kpis['overdue_assignments'] ?? 0}', label: 'Overdue', color: p.danger, onTap: () { setState(() { _statusFilter = 'overdue'; _page = 1; }); _load(); }),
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
                        onSelected: (_) {
                          setState(() { _scope = t.$1; _page = 1; });
                          _load();
                        },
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
              PopupMenuButton<String>(
                onSelected: (v) {
                  if (v == 'lms') _openCreateOrEditDialog();
                  if (v == 'work_dialog') {
                    showDialog(
                      context: context,
                      builder: (_) => const CreateEditWorkItemDialog(initialWorkType: 'ASSIGNMENT', initialCategory: 'ACADEMIC'),
                    ).then((_) => _load());
                  }
                  if (v == 'work_board') {
                    final loc = GoRouterState.of(context).uri.path;
                    context.push(loc.startsWith('/admin') ? '/admin/work' : '/work');
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'lms', child: ListTile(dense: true, leading: Icon(Icons.assignment_add, size: 18), title: Text('New Assignment (LMS & Work Synced)'))),
                  PopupMenuItem(value: 'work_dialog', child: ListTile(dense: true, leading: Icon(Icons.work_outline_rounded, size: 18), title: Text('New via Work Management Dialog'))),
                  PopupMenuItem(value: 'work_board', child: ListTile(dense: true, leading: Icon(Icons.view_kanban_outlined, size: 18), title: Text('Open Work Management Board'))),
                ],
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(color: p.primary, borderRadius: BorderRadius.circular(10)),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add_rounded, color: Colors.white, size: 18),
                      SizedBox(width: 5),
                      Text('Create Assignment', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12.5)),
                      SizedBox(width: 4),
                      Icon(Icons.arrow_drop_down_rounded, color: Colors.white, size: 18),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (ctx, c) {
            final wide = c.maxWidth >= 960;
            final sidebar = Material(
              color: p.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: p.border),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text('Filters', overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14.5)),
                        ),
                        TextButton(onPressed: _resetFilters, child: const Text('Reset All')),
                      ],
                    ),
                  const SizedBox(height: 6),
                  LmsSearchableFilterDropdown(
                    label: 'Academic Session',
                    value: _session,
                    items: sessions.map((s) => (s['label'].toString(), s['label'].toString())).toList(),
                    onChanged: (v) { setState(() { _session = v; _page = 1; }); _load(); },
                  ),
                  LmsSearchableFilterDropdown(
                    label: 'Course',
                    value: _courseId,
                    items: courses.map((cr) => (cr['id'].toString(), cr['title'].toString())).toList(),
                    onChanged: (v) { setState(() { _courseId = v; _page = 1; }); _load(); },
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
                  LmsSearchableFilterDropdown(
                    label: 'Subject',
                    value: _subjectId,
                    items: subjects.map((sb) => (sb['id'].toString(), sb['name'].toString())).toList(),
                    onChanged: (v) { setState(() { _subjectId = v; _page = 1; }); _load(); },
                  ),
                  LmsSearchableFilterDropdown(
                    label: 'Assignment Type',
                    value: _assignmentType,
                    items: aTypes.map((t) => (t['code'].toString().toUpperCase(), t['label'].toString())).toList(),
                    onChanged: (v) { setState(() { _assignmentType = v; _page = 1; }); _load(); },
                  ),
                  Text('Status', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
                  for (final s in [('not_started', 'Not Started'), ('in_progress', 'In Progress'), ('completed', 'Completed'), ('overdue', 'Overdue')])
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _statusFilter == s.$1,
                      onChanged: (_) { setState(() { _statusFilter = _statusFilter == s.$1 ? null : s.$1; _page = 1; }); _load(); },
                      title: Text(s.$2, style: TextStyle(color: p.text, fontSize: 12)),
                    ),
                  const SizedBox(height: 6),
                  Text('Priority', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
                  for (final pr in [('HIGH', 'High'), ('MEDIUM', 'Medium'), ('LOW', 'Low')])
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _priorityFilter == pr.$1,
                      onChanged: (_) { setState(() { _priorityFilter = _priorityFilter == pr.$1 ? null : pr.$1; _page = 1; }); _load(); },
                      title: Text(pr.$2, style: TextStyle(color: p.text, fontSize: 12)),
                    ),
                  ],
                ),
              ),
            );

            final mainList = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: wide ? 360 : double.infinity,
                      child: TextField(
                        controller: _searchCtrl,
                        onSubmitted: (_) { setState(() => _page = 1); _load(); },
                        decoration: InputDecoration(
                          hintText: 'Search assignments by title, course, subject or teacher...',
                          isDense: true,
                          prefixIcon: const Icon(Icons.search_rounded, size: 18),
                          suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward_rounded, size: 17), onPressed: () { setState(() => _page = 1); _load(); }),
                          filled: true,
                          fillColor: p.surface,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: p.border)),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 225,
                      child: AppSearchableDropdown<String>(
                        value: _sort,
                        items: const ['due_nearest', 'highest_xp', 'most_submitted'],
                        itemLabel: (v) {
                          if (v == 'highest_xp') return 'Sort by: Highest XP';
                          if (v == 'most_submitted') return 'Sort by: Most Submitted';
                          return 'Sort by: Due Date (Nearest)';
                        },
                        compact: true,
                        isDense: true,
                        onChanged: (v) {
                          if (v != null) { setState(() { _sort = v; _page = 1; }); _load(); }
                        },
                      ),
                    ),
                    IconButton(
                      onPressed: () => setState(() => _isGrid = !_isGrid),
                      icon: Icon(_isGrid ? Icons.view_list_rounded : Icons.grid_view_rounded, color: p.primary),
                      tooltip: _isGrid ? 'List View' : 'Grid View',
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_selectedIds.isNotEmpty) ...[
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: p.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: p.primary.withValues(alpha: 0.35)),
                    ),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('${_selectedIds.length} selected', style: TextStyle(color: p.primary, fontWeight: FontWeight.w800)),
                        ElevatedButton(
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.of(context);
                            try {
                              await _api.runWorkAssignmentOp('bulk_action', payload: {'assignment_ids': _selectedIds.toList(), 'bulk_op': 'publish'});
                              if (mounted) setState(() => _selectedIds.clear());
                              _load();
                            } catch (e) {
                              if (mounted) messenger.showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
                            }
                          },
                          child: const Text('Publish Selected'),
                        ),
                        OutlinedButton(
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.of(context);
                            try {
                              await _api.runWorkAssignmentOp('bulk_action', payload: {'assignment_ids': _selectedIds.toList(), 'bulk_op': 'archive'});
                              if (mounted) setState(() => _selectedIds.clear());
                              _load();
                            } catch (e) {
                              if (mounted) messenger.showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
                            }
                          },
                          child: const Text('Archive'),
                        ),
                        OutlinedButton(
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.of(context);
                            try {
                              await _api.runWorkAssignmentOp('bulk_action', payload: {'assignment_ids': _selectedIds.toList(), 'bulk_op': 'delete'});
                              if (mounted) setState(() => _selectedIds.clear());
                              _load();
                            } catch (e) {
                              if (mounted) messenger.showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
                            }
                          },
                          child: const Text('Delete Unused'),
                        ),
                        TextButton(onPressed: () => setState(() => _selectedIds.clear()), child: const Text('Clear')),
                      ],
                    ),
                  ),
                ],
                if (_loading)
                  const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
                else if (_items.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(28),
                    decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
                    child: Column(
                      children: [
                        Icon(Icons.assignment_outlined, size: 40, color: p.textMuted),
                        const SizedBox(height: 8),
                        Text('No assignments matched your filters.', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  )
                else if (_isGrid)
                  LayoutBuilder(
                    builder: (ctx, c) {
                      final cols = c.maxWidth >= 900 ? 2 : 1;
                      final cardW = (c.maxWidth - (12 * (cols - 1))) / cols;
                      return Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: _items.map((a) {
                          final st = (a['computed_status'] ?? 'in_progress').toString();
                          final pct = (a['progress_pct'] as num?)?.toInt() ?? 0;
                          Color sc = p.primary;
                          if (st == 'completed') sc = p.success;
                          if (st == 'overdue') sc = p.danger;
                          if (st == 'not_started' || st == 'draft') sc = p.warning;
                          return SizedBox(
                            width: cardW,
                            child: Card(
                              color: p.surface,
                              elevation: 0,
                              margin: EdgeInsets.zero,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Checkbox(
                                          value: _selectedIds.contains(a['id'].toString()),
                                          onChanged: (v) => setState(() => v == true ? _selectedIds.add(a['id'].toString()) : _selectedIds.remove(a['id'].toString())),
                                        ),
                                        Expanded(child: Text(a['title']?.toString() ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14))),
                                        LmsStatusBadge(st.replaceAll('_', ' ').toUpperCase(), sc),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text('${a['course_title']} • ${a['subject_name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.textMuted, fontSize: 12)),
                                    const SizedBox(height: 8),
                                    LinearProgressIndicator(value: pct / 100.0, minHeight: 6, backgroundColor: p.border, valueColor: AlwaysStoppedAnimation(sc)),
                                    const SizedBox(height: 8),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text('${a['submitted_count']}/${a['assigned_count']} ($pct%) • ${a['xp_reward'] ?? 60} XP', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 11.5)),
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            IconButton(tooltip: 'Evaluate Submissions', visualDensity: VisualDensity.compact, icon: Icon(Icons.fact_check_outlined, size: 18, color: p.primary), onPressed: () => _openSubmissionsAndEvaluate(a)),
                                            IconButton(tooltip: 'Edit Assignment', visualDensity: VisualDensity.compact, icon: Icon(Icons.edit_outlined, size: 18, color: p.text), onPressed: () => _openCreateOrEditDialog(existing: a)),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      );
                    },
                  )
                else
                  Column(
                    children: _items.map((a) {
                      final st = (a['computed_status'] ?? 'in_progress').toString();
                      final pct = (a['progress_pct'] as num?)?.toInt() ?? 0;
                      Color sc = p.primary;
                      if (st == 'completed') sc = p.success;
                      if (st == 'overdue') sc = p.danger;
                      if (st == 'not_started' || st == 'draft') sc = p.warning;

                      return Card(
                        color: p.surface,
                        elevation: 0,
                        margin: const EdgeInsets.only(bottom: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Checkbox(
                                    value: _selectedIds.contains(a['id'].toString()),
                                    onChanged: (v) => setState(() => v == true ? _selectedIds.add(a['id'].toString()) : _selectedIds.remove(a['id'].toString())),
                                  ),
                                  Container(
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(color: p.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                                    child: Icon(Icons.assignment_rounded, color: p.primary, size: 20),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(a['title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14.5)),
                                        const SizedBox(height: 3),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          children: [
                                            LmsStatusBadge(a['assignment_type']?.toString() ?? 'ASSIGNMENT', p.primary),
                                            LmsStatusBadge(a['requirement_type']?.toString().toUpperCase() ?? 'MANDATORY', p.purple),
                                            Text('${a['course_title']} • ${a['subject_name']} • ${a['class_name']}${a['section_name'] != null ? ' - ${a['section_name']}' : ''}', style: TextStyle(color: p.textMuted, fontSize: 12)),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  LmsStatusBadge('${a['xp_reward'] ?? 60} XP', p.xpGold, icon: Icons.star_rounded),
                                  const SizedBox(width: 8),
                                  LmsStatusBadge(st.replaceAll('_', ' ').toUpperCase(), sc),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 16,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                alignment: WrapAlignment.spaceBetween,
                                children: [
                                  SizedBox(
                                    width: 240,
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: ClipRRect(
                                            borderRadius: BorderRadius.circular(6),
                                            child: LinearProgressIndicator(value: pct / 100.0, minHeight: 7, backgroundColor: p.border, valueColor: AlwaysStoppedAnimation(sc)),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Text('${a['submitted_count']}/${a['assigned_count']} ($pct%)', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12)),
                                      ],
                                    ),
                                  ),
                                  Text('Due: ${a['due_date'] ?? 'No deadline'}  •  Max Marks: ${a['max_marks'] ?? 100}', style: TextStyle(color: p.textMuted, fontSize: 12, fontWeight: FontWeight.w600)),
                                  Wrap(
                                    spacing: 4,
                                    children: [
                                      IconButton(tooltip: 'Evaluate Submissions', icon: Icon(Icons.fact_check_outlined, size: 19, color: p.primary), onPressed: () => _openSubmissionsAndEvaluate(a)),
                                      IconButton(tooltip: 'Edit Assignment', icon: Icon(Icons.edit_outlined, size: 19, color: p.text), onPressed: () => _openCreateOrEditDialog(existing: a)),
                                      if (widget.onOpenAssignmentReports != null)
                                        IconButton(tooltip: 'View Analytics', icon: Icon(Icons.bar_chart_rounded, size: 19, color: p.teal), onPressed: widget.onOpenAssignmentReports),
                                      PopupMenuButton<String>(
                                        onSelected: (op) async {
                                          final aid = a['id'].toString();
                                          try {
                                            if (op == 'duplicate') await _api.runWorkAssignmentOp('duplicate', payload: {'work_item_id': aid});
                                            if (op == 'publish') await _api.runWorkAssignmentOp('transition', payload: {'work_item_id': aid, 'publication_status': 'published'});
                                            if (op == 'archive') await _api.runWorkAssignmentOp('transition', payload: {'work_item_id': aid, 'publication_status': 'archived'});
                                            if (op == 'delete') await _api.runWorkAssignmentOp('delete', payload: {'work_item_id': aid});
                                            _load();
                                          } catch (e) {
                                            if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
                                          }
                                        },
                                        itemBuilder: (_) => const [
                                          PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
                                          PopupMenuItem(value: 'publish', child: Text('Publish Now')),
                                          PopupMenuItem(value: 'archive', child: Text('Archive')),
                                          PopupMenuItem(value: 'delete', child: Text('Delete (if no submissions)')),
                                        ],
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                const SizedBox(height: 12),
                LmsServerPaginationBar(
                  page: _page,
                  totalPages: _totalPages,
                  totalCount: _totalCount,
                  visibleCount: _items.length,
                  pageSize: 12,
                  itemLabel: 'assignments',
                  onPageChanged: (pg) { setState(() => _page = pg); _load(); },
                ),
              ],
            );

            if (wide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 262, child: sidebar),
                  const SizedBox(width: 16),
                  Expanded(child: mainList),
                ],
              );
            }
            return Column(children: [sidebar, const SizedBox(height: 14), mainList]);
          },
        ),
      ],
    );
  }
}
