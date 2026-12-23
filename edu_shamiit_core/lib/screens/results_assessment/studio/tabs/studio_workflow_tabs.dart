import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../widgets/dropdowns/dropdowns.dart';
import '../../widgets/ra_shared_components.dart';
import '../studio_api_service.dart';
import '../studio_provider.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
class StudioVersionHistoryTab extends ConsumerStatefulWidget {
  const StudioVersionHistoryTab({super.key});
  @override
  ConsumerState<StudioVersionHistoryTab> createState() => _StudioVersionHistoryTabState();
}

class _StudioVersionHistoryTabState extends ConsumerState<StudioVersionHistoryTab> {
  int? _v1;
  int? _v2;
  Map<String, dynamic>? _diff;
  String _revSortBy = 'version_no';
  bool _revSortAsc = false;

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), backgroundColor: isError ? RaPalette.rose : RaPalette.emerald));
  }

  Future<void> _compare(String templateId) async {
    if (_v1 == null || _v2 == null) return;
    final res = await StudioApiService.instance.compareVersions(templateId, _v1!, _v2!);
    if (mounted) setState(() => _diff = res);
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(studioProvider);
    final tpl = st.activeTemplate;
    final versions = st.activeVersions;
    if (tpl == null) {
      return const RaSectionCard(
        title: 'Version History',
        icon: Icons.history_rounded,
        child: Padding(padding: EdgeInsets.all(20), child: Text('Select a template in Library or Builder to inspect its version history.')),
      );
    }

    final vNums = versions.map((v) => int.tryParse('${v['version_no'] ?? 1}') ?? 1).toList();
    if (_v2 == null && vNums.isNotEmpty) _v2 = vNums.first;
    if (_v1 == null && vNums.length > 1) _v1 = vNums[1];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (vNums.length >= 2)
          RaSectionCard(
            title: 'Visual Version Diff Comparator — ${tpl['template_name']}',
            icon: Icons.compare_arrows_rounded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 160,
                      child: AppSearchableDropdown<int>(
                        label: 'Base Version',
                        value: _v1 ?? vNums.last,
                        items: vNums,
                        itemLabel: (v) => 'Version v$v',
                        onChanged: (v) => setState(() => _v1 = v),
                      ),
                    ),
                    SizedBox(
                      width: 160,
                      child: AppSearchableDropdown<int>(
                        label: 'Target Version',
                        value: _v2 ?? vNums.first,
                        items: vNums,
                        itemLabel: (v) => 'Version v$v',
                        onChanged: (v) => setState(() => _v2 = v),
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: () => _compare('${tpl['id']}'),
                      icon: const Icon(Icons.difference_outlined, size: 15, color: Colors.white),
                      label: const Text('Compare Versions', style: TextStyle(color: Colors.white)),
                      style: ElevatedButton.styleFrom(backgroundColor: RaPalette.purple),
                    ),
                  ],
                ),
                if (_diff != null) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      _diffBadge('Added', _diff!['added_components'] as List? ?? [], RaPalette.emerald),
                      _diffBadge('Removed', _diff!['removed_components'] as List? ?? [], RaPalette.rose),
                      _diffBadge('Style Modified', _diff!['style_modified'] as List? ?? [], RaPalette.primary),
                      _diffBadge('Binding Modified', _diff!['binding_modified'] as List? ?? [], RaPalette.purple),
                      _diffBadge('Conditions Changed', _diff!['conditions_modified'] as List? ?? [], RaPalette.amber),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Page Settings Changed: ${_diff!['page_settings_changed']}  •  Theme Changed: ${_diff!['theme_changed']}',
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                  ),
                ],
              ],
            ),
          ),
        const SizedBox(height: 12),

        RaSectionCard(
          title: 'Revision Timeline (${versions.length} versions) — Published Student Documents Remain Immutable',
          icon: Icons.history_edu_rounded,
          child: versions.isEmpty
              ? const Text('No saved revisions yet.')
              : RaStyledTable(
                  child: ResizableDataTable(
                    sortColumnIndex: raSortColumnIndex(
                      const ['version_no', 'approval_status', 'change_summary', 'created_at', null],
                      _revSortBy,
                    ),
                    sortAscending: _revSortAsc,
                    columns: [
                      DataColumn(
                        label: const Text('Version'),
                        onSort: (_, asc) => setState(() {
                          _revSortBy = 'version_no';
                          _revSortAsc = asc;
                        }),
                      ),
                      DataColumn(
                        label: const Text('Status'),
                        onSort: (_, asc) => setState(() {
                          _revSortBy = 'approval_status';
                          _revSortAsc = asc;
                        }),
                      ),
                      DataColumn(
                        label: const Text('Change Summary'),
                        onSort: (_, asc) => setState(() {
                          _revSortBy = 'change_summary';
                          _revSortAsc = asc;
                        }),
                      ),
                      DataColumn(
                        label: const Text('Saved At'),
                        onSort: (_, asc) => setState(() {
                          _revSortBy = 'created_at';
                          _revSortAsc = asc;
                        }),
                      ),
                      const DataColumn(label: Text('Actions')),
                    ],
                    rows: raSortedItems(versions, (v) => v[_revSortBy] ?? '', _revSortAsc).map((v) {
                      final vNo = int.tryParse('${v['version_no'] ?? 1}') ?? 1;
                      return DataRow(cells: [
                        DataCell(RaStatusChip('${v['version_label'] ?? 'v$vNo'}')),
                        DataCell(RaStatusChip('${v['approval_status'] ?? 'DRAFT'}')),
                        DataCell(Text('${v['change_summary'] ?? 'Template update'}', style: const TextStyle(fontSize: 12))),
                        DataCell(Text('${v['created_at']}'.split('.').first.replaceAll('T', ' '), style: const TextStyle(fontSize: 11.5))),
                        DataCell(Wrap(
                          spacing: 6,
                          children: [
                            OutlinedButton(
                              onPressed: () async {
                                await StudioApiService.instance.restoreVersion('${tpl['id']}', vNo);
                                await ref.read(studioProvider.notifier).openTemplateInBuilder('${tpl['id']}', switchToBuilderTab: false);
                                _toast('Restored v$vNo as new draft revision cleanly.');
                              },
                              child: const Text('Restore', style: TextStyle(fontSize: 11.5)),
                            ),
                            OutlinedButton(
                              onPressed: () async {
                                await StudioApiService.instance.duplicateTemplate('${tpl['id']}', newName: '${tpl['template_name']} v$vNo Copy');
                                await ref.read(studioProvider.notifier).loadTemplates();
                                _toast('Created standalone copy from version history.');
                              },
                              child: const Text('Duplicate', style: TextStyle(fontSize: 11.5)),
                            ),
                          ],
                        )),
                      ]);
                    }).toList(),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _diffBadge(String label, List items, Color col) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(color: col.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8), border: Border.all(color: col.withValues(alpha: 0.35))),
        child: Text('$label (${items.length}): ${items.isEmpty ? 'None' : items.join(', ')}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: col)),
      );
}

class StudioApprovalPublishingTab extends ConsumerStatefulWidget {
  const StudioApprovalPublishingTab({super.key});
  @override
  ConsumerState<StudioApprovalPublishingTab> createState() => _StudioApprovalPublishingTabState();
}

class _StudioApprovalPublishingTabState extends ConsumerState<StudioApprovalPublishingTab> {
  final _commentCtrl = TextEditingController();
  Map<String, dynamic>? _validation;

  @override
  void dispose() {
    _commentCtrl.dispose();
    super.dispose();
  }

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), backgroundColor: isError ? RaPalette.rose : RaPalette.emerald));
  }

  Future<void> _runValidation(String tid) async {
    final res = await StudioApiService.instance.validateTemplate(tid);
    if (mounted) setState(() => _validation = res);
  }

  Future<void> _doAction(String tid, String action) async {
    try {
      final res = await StudioApiService.instance.approvalAction(tid, action, comments: _commentCtrl.text.trim());
      _commentCtrl.clear();
      if (res['validation'] is Map && mounted) {
        setState(() => _validation = Map<String, dynamic>.from(res['validation'] as Map));
      }
      await ref.read(studioProvider.notifier).openTemplateInBuilder(tid, switchToBuilderTab: false);
      await ref.read(studioProvider.notifier).loadTemplates();
      _toast('Workflow action $action completed cleanly.');
    } catch (e) {
      _toast(e.toString(), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(studioProvider);
    final tpl = st.activeTemplate;
    if (tpl == null) {
      return const RaSectionCard(
        title: 'Approval & Publishing Workflow',
        icon: Icons.verified_outlined,
        child: Padding(padding: EdgeInsets.all(20), child: Text('Select a template first to review validation & approval workflow.')),
      );
    }
    final tid = '${tpl['id']}';
    if (_validation == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _runValidation(tid));
    }

    final passed = _validation?['passed'] == true;
    final errors = (_validation?['errors'] as List? ?? []).whereType<Map>().toList();
    final warnings = (_validation?['warnings'] as List? ?? []).whereType<Map>().toList();
    final approvals = st.activeApprovals;
    final isWide = MediaQuery.of(context).size.width >= 1000;

    return RaResponsiveSplit(
      isWide: isWide,
      leftFlex: 6,
      rightFlex: 6,
      left: RaSectionCard(
        title: 'Preflight Validation & Workflow Control (${tpl['approval_status'] ?? 'DRAFT'})',
        icon: Icons.verified_user_rounded,
        trailing: OutlinedButton.icon(onPressed: () => _runValidation(tid), icon: const Icon(Icons.fact_check_outlined, size: 15), label: const Text('Re-Validate')),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: (passed ? RaPalette.emerald : RaPalette.rose).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: passed ? RaPalette.emerald : RaPalette.rose),
              ),
              child: Text(
                passed
                    ? 'Preflight Passed (${_validation?['checked_components'] ?? 0} components across ${_validation?['pages_count'] ?? 1} page(s), ${warnings.length} advisory warning(s)).'
                    : 'Preflight Blocked (${errors.length} error(s) must be fixed before Publishing).',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: passed ? RaPalette.emerald : RaPalette.rose),
              ),
            ),
            const SizedBox(height: 8),
            ...errors.map((e) => Text('• ERROR: ${e['message']}', style: const TextStyle(fontSize: 11.5, color: RaPalette.rose, fontWeight: FontWeight.w600))),
            ...warnings.map((w) => Text('• ADVISORY: ${w['message']}', style: const TextStyle(fontSize: 11.5, color: RaPalette.amber))),
            const SizedBox(height: 12),

            TextField(
              controller: _commentCtrl,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Reviewer Comments / Reason (Required for Request Changes & Reject)', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(onPressed: () => _doAction(tid, 'SUBMIT'), child: const Text('Submit for Review')),
                OutlinedButton(onPressed: () => _doAction(tid, 'START_REVIEW'), child: const Text('Start Review')),
                OutlinedButton(onPressed: () => _doAction(tid, 'REQUEST_CHANGES'), child: const Text('Request Changes')),
                OutlinedButton(onPressed: () => _doAction(tid, 'REJECT'), child: const Text('Reject', style: TextStyle(color: RaPalette.rose))),
                ElevatedButton(onPressed: () => _doAction(tid, 'APPROVE'), style: ElevatedButton.styleFrom(backgroundColor: RaPalette.primary), child: const Text('Approve', style: TextStyle(color: Colors.white))),
                ElevatedButton(
                  onPressed: passed ? () => _doAction(tid, 'PUBLISH') : null,
                  style: ElevatedButton.styleFrom(backgroundColor: RaPalette.emerald),
                  child: const Text('Publish Template', style: TextStyle(color: Colors.white)),
                ),
                OutlinedButton(onPressed: () => _doAction(tid, 'UNPUBLISH'), child: const Text('Unpublish')),
                OutlinedButton(onPressed: () => _doAction(tid, 'ARCHIVE'), child: const Text('Archive')),
              ],
            ),
          ],
        ),
      ),
      right: RaSectionCard(
        title: 'Approval Audit Trail & Review Notes (${approvals.length})',
        icon: Icons.forum_outlined,
        child: approvals.isEmpty
            ? const Padding(padding: EdgeInsets.all(16), child: Text('No workflow review actions recorded yet for this template.'))
            : Column(
                children: approvals.map((a) {
                  return ListTile(
                    dense: true,
                    leading: RaStatusChip('${a['action']}'),
                    title: Text('${a['actor_name']} (${a['actor_role']})  •  v${a['version_no']}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    subtitle: Text('${a['comments'] ?? 'Status -> ${a['to_status']}'} • ${'${a['created_at']}'.split('.').first.replaceAll('T', ' ')}', style: const TextStyle(fontSize: 11.5)),
                  );
                }).toList(),
              ),
      ),
    );
  }
}
