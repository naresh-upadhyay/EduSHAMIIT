import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import '../services/lms_api_service.dart';
import '../widgets/lms_palette.dart';
import 'lms_studio_shared_widgets.dart';
import '../../../utils/date_formatter.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
/// Reports 5–7:
/// 5) Quiz & Assessment Reports + Question Accuracy Analysis (Screenshot 7)
/// 6) Engagement & Activity Reports + Real Timeline (Screenshot 8)
/// 7) Completion & Certificates Engine + Issue/Revoke/PDF/Verify/Eligibility Rules (Screenshot 9)

class LmsQuizReportsTab extends StatefulWidget {
  final Map<String, dynamic> filters;
  final Map<String, dynamic> globalFilterPayload;
  const LmsQuizReportsTab({super.key, required this.filters, required this.globalFilterPayload});

  @override
  State<LmsQuizReportsTab> createState() => _LmsQuizReportsTabState();
}

class _LmsQuizReportsTabState extends State<LmsQuizReportsTab> {
  final LmsApiService _api = LmsApiService.instance;
  bool _loading = true;
  int _page = 1;
  int _totalPages = 1;
  int _totalCount = 0;
  int _subTab = 0; // 0: Assessment-wise, 1: Question Analysis
  String _sortBy = 'attempts_count';
  bool _sortAsc = false;
  Map<String, dynamic> _data = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant LmsQuizReportsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.globalFilterPayload.toString() != widget.globalFilterPayload.toString()) {
      _page = 1;
      _load();
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await _api.getEnterpriseReport('quiz_reports', payload: {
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
    final donut = Map<String, dynamic>.from(charts['performance_donut'] as Map? ?? {});
    final qAnalysis = ((charts['question_analysis'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final rows = ((_data['rows'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_loading) const LinearProgressIndicator(minHeight: 2.5),
        LmsStudioKpiStrip(
          items: [
            LmsKpiItem(icon: Icons.quiz_rounded, value: '${kpis['total_assessments'] ?? 0}', label: 'Total Quizzes', color: p.purple),
            LmsKpiItem(icon: Icons.groups_rounded, value: '${kpis['assigned_students'] ?? 0}', label: 'Assigned Students', color: p.primary),
            LmsKpiItem(icon: Icons.check_circle_rounded, value: '${kpis['completed_attempts'] ?? 0}', label: 'Completed Attempts', color: p.success),
            LmsKpiItem(icon: Icons.hourglass_empty_rounded, value: '${kpis['not_attempted'] ?? 0}', label: 'Not Attempted', color: p.warning),
            LmsKpiItem(icon: Icons.star_rounded, value: '${kpis['average_score'] ?? 0}%', label: 'Average Score', color: p.xpGold),
            LmsKpiItem(icon: Icons.verified_rounded, value: '${kpis['pass_rate'] ?? 0}%', label: 'Pass Rate', color: p.teal),
            LmsKpiItem(icon: Icons.workspace_premium_rounded, value: '${kpis['total_xp_awarded'] ?? 0}', label: 'XP Awarded', color: p.primary),
          ],
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (ctx, c) {
            final wide = c.maxWidth >= 900;
            final donutCard = LmsDonutChartCard(
              title: 'Performance Overview',
              centerPrimary: '${kpis['average_score'] ?? 0}%',
              centerSecondary: 'Average\nScore',
              segments: [
                LmsDonutSegment(key: 'excellent', label: '>= 90% (Excellent)', value: ((donut['excellent'] as num?) ?? 0).toDouble(), color: p.success),
                LmsDonutSegment(key: 'good', label: '75–89% (Good)', value: ((donut['good'] as num?) ?? 0).toDouble(), color: p.primary),
                LmsDonutSegment(key: 'average', label: '50–74% (Average)', value: ((donut['average'] as num?) ?? 0).toDouble(), color: p.warning),
                LmsDonutSegment(key: 'support', label: '< 50% (Support)', value: ((donut['needs_support'] as num?) ?? 0).toDouble(), color: p.danger),
              ],
            );
            final barCard = LmsBarChartCard(
              title: 'Score Distribution',
              suffix: '',
              bars: [
                {'label': '<50%', 'value': (donut['needs_support'] as num?)?.toDouble() ?? 0, 'color': p.danger},
                {'label': '50-74%', 'value': (donut['average'] as num?)?.toDouble() ?? 0, 'color': p.warning},
                {'label': '75-89%', 'value': (donut['good'] as num?)?.toDouble() ?? 0, 'color': p.primary},
                {'label': '>=90%', 'value': (donut['excellent'] as num?)?.toDouble() ?? 0, 'color': p.success},
              ],
            );
            if (wide) {
              return Row(children: [Expanded(child: donutCard), const SizedBox(width: 14), Expanded(child: barCard)]);
            }
            return Column(children: [donutCard, const SizedBox(height: 12), barCard]);
          },
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(label: const Text('Assessment-wise Report'), selected: _subTab == 0, onSelected: (_) => setState(() => _subTab = 0), selectedColor: p.primary, labelStyle: TextStyle(color: _subTab == 0 ? Colors.white : p.text, fontWeight: FontWeight.w700), showCheckmark: false),
            ChoiceChip(label: Text('Question Analysis (${qAnalysis.length})'), selected: _subTab == 1, onSelected: (_) => setState(() => _subTab = 1), selectedColor: p.primary, labelStyle: TextStyle(color: _subTab == 1 ? Colors.white : p.text, fontWeight: FontWeight.w700), showCheckmark: false),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: _subTab == 0
                ? Builder(builder: (context) {
                    const colKeys = ['assessment_title', 'course_title', null, 'total_questions', 'attempts_count', 'avg_score_pct', 'pass_rate_pct'];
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
                      DataColumn(onSort: (_, __) => toggleSort('assessment_title'), label: const Text('Assessment Title')),
                      DataColumn(onSort: (_, __) => toggleSort('course_title'), label: const Text('Course / Module')),
                      const DataColumn(label: Text('Type')),
                      DataColumn(numeric: true, onSort: (_, __) => toggleSort('total_questions'), label: const Text('Questions')),
                      DataColumn(numeric: true, onSort: (_, __) => toggleSort('attempts_count'), label: const Text('Attempts')),
                      DataColumn(numeric: true, onSort: (_, __) => toggleSort('avg_score_pct'), label: const Text('Avg. Score')),
                      DataColumn(numeric: true, onSort: (_, __) => toggleSort('pass_rate_pct'), label: const Text('Pass Rate')),
                    ],
                    rows: rows.map((r) => DataRow(cells: [
                      DataCell(Text(r['assessment_title']?.toString() ?? '', style: TextStyle(color: p.text, fontWeight: FontWeight.w700))),
                      DataCell(Text('${r['course_title']} • ${r['module_title']}', style: TextStyle(color: p.textMuted, fontSize: 12))),
                      DataCell(LmsStatusBadge((r['assessment_type'] ?? 'QUIZ').toString().toUpperCase(), p.purple)),
                      DataCell(Text('${r['total_questions'] ?? 0}')),
                      DataCell(Text('${r['attempts_count'] ?? 0}')),
                      DataCell(Text('${r['avg_score_pct'] ?? 0}%', style: TextStyle(color: p.text, fontWeight: FontWeight.w700))),
                      DataCell(Text('${r['pass_rate_pct'] ?? 0}%', style: TextStyle(color: p.success, fontWeight: FontWeight.w800))),
                    ])).toList(),
                  );
                  })
                : ResizableDataTable(
                    headingRowColor: WidgetStatePropertyAll(p.surfaceAlt),
                    columns: const [
                      DataColumn(label: Text('Question')),
                      DataColumn(label: Text('Assessment')),
                      DataColumn(label: Text('Difficulty')),
                      DataColumn(label: Text('Attempts')),
                      DataColumn(label: Text('Correct')),
                      DataColumn(label: Text('Incorrect')),
                      DataColumn(label: Text('Skipped')),
                      DataColumn(label: Text('Accuracy %')),
                    ],
                    rows: qAnalysis.map((q) {
                      final acc = (q['accuracy_pct'] as num?)?.toDouble() ?? 0;
                      return DataRow(cells: [
                        DataCell(ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260), child: Text(q['question_text']?.toString() ?? '', overflow: TextOverflow.ellipsis))),
                        DataCell(Text(q['exam_title']?.toString() ?? '')),
                        DataCell(LmsStatusBadge(q['difficulty']?.toString() ?? 'Medium', p.primary)),
                        DataCell(Text('${q['attempts']}')),
                        DataCell(Text('${q['correct']}', style: TextStyle(color: p.success, fontWeight: FontWeight.w700))),
                        DataCell(Text('${q['incorrect']}', style: TextStyle(color: p.danger, fontWeight: FontWeight.w700))),
                        DataCell(Text('${q['skipped']}')),
                        DataCell(Text('$acc%', style: TextStyle(color: acc < 50 ? p.danger : p.success, fontWeight: FontWeight.w800))),
                      ]);
                    }).toList(),
                  ),
          ),
        ),
        const SizedBox(height: 12),
        LmsServerPaginationBar(page: _page, totalPages: _totalPages, totalCount: _totalCount, visibleCount: rows.length, pageSize: 12, itemLabel: 'assessments', onPageChanged: (pg) { setState(() => _page = pg); _load(); }),
      ],
    );
  }
}

