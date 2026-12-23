import 'package:flutter/material.dart';
import '../services/lms_api_service.dart';
import '../widgets/lms_palette.dart';
import 'lms_studio_shared_widgets.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
/// Reports 1–4:
/// 1) Course Progress (Screenshot 3)
/// 2) Student Progress + 7-Tab Individual Learner Detail (Screenshot 4)
/// 3) Lesson & Module Progress — Strictly Content-Level Aggregate Analytics (Screenshot 5)
/// 4) Assignment Reports — Unified with Work Management (Screenshot 6)

class LmsCourseProgressReportTab extends StatefulWidget {
  final Map<String, dynamic> filters;
  final Map<String, dynamic> globalFilterPayload;
  final ValueChanged<String> onSwitchReport;

  const LmsCourseProgressReportTab({
    super.key,
    required this.filters,
    required this.globalFilterPayload,
    required this.onSwitchReport,
  });

  @override
  State<LmsCourseProgressReportTab> createState() => _LmsCourseProgressReportTabState();
}

class _LmsCourseProgressReportTabState extends State<LmsCourseProgressReportTab> {
  final LmsApiService _api = LmsApiService.instance;
  bool _loading = true;
  int _page = 1;
  int _totalPages = 1;
  int _totalCount = 0;
  String _sortBy = 'enrolled_count';
  bool _sortAsc = false;
  Map<String, dynamic> _data = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant LmsCourseProgressReportTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.globalFilterPayload.toString() != widget.globalFilterPayload.toString()) {
      _page = 1;
      _load();
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await _api.getEnterpriseReport('course_progress', payload: {
        ...widget.globalFilterPayload,
        'page': _page,
        'page_size': 12,
        'sort_by': _sortBy,
        'sort_dir': _sortAsc ? 'ASC' : 'DESC',
        'sort_order': _sortAsc ? 'ASC' : 'DESC',
      });
      if (!mounted) return;
      setState(() {
        _data = res;
        _totalCount = (res['total_count'] as num?)?.toInt() ?? 0;
        _totalPages = (res['total_pages'] as num?)?.toInt() ?? 1;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    if (_loading && _data.isEmpty) return const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()));
    final kpis = Map<String, dynamic>.from(_data['kpis'] as Map? ?? {});
    final charts = Map<String, dynamic>.from(_data['charts'] as Map? ?? {});
    final donut = Map<String, dynamic>.from(charts['completion_donut'] as Map? ?? {});
    final trend = ((charts['trend'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final contentBars = ((charts['by_content_type'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final rows = ((_data['rows'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_loading) const LinearProgressIndicator(minHeight: 2.5),
        LmsStudioKpiStrip(
          items: [
            LmsKpiItem(icon: Icons.school_rounded, value: '${kpis['total_courses'] ?? 0}', label: 'Total Courses', color: p.primary),
            LmsKpiItem(icon: Icons.groups_rounded, value: '${kpis['enrolled_students'] ?? 0}', label: 'Enrolled Students', color: p.purple),
            LmsKpiItem(icon: Icons.check_circle_rounded, value: '${kpis['active_learners'] ?? 0}', label: 'Active Learners', color: p.success),
            LmsKpiItem(icon: Icons.emoji_events_rounded, value: '${kpis['completed_courses'] ?? 0}', label: 'Completed Courses', color: p.warning),
            LmsKpiItem(icon: Icons.pie_chart_rounded, value: '${kpis['avg_completion_rate'] ?? 0}%', label: 'Avg. Completion Rate', color: p.teal),
            LmsKpiItem(icon: Icons.schedule_rounded, value: LmsPalette.formatMinutes((kpis['avg_learning_minutes'] as num?)?.toInt() ?? 0), label: 'Avg. Learning Time', color: p.danger),
          ],
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (ctx, c) {
            final wide = c.maxWidth >= 960;
            final donutCard = LmsDonutChartCard(
              title: 'Course Completion Overview',
              centerPrimary: '${donut['avg_rate'] ?? 0}%',
              centerSecondary: 'Completion\nRate',
              segments: [
                LmsDonutSegment(key: 'completed', label: 'Completed', value: ((donut['completed'] as num?) ?? 0).toDouble(), color: p.success),
                LmsDonutSegment(key: 'in_progress', label: 'In Progress', value: ((donut['in_progress'] as num?) ?? 0).toDouble(), color: p.primary),
                LmsDonutSegment(key: 'not_started', label: 'Not Started', value: ((donut['not_started'] as num?) ?? 0).toDouble(), color: p.warning),
              ],
            );
            final trendCard = LmsTrendLineChartCard(title: 'Learning Progress Trend', points: trend);
            final typeCard = Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Progress by Content Type', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14.5)),
                  const SizedBox(height: 12),
                  if (contentBars.isEmpty)
                    Text('No lesson progress recorded yet.', style: TextStyle(color: p.textMuted, fontSize: 12))
                  else
                    ...contentBars.map((b) {
                      final pct = (b['avg_pct'] as num?)?.toDouble() ?? 0;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          children: [
                            SizedBox(width: 90, child: Text((b['ctype'] ?? '').toString().toUpperCase(), style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 11.5))),
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: LinearProgressIndicator(value: pct / 100.0, minHeight: 8, backgroundColor: p.border, valueColor: AlwaysStoppedAnimation(p.primary)),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text('$pct%', style: TextStyle(color: p.textMuted, fontWeight: FontWeight.w700, fontSize: 11.5)),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            );

            if (wide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: donutCard),
                  const SizedBox(width: 12),
                  Expanded(child: trendCard),
                  const SizedBox(width: 12),
                  Expanded(child: typeCard),
                ],
              );
            }
            return Column(children: [donutCard, const SizedBox(height: 12), trendCard, const SizedBox(height: 12), typeCard]);
          },
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (ctx, c) {
            final wide = c.maxWidth >= 1000;
            final tableCard = Container(
              width: double.infinity,
              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Builder(builder: (context) {
                  const colKeys = ['title', 'enrolled_count', null, 'in_progress_count', 'completed_count', 'completion_rate', 'avg_time_minutes', null];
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
                  headingRowColor: WidgetStatePropertyAll(p.surfaceAlt),
                  columns: [
                    DataColumn(onSort: (_, __) => toggleSort('title'), label: const Text('Course Details')),
                    DataColumn(numeric: true, onSort: (_, __) => toggleSort('enrolled_count'), label: const Text('Enrolled')),
                    const DataColumn(label: Text('Not Started')),
                    DataColumn(numeric: true, onSort: (_, __) => toggleSort('in_progress_count'), label: const Text('In Progress')),
                    DataColumn(numeric: true, onSort: (_, __) => toggleSort('completed_count'), label: const Text('Completed')),
                    DataColumn(numeric: true, onSort: (_, __) => toggleSort('completion_rate'), label: const Text('Completion Rate')),
                    DataColumn(numeric: true, onSort: (_, __) => toggleSort('avg_time_minutes'), label: const Text('Avg. Time')),
                    const DataColumn(label: Text('Actions')),
                  ],
                  rows: rows.map((r) {
                    final rate = (r['completion_rate'] as num?)?.toDouble() ?? 0;
                    return DataRow(
                      cells: [
                        DataCell(
                          Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(r['title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                              Text('${r['subject_name']} • ${r['class_name']}', style: TextStyle(color: p.textMuted, fontSize: 11)),
                            ],
                          ),
                        ),
                        DataCell(Text('${r['enrolled_count']}')),
                        DataCell(Text('${r['not_started_count']}')),
                        DataCell(Text('${r['in_progress_count']}')),
                        DataCell(Text('${r['completed_count']}')),
                        DataCell(
                          SizedBox(
                            width: 120,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('$rate%', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 11.5)),
                                const SizedBox(height: 3),
                                ClipRRect(borderRadius: BorderRadius.circular(6), child: LinearProgressIndicator(value: rate / 100.0, minHeight: 6, backgroundColor: p.border, valueColor: AlwaysStoppedAnimation(rate >= 90 ? p.success : p.primary))),
                              ],
                            ),
                          ),
                        ),
                        DataCell(Text(LmsPalette.formatMinutes((r['avg_time_minutes'] as num?)?.toInt() ?? 0))),
                        DataCell(
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(tooltip: 'Module Progress', icon: Icon(Icons.account_tree_outlined, size: 18, color: p.primary), onPressed: () => widget.onSwitchReport('lesson_module_progress')),
                              IconButton(tooltip: 'Certificates', icon: Icon(Icons.workspace_premium_outlined, size: 18, color: p.success), onPressed: () => widget.onSwitchReport('completion_certificates')),
                            ],
                          ),
                        ),
                      ],
                    );
                  }).toList(),
                );
                }),
              ),
            );

            final quickPanel = Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Quick Reports', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14)),
                  const SizedBox(height: 8),
                  for (final qr in [
                    ('Student Progress Report', 'student_progress'),
                    ('Module & Lesson Report', 'lesson_module_progress'),
                    ('Assignment Report', 'assignment_reports'),
                    ('Quiz Performance Report', 'quiz_reports'),
                    ('Engagement Report', 'engagement_activity'),
                    ('Completion & Certificates', 'completion_certificates'),
                  ])
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(qr.$1, style: TextStyle(color: p.text, fontSize: 12.5, fontWeight: FontWeight.w600)),
                      trailing: Icon(Icons.chevron_right_rounded, size: 18, color: p.primary),
                      onTap: () => widget.onSwitchReport(qr.$2),
                    ),
                ],
              ),
            );

            if (wide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: tableCard),
                  const SizedBox(width: 14),
                  SizedBox(width: 245, child: quickPanel),
                ],
              );
            }
            return Column(children: [tableCard, const SizedBox(height: 12), quickPanel]);
          },
        ),
        const SizedBox(height: 12),
        LmsServerPaginationBar(
          page: _page,
          totalPages: _totalPages,
          totalCount: _totalCount,
          visibleCount: rows.length,
          pageSize: 12,
          itemLabel: 'courses',
          onPageChanged: (pg) { setState(() => _page = pg); _load(); },
        ),
      ],
    );
  }
}

