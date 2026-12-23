import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/ra_models.dart';
import '../providers/ra_provider.dart';
import '../services/ra_api_service.dart';
import '../widgets/ra_shared_components.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
class RaResultsReportsTab extends ConsumerStatefulWidget {
  const RaResultsReportsTab({super.key});

  @override
  ConsumerState<RaResultsReportsTab> createState() => _RaResultsReportsTabState();
}

class _RaResultsReportsTabState extends ConsumerState<RaResultsReportsTab> {
  int _subMode = 0; // 0: All Results, 1: Published Only
  bool _isBusy = false;

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: isError ? RaPalette.rose : RaPalette.emerald),
    );
  }

  Future<void> _downloadPdf(String resultId, String fileLabel, {String? templateId}) async {
    setState(() => _isBusy = true);
    try {
      final q = (templateId != null && templateId.isNotEmpty) ? '?template_id=${Uri.encodeComponent(templateId)}' : '';
      final bytes = await RaApiService.instance.downloadBytes('/results/$resultId/report-card.pdf$q');
      await raSaveAndOpenBytes('report_card_${fileLabel.replaceAll(' ', '_')}.pdf', bytes);
      _toast('Generated PDF Report Card.');
    } catch (e) {
      _toast(e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _exportResultsXlsx() async {
    final st = ref.read(resultsAssessmentProvider);
    try {
      final cls = st.className == 'All Classes' ? '' : '&class_name=${Uri.encodeComponent(st.className)}';
      final bytes = await RaApiService.instance.downloadBytes('/results-export/xlsx?academic_year=${st.academicYear}&term_code=${st.termCode}$cls');
      await raSaveAndOpenBytes('results_${st.academicYear}_${st.termCode}.xlsx', bytes);
      _toast('Exported consolidated Results workbook (.xlsx).');
    } catch (e) {
      _toast(e.toString(), isError: true);
    }
  }

  String _fmtDate(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _openConfigureCalculateDialog(ResultsAssessmentState st) async {
    try {
      DateTime? dateFrom;
      DateTime? dateTo;
      final resFuture = RaApiService.instance.getEligibleAssessmentsForResults(
        institutionId: st.institutionId,
        academicYear: st.academicYear,
        termCode: st.termCode,
        className: st.className == 'All Classes' ? null : st.className,
        sectionName: st.sectionName == 'All' ? null : st.sectionName,
      );
      final tplFuture = st.reportTemplates.isNotEmpty
          ? Future.value({'items': st.reportTemplates})
          : RaApiService.instance.listReportTemplates();
      final resultsPair = await Future.wait([resFuture, tplFuture]);
      if (!mounted) return;

      var eligible = (resultsPair[0]['items'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final templates = (resultsPair[1]['items'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((t) => '${t['status'] ?? 'Active'}' == 'Active')
          .toList();

      final selectedIds = eligible
          .where((e) => e['is_weightage_included'] != false)
          .map((e) => e['id'].toString())
          .toSet();
      bool createRevision = true;
      bool isFetchingRange = false;
      String? selectedTplId = (templates.where((t) => t['is_default'] == true).firstOrNull ?? templates.firstOrNull)?['id']?.toString();
      final selectedTplInit = templates.where((t) => '${t['id']}' == selectedTplId).firstOrNull;
      final tplOpts = selectedTplInit?['content_options'] is Map
          ? Map<String, dynamic>.from(selectedTplInit!['content_options'] as Map)
          : <String, dynamic>{};

      bool showGraph = tplOpts['performance_graph'] == true;
      bool showCoScholastic = tplOpts['co_scholastic'] == true;
      bool showAttendance = tplOpts['include_attendance'] != false;
      bool showRank = tplOpts['class_rank'] != false;

      final resultTitleCtrl = TextEditingController(text: 'Annual / Final Examination Marksheet');
      final customRemarksCtrl = TextEditingController();
      final reasonCtrl = TextEditingController(text: 'Weighted result calculation (${st.academicYear})');

      Future<void> reloadForDateRange(StateSetter setDlg) async {
        setDlg(() => isFetchingRange = true);
        try {
          final fetched = await RaApiService.instance.getEligibleAssessmentsForResults(
            institutionId: st.institutionId,
            academicYear: st.academicYear,
            termCode: st.termCode,
            className: st.className == 'All Classes' ? null : st.className,
            sectionName: st.sectionName == 'All' ? null : st.sectionName,
            dateFrom: dateFrom != null ? _fmtDate(dateFrom!) : null,
            dateTo: dateTo != null ? _fmtDate(dateTo!) : null,
          );
          final list = (fetched['items'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          setDlg(() {
            eligible = list;
            selectedIds
              ..clear()
              ..addAll(eligible.where((e) => e['is_weightage_included'] != false).map((e) => e['id'].toString()));
          });
        } finally {
          setDlg(() => isFetchingRange = false);
        }
      }

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) {
          final t = RaThemeColors.of(ctx);
          return StatefulBuilder(
            builder: (ctx, setDlg) => Dialog(
              backgroundColor: t.surface,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: t.border)),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 880, maxHeight: MediaQuery.of(ctx).size.height * 0.90),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Configure & Calculate Results (${st.academicYear})',
                                  style: RaFonts.poppins(fontSize: 16.5, fontWeight: FontWeight.w700, color: t.textPrimary),
                                ),
                                Text(
                                  'Filter assessments by date range for Term 1 / Term 2 / Final / Semester results, customize marksheet card & choose a Report Template.',
                                  style: RaFonts.inter(fontSize: 12, color: t.textMuted),
                                ),
                              ],
                            ),
                          ),
                          IconButton(onPressed: () => Navigator.pop(ctx, false), icon: const Icon(Icons.close_rounded)),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // Period / Date-Time Range Selector
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: t.softSurface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: t.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.date_range_rounded, size: 16, color: RaPalette.indigo),
                                    const SizedBox(width: 6),
                                    Text('Assessment Date Period:', style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: t.textPrimary)),
                                  ],
                                ),
                                OutlinedButton.icon(
                                  onPressed: () async {
                                    final picked = await showDatePicker(
                                      context: ctx,
                                      initialDate: dateFrom ?? DateTime(DateTime.now().year, 4, 1),
                                      firstDate: DateTime(2020),
                                      lastDate: DateTime(2032),
                                    );
                                    if (picked != null) {
                                      dateFrom = picked;
                                      await reloadForDateRange(setDlg);
                                    }
                                  },
                                  icon: const Icon(Icons.calendar_today_rounded, size: 14),
                                  label: Text(dateFrom != null ? 'From: ${_fmtDate(dateFrom!)}' : 'From Date', style: const TextStyle(fontSize: 12)),
                                ),
                                OutlinedButton.icon(
                                  onPressed: () async {
                                    final picked = await showDatePicker(
                                      context: ctx,
                                      initialDate: dateTo ?? DateTime.now(),
                                      firstDate: DateTime(2020),
                                      lastDate: DateTime(2032),
                                    );
                                    if (picked != null) {
                                      dateTo = picked;
                                      await reloadForDateRange(setDlg);
                                    }
                                  },
                                  icon: const Icon(Icons.event_rounded, size: 14),
                                  label: Text(dateTo != null ? 'To: ${_fmtDate(dateTo!)}' : 'To Date', style: const TextStyle(fontSize: 12)),
                                ),
                                ActionChip(
                                  label: const Text('Term 1 Window (Apr-Sep)', style: TextStyle(fontSize: 11)),
                                  onPressed: () async {
                                    final yr = int.tryParse(st.academicYear.split('-').first) ?? DateTime.now().year;
                                    dateFrom = DateTime(yr, 4, 1);
                                    dateTo = DateTime(yr, 9, 30);
                                    resultTitleCtrl.text = 'Term I Assessment Report ($yr-${(yr + 1) % 100})';
                                    await reloadForDateRange(setDlg);
                                  },
                                ),
                                ActionChip(
                                  label: const Text('Term 2 Window (Oct-Mar)', style: TextStyle(fontSize: 11)),
                                  onPressed: () async {
                                    final yr = int.tryParse(st.academicYear.split('-').first) ?? DateTime.now().year;
                                    dateFrom = DateTime(yr, 10, 1);
                                    dateTo = DateTime(yr + 1, 3, 31);
                                    resultTitleCtrl.text = 'Term II Assessment Report ($yr-${(yr + 1) % 100})';
                                    await reloadForDateRange(setDlg);
                                  },
                                ),
                                if (dateFrom != null || dateTo != null)
                                  TextButton(
                                    onPressed: () async {
                                      dateFrom = null;
                                      dateTo = null;
                                      resultTitleCtrl.text = 'Annual / Final Examination Marksheet';
                                      await reloadForDateRange(setDlg);
                                    },
                                    child: const Text('Clear Dates'),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                ActionChip(
                                  label: Text('Select All (${eligible.length})'),
                                  onPressed: () => setDlg(() => selectedIds..clear()..addAll(eligible.map((e) => e['id'].toString()))),
                                ),
                                ActionChip(
                                  label: const Text('Exams Only'),
                                  onPressed: () => setDlg(() => selectedIds
                                    ..clear()
                                    ..addAll(eligible.where((e) => '${e['assessment_source']}' == 'EXAM').map((e) => e['id'].toString()))),
                                ),
                                ActionChip(
                                  label: const Text('Include Homework / Assignments'),
                                  onPressed: () => setDlg(() {
                                    selectedIds.addAll(eligible.where((e) => '${e['assessment_source']}' == 'WORK_ASSIGNMENT').map((e) => e['id'].toString()));
                                  }),
                                ),
                                ActionChip(
                                  label: const Text('Clear Selection'),
                                  onPressed: () => setDlg(() => selectedIds.clear()),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Assessments checklist
                      Expanded(
                        flex: 5,
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: t.border),
                          ),
                          child: isFetchingRange
                              ? const Center(child: CircularProgressIndicator())
                              : eligible.isEmpty
                                  ? Center(
                                      child: Padding(
                                        padding: const EdgeInsets.all(20),
                                        child: Text(
                                          'No assessments found in the selected date period. Clear or widen the date range.',
                                          style: RaFonts.inter(color: t.textMuted),
                                        ),
                                      ),
                                    )
                                  : ListView.separated(
                                      itemCount: eligible.length,
                                      separatorBuilder: (_, __) => Divider(height: 1, color: t.border),
                                      itemBuilder: (_, idx) {
                                        final item = eligible[idx];
                                        final id = item['id'].toString();
                                        final isChecked = selectedIds.contains(id);
                                        final isWork = '${item['assessment_source']}' == 'WORK_ASSIGNMENT';
                                        final dStr = '${item['assessment_date'] ?? ''}'.split('T').first;
                                        return CheckboxListTile(
                                          dense: true,
                                          value: isChecked,
                                          onChanged: (v) => setDlg(() {
                                            if (v == true) {
                                              selectedIds.add(id);
                                            } else {
                                              selectedIds.remove(id);
                                            }
                                          }),
                                          title: Wrap(
                                            spacing: 8,
                                            crossAxisAlignment: WrapCrossAlignment.center,
                                            children: [
                                              RaStatusChip(isWork ? 'WORK' : 'EXAM'),
                                              Text('${item['title'] ?? ''}', style: RaFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600, color: t.textPrimary)),
                                              if (dStr.isNotEmpty)
                                                Text('• $dStr', style: RaFonts.inter(fontSize: 11, color: RaPalette.indigo)),
                                            ],
                                          ),
                                          subtitle: Text(
                                            '${item['class_name']} (${item['section_name']}) • ${item['subject_name']} • ${item['type_label']} (${item['weightage_pct']}% wt) • Max ${item['max_marks']} • ${item['evaluated_students'] ?? 0}/${item['target_students'] ?? 0} evaluated',
                                            style: RaFonts.inter(fontSize: 11, color: t.textMuted),
                                          ),
                                        );
                                      },
                                    ),
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Result Card Configuration & Template Selector
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: t.softSurface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: t.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Result Card Appearance, Template & Visibility', style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: t.textPrimary)),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: resultTitleCtrl,
                                    style: RaFonts.inter(fontSize: 12.5, color: t.textPrimary),
                                    decoration: const InputDecoration(
                                      isDense: true,
                                      labelText: 'Result Card Heading / Period Title',
                                      hintText: 'e.g. Term I Report Card / Semester IV Transcript',
                                      border: OutlineInputBorder(),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                if (templates.isNotEmpty)
                                  Expanded(
                                    child: DropdownButtonFormField<String>(
                                      initialValue: templates.any((x) => '${x['id']}' == selectedTplId) ? selectedTplId : null,
                                      isExpanded: true,
                                      decoration: const InputDecoration(
                                        isDense: true,
                                        labelText: 'Result Card Template',
                                        border: OutlineInputBorder(),
                                      ),
                                      items: templates.map((tpl) {
                                        return DropdownMenuItem<String>(
                                          value: tpl['id'].toString(),
                                          child: Text(
                                            '${tpl['template_name']} ${tpl['is_default'] == true ? '(Default)' : ''}',
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontSize: 12),
                                          ),
                                        );
                                      }).toList(),
                                      onChanged: (v) {
                                        final matched = templates.where((x) => '${x['id']}' == v).firstOrNull;
                                        final co = matched?['content_options'] is Map
                                            ? Map<String, dynamic>.from(matched!['content_options'] as Map)
                                            : <String, dynamic>{};
                                        setDlg(() {
                                          selectedTplId = v;
                                          showGraph = co['performance_graph'] == true;
                                          showCoScholastic = co['co_scholastic'] == true;
                                          showAttendance = co['include_attendance'] != false;
                                          showRank = co['class_rank'] != false;
                                        });
                                      },
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                FilterChip(label: const Text('Graphical Subject Analysis', style: TextStyle(fontSize: 11.5)), selected: showGraph, onSelected: (v) => setDlg(() => showGraph = v)),
                                FilterChip(label: const Text('Co-Scholastic & Discipline', style: TextStyle(fontSize: 11.5)), selected: showCoScholastic, onSelected: (v) => setDlg(() => showCoScholastic = v)),
                                FilterChip(label: const Text('Attendance Summary', style: TextStyle(fontSize: 11.5)), selected: showAttendance, onSelected: (v) => setDlg(() => showAttendance = v)),
                                FilterChip(label: const Text('Class / Section Rank', style: TextStyle(fontSize: 11.5)), selected: showRank, onSelected: (v) => setDlg(() => showRank = v)),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: customRemarksCtrl,
                                    style: RaFonts.inter(fontSize: 12, color: t.textPrimary),
                                    decoration: const InputDecoration(isDense: true, labelText: 'Optional Footer / Principal Advisory Note', border: OutlineInputBorder()),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextField(
                                    controller: reasonCtrl,
                                    style: RaFonts.inter(fontSize: 12, color: t.textPrimary),
                                    decoration: const InputDecoration(isDense: true, labelText: 'Audit / Revision Reason', border: OutlineInputBorder()),
                                  ),
                                ),
                              ],
                            ),
                            CheckboxListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              value: createRevision,
                              onChanged: (v) => setDlg(() => createRevision = v ?? true),
                              title: const Text('Update existing/published results cleanly & log new immutable revision version', style: TextStyle(fontSize: 12)),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '${selectedIds.length} of ${eligible.length} items selected${selectedIds.isEmpty ? ' (Empty clears excluded results)' : ''}',
                            style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: RaPalette.indigo),
                          ),
                          Row(
                            children: [
                              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                              const SizedBox(width: 8),
                              ElevatedButton.icon(
                                onPressed: () => Navigator.pop(ctx, true),
                                icon: const Icon(Icons.calculate_rounded, size: 16, color: Colors.white),
                                label: const Text('Calculate & Generate Results', style: TextStyle(color: Colors.white)),
                                style: ElevatedButton.styleFrom(backgroundColor: RaPalette.primary),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );

      if (confirmed != true || !mounted) {
        resultTitleCtrl.dispose();
        customRemarksCtrl.dispose();
        reasonCtrl.dispose();
        return;
      }

      setState(() => _isBusy = true);
      final includedArg = selectedIds.isEmpty ? const ['00000000-0000-0000-0000-000000000000'] : selectedIds.toList();
      final calcRes = await RaApiService.instance.calculateResults(
        academicYear: st.academicYear,
        termCode: 'ALL',
        className: st.className == 'All Classes' ? null : st.className,
        sectionName: st.sectionName == 'All' ? null : st.sectionName,
        createRevision: createRevision,
        revisionReason: reasonCtrl.text.trim().isEmpty ? 'Weighted result calculation' : reasonCtrl.text.trim(),
        includedAssessmentIds: includedArg,
        resultConfig: {
          'result_title': resultTitleCtrl.text.trim(),
          if (dateFrom != null) 'date_from': _fmtDate(dateFrom!),
          if (dateTo != null) 'date_to': _fmtDate(dateTo!),
          if (selectedTplId != null) 'template_id': selectedTplId,
          if (customRemarksCtrl.text.trim().isNotEmpty) 'custom_remarks': customRemarksCtrl.text.trim(),
          'show_graphical_analysis': showGraph,
          'show_co_scholastic': showCoScholastic,
          'show_attendance': showAttendance,
          'show_rank': showRank,
        },
      );
      resultTitleCtrl.dispose();
      customRemarksCtrl.dispose();
      reasonCtrl.dispose();
      _toast('Calculated weighted results for ${calcRes['recalculated_students'] ?? 0} student(s).');
      await ref.read(resultsAssessmentProvider.notifier).loadResultsTab(page: 1);
    } catch (e) {
      _toast(e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Color _hexColor(dynamic raw, Color fallback) {
    final s = '${raw ?? ''}'.trim().replaceFirst('#', '');
    if (s.length == 6) {
      final v = int.tryParse('FF$s', radix: 16);
      if (v != null) return Color(v);
    }
    return fallback;
  }

  Future<void> _inspectStudentResult(RaResultRecord rec) async {
    try {
      final resultsState = ref.read(resultsAssessmentProvider);
      final detailFuture = RaApiService.instance.getResultDetail(rec.id);
      final tplsFuture = resultsState.reportTemplates.isNotEmpty
          ? Future.value({'items': resultsState.reportTemplates})
          : RaApiService.instance.listReportTemplates();
      final pair = await Future.wait([detailFuture, tplsFuture]);
      if (!mounted) return;

      final detail = pair[0];
      final templates = (pair[1]['items'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((t) => '${t['status'] ?? 'Active'}' == 'Active')
          .toList();

      final versions = (detail['versions'] as List? ?? []).whereType<Map>().toList();
      final revals = (detail['revaluations'] as List? ?? []).whereType<Map>().toList();
      final institute = detail['institute'] is Map ? Map<String, dynamic>.from(detail['institute'] as Map) : const <String, dynamic>{};
      final attendance = detail['attendance'] is Map ? Map<String, dynamic>.from(detail['attendance'] as Map) : const <String, dynamic>{};
      final rawResMap = detail['result'] is Map ? Map<String, dynamic>.from(detail['result'] as Map) : const <String, dynamic>{};
      final calcSnap = rawResMap['calculation_config_snapshot'] is Map
          ? Map<String, dynamic>.from(rawResMap['calculation_config_snapshot'] as Map)
          : const <String, dynamic>{};
      final matrix = detail['marksheet_matrix'] is Map ? Map<String, dynamic>.from(detail['marksheet_matrix'] as Map) : const <String, dynamic>{};
      final cols = (matrix['columns'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((c) => (double.tryParse('${c['weightage_pct'] ?? 0}') ?? 0) > 0)
          .toList();
      final rows = (matrix['rows'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

      // Cumulative grace presence flag: strictly hide Grace column if student has 0 grace everywhere
      final totalGrace = double.tryParse('${matrix['total_grace_marks'] ?? 0}') ?? 0;
      final hasGrace = matrix['has_grace'] == true ||
          totalGrace > 0 ||
          rows.any((r) => (double.tryParse('${r['grace_marks'] ?? 0}') ?? 0) > 0);

      final serverActiveTpl = detail['active_template'] is Map
          ? Map<String, dynamic>.from(detail['active_template'] as Map)
          : <String, dynamic>{};
      String? activeTplId = serverActiveTpl['id']?.toString();
      if ((activeTplId == null || activeTplId.isEmpty) && templates.isNotEmpty) {
        activeTplId = (templates.where((x) => x['is_default'] == true).firstOrNull ?? templates.first)['id']?.toString();
      }

      await showDialog(
        context: context,
        builder: (ctx) {
          final t = RaThemeColors.of(ctx);
          final useMatrix = rows.isNotEmpty && cols.isNotEmpty;
          return StatefulBuilder(
            builder: (ctx, setModal) {
              final curTpl = templates.where((x) => '${x['id']}' == activeTplId).firstOrNull ?? serverActiveTpl;
              final branding = curTpl['branding_config'] is Map
                  ? Map<String, dynamic>.from(curTpl['branding_config'] as Map)
                  : const <String, dynamic>{};
              final cOpts = curTpl['content_options'] is Map
                  ? Map<String, dynamic>.from(curTpl['content_options'] as Map)
                  : const <String, dynamic>{};
              final styleKey = '${branding['style_key'] ?? curTpl['template_code'] ?? 'CBSE_CLASSIC_GRAPH'}'.toUpperCase();
              final isHigherEd = styleKey == 'UNIVERSITY_CBCS_TRANSCRIPT';
              final primaryCol = _hexColor(branding['primary_color'], RaPalette.primary);
              final accentCol = _hexColor(branding['accent_color'], RaPalette.indigo);
              final showCredits = cOpts['show_credits_sgpa'] == true || isHigherEd;
              final showGraph = calcSnap['show_graphical_analysis'] == true || cOpts['performance_graph'] == true;
              final showCoScholastic = (calcSnap['show_co_scholastic'] == true || cOpts['co_scholastic'] == true) && !isHigherEd;
              final showAttendance = calcSnap['show_attendance'] ?? (cOpts['include_attendance'] != false);
              final showRank = (calcSnap['show_rank'] ?? (cOpts['class_rank'] != false)) && !isHigherEd;

              final customTitle = '${matrix['result_title'] ?? calcSnap['result_title'] ?? ''}'.trim();
              final headingTitle = customTitle.isNotEmpty
                  ? customTitle
                  : (isHigherEd ? 'Official Semester Grade Transcript (CBCS)' : 'Financial Year Academic Marksheet');
              final dFrom = '${matrix['date_from'] ?? calcSnap['date_from'] ?? ''}'.trim();
              final dTo = '${matrix['date_to'] ?? calcSnap['date_to'] ?? ''}'.trim();
              final periodTag = (dFrom.isNotEmpty && dTo.isNotEmpty) ? ' • $dFrom to $dTo' : '';
              final attDays = int.tryParse('${attendance['total_days'] ?? 0}') ?? 0;
              final attPres = int.tryParse('${attendance['present_days'] ?? 0}') ?? 0;
              final attStr = attDays > 0 ? '$attPres/$attDays (${attendance['percentage'] ?? 0}%)' : '${attendance['percentage'] ?? '-'}%';

              return Dialog(
                backgroundColor: t.surface,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: primaryCol.withValues(alpha: 0.45), width: 1.4)),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 1120,
                    maxHeight: MediaQuery.of(ctx).size.height * 0.92,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Template-themed Header Strip
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              primaryCol.withValues(alpha: t.isDark ? 0.30 : 0.12),
                              accentCol.withValues(alpha: t.isDark ? 0.20 : 0.06),
                            ],
                          ),
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
                          border: Border(bottom: BorderSide(color: primaryCol.withValues(alpha: 0.3))),
                        ),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 10,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CircleAvatar(
                                  radius: 22,
                                  backgroundColor: primaryCol,
                                  child: Text(
                                    rec.studentName.isNotEmpty ? rec.studentName[0].toUpperCase() : 'S',
                                    style: RaFonts.poppins(fontSize: 18, fontWeight: FontWeight.w700, color: Colors.white),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${rec.studentName} — $headingTitle',
                                      style: RaFonts.poppins(fontSize: 16, fontWeight: FontWeight.w700, color: t.textPrimary),
                                    ),
                                    Text(
                                      '${institute['name'] ?? 'Institution'} • AY ${rec.academicYear}$periodTag • ${rec.className} - ${rec.sectionName} • Adm #${rec.admissionNumber}',
                                      style: RaFonts.inter(fontSize: 11.8, color: t.textSecondary),
                                    ),
                                    if ('${curTpl['template_name'] ?? ''}'.isNotEmpty)
                                      Text(
                                        'Template: ${curTpl['template_name']}${'${curTpl['recommended_for'] ?? ''}'.isNotEmpty ? ' (${curTpl['recommended_for']})' : ''}',
                                        style: RaFonts.inter(fontSize: 10.8, fontWeight: FontWeight.w600, color: accentCol),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (templates.isNotEmpty)
                                  SizedBox(
                                    width: 230,
                                    child: DropdownButtonFormField<String>(
                                      initialValue: templates.any((x) => '${x['id']}' == activeTplId) ? activeTplId : null,
                                      isExpanded: true,
                                      decoration: const InputDecoration(
                                        isDense: true,
                                        labelText: 'Preview Template',
                                        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                        border: OutlineInputBorder(),
                                      ),
                                      items: templates
                                          .map((tpl) => DropdownMenuItem<String>(
                                                value: tpl['id'].toString(),
                                                child: Text('${tpl['template_name']}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5)),
                                              ))
                                          .toList(),
                                      onChanged: (v) => setModal(() => activeTplId = v),
                                    ),
                                  ),
                                RaStatusChip(rec.resultStatus),
                                ElevatedButton.icon(
                                  onPressed: () => _downloadPdf(rec.id, rec.studentName, templateId: activeTplId),
                                  icon: const Icon(Icons.picture_as_pdf_rounded, size: 16, color: Colors.white),
                                  label: const Text('Download Marksheet PDF', style: TextStyle(color: Colors.white, fontSize: 12)),
                                  style: ElevatedButton.styleFrom(backgroundColor: primaryCol),
                                ),
                                IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close_rounded)),
                              ],
                            ),
                          ],
                        ),
                      ),

                      // Body
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Summary Metrics Row
                              Wrap(
                                spacing: 10,
                                runSpacing: 8,
                                children: [
                                  _summaryMetricChip(t, 'Overall Aggregate', '${rec.percentage.toStringAsFixed(1)}%', accentCol),
                                  _summaryMetricChip(t, 'Marks Total', '${rec.totalObtainedMarks.toStringAsFixed(1)} / ${rec.totalMaxMarks.toStringAsFixed(0)}', primaryCol),
                                  _summaryMetricChip(t, isHigherEd ? 'Grade & SGPA' : 'Grade & CGPA', '${rec.grade} (${rec.cgpa.toStringAsFixed(2)})', RaPalette.emerald),
                                  if (hasGrace)
                                    _summaryMetricChip(t, 'Cumulative Grace', '+${totalGrace.toStringAsFixed(totalGrace.truncateToDouble() == totalGrace ? 0 : 1)}', RaPalette.amber),
                                  if (showRank)
                                    _summaryMetricChip(t, 'Class / Section Rank', '#${rec.classRank ?? '-'} / #${rec.sectionRank ?? '-'}', RaPalette.purple),
                                  if (showAttendance == true)
                                    _summaryMetricChip(t, 'Attendance', attStr, RaPalette.indigo),
                                  _summaryMetricChip(t, 'Subjects', '${useMatrix ? rows.length : rec.subjectBreakdown.length}', RaPalette.amber),
                                  _summaryMetricChip(t, 'Version', 'v${rec.currentVersionNo} • ${rec.isPublished ? 'Published' : 'Draft'}', t.textSecondary),
                                ],
                              ),
                              const SizedBox(height: 16),

                              Text(
                                useMatrix
                                    ? (isHigherEd
                                        ? 'Course Credits & Weighted Assessment Transcript (AY ${rec.academicYear})'
                                        : 'Assigned Subjects × Weighted Assessment Matrix (FY ${rec.academicYear})')
                                    : 'Subject-Wise Performance Breakdown',
                                style: RaFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: t.textPrimary),
                              ),
                              const SizedBox(height: 8),

                              if (useMatrix)
                                Container(
                                  width: double.infinity,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: primaryCol.withValues(alpha: 0.35)),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: LayoutBuilder(
                                    builder: (_, box) => SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(minWidth: box.maxWidth),
                                        child: ResizableDataTable(
                                          headingRowColor: WidgetStatePropertyAll(primaryCol.withValues(alpha: t.isDark ? 0.25 : 0.10)),
                                          headingRowHeight: 50,
                                          dataRowMinHeight: 46,
                                          dataRowMaxHeight: 54,
                                          columnSpacing: 16,
                                          columns: [
                                            DataColumn(label: Text(isHigherEd ? 'Course / Subject' : 'Subject', style: const TextStyle(fontWeight: FontWeight.w700))),
                                            if (showCredits) const DataColumn(label: Text('Credits', style: TextStyle(fontWeight: FontWeight.w700))),
                                            ...cols.map((c) => DataColumn(
                                                  label: Column(
                                                    mainAxisAlignment: MainAxisAlignment.center,
                                                    crossAxisAlignment: CrossAxisAlignment.center,
                                                    children: [
                                                      Text('${c['label'] ?? c['type_code']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                                                      Text('Weightage: ${c['weightage_pct'] ?? 0}%', style: TextStyle(fontSize: 10, color: accentCol, fontWeight: FontWeight.w600)),
                                                    ],
                                                  ),
                                                )),
                                            if (hasGrace)
                                              const DataColumn(
                                                label: Column(
                                                  mainAxisAlignment: MainAxisAlignment.center,
                                                  children: [
                                                    Text('Grace', style: TextStyle(fontWeight: FontWeight.w700, color: RaPalette.amber)),
                                                    Text('Cumulative', style: TextStyle(fontSize: 9.5, color: RaPalette.amber)),
                                                  ],
                                                ),
                                              ),
                                            const DataColumn(label: Text('Final %', style: TextStyle(fontWeight: FontWeight.w700))),
                                            const DataColumn(label: Text('Grade', style: TextStyle(fontWeight: FontWeight.w700))),
                                            const DataColumn(label: Text('GP', style: TextStyle(fontWeight: FontWeight.w700))),
                                            const DataColumn(label: Text('Outcome', style: TextStyle(fontWeight: FontWeight.w700))),
                                          ],
                                          rows: [
                                            ...rows.map((r) {
                                              final cellsMap = r['cells'] is Map ? Map<String, dynamic>.from(r['cells'] as Map) : const <String, dynamic>{};
                                              final subPct = r['percentage'];
                                              final subGrace = double.tryParse('${r['grace_marks'] ?? 0}') ?? 0;
                                              final isAssigned = r['is_assigned'] != false;
                                              return DataRow(cells: [
                                                DataCell(Column(
                                                  mainAxisAlignment: MainAxisAlignment.center,
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Text('${r['subject_name'] ?? ''}', style: RaFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700, color: t.textPrimary)),
                                                    if ('${r['subject_code'] ?? ''}'.isNotEmpty || !isAssigned)
                                                      Text(
                                                        '${'${r['subject_code'] ?? ''}'.isNotEmpty ? '${r['subject_code']}' : ''}${isAssigned ? '' : ' • Evaluated Extra'}',
                                                        style: RaFonts.inter(fontSize: 10.5, color: t.textMuted),
                                                      ),
                                                  ],
                                                )),
                                                if (showCredits) DataCell(Center(child: Text('${r['credits'] ?? 4}', style: const TextStyle(fontWeight: FontWeight.w600)))),
                                                ...cols.map((c) {
                                                  final tcode = '${c['type_code']}';
                                                  final cd = cellsMap[tcode] is Map ? Map<String, dynamic>.from(cellsMap[tcode] as Map) : null;
                                                  if (cd == null || (double.tryParse('${cd['raw_max'] ?? 0}') ?? 0) <= 0) {
                                                    return DataCell(Center(child: Text('-', style: TextStyle(color: t.textMuted))));
                                                  }
                                                  final cellPct = cd['raw_percentage'] ?? cd['percentage'] ?? 0;
                                                  return DataCell(Center(
                                                    child: Column(
                                                      mainAxisAlignment: MainAxisAlignment.center,
                                                      children: [
                                                        Text(
                                                          '${cd['raw_obtained']} / ${cd['raw_max']}',
                                                          style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: t.textPrimary),
                                                        ),
                                                        Text(
                                                          '$cellPct%',
                                                          style: RaFonts.inter(fontSize: 10.5, color: accentCol),
                                                        ),
                                                      ],
                                                    ),
                                                  ));
                                                }),
                                                if (hasGrace)
                                                  DataCell(Center(
                                                    child: subGrace > 0
                                                        ? RaStatusChip('+${subGrace.toStringAsFixed(subGrace.truncateToDouble() == subGrace ? 0 : 1)}')
                                                        : Text('-', style: TextStyle(color: t.textMuted)),
                                                  )),
                                                DataCell(Center(
                                                  child: Text(
                                                    subPct != null ? '$subPct%' : 'Pending',
                                                    style: RaFonts.inter(
                                                      fontSize: 12.5,
                                                      fontWeight: FontWeight.w700,
                                                      color: subPct != null ? t.textPrimary : t.textMuted,
                                                    ),
                                                  ),
                                                )),
                                                DataCell(Text(
                                                  '${r['grade'] ?? '-'}'.contains('â') ? '-' : '${r['grade'] ?? '-'}',
                                                  style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: t.textPrimary),
                                                )),
                                                DataCell(Center(child: Text('${r['grade_point'] ?? 0}'))),
                                                DataCell(RaStatusChip('${r['status'] ?? 'PENDING'}')),
                                              ]);
                                            }),
                                            DataRow(
                                              color: WidgetStatePropertyAll(primaryCol.withValues(alpha: t.isDark ? 0.20 : 0.08)),
                                              cells: [
                                                DataCell(Text('OVERALL AGGREGATE', style: RaFonts.poppins(fontSize: 12, fontWeight: FontWeight.w800, color: primaryCol))),
                                                if (showCredits)
                                                  DataCell(Center(
                                                    child: Text(
                                                      '${rows.fold<int>(0, (s, r) => s + (int.tryParse('${r['credits'] ?? 4}') ?? 4))}',
                                                      style: const TextStyle(fontWeight: FontWeight.w800),
                                                    ),
                                                  )),
                                                ...cols.map((_) => const DataCell(Center(child: Text('-')))),
                                                if (hasGrace)
                                                  DataCell(Center(
                                                    child: Text(
                                                      '+${totalGrace.toStringAsFixed(totalGrace.truncateToDouble() == totalGrace ? 0 : 1)}',
                                                      style: RaFonts.poppins(fontSize: 12, fontWeight: FontWeight.w800, color: RaPalette.amber),
                                                    ),
                                                  )),
                                                DataCell(Center(child: Text('${rec.percentage.toStringAsFixed(2)}%', style: RaFonts.poppins(fontSize: 12.5, fontWeight: FontWeight.w800, color: primaryCol)))),
                                                DataCell(RaStatusChip(rec.grade)),
                                                DataCell(Center(child: Text(rec.cgpa.toStringAsFixed(2), style: const TextStyle(fontWeight: FontWeight.w700)))),
                                                DataCell(RaStatusChip(rec.resultStatus)),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              else
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: ResizableDataTable(
                                    headingRowHeight: 38,
                                    dataRowMinHeight: 40,
                                    columns: [
                                      const DataColumn(label: Text('Subject')),
                                      const DataColumn(label: Text('Weighted %')),
                                      const DataColumn(label: Text('Raw Obtained / Max')),
                                      if (hasGrace) const DataColumn(label: Text('Grace')),
                                      const DataColumn(label: Text('Grade')),
                                      const DataColumn(label: Text('Outcome')),
                                    ],
                                    rows: rec.subjectBreakdown.map((s) {
                                      final sg = double.tryParse('${s['grace_marks'] ?? 0}') ?? 0;
                                      return DataRow(cells: [
                                        DataCell(Text('${s['subject_name'] ?? ''}')),
                                        DataCell(Text('${s['percentage'] ?? 0}%')),
                                        DataCell(Text('${s['raw_obtained_marks'] ?? s['obtained_marks'] ?? 0} / ${s['raw_max_marks'] ?? s['max_marks'] ?? 100}')),
                                        if (hasGrace) DataCell(Text(sg > 0 ? '+$sg' : '-')),
                                        DataCell(RaStatusChip('${s['grade'] ?? '-'}')),
                                        DataCell(RaStatusChip((s['is_pass'] == true) ? 'PASS' : 'FAIL')),
                                      ]);
                                    }).toList(),
                                  ),
                                ),

                              if (showCoScholastic) ...[
                                const SizedBox(height: 14),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: t.softSurface,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: t.border),
                                  ),
                                  child: Wrap(
                                    spacing: 18,
                                    runSpacing: 8,
                                    children: [
                                      Text('Co-Scholastic Areas (3-Point Scale):', style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: primaryCol)),
                                      const Text('Art & Creative Education: A', style: TextStyle(fontSize: 11.5)),
                                      const Text('Work & Skills: A', style: TextStyle(fontSize: 11.5)),
                                      const Text('Health & PE: A', style: TextStyle(fontSize: 11.5)),
                                      const Text('Discipline & Conduct: A', style: TextStyle(fontSize: 11.5)),
                                    ],
                                  ),
                                ),
                              ],

                              if (showGraph && rows.any((r) => r['percentage'] != null)) ...[
                                const SizedBox(height: 14),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: t.softSurface,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: t.border),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Wrap(
                                        spacing: 14,
                                        runSpacing: 6,
                                        alignment: WrapAlignment.spaceBetween,
                                        children: [
                                          Text('Graphical Subject Analysis (Class Highest vs Class Avg vs Obtained %)', style: RaFonts.poppins(fontSize: 12.5, fontWeight: FontWeight.w700, color: t.textPrimary)),
                                          Wrap(
                                            spacing: 10,
                                            children: [
                                              _legendDot(primaryCol, 'Highest %'),
                                              _legendDot(RaPalette.amber, 'Class Avg %'),
                                              _legendDot(RaPalette.emerald, 'Student %'),
                                            ],
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 10),
                                      ...rows.where((r) => r['percentage'] != null).map((r) {
                                        final stu = (double.tryParse('${r['percentage'] ?? 0}') ?? 0).clamp(0.0, 100.0);
                                        final avg = (double.tryParse('${r['class_avg_pct'] ?? stu}') ?? stu).clamp(0.0, 100.0);
                                        final high = (double.tryParse('${r['class_highest_pct'] ?? stu}') ?? stu).clamp(0.0, 100.0);
                                        return Padding(
                                          padding: const EdgeInsets.only(bottom: 8),
                                          child: Row(
                                            children: [
                                              SizedBox(width: 130, child: Text('${r['subject_name']}', overflow: TextOverflow.ellipsis, style: RaFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w600, color: t.textPrimary))),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    _benchBar(t, high, primaryCol, 'High ${high.toStringAsFixed(0)}%'),
                                                    const SizedBox(height: 2),
                                                    _benchBar(t, avg, RaPalette.amber, 'Avg ${avg.toStringAsFixed(0)}%'),
                                                    const SizedBox(height: 2),
                                                    _benchBar(t, stu, RaPalette.emerald, 'You ${stu.toStringAsFixed(0)}%'),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        );
                                      }),
                                    ],
                                  ),
                                ),
                              ],

                              const SizedBox(height: 12),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: t.softSurface,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: t.border),
                                ),
                                child: Text(
                                  'Grading Scale: A1 (91-100) • A2 (81-90) • B1 (71-80) • B2 (61-70) • C1 (51-60) • C2 (41-50) • D (33-40) • E (<33)',
                                  style: RaFonts.inter(fontSize: 11, fontWeight: FontWeight.w500, color: t.textSecondary),
                                ),
                              ),
                              const SizedBox(height: 12),
                              if (versions.isNotEmpty)
                                ExpansionTile(
                                  tilePadding: EdgeInsets.zero,
                                  title: Text('Immutable Result Versions (${versions.length})', style: RaFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: t.textPrimary)),
                                  children: versions
                                      .map((v) => ListTile(
                                            dense: true,
                                            leading: CircleAvatar(radius: 12, child: Text('v${v['version_no']}', style: const TextStyle(fontSize: 10))),
                                            title: Text('${v['percentage']}% (${v['grade']}) — ${v['revision_reason'] ?? ''}'),
                                            subtitle: Text('Created: ${v['created_at'] ?? ''}'),
                                          ))
                                      .toList(),
                                ),
                              if (revals.isNotEmpty)
                                ExpansionTile(
                                  tilePadding: EdgeInsets.zero,
                                  title: Text('Revaluation History (${revals.length})', style: RaFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: t.textPrimary)),
                                  children: revals
                                      .map((rv) => ListTile(
                                            dense: true,
                                            title: Text('${rv['request_no']} (${rv['subject_name']}) — ${rv['original_marks']} -> ${rv['revised_marks'] ?? rv['original_marks']}'),
                                            trailing: RaStatusChip('${rv['status']}'),
                                          ))
                                      .toList(),
                                ),
                            ],
                          ),
                        ),
                      ),

                      // Bottom Actions
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                        decoration: BoxDecoration(
                          color: t.softSurface,
                          borderRadius: const BorderRadius.vertical(bottom: Radius.circular(18)),
                          border: Border(top: BorderSide(color: t.border)),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Standing: ${rec.promotionStatus.isNotEmpty ? rec.promotionStatus : 'ELIGIBLE'}',
                              style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: t.textSecondary),
                            ),
                            Row(
                              children: [
                                TextButton(
                                  onPressed: () {
                                    Navigator.pop(ctx);
                                    ref.read(resultsAssessmentProvider.notifier).setTab(5);
                                  },
                                  child: const Text('Request Revaluation'),
                                ),
                                const SizedBox(width: 8),
                                ElevatedButton.icon(
                                  onPressed: () => _downloadPdf(rec.id, rec.studentName, templateId: activeTplId),
                                  icon: const Icon(Icons.picture_as_pdf_rounded, size: 16, color: Colors.white),
                                  label: const Text('Download PDF', style: TextStyle(color: Colors.white)),
                                  style: ElevatedButton.styleFrom(backgroundColor: primaryCol),
                                ),
                                const SizedBox(width: 8),
                                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );
    } catch (e) {
      _toast(e.toString(), isError: true);
    }
  }

  Widget _legendDot(Color col, String label) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 9, height: 9, decoration: BoxDecoration(color: col, borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 4),
          Text(label, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600)),
        ],
      );

  Widget _benchBar(RaThemeColors t, double pct, Color col, String label) => Row(
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: (pct / 100.0).clamp(0.0, 1.0),
                minHeight: 7,
                backgroundColor: t.border,
                color: col,
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(width: 58, child: Text(label, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: col))),
        ],
      );

  Widget _summaryMetricChip(RaThemeColors t, String label, String val, Color accent) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: t.isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: RaFonts.inter(fontSize: 10.5, color: t.textMuted)),
          const SizedBox(height: 2),
          Text(val, style: RaFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: t.textPrimary)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(resultsAssessmentProvider);
    final t = RaThemeColors.of(context);
    final kpis = st.resultsKpis;
    final subjectSummary = (st.resultsCharts['subject_summary'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final isWide = MediaQuery.of(context).size.width >= 1060;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RaKpiStrip(items: [
          RaKpiItem(label: 'Total Students', value: '${kpis['total_students'] ?? 0}', icon: Icons.people_rounded, color: RaPalette.primary),
          RaKpiItem(label: 'Results Published', value: '${kpis['results_published'] ?? 0}', icon: Icons.verified_rounded, color: RaPalette.emerald),
          RaKpiItem(label: 'Pass Rate', value: '${kpis['pass_rate'] ?? 0}%', icon: Icons.emoji_events_rounded, color: RaPalette.amber),
          RaKpiItem(label: 'Class Average', value: '${kpis['avg_percentage'] ?? 0}%', icon: Icons.analytics_rounded, color: RaPalette.purple),
          RaKpiItem(label: 'Distinctions', value: '${kpis['distinction_count'] ?? 0}', icon: Icons.stars_rounded, color: RaPalette.indigo),
          RaKpiItem(label: 'Revaluations', value: '${kpis['revaluation_requests'] ?? 0}', icon: Icons.sync_problem_rounded, color: RaPalette.cyan),
        ]),
        const SizedBox(height: 14),

        // Subject-wise Result Summary (No duplicate Grade Distribution / Performance Trend charts — those live exclusively in Analysis & Insights)
        RaSectionCard(
          title: 'Subject-wise Result Summary',
          icon: Icons.subject_rounded,
          trailing: TextButton.icon(
            onPressed: () => ref.read(resultsAssessmentProvider.notifier).setTab(2),
            icon: const Icon(Icons.insights_rounded, size: 15),
            label: const Text('Deep Analytics & Charts →'),
          ),
          child: subjectSummary.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Center(
                    child: Text('No subject summaries for this class/section yet. Click Regenerate Results or evaluate assessments first.', style: RaFonts.inter(color: t.textMuted, fontSize: 12)),
                  ),
                )
              : Wrap(
                  spacing: 14,
                  runSpacing: 10,
                  children: subjectSummary.map((s) {
                    final avg = (double.tryParse((s['avg_pct'] ?? 0).toString()) ?? 0) / 100.0;
                    return SizedBox(
                      width: isWide ? 310 : double.infinity,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: t.inputFill,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: t.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text('${s['subject_name']}', overflow: TextOverflow.ellipsis, style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: t.textPrimary)),
                                ),
                                Text('${s['avg_pct']}% Avg • ${s['pass_rate']}% Pass', style: RaFonts.inter(fontSize: 11, fontWeight: FontWeight.w600, color: RaPalette.emerald)),
                              ],
                            ),
                            const SizedBox(height: 6),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: LinearProgressIndicator(value: avg.clamp(0.0, 1.0), minHeight: 7, color: RaPalette.emerald, backgroundColor: t.border),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
        ),
        const SizedBox(height: 14),

        // Main Results Registry + Quick Actions
        RaResponsiveSplit(
          isWide: isWide,
          leftFlex: 7,
          rightFlex: 3,
          left: RaSectionCard(
            title: 'Student Results Registry (${st.resultsTotal})',
            icon: Icons.assignment_turned_in_rounded,
            trailing: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: const Text('All Results'),
                  selected: _subMode == 0,
                  onSelected: (_) {
                    setState(() => _subMode = 0);
                    ref.read(resultsAssessmentProvider.notifier).loadResultsTab(page: 1, pubFilter: 'ALL');
                  },
                ),
                ChoiceChip(
                  label: const Text('Published Only'),
                  selected: _subMode == 1,
                  onSelected: (_) {
                    setState(() => _subMode = 1);
                    ref.read(resultsAssessmentProvider.notifier).loadResultsTab(page: 1, pubFilter: 'PUBLISHED');
                  },
                ),
                OutlinedButton.icon(
                  onPressed: _isBusy ? null : () => _openConfigureCalculateDialog(st),
                  icon: const Icon(Icons.calculate_rounded, size: 16, color: RaPalette.indigo),
                  label: const Text('Configure & Calculate'),
                ),
                ElevatedButton.icon(
                  onPressed: _isBusy ? null : _exportResultsXlsx,
                  icon: const Icon(Icons.download_rounded, size: 16, color: Colors.white),
                  label: const Text('Export Excel', style: TextStyle(color: Colors.white)),
                  style: ElevatedButton.styleFrom(backgroundColor: RaPalette.primary),
                ),
              ],
            ),
            child: Column(
              children: [
                RaStyledTable(
                  isEmpty: st.results.isEmpty,
                  emptyMessage: 'No student results found for the selected class/section. Run Configure & Calculate after evaluating marks.',
                  child: ResizableDataTable(
                    showCheckboxColumn: false,
                    headingRowHeight: 42,
                    dataRowMinHeight: 48,
                    sortColumnIndex: raSortColumnIndex(
                      const ['admission_number', 'student_name', 'class_name', 'total_obtained_marks', 'percentage', 'grade', 'result_status', 'is_published', null],
                      st.resultsSortBy,
                    ),
                    sortAscending: st.resultsSortOrder == 'asc',
                    columns: [
                      DataColumn(
                        label: const Text('Adm No.'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadResultsTab(sortBy: 'admission_number', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Student Name'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadResultsTab(sortBy: 'student_name', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Class / Sec'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadResultsTab(sortBy: 'class_name', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Obtained / Max'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadResultsTab(sortBy: 'total_obtained_marks', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Percentage'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadResultsTab(sortBy: 'percentage', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Grade / CGPA'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadResultsTab(sortBy: 'grade', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Result'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadResultsTab(sortBy: 'result_status', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Publication'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadResultsTab(sortBy: 'is_published', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      const DataColumn(label: Text('Actions')),
                    ],
                    rows: st.results.map((r) {
                      return DataRow(
                        cells: [
                        DataCell(Text(r.admissionNumber, style: RaFonts.inter(fontSize: 11.5, color: t.textSecondary))),
                        DataCell(Text(r.studentName, style: RaFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700, color: t.textPrimary))),
                        DataCell(Text('${r.className} - ${r.sectionName}', style: RaFonts.inter(fontSize: 12))),
                        DataCell(Text('${r.totalObtainedMarks} / ${r.totalMaxMarks}', style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w600))),
                        DataCell(Text('${r.percentage}%', style: RaFonts.poppins(fontSize: 12.5, fontWeight: FontWeight.w700, color: RaPalette.primary))),
                        DataCell(Text('${r.grade} (${r.cgpa})', style: RaFonts.inter(fontSize: 12))),
                        DataCell(RaStatusChip(r.resultStatus)),
                        DataCell(RaStatusChip(r.isPublished ? 'PUBLISHED (v${r.currentVersionNo})' : r.approvalStatus)),
                        DataCell(
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton.icon(
                                onPressed: () => _inspectStudentResult(r),
                                icon: const Icon(Icons.visibility_rounded, size: 15),
                                label: const Text('View'),
                              ),
                              IconButton(
                                tooltip: 'Download Report Card PDF',
                                icon: const Icon(Icons.picture_as_pdf_rounded, size: 18, color: RaPalette.purple),
                                onPressed: () => _downloadPdf(r.id, r.studentName),
                              ),
                            ],
                          ),
                        ),
                      ]);
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 10),
                RaPaginationBar(
                  page: st.resultsPage,
                  pageSize: st.resultsPageSize,
                  totalCount: st.resultsTotal,
                  onPageChanged: (p) => ref.read(resultsAssessmentProvider.notifier).loadResultsTab(page: p),
                  onPageSizeChanged: (ps) => ref.read(resultsAssessmentProvider.notifier).loadResultsTab(page: 1, pageSize: ps),
                ),
              ],
            ),
          ),
          right: RaSectionCard(
            title: 'Result Actions & Templates',
            icon: Icons.build_circle_outlined,
            iconColor: RaPalette.purple,
            child: Column(
              children: [
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.calculate_rounded, color: RaPalette.primary),
                  title: const Text('Regenerate Results'),
                  subtitle: const Text('Include/exclude exams & homework with weightages'),
                  onTap: () => _openConfigureCalculateDialog(st),
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.table_chart_rounded, color: RaPalette.emerald),
                  title: const Text('Export Consolidated Excel'),
                  onTap: _exportResultsXlsx,
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.description_outlined, color: RaPalette.purple),
                  title: const Text('Manage Report Templates'),
                  onTap: () {
                    ref.read(resultsAssessmentProvider.notifier).setTab(8);
                  },
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.publish_rounded, color: RaPalette.indigo),
                  title: const Text('Publish Results Control Center'),
                  onTap: () => ref.read(resultsAssessmentProvider.notifier).setTab(4),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
