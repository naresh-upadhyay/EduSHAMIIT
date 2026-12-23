import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/ra_provider.dart';
import '../services/ra_api_service.dart';
import '../widgets/ra_shared_components.dart';
import '../../../utils/date_formatter.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
class RaPublishResultsTab extends ConsumerStatefulWidget {
  const RaPublishResultsTab({super.key});

  @override
  ConsumerState<RaPublishResultsTab> createState() =>
      _RaPublishResultsTabState();
}

class _RaPublishResultsTabState extends ConsumerState<RaPublishResultsTab> {
  int _wizardStep = 2; // 0..3 matching 4-step workflow bar
  String _publishScope = 'ALL';
  bool _visStudents = true;
  bool _visParents = true;
  final bool _visTeachers = false;
  bool _itemMarks = true;
  bool _itemGrades = true;
  bool _itemRank = true;
  final bool _itemRemarks = true;
  final bool _itemAttendance = true;
  bool _notifyStudents = true;
  bool _notifyParents = true;
  bool _lockMarksAfter = true;
  bool _isScheduled = false;
  DateTime _scheduledDate = DateTime.now().add(const Duration(days: 1));
  final TextEditingController _customMsgCtrl = TextEditingController();
  bool _isPublishing = false;
  String _previewSortBy = 'percentage';
  bool _previewSortAsc = false;

