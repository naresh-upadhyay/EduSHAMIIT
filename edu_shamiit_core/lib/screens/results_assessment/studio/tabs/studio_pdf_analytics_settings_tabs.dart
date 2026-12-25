import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../widgets/dropdowns/dropdowns.dart';
import '../../providers/ra_provider.dart';
import '../../widgets/ra_shared_components.dart';
import '../studio_api_service.dart';
import '../studio_provider.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
import 'package:edu_shamiit_core/services/system_lookup_service.dart';
class StudioPrintPdfTab extends ConsumerStatefulWidget {
  const StudioPrintPdfTab({super.key});
  @override
  ConsumerState<StudioPrintPdfTab> createState() => _StudioPrintPdfTabState();
}

class _StudioPrintPdfTabState extends ConsumerState<StudioPrintPdfTab> {
  String? _templateId;
  String _className = 'All Classes';
  String _sectionName = 'All';
  final String _ay = '2026-27';

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: isError ? RaPalette.rose : RaPalette.emerald));
  }

  Future<void> _startBulk() async {
    try {
      final res = await StudioApiService.instance.startBulkGenerate(
        templateId: _templateId,
        academicYear: _ay,
        className: _className == 'All Classes' ? null : _className,
        sectionName: _sectionName == 'All' ? null : _sectionName,
        jobScope: _className == 'All Classes' ? 'INSTITUTION' : 'CLASS',
      );
      await ref.read(studioProvider.notifier).loadDocumentJobs();
      _toast('Queued bulk PDF job for ${res['total_items']} student(s)!');
    } catch (e) {
      _toast(e.toString(), isError: true);
    }
  }

  Future<void> _savePrintDefaults(Map<String, dynamic> nextPrint) async {
    await StudioApiService.instance
        .saveSettings({'print_pdf_settings': nextPrint}, academicYear: _ay);
    await ref.read(studioProvider.notifier).loadSettings(academicYear: _ay);
    _toast('Print & PDF defaults saved cleanly.');
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(studioProvider);
    final raOpts = ref.watch(resultsAssessmentProvider).filterOptions;
    final printSet = Map<String, dynamic>.from(st.printPdfSettings);
    final tpls = st.templates;
    if (_templateId == null && tpls.isNotEmpty) {
      _templateId = '${st.activeTemplate?['id'] ?? tpls.first['id']}';
    }
    final isWide = MediaQuery.of(context).size.width >= 1000;

    return RaResponsiveSplit(
      isWide: isWide,
      leftFlex: 5,
      rightFlex: 7,
      left: RaSectionCard(
        title: 'Bulk PDF Generation & Print Defaults',
        icon: Icons.print_rounded,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (tpls.isNotEmpty)
              AppSearchableDropdown<String>(
                label: 'Report Card Template',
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
                    label: 'Target Class',
                    value: _className,
                    items: [
                      'All Classes',
                      ...raOpts.classes
                          .map((c) => c.label)
                          .where((c) => c != 'All Classes')
                    ],
                    itemLabel: (v) => v,
                    onChanged: (v) =>
                        setState(() => _className = v ?? 'All Classes'),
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
            const SizedBox(height: 10),
            ElevatedButton.icon(
              onPressed: _startBulk,
              icon: const Icon(Icons.playlist_play_rounded,
                  size: 17, color: Colors.white),
              label: const Text('Start Background Bulk PDF Generation',
                  style: TextStyle(color: Colors.white)),
              style:
                  ElevatedButton.styleFrom(backgroundColor: RaPalette.purple),
            ),
            const Divider(height: 18),
            const Text('Default Institution Print Configuration',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: AppSearchableDropdown<String>(
                    label: 'Default Paper',
                    value: '${printSet['paper_size'] ?? 'A4'}',
                    items: SystemLookupService.instance.cachedCodes('PAPER_SIZE', platformMode: false, fallback: const ['A4', 'A3', 'LETTER', 'LEGAL']),
                    itemLabel: (v) => v,
                    onChanged: (v) =>
                        _savePrintDefaults({...printSet, 'paper_size': v}),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: AppSearchableDropdown<String>(
                    label: 'Default Orientation',
                    value: '${printSet['orientation'] ?? 'Portrait'}',
                    items: SystemLookupService.instance.cachedLabels('PAGE_ORIENTATION', platformMode: false, fallback: const ['Portrait', 'Landscape']),
                    itemLabel: (v) => v,
                    onChanged: (v) =>
                        _savePrintDefaults({...printSet, 'orientation': v}),
                  ),
                ),
              ],
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Embed Page Numbers on Multi-Page PDFs'),
              value: printSet['show_page_numbers'] != false,
              onChanged: (v) =>
                  _savePrintDefaults({...printSet, 'show_page_numbers': v}),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Include Verification QR Code by Default'),
              value: printSet['include_verification_qr'] != false,
              onChanged: (v) => _savePrintDefaults(
                  {...printSet, 'include_verification_qr': v}),
            ),
          ],
        ),
      ),
      right: RaSectionCard(
        title: 'Background Bulk Generation Queue (${st.documentJobs.length})',
        icon: Icons.queue_rounded,
        trailing: IconButton(
            onPressed: () =>
                ref.read(studioProvider.notifier).loadDocumentJobs(),
            icon: const Icon(Icons.refresh_rounded)),
        child: st.documentJobs.isEmpty
            ? const Padding(
                padding: EdgeInsets.all(20),
                child: Text(
                    'No bulk document generation jobs yet. Start a class or batch generation on the left.'))
            : Column(
                children: st.documentJobs.map((j) {
                  final tot = int.tryParse('${j['total_items'] ?? 0}') ?? 0;
                  final comp =
                      int.tryParse('${j['completed_items'] ?? 0}') ?? 0;
                  final fail = int.tryParse('${j['failed_items'] ?? 0}') ?? 0;
                  final prog = tot > 0 ? (comp + fail) / tot : 0.0;
                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: RaThemeColors.of(context).border)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          alignment: WrapAlignment.spaceBetween,
                          children: [
                            Text(
                                '${j['template_name']} (${j['class_name'] ?? 'Institution'})',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12.5)),
                            RaStatusChip('${j['status']}'),
                          ],
                        ),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(value: prog, minHeight: 6),
                        const SizedBox(height: 6),
                        Text('Success: $comp / $tot  •  Failed: $fail',
                            style: const TextStyle(fontSize: 11.5)),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          children: [
                            if (comp > 0)
                              ElevatedButton.icon(
                                onPressed: () async {
                                  final bytes = await StudioApiService.instance
                                      .downloadJobZip('${j['id']}');
                                  await raSaveAndOpenBytes(
                                      'report_cards_batch_${'${j['id']}'.substring(0, 8)}.zip',
                                      bytes);
                                  _toast(
                                      'Downloaded batch ZIP ($comp PDF files).');
                                },
                                icon: const Icon(Icons.archive_outlined,
                                    size: 14, color: Colors.white),
                                label: const Text('Download ZIP',
                                    style: TextStyle(
                                        fontSize: 11.5, color: Colors.white)),
                                style: ElevatedButton.styleFrom(
                                    backgroundColor: RaPalette.emerald),
                              ),
                            if (fail > 0)
                              OutlinedButton(
                                onPressed: () async {
                                  await StudioApiService.instance
                                      .retryJob('${j['id']}');
                                  await ref
                                      .read(studioProvider.notifier)
                                      .loadDocumentJobs();
                                },
                                child: const Text('Retry Failed',
                                    style: TextStyle(fontSize: 11.5)),
                              ),
                            if (j['status'] == 'QUEUED' ||
                                j['status'] == 'PROCESSING')
                              OutlinedButton(
                                onPressed: () async {
                                  await StudioApiService.instance
                                      .cancelJob('${j['id']}');
                                  await ref
                                      .read(studioProvider.notifier)
                                      .loadDocumentJobs();
                                },
                                child: const Text('Cancel',
                                    style: TextStyle(
                                        fontSize: 11.5, color: RaPalette.rose)),
                              ),
                          ],
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
      ),
    );
  }
}