/// Report 6: Engagement & Activity (Screenshot 8)
class LmsEngagementReportsTab extends StatefulWidget {
  final Map<String, dynamic> filters;
  final Map<String, dynamic> globalFilterPayload;
  const LmsEngagementReportsTab({super.key, required this.filters, required this.globalFilterPayload});

  @override
  State<LmsEngagementReportsTab> createState() => _LmsEngagementReportsTabState();
}

class _LmsEngagementReportsTabState extends State<LmsEngagementReportsTab> {
  final LmsApiService _api = LmsApiService.instance;
  bool _loading = true;
  int _page = 1;
  int _totalPages = 1;
  int _totalCount = 0;
  int _subTab = 0; // 0: Course Engagement, 1: Activity Timeline
  String _sortBy = 'lesson_views';
  bool _sortAsc = false;
  Map<String, dynamic> _data = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant LmsEngagementReportsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.globalFilterPayload.toString() != widget.globalFilterPayload.toString()) {
      _page = 1;
      _load();
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await _api.getEnterpriseReport('engagement_activity', payload: {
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
    final trend = ((charts['activity_trend'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final breakdown = ((charts['content_breakdown'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final timeline = ((charts['activity_timeline'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final rows = ((_data['rows'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

    final segColors = [p.primary, p.success, p.purple, p.warning, p.teal, p.danger];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_loading) const LinearProgressIndicator(minHeight: 2.5),
        LmsStudioKpiStrip(
          items: [
            LmsKpiItem(icon: Icons.groups_rounded, value: '${kpis['assigned_learners'] ?? 0}', label: 'Assigned Learners', color: p.purple),
            LmsKpiItem(icon: Icons.play_circle_filled_rounded, value: '${kpis['active_learners'] ?? 0}', label: 'Active Learners (30d)', color: p.primary),
            LmsKpiItem(icon: Icons.today_rounded, value: '${kpis['daily_active_learners'] ?? 0}', label: 'Daily Active', color: p.success),
            LmsKpiItem(icon: Icons.schedule_rounded, value: LmsPalette.formatMinutes((kpis['avg_learning_minutes'] as num?)?.toInt() ?? 0), label: 'Avg. Time/Learner', color: p.warning),
            LmsKpiItem(icon: Icons.touch_app_rounded, value: '${kpis['lesson_views'] ?? 0}', label: 'Lesson Views', color: p.teal),
            LmsKpiItem(icon: Icons.star_rounded, value: '${kpis['total_xp_earned'] ?? 0}', label: 'Total XP Earned', color: p.xpGold),
          ],
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (ctx, c) {
            final wide = c.maxWidth >= 900;
            final trendCard = LmsTrendLineChartCard(title: 'Learning Activity Trend (Sessions)', points: trend, suffix: '');
            final donutCard = LmsDonutChartCard(
              title: 'Content Engagement by Type',
              centerPrimary: '${kpis['lesson_views'] ?? 0}',
              centerSecondary: 'Total\nViews',
              segments: breakdown.asMap().entries.map((e) => LmsDonutSegment(
                key: e.value['content_type'].toString(),
                label: e.value['content_type'].toString().toUpperCase(),
                value: ((e.value['views_count'] as num?) ?? 0).toDouble(),
                color: segColors[e.key % segColors.length],
              )).toList(),
            );
            if (wide) {
              return Row(children: [Expanded(child: trendCard), const SizedBox(width: 14), Expanded(child: donutCard)]);
            }
            return Column(children: [trendCard, const SizedBox(height: 12), donutCard]);
          },
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(label: const Text('Course Engagement'), selected: _subTab == 0, onSelected: (_) => setState(() => _subTab = 0), selectedColor: p.primary, labelStyle: TextStyle(color: _subTab == 0 ? Colors.white : p.text, fontWeight: FontWeight.w700), showCheckmark: false),
            ChoiceChip(label: Text('Live Activity Timeline (${timeline.length})'), selected: _subTab == 1, onSelected: (_) => setState(() => _subTab = 1), selectedColor: p.primary, labelStyle: TextStyle(color: _subTab == 1 ? Colors.white : p.text, fontWeight: FontWeight.w700), showCheckmark: false),
          ],
        ),
        const SizedBox(height: 10),
        if (_subTab == 0)
          Container(
            width: double.infinity,
            decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Builder(builder: (context) {
                const colKeys = ['course_title', 'enrolled', 'active_learners', 'lesson_views', 'avg_minutes_learner', 'engagement_rate', 'xp_earned'];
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
                  DataColumn(onSort: (_, __) => toggleSort('course_title'), label: const Text('Course / Subject')),
                  DataColumn(numeric: true, onSort: (_, __) => toggleSort('enrolled'), label: const Text('Enrolled')),
                  DataColumn(numeric: true, onSort: (_, __) => toggleSort('active_learners'), label: const Text('Active Learners')),
                  DataColumn(numeric: true, onSort: (_, __) => toggleSort('lesson_views'), label: const Text('Lesson Views')),
                  DataColumn(numeric: true, onSort: (_, __) => toggleSort('avg_minutes_learner'), label: const Text('Avg. Time/Learner')),
                  DataColumn(numeric: true, onSort: (_, __) => toggleSort('engagement_rate'), label: const Text('Engagement Rate')),
                  DataColumn(numeric: true, onSort: (_, __) => toggleSort('xp_earned'), label: const Text('XP Earned')),
                ],
                rows: rows.map((r) {
                  final eng = (r['engagement_rate'] as num?)?.toDouble() ?? 0;
                  return DataRow(cells: [
                    DataCell(Text('${r['course_title']} (${r['subject_name']})', style: TextStyle(color: p.text, fontWeight: FontWeight.w700))),
                    DataCell(Text('${r['enrolled'] ?? 0}')),
                    DataCell(Text('${r['active_learners'] ?? 0}')),
                    DataCell(Text('${r['lesson_views'] ?? 0}')),
                    DataCell(Text('${r['avg_minutes_learner'] ?? 0} min')),
                    DataCell(Text('$eng%', style: TextStyle(color: eng >= 60 ? p.success : p.warning, fontWeight: FontWeight.w800))),
                    DataCell(Text('${r['xp_earned'] ?? 0} XP', style: TextStyle(color: p.xpGold, fontWeight: FontWeight.w700))),
                  ]);
                }).toList(),
              );
              }),
            ),
          )
        else
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
            child: Column(
              children: timeline.map((ev) => ListTile(
                dense: true,
                leading: LmsStatusBadge((ev['event_type'] ?? 'text').toString().toUpperCase(), p.primary),
                title: Text('${ev['student_name']} — ${ev['activity']}: ${ev['lesson_title']}', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 12.5)),
                subtitle: Text('${ev['course_title']} • ${DateFormatter.formatDateTime(ev['timestamp'], fallback: '')}', style: TextStyle(color: p.textMuted, fontSize: 11)),
              )).toList(),
            ),
          ),
        const SizedBox(height: 12),
        LmsServerPaginationBar(page: _page, totalPages: _totalPages, totalCount: _totalCount, visibleCount: rows.length, pageSize: 12, itemLabel: 'courses', onPageChanged: (pg) { setState(() => _page = pg); _load(); }),
      ],
    );
  }
}

/// Report 7 / Module 10: Completion & Certificates (Screenshot 9)
class LmsCompletionCertificatesTab extends StatefulWidget {
  final Map<String, dynamic> filters;
  final Map<String, dynamic> globalFilterPayload;
  const LmsCompletionCertificatesTab({super.key, required this.filters, required this.globalFilterPayload});

  @override
  State<LmsCompletionCertificatesTab> createState() => _LmsCompletionCertificatesTabState();
}

class _LmsCompletionCertificatesTabState extends State<LmsCompletionCertificatesTab> {
  final LmsApiService _api = LmsApiService.instance;
  bool _loading = true;
  int _page = 1;
  int _totalPages = 1;
  int _totalCount = 0;
  int _subTab = 0; // 0: Course Completion, 1: Issued & Revoked Certificates
  String _sortBy = 'completed';
  bool _sortAsc = false;
  Map<String, dynamic> _data = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant LmsCompletionCertificatesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.globalFilterPayload.toString() != widget.globalFilterPayload.toString()) {
      _page = 1;
      _load();
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await _api.getEnterpriseReport('completion_certificates', payload: {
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

  Future<void> _openRulesDialog(Map<String, dynamic> courseRow) async {
    final p = LmsPalette.of(context);
    final rules = Map<String, dynamic>.from(courseRow['certificate_eligibility_rules'] as Map? ?? {});
    final templates = ((widget.filters['certificate_templates'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    bool enabled = courseRow['enable_certificates'] == true;
    final minPctCtrl = TextEditingController(text: (rules['min_completion_pct'] ?? 100).toString());
    bool reqQuiz = rules['require_quizzes'] != false;
    String? selTemplate = courseRow['certificate_template_id']?.toString();

    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          backgroundColor: p.surface,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: Text('Eligibility & Branding — ${courseRow['course_title']}'),
          content: SizedBox(
            width: math.min(460.0, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SwitchListTile(contentPadding: EdgeInsets.zero, value: enabled, onChanged: (v) => setSt(() => enabled = v), title: const Text('Enable Completion Certificate for Course')),
                  TextField(controller: minPctCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Minimum Completion Percentage (%)', border: OutlineInputBorder())),
                  SwitchListTile(contentPadding: EdgeInsets.zero, value: reqQuiz, onChanged: (v) => setSt(() => reqQuiz = v), title: const Text('Require Passing All Linked Quizzes')),
                  if (templates.isNotEmpty)
                    AppSearchableDropdownFormField<String?>.fromMenuItems(
                      key: ValueKey('cert_tpl_${selTemplate ?? 'def'}'),
                      initialValue: templates.any((t) => t['id'].toString() == selTemplate) ? selTemplate : null,
                      allowClear: true,
                      decoration: const InputDecoration(labelText: 'ERP Certificate Template (Optional)', border: OutlineInputBorder()),
                      items: [const DropdownMenuItem(value: null, child: Text('Default EduSHAMIIT Certificate')), ...templates.map((t) => DropdownMenuItem(value: t['id'].toString(), child: Text(t['name'].toString())))],
                      onChanged: (v) => setSt(() => selTemplate = v),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save Rules')),
          ],
        ),
      ),
    );
    if (ok == true) {
      await _api.runCertificateOp('save_eligibility_rules', payload: {
        'course_id': courseRow['course_id'],
        'enable_certificates': enabled,
        'template_id': selTemplate,
        'rules': {'min_completion_pct': num.tryParse(minPctCtrl.text) ?? 100, 'require_quizzes': reqQuiz},
      });
      _load();
    }
  }

  Future<void> _openVerifyDialog() async {
    final p = LmsPalette.of(context);
    final codeCtrl = TextEditingController();
    Map<String, dynamic>? result;
    await showDialog(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          backgroundColor: p.surface,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: const Text('Verify LMS Certificate Authenticity'),
          content: SizedBox(
            width: math.min(440.0, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: codeCtrl, decoration: const InputDecoration(labelText: 'Certificate Number or Verification Token', border: OutlineInputBorder())),
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    onPressed: () async {
                      if (codeCtrl.text.trim().isEmpty) return;
                      final res = await _api.verifyCertificatePublic(codeCtrl.text.trim());
                      setSt(() => result = res);
                    },
                    icon: const Icon(Icons.verified_user_rounded),
                    label: const Text('Verify Certificate'),
                  ),
                  if (result != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: (result!['valid'] == true ? p.success : p.danger).withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: result!['valid'] == true ? p.success : p.danger),
                      ),
                      child: result!['certificate'] != null
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(result!['valid'] == true ? 'VALID CERTIFICATE' : 'INVALID / REVOKED', style: TextStyle(color: result!['valid'] == true ? p.success : p.danger, fontWeight: FontWeight.w900)),
                                Text('Holder: ${result!['certificate']['student_name']}'),
                                Text('Course: ${result!['certificate']['course_title']}'),
                                Text('Number: ${result!['certificate']['certificate_number']}'),
                              ],
                            )
                          : Text(result!['message']?.toString() ?? 'Certificate not found', style: TextStyle(color: p.danger)),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    if (_loading && _data.isEmpty) return const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()));
    final kpis = Map<String, dynamic>.from(_data['kpis'] as Map? ?? {});
    final charts = Map<String, dynamic>.from(_data['charts'] as Map? ?? {});
    final donut = Map<String, dynamic>.from(charts['completion_donut'] as Map? ?? {});
    final certs = ((charts['certificates'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final rows = ((_data['rows'] as List?) ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_loading) const LinearProgressIndicator(minHeight: 2.5),
        LmsStudioKpiStrip(
          items: [
            LmsKpiItem(icon: Icons.groups_rounded, value: '${kpis['enrolled_learners'] ?? 0}', label: 'Enrolled Learners', color: p.purple),
            LmsKpiItem(icon: Icons.check_circle_rounded, value: '${kpis['completed_courses'] ?? 0}', label: 'Completed Courses', color: p.success),
            LmsKpiItem(icon: Icons.hourglass_bottom_rounded, value: '${kpis['in_progress'] ?? 0}', label: 'In Progress', color: p.primary),
            LmsKpiItem(icon: Icons.workspace_premium_rounded, value: '${kpis['certificates_issued'] ?? 0}', label: 'Issued Certificates', color: p.xpGold),
            LmsKpiItem(icon: Icons.download_done_rounded, value: '${kpis['certificates_downloaded'] ?? 0}', label: 'Downloads', color: p.teal),
            LmsKpiItem(icon: Icons.block_rounded, value: '${kpis['certificates_revoked'] ?? 0}', label: 'Revoked', color: p.danger),
          ],
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (ctx, c) {
            final wide = c.maxWidth >= 900;
            final donutCard = LmsDonutChartCard(
              title: 'Completion by Course',
              centerPrimary: '${donut['rate'] ?? 0}%',
              centerSecondary: 'Overall\nCompletion',
              segments: [
                LmsDonutSegment(key: 'completed', label: 'Completed', value: ((donut['completed'] as num?) ?? 0).toDouble(), color: p.success),
                LmsDonutSegment(key: 'in_progress', label: 'In Progress', value: ((donut['in_progress'] as num?) ?? 0).toDouble(), color: p.primary),
                LmsDonutSegment(key: 'not_started', label: 'Not Started', value: ((donut['not_started'] as num?) ?? 0).toDouble(), color: p.warning),
              ],
            );
            final certSummaryCard = Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: p.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text('Certificate Security & Verification', style: TextStyle(color: p.text, fontWeight: FontWeight.w800, fontSize: 14.5))),
                      OutlinedButton.icon(onPressed: _openVerifyDialog, icon: const Icon(Icons.qr_code_scanner_rounded, size: 16), label: const Text('Verify Code')),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text('Total Active Certificates Issued: ${kpis['certificates_issued'] ?? 0}', style: TextStyle(color: p.text, fontWeight: FontWeight.w700, fontSize: 13)),
                  const SizedBox(height: 4),
                  Text('PDF Downloads Recorded: ${kpis['certificates_downloaded'] ?? 0}  •  Revoked Certificates: ${kpis['certificates_revoked'] ?? 0}', style: TextStyle(color: p.textMuted, fontSize: 12)),
                  const SizedBox(height: 10),
                  Text('All certificates enforce configured completion percentage & quiz pass criteria and generate tamper-evident unique serial numbers.', style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                ],
              ),
            );
            if (wide) return Row(children: [Expanded(child: donutCard), const SizedBox(width: 14), Expanded(child: certSummaryCard)]);
            return Column(children: [donutCard, const SizedBox(height: 12), certSummaryCard]);
          },
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(label: const Text('Course Completion & Bulk Issuance'), selected: _subTab == 0, onSelected: (_) => setState(() => _subTab = 0), selectedColor: p.primary, labelStyle: TextStyle(color: _subTab == 0 ? Colors.white : p.text, fontWeight: FontWeight.w700), showCheckmark: false),
            ChoiceChip(label: Text('Issued & Revoked Certificates (${certs.length})'), selected: _subTab == 1, onSelected: (_) => setState(() => _subTab = 1), selectedColor: p.primary, labelStyle: TextStyle(color: _subTab == 1 ? Colors.white : p.text, fontWeight: FontWeight.w700), showCheckmark: false),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: _subTab == 0
                ? Builder(builder: (context) {
                    const colKeys = ['course_title', 'enrolled', 'completed', 'completion_rate', 'certificates_issued', null, null];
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
                      DataColumn(onSort: (_, __) => toggleSort('course_title'), label: const Text('Course / Subject')),
                      DataColumn(numeric: true, onSort: (_, __) => toggleSort('enrolled'), label: const Text('Enrolled')),
                      DataColumn(numeric: true, onSort: (_, __) => toggleSort('completed'), label: const Text('Completed')),
                      DataColumn(numeric: true, onSort: (_, __) => toggleSort('completion_rate'), label: const Text('Rate')),
                      DataColumn(numeric: true, onSort: (_, __) => toggleSort('certificates_issued'), label: const Text('Issued')),
                      const DataColumn(label: Text('Downloads')),
                      const DataColumn(label: Text('Actions')),
                    ],
                    rows: rows.map((r) => DataRow(cells: [
                      DataCell(Text('${r['course_title']} (${r['subject_name']})', style: TextStyle(color: p.text, fontWeight: FontWeight.w700))),
                      DataCell(Text('${r['enrolled']}')),
                      DataCell(Text('${r['completed']}')),
                      DataCell(Text('${r['completion_rate']}%', style: TextStyle(color: p.success, fontWeight: FontWeight.w800))),
                      DataCell(Text('${r['certificates_issued']}')),
                      DataCell(Text('${r['certificates_downloaded']}')),
                      DataCell(
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () => _openRulesDialog(r),
                              icon: const Icon(Icons.tune_rounded, size: 15),
                              label: const Text('Rules'),
                            ),
                            const SizedBox(width: 6),
                            ElevatedButton.icon(
                              onPressed: () async {
                                final out = await _api.runCertificateOp('bulk_issue_eligible', payload: {'course_id': r['course_id']});
                                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Issued ${out['issued_count'] ?? 0} certificate(s) for eligible completers!')));
                                _load();
                              },
                              style: ElevatedButton.styleFrom(backgroundColor: p.primary, foregroundColor: Colors.white),
                              icon: const Icon(Icons.workspace_premium_rounded, size: 15),
                              label: const Text('Issue Eligible'),
                            ),
                          ],
                        ),
                      ),
                    ])).toList(),
                  );
                  })
                : ResizableDataTable(
                    headingRowColor: WidgetStatePropertyAll(p.surfaceAlt),
                    columns: const [
                      DataColumn(label: Text('Certificate No')),
                      DataColumn(label: Text('Student')),
                      DataColumn(label: Text('Course')),
                      DataColumn(label: Text('Completion')),
                      DataColumn(label: Text('Status')),
                      DataColumn(label: Text('Actions')),
                    ],
                    rows: certs.map((c) {
                      final isRev = c['status'] == 'revoked';
                      return DataRow(cells: [
                        DataCell(Text(c['certificate_number']?.toString() ?? '', style: TextStyle(color: p.primary, fontWeight: FontWeight.w700, fontFamily: 'monospace'))),
                        DataCell(Text('${c['student_name']}')),
                        DataCell(Text('${c['course_title']}')),
                        DataCell(Text('${c['completion_pct']}%')),
                        DataCell(LmsStatusBadge(isRev ? 'REVOKED' : 'ISSUED', isRev ? p.danger : p.success)),
                        DataCell(
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!isRev)
                                IconButton(
                                  tooltip: 'Download PDF',
                                  icon: Icon(Icons.picture_as_pdf_rounded, size: 18, color: p.primary),
                                  onPressed: () => _api.downloadCertificatePdf(c['id'].toString(), '${c['certificate_number']}.pdf'),
                                ),
                              if (!isRev)
                                IconButton(
                                  tooltip: 'Revoke Certificate',
                                  icon: Icon(Icons.block_rounded, size: 18, color: p.danger),
                                  onPressed: () async {
                                    await _api.runCertificateOp('revoke', payload: {'certificate_id': c['id'], 'reason': 'Revoked from LMS Studio'});
                                    _load();
                                  },
                                ),
                            ],
                          ),
                        ),
                      ]);
                    }).toList(),
                  ),
          ),
        ),
        const SizedBox(height: 12),
        LmsServerPaginationBar(page: _page, totalPages: _totalPages, totalCount: _totalCount, visibleCount: rows.length, pageSize: 12, itemLabel: 'courses', onPageChanged: (pg) { setState(() => _page = pg); _load(); }),
      ],
    );
  }
}
