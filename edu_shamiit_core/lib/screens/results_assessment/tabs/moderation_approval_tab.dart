import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/ra_provider.dart';
import '../services/ra_api_service.dart';
import '../widgets/ra_shared_components.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
class RaModerationApprovalTab extends ConsumerStatefulWidget {
  const RaModerationApprovalTab({super.key});

  @override
  ConsumerState<RaModerationApprovalTab> createState() => _RaModerationApprovalTabState();
}

class _RaModerationApprovalTabState extends ConsumerState<RaModerationApprovalTab> {
  final Set<String> _selectedIds = {};
  bool _isBusy = false;

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: isError ? RaPalette.rose : RaPalette.emerald),
    );
  }

  Future<void> _runModerationAction(List<String> ids, String action, {bool requireRemark = false}) async {
    if (ids.isEmpty) {
      _toast('Select at least one assessment from the queue.', isError: true);
      return;
    }
    String remarks = '';
    if (requireRemark) {
      final ctrl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: Text('$action — Mandatory Remarks'),
          content: SizedBox(
            width: math.min(420, MediaQuery.sizeOf(ctx).width - 80),
            child: TextField(controller: ctrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Provide reason / moderation note *', border: OutlineInputBorder())),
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
      await RaApiService.instance.executeModerationAction(assessmentIds: ids, action: action, remarks: remarks);
      _toast('Moderation $action completed successfully.');
      _selectedIds.clear();
      await ref.read(resultsAssessmentProvider.notifier).loadModerationTab();
    } catch (e) {
      _toast(e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(resultsAssessmentProvider);
    final t = RaThemeColors.of(context);
    final kpis = st.moderationKpis;
    final queue = st.moderationQueue;
    final stages = st.moderationWorkflowStages;
    final isWide = MediaQuery.of(context).size.width >= 1060;
    final allVisibleSelected = queue.isNotEmpty && queue.every((q) => _selectedIds.contains(q['id'].toString()));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RaKpiStrip(items: [
          RaKpiItem(label: 'Total Queue', value: '${kpis['total_assessments'] ?? 0}', icon: Icons.layers_rounded, color: RaPalette.primary),
          RaKpiItem(label: 'Pending Moderation', value: '${kpis['pending_moderation'] ?? 0}', icon: Icons.hourglass_top_rounded, color: RaPalette.amber),
          RaKpiItem(label: 'In Review', value: '${kpis['in_review'] ?? 0}', icon: Icons.rate_review_rounded, color: RaPalette.indigo),
          RaKpiItem(label: 'Approved', value: '${kpis['approved'] ?? 0}', icon: Icons.verified_rounded, color: RaPalette.emerald),
          RaKpiItem(label: 'Returned', value: '${kpis['returned'] ?? 0}', icon: Icons.reply_rounded, color: RaPalette.rose),
          RaKpiItem(label: 'Ready to Publish', value: '${kpis['ready_to_publish'] ?? 0}', icon: Icons.publish_rounded, color: RaPalette.purple),
        ]),
        const SizedBox(height: 14),

        RaResponsiveSplit(
          isWide: isWide,
          leftFlex: 8,
          rightFlex: 4,
          left: Column(
            children: [
              RaSectionCard(
                title: 'Moderation Queue (${st.moderationTotal})',
                icon: Icons.fact_check_rounded,
                trailing: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: ['ALL', 'PENDING', 'IN_REVIEW', 'APPROVED', 'RETURNED'].map((s) {
                    final active = st.moderationStatusFilter == s;
                    return ChoiceChip(
                      label: Text(s.replaceAll('_', ' ')),
                      selected: active,
                      onSelected: (_) => ref.read(resultsAssessmentProvider.notifier).loadModerationTab(statusFilter: s, page: 1),
                    );
                  }).toList(),
                ),
                child: Column(
                  children: [
                    RaBulkActionBar(
                      selectedCount: _selectedIds.length,
                      onClear: () => setState(() => _selectedIds.clear()),
                      actions: [
                        ElevatedButton.icon(
                          onPressed: _isBusy ? null : () => _runModerationAction(_selectedIds.toList(), 'FINALIZE'),
                          icon: const Icon(Icons.done_all_rounded, size: 15, color: Colors.white),
                          label: const Text('Finalize & Approve', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                          style: ElevatedButton.styleFrom(backgroundColor: RaPalette.purple, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
                        ),
                        ElevatedButton.icon(
                          onPressed: _isBusy ? null : () => _runModerationAction(_selectedIds.toList(), 'APPROVE'),
                          icon: const Icon(Icons.verified_rounded, size: 15, color: Colors.white),
                          label: const Text('Approve', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                          style: ElevatedButton.styleFrom(backgroundColor: RaPalette.emerald, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
                        ),
                        OutlinedButton.icon(
                          onPressed: _isBusy ? null : () => _runModerationAction(_selectedIds.toList(), 'REVIEW'),
                          icon: const Icon(Icons.rate_review_rounded, size: 15),
                          label: const Text('Mark In Review', style: TextStyle(fontSize: 12)),
                        ),
                        OutlinedButton.icon(
                          onPressed: _isBusy ? null : () => _runModerationAction(_selectedIds.toList(), 'RETURN', requireRemark: true),
                          icon: const Icon(Icons.reply_rounded, size: 15, color: RaPalette.amber),
                          label: const Text('Return for Correction', style: TextStyle(fontSize: 12)),
                        ),
                        OutlinedButton.icon(
                          onPressed: _isBusy ? null : () => _runModerationAction(_selectedIds.toList(), 'REJECT', requireRemark: true),
                          icon: const Icon(Icons.cancel_outlined, size: 15, color: RaPalette.rose),
                          label: const Text('Reject Submission', style: TextStyle(fontSize: 12)),
                        ),
                        OutlinedButton.icon(
                          onPressed: _isBusy ? null : () => _runModerationAction(_selectedIds.toList(), 'REOPEN'),
                          icon: const Icon(Icons.lock_open_rounded, size: 15),
                          label: const Text('Reopen / Unlock', style: TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                    RaStyledTable(
                      isEmpty: queue.isEmpty,
                      emptyMessage: 'No assessments in moderation queue match the active filters.',
                      child: ResizableDataTable(
                        showCheckboxColumn: false,
                        headingRowHeight: 42,
                        dataRowMinHeight: 48,
                        sortColumnIndex: raSortColumnIndex(
                          const [null, 'title', 'class_name', 'evaluated_count', 'class_avg', 'evaluator_name', 'moderation_status', null],
                          st.moderationSortBy,
                        ),
                        sortAscending: st.moderationSortOrder == 'asc',
                        columns: [
                          DataColumn(
                            label: Checkbox(
                              value: allVisibleSelected,
                              onChanged: (v) {
                                setState(() {
                                  if (v == true) {
                                    _selectedIds.addAll(queue.map((e) => e['id'].toString()));
                                  } else {
                                    _selectedIds.removeAll(queue.map((e) => e['id'].toString()));
                                  }
                                });
                              },
                            ),
                          ),
                          DataColumn(
                            label: const Text('Assessment'),
                            onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadModerationTab(sortBy: 'title', sortOrder: asc ? 'asc' : 'desc'),
                          ),
                          DataColumn(
                            label: const Text('Class / Subject'),
                            onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadModerationTab(sortBy: 'class_name', sortOrder: asc ? 'asc' : 'desc'),
                          ),
                          DataColumn(
                            label: const Text('Evaluated'),
                            onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadModerationTab(sortBy: 'evaluated_count', sortOrder: asc ? 'asc' : 'desc'),
                          ),
                          DataColumn(
                            label: const Text('Class Avg'),
                            onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadModerationTab(sortBy: 'class_avg', sortOrder: asc ? 'asc' : 'desc'),
                          ),
                          DataColumn(
                            label: const Text('Evaluator'),
                            onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadModerationTab(sortBy: 'evaluator_name', sortOrder: asc ? 'asc' : 'desc'),
                          ),
                          DataColumn(
                            label: const Text('Status'),
                            onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadModerationTab(sortBy: 'moderation_status', sortOrder: asc ? 'asc' : 'desc'),
                          ),
                          const DataColumn(label: Text('Actions')),
                        ],
                        rows: queue.map((q) {
                          final qid = q['id'].toString();
                          final checked = _selectedIds.contains(qid);
                          return DataRow(
                            selected: checked,
                            cells: [
                              DataCell(
                                Checkbox(
                                  value: checked,
                                  onChanged: (v) => setState(() => v == true ? _selectedIds.add(qid) : _selectedIds.remove(qid)),
                                ),
                              ),
                              DataCell(
                                InkWell(
                                  onTap: () => ref.read(resultsAssessmentProvider.notifier).selectModerationItem(qid),
                                  child: Text('${q['title']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                                ),
                              ),
                              DataCell(Text('${q['class_name']} • ${q['subject_name']}')),
                              DataCell(Text('${q['evaluated_count']} / ${q['total_students']}')),
                              DataCell(Text('${q['class_avg']} / ${q['max_marks']}')),
                              DataCell(Text('${q['evaluator_name']}')),
                              DataCell(RaStatusChip('${q['moderation_status']}')),
                              DataCell(
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    TextButton(
                                      onPressed: () {
                                        ref.read(resultsAssessmentProvider.notifier).selectAssessmentForMarking(qid);
                                        ref.read(resultsAssessmentProvider.notifier).setTab(0);
                                      },
                                      child: const Text('Inspect'),
                                    ),
                                    ElevatedButton(
                                      onPressed: _isBusy ? null : () => _runModerationAction([qid], 'APPROVE'),
                                      style: ElevatedButton.styleFrom(backgroundColor: RaPalette.emerald, padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6)),
                                      child: const Text('Approve', style: TextStyle(color: Colors.white, fontSize: 11.5)),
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
                      page: st.moderationPage,
                      pageSize: st.moderationPageSize,
                      totalCount: st.moderationTotal,
                      onPageChanged: (p) => ref.read(resultsAssessmentProvider.notifier).loadModerationTab(page: p),
                      onPageSizeChanged: (ps) => ref.read(resultsAssessmentProvider.notifier).loadModerationTab(page: 1, pageSize: ps),
                    ),
                  ],
                ),
              ),
            ],
          ),
          right: Column(
            children: [
              RaDonutCard(
                title: 'Moderation Progress',
                centerTop: '${kpis['total_assessments'] ?? 0}',
                centerBottom: 'Items',
                slices: [
                  {'label': 'Approved', 'count': kpis['approved'] ?? 0},
                  {'label': 'In Review', 'count': kpis['in_review'] ?? 0},
                  {'label': 'Pending', 'count': kpis['pending_moderation'] ?? 0},
                  {'label': 'Returned', 'count': kpis['returned'] ?? 0},
                ],
              ),
              const SizedBox(height: 12),
              RaSectionCard(
                title: 'Configured Approval Workflow',
                icon: Icons.account_tree_rounded,
                iconColor: RaPalette.purple,
                child: Column(
                  children: stages.map((s) {
                    return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(radius: 13, backgroundColor: RaPalette.primary.withValues(alpha: 0.14), child: Text('${s['order'] ?? 1}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700))),
                      title: Text('${s['label']}', style: RaFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700)),
                      subtitle: Text('${s['permissions']}', style: RaFonts.inter(fontSize: 11, color: t.textSecondary)),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
