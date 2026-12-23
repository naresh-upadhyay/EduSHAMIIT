import 'dart:async';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:edu_shamiit_core/screens/exams/screens/question_bank_screen.dart';
import 'package:edu_shamiit_core/utils/math_formatter.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import '../services/lms_api_service.dart';
import '../widgets/lms_palette.dart';
import 'lms_studio_shared_widgets.dart';
import '../../../utils/date_formatter.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
/// Module 3: Enterprise Question Bank (Single Source of Truth backed by public.question_bank)
/// Matching Screenshot 4 + all 12 tabs, lookup-driven filters, rich math/media editor,
/// Desktop/Mobile student preview, version/usage protection, spreadsheet import preview & guarded export.
class StudioQuestionBankV2View extends StatefulWidget {
  final Map<String, dynamic> filters;
  final VoidCallback? onDataChanged;

  const StudioQuestionBankV2View({
    super.key,
    required this.filters,
    this.onDataChanged,
  });

  @override
  State<StudioQuestionBankV2View> createState() =>
      _StudioQuestionBankV2ViewState();
}

class _StudioQuestionBankV2ViewState extends State<StudioQuestionBankV2View> {
  final LmsApiService _api = LmsApiService.instance;
  final _searchCtrl = TextEditingController();
  final _tagCtrl = TextEditingController();
  Timer? _debounce;

  bool _loading = true;
  String? _error;
  bool _gridMode = false;
  String _tab = 'all';
  String _sort = 'recently_added';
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
  String? _questionType;
  String? _difficulty;
  String? _categoryCode;
  String? _status;
  String _usedFilter = 'all';
  String? _createdBy;

