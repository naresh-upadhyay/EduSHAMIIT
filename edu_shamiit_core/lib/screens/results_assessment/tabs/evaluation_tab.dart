import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../widgets/dropdowns/dropdowns.dart';
import '../models/ra_models.dart';
import '../providers/ra_provider.dart';
import '../services/ra_api_service.dart';
import '../widgets/ra_shared_components.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
import 'package:edu_shamiit_core/services/system_lookup_service.dart';
class RaEvaluationTab extends ConsumerStatefulWidget {
  const RaEvaluationTab({super.key});

  @override
  ConsumerState<RaEvaluationTab> createState() => _RaEvaluationTabState();
}

class _RaEvaluationTabState extends ConsumerState<RaEvaluationTab> {
  final Map<String, TextEditingController> _marksCtrls = {};
  final Map<String, TextEditingController> _graceCtrls = {};
  final Map<String, TextEditingController> _remarkCtrls = {};
  final Map<String, String> _attOverrides = {};
  final Set<String> _selectedAssessmentIds = {};
  bool _dirtyMarks = false;
  bool _isSavingMarks = false;
  bool _isFullScreen = false;

  Future<void> _runBulkAssessmentAction(String mode, List<RaAssessment> assessments) async {
    if (_selectedAssessmentIds.isEmpty) return;
    setState(() => _isSavingMarks = true);
    try {
      final selectedList = assessments.where((a) => _selectedAssessmentIds.contains(a.id)).toList();
      if (mode == 'SUBMIT') {
        await RaApiService.instance.executeModerationAction(
          assessmentIds: _selectedAssessmentIds.toList(),
          action: 'REVIEW',
          remarks: 'Submitted for moderation via bulk evaluation bar',
        );
        _toast('Submitted ${_selectedAssessmentIds.length} assessment(s) for moderation.');
      } else if (mode == 'LOCK' || mode == 'UNLOCK') {
        final lock = mode == 'LOCK';
        for (final a in selectedList) {
          await RaApiService.instance.upsertAssessment({'id': a.id, 'title': a.title, 'is_locked': lock});
        }
        _toast('${lock ? 'Locked' : 'Unlocked'} ${selectedList.length} assessment(s).');
      } else if (mode == 'ARCHIVE') {
        for (final a in selectedList) {
          await RaApiService.instance.deleteAssessment(a.id);
        }
        _toast('Archived ${selectedList.length} assessment(s).');
      }
      _selectedAssessmentIds.clear();
      await ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab();
    } catch (e) {
      _toast(e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _isSavingMarks = false);
    }
  }

  @override
  void dispose() {
    for (final c in _marksCtrls.values) {
      c.dispose();
    }
    for (final c in _graceCtrls.values) {
      c.dispose();
    }
    for (final c in _remarkCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _syncControllers(List<RaStudentMark> rows) {
    final ids = rows.map((r) => r.studentId).toSet();
    _marksCtrls.removeWhere((k, v) {
      if (!ids.contains(k)) {
        v.dispose();
        return true;
      }
      return false;
    });
    _graceCtrls.removeWhere((k, v) {
      if (!ids.contains(k)) {
        v.dispose();
        return true;
      }
      return false;
    });
    _remarkCtrls.removeWhere((k, v) {
      if (!ids.contains(k)) {
        v.dispose();
        return true;
      }
      return false;
    });
    for (final r in rows) {
      _marksCtrls.putIfAbsent(
        r.studentId,
        () => TextEditingController(text: r.obtainedMarks != null ? _fmtNum(r.obtainedMarks!) : ''),
      );
      _graceCtrls.putIfAbsent(
        r.studentId,
        () => TextEditingController(text: r.graceMarks > 0 ? _fmtNum(r.graceMarks) : '0'),
      );
      _remarkCtrls.putIfAbsent(
        r.studentId,
        () => TextEditingController(text: r.remarks),
      );
      _attOverrides.putIfAbsent(r.studentId, () => r.attendanceStatus);
    }
  }

  void _resetControllers(List<RaStudentMark> rows) {
    for (final c in _marksCtrls.values) {
      c.dispose();
    }
    for (final c in _graceCtrls.values) {
      c.dispose();
    }
    for (final c in _remarkCtrls.values) {
      c.dispose();
    }
    _marksCtrls.clear();
    _graceCtrls.clear();
    _remarkCtrls.clear();
    _attOverrides.clear();
    _dirtyMarks = false;
    _syncControllers(rows);
  }

  String _fmtNum(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: isError ? RaPalette.rose : RaPalette.emerald),
    );
  }

