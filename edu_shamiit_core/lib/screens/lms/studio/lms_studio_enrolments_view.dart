import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import '../services/lms_api_service.dart';
import '../widgets/lms_palette.dart';
import 'lms_studio_shared_widgets.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
/// Module 3: Complete Enterprise Enrolments Management Screen.
/// Supports KPIs, Scope Tabs, Filter Sidebar, Bulk Actions, CSV/XLSX Import & Export,
/// Individual / Class-Section / Auto-Enrolment Rules & Course Transfer.
class StudioEnrolmentsView extends StatefulWidget {
  final Map<String, dynamic> filters;
  final void Function(String studentId)? onInspectStudentProgress;

  const StudioEnrolmentsView({
    super.key,
    required this.filters,
    this.onInspectStudentProgress,
  });

  @override
  State<StudioEnrolmentsView> createState() => _StudioEnrolmentsViewState();
}

class _StudioEnrolmentsViewState extends State<StudioEnrolmentsView> {
  final LmsApiService _api = LmsApiService.instance;
  final TextEditingController _searchCtrl = TextEditingController();

  bool _loading = true;
  String _scope = 'all';
  int _page = 1;
  int _totalPages = 1;
  int _totalCount = 0;
  String _sortBy = 'enrolled_at';
  bool _sortAsc = false;

  String? _session;
  String? _courseId;
  String? _subjectId;
  String? _classId;
  String? _sectionId;
  String? _statusFilter;
  String? _typeFilter;
  String? _visibilityFilter;

  Map<String, dynamic> _kpis = {};
  List<Map<String, dynamic>> _rows = [];
  final Set<String> _selectedIds = {};

