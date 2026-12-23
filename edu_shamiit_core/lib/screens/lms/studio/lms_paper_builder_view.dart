import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:edu_shamiit_core/screens/exams/screens/exam_paper_builder_screen.dart';
import 'package:edu_shamiit_core/utils/math_formatter.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import '../services/lms_api_service.dart';
import '../widgets/lms_palette.dart';
import 'lms_studio_shared_widgets.dart';
import '../../../utils/date_formatter.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
/// Module 4: Enterprise Paper / Quiz Builder & Template Library
/// Reuses public.exams, exam_sections, exam_questions, exam_paper_blueprints & public.question_bank.
class StudioPaperQuizBuilderView extends StatefulWidget {
  final Map<String, dynamic> filters;
  final VoidCallback? onDataChanged;

  const StudioPaperQuizBuilderView({
    super.key,
    required this.filters,
    this.onDataChanged,
  });

  @override
  State<StudioPaperQuizBuilderView> createState() =>
      _StudioPaperQuizBuilderViewState();
}

class _StudioPaperQuizBuilderViewState
    extends State<StudioPaperQuizBuilderView> {
  final LmsApiService _api = LmsApiService.instance;
  final _searchCtrl = TextEditingController();
  Timer? _debounce;

  bool _loading = true;
  String? _error;
  bool _gridMode = false;
  String _tab = 'all';
  String _sort = 'recently_updated';
  String? _sortBy;
  bool _sortAsc = false;
  int _page = 1;
  final int _pageSize = 12;
  int _total = 0;

  // Filters
  String? _academicSession;
  String? _courseId;
  String? _subjectId;
  String? _chapterId;
  String? _assessmentType;
  String? _difficulty;
  String? _status;
  String? _createdBy;

  Map<String, dynamic> _kpis = {};
  List<Map<String, dynamic>> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Map<String, dynamic> _buildPayload() => {
        'tab': _tab,
        'search': _searchCtrl.text.trim(),
        'sort': _sort,
        if (_sortBy != null) 'sort_by': _sortBy,
        if (_sortBy != null) 'sort_dir': _sortAsc ? 'ASC' : 'DESC',
        if (_sortBy != null) 'sort_order': _sortAsc ? 'ASC' : 'DESC',
        'page': _page,
        'page_size': _pageSize,
        if (_academicSession != null) 'academic_session': _academicSession,
        if (_courseId != null) 'course_id': _courseId,
        if (_subjectId != null) 'subject_id': _subjectId,
        if (_chapterId != null) 'chapter_id': _chapterId,
        if (_assessmentType != null) 'assessment_type': _assessmentType,
        if (_difficulty != null) 'difficulty': _difficulty,
        if (_status != null) 'status': _status,
        if (_createdBy != null) 'created_by': _createdBy,
      };

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await _api.runStudioPaperBuilderOp('overview',
          payload: _buildPayload());
      if (!mounted) return;
      setState(() {
        _kpis = Map<String, dynamic>.from(res['kpis'] as Map? ?? {});
        _items = ((res['items'] as List?) ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _total = (res['total'] as num?)?.toInt() ?? 0;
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

  void _resetFilters() {
    setState(() {
      _academicSession = null;
      _courseId = null;
      _subjectId = null;
      _chapterId = null;
      _assessmentType = null;
      _difficulty = null;
      _status = null;
      _createdBy = null;
      _searchCtrl.clear();
      _page = 1;
    });
    _load();
  }

  Future<void> _openBuilder(
      {String? examId,
      String initialKind = 'quiz',
      Map<String, dynamic>? templateData}) async {
    Map<String, dynamic>? detail;
    if (examId != null) {
      detail = await _api
          .runStudioPaperBuilderOp('get_detail', payload: {'exam_id': examId});
    }
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PaperQuizWizardDialog(
        filters: widget.filters,
        api: _api,
        initialDetail: detail,
        initialKind: initialKind,
        templateData: templateData,
      ),
    );
    if (saved == true) {
      _load();
      widget.onDataChanged?.call();
    }
  }

  Future<void> _openTemplateLibrary() async {
    final p = LmsPalette.of(context);
    final res = await _api.runStudioPaperBuilderOp('list_templates');
    final templates = ((res['templates'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    if (!mounted) return;

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: Row(
          children: [
            Icon(Icons.bookmarks_outlined, color: p.primary),
            const SizedBox(width: 8),
            Expanded(
                child: Text(
                    'Paper & Quiz Template Library (${templates.length})',
                    style:
                        TextStyle(color: p.text, fontWeight: FontWeight.w800))),
          ],
        ),
        content: SizedBox(
          width: math.min(680.0, MediaQuery.sizeOf(ctx).width - 80),
          height: math.min(430.0, MediaQuery.sizeOf(ctx).height * 0.65),
          child: templates.isEmpty
              ? Center(
                  child: Text(
                      'No saved templates yet. Save any Paper or Quiz configuration as a template from the Builder.',
                      style: TextStyle(color: p.textMuted)))
              : ListView.separated(
                  itemCount: templates.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final t = templates[i];
                    return ListTile(
                      leading: CircleAvatar(
                          backgroundColor: p.primary.withValues(alpha: 0.12),
                          child: Icon(
                              t['template_kind'] == 'quiz'
                                  ? Icons.bolt_rounded
                                  : Icons.description_outlined,
                              color: p.primary)),
                      title: Text(t['title']?.toString() ?? '',
                          style: TextStyle(
                              color: p.text, fontWeight: FontWeight.w700)),
                      subtitle: Text(
                          '${t['template_kind'].toString().toUpperCase()} • ${t['subject_name']} • ${t['total_marks']} marks • ${t['duration_minutes']} mins',
                          style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                      trailing: Wrap(
                        spacing: 6,
                        children: [
                          ElevatedButton(
                            onPressed: () {
                              Navigator.pop(ctx);
                              _openBuilder(
                                  initialKind:
                                      t['template_kind']?.toString() ?? 'paper',
                                  templateData: t);
                            },
                            style: ElevatedButton.styleFrom(
                                backgroundColor: p.primary,
                                foregroundColor: Colors.white),
                            child: const Text('Use Template'),
                          ),
                          IconButton(
                            tooltip: 'Duplicate',
                            icon: const Icon(Icons.copy_rounded, size: 17),
                            onPressed: () async {
                              await _api.runStudioPaperBuilderOp(
                                  'duplicate_template',
                                  payload: {'template_id': t['id']});
                              if (ctx.mounted) Navigator.pop(ctx);
                              _openTemplateLibrary();
                            },
                          ),
                          IconButton(
                            tooltip: 'Delete',
                            icon: Icon(Icons.delete_outline,
                                color: p.danger, size: 17),
                            onPressed: () async {
                              await _api.runStudioPaperBuilderOp(
                                  'delete_template',
                                  payload: {'template_id': t['id']});
                              if (ctx.mounted) Navigator.pop(ctx);
                              _openTemplateLibrary();
                            },
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close'))
        ],
      ),
    );
  }

  Future<void> _previewAssessment(Map<String, dynamic> it) async {
    final p = LmsPalette.of(context);
    final detail = await _api
        .runStudioPaperBuilderOp('get_detail', payload: {'exam_id': it['id']});
    if (!mounted) return;
    final exam = Map<String, dynamic>.from(detail['exam'] as Map? ?? {});
    final sections = ((detail['sections'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final questions = ((detail['questions'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    bool mobileView = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (c, setSt) => Dialog(
          backgroundColor: p.surface,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          child: SizedBox(
            width: math.min(
                mobileView ? 400.0 : 840.0, MediaQuery.sizeOf(c).width - 32),
            height: math.min(600.0, MediaQuery.sizeOf(c).height * 0.88),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 12, 8),
                  child: LayoutBuilder(
                    builder: (_, box) {
                      final compact = box.maxWidth < 600;
                      final titleCol = Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(exam['title']?.toString() ?? 'Preview',
                              style: TextStyle(
                                  color: p.text,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16)),
                          Text(
                              '${exam['duration_minutes'] ?? 30} mins • ${exam['total_marks'] ?? 100} marks • ${questions.length} Questions',
                              style:
                                  TextStyle(color: p.textMuted, fontSize: 12)),
                        ],
                      );
                      final controls = Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SegmentedButton<bool>(
                            segments: const [
                              ButtonSegment(
                                  value: false,
                                  icon: Icon(Icons.desktop_windows_outlined,
                                      size: 15),
                                  label: Text('Desktop')),
                              ButtonSegment(
                                  value: true,
                                  icon:
                                      Icon(Icons.smartphone_outlined, size: 15),
                                  label: Text('Mobile')),
                            ],
                            selected: {mobileView},
                            onSelectionChanged: (v) =>
                                setSt(() => mobileView = v.first),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _api.downloadStudioPaperPdf(
                                it['id'].toString(),
                                copyType: 'student'),
                            icon: const Icon(Icons.print_outlined, size: 16),
                            label: const Text('Student PDF'),
                          ),
                        ],
                      );
                      if (compact) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(child: titleCol),
                                IconButton(
                                    onPressed: () => Navigator.pop(ctx),
                                    icon: const Icon(Icons.close_rounded)),
                              ],
                            ),
                            const SizedBox(height: 8),
                            controls,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: titleCol),
                          controls,
                          IconButton(
                              onPressed: () => Navigator.pop(ctx),
                              icon: const Icon(Icons.close_rounded)),
                        ],
                      );
                    },
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if ((exam['instructions']?.toString() ?? '').isNotEmpty)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                                color: p.surfaceAlt,
                                borderRadius: BorderRadius.circular(10)),
                            child: Text('Instructions: ${exam['instructions']}',
                                style:
                                    TextStyle(color: p.text, fontSize: 12.5)),
                          ),
                        if (sections.isNotEmpty)
                          Wrap(
                            spacing: 6,
                            children: sections
                                .map((s) => LmsStatusBadge(
                                    '${s['name']} (${s['max_marks']}m)',
                                    p.primary))
                                .toList(),
                          ),
                        const SizedBox(height: 10),
                        if (questions.isEmpty)
                          Text('No questions added to this assessment yet.',
                              style: TextStyle(color: p.textMuted))
                        else
                          ...questions.asMap().entries.map((e) {
                            final q = e.value;
                            final opts = (q['options'] as List? ?? [])
                                .map((o) => o.toString())
                                .toList();
                            return Card(
                              color: p.surfaceAlt,
                              elevation: 0,
                              margin: const EdgeInsets.only(bottom: 10),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Text('Q${e.key + 1}.',
                                            style: TextStyle(
                                                color: p.primary,
                                                fontWeight: FontWeight.w800)),
                                        const Spacer(),
                                        Text('${q['marks'] ?? 1} marks',
                                            style: TextStyle(
                                                color: p.textMuted,
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700)),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                        MathFormatter.cleanMathExpressions(
                                            q['question_text']?.toString() ??
                                                ''),
                                        style: TextStyle(
                                            color: p.text,
                                            fontWeight: FontWeight.w700)),
                                    if (opts.isNotEmpty) ...[
                                      const SizedBox(height: 6),
                                      ...opts.asMap().entries.map((o) => Text(
                                          '   ${String.fromCharCode(65 + o.key)}) ${MathFormatter.cleanMathExpressions(o.value)}',
                                          style: TextStyle(
                                              color: p.textMuted,
                                              fontSize: 12.5))),
                                    ],
                                  ],
                                ),
                              ),
                            );
                          }),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showAnalyticsSummary(Map<String, dynamic> it) async {
    final p = LmsPalette.of(context);
    final detail = await _api
        .runStudioPaperBuilderOp('get_detail', payload: {'exam_id': it['id']});
    if (!mounted) return;
    final exam = Map<String, dynamic>.from(detail['exam'] as Map? ?? {});
    final versions = ((detail['versions'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: Text('Assessment Analytics & Versions: ${it['title']}',
            style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: math.min(520.0, MediaQuery.sizeOf(ctx).width - 80),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    LmsStatusBadge(
                        'Attempts: ${it['attempt_count'] ?? 0}', p.primary),
                    LmsStatusBadge(
                        'Pass %: ${exam['pass_percentage'] ?? 0}%', p.success),
                    LmsStatusBadge(
                        'Avg Score: ${exam['average_score'] ?? 0}', p.info),
                    LmsStatusBadge(
                        'Questions: ${it['question_count'] ?? 0}', p.purple),
                  ],
                ),
                const SizedBox(height: 14),
                Text('Saved Paper Versions (${versions.length})',
                    style:
                        TextStyle(color: p.text, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                if (versions.isEmpty)
                  Text('Initial draft version.',
                      style: TextStyle(color: p.textMuted, fontSize: 12))
                else
                  ...versions.take(5).map((v) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                            radius: 13,
                            child: Text('v${v['version_number']}',
                                style: const TextStyle(fontSize: 11))),
                        title: Text(v['paper_title']?.toString() ?? '',
                            style: TextStyle(
                                color: p.text,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700)),
                        subtitle: Text(
                            '${v['notes']} • ${DateFormatter.formatDate(v['created_at'], fallback: '')}',
                            style: TextStyle(color: p.textMuted, fontSize: 11)),
                      )),
              ],
            ),
          ),
        ),
        actions: [
          OutlinedButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) =>
                      ExamPaperBuilderScreen(examId: it['id'].toString())));
            },
            icon: const Icon(Icons.open_in_new_rounded, size: 16),
            label: const Text('Open Full Exam Builder'),
          ),
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final totalPages = (_total / _pageSize).ceil().clamp(1, 9999);
    final tabs = [
      ('all', 'All Papers & Quizzes (${_kpis['total_papers'] ?? 0})'),
      ('quizzes', 'Quizzes (${_kpis['total_quizzes'] ?? 0})'),
      ('papers', 'Question Papers (${_kpis['question_papers'] ?? 0})'),
      ('drafts', 'Drafts (${_kpis['drafts'] ?? 0})'),
      ('published', 'Published (${_kpis['published'] ?? 0})'),
      ('scheduled', 'Scheduled (${_kpis['scheduled'] ?? 0})'),
      ('archived', 'Archived (${_kpis['archived'] ?? 0})'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Header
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
                    child: Icon(Icons.design_services_outlined,
                        color: p.primary, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Paper / Quiz Builder',
                            style: TextStyle(
                                color: p.text,
                                fontWeight: FontWeight.w900,
                                fontSize: 17)),
                        Text(
                            'Build section-based question papers & online quizzes directly from ERP Question Bank.',
                            style: TextStyle(color: p.textMuted, fontSize: 12)),
                      ],
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                      onPressed: _openTemplateLibrary,
                      icon: const Icon(Icons.bookmarks_outlined, size: 17),
                      label: const Text('Template Library')),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context)
                        .push(MaterialPageRoute(
                            builder: (_) => const ExamPaperBuilderScreen()))
                        .then((_) => _load()),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('ERP Full Paper Builder'),
                  ),
                  PopupMenuButton<String>(
                    onSelected: (v) {
                      if (v == 'quiz') _openBuilder(initialKind: 'quiz');
                      if (v == 'paper') _openBuilder(initialKind: 'paper');
                      if (v == 'template') _openTemplateLibrary();
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                          value: 'quiz',
                          child: ListTile(
                              dense: true,
                              leading: Icon(Icons.bolt_rounded, size: 18),
                              title: Text('Create Quiz (Online / Timed)'))),
                      PopupMenuItem(
                          value: 'paper',
                          child: ListTile(
                              dense: true,
                              leading:
                                  Icon(Icons.description_outlined, size: 18),
                              title: Text(
                                  'Create Question Paper (Multi-Section)'))),
                      PopupMenuItem(
                          value: 'template',
                          child: ListTile(
                              dense: true,
                              leading: Icon(Icons.bookmarks_outlined, size: 18),
                              title: Text('Use Existing Template'))),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 9),
                      decoration: BoxDecoration(
                          gradient: p.primaryGradient,
                          borderRadius: BorderRadius.circular(10)),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.add_rounded,
                              color: Colors.white, size: 18),
                          SizedBox(width: 5),
                          Text('Create Paper / Quiz',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 12.5)),
                          SizedBox(width: 3),
                          Icon(Icons.arrow_drop_down_rounded,
                              color: Colors.white, size: 18),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 8 KPI Cards
        LmsStudioKpiStrip(
          items: [
            LmsKpiItem(
                icon: Icons.description_outlined,
                value: '${_kpis['total_papers'] ?? 0}',
                label: 'Total Assessments',
                color: p.primary,
                onTap: () => setState(() {
                      _tab = 'all';
                      _page = 1;
                      _load();
                    })),
            LmsKpiItem(
                icon: Icons.play_circle_outline,
                value: '${_kpis['total_quizzes'] ?? 0}',
                label: 'Quizzes',
                color: p.info,
                onTap: () => setState(() {
                      _tab = 'quizzes';
                      _page = 1;
                      _load();
                    })),
            LmsKpiItem(
                icon: Icons.article_outlined,
                value: '${_kpis['question_papers'] ?? 0}',
                label: 'Question Papers',
                color: p.purple,
                onTap: () => setState(() {
                      _tab = 'papers';
                      _page = 1;
                      _load();
                    })),
            LmsKpiItem(
                icon: Icons.check_circle_outline,
                value: '${_kpis['published'] ?? 0}',
                label: 'Published',
                color: p.success,
                onTap: () => setState(() {
                      _tab = 'published';
                      _page = 1;
                      _load();
                    })),
            LmsKpiItem(
                icon: Icons.edit_note_rounded,
                value: '${_kpis['drafts'] ?? 0}',
                label: 'Drafts',
                color: p.warning,
                onTap: () => setState(() {
                      _tab = 'drafts';
                      _page = 1;
                      _load();
                    })),
            LmsKpiItem(
                icon: Icons.event_available_outlined,
                value: '${_kpis['scheduled'] ?? 0}',
                label: 'Scheduled',
                color: p.teal,
                onTap: () => setState(() {
                      _tab = 'scheduled';
                      _page = 1;
                      _load();
                    })),
            LmsKpiItem(
                icon: Icons.archive_outlined,
                value: '${_kpis['archived'] ?? 0}',
                label: 'Archived',
                color: p.textMuted,
                onTap: () => setState(() {
                      _tab = 'archived';
                      _page = 1;
                      _load();
                    })),
            LmsKpiItem(
                icon: Icons.people_outline_rounded,
                value: '${_kpis['total_attempts'] ?? 0}',
                label: 'Total Attempts',
                color: p.success),
          ],
        ),
        const SizedBox(height: 14),

        // Scope Tabs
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
                    setState(() {
                      _tab = t.$1;
                      _page = 1;
                    });
                    _load();
                  },
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 14),

        // Sidebar + Listing
        LayoutBuilder(
          builder: (ctx, c) {
            final isWide = c.maxWidth >= 960;
            final filterCard = _buildFiltersSidebar(p);
            final body = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                      color: p.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: p.border)),
                  child: Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (!isWide)
                        OutlinedButton.icon(
                          onPressed: () => showModalBottomSheet(
                              context: context,
                              isScrollControlled: true,
                              builder: (_) => Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: SingleChildScrollView(
                                      child: filterCard))),
                          icon: const Icon(Icons.filter_list_rounded, size: 17),
                          label: const Text('Filters'),
                        ),
                      SizedBox(
                        width: isWide ? 340 : 230,
                        child: TextField(
                          controller: _searchCtrl,
                          onChanged: (_) {
                            _debounce?.cancel();
                            _debounce =
                                Timer(const Duration(milliseconds: 350), () {
                              _page = 1;
                              _load();
                            });
                          },
                          decoration: InputDecoration(
                            hintText:
                                'Search papers/quizzes by title, course, subject...',
                            isDense: true,
                            prefixIcon:
                                const Icon(Icons.search_rounded, size: 18),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 190,
                        child: AppSearchableDropdownFormField<
                            String>.fromMenuItems(
                          key: ValueKey('pb_sort_$_sort'),
                          initialValue: _sort,
                          isDense: true,
                          decoration: InputDecoration(
                              labelText: 'Sort by',
                              isDense: true,
                              border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10))),
                          items: const [
                            DropdownMenuItem(
                                value: 'recently_updated',
                                child: Text('Recently Updated')),
                            DropdownMenuItem(
                                value: 'most_attempts',
                                child: Text('Most Attempts')),
                            DropdownMenuItem(
                                value: 'total_marks',
                                child: Text('Total Marks')),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() {
                                _sort = v;
                                _page = 1;
                              });
                              _load();
                            }
                          },
                        ),
                      ),
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(
                              value: true,
                              icon: Icon(Icons.grid_view_rounded, size: 17)),
                          ButtonSegment(
                              value: false,
                              icon: Icon(Icons.view_list_rounded, size: 17)),
                        ],
                        selected: {_gridMode},
                        onSelectionChanged: (v) =>
                            setState(() => _gridMode = v.first),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (_loading && _items.isNotEmpty)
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
                          borderRadius: BorderRadius.circular(12)),
                      child: Text(_error!,
                          style: TextStyle(
                              color: p.danger, fontWeight: FontWeight.w700)))
                else if (_loading && _items.isEmpty)
                  const Padding(
                      padding: EdgeInsets.all(40),
                      child: Center(child: CircularProgressIndicator()))
                else if (_items.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(36),
                    decoration: BoxDecoration(
                        color: p.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: p.border)),
                    child: Column(
                      children: [
                        Icon(Icons.design_services_outlined,
                            size: 48, color: p.textMuted),
                        const SizedBox(height: 10),
                        Text('No papers or quizzes match your filters.',
                            style: TextStyle(
                                color: p.text, fontWeight: FontWeight.w700)),
                        TextButton.icon(
                            onPressed: _resetFilters,
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Reset Filters')),
                      ],
                    ),
                  )
                else if (_gridMode)
                  _buildGrid(p)
                else
                  _buildTable(p),
                const SizedBox(height: 12),
                LmsServerPaginationBar(
                  page: _page,
                  totalPages: totalPages,
                  totalCount: _total,
                  visibleCount: _items.length,
                  pageSize: _pageSize,
                  itemLabel: 'papers / quizzes',
                  onPageChanged: (pg) {
                    setState(() => _page = pg);
                    _load();
                  },
                ),
              ],
            );

            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 265, child: filterCard),
                  const SizedBox(width: 14),
                  Expanded(child: body),
                ],
              );
            }
            return body;
          },
        ),
      ],
    );
  }

  Widget _buildFiltersSidebar(LmsPalette p) {
    final sessions = (widget.filters['academic_sessions'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();
    final courses = (widget.filters['courses'] as List? ?? [])
        .map((e) => (e['id'].toString(), e['title'].toString()))
        .toList();
    final subjects = (widget.filters['subjects'] as List? ?? [])
        .map((e) => (e['id'].toString(), e['name'].toString()))
        .toList();
    final modules = (widget.filters['modules'] as List? ?? [])
        .where(
            (m) => _courseId == null || m['course_id']?.toString() == _courseId)
        .map((e) => (e['id'].toString(), e['title'].toString()))
        .toList();
    final paperTypes = (widget.filters['paper_types'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();
    final diffs = (widget.filters['question_difficulties'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();
    final statuses = (widget.filters['paper_statuses'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();
    final instructors = (widget.filters['instructors'] as List? ?? [])
        .map((e) => (e['id'].toString(), e['name'].toString()))
        .toList();

    return Material(
      color: p.surface,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: p.border)),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                    child: Text('Filters',
                        style: TextStyle(
                            color: p.text,
                            fontWeight: FontWeight.w800,
                            fontSize: 15),
                        overflow: TextOverflow.ellipsis)),
                TextButton(
                  style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  onPressed: _resetFilters,
                  child: const Text('Reset All'),
                ),
              ],
            ),
            const Divider(height: 12),
            LmsSearchableFilterDropdown(
                label: 'Academic Session',
                value: _academicSession,
                items: sessions,
                onChanged: (v) {
                  setState(() {
                    _academicSession = v;
                    _page = 1;
                  });
                  _load();
                }),
            LmsSearchableFilterDropdown(
                label: 'Course',
                value: _courseId,
                items: courses,
                onChanged: (v) {
                  setState(() {
                    _courseId = v;
                    _chapterId = null;
                    _page = 1;
                  });
                  _load();
                }),
            LmsSearchableFilterDropdown(
                label: 'Subject',
                value: _subjectId,
                items: subjects,
                onChanged: (v) {
                  setState(() {
                    _subjectId = v;
                    _page = 1;
                  });
                  _load();
                }),
            LmsSearchableFilterDropdown(
                label: 'Module',
                value: _chapterId,
                items: modules,
                onChanged: (v) {
                  setState(() {
                    _chapterId = v;
                    _page = 1;
                  });
                  _load();
                }),
            LmsSearchableFilterDropdown(
                label: 'Assessment Type',
                value: _assessmentType,
                items: [('quiz', 'Online Quiz'), ...paperTypes],
                onChanged: (v) {
                  setState(() {
                    _assessmentType = v;
                    _page = 1;
                  });
                  _load();
                }),
            LmsSearchableFilterDropdown(
                label: 'Difficulty',
                value: _difficulty,
                items: diffs,
                onChanged: (v) {
                  setState(() {
                    _difficulty = v;
                    _page = 1;
                  });
                  _load();
                }),
            LmsSearchableFilterDropdown(
                label: 'Status',
                value: _status,
                items: statuses,
                onChanged: (v) {
                  setState(() {
                    _status = v;
                    _page = 1;
                  });
                  _load();
                }),
            LmsSearchableFilterDropdown(
                label: 'Created By',
                value: _createdBy,
                items: instructors,
                onChanged: (v) {
                  setState(() {
                    _createdBy = v;
                    _page = 1;
                  });
                  _load();
                }),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                    child: ElevatedButton.icon(
                        onPressed: () {
                          _page = 1;
                          _load();
                        },
                        style: ElevatedButton.styleFrom(
                            backgroundColor: p.primary,
                            foregroundColor: Colors.white),
                        icon: const Icon(Icons.filter_alt_outlined, size: 16),
                        label: const Text('Apply'))),
                const SizedBox(width: 8),
                OutlinedButton(
                    onPressed: _resetFilters, child: const Text('Clear')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGrid(LmsPalette p) {
    return LayoutBuilder(
      builder: (ctx, c) {
        final cols = c.maxWidth >= 900 ? 2 : 1;
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: _items.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              mainAxisExtent: 175),
          itemBuilder: (_, i) {
            final it = _items[i];
            final kind = it['kind_label']?.toString() ?? 'Paper';
            final pub = it['is_published'] == true;
            return Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      LmsStatusBadge(kind, kind == 'Quiz' ? p.info : p.purple),
                      const SizedBox(width: 6),
                      LmsStatusBadge(it['status_label']?.toString() ?? 'Draft',
                          pub ? p.success : p.warning),
                      const Spacer(),
                      Text(
                          '${it['question_count'] ?? 0} Qs • ${it['total_marks'] ?? 100}m',
                          style: TextStyle(
                              color: p.text,
                              fontWeight: FontWeight.w800,
                              fontSize: 12)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(it['title']?.toString() ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: p.text,
                          fontWeight: FontWeight.w800,
                          fontSize: 14)),
                  Text(
                      '${it['subject_name']} • ${it['duration_minutes'] ?? 30} mins • ${it['attempt_count'] ?? 0} attempts',
                      style: TextStyle(color: p.textMuted, fontSize: 12)),
                  const Spacer(),
                  Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: _rowActions(p, it)),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildTable(LmsPalette p) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.border)),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Builder(builder: (context) {
          const colKeys = ['title', 'exam_type', 'course_title', 'subject_name', 'live_q_count', 'total_marks', 'difficulty_level', 'status', 'attempt_count', null];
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
          headingRowColor: WidgetStatePropertyAll(p.surfaceAlt),
          columns: [
            DataColumn(
                onSort: (_, __) => toggleSort('title'),
                label: const Text('Title',
                    style: TextStyle(fontWeight: FontWeight.w800))),
            DataColumn(
                onSort: (_, __) => toggleSort('exam_type'),
                label: const Text('Type',
                    style: TextStyle(fontWeight: FontWeight.w800))),
            DataColumn(
                onSort: (_, __) => toggleSort('course_title'),
                label: const Text('Course',
                    style: TextStyle(fontWeight: FontWeight.w800))),
            DataColumn(
                onSort: (_, __) => toggleSort('subject_name'),
                label: const Text('Subject',
                    style: TextStyle(fontWeight: FontWeight.w800))),
            DataColumn(
                numeric: true,
                onSort: (_, __) => toggleSort('live_q_count'),
                label: const Text('Questions',
                    style: TextStyle(fontWeight: FontWeight.w800))),
            DataColumn(
                numeric: true,
                onSort: (_, __) => toggleSort('total_marks'),
                label: const Text('Total Marks',
                    style: TextStyle(fontWeight: FontWeight.w800))),
            DataColumn(
                onSort: (_, __) => toggleSort('difficulty_level'),
                label: const Text('Difficulty',
                    style: TextStyle(fontWeight: FontWeight.w800))),
            DataColumn(
                onSort: (_, __) => toggleSort('status'),
                label: const Text('Status',
                    style: TextStyle(fontWeight: FontWeight.w800))),
            DataColumn(
                numeric: true,
                onSort: (_, __) => toggleSort('attempt_count'),
                label: const Text('Attempts',
                    style: TextStyle(fontWeight: FontWeight.w800))),
            const DataColumn(
                label: Text('Actions',
                    style: TextStyle(fontWeight: FontWeight.w800))),
          ],
          rows: _items.map((it) {
            final kind = it['kind_label']?.toString() ?? 'Paper';
            final diff =
                it['difficulty_level']?.toString().toLowerCase() ?? 'medium';
            final pub = it['is_published'] == true;
            return DataRow(
              cells: [
                DataCell(SizedBox(
                  width: 220,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(it['title']?.toString() ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: p.text,
                              fontWeight: FontWeight.w700,
                              fontSize: 13)),
                      Text(it['paper_type']?.toString() ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.textMuted, fontSize: 11)),
                    ],
                  ),
                )),
                DataCell(
                    LmsStatusBadge(kind, kind == 'Quiz' ? p.info : p.purple)),
                DataCell(Text(
                    (it['course_title']?.toString() ?? '').isEmpty
                        ? '-'
                        : it['course_title'].toString(),
                    style: TextStyle(color: p.textMuted, fontSize: 12))),
                DataCell(Text(it['subject_name']?.toString() ?? 'General',
                    style: TextStyle(color: p.text, fontSize: 12.5))),
                DataCell(Text('${it['question_count'] ?? 0}',
                    style:
                        TextStyle(color: p.text, fontWeight: FontWeight.w700))),
                DataCell(Text('${it['total_marks'] ?? 100}',
                    style:
                        TextStyle(color: p.text, fontWeight: FontWeight.w700))),
                DataCell(LmsStatusBadge(
                    diff.toUpperCase(),
                    diff == 'hard'
                        ? p.danger
                        : (diff == 'medium' ? p.warning : p.success))),
                DataCell(LmsStatusBadge(
                    it['status_label']?.toString() ?? 'Draft',
                    pub
                        ? p.success
                        : (it['is_archived'] == true
                            ? p.textMuted
                            : p.warning))),
                DataCell(Text('${it['attempt_count'] ?? 0}',
                    style:
                        TextStyle(color: p.text, fontWeight: FontWeight.w700))),
                DataCell(Row(
                    mainAxisSize: MainAxisSize.min,
                    children: _rowActions(p, it))),
              ],
            );
          }).toList(),
        );
        }),
      ),
    );
  }

  List<Widget> _rowActions(LmsPalette p, Map<String, dynamic> it) {
    final isArch = it['is_archived'] == true;
    final isPub = it['is_published'] == true;
    return [
      IconButton(
          tooltip: 'Preview',
          icon: const Icon(Icons.visibility_outlined, size: 18),
          onPressed: () => _previewAssessment(it)),
      IconButton(
          tooltip: 'Edit Builder',
          icon: const Icon(Icons.edit_outlined, size: 18),
          onPressed: () => _openBuilder(examId: it['id'].toString())),
      IconButton(
          tooltip: 'Analytics & Versions',
          icon: const Icon(Icons.analytics_outlined, size: 18),
          onPressed: () => _showAnalyticsSummary(it)),
      IconButton(
        tooltip: 'Duplicate',
        icon: const Icon(Icons.copy_rounded, size: 17),
        onPressed: () async {
          await _api.runStudioPaperBuilderOp('duplicate',
              payload: {'exam_id': it['id']});
          _load();
        },
      ),
      PopupMenuButton<String>(
        icon: const Icon(Icons.more_horiz_rounded, size: 18),
        onSelected: (v) async {
          if (v == 'publish' ||
              v == 'unpublish' ||
              v == 'archive' ||
              v == 'restore') {
            await _api.runStudioPaperBuilderOp(v,
                payload: {'exam_id': it['id'], 'title': it['title']});
            _load();
          } else if (v == 'pdf_student') {
            _api.downloadStudioPaperPdf(it['id'].toString(),
                copyType: 'student');
          } else if (v == 'pdf_key') {
            _api.downloadStudioPaperPdf(it['id'].toString(),
                copyType: 'answer_key');
          } else if (v == 'save_tpl') {
            await _api.runStudioPaperBuilderOp('save_template', payload: {
              'title': '${it['title']} Template',
              'template_kind':
                  (it['kind_label']?.toString().toLowerCase() ?? 'paper') ==
                          'quiz'
                      ? 'quiz'
                      : 'paper',
              'subject_name': it['subject_name'],
              'difficulty_level': it['difficulty_level'],
              'total_marks': it['total_marks'],
              'duration_minutes': it['duration_minutes'],
            });
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Saved to Template Library!')));
            }
          } else if (v == 'delete') {
            try {
              await _api.runStudioPaperBuilderOp('delete',
                  payload: {'exam_id': it['id']});
              _load();
            } catch (e) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(e.toString().replaceFirst('Exception: ', '')),
                    backgroundColor: p.danger));
              }
            }
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(
              value: isPub ? 'unpublish' : 'publish',
              child: ListTile(
                  dense: true,
                  leading: Icon(
                      isPub
                          ? Icons.unpublished_outlined
                          : Icons.publish_rounded,
                      size: 18),
                  title:
                      Text(isPub ? 'Unpublish' : 'Publish & Notify Students'))),
          const PopupMenuItem(
              value: 'pdf_student',
              child: ListTile(
                  dense: true,
                  leading: Icon(Icons.picture_as_pdf_outlined, size: 18),
                  title: Text('Download Student PDF'))),
          const PopupMenuItem(
              value: 'pdf_key',
              child: ListTile(
                  dense: true,
                  leading: Icon(Icons.key_outlined, size: 18),
                  title: Text('Download Teacher Answer Key PDF'))),
          const PopupMenuItem(
              value: 'save_tpl',
              child: ListTile(
                  dense: true,
                  leading: Icon(Icons.bookmark_add_outlined, size: 18),
                  title: Text('Save as Template'))),
          PopupMenuItem(
              value: isArch ? 'restore' : 'archive',
              child: ListTile(
                  dense: true,
                  leading: Icon(
                      isArch ? Icons.restore_rounded : Icons.archive_outlined,
                      size: 18),
                  title: Text(isArch ? 'Restore' : 'Archive'))),
          PopupMenuItem(
              value: 'delete',
              child: ListTile(
                  dense: true,
                  leading:
                      Icon(Icons.delete_outline, color: p.danger, size: 18),
                  title: Text('Delete', style: TextStyle(color: p.danger)))),
        ],
      ),
    ];
  }
}

