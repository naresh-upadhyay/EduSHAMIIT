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
class RaRevaluationAppealTab extends ConsumerStatefulWidget {
  const RaRevaluationAppealTab({super.key});

  @override
  ConsumerState<RaRevaluationAppealTab> createState() => _RaRevaluationAppealTabState();
}

class _RaRevaluationAppealTabState extends ConsumerState<RaRevaluationAppealTab> {
  bool _isBusy = false;
  final Set<String> _selectedIds = {};

  Future<void> _runBulkRevalAction(String action, {bool requireRemark = false}) async {
    if (_selectedIds.isEmpty) return;
    String remarks = 'Bulk $action';
    if (requireRemark) {
      final ctrl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: Text('Bulk $action — Remarks'),
          content: SizedBox(
            width: math.min(400, MediaQuery.sizeOf(ctx).width - 80),
            child: TextField(controller: ctrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Reviewer Remarks *', border: OutlineInputBorder())),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
          ],
        ),
      );
      if (ok != true || ctrl.text.trim().isEmpty) return;
      remarks = ctrl.text.trim();
    }
    setState(() => _isBusy = true);
    try {
      await RaApiService.instance.bulkReviewRevaluation(
        requestIds: _selectedIds.toList(),
        action: action,
        remarks: remarks,
      );
      _toast('Bulk revaluation $action completed for ${_selectedIds.length} request(s).');
      _selectedIds.clear();
      await ref.read(resultsAssessmentProvider.notifier).loadRevaluationTab();
    } catch (e) {
      _toast(e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: isError ? RaPalette.rose : RaPalette.emerald),
    );
  }

  Future<void> _openNewAppealDialog() async {
    final st = ref.read(resultsAssessmentProvider);
    final opts = st.filterOptions;
    final results = st.results;
    if (results.isEmpty) {
      await ref.read(resultsAssessmentProvider.notifier).loadResultsTab();
    }
    final latestResults = ref.read(resultsAssessmentProvider).results;
    RaResultRecord? selectedRes = latestResults.isNotEmpty ? latestResults.first : null;
    String reqType = opts.revaluationTypes.isNotEmpty ? opts.revaluationTypes.first.code : 'REVALUATION';
    String subName = (selectedRes != null && selectedRes.subjectBreakdown.isNotEmpty)
        ? (selectedRes.subjectBreakdown.first['subject_name'] ?? 'Mathematics').toString()
        : (opts.subjects.isNotEmpty ? opts.subjects.first.label : 'Mathematics');
    final reasonCtrl = TextEditingController();
    final origMarksCtrl = TextEditingController(
      text: (selectedRes != null && selectedRes.subjectBreakdown.isNotEmpty)
          ? (selectedRes.subjectBreakdown.first['obtained_marks'] ?? 50).toString()
          : '50',
    );
    bool waiveFee = false;
    String? docUrl;

    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: const Text('New Revaluation / Appeal Request'),
          content: SizedBox(
            width: math.min(480, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (latestResults.isNotEmpty)
                    AppSearchableDropdown<String>(
                      label: 'Student Result',
                      value: selectedRes?.id,
                      items: latestResults.map((r) => r.id).toList(),
                      itemLabel: (id) {
                        final r = latestResults.firstWhere((e) => e.id == id);
                        return '${r.studentName} (${r.className} • ${r.percentage}%)';
                      },
                      onChanged: (v) {
                        if (v != null) {
                          setD(() {
                            selectedRes = latestResults.firstWhere((e) => e.id == v);
                            if (selectedRes!.subjectBreakdown.isNotEmpty) {
                              subName = (selectedRes!.subjectBreakdown.first['subject_name'] ?? subName).toString();
                              origMarksCtrl.text = (selectedRes!.subjectBreakdown.first['obtained_marks'] ?? 50).toString();
                            }
                          });
                        }
                      },
                    ),
                  const SizedBox(height: 10),
                  AppSearchableDropdown<String>(
                    label: 'Request Type',
                    value: reqType,
                    items: opts.revaluationTypes.map((e) => e.code).toList(),
                    itemLabel: (c) => opts.revaluationTypes.firstWhere((e) => e.code == c, orElse: () => RaLookupOption(code: c, label: c)).label,
                    onChanged: (v) {
                      if (v != null) setD(() => reqType = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: () {
                          final dlgSubs = opts.subjectsFor(
                            selectedRes?.className ?? st.className,
                            selectedRes?.sectionName ?? st.sectionName,
                            academicYear: st.academicYear,
                            includeAllOption: false,
                          );
                          final subItems = dlgSubs.isNotEmpty ? dlgSubs : opts.subjects.map((s) => s.label).toSet().toList();
                          final valSub = subItems.contains(subName) ? subName : (subItems.isNotEmpty ? subItems.first : subName);
                          return AppSearchableDropdown<String>(
                            label: 'Subject',
                            value: valSub,
                            items: subItems,
                            itemLabel: (s) => s,
                            onChanged: (v) {
                              if (v != null) setD(() => subName = v);
                            },
                          );
                        }(),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(controller: origMarksCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Original Marks', border: OutlineInputBorder())),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: reasonCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Reason / Appeal Grounds *', border: OutlineInputBorder())),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Checkbox(value: waiveFee, onChanged: (v) => setD(() => waiveFee = v ?? false)),
                      const Expanded(child: Text('Waive Application Fee (Admin Override)')),
                      TextButton.icon(
                        onPressed: () async {
                          final p = await FilePicker.platform.pickFiles(withData: true);
                          if (p != null && p.files.isNotEmpty && p.files.first.bytes != null) {
                            docUrl = await RaApiService.instance.uploadDocument(p.files.first.name, p.files.first.bytes!);
                            setD(() {});
                          }
                        },
                        icon: Icon(docUrl != null ? Icons.check_circle : Icons.attach_file, size: 16),
                        label: Text(docUrl != null ? 'Uploaded' : 'Attach Proof'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: selectedRes == null
                  ? null
                  : () async {
                      if (reasonCtrl.text.trim().length < 3) {
                        _toast('Enter a valid reason.', isError: true);
                        return;
                      }
                      try {
                        await RaApiService.instance.submitRevaluation({
                          'student_id': selectedRes!.studentId,
                          'result_id': selectedRes!.id,
                          'academic_year': st.academicYear,
                          'term_code': 'ALL',
                          'class_name': selectedRes!.className,
                          'section_name': selectedRes!.sectionName,
                          'subject_name': subName,
                          'request_type': reqType,
                          'original_marks': double.tryParse(origMarksCtrl.text) ?? 50,
                          'max_marks': 100,
                          'reason': reasonCtrl.text.trim(),
                          'supporting_doc_url': docUrl,
                          'waive_fee': waiveFee,
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                        _toast('Submitted revaluation request & linked fee invoice.');
                        await ref.read(resultsAssessmentProvider.notifier).loadRevaluationTab();
                      } catch (e) {
                        _toast(e.toString(), isError: true);
                      }
                    },
              child: const Text('Submit Request'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openDecisionDialog(RaRevaluationRequest req) async {
    final revCtrl = TextEditingController(text: (req.revisedMarks ?? req.originalMarks).toString());
    final remCtrl = TextEditingController(text: req.reviewerRemarks);
    String action = 'APPROVE';

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: Text('Review ${req.requestNo} — ${req.studentName}'),
          content: SizedBox(
            width: math.min(440, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Subject: ${req.subjectName} • Original: ${req.originalMarks} / ${req.maxMarks}'),
                  const SizedBox(height: 12),
                  AppSearchableDropdown<String>(
                    label: 'Decision',
                    value: action,
                    items: SystemLookupService.instance.cachedCodes('REVALUATION_ACTION', platformMode: false, fallback: const ['APPROVE', 'UPDATE_MARKS', 'RETURN', 'REJECT']),
                    itemLabel: (v) => v.replaceAll('_', ' '),
                    onChanged: (v) {
                      if (v != null) setD(() => action = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: revCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: 'Revised Marks (0 - ${req.maxMarks})', border: const OutlineInputBorder()),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: remCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Reviewer Decision Remarks *', border: OutlineInputBorder())),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                try {
                  await RaApiService.instance.reviewRevaluation(req.id, {
                    'action': action,
                    'revised_marks': double.tryParse(revCtrl.text),
                    'reviewer_remarks': remCtrl.text.trim(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  _toast('Decision saved. If approved, a new versioned result record was generated!');
                  await ref.read(resultsAssessmentProvider.notifier).loadRevaluationTab();
                } catch (e) {
                  _toast(e.toString(), isError: true);
                }
              },
              child: const Text('Save Decision'),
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
    final kpis = st.revalKpis;
    final byType = (st.revalCharts['by_type'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final byStatus = (st.revalCharts['by_status'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final selected = st.revaluationRequests.where((r) => r.id == st.selectedRevalId).firstOrNull;
    final isWide = MediaQuery.of(context).size.width >= 1060;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RaKpiStrip(items: [
          RaKpiItem(label: 'Total Requests', value: '${kpis['total_requests'] ?? 0}', icon: Icons.list_alt_rounded, color: RaPalette.primary),
          RaKpiItem(label: 'Approved', value: '${kpis['approved'] ?? 0}', icon: Icons.check_circle_rounded, color: RaPalette.emerald),
          RaKpiItem(label: 'Under Review', value: '${kpis['under_review'] ?? 0}', icon: Icons.hourglass_bottom_rounded, color: RaPalette.amber),
          RaKpiItem(label: 'Rejected', value: '${kpis['rejected'] ?? 0}', icon: Icons.cancel_rounded, color: RaPalette.rose),
          RaKpiItem(label: 'Avg Resolution', value: '${kpis['avg_resolution_days'] ?? 0}d', icon: Icons.speed_rounded, color: RaPalette.indigo),
          RaKpiItem(label: 'Marks Updated', value: '${kpis['marks_updated'] ?? 0}', icon: Icons.edit_note_rounded, color: RaPalette.purple),
        ]),
        const SizedBox(height: 14),

        if (isWide)
          Row(
            children: [
              Expanded(child: RaDonutCard(title: 'Requests by Type', centerTop: '${kpis['total_requests'] ?? 0}', centerBottom: 'Requests', slices: byType)),
              const SizedBox(width: 12),
              Expanded(child: RaDonutCard(title: 'Requests by Status', centerTop: '${kpis['total_requests'] ?? 0}', centerBottom: 'Total', slices: byStatus)),
            ],
          ),
        const SizedBox(height: 14),

        RaResponsiveSplit(
          isWide: isWide,
          leftFlex: 8,
          rightFlex: 4,
          left: RaSectionCard(
            title: 'Revaluation & Appeal Requests (${st.revalTotal})',
            icon: Icons.gavel_rounded,
            trailing: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ...['ALL', 'UNDER_REVIEW', 'APPROVED', 'REJECTED', 'RETURNED'].map((s) {
                  return ChoiceChip(
                    label: Text(s.replaceAll('_', ' ')),
                    selected: st.revalStatusFilter == s,
                    onSelected: (_) => ref.read(resultsAssessmentProvider.notifier).loadRevaluationTab(page: 1, statusFilter: s),
                  );
                }),
                ElevatedButton.icon(
                  onPressed: _isBusy ? null : _openNewAppealDialog,
                  icon: const Icon(Icons.add_rounded, size: 17, color: Colors.white),
                  label: const Text('New Appeal Request', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                  style: ElevatedButton.styleFrom(backgroundColor: RaPalette.purple),
                ),
              ],
            ),
            child: Column(
              children: [
                RaBulkActionBar(
                  selectedCount: _selectedIds.length,
                  onClear: () => setState(() => _selectedIds.clear()),
                  actions: [
                    ElevatedButton.icon(
                      onPressed: _isBusy ? null : () => _runBulkRevalAction('APPROVE'),
                      icon: const Icon(Icons.check_circle_rounded, size: 15, color: Colors.white),
                      label: const Text('Bulk Approve', style: TextStyle(color: Colors.white, fontSize: 12)),
                      style: ElevatedButton.styleFrom(backgroundColor: RaPalette.emerald),
                    ),
                    OutlinedButton.icon(
                      onPressed: _isBusy ? null : () => _runBulkRevalAction('UNDER_REVIEW'),
                      icon: const Icon(Icons.hourglass_bottom_rounded, size: 15, color: RaPalette.amber),
                      label: const Text('Mark Under Review', style: TextStyle(fontSize: 12)),
                    ),
                    OutlinedButton.icon(
                      onPressed: _isBusy ? null : () => _runBulkRevalAction('RETURN', requireRemark: true),
                      icon: const Icon(Icons.reply_rounded, size: 15, color: RaPalette.indigo),
                      label: const Text('Return', style: TextStyle(fontSize: 12)),
                    ),
                    OutlinedButton.icon(
                      onPressed: _isBusy ? null : () => _runBulkRevalAction('REJECT', requireRemark: true),
                      icon: const Icon(Icons.cancel_outlined, size: 15, color: RaPalette.rose),
                      label: const Text('Reject', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
                RaStyledTable(
                  isEmpty: st.revaluationRequests.isEmpty,
                  emptyMessage: 'No revaluation or appeal requests match the selected class/section/subject filters.',
                  child: ResizableDataTable(
                    showCheckboxColumn: false,
                    headingRowHeight: 42,
                    dataRowMinHeight: 48,
                    sortColumnIndex: raSortColumnIndex(
                      const [null, 'request_no', 'student_name', 'subject_name', 'request_type', 'original_marks', 'fee_status', 'status', null],
                      st.revalSortBy,
                    ),
                    sortAscending: st.revalSortOrder == 'asc',
                    columns: [
                      DataColumn(
                        label: Checkbox(
                          value: st.revaluationRequests.isNotEmpty && st.revaluationRequests.every((r) => _selectedIds.contains(r.id)),
                          onChanged: (v) {
                            setState(() {
                              if (v == true) {
                                _selectedIds.addAll(st.revaluationRequests.map((r) => r.id));
                              } else {
                                _selectedIds.removeAll(st.revaluationRequests.map((r) => r.id));
                              }
                            });
                          },
                        ),
                      ),
                      DataColumn(
                        label: const Text('Request No.'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadRevaluationTab(sortBy: 'request_no', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Student'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadRevaluationTab(sortBy: 'student_name', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Subject'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadRevaluationTab(sortBy: 'subject_name', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Type'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadRevaluationTab(sortBy: 'request_type', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Orig → Rev'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadRevaluationTab(sortBy: 'original_marks', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Fee Status'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadRevaluationTab(sortBy: 'fee_status', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Status'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadRevaluationTab(sortBy: 'status', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      const DataColumn(label: Text('Actions')),
                    ],
                    rows: st.revaluationRequests.map((rv) {
                      final checked = _selectedIds.contains(rv.id);
                      return DataRow(
                        selected: checked || rv.id == st.selectedRevalId,
                        onSelectChanged: (_) => ref.read(resultsAssessmentProvider.notifier).selectRevaluationRequest(rv.id),
                        cells: [
                          DataCell(
                            Checkbox(
                              value: checked,
                              onChanged: (v) => setState(() => v == true ? _selectedIds.add(rv.id) : _selectedIds.remove(rv.id)),
                            ),
                          ),
                          DataCell(Text(rv.requestNo, style: const TextStyle(fontWeight: FontWeight.w600))),
                          DataCell(Text(rv.studentName, style: const TextStyle(fontWeight: FontWeight.w700))),
                          DataCell(Text('${rv.subjectName} (${rv.className})')),
                          DataCell(RaStatusChip(rv.requestType)),
                          DataCell(Text('${rv.originalMarks} → ${rv.revisedMarks ?? '—'}')),
                          DataCell(RaStatusChip(rv.feeAmount > 0 ? '${rv.feeAmount} (${rv.paymentStatus})' : 'WAIVED')),
                          DataCell(RaStatusChip(rv.status)),
                          DataCell(
                            TextButton(
                              onPressed: () => _openDecisionDialog(rv),
                              child: const Text('Review & Decide'),
                            ),
                          ),
                        ],
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 10),
                RaPaginationBar(
                  page: st.revalPage,
                  pageSize: st.revalPageSize,
                  totalCount: st.revalTotal,
                  onPageChanged: (p) => ref.read(resultsAssessmentProvider.notifier).loadRevaluationTab(page: p),
                  onPageSizeChanged: (ps) => ref.read(resultsAssessmentProvider.notifier).loadRevaluationTab(page: 1, pageSize: ps),
                ),
              ],
            ),
          ),
          right: RaSectionCard(
            title: 'Request Details (Selected)',
            icon: Icons.manage_search_rounded,
            iconColor: RaPalette.purple,
            child: selected == null
                ? Padding(padding: const EdgeInsets.all(20), child: Text('Select a request or create one to inspect details.', style: RaFonts.inter(color: t.textMuted)))
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(selected.studentName, style: RaFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700)),
                      Text('Adm No: ${selected.admissionNumber} • ${selected.className} - ${selected.sectionName}', style: RaFonts.inter(fontSize: 11.5, color: t.textSecondary)),
                      const Divider(height: 20),
                      _kv('Request No.', selected.requestNo),
                      _kv('Type', selected.requestType),
                      _kv('Subject', selected.subjectName),
                      _kv('Marks', '${selected.originalMarks} → ${selected.revisedMarks ?? selected.originalMarks} / ${selected.maxMarks}'),
                      _kv('Fee Status', selected.feeAmount > 0 ? 'INR ${selected.feeAmount} (${selected.paymentStatus})' : 'Waived'),
                      _kv('Reviewer', selected.assignedReviewerName),
                      _kv('Reason', selected.reason),
                      if (selected.reviewerRemarks.isNotEmpty) _kv('Decision Note', selected.reviewerRemarks),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: () => _openDecisionDialog(selected),
                          icon: const Icon(Icons.rate_review_rounded, color: Colors.white, size: 17),
                          label: const Text('Review & Take Action', style: TextStyle(color: Colors.white)),
                          style: ElevatedButton.styleFrom(backgroundColor: RaPalette.primary),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }

  Widget _kv(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 95, child: Text('$k:', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
          Expanded(child: Text(v, style: const TextStyle(fontSize: 12))),
        ],
      ),
    );
  }
}