/// Report 2: Individual Student Progress + 7-Tab Student Detail (Screenshot 4)
class LmsStudentProgressReportTab extends StatefulWidget {
  final Map<String, dynamic> filters;
  final Map<String, dynamic> globalFilterPayload;
  final String? initialStudentId;

  const LmsStudentProgressReportTab({
    super.key,
    required this.filters,
    required this.globalFilterPayload,
    this.initialStudentId,
  });

  @override
  State<LmsStudentProgressReportTab> createState() => _LmsStudentProgressReportTabState();
}

class _LmsStudentProgressReportTabState extends State<LmsStudentProgressReportTab> {
  final LmsApiService _api = LmsApiService.instance;
  final TextEditingController _searchCtrl = TextEditingController();

  bool _loading = true;
  bool _loadingDetail = false;
  int _page = 1;
  int _totalPages = 1;
  int _totalCount = 0;

  Map<String, dynamic> _kpis = {};
  List<Map<String, dynamic>> _students = [];
  String? _selectedStudentId;
  Map<String, dynamic>? _studentDetail;
  int _detailTab = 0; // 0..6 (Overview, Courses, Lessons, Assignments, Quizzes, XP, Activity Log)

  @override
  void initState() {
    super.initState();
    _selectedStudentId = widget.initialStudentId;
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant LmsStudentProgressReportTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.globalFilterPayload.toString() != widget.globalFilterPayload.toString()) {
      _page = 1;
      _load();
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await _api.getEnterpriseReport('student_progress', payload: {
        ...widget.globalFilterPayload,
        'page': _page,
        'page_size': 10,
        if (_searchCtrl.text.trim().isNotEmpty) 'search': _searchCtrl.text.trim(),
      });
      if (!mounted) return;
      final list = ((res['rows'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      setState(() {
        _kpis = Map<String, dynamic>.from(res['kpis'] as Map? ?? {});
        _students = list;
        _totalCount = (res['total_count'] as num?)?.toInt() ?? list.length;
        _totalPages = (res['total_pages'] as num?)?.toInt() ?? 1;
        _selectedStudentId ??= list.isNotEmpty ? list.first['id'].toString() : null;
        _loading = false;
      });
      if (_selectedStudentId != null) _loadStudentDetail(_selectedStudentId!);
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadStudentDetail(String sid) async {
    setState(() {
      _selectedStudentId = sid;
      _loadingDetail = true;
    });
    try {
      final res = await _api.getEnterpriseReport('student_progress', payload: {'student_id': sid});
      if (!mounted) return;
      setState(() {
        _studentDetail = Map<String, dynamic>.from(res['student_detail'] as Map? ?? {});
        _loadingDetail = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingDetail = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LmsStudioKpiStrip(
          items: [
            LmsKpiItem(icon: Icons.people_rounded, value: '${_kpis['total_students'] ?? 0}', label: 'Total Students', color: p.purple),
            LmsKpiItem(icon: Icons.play_circle_filled_rounded, value: '${_kpis['active_learners'] ?? 0}', label: 'Active Learners', color: p.success),
            LmsKpiItem(icon: Icons.workspace_premium_rounded, value: '${_kpis['completed_at_least_one'] ?? 0}', label: 'Completed >=1 Course', color: p.warning),
            LmsKpiItem(icon: Icons.trending_up_rounded, value: '${_kpis['avg_course_completion'] ?? 0}%', label: 'Avg. Completion', color: p.primary),
            LmsKpiItem(icon: Icons.schedule_rounded, value: LmsPalette.formatMinutes((_kpis['avg_learning_minutes'] as num?)?.toInt() ?? 0), label: 'Avg. Learning Time', color: p.teal),
            LmsKpiItem(icon: Icons.star_rounded, value: '${_kpis['total_xp_earned'] ?? 0}', label: 'Total XP Earned', color: p.xpGold),
          ],
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (ctx, c) {
            final wide = c.maxWidth >= 960;
            final leftRoster = Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Students ($_totalCount)', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14.5)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _searchCtrl,
                    onSubmitted: (_) { setState(() => _page = 1); _load(); },
                    decoration: InputDecoration(
                      hintText: 'Search student or adm. no...',
                      isDense: true,
                      prefixIcon: const Icon(Icons.search_rounded, size: 17),
                      suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward_rounded, size: 16), onPressed: () { setState(() => _page = 1); _load(); }),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const SizedBox(height: 10),
    if (_loading && _students.isEmpty)
      const Padding(
          padding: EdgeInsets.all(20),
          child: Center(child: CircularProgressIndicator()))
    else ...[
      if (_loading) const LinearProgressIndicator(minHeight: 2.5),
      ..._students.map((st) {
                      final sid = st['id'].toString();
                      final active = sid == _selectedStudentId;
                      final pct = (st['overall_progress'] as num?)?.toDouble() ?? 0;
                      return InkWell(
                        onTap: () => _loadStudentDetail(sid),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: active ? p.primary.withValues(alpha: 0.1) : p.surfaceAlt,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: active ? p.primary : p.border),
                          ),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 17,
                                backgroundColor: p.primary.withValues(alpha: 0.15),
                                child: Text((st['full_name'] ?? 'S').toString().substring(0, 1).toUpperCase(), style: TextStyle(color: p.primary, fontWeight: FontWeight.w800)),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(st['full_name']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5), overflow: TextOverflow.ellipsis),
                                    Text('${st['admission_number']} • ${st['class_name']}-${st['section_name']}', style: TextStyle(color: p.textMuted, fontSize: 11)),
                                  ],
                                ),
                              ),
                              SizedBox(
                                width: 58,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text('${pct.round()}%', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 11.5)),
                                    const SizedBox(height: 2),
                                    LinearProgressIndicator(value: pct / 100.0, minHeight: 5, backgroundColor: p.border, valueColor: AlwaysStoppedAnimation(pct >= 90 ? p.success : p.primary)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ],
                  const SizedBox(height: 8),
                  LmsServerPaginationBar(
                    page: _page,
                    totalPages: _totalPages,
                    totalCount: _totalCount,
                    visibleCount: _students.length,
                    pageSize: 10,
                    itemLabel: 'students',
                    onPageChanged: (pg) { setState(() => _page = pg); _load(); },
                  ),
                ],
              ),
            );

            final rightDetail = Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
              child: _loadingDetail || _studentDetail == null
                  ? const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
                  : _buildDetailBody(p),
            );

            if (wide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 340, child: leftRoster),
                  const SizedBox(width: 14),
                  Expanded(child: rightDetail),
                ],
              );
            }
            return Column(children: [leftRoster, const SizedBox(height: 14), rightDetail]);
          },
        ),
      ],
    );
  }

  Widget _buildDetailBody(LmsPalette p) {
    final pr = Map<String, dynamic>.from(_studentDetail?['profile'] as Map? ?? {});
    final courses = ((_studentDetail?['courses'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final lessons = ((_studentDetail?['lessons'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final assignments = ((_studentDetail?['assignments'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final quizzes = ((_studentDetail?['quizzes'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final xpLedger = ((_studentDetail?['xp_ledger'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final activity = ((_studentDetail?['activity_log'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

    final avgPct = courses.isEmpty ? 0 : (courses.fold<num>(0, (s, c) => s + ((c['progress_pct'] as num?) ?? 0)) / courses.length).round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 10,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(radius: 24, backgroundColor: p.primary.withValues(alpha: 0.14), child: Text((pr['full_name'] ?? 'S').toString().substring(0, 1).toUpperCase(), style: TextStyle(color: p.primary, fontWeight: FontWeight.w900, fontSize: 18))),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(pr['full_name']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 17)),
                        const SizedBox(width: 8),
                        LmsStatusBadge(pr['status']?.toString() ?? 'Active', p.success),
                      ],
                    ),
                    Text('Adm. No: ${pr['admission_number']}  •  Class: ${pr['class_name']} - ${pr['section_name']}  •  Enrolments: ${courses.length}', style: TextStyle(color: p.textMuted, fontSize: 12)),
                  ],
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    if (pr['id'] == null) return;
                    await _api.sendStudentReminder(pr['id'].toString());
                    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Reminder delivered to ${pr['full_name']}')));
                  },
                  icon: const Icon(Icons.notifications_active_outlined, size: 16),
                  label: const Text('Send Reminder'),
                ),
                LmsExportDropdownButton(
                  label: 'Download Report',
                  onExportXlsx: () => _api.exportEnterpriseReport('student_progress', 'xlsx', payload: {'student_id': pr['id']}),
                  onExportCsv: () => _api.exportEnterpriseReport('student_progress', 'csv', payload: {'student_id': pr['id']}),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: ['Overview', 'Courses', 'Lessons & Modules', 'Assignments', 'Quizzes & Assessments', 'XP & Achievements', 'Activity Log']
                .asMap()
                .entries
                .map((e) {
              final act = _detailTab == e.key;
              return Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(e.value),
                  selected: act,
                  onSelected: (_) => setState(() => _detailTab = e.key),
                  selectedColor: p.primary,
                  labelStyle: TextStyle(color: act ? Colors.white : p.text, fontWeight: FontWeight.w700, fontSize: 12),
                  showCheckmark: false,
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 14),
        if (_detailTab == 0) ...[
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _MiniStatPill('Overall Progress', '$avgPct%', p.success, p),
              _MiniStatPill('Enrolled Courses', '${courses.length}', p.primary, p),
              _MiniStatPill('Quizzes Attempted', '${quizzes.length}', p.purple, p),
              _MiniStatPill('Wallet XP', '${pr['xp_points'] ?? 0} XP', p.xpGold, p),
              _MiniStatPill('Streak', '${pr['learning_streak'] ?? 0} Days', p.teal, p),
            ],
          ),
          const SizedBox(height: 14),
          Text('Course Progress Summary', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14)),
          const SizedBox(height: 8),
          ...courses.map((cr) => ListTile(
                dense: true,
                title: Text(cr['title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w700)),
                subtitle: Text('${cr['subject_name']} • ${cr['time_spent_minutes']} min • +${cr['xp_earned']} XP'),
                trailing: SizedBox(
                  width: 110,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text('${cr['progress_pct']}%', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 12)),
                      LinearProgressIndicator(value: ((cr['progress_pct'] as num?) ?? 0) / 100.0, minHeight: 5),
                    ],
                  ),
                ),
              )),
        ] else if (_detailTab == 1)
          ...courses.map((cr) => ListTile(title: Text(cr['title']?.toString() ?? ''), subtitle: Text('${cr['status']} • ${cr['progress_pct']}%'), trailing: LmsStatusBadge('+${cr['xp_earned']} XP', p.xpGold)))
        else if (_detailTab == 2)
          ...lessons.map((l) => ListTile(leading: Icon(l['completed'] == true ? Icons.check_circle_rounded : Icons.play_circle_outline, color: l['completed'] == true ? p.success : p.primary), title: Text(l['title']?.toString() ?? ''), subtitle: Text('${l['course_title']} • ${l['lesson_type']}'), trailing: Text('${l['progress_pct']}%')))
        else if (_detailTab == 3)
          ...assignments.map((a) => ListTile(title: Text(a['title']?.toString() ?? ''), subtitle: Text('Status: ${a['submission_status']} • Marks: ${a['marks_obtained'] ?? '-'} / ${a['max_marks']}'), trailing: Text('Due ${a['due_date'] ?? '-'}')))
        else if (_detailTab == 4)
          ...quizzes.map((q) => ListTile(title: Text(q['title']?.toString() ?? ''), subtitle: Text('Score: ${q['score']} / ${q['total_marks']}'), trailing: LmsStatusBadge(q['is_pass'] == true ? 'PASS' : 'REVIEW', q['is_pass'] == true ? p.success : p.warning)))
        else if (_detailTab == 5)
          ...xpLedger.map((x) => ListTile(leading: Icon(Icons.star_rounded, color: p.xpGold), title: Text(x['description']?.toString() ?? x['source_type']?.toString() ?? ''), trailing: Text('+${x['amount']} XP', style: TextStyle(color: p.success, fontWeight: FontWeight.w800))))
        else
          ...activity.map((ac) => ListTile(leading: Icon(Icons.history_rounded, color: p.primary), title: Text(ac['event']?.toString() ?? ''), subtitle: Text('${ac['course']} • ${ac['timestamp'] ?? ''}'))),
      ],
    );
  }
}

class _MiniStatPill extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final LmsPalette p;
  const _MiniStatPill(this.label, this.value, this.color, this.p);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.09), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withValues(alpha: 0.28))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: TextStyle(color: p.text, fontWeight: FontWeight.w900, fontSize: 16)),
          Text(label, style: TextStyle(color: p.textMuted, fontSize: 11, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

/// Report 3: Lesson & Module Progress — Strictly Content-Level Aggregate Analytics (Screenshot 5)
class LmsModuleLessonProgressReportTab extends StatefulWidget {
  final Map<String, dynamic> filters;
  final Map<String, dynamic> globalFilterPayload;
  final void Function(String courseId)? onOpenCourseEditor;

  const LmsModuleLessonProgressReportTab({
    super.key,
    required this.filters,
    required this.globalFilterPayload,
    this.onOpenCourseEditor,
  });

  @override
  State<LmsModuleLessonProgressReportTab> createState() => _LmsModuleLessonProgressReportTabState();
}

class _LmsModuleLessonProgressReportTabState extends State<LmsModuleLessonProgressReportTab> {
  final LmsApiService _api = LmsApiService.instance;
  bool _loading = true;
  Map<String, dynamic> _kpis = {};
  List<Map<String, dynamic>> _modules = [];
  int _selectedModuleIndex = 0;
  int _subTab = 0; // 0: Lessons, 1: Module Analytics, 2: Content Engagement

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant LmsModuleLessonProgressReportTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.globalFilterPayload.toString() != widget.globalFilterPayload.toString()) {
      _load();
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await _api.getEnterpriseReport('lesson_module_progress', payload: widget.globalFilterPayload);
      if (!mounted) return;
      setState(() {
        _kpis = Map<String, dynamic>.from(res['kpis'] as Map? ?? {});
        _modules = ((res['modules'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
        _selectedModuleIndex = 0;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    if (_loading && _modules.isEmpty) return const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()));
    final selMod = (_selectedModuleIndex >= 0 && _selectedModuleIndex < _modules.length) ? _modules[_selectedModuleIndex] : null;
    final lessons = ((selMod?['lessons'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_loading) const LinearProgressIndicator(minHeight: 2.5),
        LmsStudioKpiStrip(
          items: [
            LmsKpiItem(icon: Icons.folder_copy_rounded, value: '${_kpis['total_modules'] ?? 0}', label: 'Total Modules', color: p.purple),
            LmsKpiItem(icon: Icons.play_circle_rounded, value: '${_kpis['total_lessons'] ?? 0}', label: 'Total Lessons', color: p.primary),
            LmsKpiItem(icon: Icons.check_circle_rounded, value: '${_kpis['published_lessons'] ?? 0}', label: 'Published Lessons', color: p.success),
            LmsKpiItem(icon: Icons.edit_note_rounded, value: '${_kpis['draft_lessons'] ?? 0}', label: 'Draft Lessons', color: p.warning),
            LmsKpiItem(icon: Icons.cancel_rounded, value: '${_kpis['not_started_modules'] ?? 0}', label: 'Not Started Modules', color: p.danger),
            LmsKpiItem(icon: Icons.pie_chart_rounded, value: '${_kpis['module_completion_rate'] ?? 0}%', label: 'Module Completion', color: p.teal),
          ],
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (ctx, c) {
            final wide = c.maxWidth >= 940;
            final leftModules = Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Modules (${_modules.length})', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14.5)),
                  const SizedBox(height: 10),
                  if (_modules.isEmpty)
                    Text('No modules in selected course.', style: TextStyle(color: p.textMuted))
                  else
                    ..._modules.asMap().entries.map((e) {
                      final active = e.key == _selectedModuleIndex;
                      final m = e.value;
                      final rate = (m['completion_rate'] as num?)?.toDouble() ?? 0;
                      return InkWell(
                        onTap: () => setState(() => _selectedModuleIndex = e.key),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: active ? p.primary.withValues(alpha: 0.1) : p.surfaceAlt,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: active ? p.primary : p.border),
                          ),
                          child: Row(
                            children: [
                              CircleAvatar(radius: 13, backgroundColor: p.primary.withValues(alpha: 0.15), child: Text('${e.key + 1}', style: TextStyle(color: p.primary, fontWeight: FontWeight.w800, fontSize: 12))),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(m['title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
                                    const SizedBox(height: 4),
                                    Text('${m['lesson_count']} Lessons  •  ${rate.round()}%', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                                    const SizedBox(height: 4),
                                    LinearProgressIndicator(value: rate / 100.0, minHeight: 5, backgroundColor: p.border, valueColor: AlwaysStoppedAnimation(rate >= 90 ? p.success : p.primary)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                ],
              ),
            );

            final rightContent = Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
              child: selMod == null
                  ? Center(child: Text('Select a module to inspect aggregate content performance.', style: TextStyle(color: p.textMuted)))
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Module ${_selectedModuleIndex + 1}: ${selMod['title']}', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 16.5)),
                                  Text('${selMod['lesson_count']} Lessons • Est. ${selMod['est_minutes']} min • Avg Completion: ${selMod['completion_rate']}%', style: TextStyle(color: p.textMuted, fontSize: 12)),
                                ],
                              ),
                            ),
                            if (widget.onOpenCourseEditor != null && selMod['course_id'] != null)
                              OutlinedButton.icon(
                                onPressed: () => widget.onOpenCourseEditor!(selMod['course_id'].toString()),
                                icon: const Icon(Icons.edit_outlined, size: 16),
                                label: const Text('Edit Content'),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          children: [
                            ChoiceChip(label: Text('Lessons (${lessons.length})'), selected: _subTab == 0, onSelected: (_) => setState(() => _subTab = 0), selectedColor: p.primary, labelStyle: TextStyle(color: _subTab == 0 ? Colors.white : p.text, fontWeight: FontWeight.w700), showCheckmark: false),
                            ChoiceChip(label: const Text('Module Comparison'), selected: _subTab == 1, onSelected: (_) => setState(() => _subTab = 1), selectedColor: p.primary, labelStyle: TextStyle(color: _subTab == 1 ? Colors.white : p.text, fontWeight: FontWeight.w700), showCheckmark: false),
                          ],
                        ),
                        const SizedBox(height: 12),
                        if (_subTab == 0)
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: ResizableDataTable(
                              headingRowColor: WidgetStatePropertyAll(p.surfaceAlt),
                              columns: const [
                                DataColumn(label: Text('#')),
                                DataColumn(label: Text('Lesson Title')),
                                DataColumn(label: Text('Content Type')),
                                DataColumn(label: Text('Views / Completions')),
                                DataColumn(label: Text('Completion')),
                                DataColumn(label: Text('Drop-off %')),
                                DataColumn(label: Text('Avg. Time')),
                                DataColumn(label: Text('Status')),
                              ],
                              rows: lessons.asMap().entries.map((e) {
                                final l = e.value;
                                final pct = (l['completion_pct'] as num?)?.toDouble() ?? 0;
                                return DataRow(cells: [
                                  DataCell(Text('${e.key + 1}')),
                                  DataCell(Text(l['title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w700))),
                                  DataCell(LmsStatusBadge((l['lesson_type'] ?? 'text').toString().toUpperCase(), p.primary)),
                                  DataCell(Text('${l['views_count'] ?? 0} / ${l['completions_count'] ?? 0}')),
                                  DataCell(
                                    SizedBox(
                                      width: 110,
                                      child: Row(
                                        children: [
                                          Expanded(child: LinearProgressIndicator(value: pct / 100.0, minHeight: 6, backgroundColor: p.border, valueColor: AlwaysStoppedAnimation(pct >= 80 ? p.success : p.primary))),
                                          const SizedBox(width: 6),
                                          Text('${pct.round()}%', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                                        ],
                                      ),
                                    ),
                                  ),
                                  DataCell(Text('${l['dropoff_pct'] ?? 0}%', style: TextStyle(color: ((l['dropoff_pct'] as num?) ?? 0) > 40 ? p.danger : p.textMuted))),
                                  DataCell(Text('${l['avg_time_minutes'] ?? 0} min')),
                                  DataCell(LmsStatusBadge(l['is_published'] == true ? 'Published' : 'Draft', l['is_published'] == true ? p.success : p.warning)),
                                ]);
                              }).toList(),
                            ),
                          )
                        else
                          LmsBarChartCard(
                            title: 'Module Completion Comparison (%)',
                            bars: _modules.map((m) => {'label': (m['title'] ?? '').toString().split(' ').take(2).join(' '), 'value': (m['completion_rate'] as num?)?.toDouble() ?? 0.0}).toList(),
                          ),
                      ],
                    ),
            );

            if (wide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 310, child: leftModules),
                  const SizedBox(width: 14),
                  Expanded(child: rightContent),
                ],
              );
            }
            return Column(children: [leftModules, const SizedBox(height: 14), rightContent]);
          },
        ),
      ],
    );
  }
}

/// Report 4: Assignment Reports (Screenshot 6)
class LmsAssignmentReportsTab extends StatefulWidget {
  final Map<String, dynamic> filters;
  final Map<String, dynamic> globalFilterPayload;
  const LmsAssignmentReportsTab({super.key, required this.filters, required this.globalFilterPayload});

  @override
  State<LmsAssignmentReportsTab> createState() => _LmsAssignmentReportsTabState();
}

class _LmsAssignmentReportsTabState extends State<LmsAssignmentReportsTab> {
  final LmsApiService _api = LmsApiService.instance;
  bool _loading = true;
  int _page = 1;
  int _totalPages = 1;
  int _totalCount = 0;
  String _sortBy = 'due_date';
  bool _sortAsc = false;
  Map<String, dynamic> _data = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant LmsAssignmentReportsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.globalFilterPayload.toString() != widget.globalFilterPayload.toString()) {
      _page = 1;
      _load();
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await _api.getEnterpriseReport('assignment_reports', payload: {
        ...widget.globalFilterPayload,
        'page': _page,
        'page_size': 12,
        'sort_by': _sortBy,
        'sort_dir': _sortAsc ? 'ASC' : 'DESC',
        'sort_order': _sortAsc ? 'ASC' : 'DESC',
      });
      if (!mounted) return;
      setState(() {
        _data = res;
        _totalCount = (res['total_count'] as num?)?.toInt() ?? 0;
        _totalPages = (res['total_pages'] as num?)?.toInt() ?? 1;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    if (_loading && _data.isEmpty) return const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()));
    final kpis = Map<String, dynamic>.from(_data['kpis'] as Map? ?? {});
    final charts = Map<String, dynamic>.from(_data['charts'] as Map? ?? {});
    final donut = Map<String, dynamic>.from(charts['submission_donut'] as Map? ?? {});
    final bars = ((charts['performance_bars'] as List?) ?? []).map((e) => {'label': e['label'], 'value': e['score']}).toList();
    final rows = ((_data['rows'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_loading) const LinearProgressIndicator(minHeight: 2.5),
        LmsStudioKpiStrip(
          items: [
            LmsKpiItem(icon: Icons.assignment_rounded, value: '${kpis['total_assignments'] ?? 0}', label: 'Total Assignments', color: p.purple),
            LmsKpiItem(icon: Icons.groups_rounded, value: '${kpis['assigned_students'] ?? 0}', label: 'Assigned Students', color: p.primary),
            LmsKpiItem(icon: Icons.check_circle_rounded, value: '${kpis['submitted_count'] ?? 0}', label: 'Submissions', color: p.success),
            LmsKpiItem(icon: Icons.hourglass_bottom_rounded, value: '${kpis['pending_count'] ?? 0}', label: 'Pending', color: p.warning),
            LmsKpiItem(icon: Icons.warning_amber_rounded, value: '${kpis['overdue_count'] ?? 0}', label: 'Overdue', color: p.danger),
            LmsKpiItem(icon: Icons.star_rounded, value: '${kpis['average_score'] ?? 0}%', label: 'Average Score', color: p.xpGold),
            LmsKpiItem(icon: Icons.pie_chart_rounded, value: '${kpis['completion_rate'] ?? 0}%', label: 'Completion Rate', color: p.teal),
          ],
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (ctx, c) {
            final wide = c.maxWidth >= 900;
            final donutCard = LmsDonutChartCard(
              title: 'Submission Status Overview',
              centerPrimary: '${donut['rate'] ?? 0}%',
              centerSecondary: 'Submission\nRate',
              segments: [
                LmsDonutSegment(key: 'submitted', label: 'Submitted', value: ((donut['submitted'] as num?) ?? 0).toDouble(), color: p.success),
                LmsDonutSegment(key: 'pending', label: 'Pending', value: ((donut['pending'] as num?) ?? 0).toDouble(), color: p.primary),
                LmsDonutSegment(key: 'overdue', label: 'Overdue', value: ((donut['overdue'] as num?) ?? 0).toDouble(), color: p.danger),
              ],
            );
            final barCard = LmsBarChartCard(title: 'Assignment Performance (%)', bars: bars);
            if (wide) {
              return Row(children: [Expanded(child: donutCard), const SizedBox(width: 14), Expanded(child: barCard)]);
            }
            return Column(children: [donutCard, const SizedBox(height: 12), barCard]);
          },
        ),
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Builder(builder: (context) {
              const colKeys = ['title', 'course_title', null, 'submitted_count', 'pending_count', 'avg_score_pct', 'completion_pct'];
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
              headingRowColor: WidgetStatePropertyAll(p.surfaceAlt),
              columns: [
                DataColumn(onSort: (_, __) => toggleSort('title'), label: const Text('Assignment Title')),
                DataColumn(onSort: (_, __) => toggleSort('course_title'), label: const Text('Course / Module')),
                const DataColumn(label: Text('Type')),
                DataColumn(numeric: true, onSort: (_, __) => toggleSort('submitted_count'), label: const Text('Submissions')),
                DataColumn(numeric: true, onSort: (_, __) => toggleSort('pending_count'), label: const Text('Pending')),
                DataColumn(numeric: true, onSort: (_, __) => toggleSort('avg_score_pct'), label: const Text('Avg. Score')),
                DataColumn(numeric: true, onSort: (_, __) => toggleSort('completion_pct'), label: const Text('Completion %')),
              ],
              rows: rows.map((r) => DataRow(cells: [
                DataCell(Text(r['title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w700))),
                DataCell(Text('${r['course_title']} • ${r['module_title']}', style: TextStyle(color: p.textMuted, fontSize: 12))),
                DataCell(LmsStatusBadge(r['assignment_type']?.toString() ?? 'WORKSHEET', p.primary)),
                DataCell(Text('${r['submitted_count']} / ${r['assigned_count']}')),
                DataCell(Text('${r['pending_count']}')),
                DataCell(Text('${r['avg_score_pct']}%')),
                DataCell(Text('${r['completion_pct']}%', style: TextStyle(color: p.success, fontWeight: FontWeight.w800))),
              ])).toList(),
            );
            }),
          ),
        ),
        const SizedBox(height: 12),
        LmsServerPaginationBar(page: _page, totalPages: _totalPages, totalCount: _totalCount, visibleCount: rows.length, pageSize: 12, itemLabel: 'assignments', onPageChanged: (pg) { setState(() => _page = pg); _load(); }),
      ],
    );
  }
}