  @override
  void dispose() {
    _customMsgCtrl.dispose();
    super.dispose();
  }

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(msg),
          backgroundColor: isError ? RaPalette.rose : RaPalette.emerald),
    );
  }

  Future<void> _publishNowOrScheduled() async {
    final st = ref.read(resultsAssessmentProvider);
    setState(() => _isPublishing = true);
    try {
      final cls = st.className == 'All Classes' ? null : st.className;
      final res = await RaApiService.instance.publishResults({
        'academic_year': st.academicYear,
        'term_code': st.termCode == 'ALL' ? 'TERM_1' : st.termCode,
        'assessment_type_code': st.assessmentTypeCode == 'ALL'
            ? 'TERM_EXAM'
            : st.assessmentTypeCode,
        'class_name': cls,
        'publish_scope': _publishScope,
        'visibility_config': {
          'students': _visStudents,
          'parents': _visParents,
          'teachers': _visTeachers
        },
        'publish_items_config': {
          'marks': _itemMarks,
          'grades': _itemGrades,
          'rank': _itemRank,
          'remarks': _itemRemarks,
          'attendance': _itemAttendance,
          'lock_marks': _lockMarksAfter,
        },
        'notification_config': {
          'notify_students': _notifyStudents,
          'notify_parents': _notifyParents,
          'custom_message': _customMsgCtrl.text.trim(),
        },
        'is_scheduled': _isScheduled,
        'scheduled_at': _isScheduled ? _scheduledDate.toIso8601String() : null,
        'idempotency_key':
            '${st.academicYear}_${st.termCode}_${cls ?? 'ALL'}_${DateTime.now().millisecondsSinceEpoch ~/ 5000}',
      });
      _toast(_isScheduled
          ? 'Scheduled publication batch ${res['publication_code']} cleanly!'
          : 'Published ${res['published_count']} student results (${res['publication_code']})!');
      setState(() => _wizardStep = 3);
      await ref.read(resultsAssessmentProvider.notifier).loadPublishTab();
    } catch (e) {
      _toast(e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _isPublishing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(resultsAssessmentProvider);
    final t = RaThemeColors.of(context);
    final val = st.publicationValidation;
    final checks = (val['checks'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final preview = (val['preview_top5'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final batches = st.publicationBatches;
    final kpis = st.publicationKpis;
    final canPublish = val['can_publish'] == true;
    final isWide = MediaQuery.of(context).size.width >= 1060;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 4-Step Guided Publication Banner
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
              color: t.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: t.border)),
          child: Wrap(
            spacing: 16,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            children: [
              _StepNode(
                  num: '1',
                  title: 'Select Exam & Classes',
                  active: _wizardStep >= 0,
                  done: _wizardStep > 0,
                  onTap: () => setState(() => _wizardStep = 0)),
              _StepNode(
                  num: '2',
                  title: 'Review & Verify',
                  active: _wizardStep >= 1,
                  done: _wizardStep > 1,
                  onTap: () => setState(() => _wizardStep = 1)),
              _StepNode(
                  num: '3',
                  title: 'Publish Settings',
                  active: _wizardStep >= 2,
                  done: _wizardStep > 2,
                  onTap: () => setState(() => _wizardStep = 2)),
              _StepNode(
                  num: '4',
                  title: 'Confirm & Publish',
                  active: _wizardStep >= 3,
                  done: _wizardStep == 3,
                  onTap: () => setState(() => _wizardStep = 3)),
            ],
          ),
        ),
        const SizedBox(height: 14),

        RaKpiStrip(items: [
          RaKpiItem(
              label: 'Evaluated Ready',
              value: '${val['evaluated_students'] ?? 0}',
              icon: Icons.verified_user_rounded,
              color: RaPalette.emerald),
          RaKpiItem(
              label: 'Pending Publication',
              value: '${kpis['pending_publication'] ?? 0}',
              icon: Icons.pending_rounded,
              color: RaPalette.amber),
          RaKpiItem(
              label: 'Scheduled',
              value: '${kpis['scheduled_publications'] ?? 0}',
              icon: Icons.schedule_send_rounded,
              color: RaPalette.primary),
          RaKpiItem(
              label: 'Published Batches',
              value: '${kpis['published_batches'] ?? 0}',
              icon: Icons.campaign_rounded,
              color: RaPalette.purple),
          RaKpiItem(
              label: 'Revised Results',
              value: '${kpis['revised_results'] ?? 0}',
              icon: Icons.history_edu_rounded,
              color: RaPalette.indigo),
        ]),
        const SizedBox(height: 14),

        RaResponsiveSplit(
          isWide: isWide,
          leftFlex: 6,
          rightFlex: 6,
          left: Column(
            children: [
              RaSectionCard(
                title: 'Result Preview (Top 5 Students)',
                icon: Icons.preview_rounded,
                trailing: TextButton(
                  onPressed: () =>
                      ref.read(resultsAssessmentProvider.notifier).setTab(1),
                  child: const Text('View Full Registry →'),
                ),
                child: RaStyledTable(
                  isEmpty: preview.isEmpty,
                  emptyMessage:
                      'No calculated results ready in this scope. Run calculation first.',
                  child: ResizableDataTable(
                    headingRowHeight: 38,
                    dataRowMinHeight: 42,
                    sortColumnIndex: raSortColumnIndex(
                      const [
                        'admission_number',
                        'student_name',
                        'total_obtained',
                        'percentage',
                        'grade',
                        'result_status'
                      ],
                      _previewSortBy,
                    ),
                    sortAscending: _previewSortAsc,
                    columns: [
                      DataColumn(
                        label: const Text('Adm No.'),
                        onSort: (_, asc) => setState(() {
                          _previewSortBy = 'admission_number';
                          _previewSortAsc = asc;
                        }),
                      ),
                      DataColumn(
                        label: const Text('Student Name'),
                        onSort: (_, asc) => setState(() {
                          _previewSortBy = 'student_name';
                          _previewSortAsc = asc;
                        }),
                      ),
                      DataColumn(
                        label: const Text('Marks'),
                        onSort: (_, asc) => setState(() {
                          _previewSortBy = 'total_obtained';
                          _previewSortAsc = asc;
                        }),
                      ),
                      DataColumn(
                        label: const Text('%'),
                        onSort: (_, asc) => setState(() {
                          _previewSortBy = 'percentage';
                          _previewSortAsc = asc;
                        }),
                      ),
                      DataColumn(
                        label: const Text('Grade'),
                        onSort: (_, asc) => setState(() {
                          _previewSortBy = 'grade';
                          _previewSortAsc = asc;
                        }),
                      ),
                      DataColumn(
                        label: const Text('Result'),
                        onSort: (_, asc) => setState(() {
                          _previewSortBy = 'result_status';
                          _previewSortAsc = asc;
                        }),
                      ),
                    ],
                    rows: raSortedItems(preview, (p) => p[_previewSortBy] ?? '',
                            _previewSortAsc)
                        .map((p) {
                      return DataRow(cells: [
                        DataCell(Text('${p['admission_number']}')),
                        DataCell(Text('${p['student_name']}',
                            style:
                                const TextStyle(fontWeight: FontWeight.w600))),
                        DataCell(
                            Text('${p['total_obtained']} / ${p['total_max']}')),
                        DataCell(Text('${p['percentage']}%',
                            style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                color: RaPalette.primary))),
                        DataCell(RaStatusChip('${p['grade']}')),
                        DataCell(RaStatusChip('${p['result_status']}')),
                      ]);
                    }).toList(),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              RaSectionCard(
                title: 'Notification & Schedule Controls',
                icon: Icons.notifications_active_outlined,
                iconColor: RaPalette.purple,
                child: Column(
                  children: [
                    SwitchListTile(
                        dense: true,
                        title: const Text('Notify Students (In-App / Portal)'),
                        value: _notifyStudents,
                        onChanged: (v) => setState(() => _notifyStudents = v)),
                    SwitchListTile(
                        dense: true,
                        title: const Text('Notify Parents / Guardians'),
                        value: _notifyParents,
                        onChanged: (v) => setState(() => _notifyParents = v)),
                    SwitchListTile(
                        dense: true,
                        title: const Text(
                            'Lock Marks After Publishing (Recommended)'),
                        value: _lockMarksAfter,
                        onChanged: (v) => setState(() => _lockMarksAfter = v)),
                    const Divider(),
                    Row(
                      children: [
                        Expanded(
                          child: RadioListTile<bool>(
                            dense: true,
                            title: const Text('Publish Now'),
                            value: false,
                            groupValue: _isScheduled,
                            onChanged: (v) =>
                                setState(() => _isScheduled = v ?? false),
                          ),
                        ),
                        Expanded(
                          child: RadioListTile<bool>(
                            dense: true,
                            title: const Text('Schedule for Later'),
                            value: true,
                            groupValue: _isScheduled,
                            onChanged: (v) =>
                                setState(() => _isScheduled = v ?? true),
                          ),
                        ),
                      ],
                    ),
                    if (_isScheduled)
                      ListTile(
                        dense: true,
                        leading:
                            const Icon(Icons.calendar_today_rounded, size: 18),
                        title: Text(
                            'Scheduled Release: ${DateFormatter.formatDateTime(_scheduledDate)}'),
                        trailing: OutlinedButton(
                          onPressed: () async {
                            final d = await showDatePicker(
                                context: context,
                                firstDate: DateTime.now(),
                                lastDate: DateTime.now()
                                    .add(const Duration(days: 365)),
                                initialDate: _scheduledDate);
                            if (d != null) {
                              setState(() => _scheduledDate =
                                  DateTime(d.year, d.month, d.day, 10, 0));
                            }
                          },
                          child: const Text('Pick Date'),
                        ),
                      ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _customMsgCtrl,
                      decoration: const InputDecoration(
                          labelText: 'Optional Custom Publication Message',
                          border: OutlineInputBorder(),
                          isDense: true),
                    ),
                  ],
                ),
              ),
            ],
          ),
          right: Column(
            children: [
              RaSectionCard(
                title: 'Pre-Publish Blocking Validation Checks',
                icon: Icons.rule_folder_rounded,
                iconColor: canPublish ? RaPalette.emerald : RaPalette.amber,
                trailing: OutlinedButton.icon(
                  onPressed: () => ref
                      .read(resultsAssessmentProvider.notifier)
                      .loadPublishTab(),
                  icon: const Icon(Icons.refresh_rounded, size: 15),
                  label: const Text('Recheck'),
                ),
                child: Column(
                  children: [
                    ...checks.map((c) {
                      final ok = c['passed'] == true;
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                            ok
                                ? Icons.check_circle_rounded
                                : Icons.warning_amber_rounded,
                            color: ok ? RaPalette.emerald : RaPalette.amber,
                            size: 20),
                        title: Text('${c['label']}',
                            style: RaFonts.inter(
                                fontSize: 12.5, fontWeight: FontWeight.w600)),
                        subtitle: c['detail'] != null
                            ? Text('${c['detail']}',
                                style: RaFonts.inter(
                                    fontSize: 11, color: t.textMuted))
                            : null,
                      );
                    }),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: _isPublishing || !canPublish
                            ? null
                            : _publishNowOrScheduled,
                        icon:
                            const Icon(Icons.send_rounded, color: Colors.white),
                        label: Text(
                            _isScheduled
                                ? 'Schedule Result Publication'
                                : 'Publish Results Now',
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                              canPublish ? RaPalette.primary : t.textMuted,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              RaSectionCard(
                title: 'Publication Visibility & Scope',
                icon: Icons.tune_rounded,
                child: Column(
                  children: [
                    Wrap(
                      spacing: 10,
                      children: [
                        ChoiceChip(
                            label: const Text('All Students'),
                            selected: _publishScope == 'ALL',
                            onSelected: (_) =>
                                setState(() => _publishScope = 'ALL')),
                        ChoiceChip(
                            label: const Text('Only Evaluated'),
                            selected: _publishScope == 'EVALUATED_ONLY',
                            onSelected: (_) => setState(
                                () => _publishScope = 'EVALUATED_ONLY')),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 12,
                      runSpacing: 6,
                      children: [
                        FilterChip(
                            label: const Text('Students Portal'),
                            selected: _visStudents,
                            onSelected: (v) =>
                                setState(() => _visStudents = v)),
                        FilterChip(
                            label: const Text('Parents Portal'),
                            selected: _visParents,
                            onSelected: (v) => setState(() => _visParents = v)),
                        FilterChip(
                            label: const Text('Show Marks'),
                            selected: _itemMarks,
                            onSelected: (v) => setState(() => _itemMarks = v)),
                        FilterChip(
                            label: const Text('Show Grades'),
                            selected: _itemGrades,
                            onSelected: (v) => setState(() => _itemGrades = v)),
                        FilterChip(
                            label: const Text('Show Class Rank'),
                            selected: _itemRank,
                            onSelected: (v) => setState(() => _itemRank = v)),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              RaSectionCard(
                title:
                    'Publication Batches History (${st.publicationBatchesTotal})',
                icon: Icons.history_rounded,
                child: Column(
                  children: [
                    RaStyledTable(
                      isEmpty: batches.isEmpty,
                      emptyMessage: 'No publication batches recorded yet.',
                      child: ResizableDataTable(
                        headingRowHeight: 38,
                        dataRowMinHeight: 44,
                        sortColumnIndex: raSortColumnIndex(
                          const [
                            'publication_code',
                            'published_count',
                            'status',
                            null
                          ],
                          st.publicationBatchesSortBy,
                        ),
                        sortAscending: st.publicationBatchesSortOrder == 'asc',
                        columns: [
                          DataColumn(
                            label: const Text('Code / Batch'),
                            onSort: (_, asc) => ref
                                .read(resultsAssessmentProvider.notifier)
                                .loadPublishTab(
                                    sortBy: 'publication_code',
                                    sortOrder: asc ? 'asc' : 'desc'),
                          ),
                          DataColumn(
                            label: const Text('Students'),
                            onSort: (_, asc) => ref
                                .read(resultsAssessmentProvider.notifier)
                                .loadPublishTab(
                                    sortBy: 'published_count',
                                    sortOrder: asc ? 'asc' : 'desc'),
                          ),
                          DataColumn(
                            label: const Text('Status'),
                            onSort: (_, asc) => ref
                                .read(resultsAssessmentProvider.notifier)
                                .loadPublishTab(
                                    sortBy: 'status',
                                    sortOrder: asc ? 'asc' : 'desc'),
                          ),
                          const DataColumn(label: Text('Actions')),
                        ],
                        rows: batches.map((b) {
                          final bid = b['id'].toString();
                          final status = (b['status'] ?? '').toString();
                          return DataRow(cells: [
                            DataCell(
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text('${b['publication_code']}',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 12)),
                                  Text('${b['title']}',
                                      style: TextStyle(
                                          fontSize: 11,
                                          color: t.textSecondary)),
                                ],
                              ),
                            ),
                            DataCell(Text(
                                '${b['published_count']} / ${b['total_students']}')),
                            DataCell(RaStatusChip(status)),
                            DataCell(
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (status == 'SCHEDULED')
                                    IconButton(
                                      tooltip: 'Publish Now',
                                      icon: const Icon(Icons.publish_rounded,
                                          size: 17, color: RaPalette.emerald),
                                      onPressed: () async {
                                        await RaApiService.instance
                                            .managePublicationBatch(
                                                bid, 'PUBLISH_NOW');
                                        _toast('Published batch');
                                        await ref
                                            .read(resultsAssessmentProvider
                                                .notifier)
                                            .loadPublishTab();
                                      },
                                    ),
                                  if (status == 'SCHEDULED')
                                    IconButton(
                                      tooltip: 'Cancel Scheduled',
                                      icon: const Icon(Icons.cancel_outlined,
                                          size: 17, color: RaPalette.rose),
                                      onPressed: () async {
                                        await RaApiService.instance
                                            .managePublicationBatch(
                                                bid, 'CANCEL');
                                        await ref
                                            .read(resultsAssessmentProvider
                                                .notifier)
                                            .loadPublishTab();
                                      },
                                    ),
                                  if (status == 'PUBLISHED')
                                    IconButton(
                                      tooltip: 'Revoke Access',
                                      icon: const Icon(Icons.lock_reset_rounded,
                                          size: 17, color: RaPalette.amber),
                                      onPressed: () async {
                                        await RaApiService.instance
                                            .managePublicationBatch(
                                                bid, 'REVOKE');
                                        _toast('Revoked batch $bid');
                                        await ref
                                            .read(resultsAssessmentProvider
                                                .notifier)
                                            .loadPublishTab();
                                      },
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
                      page: st.publicationBatchesPage,
                      pageSize: st.publicationBatchesPageSize,
                      totalCount: st.publicationBatchesTotal,
                      onPageChanged: (p) => ref
                          .read(resultsAssessmentProvider.notifier)
                          .loadPublishTab(batchesPage: p),
                      onPageSizeChanged: (ps) => ref
                          .read(resultsAssessmentProvider.notifier)
                          .loadPublishTab(batchesPage: 1, batchesPageSize: ps),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StepNode extends StatelessWidget {
  final String num;
  final String title;
  final bool active;
  final bool done;
  final VoidCallback onTap;
  const _StepNode(
      {required this.num,
      required this.title,
      required this.active,
      required this.done,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = RaThemeColors.of(context);
    final c =
        done ? RaPalette.emerald : (active ? RaPalette.primary : t.textMuted);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: c,
            child: done
                ? const Icon(Icons.check, size: 15, color: Colors.white)
                : Text(num,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700)),
          ),
          const SizedBox(width: 8),
          Text(title,
              style: RaFonts.inter(
                  fontSize: 12.5,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: t.textPrimary)),
        ],
      ),
    );
  }
}
