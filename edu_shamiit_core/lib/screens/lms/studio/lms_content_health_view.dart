import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import '../services/lms_api_service.dart';
import '../widgets/lms_palette.dart';
import 'lms_course_editor_screen.dart';
import 'lms_studio_shared_widgets.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
/// Module 2: Enterprise Overview & Content Health Monitoring Engine
/// Matching Screenshot 2 + deterministic SQL validation rules, interactive charts,
/// pillar scoring, issue reviewer workflow, verified resolution & direct editor deep-links.
class StudioContentHealthView extends StatefulWidget {
  final Map<String, dynamic> filters;
  final String courseRoutePrefix;
  final VoidCallback? onOpenContentLibrary;
  final VoidCallback? onDataChanged;

  const StudioContentHealthView({
    super.key,
    required this.filters,
    this.courseRoutePrefix = '/teacher/lms/courses',
    this.onOpenContentLibrary,
    this.onDataChanged,
  });

  @override
  State<StudioContentHealthView> createState() =>
      _StudioContentHealthViewState();
}

class _StudioContentHealthViewState extends State<StudioContentHealthView> {
  final LmsApiService _api = LmsApiService.instance;
  final _searchCtrl = TextEditingController();

  bool _loading = true;
  String? _error;
  String _tab = 'overview';
  String? _academicSession;
  String? _courseId;
  String? _subjectId;
  int _dateRangeDays = 30;
  bool _showCourseBarChart = false;
  String? _sortBy;
  bool _sortAsc = false;
  final Set<String> _selectedIssueIds = {};

  Map<String, dynamic> _data = {};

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

  Map<String, dynamic> _buildPayload() => {
        'tab': _tab,
        'date_range_days': _dateRangeDays,
        if (_academicSession != null) 'academic_session': _academicSession,
        if (_courseId != null) 'course_id': _courseId,
        if (_subjectId != null) 'subject_id': _subjectId,
        if (_searchCtrl.text.trim().isNotEmpty)
          'search': _searchCtrl.text.trim(),
        if (_sortBy != null) 'sort_by': _sortBy,
        if (_sortBy != null) 'sort_dir': _sortAsc ? 'ASC' : 'DESC',
        if (_sortBy != null) 'sort_order': _sortAsc ? 'ASC' : 'DESC',
      };

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await _api.runContentHealthOp('scan_and_overview',
          payload: _buildPayload());
      if (!mounted) return;
      setState(() {
        _data = res;
        _selectedIssueIds.clear();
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

  static String _fmtBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  Future<void> _fixIssue(Map<String, dynamic> issue) async {
    final entityType = issue['entity_type']?.toString() ?? 'course';
    final cid = issue['course_id']?.toString();
    final targetTab = issue['fix_target_tab']?.toString() ?? 'curriculum';

    if (entityType == 'resource' &&
        (cid == null || cid.isEmpty || targetTab == 'resource_library')) {
      widget.onOpenContentLibrary?.call();
      return;
    }

    if (cid != null && cid.isNotEmpty) {
      final initTab = targetTab == 'details' ? 0 : 1;
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => LmsCourseEditorScreen(
            courseId: cid,
            filters: widget.filters,
            courseRoutePrefix: widget.courseRoutePrefix,
            initialTab: initTab,
          ),
        ),
      );
      await _load();
      widget.onDataChanged?.call();
    }
  }