  Future<void> _saveCurrentMarks({required bool submit}) async {
    final st = ref.read(resultsAssessmentProvider);
    final assId = st.selectedAssessmentId;
    if (assId == null) return;
    final rows = st.studentMarks;
    final entries = <Map<String, dynamic>>[];

    for (final r in rows) {
      final att = _attOverrides[r.studentId] ?? r.attendanceStatus;
      final txt = _marksCtrls[r.studentId]?.text.trim() ?? '';
      final gTxt = _graceCtrls[r.studentId]?.text.trim() ?? '0';
      final rem = _remarkCtrls[r.studentId]?.text.trim() ?? '';
      final obt = txt.isEmpty ? null : double.tryParse(txt);
      final grace = double.tryParse(gTxt) ?? 0.0;
      if (att == 'PRESENT' && obt != null && (obt < 0 || obt > r.maxMarks)) {
        _toast('${r.studentName}: marks must be between 0 and ${_fmtNum(r.maxMarks)}', isError: true);
        return;
      }
      entries.add({
        'student_id': r.studentId,
        'attendance_status': att,
        'obtained_marks': att == 'PRESENT' ? obt : null,
        'grace_marks': grace,
        'remarks': rem,
      });
    }

    setState(() => _isSavingMarks = true);
    try {
      await RaApiService.instance.saveStudentMarks(
        assId,
        entries: entries,
        submitMode: submit,
        changeSource: 'EVALUATION',
        reason: submit ? 'Submitted evaluation for moderation' : 'Saved mark entry draft',
      );
      _toast(submit ? 'Evaluation submitted for moderation!' : 'Student marks saved cleanly.');
      _dirtyMarks = false;
      await ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab();
    } catch (e) {
      _toast(e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _isSavingMarks = false);
    }
  }

  Future<void> _handleBulkImport(String assessmentId) async {
    final pick = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['csv', 'xlsx'],
      withData: true,
    );
    if (pick == null || pick.files.isEmpty) return;
    final f = pick.files.first;
    final bytes = f.bytes;
    if (bytes == null) return;