  final Set<String> _selectedIds = {};
  final Set<String> _visibleCols = {
    'type',
    'difficulty',
    'subject',
    'course',
    'module',
    'marks',
    'status',
    'usage',
    'created'
  };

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
    _tagCtrl.dispose();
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
        if (_questionType != null) 'question_type': _questionType,
        if (_difficulty != null) 'difficulty': _difficulty,
        if (_categoryCode != null) 'category_code': _categoryCode,
        if (_status != null) 'status': _status,
        if (_tagCtrl.text.trim().isNotEmpty) 'tag': _tagCtrl.text.trim(),
        if (_usedFilter != 'all') 'used_filter': _usedFilter,
        if (_createdBy != null) 'created_by': _createdBy,
      };

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res =
          await _api.runStudioQbOp('overview', payload: _buildPayload());
      if (!mounted) return;
      setState(() {
        _kpis = Map<String, dynamic>.from(res['kpis'] as Map? ?? {});
        _items = ((res['items'] as List?) ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _total = (res['total'] as num?)?.toInt() ?? 0;
        _selectedIds
            .removeWhere((id) => !_items.any((e) => e['id']?.toString() == id));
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
      _questionType = null;
      _difficulty = null;
      _categoryCode = null;
      _status = null;
      _usedFilter = 'all';
      _createdBy = null;
      _tagCtrl.clear();
      _searchCtrl.clear();
      _page = 1;
    });
    _load();
  }

  Future<void> _openQuestionEditor(
      {Map<String, dynamic>? existing, String? initialType}) async {
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _LmsQuestionEditorDialog(
        filters: widget.filters,
        api: _api,
        existing: existing,
        initialType: initialType,
      ),
    );
    if (saved == true) {
      _load();
      widget.onDataChanged?.call();
    }
  }

  Future<void> _previewQuestion(Map<String, dynamic> q) async {
    final p = LmsPalette.of(context);
    bool mobileView = false;
    final opts =
        (q['options'] as List? ?? []).map((e) => e.toString()).toList();
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (c, setSt) => AlertDialog(
          backgroundColor: p.surface,
          title: Row(
            children: [
              Expanded(
                  child: Text('Student Question Preview',
                      style: TextStyle(
                          color: p.text, fontWeight: FontWeight.w800))),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                      value: false,
                      icon: Icon(Icons.desktop_windows_outlined, size: 16),
                      label: Text('Desktop')),
                  ButtonSegment(
                      value: true,
                      icon: Icon(Icons.smartphone_outlined, size: 16),
                      label: Text('Mobile')),
                ],
                selected: {mobileView},
                onSelectionChanged: (v) => setSt(() => mobileView = v.first),
              ),
            ],
          ),
          content: SizedBox(
            width: mobileView ? 370 : 620,
            child: SingleChildScrollView(
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                    color: p.surfaceAlt,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: p.border)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      children: [
                        LmsStatusBadge(
                            q['question_type']?.toString().toUpperCase() ??
                                'MCQ',
                            p.primary),
                        LmsStatusBadge(
                            q['difficulty']?.toString().toUpperCase() ??
                                'MEDIUM',
                            p.warning),
                        LmsStatusBadge('${q['marks'] ?? 1} Marks', p.success),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      MathFormatter.cleanMathExpressions(
                          q['question_text']?.toString() ?? ''),
                      style: TextStyle(
                          color: p.text,
                          fontWeight: FontWeight.w700,
                          fontSize: 15),
                    ),
                    if (opts.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      ...opts.asMap().entries.map((e) => Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                                color: p.surface,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: p.border)),
                            child: Text(
                                '${String.fromCharCode(65 + e.key)})  ${MathFormatter.cleanMathExpressions(e.value)}',
                                style:
                                    TextStyle(color: p.text, fontSize: 13.5)),
                          )),
                    ],
                    if ((q['correct_answer']?.toString() ?? '').isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text('Answer Key: ${q['correct_answer']}',
                          style: TextStyle(
                              color: p.success,
                              fontWeight: FontWeight.w700,
                              fontSize: 12.5)),
                    ],
                    if ((q['explanation']?.toString() ?? '').isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text('Explanation: ${q['explanation']}',
                          style: TextStyle(color: p.textMuted, fontSize: 12)),
                    ],
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('Close'))
          ],
        ),
      ),
    );
  }

  Future<void> _showUsageDialog(Map<String, dynamic> q) async {
    final p = LmsPalette.of(context);
    final res = await _api
        .runStudioQbOp('usage_history', payload: {'question_id': q['id']});
    final usages = ((res['usages'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        backgroundColor: p.surface,
        title: Text('Assessment Usage History',
            style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: math.min(580.0, MediaQuery.sizeOf(ctx).width - 80),
          height: math.min(360.0, MediaQuery.sizeOf(ctx).height * 0.62),
          child: usages.isEmpty
              ? Center(
                  child: Text(
                      'This question has not been used in any quizzes or papers yet.',
                      style: TextStyle(color: p.textMuted)))
              : ListView.separated(
                  itemCount: usages.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final u = usages[i];
                    return ListTile(
                      leading:
                          Icon(Icons.fact_check_outlined, color: p.primary),
                      title: Text(u['title']?.toString() ?? '',
                          style: TextStyle(
                              color: p.text,
                              fontWeight: FontWeight.w700,
                              fontSize: 13)),
                      subtitle: Text(
                          '${u['assessment_type'].toString().toUpperCase()} • ${u['subject_name']} • Attempts: ${u['attempt_count']}',
                          style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                      trailing: LmsStatusBadge(
                          u['status']?.toString() ?? 'Draft', p.info),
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

  Future<void> _showVersionHistoryDialog(Map<String, dynamic> q) async {
    final p = LmsPalette.of(context);
    final res = await _api
        .runStudioQbOp('version_history', payload: {'question_id': q['id']});
    final versions = ((res['versions'] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        backgroundColor: p.surface,
        title: Text('Question Version History (v${q['version_number'] ?? 1})',
            style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: math.min(560.0, MediaQuery.sizeOf(ctx).width - 80),
          height: math.min(340.0, MediaQuery.sizeOf(ctx).height * 0.62),
          child: versions.isEmpty
              ? Center(
                  child: Text('Currently on initial v1.',
                      style: TextStyle(color: p.textMuted)))
              : ListView.separated(
                  itemCount: versions.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final v = versions[i];
                    return ListTile(
                      leading:
                          CircleAvatar(child: Text('v${v['version_number']}')),
                      title: Text(v['question_text']?.toString() ?? '',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: p.text,
                              fontWeight: FontWeight.w600,
                              fontSize: 12.5)),
                      subtitle: Text(
                          '${v['change_summary']} • ${v['changed_by']} • ${DateFormatter.formatDate(v['created_at'], fallback: '')}',
                          style: TextStyle(color: p.textMuted, fontSize: 11)),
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

  Future<void> _openImportWizard() async {
    final p = LmsPalette.of(context);
    PlatformFile? pickedFile;
    Map<String, dynamic>? previewRes;
    bool busy = false;
    String? err;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (c, setSt) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          backgroundColor: p.surface,
          title: Text('Import Questions (Excel / CSV)',
              style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
          content: SizedBox(
            width: math.min(620.0, MediaQuery.sizeOf(c).width - 80),
            height: math.min(430.0, MediaQuery.sizeOf(c).height * 0.68),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                    'Supported columns: question_text, question_type, difficulty, marks, option_a, option_b, option_c, option_d, correct_answer, chapter, explanation.',
                    style: TextStyle(color: p.textMuted, fontSize: 12)),
                const SizedBox(height: 10),
                Row(
                  children: [
                    ElevatedButton.icon(
                      onPressed: busy
                          ? null
                          : () async {
                              final f = await FilePicker.platform.pickFiles(
                                  type: FileType.custom,
                                  allowedExtensions: ['csv', 'xlsx', 'xls'],
                                  withData: true);
                              if (f == null || f.files.single.bytes == null) {
                                return;
                              }
                              pickedFile = f.files.single;
                              setSt(() {
                                busy = true;
                                err = null;
                              });
                              try {
                                final prev =
                                    await _api.importStudioQuestionsSpreadsheet(
                                  pickedFile!.bytes!,
                                  pickedFile!.name,
                                  action: 'preview',
                                  courseId: _courseId,
                                  subjectId: _subjectId,
                                );
                                if (c.mounted) {
                                  setSt(() {
                                    previewRes = prev;
                                    busy = false;
                                  });
                                }
                              } catch (e) {
                                if (c.mounted) {
                                  setSt(() {
                                    err = e
                                        .toString()
                                        .replaceFirst('Exception: ', '');
                                    busy = false;
                                  });
                                }
                              }
                            },
                      icon: const Icon(Icons.upload_file_rounded, size: 17),
                      label: Text(pickedFile == null
                          ? 'Choose CSV / Excel'
                          : pickedFile!.name),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (busy) const LinearProgressIndicator(),
                if (err != null)
                  Text(err!, style: TextStyle(color: p.danger, fontSize: 12)),
                if (previewRes != null) ...[
                  Wrap(
                    spacing: 8,
                    children: [
                      LmsStatusBadge(
                          'Total: ${previewRes!['total_rows'] ?? 0}', p.info),
                      LmsStatusBadge(
                          'Valid: ${previewRes!['valid_count'] ?? 0}',
                          p.success),
                      LmsStatusBadge(
                          'Duplicates: ${previewRes!['duplicate_count'] ?? 0}',
                          p.warning),
                      LmsStatusBadge(
                          'Failed: ${previewRes!['failed_count'] ?? 0}',
                          p.danger),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView(
                      children: ((previewRes!['preview'] as List?) ?? [])
                          .map((r) => ListTile(
                                dense: true,
                                title: Text(
                                    r['question_text']?.toString() ?? '',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                    '${r['question_type']} • ${r['difficulty']} • ${r['marks']} marks • Ans: ${r['correct_answer']}'),
                              ))
                          .toList(),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close')),
            if (pickedFile != null && (previewRes?['valid_count'] ?? 0) > 0)
              ElevatedButton(
                onPressed: busy
                    ? null
                    : () async {
                        setSt(() => busy = true);
                        await _api.importStudioQuestionsSpreadsheet(
                          pickedFile!.bytes!,
                          pickedFile!.name,
                          action: 'commit',
                          courseId: _courseId,
                          subjectId: _subjectId,
                        );
                        if (ctx.mounted) Navigator.pop(ctx);
                        _load();
                      },
                style: ElevatedButton.styleFrom(
                    backgroundColor: p.primary, foregroundColor: Colors.white),
                child:
                    Text('Import ${previewRes?['valid_count'] ?? 0} Questions'),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openExportDialog() async {
    final p = LmsPalette.of(context);
    bool includeAnswers = false;
    String fmt = 'xlsx';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          backgroundColor: p.surface,
          title: Text('Export Question Bank',
              style: TextStyle(color: p.text, fontWeight: FontWeight.w800)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'xlsx', label: Text('Excel (.xlsx)')),
                  ButtonSegment(value: 'csv', label: Text('CSV (.csv)')),
                ],
                selected: {fmt},
                onSelectionChanged: (v) => setSt(() => fmt = v.first),
              ),
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: includeAnswers,
                title: const Text('Include Answer Key & Explanations'),
                subtitle: const Text(
                    'Keep disabled when sharing draft sheets externally.'),
                onChanged: (v) => setSt(() => includeAnswers = v),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(c, true),
              style: ElevatedButton.styleFrom(
                  backgroundColor: p.primary, foregroundColor: Colors.white),
              child: const Text('Download'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      await _api.exportStudioQuestions(fmt,
          includeAnswers: includeAnswers, payload: _buildPayload());
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = LmsPalette.of(context);
    final totalPages = (_total / _pageSize).ceil().clamp(1, 9999);
    final tabs = [
      ('all', 'All Questions (${_kpis['total_questions'] ?? 0})'),
      ('by_subject', 'By Subject'),
      ('by_course', 'By Course'),
      ('by_module', 'By Module'),
      ('by_difficulty', 'By Difficulty'),
      ('by_type', 'By Type'),
      ('my_questions', 'My Questions'),
      ('shared', 'Shared Questions'),
      ('draft', 'Drafts (${_kpis['draft'] ?? 0})'),
      ('under_review', 'Under Review (${_kpis['under_review'] ?? 0})'),
      ('published', 'Published (${_kpis['published'] ?? 0})'),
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
                    child:
                        Icon(Icons.quiz_outlined, color: p.primary, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Question Bank',
                            style: TextStyle(
                                color: p.text,
                                fontWeight: FontWeight.w900,
                                fontSize: 17)),
                        Text(
                            'Unified ERP repository of reusable questions shared across quizzes, papers and examinations.',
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
                      onPressed: _openImportWizard,
                      icon: const Icon(Icons.upload_rounded, size: 17),
                      label: const Text('Import')),
                  OutlinedButton.icon(
                      onPressed: _openExportDialog,
                      icon: const Icon(Icons.download_rounded, size: 17),
                      label: const Text('Export')),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context)
                        .push(MaterialPageRoute(
                            builder: (_) => const QuestionBankScreen()))
                        .then((_) => _load()),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('ERP Full QB'),
                  ),
                  PopupMenuButton<String>(
                    onSelected: (qt) => _openQuestionEditor(initialType: qt),
                    itemBuilder: (_) {
                      final qtypes =
                          (widget.filters['question_types'] as List? ?? [])
                              .map((e) => Map<String, dynamic>.from(e as Map))
                              .toList();
                      return qtypes
                          .take(10)
                          .map((qt) => PopupMenuItem(
                              value: qt['code'].toString(),
                              child: Text('New ${qt['label']}')))
                          .toList();
                    },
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
                          Text('Add Question',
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

        // KPI Strip
        LmsStudioKpiStrip(
          items: [
            LmsKpiItem(
                icon: Icons.help_outline_rounded,
                value: '${_kpis['total_questions'] ?? 0}',
                label: 'Total Questions',
                color: p.primary,
                onTap: () => setState(() {
                      _tab = 'all';
                      _page = 1;
                      _load();
                    })),
            LmsKpiItem(
                icon: Icons.check_circle_outline,
                value: '${_kpis['published'] ?? 0}',
                label: 'Published / Active',
                color: p.success,
                onTap: () => setState(() {
                      _tab = 'published';
                      _page = 1;
                      _load();
                    })),
            LmsKpiItem(
                icon: Icons.edit_note_rounded,
                value: '${_kpis['draft'] ?? 0}',
                label: 'Draft Questions',
                color: p.warning,
                onTap: () => setState(() {
                      _tab = 'draft';
                      _page = 1;
                      _load();
                    })),
            LmsKpiItem(
                icon: Icons.archive_outlined,
                value: '${_kpis['archived'] ?? 0}',
                label: 'Archived',
                color: p.purple,
                onTap: () => setState(() {
                      _tab = 'archived';
                      _page = 1;
                      _load();
                    })),
            LmsKpiItem(
                icon: Icons.analytics_outlined,
                value: '${_kpis['usage_rate_pct'] ?? 0}%',
                label: 'Usage Rate',
                sublabel: '${_kpis['subjects_covered'] ?? 0} Subjects',
                color: p.teal),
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

        // Sidebar + Main List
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
                  child: Column(
                    children: [
                      Wrap(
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
                                        child: filterCard)),
                              ),
                              icon: const Icon(Icons.filter_list_rounded,
                                  size: 17),
                              label: const Text('Filters'),
                            ),
                          SizedBox(
                            width: isWide ? 310 : 220,
                            child: TextField(
                              controller: _searchCtrl,
                              onChanged: (_) {
                                _debounce?.cancel();
                                _debounce = Timer(
                                    const Duration(milliseconds: 350), () {
                                  _page = 1;
                                  _load();
                                });
                              },
                              decoration: InputDecoration(
                                hintText:
                                    'Search questions by text, topic or tag...',
                                isDense: true,
                                prefixIcon:
                                    const Icon(Icons.search_rounded, size: 18),
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 180,
                            child: AppSearchableDropdownFormField<
                                String>.fromMenuItems(
                              key: ValueKey('qb_sort_$_sort'),
                              initialValue: _sort,
                              isDense: true,
                              decoration: InputDecoration(
                                  labelText: 'Sort by',
                                  isDense: true,
                                  border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10))),
                              items: const [
                                DropdownMenuItem(
                                    value: 'recently_added',
                                    child: Text('Recently Added')),
                                DropdownMenuItem(
                                    value: 'most_used',
                                    child: Text('Most Used')),
                                DropdownMenuItem(
                                    value: 'marks_desc',
                                    child: Text('Highest Marks')),
                                DropdownMenuItem(
                                    value: 'difficulty',
                                    child: Text('Difficulty')),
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
                          PopupMenuButton<String>(
                            tooltip: 'Column Visibility',
                            icon: const Icon(Icons.view_column_outlined),
                            onSelected: (col) => setState(() {
                              if (_visibleCols.contains(col)) {
                                _visibleCols.remove(col);
                              } else {
                                _visibleCols.add(col);
                              }
                            }),
                            itemBuilder: (_) => [
                              for (final col in [
                                'type',
                                'difficulty',
                                'subject',
                                'course',
                                'module',
                                'marks',
                                'status',
                                'usage',
                                'created'
                              ])
                                CheckedPopupMenuItem(
                                    value: col,
                                    checked: _visibleCols.contains(col),
                                    child: Text(col.toUpperCase())),
                            ],
                          ),
                          SegmentedButton<bool>(
                            segments: const [
                              ButtonSegment(
                                  value: true,
                                  icon:
                                      Icon(Icons.grid_view_rounded, size: 17)),
                              ButtonSegment(
                                  value: false,
                                  icon:
                                      Icon(Icons.view_list_rounded, size: 17)),
                            ],
                            selected: {_gridMode},
                            onSelectionChanged: (v) =>
                                setState(() => _gridMode = v.first),
                          ),
                        ],
                      ),
                      if (_selectedIds.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                              color: p.primary.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(10)),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text('${_selectedIds.length} selected',
                                  style: TextStyle(
                                      color: p.primary,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 12.5)),
                              OutlinedButton(
                                onPressed: () async {
                                  await _api.runStudioQbOp('bulk_action',
                                      payload: {
                                        'bulk_op': 'publish',
                                        'question_ids': _selectedIds.toList()
                                      });
                                  setState(() => _selectedIds.clear());
                                  _load();
                                },
                                child: const Text('Publish'),
                              ),
                              OutlinedButton(
                                onPressed: () async {
                                  await _api.runStudioQbOp('bulk_action',
                                      payload: {
                                        'bulk_op': 'review',
                                        'question_ids': _selectedIds.toList()
                                      });
                                  setState(() => _selectedIds.clear());
                                  _load();
                                },
                                child: const Text('Submit Review'),
                              ),
                              OutlinedButton(
                                onPressed: () async {
                                  await _api
                                      .runStudioQbOp('bulk_action', payload: {
                                    'bulk_op': _tab == 'archived'
                                        ? 'restore'
                                        : 'archive',
                                    'question_ids': _selectedIds.toList()
                                  });
                                  setState(() => _selectedIds.clear());
                                  _load();
                                },
                                child: Text(
                                    _tab == 'archived' ? 'Restore' : 'Archive'),
                              ),
                            ],
                          ),
                        ),
                      ],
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
                        Icon(Icons.quiz_outlined, size: 48, color: p.textMuted),
                        const SizedBox(height: 10),
                        Text('No questions match your filters.',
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
                  itemLabel: 'questions',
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
    final qtypes = (widget.filters['question_types'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();
    final diffs = (widget.filters['question_difficulties'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();
    final cats = (widget.filters['question_categories'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();
    final statuses = (widget.filters['question_statuses'] as List? ?? [])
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
                label: 'Question Type',
                value: _questionType,
                items: qtypes,
                onChanged: (v) {
                  setState(() {
                    _questionType = v;
                    _page = 1;
                  });
                  _load();
                }),
            LmsSearchableFilterDropdown(
                label: 'Difficulty Level',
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
                label: 'Category',
                value: _categoryCode,
                items: cats,
                onChanged: (v) {
                  setState(() {
                    _categoryCode = v;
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
              label: 'Usage Scope',
              value: _usedFilter == 'all' ? null : _usedFilter,
              items: const [
                ('used', 'Used in Assessments'),
                ('unused', 'Unused Questions')
              ],
              onChanged: (v) {
                setState(() {
                  _usedFilter = v ?? 'all';
                  _page = 1;
                });
                _load();
              },
            ),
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
            TextField(
              controller: _tagCtrl,
              decoration: InputDecoration(
                  labelText: 'Tags',
                  hintText: 'Search tags...',
                  isDense: true,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10))),
              onSubmitted: (_) {
                _page = 1;
                _load();
              },
            ),
            const SizedBox(height: 12),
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
                    label: const Text('Apply'),
                  ),
                ),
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
            final st = it['status']?.toString() ?? 'approved';
            final diff = it['difficulty']?.toString() ?? 'medium';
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
                      LmsStatusBadge(
                          it['question_type']?.toString().toUpperCase() ??
                              'MCQ',
                          p.primary),
                      const SizedBox(width: 6),
                      LmsStatusBadge(
                          diff.toUpperCase(),
                          diff == 'hard'
                              ? p.danger
                              : (diff == 'medium' ? p.warning : p.success)),
                      const Spacer(),
                      LmsStatusBadge(
                          st == 'approved' ? 'ACTIVE' : st.toUpperCase(),
                          st == 'approved' ? p.success : p.warning),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                      MathFormatter.cleanMathExpressions(
                          it['question_text']?.toString() ?? ''),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: p.text,
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5)),
                  const Spacer(),
                  Row(
                    children: [
                      Text(
                          '${it['subject_name']} • ${it['marks'] ?? 1} marks • Used ${it['usage_count'] ?? 0}×',
                          style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                      const Spacer(),
                      ..._rowActions(p, it),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildTable(LmsPalette p) {
    final allChecked = _items.isNotEmpty &&
        _items.every((e) => _selectedIds.contains(e['id'].toString()));
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: p.border)),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Builder(builder: (context) {
          void toggleSort(String key) {
            setState(() {
              _sortAsc = _sortBy == key ? !_sortAsc : true;
              _sortBy = key;
              _page = 1;
            });
            _load();
          }
          final visibleKeys = <String?>[
            null,
            'question_text',
            if (_visibleCols.contains('type')) 'question_type',
            if (_visibleCols.contains('difficulty')) 'difficulty',
            if (_visibleCols.contains('subject')) 'subject_name',
            if (_visibleCols.contains('course')) null,
            if (_visibleCols.contains('module')) null,
            if (_visibleCols.contains('marks')) 'marks',
            if (_visibleCols.contains('status')) 'status',
            if (_visibleCols.contains('usage')) 'usage_count',
            if (_visibleCols.contains('created')) 'created_at',
            null,
          ];
          final sIdx = _sortBy != null ? visibleKeys.indexOf(_sortBy) : -1;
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
                    : (_items.any((e) => _selectedIds.contains(e['id'].toString()))
                        ? null
                        : false),
                onChanged: (_) => setState(() {
                  if (allChecked) {
                    _selectedIds
                        .removeAll(_items.map((e) => e['id'].toString()));
                  } else {
                    _selectedIds.addAll(_items.map((e) => e['id'].toString()));
                  }
                }),
              ),
            ),
            DataColumn(
                onSort: (_, __) => toggleSort('question_text'),
                label: const Text('Question',
                    style: TextStyle(fontWeight: FontWeight.w800))),
            if (_visibleCols.contains('type'))
              DataColumn(
                  onSort: (_, __) => toggleSort('question_type'),
                  label: const Text('Type',
                      style: TextStyle(fontWeight: FontWeight.w800))),
            if (_visibleCols.contains('difficulty'))
              DataColumn(
                  onSort: (_, __) => toggleSort('difficulty'),
                  label: const Text('Difficulty',
                      style: TextStyle(fontWeight: FontWeight.w800))),
            if (_visibleCols.contains('subject'))
              DataColumn(
                  onSort: (_, __) => toggleSort('subject_name'),
                  label: const Text('Subject',
                      style: TextStyle(fontWeight: FontWeight.w800))),
            if (_visibleCols.contains('course'))
              const DataColumn(
                  label: Text('Course',
                      style: TextStyle(fontWeight: FontWeight.w800))),
            if (_visibleCols.contains('module'))
              const DataColumn(
                  label: Text('Module',
                      style: TextStyle(fontWeight: FontWeight.w800))),
            if (_visibleCols.contains('marks'))
              DataColumn(
                  numeric: true,
                  onSort: (_, __) => toggleSort('marks'),
                  label: const Text('Marks',
                      style: TextStyle(fontWeight: FontWeight.w800))),
            if (_visibleCols.contains('status'))
              DataColumn(
                  onSort: (_, __) => toggleSort('status'),
                  label: const Text('Status',
                      style: TextStyle(fontWeight: FontWeight.w800))),
            if (_visibleCols.contains('usage'))
              DataColumn(
                  numeric: true,
                  onSort: (_, __) => toggleSort('usage_count'),
                  label: const Text('Usage',
                      style: TextStyle(fontWeight: FontWeight.w800))),
            if (_visibleCols.contains('created'))
              DataColumn(
                  onSort: (_, __) => toggleSort('created_at'),
                  label: const Text('Created On',
                      style: TextStyle(fontWeight: FontWeight.w800))),
            const DataColumn(
                label: Text('Actions',
                    style: TextStyle(fontWeight: FontWeight.w800))),
          ],
          rows: _items.map((it) {
            final id = it['id'].toString();
            final diff = it['difficulty']?.toString().toLowerCase() ?? 'medium';
            final st = it['status']?.toString().toLowerCase() ?? 'approved';
            final stLbl = st == 'approved' ? 'Active' : st.toUpperCase();
            return DataRow(
              selected: _selectedIds.contains(id),
              cells: [
                DataCell(Checkbox(
                    value: _selectedIds.contains(id),
                    onChanged: (v) => setState(() {
                          if (v == true) {
                            _selectedIds.add(id);
                          } else {
                            _selectedIds.remove(id);
                          }
                        }))),
                DataCell(SizedBox(
                  width: 245,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                          MathFormatter.cleanMathExpressions(
                              it['question_text']?.toString() ?? ''),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: p.text,
                              fontWeight: FontWeight.w700,
                              fontSize: 13)),
                      if ((it['topic']?.toString() ?? '').isNotEmpty)
                        Text(it['topic'].toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: p.textMuted, fontSize: 11)),
                    ],
                  ),
                )),
                if (_visibleCols.contains('type'))
                  DataCell(LmsStatusBadge(
                      it['question_type']?.toString().toUpperCase() ?? 'MCQ',
                      p.primary)),
                if (_visibleCols.contains('difficulty'))
                  DataCell(LmsStatusBadge(
                      diff.toUpperCase(),
                      diff == 'hard'
                          ? p.danger
                          : (diff == 'medium' ? p.warning : p.success))),
                if (_visibleCols.contains('subject'))
                  DataCell(Text(it['subject_name']?.toString() ?? 'General',
                      style: TextStyle(color: p.text, fontSize: 12.5))),
                if (_visibleCols.contains('course'))
                  DataCell(Text(
                      (it['course_title']?.toString() ?? '').isEmpty
                          ? '-'
                          : it['course_title'].toString(),
                      style: TextStyle(color: p.textMuted, fontSize: 12))),
                if (_visibleCols.contains('module'))
                  DataCell(Text(
                      (it['module_title']?.toString() ?? '').isEmpty
                          ? '-'
                          : it['module_title'].toString(),
                      style: TextStyle(color: p.textMuted, fontSize: 12))),
                if (_visibleCols.contains('marks'))
                  DataCell(Text('${it['marks'] ?? 1}',
                      style: TextStyle(
                          color: p.text, fontWeight: FontWeight.w700))),
                if (_visibleCols.contains('status'))
                  DataCell(LmsStatusBadge(
                      stLbl,
                      st == 'approved'
                          ? p.success
                          : (st == 'archived' ? p.textMuted : p.warning))),
                if (_visibleCols.contains('usage'))
                  DataCell(Text('${it['usage_count'] ?? 0}',
                      style: TextStyle(
                          color: p.text, fontWeight: FontWeight.w700))),
                if (_visibleCols.contains('created'))
                  DataCell(Text(
                      DateFormatter.formatDate(it['created_at'], fallback: ''),
                      style: TextStyle(color: p.textMuted, fontSize: 11.5))),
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
    final st = it['status']?.toString() ?? 'approved';
    return [
      IconButton(
          tooltip: 'Preview',
          icon: const Icon(Icons.visibility_outlined, size: 18),
          onPressed: () => _previewQuestion(it)),
      IconButton(
          tooltip: 'Edit',
          icon: const Icon(Icons.edit_outlined, size: 18),
          onPressed: () => _openQuestionEditor(existing: it)),
      IconButton(
        tooltip: 'Duplicate',
        icon: const Icon(Icons.copy_rounded, size: 17),
        onPressed: () async {
          await _api
              .runStudioQbOp('duplicate', payload: {'question_id': it['id']});
          _load();
        },
      ),
      PopupMenuButton<String>(
        icon: const Icon(Icons.more_horiz_rounded, size: 18),
        onSelected: (v) async {
          if (v == 'publish') {
            await _api.runStudioQbOp('change_status',
                payload: {'question_id': it['id'], 'status': 'approved'});
            _load();
          } else if (v == 'review') {
            await _api.runStudioQbOp('change_status',
                payload: {'question_id': it['id'], 'status': 'under_review'});
            _load();
          } else if (v == 'archive' || v == 'restore') {
            await _api.runStudioQbOp('change_status', payload: {
              'question_id': it['id'],
              'status': v == 'archive' ? 'archived' : 'draft'
            });
            _load();
          } else if (v == 'usage') {
            _showUsageDialog(it);
          } else if (v == 'versions') {
            _showVersionHistoryDialog(it);
          } else if (v == 'delete') {
            try {
              await _api
                  .runStudioQbOp('delete', payload: {'question_id': it['id']});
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
          const PopupMenuItem(
              value: 'publish',
              child: ListTile(
                  dense: true,
                  leading: Icon(Icons.publish_rounded, size: 18),
                  title: Text('Publish Question'))),
          const PopupMenuItem(
              value: 'review',
              child: ListTile(
                  dense: true,
                  leading: Icon(Icons.rate_review_outlined, size: 18),
                  title: Text('Submit for Review'))),
          const PopupMenuItem(
              value: 'usage',
              child: ListTile(
                  dense: true,
                  leading: Icon(Icons.account_tree_outlined, size: 18),
                  title: Text('Usage History'))),
          const PopupMenuItem(
              value: 'versions',
              child: ListTile(
                  dense: true,
                  leading: Icon(Icons.history_rounded, size: 18),
                  title: Text('Version History'))),
          PopupMenuItem(
              value: st == 'archived' ? 'restore' : 'archive',
              child: ListTile(
                  dense: true,
                  leading: Icon(
                      st == 'archived'
                          ? Icons.restore_rounded
                          : Icons.archive_outlined,
                      size: 18),
                  title:
                      Text(st == 'archived' ? 'Restore to Draft' : 'Archive'))),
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

class _LmsQuestionEditorDialog extends StatefulWidget {
  final Map<String, dynamic> filters;
  final LmsApiService api;
  final Map<String, dynamic>? existing;
  final String? initialType;

  const _LmsQuestionEditorDialog(
      {required this.filters,
      required this.api,
      this.existing,
      this.initialType});

  @override
  State<_LmsQuestionEditorDialog> createState() =>
      _LmsQuestionEditorDialogState();
}

class _LmsQuestionEditorDialogState extends State<_LmsQuestionEditorDialog>
    with SingleTickerProviderStateMixin {
  late TabController _tabs;
  late TextEditingController _titleCtrl;
  late TextEditingController _promptCtrl;
  late TextEditingController _topicCtrl;
  late TextEditingController _outcomeCtrl;
  late TextEditingController _tagsCtrl;
  late TextEditingController _marksCtrl;
  late TextEditingController _negMarksCtrl;
  late TextEditingController _partialMarksCtrl;
  late TextEditingController _explCtrl;
  late TextEditingController _modelAnsCtrl;
  late TextEditingController _numTolCtrl;
  late TextEditingController _numUnitCtrl;

  String _qType = 'mcq';
  String _difficulty = 'medium';
  String? _subjectId;
  String? _courseId;
  String? _chapterId;
  String? _categoryCode;
  String _language = 'EN';
  String _evalMethod = 'auto';
  bool _caseSensitive = false;
  bool _saving = false;
  bool _mobilePreview = false;

  final List<TextEditingController> _optionCtrls = [];
  final Set<int> _correctIndices = {0};
  final List<(TextEditingController, TextEditingController)> _matchPairs = [];

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
    final e = widget.existing;
    _qType = e?['question_type']?.toString().toLowerCase() ??
        widget.initialType?.toLowerCase() ??
        'mcq';
    _difficulty = e?['difficulty']?.toString().toLowerCase() ?? 'medium';
    _subjectId = e?['subject_id']?.toString();
    _courseId = e?['course_id']?.toString();
    _chapterId = e?['chapter_id']?.toString();
    _categoryCode = e?['category_code']?.toString();
    if (_categoryCode != null && _categoryCode!.isEmpty) _categoryCode = null;
    _language = e?['language_code']?.toString() ?? 'EN';
    _evalMethod = e?['evaluation_method']?.toString() ??
        (['short_answer', 'long_answer'].contains(_qType) ? 'manual' : 'auto');
    _caseSensitive = e?['case_sensitive'] == true;

    _titleCtrl = TextEditingController(text: e?['title']?.toString() ?? '');
    _promptCtrl =
        TextEditingController(text: e?['question_text']?.toString() ?? '');
    _topicCtrl = TextEditingController(text: e?['topic']?.toString() ?? '');
    _outcomeCtrl =
        TextEditingController(text: e?['learning_outcome']?.toString() ?? '');
    _tagsCtrl =
        TextEditingController(text: ((e?['tags'] as List?) ?? []).join(', '));
    _marksCtrl = TextEditingController(text: (e?['marks'] ?? 1).toString());
    _negMarksCtrl =
        TextEditingController(text: (e?['negative_marks'] ?? 0).toString());
    _partialMarksCtrl =
        TextEditingController(text: (e?['partial_marks'] ?? 0).toString());
    _explCtrl =
        TextEditingController(text: e?['explanation']?.toString() ?? '');
    _modelAnsCtrl = TextEditingController(
        text: e?['correct_answer']?.toString() ??
            e?['model_answer']?.toString() ??
            '');
    _numTolCtrl = TextEditingController(
        text: (e?['numeric_tolerance'] ?? 0.01).toString());
    _numUnitCtrl =
        TextEditingController(text: e?['numeric_unit']?.toString() ?? '');

    final existingOpts =
        (e?['options'] as List? ?? []).map((o) => o.toString()).toList();
    if (existingOpts.isNotEmpty) {
      for (var i = 0; i < existingOpts.length; i++) {
        _optionCtrls.add(TextEditingController(text: existingOpts[i]));
      }
      final ans = e?['correct_answer']?.toString() ?? '';
      _correctIndices.clear();
      for (var i = 0; i < existingOpts.length; i++) {
        if (ans == existingOpts[i] ||
            ans.split(',').map((s) => s.trim()).contains(existingOpts[i]) ||
            ans == String.fromCharCode(65 + i)) {
          _correctIndices.add(i);
        }
      }
      if (_correctIndices.isEmpty) _correctIndices.add(0);
    } else if (_qType == 'true_false') {
      _optionCtrls.addAll([
        TextEditingController(text: 'True'),
        TextEditingController(text: 'False')
      ]);
    } else {
      for (var i = 0; i < 4; i++) {
        _optionCtrls.add(TextEditingController());
      }
    }

    final rawPairs = e?['options'] as List? ?? [];
    final loadedPairs = <Map<String, dynamic>>[];
    for (final rp in rawPairs) {
      if (rp is Map && (rp['left'] != null || rp['right'] != null)) {
        loadedPairs.add(Map<String, dynamic>.from(rp));
      }
    }
    if (loadedPairs.isNotEmpty) {
      for (final pr in loadedPairs) {
        _matchPairs.add((
          TextEditingController(text: pr['left']?.toString() ?? ''),
          TextEditingController(text: pr['right']?.toString() ?? ''),
        ));
      }
    } else {
      _matchPairs.addAll([
        (TextEditingController(), TextEditingController()),
        (TextEditingController(), TextEditingController()),
      ]);
    }
  }

  @override
  void dispose() {
    _tabs.dispose();
    _titleCtrl.dispose();
    _promptCtrl.dispose();
    _topicCtrl.dispose();
    _outcomeCtrl.dispose();
    _tagsCtrl.dispose();
    _marksCtrl.dispose();
    _negMarksCtrl.dispose();
    _partialMarksCtrl.dispose();
    _explCtrl.dispose();
    _modelAnsCtrl.dispose();
    _numTolCtrl.dispose();
    _numUnitCtrl.dispose();
    for (final c in _optionCtrls) {
      c.dispose();
    }
    for (final pr in _matchPairs) {
      pr.$1.dispose();
      pr.$2.dispose();
    }
    super.dispose();
  }

  Future<void> _save(String status) async {
    if (_promptCtrl.text.trim().length < 3) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter the question content.')));
      return;
    }
    setState(() => _saving = true);
    try {
      List<dynamic> opts = [];
      String correctAns = _modelAnsCtrl.text.trim();

      if ([
        'mcq',
        'multi_select',
        'true_false',
        'assertion_reason',
        'image_based',
        'audio_based'
      ].contains(_qType)) {
        opts = _optionCtrls
            .map((c) => c.text.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        final picked = _correctIndices
            .where((idx) => idx < opts.length)
            .map((idx) => opts[idx].toString())
            .toList();
        if (picked.isNotEmpty) correctAns = picked.join(', ');
      } else if (_qType == 'match_following') {
        opts = _matchPairs
            .map((m) => {'left': m.$1.text.trim(), 'right': m.$2.text.trim()})
            .toList();
        correctAns = _matchPairs
            .map((m) => '${m.$1.text.trim()}=${m.$2.text.trim()}')
            .join('; ');
      }

      await widget.api.runStudioQbOp('save_question', payload: {
        if (widget.existing != null) 'question_id': widget.existing!['id'],
        'title': _titleCtrl.text.trim(),
        'question_text': _promptCtrl.text.trim(),
        'question_type': _qType,
        'difficulty': _difficulty,
        'subject_id': _subjectId,
        'course_id': _courseId,
        'chapter_id': _chapterId,
        'topic': _topicCtrl.text.trim(),
        'category_code': _categoryCode,
        'language_code': _language,
        'learning_outcome': _outcomeCtrl.text.trim(),
        'tags': _tagsCtrl.text
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList(),
        'options': opts,
        'correct_answer': correctAns,
        'model_answer': _modelAnsCtrl.text.trim(),
        'marks': int.tryParse(_marksCtrl.text) ?? 1,
        'negative_marks': double.tryParse(_negMarksCtrl.text) ?? 0.0,
        'partial_marks': double.tryParse(_partialMarksCtrl.text) ?? 0.0,
        'evaluation_method': _evalMethod,
        'numeric_tolerance': double.tryParse(_numTolCtrl.text),
        'numeric_unit': _numUnitCtrl.text.trim(),
        'case_sensitive': _caseSensitive,
        'explanation': _explCtrl.text.trim(),
        'status': status,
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
    final qtypes = (widget.filters['question_types'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();
    final diffs = (widget.filters['question_difficulties'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();
    final cats = (widget.filters['question_categories'] as List? ?? [])
        .map((e) => (e['code'].toString(), e['label'].toString()))
        .toList();
    final subjects = (widget.filters['subjects'] as List? ?? [])
        .map((e) => (e['id'].toString(), e['name'].toString()))
        .toList();
    final courses = (widget.filters['courses'] as List? ?? [])
        .map((e) => (e['id'].toString(), e['title'].toString()))
        .toList();
    final modules = (widget.filters['modules'] as List? ?? [])
        .where(
            (m) => _courseId == null || m['course_id']?.toString() == _courseId)
        .map((e) => (e['id'].toString(), e['title'].toString()))
        .toList();

    return Dialog(
      backgroundColor: p.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: SizedBox(
        width: math.min(860.0, MediaQuery.sizeOf(context).width - 32),
        height: math.min(620.0, MediaQuery.sizeOf(context).height * 0.88),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 12, 8),
              child: Row(
                children: [
                  Icon(Icons.quiz_rounded, color: p.primary),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text(
                          widget.existing == null
                              ? 'Create Question'
                              : 'Edit Question (Preserves Historical Attempts)',
                          style: TextStyle(
                              color: p.text,
                              fontWeight: FontWeight.w800,
                              fontSize: 16))),
                  IconButton(
                      onPressed: () => Navigator.pop(context, false),
                      icon: const Icon(Icons.close_rounded)),
                ],
              ),
            ),
            TabBar(
              controller: _tabs,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: p.primary,
              unselectedLabelColor: p.textMuted,
              tabs: const [
                Tab(text: 'A. Info & Meta'),
                Tab(text: 'B. Content & Math'),
                Tab(text: 'C/D. Answers & Marks'),
                Tab(text: 'E. Preview'),
              ],
            ),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  // Tab A: Info & Curriculum
                  SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        TextField(
                            controller: _titleCtrl,
                            decoration: const InputDecoration(
                                labelText:
                                    'Question Title / Reference (Optional)',
                                border: OutlineInputBorder())),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                                child: LmsSearchableFilterDropdown(
                                    label: 'Question Type',
                                    value: _qType,
                                    items: qtypes,
                                    onChanged: (v) =>
                                        setState(() => _qType = v ?? 'mcq'))),
                            const SizedBox(width: 8),
                            Expanded(
                                child: LmsSearchableFilterDropdown(
                                    label: 'Difficulty',
                                    value: _difficulty,
                                    items: diffs,
                                    onChanged: (v) => setState(
                                        () => _difficulty = v ?? 'medium'))),
                            const SizedBox(width: 8),
                            Expanded(
                                child: LmsSearchableFilterDropdown(
                                    label: 'Category',
                                    value: _categoryCode,
                                    items: cats,
                                    onChanged: (v) =>
                                        setState(() => _categoryCode = v))),
                          ],
                        ),
                        Row(
                          children: [
                            Expanded(
                                child: LmsSearchableFilterDropdown(
                                    label: 'Subject',
                                    value: _subjectId,
                                    items: subjects,
                                    onChanged: (v) =>
                                        setState(() => _subjectId = v))),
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
                                    onChanged: (v) =>
                                        setState(() => _chapterId = v))),
                          ],
                        ),
                        Row(
                          children: [
                            Expanded(
                                child: TextField(
                                    controller: _topicCtrl,
                                    decoration: const InputDecoration(
                                        labelText: 'Topic',
                                        border: OutlineInputBorder()))),
                            const SizedBox(width: 8),
                            Expanded(
                                child: TextField(
                                    controller: _tagsCtrl,
                                    decoration: const InputDecoration(
                                        labelText: 'Tags (comma-separated)',
                                        border: OutlineInputBorder()))),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextField(
                            controller: _outcomeCtrl,
                            decoration: const InputDecoration(
                                labelText: 'Learning Outcome',
                                border: OutlineInputBorder())),
                      ],
                    ),
                  ),

                  // Tab B: Rich Content & Math Symbols
                  SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            '√',
                            '∑',
                            '∫',
                            'π',
                            'θ',
                            'α',
                            'β',
                            '±',
                            '×',
                            '÷',
                            '≤',
                            '≥',
                            '≠',
                            '^{2}',
                            '_{2}',
                            r'\frac{a}{b}',
                            'H₂O',
                            'CO₂'
                          ]
                              .map((sym) => ActionChip(
                                    label: Text(sym,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w700)),
                                    onPressed: () {
                                      final sel = _promptCtrl.selection;
                                      final txt = _promptCtrl.text;
                                      final pos =
                                          sel.isValid ? sel.start : txt.length;
                                      _promptCtrl.text = txt.substring(0, pos) +
                                          sym +
                                          txt.substring(pos);
                                      setState(() {});
                                    },
                                  ))
                              .toList(),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _promptCtrl,
                          maxLines: 8,
                          decoration: const InputDecoration(
                              labelText:
                                  'Question Prompt * (supports LaTeX/Math symbols & Markdown)',
                              alignLabelWithHint: true,
                              border: OutlineInputBorder()),
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final f = await FilePicker.platform
                                .pickFiles(withData: true);
                            if (f == null || f.files.single.bytes == null) {
                              return;
                            }
                            final up = await widget.api
                                .uploadContentLibraryResource(
                                    f.files.single.bytes!, f.files.single.name,
                                    fields: {
                                  'title':
                                      'QB Attachment: ${f.files.single.name}'
                                });
                            _promptCtrl.text =
                                '${_promptCtrl.text}\n\n![diagram](${up['file_url']})';
                            setState(() {});
                          },
                          icon: const Icon(Icons.image_outlined, size: 18),
                          label: const Text(
                              'Attach Diagram / Audio via Content Library'),
                        ),
                      ],
                    ),
                  ),

                  // Tab C/D: Dynamic Answer Configuration & Marks
                  SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if ([
                          'mcq',
                          'multi_select',
                          'true_false',
                          'assertion_reason',
                          'image_based',
                          'audio_based'
                        ].contains(_qType)) ...[
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                  'Options (Mark correct answer${_qType == 'multi_select' ? 's' : ''})',
                                  style: TextStyle(
                                      color: p.text,
                                      fontWeight: FontWeight.w800)),
                              if (_qType != 'true_false')
                                TextButton.icon(
                                    onPressed: () => setState(() => _optionCtrls
                                        .add(TextEditingController())),
                                    icon: const Icon(Icons.add_rounded),
                                    label: const Text('Add Option')),
                            ],
                          ),
                          ..._optionCtrls.asMap().entries.map((e) {
                            final idx = e.key;
                            final isCorrect = _correctIndices.contains(idx);
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Row(
                                children: [
                                  Checkbox(
                                    value: isCorrect,
                                    onChanged: (v) => setState(() {
                                      if (_qType == 'multi_select') {
                                        if (v == true) {
                                          _correctIndices.add(idx);
                                        } else {
                                          _correctIndices.remove(idx);
                                        }
                                      } else {
                                        _correctIndices
                                          ..clear()
                                          ..add(idx);
                                      }
                                    }),
                                  ),
                                  Expanded(
                                      child: TextField(
                                          controller: e.value,
                                          decoration: InputDecoration(
                                              labelText:
                                                  'Option ${String.fromCharCode(65 + idx)}',
                                              isDense: true,
                                              border:
                                                  const OutlineInputBorder()))),
                                  if (_optionCtrls.length > 2 &&
                                      _qType != 'true_false')
                                    IconButton(
                                        icon: const Icon(
                                            Icons.remove_circle_outline),
                                        onPressed: () => setState(() {
                                              _optionCtrls.removeAt(idx);
                                            })),
                                ],
                              ),
                            );
                          }),
                        ] else if (_qType == 'match_following') ...[
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('Match the Following Pairs',
                                  style: TextStyle(
                                      color: p.text,
                                      fontWeight: FontWeight.w800)),
                              TextButton.icon(
                                onPressed: () =>
                                    setState(() => _matchPairs.add((
                                          TextEditingController(),
                                          TextEditingController(),
                                        ))),
                                icon: const Icon(Icons.add_rounded, size: 17),
                                label: const Text('Add Pair'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          ..._matchPairs.asMap().entries.map((e) => Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Row(
                                  children: [
                                    Expanded(
                                        child: TextField(
                                            controller: e.value.$1,
                                            decoration: InputDecoration(
                                                labelText: 'Left ${e.key + 1}',
                                                hintText: 'Prompt item',
                                                isDense: true,
                                                border:
                                                    const OutlineInputBorder()))),
                                    const SizedBox(width: 8),
                                    const Icon(Icons.arrow_forward_rounded),
                                    const SizedBox(width: 8),
                                    Expanded(
                                        child: TextField(
                                            controller: e.value.$2,
                                            decoration: InputDecoration(
                                                labelText: 'Right ${e.key + 1}',
                                                hintText: 'Matching pair',
                                                isDense: true,
                                                border:
                                                    const OutlineInputBorder()))),
                                    if (_matchPairs.length > 2)
                                      IconButton(
                                        icon: const Icon(
                                            Icons.remove_circle_outline),
                                        onPressed: () {
                                          final removed =
                                              _matchPairs.removeAt(e.key);
                                          removed.$1.dispose();
                                          removed.$2.dispose();
                                          setState(() {});
                                        },
                                      ),
                                  ],
                                ),
                              )),
                        ] else if (_qType == 'numerical') ...[
                          Row(
                            children: [
                              Expanded(
                                  child: TextField(
                                      controller: _modelAnsCtrl,
                                      decoration: const InputDecoration(
                                          labelText:
                                              'Expected Numerical Value *',
                                          border: OutlineInputBorder()))),
                              const SizedBox(width: 8),
                              Expanded(
                                  child: TextField(
                                      controller: _numTolCtrl,
                                      decoration: const InputDecoration(
                                          labelText: 'Tolerance (+/-)',
                                          border: OutlineInputBorder()))),
                              const SizedBox(width: 8),
                              Expanded(
                                  child: TextField(
                                      controller: _numUnitCtrl,
                                      decoration: const InputDecoration(
                                          labelText: 'Unit (optional)',
                                          border: OutlineInputBorder()))),
                            ],
                          ),
                        ] else ...[
                          TextField(
                              controller: _modelAnsCtrl,
                              maxLines: 3,
                              decoration: const InputDecoration(
                                  labelText:
                                      'Expected / Accepted Answer(s) or Model Rubric *',
                                  border: OutlineInputBorder())),
                          if (_qType == 'fill_blanks')
                            CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                value: _caseSensitive,
                                title: const Text('Case Sensitive Match'),
                                onChanged: (v) => setState(
                                    () => _caseSensitive = v ?? false)),
                        ],
                        const Divider(height: 22),
                        Row(
                          children: [
                            Expanded(
                                child: TextField(
                                    controller: _marksCtrl,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                        labelText: 'Marks',
                                        border: OutlineInputBorder()))),
                            const SizedBox(width: 8),
                            Expanded(
                                child: TextField(
                                    controller: _negMarksCtrl,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                        labelText: 'Negative Marks',
                                        border: OutlineInputBorder()))),
                            const SizedBox(width: 8),
                            Expanded(
                                child: TextField(
                                    controller: _partialMarksCtrl,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                        labelText: 'Partial Marks',
                                        border: OutlineInputBorder()))),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextField(
                            controller: _explCtrl,
                            maxLines: 3,
                            decoration: const InputDecoration(
                                labelText: 'Detailed Solution Explanation',
                                border: OutlineInputBorder())),
                      ],
                    ),
                  ),

                  // Tab E: Live Preview
                  SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        SegmentedButton<bool>(
                          segments: const [
                            ButtonSegment(
                                value: false, label: Text('Desktop Preview')),
                            ButtonSegment(
                                value: true, label: Text('Mobile Preview'))
                          ],
                          selected: {_mobilePreview},
                          onSelectionChanged: (v) =>
                              setState(() => _mobilePreview = v.first),
                        ),
                        const SizedBox(height: 12),
                        Center(
                          child: Container(
                            width: _mobilePreview ? 360 : 720,
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                                color: p.surfaceAlt,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: p.border)),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                    MathFormatter.cleanMathExpressions(
                                        _promptCtrl.text),
                                    style: TextStyle(
                                        color: p.text,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 15)),
                                const SizedBox(height: 10),
                                ..._optionCtrls
                                    .map((c) => c.text.trim())
                                    .where((s) => s.isNotEmpty)
                                    .map((opt) => Padding(
                                          padding:
                                              const EdgeInsets.only(bottom: 6),
                                          child: Container(
                                            width: double.infinity,
                                            padding: const EdgeInsets.all(10),
                                            decoration: BoxDecoration(
                                                color: p.surface,
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                                border: Border.all(
                                                    color: p.border)),
                                            child: Text(MathFormatter
                                                .cleanMathExpressions(opt)),
                                          ),
                                        )),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Wrap(
                spacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  TextButton(
                      onPressed:
                          _saving ? null : () => Navigator.pop(context, false),
                      child: const Text('Cancel')),
                  OutlinedButton(
                      onPressed: _saving ? null : () => _save('draft'),
                      child: const Text('Save Draft')),
                  OutlinedButton(
                      onPressed: _saving ? null : () => _save('under_review'),
                      child: const Text('Submit Review')),
                  ElevatedButton(
                    onPressed: _saving ? null : () => _save('approved'),
                    style: ElevatedButton.styleFrom(
                        backgroundColor: p.primary,
                        foregroundColor: Colors.white),
                    child: Text(_saving ? 'Saving...' : 'Save & Publish'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