class _SectionModel {
  String name;
  String instructions;
  List<Map<String, dynamic>> questions;
  _SectionModel(
      {required this.name,
      this.instructions = '',
      List<Map<String, dynamic>>? questions})
      : questions = questions ?? [];
  int get totalMarks =>
      questions.fold(0, (s, q) => s + ((q['marks'] as num?)?.toInt() ?? 1));
}

/// Complete 6-Stage Enterprise Paper / Quiz Builder Wizard backed by Question Bank + Exams Engine
class _PaperQuizWizardDialog extends StatefulWidget {
  final Map<String, dynamic> filters;
  final LmsApiService api;
  final Map<String, dynamic>? initialDetail;
  final String initialKind;
  final Map<String, dynamic>? templateData;

  const _PaperQuizWizardDialog({
    required this.filters,
    required this.api,
    this.initialDetail,
    required this.initialKind,
    this.templateData,
  });

  @override
  State<_PaperQuizWizardDialog> createState() => _PaperQuizWizardDialogState();
}

class _PaperQuizWizardDialogState extends State<_PaperQuizWizardDialog> {
  int _step =
      0; // 0: Basic Info, 1: Sections & QB Picker, 2: Quiz Settings, 3: Availability, 4: Preview & Publish
  String? _examId;
  String _examType = 'quiz';
  String _paperType = 'Practice Quiz';
  String _difficulty = 'medium';
  String _language = 'EN';
  String _resultVis = 'after_submit';
  String? _courseId;
  String? _chapterId;
  String? _subjectId;
  String? _academicSession = '2026-27';