  static const _scopeTabs = [
    ('all', 'All Enrolments'),
    ('by_course', 'By Course'),
    ('by_class', 'By Class/Section'),
    ('by_student', 'By Student'),
    ('pending', 'Pending Requests'),
    ('manual', 'Manual Enrolments'),
    ('completed', 'Completed'),
    ('history', 'Enrolment History'),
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
      final res = await _api.runEnrolmentsOp('list', payload: {
        'scope': _scope,
        'page': _page,
        'page_size': 15,
        'sort_by': _sortBy,
        'sort_dir': _sortAsc ? 'ASC' : 'DESC',
        'sort_order': _sortAsc ? 'ASC' : 'DESC',
        if (_searchCtrl.text.trim().isNotEmpty) 'search': _searchCtrl.text.trim(),
        if (_session != null) 'academic_session': _session,
        if (_courseId != null) 'course_id': _courseId,
        if (_subjectId != null) 'subject_id': _subjectId,
        if (_classId != null) 'class_id': _classId,
        if (_sectionId != null) 'section_id': _sectionId,
        if (_statusFilter != null) 'status': _statusFilter,
        if (_typeFilter != null) 'enrollment_type': _typeFilter,
        if (_visibilityFilter != null) 'visibility': _visibilityFilter,
      });
      if (!mounted) return;
      setState(() {
        _kpis = Map<String, dynamic>.from(res['kpis'] as Map? ?? {});
        _rows = ((res['enrolments'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _totalCount = (res['total_count'] as num?)?.toInt() ?? _rows.length;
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

  Future<void> _importSpreadsheet() async {
    final p = LmsPalette.of(context);
    final courses = _flt('courses');
    if (courses.isEmpty) return;
    String targetCourse = _courseId ?? courses.first['id'].toString();

    final picked = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['csv', 'xlsx'], withData: true);
    if (picked == null || picked.files.single.bytes == null || !mounted) return;
    final file = picked.files.single;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: p.surface,
        title: const Text('Import Learner Enrolments'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('File: ${file.name} (${(file.size / 1024).toStringAsFixed(1)} KB)\nColumns supported: admission_number, email, or student_name.', style: TextStyle(color: p.textMuted, fontSize: 12.5)),
            const SizedBox(height: 12),
            AppSearchableDropdownFormField<String>.fromMenuItems(
              key: ValueKey('imp_c_$targetCourse'),
              initialValue: targetCourse,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Target Course *', border: OutlineInputBorder()),
              items: courses.map((cr) => DropdownMenuItem(value: cr['id'].toString(), child: Text(cr['title'].toString(), overflow: TextOverflow.ellipsis))).toList(),
              onChanged: (v) { if (v != null) targetCourse = v; },
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(c, true), style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white), child: const Text('Validate & Import')),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      final res = await _api.importEnrolmentsSpreadsheet(targetCourse, file.bytes!, file.name);
      if (!mounted) return;
      final failed = (res['failed_rows'] as List?) ?? [];
      await showDialog(
        context: context,
        builder: (rc) => AlertDialog(
          backgroundColor: p.surface,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: const Text('Import Summary'),
          content: SizedBox(
            width: math.min(460.0, MediaQuery.sizeOf(rc).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Processed Rows: ${res['total_rows']}'),
                  Text('Newly Enrolled: ${res['enrolled_count']}', style: TextStyle(color: p.success, fontWeight: FontWeight.w800)),
                  Text('Duplicates Skipped: ${res['duplicate_count']}', style: TextStyle(color: p.warning, fontWeight: FontWeight.w700)),
                  Text('Failed Rows: ${res['failed_count']}', style: TextStyle(color: p.danger, fontWeight: FontWeight.w700)),
                  if (failed.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 140,
                      child: ListView(
                        children: failed.map((f) => Text('Row ${(f as Map)['row']}: ${f['identifier']} — ${f['reason']}', style: TextStyle(color: p.danger, fontSize: 12))).toList(),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [ElevatedButton(onPressed: () => Navigator.pop(rc), child: const Text('Close'))],
        ),
      );
      _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  Future<void> _openEnrolDialog() async {
    final p = LmsPalette.of(context);
    final courses = _flt('courses');
    final classes = _flt('classes');
    final sections = _flt('sections');
    if (courses.isEmpty) return;

    String targetCourse = _courseId ?? courses.first['id'].toString();
    String? classId;
    String? sectionId;
    List<Map<String, dynamic>> students = [];
    final Set<String> chosen = {};
    bool loadingSt = true;

    await showDialog(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (ctx, setSt) {
          if (loadingSt) {
            _api.runEnrolmentsOp('list_students', payload: {'class_id': classId, 'section_id': sectionId}).then((r) {
              if (!ctx.mounted) return;
              setSt(() {
                students = ((r['students'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
                loadingSt = false;
              });
            });
          }
          final availSecs = classId == null ? sections : sections.where((s) => s['class_id']?.toString() == classId).toList();

          return AlertDialog(
            backgroundColor: p.surface,
            insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Text('Enrol Students in Course', style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
            content: SizedBox(
              width: math.min(580.0, MediaQuery.sizeOf(ctx).width - 80),
              height: math.min(430.0, MediaQuery.sizeOf(ctx).height * 0.68),
              child: Column(
                children: [
                  AppSearchableDropdownFormField<String>.fromMenuItems(
                    key: ValueKey('enr_dlg_c_$targetCourse'),
                    initialValue: targetCourse,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Select Course *', border: OutlineInputBorder()),
                    items: courses.map((cr) => DropdownMenuItem(value: cr['id'].toString(), child: Text(cr['title'].toString(), overflow: TextOverflow.ellipsis))).toList(),
                    onChanged: (v) { if (v != null) setSt(() => targetCourse = v); },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                          key: ValueKey('enr_dlg_cl_${classId ?? 'all'}'),
                          initialValue: classId,
                          isDense: true,
                          allowClear: true,
                          decoration: const InputDecoration(labelText: 'Class', border: OutlineInputBorder()),
                          items: [const DropdownMenuItem(value: null, child: Text('All Classes')), ...classes.map((cl) => DropdownMenuItem(value: cl['id'].toString(), child: Text(cl['name'].toString())))],
                          onChanged: (v) => setSt(() { classId = v; sectionId = null; loadingSt = true; }),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: AppSearchableDropdownFormField<String?>.fromMenuItems(
                          key: ValueKey('enr_dlg_sec_${classId ?? 'all'}_${sectionId ?? 'all'}'),
                          initialValue: sectionId,
                          isDense: true,
                          allowClear: true,
                          decoration: const InputDecoration(labelText: 'Section', border: OutlineInputBorder()),
                          items: [const DropdownMenuItem(value: null, child: Text('All Sections')), ...availSecs.map((sc) => DropdownMenuItem(value: sc['id'].toString(), child: Text(sc['name'].toString())))],
                          onChanged: (v) => setSt(() { sectionId = v; loadingSt = true; }),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: classId == null
                            ? null
                            : () async {
                                final r = await _api.runEnrolmentsOp('enroll_class_section', payload: {'course_id': targetCourse, 'class_id': classId, 'section_id': sectionId});
                                if (!ctx.mounted) return;
                                Navigator.pop(ctx);
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Auto-enrolled ${r['enrolled_count']} learners!')));
                                _load();
                              },
                        style: ElevatedButton.styleFrom(backgroundColor: p.success, foregroundColor: Colors.white),
                        child: const Text('Enrol Class'),
                      ),
                    ],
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
                                value: chosen.contains(sid),
                                onChanged: (v) => setSt(() => v == true ? chosen.add(sid) : chosen.remove(sid)),
                                title: Text(st['full_name']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w600)),
                                subtitle: Text('${st['admission_number']} • ${st['class_name']} ${st['section_name']}'),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: chosen.isEmpty
                    ? null
                    : () async {
                        await _api.runEnrolmentsOp('enroll_students', payload: {'course_id': targetCourse, 'student_ids': chosen.toList(), 'enrollment_type': 'manual'});
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        _load();
                      },
                style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
                child: Text('Enrol Selected (${chosen.length})'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _transferCourseDialog(Map<String, dynamic> row) async {
    final p = LmsPalette.of(context);
    final courses = _flt('courses');
    String targetCourse = courses.first['id'].toString();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: p.surface,
        title: Text('Transfer ${row['student_name']}'),
        content: AppSearchableDropdownFormField<String>.fromMenuItems(
          key: ValueKey('tr_c_$targetCourse'),
          initialValue: targetCourse,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Destination Course *', border: OutlineInputBorder()),
          items: courses.map((cr) => DropdownMenuItem(value: cr['id'].toString(), child: Text(cr['title'].toString(), overflow: TextOverflow.ellipsis))).toList(),
          onChanged: (v) { if (v != null) targetCourse = v; },
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(c, true), child: const Text('Transfer Course')),
        ],
      ),
    );
    if (ok == true) {
      await _api.runEnrolmentsOp('transfer_course', payload: {'enrolment_id': row['id'], 'new_course_id': targetCourse});
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final courses = _flt('courses');
    final subjects = _flt('subjects');
    final classes = _flt('classes');
    final sections = _flt('sections');
    final sessions = _flt('academic_sessions');
    final filteredSecs = _classId == null ? sections : sections.where((s) => s['class_id']?.toString() == _classId).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LmsStudioKpiStrip(
          items: [
            LmsKpiItem(icon: Icons.groups_rounded, value: '${_kpis['total_enrolled'] ?? 0}', label: 'Total Enrolled', color: p.purple, onTap: () { setState(() { _statusFilter = null; _page = 1; }); _load(); }),
            LmsKpiItem(icon: Icons.check_circle_rounded, value: '${_kpis['active_count'] ?? 0}', label: 'Active', color: p.success, onTap: () { setState(() { _statusFilter = 'active'; _page = 1; }); _load(); }),
            LmsKpiItem(icon: Icons.hourglass_top_rounded, value: '${_kpis['pending_count'] ?? 0}', label: 'Pending', color: p.primary, onTap: () { setState(() { _statusFilter = 'pending'; _page = 1; }); _load(); }),
            LmsKpiItem(icon: Icons.pause_circle_rounded, value: '${_kpis['suspended_count'] ?? 0}', label: 'Suspended', color: p.warning, onTap: () { setState(() { _statusFilter = 'suspended'; _page = 1; }); _load(); }),
            LmsKpiItem(icon: Icons.cancel_rounded, value: '${_kpis['removed_count'] ?? 0}', label: 'Removed', color: p.danger, onTap: () { setState(() { _statusFilter = 'removed'; _page = 1; }); _load(); }),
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
                runSpacing: 8,
                children: [
                  if (_selectedIds.isNotEmpty)
                    PopupMenuButton<String>(
                      onSelected: (st) async {
                        await _api.runEnrolmentsOp('bulk_status', payload: {'enrolment_ids': _selectedIds.toList(), 'status': st});
                        _load();
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'active', child: Text('Activate Selected')),
                        PopupMenuItem(value: 'completed', child: Text('Mark Completed')),
                        PopupMenuItem(value: 'suspended', child: Text('Suspend Selected')),
                        PopupMenuItem(value: 'removed', child: Text('Remove Selected')),
                      ],
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(color: p.surfaceAlt, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.primary)),
                        child: Text('Bulk (${_selectedIds.length}) ▾', style: TextStyle(color: p.primary, fontWeight: FontWeight.w700, fontSize: 12.5)),
                      ),
                    ),
                  OutlinedButton.icon(
                    onPressed: _importSpreadsheet,
                    icon: const Icon(Icons.upload_file_rounded, size: 17),
                    label: const Text('Import Enrolments'),
                  ),
                  LmsExportDropdownButton(
                    label: 'Export',
                    onExportXlsx: () => _api.exportEnrolments('xlsx', courseId: _courseId, status: _statusFilter),
                    onExportCsv: () => _api.exportEnrolments('csv', courseId: _courseId, status: _statusFilter),
                  ),
                  ElevatedButton.icon(
                    onPressed: _openEnrolDialog,
                    style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
                    icon: const Icon(Icons.person_add_rounded, size: 17),
                    label: const Text('Enrol Student'),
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
                            _session = null;
                            _courseId = null;
                            _subjectId = null;
                            _classId = null;
                            _sectionId = null;
                            _statusFilter = null;
                            _typeFilter = null;
                            _visibilityFilter = null;
                            _page = 1;
                          });
                          _load();
                        },
                        child: const Text('Reset All'),
                      ),
                    ],
                  ),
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
                  Text('Enrolment Status', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
                  for (final s in [('active', 'Active'), ('pending', 'Pending'), ('suspended', 'Suspended'), ('completed', 'Completed'), ('removed', 'Removed')])
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _statusFilter == s.$1,
                      onChanged: (_) { setState(() { _statusFilter = _statusFilter == s.$1 ? null : s.$1; _page = 1; }); _load(); },
                      title: Text(s.$2, style: TextStyle(color: p.text, fontSize: 12)),
                    ),
                  const SizedBox(height: 6),
                  Text('Enrolment Type', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
                  for (final et in [('automatic', 'Automatic'), ('manual', 'Manual'), ('bulk_import', 'Bulk Import')])
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _typeFilter == et.$1,
                      onChanged: (_) { setState(() { _typeFilter = _typeFilter == et.$1 ? null : et.$1; _page = 1; }); _load(); },
                      title: Text(et.$2, style: TextStyle(color: p.text, fontSize: 12)),
                    ),
                ],
              ),
            );

            final mainTable = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _searchCtrl,
                  onSubmitted: (_) { setState(() => _page = 1); _load(); },
                  decoration: InputDecoration(
                    hintText: 'Search enrolled students by name, admission no. or course...',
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
                else if (_rows.isEmpty)
                  Card(color: p.surface, child: const Padding(padding: EdgeInsets.all(28), child: Center(child: Text('No enrolments matched your filters.'))))
                else
                  Container(
                    width: double.infinity,
                    decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Builder(builder: (context) {
                        const colKeys = [null, 'student_name', 'course_title', 'class_name', 'enrollment_type', 'completion_pct', 'status', null];
                        final sIdx = colKeys.indexOf(_sortBy);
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
                              value: _rows.isNotEmpty &&
                                      _rows.every((x) =>
                                          _selectedIds.contains(x['id'].toString()))
                                  ? true
                                  : (_rows.any((x) =>
                                          _selectedIds.contains(x['id'].toString()))
                                      ? null
                                      : false),
                              onChanged: (_) {
                                final allSel = _rows.isNotEmpty &&
                                    _rows.every((x) =>
                                        _selectedIds.contains(x['id'].toString()));
                                setState(() {
                                  if (allSel) {
                                    _selectedIds.removeAll(
                                        _rows.map((x) => x['id'].toString()));
                                  } else {
                                    _selectedIds.addAll(
                                        _rows.map((x) => x['id'].toString()));
                                  }
                                });
                              },
                            ),
                          ),
                          DataColumn(onSort: (_, __) => toggleSort('student_name'), label: const Text('Student Details')),
                          DataColumn(onSort: (_, __) => toggleSort('course_title'), label: const Text('Course / Subject')),
                          DataColumn(onSort: (_, __) => toggleSort('class_name'), label: const Text('Class / Section')),
                          DataColumn(onSort: (_, __) => toggleSort('enrollment_type'), label: const Text('Type')),
                          DataColumn(numeric: true, onSort: (_, __) => toggleSort('completion_pct'), label: const Text('Progress')),
                          DataColumn(onSort: (_, __) => toggleSort('status'), label: const Text('Status')),
                          const DataColumn(label: Text('Actions')),
                        ],
                        rows: _rows.map((e) {
                          final eid = e['id'].toString();
                          final pct = (e['completion_pct'] as num?)?.toInt() ?? 0;
                          final st = (e['status'] ?? 'active').toString().toLowerCase();
                          final sc = st == 'completed' || st == 'active' ? p.success : (st == 'suspended' ? p.warning : p.danger);

                          return DataRow(
                            cells: [
                              DataCell(
                                Checkbox(
                                  value: _selectedIds.contains(eid),
                                  onChanged: (v) => setState(() => v == true ? _selectedIds.add(eid) : _selectedIds.remove(eid)),
                                ),
                              ),
                              DataCell(
                                Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(e['student_name']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
                                    Text('Adm. No: ${e['admission_number']}', style: TextStyle(color: p.textMuted, fontSize: 11)),
                                  ],
                                ),
                              ),
                              DataCell(
                                Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(e['course_title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
                                    Text(e['subject_name']?.toString() ?? '', style: TextStyle(color: p.primary, fontSize: 11)),
                                  ],
                                ),
                              ),
                              DataCell(Text('${e['class_name']} - ${e['section_name']}', style: TextStyle(color: p.text, fontSize: 12.5))),
                              DataCell(LmsStatusBadge((e['enrollment_type'] ?? 'manual').toString().toUpperCase(), p.primary)),
                              DataCell(
                                SizedBox(
                                  width: 110,
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('$pct%', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 11.5)),
                                      const SizedBox(height: 3),
                                      ClipRRect(borderRadius: BorderRadius.circular(5), child: LinearProgressIndicator(value: pct / 100.0, minHeight: 5, backgroundColor: p.border, valueColor: AlwaysStoppedAnimation(pct >= 100 ? p.success : p.primary))),
                                    ],
                                  ),
                                ),
                              ),
                              DataCell(LmsStatusBadge(st.toUpperCase(), sc)),
                              DataCell(
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (widget.onInspectStudentProgress != null)
                                      IconButton(tooltip: 'View Learning Progress', icon: Icon(Icons.bar_chart_rounded, size: 18, color: p.primary), onPressed: () => widget.onInspectStudentProgress!(e['student_id'].toString())),
                                    IconButton(tooltip: 'Transfer Course', icon: Icon(Icons.swap_horiz_rounded, size: 18, color: p.teal), onPressed: () => _transferCourseDialog(e)),
                                    PopupMenuButton<String>(
                                      onSelected: (v) async {
                                        if (v == 'remove') {
                                          await _api.runEnrolmentsOp('remove_enrolment', payload: {'enrolment_id': eid});
                                        } else {
                                          await _api.runEnrolmentsOp('update_status', payload: {'enrolment_id': eid, 'status': v});
                                        }
                                        _load();
                                      },
                                      itemBuilder: (_) => const [
                                        PopupMenuItem(value: 'active', child: Text('Set Active')),
                                        PopupMenuItem(value: 'completed', child: Text('Mark Completed')),
                                        PopupMenuItem(value: 'suspended', child: Text('Suspend Access')),
                                        PopupMenuItem(value: 'remove', child: Text('Remove from Course')),
                                      ],
                                    ),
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
                  visibleCount: _rows.length,
                  pageSize: 15,
                  itemLabel: 'enrolments',
                  onPageChanged: (pg) { setState(() => _page = pg); _load(); },
                ),
              ],
            );

            if (wide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 248, child: sidebar),
                  const SizedBox(width: 16),
                  Expanded(child: mainTable),
                ],
              );
            }
            return Column(children: [sidebar, const SizedBox(height: 14), mainTable]);
          },
        ),
      ],
    );
  }
}
