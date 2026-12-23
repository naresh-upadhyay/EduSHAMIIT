import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../widgets/dropdowns/dropdowns.dart';
import '../../providers/ra_provider.dart';
import '../../widgets/ra_shared_components.dart';
import '../studio_api_service.dart';
import '../studio_provider.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
class StudioDataBindingTab extends ConsumerStatefulWidget {
  const StudioDataBindingTab({super.key});
  @override
  ConsumerState<StudioDataBindingTab> createState() =>
      _StudioDataBindingTabState();
}

class _StudioDataBindingTabState extends ConsumerState<StudioDataBindingTab> {
  String _groupFilter = 'ALL';
  String _search = '';
  String _sortBy = 'group';
  bool _sortAsc = true;

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(studioProvider);
    final catalog = (st.lookups['data_binding_catalog'] as List? ?? [])
        .whereType<Map>()
        .toList();
    final filtered = catalog.where((f) {
      if (_groupFilter != 'ALL' && '${f['group']}' != _groupFilter) {
        return false;
      }
      if (_search.isNotEmpty &&
          !'${f['label']}'.toLowerCase().contains(_search) &&
          !'${f['field']}'.toLowerCase().contains(_search)) {
        return false;
      }
      return true;
    }).toList();

    final groups = ['ALL', ...catalog.map((f) => '${f['group']}').toSet()];
    final boundComponents = st.currentPageComponents
        .where((c) =>
            c['data_binding'] is Map &&
            '${c['data_binding']['field'] ?? ''}'.isNotEmpty)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RaSectionCard(
          title:
              'Active Template Dynamic Data Bindings (${boundComponents.length})',
          icon: Icons.dataset_linked_rounded,
          trailing: OutlinedButton.icon(
            onPressed: () =>
                ref.read(studioProvider.notifier).refreshPreviewData(),
            icon: const Icon(Icons.refresh_rounded, size: 15),
            label: Text(st.previewUseRealStudent
                ? 'Using Real Student Data'
                : 'Using Safe Synthetic Sample'),
          ),
          child: Column(
            children: boundComponents.map((c) {
              final f = '${c['data_binding']['field']}';
              final previewVal = '${st.previewResolvedFields[f] ?? '-'}';
              return ListTile(
                dense: true,
                title: Text('${c['title']} (${c['type']})',
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 12.5)),
                subtitle: Text(
                    'Bound Key: $f  •  Formatter: ${c['data_binding']['formatter'] ?? 'none'}',
                    style: const TextStyle(fontSize: 11)),
                trailing: Chip(
                    label: Text(previewVal,
                        style: const TextStyle(
                            fontSize: 11, fontWeight: FontWeight.w600))),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 12),
        RaSectionCard(
          title:
              'EduSHAMIIT Dynamic Field Dictionary (${filtered.length} Allowlisted Fields)',
          icon: Icons.schema_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  SizedBox(
                    width: 240,
                    child: TextField(
                      onChanged: (v) =>
                          setState(() => _search = v.trim().toLowerCase()),
                      decoration: const InputDecoration(
                          isDense: true,
                          prefixIcon: Icon(Icons.search, size: 16),
                          hintText: 'Search field name or key...',
                          border: OutlineInputBorder()),
                    ),
                  ),
                  ...groups.map((g) => ChoiceChip(
                      label: Text(g, style: const TextStyle(fontSize: 11.5)),
                      selected: _groupFilter == g,
                      onSelected: (_) => setState(() => _groupFilter = g))),
                ],
              ),
              const SizedBox(height: 10),
              RaStyledTable(
                child: ResizableDataTable(
                  sortColumnIndex: raSortColumnIndex(
                    const ['group', 'label', 'field', null],
                    _sortBy,
                  ),
                  sortAscending: _sortAsc,
                  columns: [
                    DataColumn(
                      label: const Text('Module Source'),
                      onSort: (_, asc) => setState(() {
                        _sortBy = 'group';
                        _sortAsc = asc;
                      }),
                    ),
                    DataColumn(
                      label: const Text('Field Label'),
                      onSort: (_, asc) => setState(() {
                        _sortBy = 'label';
                        _sortAsc = asc;
                      }),
                    ),
                    DataColumn(
                      label: const Text('Binding Key'),
                      onSort: (_, asc) => setState(() {
                        _sortBy = 'field';
                        _sortAsc = asc;
                      }),
                    ),
                    const DataColumn(label: Text('Sample / Live Value')),
                  ],
                  rows:
                      raSortedItems(filtered, (f) => f[_sortBy] ?? '', _sortAsc)
                          .map((f) {
                    final key = '${f['field']}';
                    final liveVal =
                        '${st.previewResolvedFields[key] ?? f['sample'] ?? '-'}';
                    return DataRow(cells: [
                      DataCell(RaStatusChip('${f['group']}')),
                      DataCell(Text('${f['label']}',
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 12))),
                      DataCell(Text(key,
                          style: const TextStyle(
                              fontFamily: 'monospace', fontSize: 11.5))),
                      DataCell(Text(liveVal,
                          style: const TextStyle(
                              fontSize: 12,
                              color: RaPalette.emerald,
                              fontWeight: FontWeight.w600))),
                    ]);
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

class StudioAssignmentTab extends ConsumerStatefulWidget {
  const StudioAssignmentTab({super.key});
  @override
  ConsumerState<StudioAssignmentTab> createState() =>
      _StudioAssignmentTabState();
}

class _StudioAssignmentTabState extends ConsumerState<StudioAssignmentTab> {
  String? _templateId;
  final String _ay = '2026-27';
  String _className = 'All Classes';
  String _sectionName = 'All';
  String _department = 'All';
  final String _programme = 'All';
  String _examId = 'ALL';
  final String _assessmentTypeCode = 'ALL';
  bool _replaceConflicts = false;
  Map<String, dynamic>? _conflictPreview;
  String _assignSortBy = 'priority_score';
  bool _assignSortAsc = false;

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: isError ? RaPalette.rose : RaPalette.emerald));
  }

  Future<void> _previewConflicts() async {
    final res = await StudioApiService.instance.previewAssignmentConflicts({
      'template_id': _templateId,
      'academic_year': _ay,
      'class_name': _className,
      'section_name': _sectionName,
      if (_examId != 'ALL') 'exam_id': _examId,
      'assessment_type_code': _assessmentTypeCode,
    });
    if (mounted) setState(() => _conflictPreview = res);
  }

  Future<void> _saveAssignment() async {
    if (_templateId == null) {
      _toast('Select a template first.', isError: true);
      return;
    }
    await StudioApiService.instance.upsertAssignment({
      'template_id': _templateId,
      'academic_year': _ay,
      'class_name': _className,
      'section_name': _sectionName,
      'department_name': _department,
      'programme_name': _programme,
      if (_examId != 'ALL') 'exam_id': _examId,
      'assessment_type_code': _assessmentTypeCode,
      'replace_conflicts': _replaceConflicts,
    });
    await ref.read(studioProvider.notifier).loadAssignments();
    if (mounted) setState(() => _conflictPreview = null);
    _toast('Template assignment rule activated with priority resolution!');
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(studioProvider);
    final raOpts = ref.watch(resultsAssessmentProvider).filterOptions;
    final tpls = st.templates;
    if (_templateId == null && tpls.isNotEmpty) {
      _templateId = '${st.activeTemplate?['id'] ?? tpls.first['id']}';
    }
    final depts = [
      'All',
      ...(st.lookups['departments'] as List? ?? [])
          .map((e) => e is Map ? '${e['name'] ?? e['value_name'] ?? ''}' : '$e')
          .where((s) => s.isNotEmpty)
    ];
    final exams =
        (st.lookups['exams'] as List? ?? []).whereType<Map>().toList();
    final isWide = MediaQuery.of(context).size.width >= 1020;

    return RaResponsiveSplit(
      isWide: isWide,
      leftFlex: 5,
      rightFlex: 7,
      left: RaSectionCard(
        title: 'Assign Template to Scope & Priority',
        icon: Icons.assignment_turned_in_rounded,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (tpls.isNotEmpty)
              AppSearchableDropdown<String>(
                label: 'Target Template *',
                value: _templateId ?? '${tpls.first['id']}',
                items: tpls.map((t) => '${t['id']}').toList(),
                itemLabel: (id) =>
                    '${tpls.where((e) => '${e['id']}' == id).firstOrNull?['template_name'] ?? id}',
                onChanged: (v) => setState(() => _templateId = v),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: AppSearchableDropdown<String>(
                    label: 'Class',
                    value: _className,
                    items: [
                      'All Classes',
                      ...raOpts.classes
                          .map((c) => c.label)
                          .where((c) => c != 'All Classes')
                    ],
                    itemLabel: (v) => v,
                    onChanged: (v) => setState(() {
                      _className = v ?? 'All Classes';
                      _sectionName = 'All';
                    }),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: AppSearchableDropdown<String>(
                    label: 'Section',
                    value: _sectionName,
                    items: [
                      'All',
                      ...raOpts.sections
                          .where((s) =>
                              _className == 'All Classes' ||
                              s.extra == _className ||
                              s.extra == null)
                          .map((s) => s.label)
                          .toSet()
                    ],
                    itemLabel: (v) => v,
                    onChanged: (v) => setState(() => _sectionName = v ?? 'All'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: AppSearchableDropdown<String>(
                    label: 'Department / Faculty',
                    value: depts.contains(_department) ? _department : 'All',
                    items: depts.toSet().toList(),
                    itemLabel: (v) => v,
                    onChanged: (v) => setState(() => _department = v ?? 'All'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: AppSearchableDropdown<String>(
                    label: 'Specific Exam (Highest Priority)',
                    value: _examId,
                    items: ['ALL', ...exams.map((e) => '${e['code']}')],
                    itemLabel: (id) => id == 'ALL'
                        ? 'All Exams'
                        : '${exams.where((e) => '${e['code']}' == id).firstOrNull?['label'] ?? id}',
                    onChanged: (v) => setState(() => _examId = v ?? 'ALL'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Replace Existing Conflicting Assignments'),
              value: _replaceConflicts,
              onChanged: (v) => setState(() => _replaceConflicts = v),
            ),
            const SizedBox(height: 8),
            if (_conflictPreview != null)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                    color: RaPalette.amber.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: RaPalette.amber)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        'Impact Preview: ${_conflictPreview!['affected_students']} student(s) across ${_conflictPreview!['affected_classes']} class(es)',
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 12)),
                    Text(
                        'Existing conflicting rules: ${(_conflictPreview!['conflicts'] as List? ?? []).length}',
                        style: const TextStyle(fontSize: 11.5)),
                    Text('${_conflictPreview!['historical_note']}',
                        style: const TextStyle(
                            fontSize: 11, fontStyle: FontStyle.italic)),
                  ],
                ),
              ),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                    onPressed: _previewConflicts,
                    icon: const Icon(Icons.preview_outlined, size: 15),
                    label: const Text('Preview Impact & Conflicts')),
                ElevatedButton.icon(
                  onPressed: _saveAssignment,
                  icon: const Icon(Icons.check_circle_outline,
                      size: 15, color: Colors.white),
                  label: const Text('Assign Template',
                      style: TextStyle(color: Colors.white)),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: RaPalette.primary),
                ),
              ],
            ),
          ],
        ),
      ),
      right: RaSectionCard(
        title: 'Active Template Assignments (${st.assignments.length})',
        icon: Icons.rule_folder_rounded,
        child: st.assignments.isEmpty
            ? const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                    'No explicit overrides yet — institute Default Template applies automatically.'))
            : RaStyledTable(
                child: ResizableDataTable(
                  sortColumnIndex: raSortColumnIndex(
                    const [
                      'template_name',
                      'class_name',
                      'exam_title',
                      'priority_score',
                      null
                    ],
                    _assignSortBy,
                  ),
                  sortAscending: _assignSortAsc,
                  columns: [
                    DataColumn(
                      label: const Text('Template'),
                      onSort: (_, asc) {
                        setState(() {
                          _assignSortBy = 'template_name';
                          _assignSortAsc = asc;
                        });
                        ref.read(studioProvider.notifier).loadAssignments(
                            sortBy: 'template_name',
                            sortOrder: asc ? 'asc' : 'desc');
                      },
                    ),
                    DataColumn(
                      label: const Text('Class / Sec'),
                      onSort: (_, asc) {
                        setState(() {
                          _assignSortBy = 'class_name';
                          _assignSortAsc = asc;
                        });
                        ref.read(studioProvider.notifier).loadAssignments(
                            sortBy: 'class_name',
                            sortOrder: asc ? 'asc' : 'desc');
                      },
                    ),
                    DataColumn(
                      label: const Text('Exam Scope'),
                      onSort: (_, asc) {
                        setState(() {
                          _assignSortBy = 'exam_title';
                          _assignSortAsc = asc;
                        });
                        ref.read(studioProvider.notifier).loadAssignments(
                            sortBy: 'exam_title',
                            sortOrder: asc ? 'asc' : 'desc');
                      },
                    ),
                    DataColumn(
                      label: const Text('Priority'),
                      onSort: (_, asc) {
                        setState(() {
                          _assignSortBy = 'priority_score';
                          _assignSortAsc = asc;
                        });
                        ref.read(studioProvider.notifier).loadAssignments(
                            sortBy: 'priority_score',
                            sortOrder: asc ? 'asc' : 'desc');
                      },
                    ),
                    const DataColumn(label: Text('Action')),
                  ],
                  rows: st.assignments.map((a) {
                    return DataRow(cells: [
                      DataCell(Text('${a['template_name']}',
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 12))),
                      DataCell(Text('${a['class_name']} • ${a['section_name']}',
                          style: const TextStyle(fontSize: 12))),
                      DataCell(Text('${a['exam_title'] ?? 'All Exams'}',
                          style: const TextStyle(fontSize: 12))),
                      DataCell(RaStatusChip('P${a['priority_score'] ?? 10}')),
                      DataCell(IconButton(
                        tooltip: 'Unassign',
                        onPressed: () async {
                          await StudioApiService.instance
                              .deleteAssignment('${a['id']}');
                          await ref
                              .read(studioProvider.notifier)
                              .loadAssignments();
                          _toast('Assignment removed.');
                        },
                        icon: const Icon(Icons.delete_outline,
                            color: RaPalette.rose, size: 17),
                      )),
                    ]);
                  }).toList(),
                ),
              ),
      ),
    );
  }
}