class StudioAnalyticsTab extends ConsumerStatefulWidget {
  const StudioAnalyticsTab({super.key});

  @override
  ConsumerState<StudioAnalyticsTab> createState() => _StudioAnalyticsTabState();
}

class _StudioAnalyticsTabState extends ConsumerState<StudioAnalyticsTab> {
  String _usedSortBy = 'usage_count';
  bool _usedSortAsc = false;
  String _failSortBy = 'generated_at';
  bool _failSortAsc = false;

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(studioProvider);
    final data = st.analytics;
    final kpis = data['kpis'] is Map
        ? Map<String, dynamic>.from(data['kpis'] as Map)
        : const <String, dynamic>{};
    final mostUsed = raSortedItems(
      (data['most_used'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(),
      (t) => t[_usedSortBy] ?? '',
      _usedSortAsc,
    );
    final byClass =
        (data['usage_by_class'] as List? ?? []).whereType<Map>().toList();
    final failures = raSortedItems(
      (data['failures'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(),
      (f) => f[_failSortBy] ?? '',
      _failSortAsc,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RaKpiStrip(items: [
          RaKpiItem(
              label: 'Total Templates',
              value: '${kpis['total_templates'] ?? 0}',
              icon: Icons.collections_bookmark,
              color: RaPalette.primary),
          RaKpiItem(
              label: 'Published',
              value: '${kpis['published_templates'] ?? 0}',
              icon: Icons.verified_rounded,
              color: RaPalette.emerald),
          RaKpiItem(
              label: 'Generated Docs',
              value: '${kpis['total_generated_docs'] ?? 0}',
              icon: Icons.picture_as_pdf,
              color: RaPalette.purple),
          RaKpiItem(
              label: 'PDF Success Rate',
              value: '${kpis['success_rate'] ?? 100}%',
              icon: Icons.check_circle_outline,
              color: RaPalette.emerald),
          RaKpiItem(
              label: 'Avg Gen Time',
              value: '${kpis['avg_generation_ms'] ?? 0} ms',
              icon: Icons.speed_rounded,
              color: RaPalette.amber),
        ]),
        const SizedBox(height: 12),
        RaResponsiveSplit(
          isWide: MediaQuery.of(context).size.width >= 960,
          leftFlex: 6,
          rightFlex: 6,
          left: RaSectionCard(
            title: 'Most Used Report Templates',
            icon: Icons.bar_chart_rounded,
            child: RaStyledTable(
              child: ResizableDataTable(
                sortColumnIndex: raSortColumnIndex(
                  const [
                    'template_name',
                    'report_type',
                    'usage_count',
                    'assignment_count'
                  ],
                  _usedSortBy,
                ),
                sortAscending: _usedSortAsc,
                columns: [
                  DataColumn(
                    label: const Text('Template Name'),
                    onSort: (_, asc) => setState(() {
                      _usedSortBy = 'template_name';
                      _usedSortAsc = asc;
                    }),
                  ),
                  DataColumn(
                    label: const Text('Type'),
                    onSort: (_, asc) => setState(() {
                      _usedSortBy = 'report_type';
                      _usedSortAsc = asc;
                    }),
                  ),
                  DataColumn(
                    label: const Text('Generated Docs'),
                    onSort: (_, asc) => setState(() {
                      _usedSortBy = 'usage_count';
                      _usedSortAsc = asc;
                    }),
                  ),
                  DataColumn(
                    label: const Text('Assignments'),
                    onSort: (_, asc) => setState(() {
                      _usedSortBy = 'assignment_count';
                      _usedSortAsc = asc;
                    }),
                  ),
                ],
                rows: mostUsed
                    .take(8)
                    .map((t) => DataRow(cells: [
                          DataCell(Text('${t['template_name']}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 12))),
                          DataCell(Text('${t['report_type']}',
                              style: const TextStyle(fontSize: 11.5))),
                          DataCell(RaStatusChip('${t['usage_count'] ?? 0}')),
                          DataCell(
                              RaStatusChip('${t['assignment_count'] ?? 0}')),
                        ]))
                    .toList(),
              ),
            ),
          ),
          right: RaSectionCard(
            title: 'Generated Documents by Class',
            icon: Icons.pie_chart_outline_rounded,
            child: byClass.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(20),
                    child: Text(
                        'Generate report cards to populate class distribution telemetry.'))
                : SizedBox(
                    height: 240,
                    child: BarChart(
                      BarChartData(
                        barGroups: List.generate(byClass.length, (i) {
                          final y = double.tryParse(
                                  '${byClass[i]['generated_count'] ?? 0}') ??
                              0;
                          return BarChartGroupData(x: i, barRods: [
                            BarChartRodData(
                                toY: y, color: RaPalette.primary, width: 18)
                          ]);
                        }),
                        titlesData: FlTitlesData(
                          rightTitles: const AxisTitles(
                              sideTitles: SideTitles(showTitles: false)),
                          topTitles: const AxisTitles(
                              sideTitles: SideTitles(showTitles: false)),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              getTitlesWidget: (v, _) {
                                final idx = v.toInt();
                                if (idx < 0 || idx >= byClass.length) {
                                  return const SizedBox.shrink();
                                }
                                return Text('${byClass[idx]['class_name']}',
                                    style: const TextStyle(fontSize: 10));
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
        ),
        if (failures.isNotEmpty) ...[
          const SizedBox(height: 12),
          RaSectionCard(
            title: 'Recent PDF Generation Failures (${failures.length})',
            icon: Icons.error_outline,
            iconColor: RaPalette.rose,
            child: RaStyledTable(
              child: ResizableDataTable(
                sortColumnIndex: raSortColumnIndex(
                  const [
                    'document_number',
                    'class_name',
                    'error_message',
                    'generated_at'
                  ],
                  _failSortBy,
                ),
                sortAscending: _failSortAsc,
                columns: [
                  DataColumn(
                    label: const Text('Doc No'),
                    onSort: (_, asc) => setState(() {
                      _failSortBy = 'document_number';
                      _failSortAsc = asc;
                    }),
                  ),
                  DataColumn(
                    label: const Text('Class'),
                    onSort: (_, asc) => setState(() {
                      _failSortBy = 'class_name';
                      _failSortAsc = asc;
                    }),
                  ),
                  DataColumn(
                    label: const Text('Error'),
                    onSort: (_, asc) => setState(() {
                      _failSortBy = 'error_message';
                      _failSortAsc = asc;
                    }),
                  ),
                  DataColumn(
                    label: const Text('Time'),
                    onSort: (_, asc) => setState(() {
                      _failSortBy = 'generated_at';
                      _failSortAsc = asc;
                    }),
                  ),
                ],
                rows: failures
                    .map((f) => DataRow(cells: [
                          DataCell(Text('${f['document_number']}')),
                          DataCell(Text('${f['class_name']}')),
                          DataCell(Text('${f['error_message']}')),
                          DataCell(Text('${f['generated_at']}')),
                        ]))
                    .toList(),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class StudioSettingsTab extends ConsumerStatefulWidget {
  const StudioSettingsTab({super.key});
  @override
  ConsumerState<StudioSettingsTab> createState() => _StudioSettingsTabState();
}

class _StudioSettingsTabState extends ConsumerState<StudioSettingsTab> {
  final _namingCtrl = TextEditingController();
  final _prefixCtrl = TextEditingController();
  final _wmCtrl = TextEditingController();
  bool _synced = false;

  @override
  void dispose() {
    _namingCtrl.dispose();
    _prefixCtrl.dispose();
    _wmCtrl.dispose();
    super.dispose();
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), backgroundColor: RaPalette.emerald));
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(studioProvider);
    final cfg = Map<String, dynamic>.from(st.templateSettings);
    if (!_synced && cfg.isNotEmpty) {
      _synced = true;
      _namingCtrl.text =
          '${cfg['document_naming_convention'] ?? '{admission_no}_{student_name}_{academic_year}_ReportCard'}';
      _prefixCtrl.text = '${cfg['result_card_numbering_prefix'] ?? 'RC-{FY}-'}';
      _wmCtrl.text = '${cfg['watermark_text'] ?? 'OFFICIAL ACADEMIC RECORD'}';
    }

    Future<void> save(Map<String, dynamic> next) async {
      await StudioApiService.instance.saveSettings({'template_settings': next});
      await ref.read(studioProvider.notifier).loadSettings();
      _toast('Institutional Template Settings saved cleanly.');
    }

    return RaSectionCard(
      title: 'Institutional Reports & Templates Policy Settings',
      icon: Icons.tune_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                  child: TextField(
                      controller: _namingCtrl,
                      decoration: const InputDecoration(
                          isDense: true,
                          labelText: 'Document File Naming Pattern',
                          border: OutlineInputBorder()))),
              const SizedBox(width: 8),
              Expanded(
                  child: TextField(
                      controller: _prefixCtrl,
                      decoration: const InputDecoration(
                          isDense: true,
                          labelText: 'Result Card Numbering Prefix',
                          border: OutlineInputBorder()))),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
              controller: _wmCtrl,
              decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Official Watermark Text',
                  border: OutlineInputBorder())),
          const SizedBox(height: 8),
          SwitchListTile(
              dense: true,
              title: const Text(
                  'Require Approval Workflow Before Publishing Templates'),
              value: cfg['require_template_approval'] != false,
              onChanged: (v) => save({...cfg, 'require_template_approval': v})),
          SwitchListTile(
              dense: true,
              title: const Text(
                  'Enable QR Verification Seal on Generated Report Cards'),
              value: cfg['qr_verification_enabled'] != false,
              onChanged: (v) => save({...cfg, 'qr_verification_enabled': v})),
          SwitchListTile(
              dense: true,
              title: const Text(
                  'Allow Students to Print & Download Published Report Cards'),
              value: cfg['allow_student_download'] != false,
              onChanged: (v) => save({
                    ...cfg,
                    'allow_student_download': v,
                    'allow_student_print': v
                  })),
          SwitchListTile(
              dense: true,
              title: const Text('Visible in Student Portal'),
              value: cfg['student_portal_visible'] != false,
              onChanged: (v) => save({...cfg, 'student_portal_visible': v})),
          SwitchListTile(
              dense: true,
              title: const Text('Visible in Parent Portal (Linked Wards Only)'),
              value: cfg['parent_portal_visible'] != false,
              onChanged: (v) => save({...cfg, 'parent_portal_visible': v})),
          const SizedBox(height: 10),
          ElevatedButton.icon(
            onPressed: () => save({
              ...cfg,
              'document_naming_convention': _namingCtrl.text.trim(),
              'result_card_numbering_prefix': _prefixCtrl.text.trim(),
              'watermark_text': _wmCtrl.text.trim(),
            }),
            icon: const Icon(Icons.save_rounded, size: 16, color: Colors.white),
            label: const Text('Save Policy Settings',
                style: TextStyle(color: Colors.white)),
            style: ElevatedButton.styleFrom(backgroundColor: RaPalette.primary),
          ),
        ],
      ),
    );
  }
}