    setState(() => _isSavingMarks = true);
    try {
      final res = await RaApiService.instance.importMarksFile(assessmentId, f.name, bytes);
      final imp = res['imported_count'] ?? 0;
      final errs = (res['errors'] as List? ?? []);
      if (errs.isNotEmpty && mounted) {
        await showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            title: Text('Import Completed ($imp imported, ${errs.length} errors)'),
            content: SizedBox(
              width: math.min(440, MediaQuery.sizeOf(ctx).width - 80),
              height: math.min(240, MediaQuery.sizeOf(ctx).height * 0.65),
              child: ListView(
                children: errs.map((e) => ListTile(dense: true, title: Text('Row ${e['row']}: ${e['error']}'))).toList(),
              ),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
          ),
        );
      } else {
        _toast('Imported $imp student marks successfully.');
      }
      await ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab();
    } catch (e) {
      _toast(e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _isSavingMarks = false);
    }
  }

  Future<void> _handleExportMarks(String assessmentId) async {
    try {
      final bytes = await RaApiService.instance.downloadBytes('/marks/$assessmentId/export');
      await raSaveAndOpenBytes('marks_${assessmentId.substring(0, 8)}.xlsx', bytes);
      _toast('Exported marks workbook (.xlsx)');
    } catch (e) {
      _toast(e.toString(), isError: true);
    }
  }

  Future<void> _uploadStudentEvidence(String assessmentId, RaStudentMark row) async {
    final pick = await FilePicker.platform.pickFiles(withData: true);
    if (pick == null || pick.files.isEmpty) return;
    final f = pick.files.first;
    if (f.bytes == null) return;
    try {
      final url = await RaApiService.instance.uploadDocument(f.name, f.bytes!);
      await RaApiService.instance.saveStudentMarks(
        assessmentId,
        entries: [
          {
            'student_id': row.studentId,
            'attendance_status': row.attendanceStatus,
            'obtained_marks': row.obtainedMarks,
            'grace_marks': row.graceMarks,
            'remarks': row.remarks,
            'evidence_url': url,
          }
        ],
        changeSource: 'EVIDENCE_UPLOAD',
        reason: 'Attached answer script / evidence (${f.name})',
      );
      _toast('Uploaded evidence: ${f.name}');
      await ref.read(resultsAssessmentProvider.notifier).loadMarksRoster(assessmentId);
    } catch (e) {
      _toast(e.toString(), isError: true);
    }
  }

  Future<void> _openUpsertAssessmentDialog({RaAssessment? existing}) async {
    final st = ref.read(resultsAssessmentProvider);
    final opts = st.filterOptions;
    final titleCtrl = TextEditingController(text: existing?.title ?? '');
    final codeCtrl = TextEditingController(text: existing?.assessmentCode ?? '');
    final maxCtrl = TextEditingController(text: existing != null ? _fmtNum(existing.maxMarks) : '100');
    final passCtrl = TextEditingController(text: existing != null ? _fmtNum(existing.passingMarks) : '40');
    final wtCtrl = TextEditingController(text: existing != null ? _fmtNum(existing.weightagePct) : '20');
    final instrCtrl = TextEditingController(text: existing?.instructions ?? '');

    String typeCode = existing?.assessmentTypeCode ?? (opts.assessmentTypes.isNotEmpty ? (opts.assessmentTypes.first['code'] ?? 'TERM_EXAM').toString() : 'TERM_EXAM');
    String clsName = existing?.className ?? (st.className != 'All Classes' ? st.className : (opts.classes.isNotEmpty ? opts.classes.first.label : 'Class 10'));
    String secName = existing?.sectionName ?? (st.sectionName != 'All' ? st.sectionName : 'All');
    final initSubs = opts.subjectsFor(clsName, secName, academicYear: st.academicYear, includeAllOption: false);
    String subName = existing?.subjectName ??
        (st.subjectName != 'All Subjects' && initSubs.contains(st.subjectName)
            ? st.subjectName
            : (initSubs.isNotEmpty ? initSubs.first : (opts.subjects.isNotEmpty ? opts.subjects.first.label : 'Mathematics')));
    String? evalId = existing?.assignedEvaluatorId;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDState) {
          final dlgSections = [
            'All',
            ...opts.sections.where((s) => (s.extra ?? '') == clsName).map((s) => s.label).toSet(),
          ];
          if (!dlgSections.contains(secName)) secName = 'All';
          final dlgSubjects = opts.subjectsFor(clsName, secName, academicYear: st.academicYear, includeAllOption: false);
          final subChoices = dlgSubjects.isNotEmpty ? dlgSubjects : opts.subjects.map((s) => s.label).toSet().toList();
          if (!subChoices.contains(subName) && subChoices.isNotEmpty) {
            subName = subChoices.first;
          }
          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            title: Text(existing == null ? 'Create Assessment' : 'Edit Assessment (${existing.assessmentCode})'),
            content: SizedBox(
              width: math.min(540, MediaQuery.sizeOf(ctx).width - 80),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Assessment Title *', border: OutlineInputBorder())),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: AppSearchableDropdown<String>(
                            label: 'Assessment Type',
                            value: typeCode,
                            items: opts.assessmentTypes.map((e) => (e['code'] ?? '').toString()).toList(),
                            itemLabel: (c) => (opts.assessmentTypes.firstWhere((e) => e['code'] == c, orElse: () => {'label': c})['label'] ?? c).toString(),
                            onChanged: (v) {
                              if (v != null) setDState(() => typeCode = v);
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(controller: codeCtrl, decoration: const InputDecoration(labelText: 'Code (auto if blank)', border: OutlineInputBorder())),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: AppSearchableDropdown<String>(
                            label: 'Class',
                            value: opts.classes.any((c) => c.label == clsName) ? clsName : (opts.classes.isNotEmpty ? opts.classes.first.label : clsName),
                            items: opts.classes.map((c) => c.label).toSet().toList(),
                            itemLabel: (c) => c,
                            onChanged: (v) {
                              if (v != null) {
                                setDState(() {
                                  clsName = v;
                                  secName = 'All';
                                  final nextSubs = opts.subjectsFor(clsName, secName, academicYear: st.academicYear, includeAllOption: false);
                                  if (nextSubs.isNotEmpty && !nextSubs.contains(subName)) {
                                    subName = nextSubs.first;
                                  }
                                });
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: AppSearchableDropdown<String>(
                            label: 'Section',
                            value: secName,
                            items: dlgSections,
                            itemLabel: (s) => s,
                            onChanged: (v) {
                              if (v != null) {
                                setDState(() {
                                  secName = v;
                                  final nextSubs = opts.subjectsFor(clsName, secName, academicYear: st.academicYear, includeAllOption: false);
                                  if (nextSubs.isNotEmpty && !nextSubs.contains(subName)) {
                                    subName = nextSubs.first;
                                  }
                                });
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    AppSearchableDropdown<String>(
                      label: 'Subject (Section-Offered)',
                      value: subChoices.contains(subName) ? subName : (subChoices.isNotEmpty ? subChoices.first : subName),
                      items: subChoices,
                      itemLabel: (s) => s,
                      onChanged: (v) {
                        if (v != null) setDState(() => subName = v);
                      },
                    ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: maxCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Max Marks *', border: OutlineInputBorder()))),
                      const SizedBox(width: 8),
                      Expanded(child: TextField(controller: passCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Passing Marks *', border: OutlineInputBorder()))),
                      const SizedBox(width: 8),
                      Expanded(child: TextField(controller: wtCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Weightage %', border: OutlineInputBorder()))),
                    ],
                  ),
                  const SizedBox(height: 10),
                  AppSearchableDropdown<String>(
                    label: 'Assigned Evaluator',
                    value: evalId,
                    items: opts.evaluators.map((e) => e.code).toList(),
                    itemLabel: (id) => opts.evaluators.firstWhere((e) => e.code == id, orElse: () => const RaLookupOption(code: '', label: 'Select Evaluator')).label,
                    onChanged: (v) => setDState(() => evalId = v),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: instrCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Evaluation Instructions', border: OutlineInputBorder())),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (titleCtrl.text.trim().isEmpty) return;
                try {
                  await RaApiService.instance.upsertAssessment({
                    if (existing != null) 'id': existing.id,
                    'title': titleCtrl.text.trim(),
                    'assessment_code': codeCtrl.text.trim(),
                    'assessment_type_code': typeCode,
                    'academic_year': st.academicYear,
                    'term_code': 'ALL',
                    'class_name': clsName,
                    'section_name': secName,
                    'subject_name': subName,
                    'max_marks': double.tryParse(maxCtrl.text) ?? 100,
                    'passing_marks': double.tryParse(passCtrl.text) ?? 40,
                    'weightage_pct': double.tryParse(wtCtrl.text) ?? 20,
                    'assigned_evaluator_id': evalId,
                    'instructions': instrCtrl.text.trim(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  _toast(existing == null ? 'Assessment created!' : 'Assessment updated!');
                  await ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab();
                } catch (e) {
                  _toast(e.toString(), isError: true);
                }
              },
              child: const Text('Save Assessment'),
            ),
          ],
        );
        },
      ),
    );
  }

  Future<void> _openAssignEvaluatorDialog(RaAssessment ass) async {
    final evaluators = ref.read(resultsAssessmentProvider).filterOptions.evaluators;
    String? selId = ass.assignedEvaluatorId ?? (evaluators.isNotEmpty ? evaluators.first.code : null);
    final notesCtrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: Text('Assign Evaluator — ${ass.title}'),
          content: SizedBox(
            width: math.min(400, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppSearchableDropdown<String>(
                    label: 'Select Evaluator',
                    value: selId,
                    items: evaluators.map((e) => e.code).toList(),
                    itemLabel: (id) => evaluators.firstWhere((e) => e.code == id, orElse: () => RaLookupOption(code: id, label: id)).label,
                    onChanged: (v) => setD(() => selId = v),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: notesCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Assignment Notes / Deadline Note', border: OutlineInputBorder())),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: selId == null
                  ? null
                  : () async {
                      try {
                        await RaApiService.instance.assignEvaluator(ass.id, selId!, notes: notesCtrl.text.trim());
                        if (ctx.mounted) Navigator.pop(ctx);
                        _toast('Evaluator assigned & notified.');
                        await ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab();
                      } catch (e) {
                        _toast(e.toString(), isError: true);
                      }
                    },
              child: const Text('Assign'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(resultsAssessmentProvider);
    final t = RaThemeColors.of(context);
    final kpis = st.evaluationKpis;
    final selectedAss = st.assessments.where((a) => a.id == st.selectedAssessmentId).firstOrNull;
    final marksSummary = st.marksPayload['summary'] is Map ? Map<String, dynamic>.from(st.marksPayload['summary'] as Map) : const <String, dynamic>{};
    final gradeDist = (st.marksPayload['grade_distribution'] as List? ?? []).whereType<Map>().map((e) => {'label': e['grade'], 'count': e['count']}).toList();
    final recentActivity = (st.marksPayload['recent_activity'] as List? ?? []).whereType<Map>().toList();

    _syncControllers(st.studentMarks);

    final isWide = MediaQuery.of(context).size.width >= 1060;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. Evaluation KPI Strip
        RaKpiStrip(items: [
          RaKpiItem(label: 'Total Assessments', value: '${kpis['total_assessments'] ?? 0}', icon: Icons.assignment_rounded, color: RaPalette.primary),
          RaKpiItem(label: 'Pending Evaluation', value: '${kpis['pending_evaluation'] ?? 0}', icon: Icons.pending_actions_rounded, color: RaPalette.amber),
          RaKpiItem(label: 'Completed', value: '${kpis['completed_evaluations'] ?? 0}', icon: Icons.check_circle_outline_rounded, color: RaPalette.emerald),
          RaKpiItem(label: 'Pending Verification', value: '${kpis['pending_verification'] ?? 0}', icon: Icons.verified_outlined, color: RaPalette.purple),
          RaKpiItem(label: 'Pending Mark Entries', value: '${kpis['pending_mark_entries'] ?? 0}', icon: Icons.edit_note_rounded, color: RaPalette.indigo),
          RaKpiItem(label: 'Overdue', value: '${kpis['overdue_evaluations'] ?? 0}', icon: Icons.warning_amber_rounded, color: RaPalette.rose),
        ]),
        const SizedBox(height: 14),

        // 2. Assessment Registry (Synced from Exams & Work Assignments + Direct)
        if (!_isFullScreen)
          RaSectionCard(
            title: 'Assessment Registry (${st.assessmentsTotal}) — Exams & Work Assignments Integrated',
            icon: Icons.table_view_rounded,
            trailing: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    await RaApiService.instance.syncErpSources(institutionId: st.institutionId);
                    await ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab();
                    _toast('Synced latest Exams & Work Assignments.');
                  },
                  icon: const Icon(Icons.sync_rounded, size: 16),
                  label: const Text('Sync Exams & Work'),
                ),
                ElevatedButton.icon(
                  onPressed: () => _openUpsertAssessmentDialog(),
                  icon: const Icon(Icons.add_rounded, size: 17, color: Colors.white),
                  label: const Text('Create Assessment', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                  style: ElevatedButton.styleFrom(backgroundColor: RaPalette.primary),
                ),
              ],
            ),
            child: Column(
              children: [
                RaBulkActionBar(
                  selectedCount: _selectedAssessmentIds.length,
                  onClear: () => setState(() => _selectedAssessmentIds.clear()),
                  actions: [
                    ElevatedButton.icon(
                      onPressed: _isSavingMarks ? null : () => _runBulkAssessmentAction('SUBMIT', st.assessments),
                      icon: const Icon(Icons.send_rounded, size: 15, color: Colors.white),
                      label: const Text('Submit Selected for Moderation', style: TextStyle(color: Colors.white, fontSize: 12)),
                      style: ElevatedButton.styleFrom(backgroundColor: RaPalette.emerald),
                    ),
                    OutlinedButton.icon(
                      onPressed: _isSavingMarks ? null : () => _runBulkAssessmentAction('LOCK', st.assessments),
                      icon: const Icon(Icons.lock_rounded, size: 15, color: RaPalette.amber),
                      label: const Text('Lock Marks', style: TextStyle(fontSize: 12)),
                    ),
                    OutlinedButton.icon(
                      onPressed: _isSavingMarks ? null : () => _runBulkAssessmentAction('UNLOCK', st.assessments),
                      icon: const Icon(Icons.lock_open_rounded, size: 15),
                      label: const Text('Unlock Marks', style: TextStyle(fontSize: 12)),
                    ),
                    OutlinedButton.icon(
                      onPressed: _isSavingMarks ? null : () => _runBulkAssessmentAction('ARCHIVE', st.assessments),
                      icon: const Icon(Icons.archive_outlined, size: 15, color: RaPalette.rose),
                      label: const Text('Archive Selected', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
                RaStyledTable(
                  isEmpty: st.assessments.isEmpty,
                  emptyMessage: 'No assessments or work assignments match the selected Class, Section, or Subject.',
                  child: ResizableDataTable(
                    showCheckboxColumn: false,
                    headingRowHeight: 40,
                    dataRowMinHeight: 46,
                    dataRowMaxHeight: 54,
                    sortColumnIndex: raSortColumnIndex(
                      const [null, 'assessment_code', 'assessment_source', 'title', 'class_name', 'max_marks', 'evaluator', 'progress', 'evaluation_status', null],
                      st.assessmentsSortBy,
                    ),
                    sortAscending: st.assessmentsSortOrder == 'asc',
                    columns: [
                      DataColumn(
                        label: Checkbox(
                          value: st.assessments.isNotEmpty && st.assessments.every((a) => _selectedAssessmentIds.contains(a.id)),
                          onChanged: (v) {
                            setState(() {
                              if (v == true) {
                                _selectedAssessmentIds.addAll(st.assessments.map((a) => a.id));
                              } else {
                                _selectedAssessmentIds.removeAll(st.assessments.map((a) => a.id));
                              }
                            });
                          },
                        ),
                      ),
                      DataColumn(
                        label: const Text('Code'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab(sortBy: 'assessment_code', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Source'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab(sortBy: 'assessment_source', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Assessment Title'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab(sortBy: 'title', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Class / Subject'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab(sortBy: 'class_name', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Max / Wt%'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab(sortBy: 'max_marks', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Evaluator'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab(sortBy: 'evaluator', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Progress'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab(sortBy: 'progress', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Status'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab(sortBy: 'evaluation_status', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      const DataColumn(label: Text('Actions')),
                    ],
                    rows: st.assessments.map((a) {
                      final isSel = a.id == st.selectedAssessmentId;
                      final isChecked = _selectedAssessmentIds.contains(a.id);
                      return DataRow(
                        selected: isSel || isChecked,
                        color: WidgetStateProperty.resolveWith((states) => isSel ? RaPalette.primary.withValues(alpha: 0.08) : null),
                        onSelectChanged: (_) async {
                          await ref.read(resultsAssessmentProvider.notifier).selectAssessmentForMarking(a.id);
                          _resetControllers(ref.read(resultsAssessmentProvider).studentMarks);
                        },
                        cells: [
                          DataCell(
                            Checkbox(
                              value: isChecked,
                              onChanged: (v) => setState(() => v == true ? _selectedAssessmentIds.add(a.id) : _selectedAssessmentIds.remove(a.id)),
                            ),
                          ),
                          DataCell(Text(a.assessmentCode, style: RaFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w600, color: t.textSecondary))),
                          DataCell(RaStatusChip(a.assessmentSource)),
                          DataCell(
                            SizedBox(
                              width: 190,
                              child: Text(a.title, overflow: TextOverflow.ellipsis, style: RaFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700, color: t.textPrimary)),
                            ),
                          ),
                          DataCell(Text('${a.className} • ${a.subjectName}', style: RaFonts.inter(fontSize: 12, color: t.textSecondary))),
                          DataCell(Text('${_fmtNum(a.maxMarks)} • ${_fmtNum(a.weightagePct)}%', style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w600))),
                          DataCell(Text(a.assignedEvaluatorName, style: RaFonts.inter(fontSize: 12, color: t.textSecondary))),
                          DataCell(Text('${a.evaluatedStudents}/${a.totalStudents}', style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: RaPalette.primary))),
                          DataCell(RaStatusChip(a.evaluationStatus)),
                          DataCell(
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TextButton.icon(
                                  onPressed: () async {
                                    await ref.read(resultsAssessmentProvider.notifier).selectAssessmentForMarking(a.id);
                                    _resetControllers(ref.read(resultsAssessmentProvider).studentMarks);
                                  },
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  icon: const Icon(Icons.edit_note_rounded, size: 16),
                                  label: const Text('Marks'),
                                ),
                                PopupMenuButton<String>(
                                  padding: EdgeInsets.zero,
                                  iconSize: 18,
                                  constraints: const BoxConstraints(minWidth: 168, maxWidth: 280),
                  style: IconButton.styleFrom(minimumSize: const Size(28, 28), fixedSize: const Size(28, 28), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                                  onSelected: (act) async {
                                    if (act == 'edit') {
                                      await _openUpsertAssessmentDialog(existing: a);
                                    } else if (act == 'assign') {
                                      await _openAssignEvaluatorDialog(a);
                                    } else if (act == 'dup') {
                                      await RaApiService.instance.duplicateAssessment(a.id);
                                      _toast('Assessment duplicated.');
                                      await ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab();
                                    } else if (act == 'lock') {
                                      await RaApiService.instance.upsertAssessment({
                                        'id': a.id,
                                        'title': a.title,
                                        'is_locked': !a.isLocked,
                                      });
                                      _toast(a.isLocked ? 'Unlocked marks' : 'Locked marks');
                                      await ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab();
                                    } else if (act == 'archive') {
                                      await RaApiService.instance.deleteAssessment(a.id);
                                      _toast('Assessment archived');
                                      await ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab();
                                    }
                                  },
                                  itemBuilder: (_) => [
                                    const PopupMenuItem(value: 'edit', child: Text('Edit Details')),
                                    const PopupMenuItem(value: 'assign', child: Text('Assign Evaluator')),
                                    const PopupMenuItem(value: 'dup', child: Text('Duplicate')),
                                    PopupMenuItem(value: 'lock', child: Text(a.isLocked ? 'Unlock Marks' : 'Lock Marks')),
                                    const PopupMenuItem(value: 'archive', child: Text('Archive Assessment')),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 10),
                RaPaginationBar(
                  page: st.assessmentsPage,
                  pageSize: st.assessmentsPageSize,
                  totalCount: st.assessmentsTotal,
                  onPageChanged: (p) => ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab(page: p),
                  onPageSizeChanged: (ps) => ref.read(resultsAssessmentProvider.notifier).loadEvaluationTab(page: 1, pageSize: ps),
                ),
              ],
            ),
          ),

        const SizedBox(height: 14),

        // 3. Main Split Workspace: Student Mark Entry + Right Analytics & Quick Actions
        if (selectedAss != null)
          () {
            final evaluateCard = RaSectionCard(
              title: 'Evaluate Students — ${selectedAss.title} (${selectedAss.subjectName})',
              icon: Icons.edit_square,
              trailing: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (_dirtyMarks) const RaStatusChip('UNSAVED DRAFT'),
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _isFullScreen = !_isFullScreen),
                    icon: Icon(_isFullScreen ? Icons.fullscreen_exit : Icons.fullscreen, size: 16),
                    label: Text(_isFullScreen ? 'Exit Full Screen' : 'Full Screen'),
                  ),
                  ElevatedButton.icon(
                    onPressed: _isSavingMarks || selectedAss.isLocked ? null : () => _saveCurrentMarks(submit: false),
                    icon: const Icon(Icons.save_rounded, size: 16, color: Colors.white),
                    label: const Text('Save Draft', style: TextStyle(color: Colors.white)),
                    style: ElevatedButton.styleFrom(backgroundColor: RaPalette.primary),
                  ),
                  ElevatedButton.icon(
                    onPressed: _isSavingMarks || selectedAss.isLocked ? null : () => _saveCurrentMarks(submit: true),
                    icon: const Icon(Icons.verified_rounded, size: 16, color: Colors.white),
                    label: const Text('Submit for Moderation', style: TextStyle(color: Colors.white)),
                    style: ElevatedButton.styleFrom(backgroundColor: RaPalette.emerald),
                  ),
                ],
              ),
              child: Column(
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      _MiniMetric(label: 'Students', value: '${marksSummary['total_students'] ?? 0}', color: RaPalette.primary),
                      _MiniMetric(label: 'Evaluated', value: '${marksSummary['evaluated'] ?? 0}', color: RaPalette.emerald),
                      _MiniMetric(label: 'Pending', value: '${marksSummary['pending'] ?? 0}', color: RaPalette.amber),
                      _MiniMetric(label: 'Avg Marks', value: '${marksSummary['avg_marks'] ?? 0} / ${_fmtNum(selectedAss.maxMarks)}', color: RaPalette.indigo),
                      _MiniMetric(label: 'Pass Rate', value: '${marksSummary['pass_rate'] ?? 0}%', color: RaPalette.emerald),
                      _MiniMetric(label: 'High / Low', value: '${marksSummary['highest'] ?? 0} / ${marksSummary['lowest'] ?? 0}', color: RaPalette.cyan),
                    ],
                  ),
                  const SizedBox(height: 12),
                  RaStyledTable(
                    isEmpty: st.studentMarks.isEmpty,
                    emptyMessage: 'No enrolled students found for this class/section.',
                    child: ResizableDataTable(
                      headingRowHeight: 42,
                      dataRowMinHeight: 50,
                      dataRowMaxHeight: 58,
                      sortColumnIndex: raSortColumnIndex(
                        const ['admission_number', 'student_name', 'roll_number', 'attendance_status', 'obtained_marks', 'grace_marks', 'percentage', 'grade', 'evaluation_status', 'remarks', null],
                        st.marksSortBy,
                      ),
                      sortAscending: st.marksSortOrder == 'asc',
                      columns: [
                        DataColumn(
                          label: const Text('Adm No.'),
                          onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadMarksRoster(selectedAss.id, sortBy: 'admission_number', sortOrder: asc ? 'asc' : 'desc'),
                        ),
                        DataColumn(
                          label: const Text('Student Name'),
                          onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadMarksRoster(selectedAss.id, sortBy: 'student_name', sortOrder: asc ? 'asc' : 'desc'),
                        ),
                        DataColumn(
                          label: const Text('Roll'),
                          onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadMarksRoster(selectedAss.id, sortBy: 'roll_number', sortOrder: asc ? 'asc' : 'desc'),
                        ),
                        DataColumn(
                          label: const Text('Att. Status'),
                          onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadMarksRoster(selectedAss.id, sortBy: 'attendance_status', sortOrder: asc ? 'asc' : 'desc'),
                        ),
                        DataColumn(
                          label: const Text('Marks Obtained'),
                          onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadMarksRoster(selectedAss.id, sortBy: 'obtained_marks', sortOrder: asc ? 'asc' : 'desc'),
                        ),
                        DataColumn(
                          label: const Text('Grace'),
                          onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadMarksRoster(selectedAss.id, sortBy: 'grace_marks', sortOrder: asc ? 'asc' : 'desc'),
                        ),
                        DataColumn(
                          label: const Text('Max / %'),
                          onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadMarksRoster(selectedAss.id, sortBy: 'percentage', sortOrder: asc ? 'asc' : 'desc'),
                        ),
                        DataColumn(
                          label: const Text('Grade'),
                          onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadMarksRoster(selectedAss.id, sortBy: 'grade', sortOrder: asc ? 'asc' : 'desc'),
                        ),
                        DataColumn(
                          label: const Text('Eval Status'),
                          onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadMarksRoster(selectedAss.id, sortBy: 'evaluation_status', sortOrder: asc ? 'asc' : 'desc'),
                        ),
                        DataColumn(
                          label: const Text('Remarks'),
                          onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadMarksRoster(selectedAss.id, sortBy: 'remarks', sortOrder: asc ? 'asc' : 'desc'),
                        ),
                        const DataColumn(label: Text('Script')),
                      ],
                      rows: st.studentMarks.map((r) {
                        final att = _attOverrides[r.studentId] ?? r.attendanceStatus;
                        final locked = r.isLocked || selectedAss.isLocked;
                        return DataRow(
                          cells: [
                            DataCell(Text(r.admissionNumber, style: RaFonts.inter(fontSize: 11.5, color: t.textSecondary))),
                            DataCell(
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  CircleAvatar(
                                    radius: 13,
                                    backgroundColor: RaPalette.primary.withValues(alpha: 0.14),
                                    child: Text(r.studentName.isNotEmpty ? r.studentName[0] : 'S', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(r.studentName, style: RaFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600, color: t.textPrimary)),
                                ],
                              ),
                            ),
                            DataCell(Text(r.rollNumber, style: RaFonts.inter(fontSize: 12))),
                            DataCell(
                              SizedBox(
                                width: 115,
                                child: AppSearchableDropdown<String>(
                                  compact: true,
                                  value: att,
                                  items: SystemLookupService.instance.cachedCodes('EVALUATION_STATUS', platformMode: false, fallback: const ['PRESENT', 'ABSENT', 'EXEMPTED', 'MEDICAL_LEAVE', 'MALPRACTICE']),
                                  itemLabel: (v) => v,
                                  onChanged: locked
                                      ? null
                                      : (v) {
                                          if (v != null) {
                                            setState(() {
                                              _attOverrides[r.studentId] = v;
                                              if (v != 'PRESENT') _marksCtrls[r.studentId]?.text = '';
                                              _dirtyMarks = true;
                                            });
                                          }
                                        },
                                ),
                              ),
                            ),
                            DataCell(
                              SizedBox(
                                width: 78,
                                height: 36,
                                child: TextField(
                                  controller: _marksCtrls[r.studentId],
                                  enabled: !locked && att == 'PRESENT',
                                  keyboardType: TextInputType.number,
                                  onChanged: (_) => setState(() => _dirtyMarks = true),
                                  decoration: InputDecoration(
                                    hintText: att == 'PRESENT' ? '—' : att,
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                ),
                              ),
                            ),
                            DataCell(
                              SizedBox(
                                width: 58,
                                height: 36,
                                child: TextField(
                                  controller: _graceCtrls[r.studentId],
                                  enabled: !locked && att == 'PRESENT',
                                  keyboardType: TextInputType.number,
                                  onChanged: (_) => setState(() => _dirtyMarks = true),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                ),
                              ),
                            ),
                            DataCell(Text('${_fmtNum(r.maxMarks)} • ${r.percentage != null ? '${r.percentage}%' : '—'}', style: RaFonts.inter(fontSize: 12))),
                            DataCell(RaStatusChip(r.grade)),
                            DataCell(RaStatusChip(r.evaluationStatus)),
                            DataCell(
                              SizedBox(
                                width: 125,
                                height: 36,
                                child: TextField(
                                  controller: _remarkCtrls[r.studentId],
                                  enabled: !locked,
                                  onChanged: (_) => setState(() => _dirtyMarks = true),
                                  decoration: InputDecoration(
                                    hintText: 'Remark...',
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                ),
                              ),
                            ),
                            DataCell(
                              IconButton(
                                tooltip: r.evidenceUrl.isNotEmpty ? 'Uploaded: ${r.evidenceUrl}' : 'Upload Answer Script',
                                icon: Icon(
                                  r.evidenceUrl.isNotEmpty ? Icons.task_rounded : Icons.upload_file_rounded,
                                  color: r.evidenceUrl.isNotEmpty ? RaPalette.emerald : RaPalette.primary,
                                  size: 18,
                                ),
                                onPressed: () => _uploadStudentEvidence(selectedAss.id, r),
                              ),
                            ),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  RaPaginationBar(
                    page: st.marksPage,
                    pageSize: st.marksPageSize,
                    totalCount: st.marksTotal,
                    onPageChanged: (p) => ref.read(resultsAssessmentProvider.notifier).loadMarksRoster(selectedAss.id, page: p),
                    onPageSizeChanged: (ps) => ref.read(resultsAssessmentProvider.notifier).loadMarksRoster(selectedAss.id, page: 1, pageSize: ps),
                  ),
                ],
              ),
            );
            if (_isFullScreen) return evaluateCard;
            return RaResponsiveSplit(
              isWide: isWide,
              leftFlex: 7,
              rightFlex: 3,
              left: evaluateCard,
              right: Column(
                children: [
                  RaDonutCard(
                    title: 'Class Performance — ${selectedAss.subjectName}',
                    centerTop: '${marksSummary['avg_percentage'] ?? 0}%',
                    centerBottom: 'Class Avg',
                    slices: gradeDist,
                  ),
                  const SizedBox(height: 12),
                  RaSectionCard(
                    title: 'Quick Actions',
                    icon: Icons.bolt_rounded,
                    iconColor: RaPalette.purple,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _ActionTile(icon: Icons.upload_rounded, label: 'Bulk Import CSV/XLSX', onTap: () => _handleBulkImport(selectedAss.id)),
                        _ActionTile(icon: Icons.download_rounded, label: 'Export Marks Excel', onTap: () => _handleExportMarks(selectedAss.id)),
                        _ActionTile(icon: Icons.person_add_rounded, label: 'Assign Evaluator', onTap: () => _openAssignEvaluatorDialog(selectedAss)),
                        _ActionTile(icon: Icons.rule_rounded, label: 'Marking Scheme', onTap: () {
                          ref.read(resultsAssessmentProvider.notifier).setTab(7);
                          ref.read(resultsAssessmentProvider.notifier).setSettingsSubTab(2);
                        }),
                        _ActionTile(icon: Icons.send_rounded, label: 'Go to Publish', onTap: () => ref.read(resultsAssessmentProvider.notifier).setTab(4)),
                        _ActionTile(icon: Icons.calculate_rounded, label: 'Recalculate Results', onTap: () async {
                          await RaApiService.instance.calculateResults(academicYear: st.academicYear, termCode: st.termCode);
                          _toast('Calculated updated results.');
                        }),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  RaSectionCard(
                    title: 'Recent Evaluation Activity',
                    icon: Icons.history_rounded,
                    child: recentActivity.isEmpty
                        ? Text('No recent mark edits recorded yet.', style: RaFonts.inter(fontSize: 12, color: t.textMuted))
                        : Column(
                            children: recentActivity.map((act) {
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Icon(Icons.check_circle_rounded, size: 15, color: RaPalette.emerald),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        '${act['student_name'] ?? 'Student'}: ${act['old_marks'] ?? '-'} → ${act['new_marks'] ?? '-'} (${act['changed_by']})',
                                        style: RaFonts.inter(fontSize: 11.5, color: t.textSecondary),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                  ),
                ],
              ),
            );
          }(),
      ],
    );
  }
}

class _MiniMetric extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  const _MiniMetric({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    final t = RaThemeColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [color.withValues(alpha: 0.14), color.withValues(alpha: 0.05)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.30)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 28,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(width: 9),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(value, style: RaFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: t.textPrimary, height: 1.1)),
              Text(label, style: RaFonts.inter(fontSize: 10.5, fontWeight: FontWeight.w600, color: t.textSecondary)),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _ActionTile({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = RaThemeColors.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        width: 135,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: t.inputFill,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: t.border),
        ),
        child: Column(
          children: [
            Icon(icon, size: 18, color: RaPalette.primary),
            const SizedBox(height: 5),
            Text(label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: RaFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: t.textPrimary)),
          ],
        ),
      ),
    );
  }
}