  Future<void> _autoFixIssue(Map<String, dynamic> issue) async {
    try {
      final res = await _api
          .runContentHealthOp('auto_fix', payload: {'issue_id': issue['id']});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(res['message']?.toString() ??
              'Auto-fix applied and re-verified!'),
        ));
      }
      await _load();
      widget.onDataChanged?.call();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(e.toString().replaceFirst('Exception: ', '')),
              backgroundColor: Colors.redAccent),
        );
      }
    }
  }

  Future<void> _markResolved(Map<String, dynamic> issue) async {
    try {
      await _api.runContentHealthOp('mark_resolved',
          payload: {'issue_id': issue['id']});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Verification passed — issue marked Resolved.')));
      }
      _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(e.toString().replaceFirst('Exception: ', '')),
              backgroundColor: Colors.redAccent),
        );
      }
    }
  }

  Future<void> _assignReviewerDialog(List<String> issueIds) async {
    final p = LmsPalette.of(context);
    final instructors = (widget.filters['instructors'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    if (instructors.isEmpty) return;
    String selectedId = instructors.first['id'].toString();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(
            'Assign Reviewer (${issueIds.length} issue${issueIds.length > 1 ? 's' : ''})',
            style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
        content: AppSearchableDropdownFormField<String>.fromMenuItems(
          initialValue: selectedId,
          isExpanded: true,
          decoration: const InputDecoration(
              labelText: 'Select Reviewer / Faculty',
              border: OutlineInputBorder()),
          items: instructors
              .map((ins) => DropdownMenuItem(
                  value: ins['id'].toString(),
                  child: Text(ins['name'].toString())))
              .toList(),
          onChanged: (v) => selectedId = v ?? selectedId,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(c, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: p.primary, foregroundColor: Colors.white),
            child: const Text('Assign'),
          ),
        ],
      ),
    );
    if (ok == true) {
      if (issueIds.length == 1) {
        await _api.runContentHealthOp('assign_reviewer',
            payload: {'issue_id': issueIds.first, 'reviewer_id': selectedId});
      } else {
        await _api.runContentHealthOp('bulk_action', payload: {
          'bulk_op': 'assign',
          'issue_ids': issueIds,
          'reviewer_id': selectedId
        });
      }
      _load();
    }
  }

  Future<void> _ignoreIssueDialog(Map<String, dynamic> issue) async {
    final p = LmsPalette.of(context);
    final ctrl = TextEditingController();
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          backgroundColor: p.surface,
          title: Text('Ignore Health Alert',
              style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
          content: SizedBox(
            width: math.min(440.0, MediaQuery.sizeOf(c).width - 80),
            child: TextField(
              controller: ctrl,
              maxLines: 3,
              decoration: const InputDecoration(
                  labelText: 'Reason for ignoring (required)',
                  border: OutlineInputBorder()),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Cancel')),
            ElevatedButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Ignore Issue')),
          ],
        ),
      );
      if (ok == true && ctrl.text.trim().length >= 3) {
        await _api.runContentHealthOp('ignore_issue',
            payload: {'issue_id': issue['id'], 'reason': ctrl.text.trim()});
        _load();
      }
    } finally {
      ctrl.dispose();
    }
  }

  Future<void> _openRulesDialog() async {
    final p = LmsPalette.of(context);
    final rules = ((_data['rules'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    await showDialog(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          backgroundColor: p.surface,
          title: Text('Configurable Content Validation Rules',
              style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
          content: SizedBox(
            width: math.min(620.0, MediaQuery.sizeOf(ctx).width - 80),
            height: math.min(440.0, MediaQuery.sizeOf(ctx).height * 0.65),
            child: ListView.separated(
              itemCount: rules.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final r = rules[i];
                final active = r['is_active'] == true;
                return SwitchListTile(
                  value: active,
                  title: Text(r['title'].toString(),
                      style: TextStyle(
                          color: p.text,
                          fontWeight: FontWeight.w700,
                          fontSize: 13)),
                  subtitle: Text(
                      '${r['severity'].toString().toUpperCase()} • ${r['pillar']} • -${r['weight_penalty']} pts — ${r['description']}',
                      style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                  onChanged: (v) async {
                    setSt(() => r['is_active'] = v);
                    await _api.runContentHealthOp('update_rule',
                        payload: {'rule_code': r['rule_code'], 'is_active': v});
                  },
                );
              },
            ),
          ),
          actions: [
            ElevatedButton(
              onPressed: () {
                Navigator.pop(c);
                _load();
              },
              style: ElevatedButton.styleFrom(
                  backgroundColor: p.primary, foregroundColor: Colors.white),
              child: const Text('Apply & Re-Scan'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final kpis = Map<String, dynamic>.from(_data['kpis'] as Map? ?? {});
    final issues = ((_data['issues'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final coursesHealth = ((_data['course_health'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final modulesHealth = ((_data['modules_health'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final lessonsHealth = ((_data['lessons_health'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final resourcesHealth = ((_data['resources_health'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final sessions = (widget.filters['academic_sessions'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();
    final courses = (widget.filters['courses'] as List? ?? [])
        .map((e) => (e['id'].toString(), e['title'].toString()))
        .toList();
    final subjects = (widget.filters['subjects'] as List? ?? [])
        .map((e) => (e['id'].toString(), e['name'].toString()))
        .toList();

    final tabs = [
      ('overview', 'Overview'),
      ('courses_health', 'Courses Health (${coursesHealth.length})'),
      ('modules_health', 'Modules Health (${modulesHealth.length})'),
      ('lessons_health', 'Lessons Health (${lessonsHealth.length})'),
      ('resources_health', 'Resource Health (${resourcesHealth.length})'),
      ('critical', 'Critical Issues (${kpis['critical_issues'] ?? 0})'),
      ('warnings', 'Warnings (${kpis['warnings'] ?? 0})'),
      ('review_queue', 'Review Queue (${kpis['under_review_content'] ?? 0})'),
      ('resolved', 'Resolved (${kpis['resolved_issues'] ?? 0})'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. Header + Inline Session/Course/Subject/Date Filters
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: p.border)),
          child: Wrap(
            spacing: 12,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                        color: p.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12)),
                    child: Icon(Icons.health_and_safety_outlined,
                        color: p.primary, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Overview & Content Health',
                            style: TextStyle(
                                color: p.text,
                                fontWeight: FontWeight.w900,
                                fontSize: 17)),
                        Text(
                            'Complete overview of LMS content completion, link validity, file accessibility and quality health.',
                            style: TextStyle(color: p.textMuted, fontSize: 12)),
                      ],
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 150,
                    child:
                        AppSearchableDropdownFormField<String?>.fromMenuItems(
                      key: ValueKey('ch_ses_${_academicSession ?? 'all'}'),
                      initialValue: _academicSession,
                      isDense: true,
                      allowClear: true,
                      decoration: InputDecoration(
                          labelText: 'Session',
                          isDense: true,
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10))),
                      items: [
                        const DropdownMenuItem(
                            value: null, child: Text('All Sessions')),
                        ...sessions.map((s) =>
                            DropdownMenuItem(value: s.$1, child: Text(s.$2)))
                      ],
                      onChanged: (v) {
                        setState(() => _academicSession = v);
                        _load();
                      },
                    ),
                  ),
                  SizedBox(
                    width: 175,
                    child:
                        AppSearchableDropdownFormField<String?>.fromMenuItems(
                      key: ValueKey('ch_crs_${_courseId ?? 'all'}'),
                      initialValue: _courseId,
                      isDense: true,
                      isExpanded: true,
                      allowClear: true,
                      decoration: InputDecoration(
                          labelText: 'Course',
                          isDense: true,
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10))),
                      items: [
                        const DropdownMenuItem(
                            value: null, child: Text('All Courses')),
                        ...courses.map((cr) => DropdownMenuItem(
                            value: cr.$1,
                            child:
                                Text(cr.$2, overflow: TextOverflow.ellipsis)))
                      ],
                      onChanged: (v) {
                        setState(() => _courseId = v);
                        _load();
                      },
                    ),
                  ),
                  SizedBox(
                    width: 160,
                    child:
                        AppSearchableDropdownFormField<String?>.fromMenuItems(
                      key: ValueKey('ch_sub_${_subjectId ?? 'all'}'),
                      initialValue: _subjectId,
                      isDense: true,
                      isExpanded: true,
                      allowClear: true,
                      decoration: InputDecoration(
                          labelText: 'Subject',
                          isDense: true,
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10))),
                      items: [
                        const DropdownMenuItem(
                            value: null, child: Text('All Subjects')),
                        ...subjects.map((s) => DropdownMenuItem(
                            value: s.$1,
                            child: Text(s.$2, overflow: TextOverflow.ellipsis)))
                      ],
                      onChanged: (v) {
                        setState(() => _subjectId = v);
                        _load();
                      },
                    ),
                  ),
                  SizedBox(
                    width: 135,
                    child: AppSearchableDropdownFormField<int>.fromMenuItems(
                      key: ValueKey('ch_days_$_dateRangeDays'),
                      initialValue: _dateRangeDays,
                      isDense: true,
                      decoration: InputDecoration(
                          labelText: 'Date Range',
                          isDense: true,
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10))),
                      items: const [
                        DropdownMenuItem(value: 7, child: Text('Last 7 Days')),
                        DropdownMenuItem(
                            value: 30, child: Text('Last 30 Days')),
                        DropdownMenuItem(
                            value: 90, child: Text('Last 90 Days')),
                      ],
                      onChanged: (v) {
                        if (v != null) {
                          setState(() => _dateRangeDays = v);
                          _load();
                        }
                      },
                    ),
                  ),
                  OutlinedButton.icon(
                      onPressed: _openRulesDialog,
                      icon: const Icon(Icons.tune_rounded, size: 16),
                      label: const Text('Rules')),
                  PopupMenuButton<String>(
                    onSelected: (f) => _api.exportContentHealthReport(f,
                        payload: _buildPayload()),
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                          value: 'pdf',
                          child: ListTile(
                              dense: true,
                              leading:
                                  Icon(Icons.picture_as_pdf_outlined, size: 18),
                              title: Text('Health Report PDF'))),
                      PopupMenuItem(
                          value: 'xlsx',
                          child: ListTile(
                              dense: true,
                              leading: Icon(Icons.table_view_rounded, size: 18),
                              title: Text('Export Excel (.xlsx)'))),
                      PopupMenuItem(
                          value: 'csv',
                          child: ListTile(
                              dense: true,
                              leading: Icon(Icons.download_rounded, size: 18),
                              title: Text('Export CSV (.csv)'))),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: p.border)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.download_rounded, size: 17, color: p.text),
                        const SizedBox(width: 5),
                        Text('Export',
                            style: TextStyle(
                                color: p.text,
                                fontWeight: FontWeight.w700,
                                fontSize: 12.5))
                      ]),
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: _load,
                    style: ElevatedButton.styleFrom(
                        backgroundColor: p.primary,
                        foregroundColor: Colors.white),
                    icon: const Icon(Icons.refresh_rounded, size: 17),
                    label: const Text('Refresh'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 2. 8 Dynamic KPI Cards
        LmsStudioKpiStrip(
          items: [
            LmsKpiItem(
                icon: Icons.folder_outlined,
                value: '${kpis['total_resources'] ?? 0}',
                label: 'Total Resources',
                color: p.primary),
            LmsKpiItem(
                icon: Icons.check_circle_outline,
                value: '${kpis['published_content'] ?? 0}',
                label: 'Published',
                color: p.success),
            LmsKpiItem(
                icon: Icons.edit_note_rounded,
                value: '${kpis['draft_content'] ?? 0}',
                label: 'Drafts',
                color: p.warning),
            LmsKpiItem(
                icon: Icons.play_circle_outline,
                value: '${kpis['total_lessons'] ?? 0}',
                label: 'Total Lessons',
                color: p.purple),
            LmsKpiItem(
                icon: Icons.view_module_outlined,
                value: '${kpis['total_modules'] ?? 0}',
                label: 'Total Modules',
                color: p.info),
            LmsKpiItem(
                icon: Icons.link_rounded,
                value: '${kpis['linked_in_courses'] ?? 0}',
                label: 'Linked in Courses',
                color: p.teal),
            LmsKpiItem(
                icon: Icons.menu_book_outlined,
                value: '${kpis['total_courses'] ?? 0}',
                label: 'Total Courses',
                color: p.primary),
            LmsKpiItem(
                icon: Icons.sd_storage_outlined,
                value: _fmtBytes(
                    (kpis['storage_used_bytes'] as num?)?.toInt() ?? 0),
                label: 'Storage Used',
                color: p.teal),
          ],
        ),
        const SizedBox(height: 14),

        // 3. Health Scope Tabs
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: tabs.map((t) {
              final active = _tab == t.$1;
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(t.$2),
                  selected: active,
                  selectedColor: p.primary,
                  showCheckmark: false,
                  labelStyle: TextStyle(
                      color: active ? Colors.white : p.text,
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5),
                  onSelected: (_) {
                    setState(() => _tab = t.$1);
                    if ([
                      'overview',
                      'critical',
                      'warnings',
                      'review_queue',
                      'resolved'
                    ].contains(t.$1)) {
                      _load();
                    }
                  },
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 14),

        if (_loading && _data.isNotEmpty)
          const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: LinearProgressIndicator(minHeight: 2.5),
          ),
        if (_error != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
                color: p.danger.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.danger)),
            child: Text(_error!,
                style: TextStyle(color: p.danger, fontWeight: FontWeight.w700)),
          )
        else if (_loading && _data.isEmpty)
          const Padding(
              padding: EdgeInsets.all(48),
              child: Center(child: CircularProgressIndicator()))
        else if (_tab == 'overview') ...[
          _buildOverviewAnalyticsGrid(p, kpis),
          const SizedBox(height: 14),
          _buildIssuesTableSection(p, issues),
        ] else if (_tab == 'courses_health')
          _buildEntityHealthTable(
              p, 'Courses Quality Breakdown', coursesHealth, 'course')
        else if (_tab == 'modules_health')
          _buildEntityHealthTable(
              p, 'Modules Structure Breakdown', modulesHealth, 'module')
        else if (_tab == 'lessons_health')
          _buildEntityHealthTable(
              p, 'Lessons Content Health', lessonsHealth, 'lesson')
        else if (_tab == 'resources_health')
          _buildEntityHealthTable(p, 'Resources File & Processing Health',
              resourcesHealth, 'resource')
        else
          _buildIssuesTableSection(p, issues),
      ],
    );
  }

  Widget _buildOverviewAnalyticsGrid(LmsPalette p, Map<String, dynamic> kpis) {
    final typeList = ((_data['content_by_type'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final pubList = ((_data['publication_status'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final pillars = ((_data['pillars'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final trend = ((_data['usage_trend'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final courseHealth = ((_data['course_health'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final insights = ((_data['insights'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final alerts = ((_data['alerts'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    final typePalette = [
      p.primary,
      p.purple,
      p.success,
      p.teal,
      p.warning,
      p.info,
      p.textMuted
    ];
    final pubColors = {
      'published': p.success,
      'draft': p.warning,
      'under_review': p.primary,
      'archived': p.purple
    };
    final healthScore = (kpis['health_score'] as num?)?.toInt() ?? 100;

    return Column(
      children: [
        // Row 1: Content by Type Donut | Publication Status Donut | Content Health Score Gauge + Pillars
        LayoutBuilder(
          builder: (ctx, c) {
            final isWide = c.maxWidth >= 960;
            final card1 = LmsDonutChartCard(
              title: 'Content by Type',
              centerPrimary: '${kpis['total_resources'] ?? 0}',
              centerSecondary: 'Resources',
              segments: List.generate(typeList.length, (i) {
                final t = typeList[i];
                return LmsDonutSegment(
                  key: t['type']?.toString() ?? '',
                  label: t['type']?.toString().toUpperCase() ?? 'OTHER',
                  value: (t['count'] as num?)?.toDouble() ?? 0,
                  color: typePalette[i % typePalette.length],
                );
              }),
              onSegmentTap: (_) => widget.onOpenContentLibrary?.call(),
            );
            final card2 = LmsDonutChartCard(
              title: 'Content Publication Status',
              centerPrimary: '${kpis['total_resources'] ?? 0}',
              centerSecondary: 'Resources',
              segments: pubList.map((e) {
                final st = e['status']?.toString() ?? 'draft';
                return LmsDonutSegment(
                  key: st,
                  label: e['label']?.toString() ?? st,
                  value: (e['count'] as num?)?.toDouble() ?? 0,
                  color: pubColors[st] ?? p.primary,
                );
              }).toList(),
              onSegmentTap: (st) {
                if (st == 'under_review') {
                  setState(() => _tab = 'review_queue');
                  _load();
                } else {
                  widget.onOpenContentLibrary?.call();
                }
              },
            );
            final card3 = Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: p.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Content Health Score',
                          style: TextStyle(
                              color: p.text,
                              fontWeight: FontWeight.w800,
                              fontSize: 14.5)),
                      LmsStatusBadge(
                        healthScore >= 85
                            ? 'Healthy'
                            : (healthScore >= 65 ? 'Moderate' : 'Needs Action'),
                        healthScore >= 85
                            ? p.success
                            : (healthScore >= 65 ? p.warning : p.danger),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      SizedBox(
                        width: 112,
                        height: 82,
                        child: CustomPaint(
                          painter: _HealthGaugePainter(
                            pct: healthScore / 100.0,
                            trackColor: p.surfaceAlt,
                            arcColor: healthScore >= 85
                                ? p.success
                                : (healthScore >= 65 ? p.warning : p.danger),
                          ),
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 18),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('$healthScore%',
                                      style: TextStyle(
                                          color: p.text,
                                          fontWeight: FontWeight.w900,
                                          fontSize: 20)),
                                  Text(healthScore >= 85 ? 'Healthy' : 'Review',
                                      style: TextStyle(
                                          color: p.success,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 10.5)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          children: pillars.map((pl) {
                            final sc = (pl['score'] as num?)?.toInt() ?? 100;
                            final clr = sc >= 85
                                ? p.success
                                : (sc >= 65 ? p.warning : p.danger);
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 5),
                              child: Row(
                                children: [
                                  Icon(
                                      sc >= 85
                                          ? Icons.check_circle_rounded
                                          : Icons.warning_amber_rounded,
                                      size: 14,
                                      color: clr),
                                  const SizedBox(width: 6),
                                  Expanded(
                                      child: Text(pl['label']?.toString() ?? '',
                                          style: TextStyle(
                                              color: p.text,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600),
                                          overflow: TextOverflow.ellipsis)),
                                  Text('$sc%',
                                      style: TextStyle(
                                          color: p.text,
                                          fontWeight: FontWeight.w800,
                                          fontSize: 11.5)),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );

            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: card1),
                  const SizedBox(width: 12),
                  Expanded(child: card2),
                  const SizedBox(width: 12),
                  Expanded(child: card3),
                ],
              );
            }
            return Column(children: [
              card1,
              const SizedBox(height: 12),
              card2,
              const SizedBox(height: 12),
              card3
            ]);
          },
        ),
        const SizedBox(height: 14),

        // Row 2: Content Usage Trend | Health Insights | Content Alerts
        LayoutBuilder(
          builder: (ctx, c) {
            final isWide = c.maxWidth >= 960;
            final leftChart = Column(
              children: [
                if (_showCourseBarChart)
                  LmsBarChartCard(
                    title: 'Health Score by Course',
                    suffix: '%',
                    bars: courseHealth
                        .take(6)
                        .map((ch) => {
                              'label':
                                  ch['title']?.toString().split(' ').first ??
                                      'Course',
                              'value':
                                  (ch['health_score'] as num?)?.toDouble() ??
                                      100,
                              'color': ((ch['health_score'] as num?)?.toInt() ??
                                          100) >=
                                      85
                                  ? p.success
                                  : p.warning,
                            })
                        .toList(),
                  )
                else
                  LmsTrendLineChartCard(
                    title: 'Content Usage Trend (Last $_dateRangeDays Days)',
                    suffix: '',
                    points: trend
                        .map((pt) =>
                            {'label': pt['label'], 'value': pt['views']})
                        .toList(),
                  ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () => setState(
                        () => _showCourseBarChart = !_showCourseBarChart),
                    icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                    label: Text(_showCourseBarChart
                        ? 'Switch to Usage Trend'
                        : 'Compare Course Health Scores'),
                  ),
                ),
              ],
            );

            final insightsCard = Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: p.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.lightbulb_outline_rounded,
                          color: p.primary, size: 18),
                      const SizedBox(width: 6),
                      Text('Content Health Insights',
                          style: TextStyle(
                              color: p.text,
                              fontWeight: FontWeight.w800,
                              fontSize: 14.5)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ...insights.map((ins) {
                    final sev = ins['severity']?.toString() ?? 'info';
                    final clr = sev == 'success'
                        ? p.success
                        : (sev == 'critical'
                            ? p.danger
                            : (sev == 'warning' ? p.warning : p.info));
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                              sev == 'success'
                                  ? Icons.check_circle_rounded
                                  : Icons.warning_amber_rounded,
                              color: clr,
                              size: 16),
                          const SizedBox(width: 8),
                          Expanded(
                              child: Text(ins['text']?.toString() ?? '',
                                  style: TextStyle(
                                      color: p.text, fontSize: 12.5))),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            );

            final alertsCard = Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: p.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.notifications_active_outlined,
                              color: p.danger, size: 18),
                          const SizedBox(width: 6),
                          Text('Content Alerts (${alerts.length})',
                              style: TextStyle(
                                  color: p.text,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14.5)),
                        ],
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() => _tab = 'critical');
                          _load();
                        },
                        child: const Text('View All'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (alerts.isEmpty)
                    Text('Zero open content alerts detected.',
                        style: TextStyle(
                            color: p.success,
                            fontWeight: FontWeight.w600,
                            fontSize: 12.5))
                  else
                    ...alerts.take(5).map((al) {
                      final sev = al['severity']?.toString() ?? 'warning';
                      final clr = sev == 'critical'
                          ? p.danger
                          : (sev == 'warning' ? p.warning : p.info);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () {
                            setState(() => _tab =
                                sev == 'critical' ? 'critical' : 'warnings');
                            _load();
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                                color: clr.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(8)),
                            child: Row(
                              children: [
                                Icon(Icons.error_outline_rounded,
                                    size: 15, color: clr),
                                const SizedBox(width: 8),
                                Expanded(
                                    child: Text(al['label']?.toString() ?? '',
                                        style: TextStyle(
                                            color: p.text,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600),
                                        overflow: TextOverflow.ellipsis)),
                                LmsStatusBadge('${al['count'] ?? 0}', clr),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                ],
              ),
            );

            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 4, child: leftChart),
                  const SizedBox(width: 12),
                  Expanded(flex: 4, child: insightsCard),
                  const SizedBox(width: 12),
                  Expanded(flex: 4, child: alertsCard),
                ],
              );
            }
            return Column(children: [
              leftChart,
              const SizedBox(height: 12),
              insightsCard,
              const SizedBox(height: 12),
              alertsCard
            ]);
          },
        ),
      ],
    );
  }

  Widget _buildIssuesTableSection(
      LmsPalette p, List<Map<String, dynamic>> issues) {
    final allChecked = issues.isNotEmpty &&
        issues.every((e) => _selectedIssueIds.contains(e['id'].toString()));
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Detected Content Health Issues (${issues.length})',
                  style: TextStyle(
                      color: p.text,
                      fontWeight: FontWeight.w800,
                      fontSize: 15)),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  SizedBox(
                    width: 240,
                    child: TextField(
                      controller: _searchCtrl,
                      onSubmitted: (_) => _load(),
                      decoration: InputDecoration(
                        hintText: 'Search issues or entity...',
                        isDense: true,
                        prefixIcon: const Icon(Icons.search_rounded, size: 17),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                  if (_selectedIssueIds.isNotEmpty) ...[
                    OutlinedButton.icon(
                      onPressed: () =>
                          _assignReviewerDialog(_selectedIssueIds.toList()),
                      icon:
                          const Icon(Icons.person_add_alt_1_outlined, size: 16),
                      label: Text('Assign (${_selectedIssueIds.length})'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        await _api.runContentHealthOp('bulk_action', payload: {
                          'bulk_op': 'review',
                          'issue_ids': _selectedIssueIds.toList()
                        });
                        if (mounted) setState(() => _selectedIssueIds.clear());
                        _load();
                      },
                      icon: const Icon(Icons.rate_review_outlined, size: 16),
                      label: const Text('Move to Review'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        await _api.runContentHealthOp('bulk_action', payload: {
                          'bulk_op': 'resolve',
                          'issue_ids': _selectedIssueIds.toList()
                        });
                        if (mounted) setState(() => _selectedIssueIds.clear());
                        _load();
                      },
                      icon: const Icon(Icons.verified_outlined, size: 16),
                      label: const Text('Resolve'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        await _api.runContentHealthOp('bulk_action', payload: {
                          'bulk_op': 'ignore',
                          'issue_ids': _selectedIssueIds.toList()
                        });
                        if (mounted) setState(() => _selectedIssueIds.clear());
                        _load();
                      },
                      icon: const Icon(Icons.visibility_off_outlined, size: 16),
                      label: const Text('Ignore'),
                    ),
                  ],
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (issues.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                  child: Text(
                      'No issues found for the current view — content health is clean!',
                      style: TextStyle(
                          color: p.success, fontWeight: FontWeight.w700))),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Builder(builder: (context) {
                const colKeys = [null, 'issue_title', 'severity', 'entity_title', 'course_title', null, 'status', null];
                final sIdx = _sortBy != null ? colKeys.indexOf(_sortBy) : -1;
                void toggleSort(String key) {
                  setState(() {
                    _sortAsc = _sortBy == key ? !_sortAsc : true;
                    _sortBy = key;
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
                      value: allChecked
                          ? true
                          : (issues.any((e) =>
                                  _selectedIssueIds.contains(e['id'].toString()))
                              ? null
                              : false),
                      onChanged: (_) => setState(() {
                        if (allChecked) {
                          _selectedIssueIds
                              .removeAll(issues.map((e) => e['id'].toString()));
                        } else {
                          _selectedIssueIds
                              .addAll(issues.map((e) => e['id'].toString()));
                        }
                      }),
                    ),
                  ),
                  DataColumn(
                      onSort: (_, __) => toggleSort('issue_title'),
                      label: const Text('Issue',
                          style: TextStyle(fontWeight: FontWeight.w800))),
                  DataColumn(
                      onSort: (_, __) => toggleSort('severity'),
                      label: const Text('Severity',
                          style: TextStyle(fontWeight: FontWeight.w800))),
                  DataColumn(
                      onSort: (_, __) => toggleSort('entity_title'),
                      label: const Text('Affected Entity',
                          style: TextStyle(fontWeight: FontWeight.w800))),
                  DataColumn(
                      onSort: (_, __) => toggleSort('course_title'),
                      label: const Text('Course / Module',
                          style: TextStyle(fontWeight: FontWeight.w800))),
                  const DataColumn(
                      label: Text('Assignee',
                          style: TextStyle(fontWeight: FontWeight.w800))),
                  DataColumn(
                      onSort: (_, __) => toggleSort('status'),
                      label: const Text('Status',
                          style: TextStyle(fontWeight: FontWeight.w800))),
                  const DataColumn(
                      label: Text('Actions',
                          style: TextStyle(fontWeight: FontWeight.w800))),
                ],
                rows: issues.map((iss) {
                  final id = iss['id'].toString();
                  final sev = iss['severity']?.toString() ?? 'warning';
                  final sevClr = sev == 'critical'
                      ? p.danger
                      : (sev == 'warning' ? p.warning : p.info);
                  final st = iss['status']?.toString() ?? 'open';
                  final stClr = st == 'resolved'
                      ? p.success
                      : (st == 'in_review'
                          ? p.primary
                          : (st == 'ignored' ? p.textMuted : p.warning));

                  return DataRow(
                    selected: _selectedIssueIds.contains(id),
                    cells: [
                      DataCell(Checkbox(
                        value: _selectedIssueIds.contains(id),
                        onChanged: (v) => setState(() {
                          if (v == true) {
                            _selectedIssueIds.add(id);
                          } else {
                            _selectedIssueIds.remove(id);
                          }
                        }),
                      )),
                      DataCell(SizedBox(
                        width: 240,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(iss['issue_title']?.toString() ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: p.text,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12.5)),
                            Text(iss['recommended_action']?.toString() ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: p.textMuted, fontSize: 11)),
                          ],
                        ),
                      )),
                      DataCell(LmsStatusBadge(sev.toUpperCase(), sevClr)),
                      DataCell(Text(
                          '${iss['entity_type'].toString().toUpperCase()}: ${iss['entity_title']}',
                          style: TextStyle(color: p.text, fontSize: 12))),
                      DataCell(Text(
                          '${iss['course_title']}\n${iss['chapter_title']}',
                          style: TextStyle(color: p.textMuted, fontSize: 11))),
                      DataCell(Text(
                          iss['assignee_name']?.toString() ?? 'Unassigned',
                          style: TextStyle(color: p.textMuted, fontSize: 12))),
                      DataCell(LmsStatusBadge(st.toUpperCase(), stClr)),
                      DataCell(Wrap(
                        spacing: 4,
                        children: [
                          if (const {
                            'LESSON_MISSING_SUMMARY',
                            'LESSON_MISSING_OBJECTIVES',
                            'COURSE_MISSING_OBJECTIVES',
                            'LESSON_UNPUBLISHED_IN_LIVE_COURSE',
                            'RESOURCE_MISSING_METADATA',
                            'RESOURCE_UNUSED_CONTENT'
                          }.contains(iss['rule_code']?.toString()))
                            OutlinedButton.icon(
                              onPressed: () => _autoFixIssue(iss),
                              style: OutlinedButton.styleFrom(
                                  foregroundColor: p.success,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 6)),
                              icon: const Icon(Icons.auto_fix_high_rounded,
                                  size: 14),
                              label: const Text('Auto-Fix',
                                  style: TextStyle(fontSize: 11.5)),
                            ),
                          ElevatedButton.icon(
                            onPressed: () => _fixIssue(iss),
                            style: ElevatedButton.styleFrom(
                                backgroundColor: p.primary,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6)),
                            icon: const Icon(Icons.build_outlined, size: 14),
                            label: const Text('Fix Issue',
                                style: TextStyle(fontSize: 11.5)),
                          ),
                          PopupMenuButton<String>(
                            icon:
                                const Icon(Icons.more_horiz_rounded, size: 18),
                            onSelected: (v) {
                              if (v == 'assign') _assignReviewerDialog([id]);
                              if (v == 'resolve') _markResolved(iss);
                              if (v == 'ignore') _ignoreIssueDialog(iss);
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                  value: 'resolve',
                                  child: ListTile(
                                      dense: true,
                                      leading: Icon(Icons.verified_outlined,
                                          size: 18),
                                      title: Text('Verify & Mark Resolved'))),
                              PopupMenuItem(
                                  value: 'assign',
                                  child: ListTile(
                                      dense: true,
                                      leading: Icon(Icons.person_add_outlined,
                                          size: 18),
                                      title: Text('Assign Reviewer'))),
                              PopupMenuItem(
                                  value: 'ignore',
                                  child: ListTile(
                                      dense: true,
                                      leading: Icon(
                                          Icons.visibility_off_outlined,
                                          size: 18),
                                      title: Text('Ignore with Reason'))),
                            ],
                          ),
                        ],
                      )),
                    ],
                  );
                }).toList(),
              );
              }),
            ),
        ],
      ),
    );
  }

  Widget _buildEntityHealthTable(LmsPalette p, String title,
      List<Map<String, dynamic>> rows, String kind) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$title (${rows.length})',
              style: TextStyle(
                  color: p.text, fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 10),
          if (rows.isEmpty)
            const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('No records found.')))
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Builder(builder: (context) {
                final courseColKey = kind == 'course' ? 'subject_name' : 'course_title';
                final detailColKey = kind == 'course'
                    ? 'health_score'
                    : (kind == 'lesson'
                        ? 'lesson_type'
                        : (kind == 'resource' ? 'resource_type' : null));
                final colKeys = <String?>[
                  'title',
                  if (kind != 'resource') courseColKey,
                  detailColKey,
                  'open_issues',
                  null,
                ];
                final sIdx = _sortBy != null ? colKeys.indexOf(_sortBy) : -1;
                void toggleSort(String key) {
                  setState(() {
                    _sortAsc = _sortBy == key ? !_sortAsc : true;
                    _sortBy = key;
                  });
                  _load();
                }
                return ResizableDataTable(
                sortColumnIndex: sIdx >= 0 ? sIdx : null,
                sortAscending: _sortAsc,
                headingRowColor: WidgetStatePropertyAll(p.surfaceAlt),
                columns: [
                  DataColumn(
                      onSort: (_, __) => toggleSort('title'),
                      label: const Text('Title',
                          style: TextStyle(fontWeight: FontWeight.w800))),
                  if (kind != 'resource')
                    DataColumn(
                        onSort: (_, __) => toggleSort(courseColKey),
                        label: const Text('Course',
                            style: TextStyle(fontWeight: FontWeight.w800))),
                  DataColumn(
                      onSort: detailColKey == null ? null : (_, __) => toggleSort(detailColKey),
                      label: const Text('Details',
                          style: TextStyle(fontWeight: FontWeight.w800))),
                  DataColumn(
                      numeric: true,
                      onSort: (_, __) => toggleSort('open_issues'),
                      label: const Text('Open Issues',
                          style: TextStyle(fontWeight: FontWeight.w800))),
                  const DataColumn(
                      label: Text('Action',
                          style: TextStyle(fontWeight: FontWeight.w800))),
                ],
                rows: rows.map((r) {
                  final openIss = (r['open_issues'] as num?)?.toInt() ?? 0;
                  final cid = r['course_id']?.toString();
                  return DataRow(
                    cells: [
                      DataCell(Text(r['title']?.toString() ?? '',
                          style: TextStyle(
                              color: p.text,
                              fontWeight: FontWeight.w700,
                              fontSize: 12.5))),
                      if (kind != 'resource')
                        DataCell(Text(
                            r['course_title']?.toString() ??
                                r['subject_name']?.toString() ??
                                '-',
                            style:
                                TextStyle(color: p.textMuted, fontSize: 12))),
                      DataCell(Text(
                        kind == 'course'
                            ? '${r['module_count'] ?? 0} Modules • ${r['lesson_count'] ?? 0} Lessons • Health ${r['health_score'] ?? 100}%'
                            : (kind == 'module'
                                ? '${r['lesson_count'] ?? 0} Lessons'
                                : (kind == 'lesson'
                                    ? '${r['lesson_type'].toString().toUpperCase()} • ${r['chapter_title'] ?? ''}'
                                    : '${r['resource_type'].toString().toUpperCase()} • ${_fmtBytes((r['file_size_bytes'] as num?)?.toInt() ?? 0)}')),
                        style: TextStyle(color: p.textMuted, fontSize: 12),
                      )),
                      DataCell(LmsStatusBadge(
                          openIss == 0 ? 'Healthy' : '$openIss Issues',
                          openIss == 0 ? p.success : p.warning)),
                      DataCell(OutlinedButton(
                        onPressed: () {
                          if (kind == 'resource') {
                            widget.onOpenContentLibrary?.call();
                          } else if (cid != null && cid.isNotEmpty) {
                            Navigator.of(context)
                                .push(
                                  MaterialPageRoute(
                                    builder: (_) => LmsCourseEditorScreen(
                                      courseId: cid,
                                      filters: widget.filters,
                                      courseRoutePrefix:
                                          widget.courseRoutePrefix,
                                      initialTab: kind == 'course' ? 0 : 1,
                                    ),
                                  ),
                                )
                                .then((_) => _load());
                          }
                        },
                        child: const Text('Inspect / Edit'),
                      )),
                    ],
                  );
                }).toList(),
              );
              }),
            ),
        ],
      ),
    );
  }
}

class _HealthGaugePainter extends CustomPainter {
  final double pct;
  final Color trackColor;
  final Color arcColor;
  const _HealthGaugePainter(
      {required this.pct, required this.trackColor, required this.arcColor});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height - 10);
    final radius = math.min(size.width / 2, size.height) - 8;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = trackColor
      ..strokeWidth = 11
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final fillPaint = Paint()
      ..color = arcColor
      ..strokeWidth = 11
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(rect, math.pi, math.pi, false, trackPaint);
    canvas.drawArc(
        rect, math.pi, math.pi * pct.clamp(0.0, 1.0), false, fillPaint);
  }

  @override
  bool shouldRepaint(covariant _HealthGaugePainter old) =>
      old.pct != pct || old.arcColor != arcColor;
}
