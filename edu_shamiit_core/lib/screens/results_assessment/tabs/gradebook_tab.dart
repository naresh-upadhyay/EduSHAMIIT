import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/ra_provider.dart';
import '../services/ra_api_service.dart';
import '../widgets/ra_shared_components.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
class RaGradebookTab extends ConsumerStatefulWidget {
  const RaGradebookTab({super.key});

  @override
  ConsumerState<RaGradebookTab> createState() => _RaGradebookTabState();
}

class _RaGradebookTabState extends ConsumerState<RaGradebookTab> {
  int _viewMode = 0; // 0: Marks Matrix, 1: Grade View, 2: Weightage Summary

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: isError ? RaPalette.rose : RaPalette.emerald),
    );
  }

  Future<void> _editCellDialog(Map<String, dynamic> student, Map<String, dynamic> col) async {
    final assId = (col['assessment_id'] ?? '').toString();
    final marksMap = student['marks_map'] is Map ? Map<String, dynamic>.from(student['marks_map'] as Map) : const <String, dynamic>{};
    final cell = marksMap[assId] is Map ? Map<String, dynamic>.from(marksMap[assId] as Map) : const <String, dynamic>{};
    final maxM = double.tryParse((col['max_marks'] ?? 100).toString()) ?? 100;
    final locked = col['is_locked'] == true || cell['is_locked'] == true;

    final ctrl = TextEditingController(text: cell['obtained']?.toString() ?? '');
    final graceCtrl = TextEditingController(text: '${cell['grace'] ?? 0}');
    final remCtrl = TextEditingController(text: cell['remarks']?.toString() ?? '');

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: Text('${student['student_name']} — ${col['title']}'),
        content: SizedBox(
          width: math.min(400, MediaQuery.sizeOf(ctx).width - 80),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Max Marks: $maxM • Status: ${locked ? "Locked" : "Editable"}', style: RaFonts.inter(fontSize: 12, color: RaPalette.indigo)),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: ctrl,
                        enabled: !locked,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(labelText: 'Obtained Marks (0 - $maxM)', border: const OutlineInputBorder()),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: graceCtrl,
                        enabled: !locked,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Grace (+)', border: OutlineInputBorder()),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: remCtrl,
                  enabled: !locked,
                  decoration: const InputDecoration(labelText: 'Revision Reason / Remark', border: OutlineInputBorder()),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          if (!locked)
            ElevatedButton(
              onPressed: () async {
                final val = double.tryParse(ctrl.text.trim());
                final graceVal = (double.tryParse(graceCtrl.text.trim()) ?? 0).clamp(0.0, maxM);
                if (val == null || val < 0 || val > maxM) {
                  _toast('Marks must be between 0 and $maxM', isError: true);
                  return;
                }
                try {
                  await RaApiService.instance.saveStudentMarks(
                    assId,
                    entries: [
                      {
                        'student_id': student['student_id'].toString(),
                        'attendance_status': 'PRESENT',
                        'obtained_marks': val,
                        'grace_marks': graceVal,
                        'remarks': remCtrl.text.trim(),
                      }
                    ],
                    changeSource: 'GRADEBOOK',
                    reason: remCtrl.text.trim().isNotEmpty ? remCtrl.text.trim() : 'Inline Gradebook edit',
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                  _toast('Updated gradebook mark & recorded audit revision.');
                  await ref.read(resultsAssessmentProvider.notifier).loadGradebookTab();
                } catch (e) {
                  _toast(e.toString(), isError: true);
                }
              },
              child: const Text('Save Cell'),
            ),
        ],
      ),
    );
    ctrl.dispose();
    graceCtrl.dispose();
    remCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(resultsAssessmentProvider);
    final t = RaThemeColors.of(context);
    final gb = st.gradebookData;
    final columns = (gb['columns'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final rows = (gb['items'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final weightages = (gb['weightages'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final kpis = gb['kpis'] is Map ? Map<String, dynamic>.from(gb['kpis'] as Map) : const <String, dynamic>{};
    final totalCount = int.tryParse((gb['total_count'] ?? 0).toString()) ?? 0;
    final isWide = MediaQuery.of(context).size.width >= 1060;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RaKpiStrip(items: [
          RaKpiItem(label: 'Students in Scope', value: '${kpis['total_students'] ?? 0}', icon: Icons.people_rounded, color: RaPalette.primary),
          RaKpiItem(label: 'Assessment Columns', value: '${kpis['assessments_count'] ?? 0}', icon: Icons.view_column_rounded, color: RaPalette.indigo),
          RaKpiItem(label: 'Completed Marks', value: '${kpis['completed_marks'] ?? 0}', icon: Icons.check_circle_rounded, color: RaPalette.emerald),
          RaKpiItem(label: 'Locked Gradebooks', value: '${kpis['locked_gradebooks'] ?? 0}', icon: Icons.lock_outline_rounded, color: RaPalette.purple),
        ]),
        const SizedBox(height: 14),

        RaResponsiveSplit(
          isWide: isWide,
          leftFlex: 8,
          rightFlex: 3,
          left: RaSectionCard(
            title: 'Centralized Spreadsheet Gradebook ($totalCount)',
            icon: Icons.table_chart_rounded,
            trailing: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ChoiceChip(label: const Text('Marks Matrix'), selected: _viewMode == 0, onSelected: (_) => setState(() => _viewMode = 0)),
                ChoiceChip(label: const Text('Grade Status'), selected: _viewMode == 1, onSelected: (_) => setState(() => _viewMode = 1)),
                ElevatedButton.icon(
                  onPressed: () async {
                    await RaApiService.instance.calculateResults(
                      academicYear: st.academicYear,
                      termCode: 'ALL',
                      className: st.className == 'All Classes' ? null : st.className,
                      sectionName: st.sectionName == 'All' ? null : st.sectionName,
                      createRevision: true,
                      revisionReason: 'Synchronized from Gradebook',
                    );
                    _toast('Synchronized Gradebook scores into student Results!');
                  },
                  icon: const Icon(Icons.calculate_rounded, size: 16, color: Colors.white),
                  label: const Text('Apply Rules & Recalculate', style: TextStyle(color: Colors.white)),
                  style: ElevatedButton.styleFrom(backgroundColor: RaPalette.primary),
                ),
              ],
            ),
            child: columns.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(24),
                    child: Center(child: Text('No assessments match the active class/term filter for the Gradebook matrix.', style: RaFonts.inter(color: t.textMuted))),
                  )
                : Column(
                    children: [
                      RaStyledTable(
                        isEmpty: rows.isEmpty,
                        emptyMessage: 'No students found for this class/section filter.',
                        child: ResizableDataTable(
                          headingRowHeight: 46,
                          dataRowMinHeight: 46,
                          sortColumnIndex: raSortColumnIndex(
                            [
                              'admission_number',
                              'student_name',
                              ...columns.map((c) => 'ass:${c['assessment_id']}'),
                              'total_obtained',
                              'percentage',
                              'grade',
                            ],
                            st.gradebookSortBy,
                          ),
                          sortAscending: st.gradebookSortOrder == 'asc',
                          columns: [
                            DataColumn(
                              label: const Text('Adm No.'),
                              onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadGradebookTab(sortBy: 'admission_number', sortOrder: asc ? 'asc' : 'desc'),
                            ),
                            DataColumn(
                              label: const Text('Student Name'),
                              onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadGradebookTab(sortBy: 'student_name', sortOrder: asc ? 'asc' : 'desc'),
                            ),
                            ...columns.map((c) {
                              final aid = '${c['assessment_id']}';
                              return DataColumn(
                                onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadGradebookTab(sortBy: 'ass:$aid', sortOrder: asc ? 'asc' : 'desc'),
                                label: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    SizedBox(width: 90, child: Text('${c['title']}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700))),
                                    Text('Max ${c['max_marks']} (${c['weightage_pct']}%)', style: TextStyle(fontSize: 10, color: t.textMuted)),
                                  ],
                                ),
                              );
                            }),
                            DataColumn(
                              label: const Text('Total'),
                              onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadGradebookTab(sortBy: 'total_obtained', sortOrder: asc ? 'asc' : 'desc'),
                            ),
                            DataColumn(
                              label: const Text('%'),
                              onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadGradebookTab(sortBy: 'percentage', sortOrder: asc ? 'asc' : 'desc'),
                            ),
                            DataColumn(
                              label: const Text('Grade'),
                              onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadGradebookTab(sortBy: 'grade', sortOrder: asc ? 'asc' : 'desc'),
                            ),
                          ],
                          rows: rows.map((row) {
                            final marksMap = row['marks_map'] is Map ? Map<String, dynamic>.from(row['marks_map'] as Map) : const <String, dynamic>{};
                            return DataRow(
                              cells: [
                                DataCell(Text('${row['admission_number']}', style: RaFonts.inter(fontSize: 11.5, color: t.textSecondary))),
                                DataCell(Text('${row['student_name']}', style: RaFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600, color: t.textPrimary))),
                                ...columns.map((c) {
                                  final aid = c['assessment_id'].toString();
                                  final cell = marksMap[aid] is Map ? Map<String, dynamic>.from(marksMap[aid] as Map) : const <String, dynamic>{};
                                  final status = (cell['status'] ?? 'PRESENT').toString();
                                  final val = cell['obtained'];
                                  final grace = num.tryParse('${cell['grace'] ?? 0}') ?? 0;
                                  final locked = c['is_locked'] == true || cell['is_locked'] == true;
                                  final displayText = status != 'PRESENT'
                                      ? status.substring(0, 2)
                                      : (val != null ? (grace > 0 ? '$val (+$grace)' : '$val') : '-');
                                  return DataCell(
                                    InkWell(
                                      onTap: () => _editCellDialog(row, c),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                        decoration: BoxDecoration(
                                          color: locked ? t.softSurface : t.inputFill,
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(color: val != null ? RaPalette.primary.withValues(alpha: 0.35) : t.border),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              _viewMode == 1 ? (cell['eval_status'] ?? 'PENDING').toString() : displayText,
                                              style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w600, color: t.textPrimary),
                                            ),
                                            if (locked) ...[
                                              const SizedBox(width: 4),
                                              const Icon(Icons.lock, size: 11, color: RaPalette.amber),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                                DataCell(Text('${row['total_obtained']} / ${row['total_max']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                                DataCell(Text('${row['percentage']}%', style: const TextStyle(fontWeight: FontWeight.w700, color: RaPalette.primary))),
                                DataCell(RaStatusChip('${row['grade']}')),
                              ],
                            );
                          }).toList(),
                        ),
                      ),
                      const SizedBox(height: 10),
                      RaPaginationBar(
                        page: st.gradebookPage,
                        pageSize: st.gradebookPageSize,
                        totalCount: totalCount,
                        onPageChanged: (p) => ref.read(resultsAssessmentProvider.notifier).loadGradebookTab(page: p),
                        onPageSizeChanged: (ps) => ref.read(resultsAssessmentProvider.notifier).loadGradebookTab(page: 1, pageSize: ps),
                      ),
                    ],
                  ),
          ),
          right: RaSectionCard(
            title: 'Assessment Weightage Policy',
            icon: Icons.balance_rounded,
            iconColor: RaPalette.purple,
            trailing: TextButton(
              onPressed: () {
                ref.read(resultsAssessmentProvider.notifier).setTab(7);
                ref.read(resultsAssessmentProvider.notifier).setSettingsSubTab(2);
              },
              child: const Text('Configure →'),
            ),
            child: Column(
              children: weightages.map((w) {
                final pct = (double.tryParse((w['weightage_pct'] ?? 0).toString()) ?? 0) / 100.0;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('${w['assessment_label']}', style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w600)),
                              Text('${w['weightage_pct']}%', style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: RaPalette.primary)),
                            ],
                          ),
                          const SizedBox(height: 4),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: LinearProgressIndicator(value: pct.clamp(0.0, 1.0), minHeight: 8, color: RaPalette.primary, backgroundColor: t.border),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
        ),
      ],
    );
  }
}