  bool _shuffleQ = false;
  bool _shuffleOpt = false;
  bool _negMarking = false;
  bool _autoSubmit = true;
  bool _allowBack = true;
  bool _showTimer = true;
  bool _showCorrect = true;
  bool _showExpl = true;
  bool _saving = false;
  bool _mobilePreview = false;

  late TextEditingController _titleCtrl;
  late TextEditingController _descCtrl;
  late TextEditingController _instrCtrl;
  late TextEditingController _durCtrl;
  late TextEditingController _passCtrl;
  late TextEditingController _attemptsCtrl;
  late TextEditingController _xpCtrl;

  final List<_SectionModel> _sections = [];
  int _activeSectionIdx = 0;

  // QB Browser State
  bool _loadingQb = false;
  String _qbSearch = '';
  String? _qbType;
  String? _qbDiff;
  List<Map<String, dynamic>> _qbItems = [];

  final Set<String> _targetClassNames = {};

  @override
  void initState() {
    super.initState();
    final ex = widget.initialDetail?['exam'] as Map? ?? {};
    final tpl = widget.templateData ?? {};
    _examId = ex['id']?.toString();
    _examType = ex['exam_type']?.toString() ??
        (widget.initialKind == 'paper' ? 'paper' : 'quiz');
    _paperType = ex['paper_type']?.toString() ??
        (_examType == 'quiz' ? 'Practice Quiz' : 'Unit Test');
    _difficulty = ex['difficulty_level']?.toString() ??
        tpl['difficulty_level']?.toString() ??
        'medium';
    _language = ex['language_code']?.toString() ?? 'EN';
    _courseId = ex['course_id']?.toString();
    _chapterId = ex['chapter_id']?.toString();
    _subjectId = ex['subject_id']?.toString();
    _academicSession = ex['academic_session']?.toString() ?? '2026-27';
    _shuffleQ = ex['shuffle_questions'] == true;
    _shuffleOpt = ex['shuffle_options'] == true;
    _negMarking = ex['negative_marking'] == true;
    _autoSubmit = ex['auto_submit_on_timer'] ?? true;
    _allowBack = ex['allow_back_navigation'] ?? true;
    _showTimer = ex['show_timer'] ?? true;
    _showCorrect = ex['show_correct_answers'] ?? true;
    _showExpl = ex['show_explanations'] ?? true;
    _resultVis = ex['result_visibility']?.toString() ?? 'after_submit';

    _titleCtrl = TextEditingController(
        text: ex['title']?.toString() ??
            (tpl['title'] != null ? '${tpl['title']} Draft' : ''));
    _descCtrl = TextEditingController(
        text: ex['description']?.toString() ??
            tpl['description']?.toString() ??
            '');
    _instrCtrl = TextEditingController(
        text: ex['instructions']?.toString() ??
            'Read every question carefully before submitting.');
    _durCtrl = TextEditingController(
        text: (ex['duration_minutes'] ?? tpl['duration_minutes'] ?? 30)
            .toString());
    _passCtrl =
        TextEditingController(text: (ex['passing_marks'] ?? 40).toString());
    _attemptsCtrl =
        TextEditingController(text: (ex['max_attempts'] ?? 1).toString());
    _xpCtrl = TextEditingController(text: (ex['xp_reward'] ?? 100).toString());

    for (final c in (ex['target_classes'] as List? ?? [])) {
      _targetClassNames.add(c.toString());
    }

    final secs = ((widget.initialDetail?['sections'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final qs = ((widget.initialDetail?['questions'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    if (secs.isNotEmpty) {
      for (final s in secs) {
        final sid = s['id']?.toString();
        _sections.add(_SectionModel(
          name: s['name']?.toString() ?? 'Section A',
          instructions: s['instructions']?.toString() ?? '',
          questions:
              qs.where((q) => q['section_id']?.toString() == sid).toList(),
        ));
      }
    } else {
      _sections.add(_SectionModel(
          name: 'Section A — Core Questions',
          instructions: 'Attempt all questions.',
          questions: qs));
    }
    _fetchQb();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _instrCtrl.dispose();
    _durCtrl.dispose();
    _passCtrl.dispose();
    _attemptsCtrl.dispose();
    _xpCtrl.dispose();
    super.dispose();
  }

  int get _totalQuestions =>
      _sections.fold(0, (s, sec) => s + sec.questions.length);
  int get _totalMarks => _sections.fold(0, (s, sec) => s + sec.totalMarks);
  Set<String> get _selectedQbIds => _sections
      .expand((s) => s.questions)
      .map((q) => (q['question_bank_id'] ?? q['id']).toString())
      .toSet();

  Future<void> _fetchQb() async {
    setState(() => _loadingQb = true);
    try {
      final res = await widget.api.runStudioQbOp('overview', payload: {
        'tab': 'all',
        'search': _qbSearch,
        if (_subjectId != null) 'subject_id': _subjectId,
        if (_qbType != null) 'question_type': _qbType,
        if (_qbDiff != null) 'difficulty': _qbDiff,
        'page': 1,
        'page_size': 40,
      });
      if (!mounted) return;
      setState(() {
        _qbItems = ((res['items'] as List?) ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _loadingQb = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingQb = false);
    }
  }

  Future<void> _autoPickQuestions() async {
    final res = await widget.api
        .runStudioPaperBuilderOp('auto_pick_questions', payload: {
      'count': 5,
      if (_subjectId != null) 'subject_id': _subjectId,
      if (_courseId != null) 'course_id': _courseId,
      if (_qbDiff != null) 'difficulty': _qbDiff,
      if (_qbType != null) 'question_type': _qbType,
      'exclude_ids': _selectedQbIds.toList(),
    });
    final picked = ((res['questions'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    if (!mounted) return;
    if (picked.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'No additional matching questions found in Question Bank.')));
      return;
    }
    setState(() => _sections[_activeSectionIdx].questions.addAll(picked));
  }

  Future<void> _save(String publishMode) async {
    if (_titleCtrl.text.trim().length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter an assessment title.')));
      return;
    }
    if ((publishMode == 'publish' || publishMode == 'schedule') &&
        _totalQuestions == 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:
              Text('Add at least one Question Bank item before publishing.')));
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.api
          .runStudioPaperBuilderOp('save_full_assessment', payload: {
        if (_examId != null) 'exam_id': _examId,
        'title': _titleCtrl.text.trim(),
        'description': _descCtrl.text.trim(),
        'exam_type': _examType,
        'paper_type': _paperType,
        'academic_session': _academicSession,
        'course_id': _courseId,
        'chapter_id': _chapterId,
        'subject_id': _subjectId,
        'difficulty': _difficulty,
        'language_code': _language,
        'instructions': _instrCtrl.text.trim(),
        'duration_minutes': int.tryParse(_durCtrl.text) ?? 30,
        'passing_marks': int.tryParse(_passCtrl.text) ?? 40,
        'total_marks': _totalMarks > 0 ? _totalMarks : 20,
        'max_attempts': int.tryParse(_attemptsCtrl.text) ?? 1,
        'xp_reward': int.tryParse(_xpCtrl.text) ?? 100,
        'shuffle_questions': _shuffleQ,
        'shuffle_options': _shuffleOpt,
        'negative_marking': _negMarking,
        'auto_submit_on_timer': _autoSubmit,
        'allow_back_navigation': _allowBack,
        'show_timer': _showTimer,
        'show_correct_answers': _showCorrect,
        'show_explanations': _showExpl,
        'result_visibility': _resultVis,
        'target_classes': _targetClassNames.toList(),
        'publish_mode': publishMode,
        'sections': _sections
            .map((s) => {
                  'name': s.name,
                  'instructions': s.instructions,
                  'questions': s.questions
                      .map((q) => {
                            'question_bank_id':
                                (q['question_bank_id'] ?? q['id']).toString(),
                            'marks': (q['marks'] as num?)?.toInt() ?? 1,
                            'negative_marks':
                                (q['negative_marks'] as num?)?.toDouble() ??
                                    0.0,
                          })
                      .toList(),
                })
            .toList(),
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: Colors.redAccent));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    const steps = [
      '1. Basic Info',
      '2. Sections & Questions',
      '3. Quiz Settings',
      '4. Availability',
      '5. Preview & Publish'
    ];

    return Dialog(
      backgroundColor: p.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: math.min(1060.0, MediaQuery.sizeOf(context).width - 32),
        height: math.min(680.0, MediaQuery.sizeOf(context).height * 0.90),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 12, 8),
              child: Row(
                children: [
                  Icon(Icons.design_services_rounded, color: p.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _examId == null
                          ? 'Build New ${_examType == 'quiz' ? 'Online Quiz' : 'Question Paper'}'
                          : 'Edit ${_titleCtrl.text}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: p.text,
                          fontWeight: FontWeight.w800,
                          fontSize: 16),
                    ),
                  ),
                  if (MediaQuery.sizeOf(context).width >= 520) ...[
                    LmsStatusBadge(
                        '$_totalQuestions Questions • $_totalMarks Marks',
                        p.primary),
                    const SizedBox(width: 8),
                  ],
                  IconButton(
                      onPressed: () => Navigator.pop(context, false),
                      icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
            // Stepper pills
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: p.surfaceAlt,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: steps.asMap().entries.map((e) {
                    final active = _step == e.key;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(e.value),
                        selected: active,
                        selectedColor: p.primary,
                        showCheckmark: false,
                        labelStyle: TextStyle(
                            color: active ? Colors.white : p.text,
                            fontWeight: FontWeight.w700,
                            fontSize: 12),
                        onSelected: (_) => setState(() => _step = e.key),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
            Expanded(
              child: _step == 0
                  ? _buildStepBasicInfo(p)
                  : _step == 1
                      ? _buildStepSectionsAndQb(p)
                      : _step == 2
                          ? _buildStepSettings(p)
                          : _step == 3
                              ? _buildStepAvailability(p)
                              : _buildStepPreviewPublish(p),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  OutlinedButton(
                    onPressed:
                        _step == 0 ? null : () => setState(() => _step--),
                    child: const Text('Previous Step'),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton(
                        onPressed: _saving ? null : () => _save('draft'),
                        child: const Text('Save Draft'),
                      ),
                      if (_step < 4)
                        ElevatedButton(
                          onPressed: () => setState(() => _step++),
                          style: ElevatedButton.styleFrom(
                              backgroundColor: p.primary,
                              foregroundColor: Colors.white),
                          child: const Text('Next Step'),
                        )
                      else ...[
                        OutlinedButton(
                            onPressed: _saving ? null : () => _save('schedule'),
                            child: const Text('Schedule')),
                        ElevatedButton.icon(
                          onPressed: _saving ? null : () => _save('publish'),
                          style: ElevatedButton.styleFrom(
                              backgroundColor: p.success,
                              foregroundColor: Colors.white),
                          icon: const Icon(Icons.publish_rounded, size: 17),
                          label:
                              Text(_saving ? 'Publishing...' : 'Publish Now'),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStepBasicInfo(LmsPalette p) {
    final courses = (widget.filters['courses'] as List? ?? [])
        .map((e) => (e['id'].toString(), e['title'].toString()))
        .toList();
    final subjects = (widget.filters['subjects'] as List? ?? [])
        .map((e) => (e['id'].toString(), e['name'].toString()))
        .toList();
    final modules = (widget.filters['modules'] as List? ?? [])
        .where(
            (m) => _courseId == null || m['course_id']?.toString() == _courseId)
        .map((e) => (e['id'].toString(), e['title'].toString()))
        .toList();
    final paperTypes = (widget.filters['paper_types'] as List? ?? [])
        .map((e) => (e['label'].toString(), e['label'].toString()))
        .toList();
    final diffs = (widget.filters['question_difficulties'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          TextField(
              controller: _titleCtrl,
              decoration: const InputDecoration(
                  labelText: 'Assessment Title *',
                  border: OutlineInputBorder())),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: LmsSearchableFilterDropdown(
                  label: 'Assessment Kind',
                  value: _examType,
                  items: const [
                    ('quiz', 'Online Quiz'),
                    ('paper', 'Question Paper')
                  ],
                  onChanged: (v) => setState(() => _examType = v ?? 'quiz'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: LmsSearchableFilterDropdown(
                  label: 'Paper Type',
                  value: _paperType,
                  items: [('Practice Quiz', 'Practice Quiz'), ...paperTypes],
                  onChanged: (v) =>
                      setState(() => _paperType = v ?? _paperType),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                  child: LmsSearchableFilterDropdown(
                      label: 'Difficulty',
                      value: _difficulty,
                      items: diffs,
                      onChanged: (v) =>
                          setState(() => _difficulty = v ?? 'medium'))),
            ],
          ),
          Row(
            children: [
              Expanded(
                  child: LmsSearchableFilterDropdown(
                      label: 'Subject',
                      value: _subjectId,
                      items: subjects,
                      onChanged: (v) {
                        setState(() => _subjectId = v);
                        _fetchQb();
                      })),
              const SizedBox(width: 8),
              Expanded(
                  child: LmsSearchableFilterDropdown(
                      label: 'Course',
                      value: _courseId,
                      items: courses,
                      onChanged: (v) => setState(() {
                            _courseId = v;
                            _chapterId = null;
                          }))),
              const SizedBox(width: 8),
              Expanded(
                  child: LmsSearchableFilterDropdown(
                      label: 'Module',
                      value: _chapterId,
                      items: modules,
                      onChanged: (v) => setState(() => _chapterId = v))),
            ],
          ),
          TextField(
              controller: _descCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                  labelText: 'Description', border: OutlineInputBorder())),
          const SizedBox(height: 10),
          TextField(
              controller: _instrCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                  labelText: 'Student Instructions',
                  border: OutlineInputBorder())),
        ],
      ),
    );
  }

  Widget _buildStepSectionsAndQb(LmsPalette p) {
    final qtypes = (widget.filters['question_types'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();
    final diffs = (widget.filters['question_difficulties'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();
    final activeSec = _sections[_activeSectionIdx];

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Left: Sections & Selected Questions
          Expanded(
            flex: 6,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: p.surfaceAlt,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: _sections
                                .asMap()
                                .entries
                                .map((e) => Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: ChoiceChip(
                                        label: Text(
                                            '${e.value.name} (${e.value.questions.length}Q / ${e.value.totalMarks}m)'),
                                        selected: _activeSectionIdx == e.key,
                                        onSelected: (_) => setState(
                                            () => _activeSectionIdx = e.key),
                                      ),
                                    ))
                                .toList(),
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => setState(() {
                          _sections.add(_SectionModel(
                              name:
                                  'Section ${String.fromCharCode(65 + _sections.length)}'));
                          _activeSectionIdx = _sections.length - 1;
                        }),
                        icon: const Icon(Icons.add_rounded, size: 17),
                        label: const Text('Add Section'),
                      ),
                      IconButton(
                        tooltip: 'Rename Active Section',
                        icon: const Icon(
                            Icons.drive_file_rename_outline_rounded,
                            size: 18),
                        onPressed: () async {
                          final renameCtrl =
                              TextEditingController(text: activeSec.name);
                          try {
                            final ok = await showDialog<bool>(
                              context: context,
                              builder: (c) => AlertDialog(
                                title: const Text('Rename Section'),
                                content: TextField(
                                  controller: renameCtrl,
                                  decoration: const InputDecoration(
                                      labelText: 'Section Name',
                                      border: OutlineInputBorder()),
                                ),
                                actions: [
                                  TextButton(
                                      onPressed: () => Navigator.pop(c, false),
                                      child: const Text('Cancel')),
                                  ElevatedButton(
                                      onPressed: () => Navigator.pop(c, true),
                                      child: const Text('Rename')),
                                ],
                              ),
                            );
                            if (ok == true &&
                                renameCtrl.text.trim().isNotEmpty &&
                                mounted) {
                              setState(() =>
                                  activeSec.name = renameCtrl.text.trim());
                            }
                          } finally {
                            renameCtrl.dispose();
                          }
                        },
                      ),
                      if (_sections.length > 1)
                        IconButton(
                          tooltip: 'Delete Active Section',
                          icon: Icon(Icons.delete_outline_rounded,
                              size: 18, color: p.danger),
                          onPressed: () => setState(() {
                            _sections.removeAt(_activeSectionIdx);
                            _activeSectionIdx = (_activeSectionIdx - 1)
                                .clamp(0, _sections.length - 1);
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: activeSec.questions.isEmpty
                        ? Center(
                            child: Text(
                                'Pick questions from the Question Bank on the right or click Auto-Pick.',
                                style: TextStyle(color: p.textMuted)))
                        : ReorderableListView.builder(
                            itemCount: activeSec.questions.length,
                            onReorder: (oldI, newI) {
                              setState(() {
                                if (newI > oldI) newI--;
                                final item = activeSec.questions.removeAt(oldI);
                                activeSec.questions.insert(newI, item);
                              });
                            },
                            itemBuilder: (_, i) {
                              final q = activeSec.questions[i];
                              return Card(
                                key: ValueKey(
                                    'sec_${_activeSectionIdx}_${q['id'] ?? i}'),
                                color: p.surface,
                                margin: const EdgeInsets.only(bottom: 6),
                                child: ListTile(
                                  dense: true,
                                  leading: CircleAvatar(
                                      radius: 13,
                                      child: Text('${i + 1}',
                                          style:
                                              const TextStyle(fontSize: 11))),
                                  title: Text(
                                      MathFormatter.cleanMathExpressions(
                                          q['question_text']?.toString() ?? ''),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          color: p.text,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 12.5)),
                                  subtitle: Text(
                                      '${q['question_type'].toString().toUpperCase()} • ${q['difficulty']} • ${q['marks'] ?? 1} marks',
                                      style: TextStyle(
                                          color: p.textMuted, fontSize: 11)),
                                  trailing: IconButton(
                                    icon: Icon(Icons.remove_circle_outline,
                                        color: p.danger, size: 18),
                                    onPressed: () => setState(
                                        () => activeSec.questions.removeAt(i)),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          // Right: Live ERP Question Bank Selector
          Expanded(
            flex: 5,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: p.surfaceAlt,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('ERP Question Bank',
                          style: TextStyle(
                              color: p.text, fontWeight: FontWeight.w800)),
                      TextButton.icon(
                          onPressed: _autoPickQuestions,
                          icon: const Icon(Icons.shuffle_rounded, size: 16),
                          label: const Text('Auto-Pick 5')),
                    ],
                  ),
                  TextField(
                    onChanged: (v) {
                      _qbSearch = v;
                      _fetchQb();
                    },
                    decoration: InputDecoration(
                        hintText: 'Search Question Bank...',
                        isDense: true,
                        prefixIcon: const Icon(Icons.search_rounded, size: 17),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8))),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                          child: LmsSearchableFilterDropdown(
                              label: 'Type',
                              value: _qbType,
                              items: qtypes,
                              onChanged: (v) {
                                _qbType = v;
                                _fetchQb();
                              })),
                      const SizedBox(width: 6),
                      Expanded(
                          child: LmsSearchableFilterDropdown(
                              label: 'Difficulty',
                              value: _qbDiff,
                              items: diffs,
                              onChanged: (v) {
                                _qbDiff = v;
                                _fetchQb();
                              })),
                    ],
                  ),
                  Expanded(
                    child: _loadingQb
                        ? const Center(child: CircularProgressIndicator())
                        : ListView.builder(
                            itemCount: _qbItems.length,
                            itemBuilder: (_, i) {
                              final q = _qbItems[i];
                              final qid = q['id'].toString();
                              final added = _selectedQbIds.contains(qid);
                              return ListTile(
                                dense: true,
                                title: Text(
                                    MathFormatter.cleanMathExpressions(
                                        q['question_text']?.toString() ?? ''),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        color: p.text,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600)),
                                subtitle: Text(
                                    '${q['question_type']} • ${q['difficulty']} • ${q['marks']}m',
                                    style: TextStyle(
                                        color: p.textMuted, fontSize: 11)),
                                trailing: added
                                    ? LmsStatusBadge('Added', p.success)
                                    : IconButton(
                                        icon: Icon(Icons.add_circle_outline,
                                            color: p.primary),
                                        onPressed: () => setState(() =>
                                            activeSec.questions.add({
                                              ...q,
                                              'question_bank_id': qid
                                            })),
                                      ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStepSettings(LmsPalette p) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                  child: TextField(
                      controller: _durCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                          labelText: 'Duration (Minutes)',
                          border: OutlineInputBorder()))),
              const SizedBox(width: 10),
              Expanded(
                  child: TextField(
                      controller: _passCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                          labelText: 'Pass Marks',
                          border: OutlineInputBorder()))),
              const SizedBox(width: 10),
              Expanded(
                  child: TextField(
                      controller: _attemptsCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                          labelText: 'Max Attempts',
                          border: OutlineInputBorder()))),
              const SizedBox(width: 10),
              Expanded(
                  child: TextField(
                      controller: _xpCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                          labelText: 'XP Reward',
                          border: OutlineInputBorder()))),
            ],
          ),
          const SizedBox(height: 12),
          SwitchListTile(
              value: _shuffleQ,
              title: const Text('Shuffle Questions'),
              onChanged: (v) => setState(() => _shuffleQ = v)),
          SwitchListTile(
              value: _shuffleOpt,
              title: const Text('Shuffle Answer Options'),
              onChanged: (v) => setState(() => _shuffleOpt = v)),
          SwitchListTile(
              value: _negMarking,
              title: const Text('Enable Negative Marking'),
              onChanged: (v) => setState(() => _negMarking = v)),
          SwitchListTile(
              value: _autoSubmit,
              title: const Text('Auto Submit on Timer Expiry'),
              onChanged: (v) => setState(() => _autoSubmit = v)),
          SwitchListTile(
              value: _allowBack,
              title: const Text('Allow Back Navigation Between Questions'),
              onChanged: (v) => setState(() => _allowBack = v)),
          SwitchListTile(
              value: _showTimer,
              title: const Text('Show Countdown Timer'),
              onChanged: (v) => setState(() => _showTimer = v)),
          SwitchListTile(
              value: _showCorrect,
              title: const Text(
                  'Show Correct Answers & Explanations After Submission'),
              onChanged: (v) => setState(() {
                    _showCorrect = v;
                    _showExpl = v;
                  })),
        ],
      ),
    );
  }

  Widget _buildStepAvailability(LmsPalette p) {
    final classes = (widget.filters['classes'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Target Classes / Course Scope',
              style: TextStyle(
                  color: p.text, fontWeight: FontWeight.w800, fontSize: 14.5)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: classes.map((cl) {
              final nm = cl['name'].toString();
              final sel = _targetClassNames.contains(nm);
              return FilterChip(
                label: Text(nm),
                selected: sel,
                onSelected: (v) => setState(() {
                  if (v) {
                    _targetClassNames.add(nm);
                  } else {
                    _targetClassNames.remove(nm);
                  }
                }),
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
          LmsSearchableFilterDropdown(
            label: 'Result Visibility Policy',
            value: _resultVis,
            items: const [
              ('after_submit', 'Immediately After Submission'),
              ('after_window', 'After Assessment Window Closes'),
              ('manual', 'Manual Teacher Release'),
            ],
            onChanged: (v) => setState(() => _resultVis = v ?? 'after_submit'),
          ),
        ],
      ),
    );
  }

  Widget _buildStepPreviewPublish(LmsPalette p) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
                color: p.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Publishing Readiness Summary',
                    style: TextStyle(
                        color: p.primary,
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5)),
                const SizedBox(height: 6),
                Text(
                    'Title: ${_titleCtrl.text.trim()}  •  Type: ${_examType.toUpperCase()}  •  Questions: $_totalQuestions  •  Marks: $_totalMarks  •  Duration: ${_durCtrl.text} mins',
                    style: TextStyle(
                        color: p.text,
                        fontWeight: FontWeight.w600,
                        fontSize: 12.5)),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text('Student Preview',
                  style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
              const Spacer(),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('Desktop')),
                  ButtonSegment(value: true, label: Text('Mobile'))
                ],
                selected: {_mobilePreview},
                onSelectionChanged: (v) =>
                    setState(() => _mobilePreview = v.first),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Center(
            child: Container(
              width: _mobilePreview ? 360 : 880,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                  color: p.surfaceAlt,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final sec in _sections) ...[
                    Text(sec.name,
                        style: TextStyle(
                            color: p.primary, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    ...sec.questions.asMap().entries.map((q) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                              'Q${q.key + 1}. ${MathFormatter.cleanMathExpressions(q.value['question_text']?.toString() ?? '')} (${q.value['marks'] ?? 1}m)',
                              style: TextStyle(color: p.text, fontSize: 13)),
                        )),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
