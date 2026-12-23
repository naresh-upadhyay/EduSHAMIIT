import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/ra_provider.dart';
import '../services/ra_api_service.dart';
import '../widgets/ra_shared_components.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
class RaAnalysisInsightsTab extends ConsumerStatefulWidget {
  const RaAnalysisInsightsTab({super.key});

  @override
  ConsumerState<RaAnalysisInsightsTab> createState() => _RaAnalysisInsightsTabState();
}

class _RaAnalysisInsightsTabState extends ConsumerState<RaAnalysisInsightsTab> {
  String _subSortBy = 'avg_marks';
  bool _subSortAsc = false;

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(resultsAssessmentProvider);
    final t = RaThemeColors.of(context);
    final data = st.analyticsData;
    final kpis = data['kpis'] is Map ? Map<String, dynamic>.from(data['kpis'] as Map) : const <String, dynamic>{};
    final rawSubjectAnalysis = (data['subject_analysis'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final subjectAnalysis = raSortedItems(rawSubjectAnalysis, (s) => s[_subSortBy] ?? '', _subSortAsc);
    final classComp = (data['class_comparison'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final topPerformers = (data['top_performers'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final atRisk = (data['at_risk_students'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final gradeDist = (data['grade_distribution'] as List? ?? []).whereType<Map>().map((e) => {'label': e['grade'], 'count': e['count']}).toList();
    final seg = data['segmentation'] is Map ? Map<String, dynamic>.from(data['segmentation'] as Map) : const <String, dynamic>{};
    final trend = (data['term_trend'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final heatmap = (data['heatmap'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final recs = (data['recommendations'] as List? ?? []).map((e) => e.toString()).toList();
    final isWide = MediaQuery.of(context).size.width >= 1060;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RaKpiStrip(items: [
          RaKpiItem(label: 'Class Average', value: '${kpis['class_average'] ?? 0}%', icon: Icons.school_rounded, color: RaPalette.emerald),
          RaKpiItem(label: 'Pass Rate', value: '${kpis['pass_rate'] ?? 0}%', icon: Icons.emoji_events_rounded, color: RaPalette.amber),
          RaKpiItem(label: 'A & A+ Distinction', value: '${kpis['distinction_pct'] ?? 0}%', icon: Icons.military_tech_rounded, color: RaPalette.purple),
          RaKpiItem(label: 'Total Students', value: '${kpis['total_students'] ?? 0}', icon: Icons.people_rounded, color: RaPalette.primary),
          RaKpiItem(label: 'Target Average', value: '${kpis['target_average'] ?? 82}%', icon: Icons.track_changes_rounded, color: RaPalette.indigo),
          RaKpiItem(label: 'At-Risk (<60%)', value: '${kpis['at_risk_students'] ?? 0}', icon: Icons.warning_rounded, color: RaPalette.rose),
        ]),
        const SizedBox(height: 14),

        // Row 1: Term Trend + Subject Performance Table + Grade Dist Donut
        if (isWide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 4, child: RaTrendCard(title: 'Performance Trend', points: trend)),
              const SizedBox(width: 12),
              Expanded(
                flex: 5,
                child: RaSectionCard(
                  title: 'Subject Performance Analysis',
                  icon: Icons.bar_chart_rounded,
                  child: RaStyledTable(
                    isEmpty: subjectAnalysis.isEmpty,
                    emptyMessage: 'No subject analytics match active filters.',
                    child: ResizableDataTable(
                      headingRowHeight: 38,
                      dataRowMinHeight: 40,
                      sortColumnIndex: raSortColumnIndex(
                        const ['subject_name', 'avg_marks', 'pass_rate', 'high_achievers_pct', 'at_risk_count'],
                        _subSortBy,
                      ),
                      sortAscending: _subSortAsc,
                      columns: [
                        DataColumn(
                          label: const Text('Subject'),
                          onSort: (_, asc) => setState(() {
                            _subSortBy = 'subject_name';
                            _subSortAsc = asc;
                          }),
                        ),
                        DataColumn(
                          label: const Text('Avg Marks'),
                          onSort: (_, asc) => setState(() {
                            _subSortBy = 'avg_marks';
                            _subSortAsc = asc;
                          }),
                        ),
                        DataColumn(
                          label: const Text('Pass Rate'),
                          onSort: (_, asc) => setState(() {
                            _subSortBy = 'pass_rate';
                            _subSortAsc = asc;
                          }),
                        ),
                        DataColumn(
                          label: const Text('80%+'),
                          onSort: (_, asc) => setState(() {
                            _subSortBy = 'high_achievers_pct';
                            _subSortAsc = asc;
                          }),
                        ),
                        DataColumn(
                          label: const Text('At Risk'),
                          onSort: (_, asc) => setState(() {
                            _subSortBy = 'at_risk_count';
                            _subSortAsc = asc;
                          }),
                        ),
                      ],
                      rows: subjectAnalysis.map((s) {
                        return DataRow(cells: [
                          DataCell(Text('${s['subject_name']}', style: const TextStyle(fontWeight: FontWeight.w600))),
                          DataCell(Text('${s['avg_marks']}%')),
                          DataCell(RaStatusChip('${s['pass_rate']}%')),
                          DataCell(Text('${s['high_achievers_pct']}%', style: const TextStyle(color: RaPalette.emerald, fontWeight: FontWeight.w600))),
                          DataCell(Text('${s['at_risk_count']}', style: const TextStyle(color: RaPalette.rose, fontWeight: FontWeight.w600))),
                        ]);
                      }).toList(),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 3,
                child: RaDonutCard(title: 'Grade Distribution', centerTop: '${kpis['total_students'] ?? 0}', centerBottom: 'Students', slices: gradeDist),
              ),
            ],
          )
        else ...[
          RaTrendCard(title: 'Performance Trend', points: trend),
          const SizedBox(height: 12),
          RaSectionCard(
            title: 'Subject Performance Analysis',
            icon: Icons.bar_chart_rounded,
            child: RaStyledTable(
              isEmpty: subjectAnalysis.isEmpty,
              emptyMessage: 'No subject analytics match active filters.',
              child: ResizableDataTable(
                headingRowHeight: 38,
                dataRowMinHeight: 40,
                sortColumnIndex: raSortColumnIndex(
                  const ['subject_name', 'avg_marks', 'pass_rate', 'high_achievers_pct', 'at_risk_count'],
                  _subSortBy,
                ),
                sortAscending: _subSortAsc,
                columns: [
                  DataColumn(
                    label: const Text('Subject'),
                    onSort: (_, asc) => setState(() {
                      _subSortBy = 'subject_name';
                      _subSortAsc = asc;
                    }),
                  ),
                  DataColumn(
                    label: const Text('Avg Marks'),
                    onSort: (_, asc) => setState(() {
                      _subSortBy = 'avg_marks';
                      _subSortAsc = asc;
                    }),
                  ),
                  DataColumn(
                    label: const Text('Pass Rate'),
                    onSort: (_, asc) => setState(() {
                      _subSortBy = 'pass_rate';
                      _subSortAsc = asc;
                    }),
                  ),
                  DataColumn(
                    label: const Text('80%+'),
                    onSort: (_, asc) => setState(() {
                      _subSortBy = 'high_achievers_pct';
                      _subSortAsc = asc;
                    }),
                  ),
                  DataColumn(
                    label: const Text('At Risk'),
                    onSort: (_, asc) => setState(() {
                      _subSortBy = 'at_risk_count';
                      _subSortAsc = asc;
                    }),
                  ),
                ],
                rows: subjectAnalysis.map((s) {
                  return DataRow(cells: [
                    DataCell(Text('${s['subject_name']}', style: const TextStyle(fontWeight: FontWeight.w600))),
                    DataCell(Text('${s['avg_marks']}%')),
                    DataCell(RaStatusChip('${s['pass_rate']}%')),
                    DataCell(Text('${s['high_achievers_pct']}%', style: const TextStyle(color: RaPalette.emerald, fontWeight: FontWeight.w600))),
                    DataCell(Text('${s['at_risk_count']}', style: const TextStyle(color: RaPalette.rose, fontWeight: FontWeight.w600))),
                  ]);
                }).toList(),
              ),
            ),
          ),
          const SizedBox(height: 12),
          RaDonutCard(title: 'Grade Distribution', centerTop: '${kpis['total_students'] ?? 0}', centerBottom: 'Students', slices: gradeDist),
        ],
        const SizedBox(height: 14),

        // Row 2: Class Performance Comparison BarChart + Top Performers + At-Risk Students
        Flex(
          direction: isWide ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: isWide ? 4 : 0,
              child: RaSectionCard(
                title: 'Class Comparison (Avg % vs Pass %)',
                icon: Icons.compare_arrows_rounded,
                child: classComp.isEmpty
                    ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('No class comparison data', style: RaFonts.inter(color: t.textMuted))))
                    : SizedBox(
                        height: 180,
                        child: BarChart(
                          BarChartData(
                            maxY: 100,
                            gridData: const FlGridData(show: true, drawVerticalLine: false),
                            borderData: FlBorderData(show: false),
                            titlesData: FlTitlesData(
                              topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              bottomTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  getTitlesWidget: (v, _) {
                                    final idx = v.toInt();
                                    if (idx < 0 || idx >= classComp.length) return const SizedBox.shrink();
                                    return Text('${classComp[idx]['class_name']}', style: RaFonts.inter(fontSize: 10, color: t.textSecondary));
                                  },
                                ),
                              ),
                            ),
                            barGroups: List.generate(classComp.length, (i) {
                              final avg = double.tryParse((classComp[i]['avg_pct'] ?? 0).toString()) ?? 0;
                              final pass = double.tryParse((classComp[i]['pass_rate'] ?? 0).toString()) ?? 0;
                              return BarChartGroupData(
                                x: i,
                                barRods: [
                                  BarChartRodData(toY: avg, color: RaPalette.primary, width: 12, borderRadius: BorderRadius.circular(4)),
                                  BarChartRodData(toY: pass, color: RaPalette.purple.withValues(alpha: 0.7), width: 12, borderRadius: BorderRadius.circular(4)),
                                ],
                              );
                            }),
                          ),
                        ),
                      ),
              ),
            ),
            if (isWide) const SizedBox(width: 12) else const SizedBox(height: 12),
            Expanded(
              flex: isWide ? 4 : 0,
              child: RaSectionCard(
                title: 'Top Performers',
                icon: Icons.workspace_premium_rounded,
                iconColor: RaPalette.amber,
                trailing: TextButton(onPressed: () => ref.read(resultsAssessmentProvider.notifier).setTab(3), child: const Text('View All →')),
                child: topPerformers.isEmpty
                    ? Text('No ranked students yet', style: RaFonts.inter(color: t.textMuted))
                    : Column(
                        children: topPerformers.map((tp) {
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: RaStatusChip('${tp['grade']}'),
                            title: Text('${tp['student_name']}', style: RaFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600)),
                            subtitle: Text('${tp['class_name']} • ${tp['admission_number']}', style: RaFonts.inter(fontSize: 11, color: t.textMuted)),
                            trailing: Text('${tp['percentage']}%', style: RaFonts.poppins(fontSize: 13, fontWeight: FontWeight.w700, color: RaPalette.emerald)),
                          );
                        }).toList(),
                      ),
              ),
            ),
            if (isWide) const SizedBox(width: 12) else const SizedBox(height: 12),
            Expanded(
              flex: isWide ? 4 : 0,
              child: RaSectionCard(
                title: 'At-Risk Students (Below 60%)',
                icon: Icons.health_and_safety_rounded,
                iconColor: RaPalette.rose,
                trailing: TextButton(
                  onPressed: () async {
                    await RaApiService.instance.autoIdentifyAtRisk(threshold: 60.0);
                    ref.read(resultsAssessmentProvider.notifier).setTab(7);
                    ref.read(resultsAssessmentProvider.notifier).setSettingsSubTab(7);
                  },
                  child: const Text('Assign Remedial →'),
                ),
                child: atRisk.isEmpty
                    ? Text('No at-risk students below 60%!', style: RaFonts.inter(color: RaPalette.emerald))
                    : Column(
                        children: atRisk.map((ar) {
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text('${ar['student_name']}', style: RaFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600)),
                            subtitle: Text('Concern: ${ar['weak_subjects']}', style: RaFonts.inter(fontSize: 11, color: t.textSecondary)),
                            trailing: RaStatusChip('${ar['percentage']}%'),
                          );
                        }).toList(),
                      ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // Row 3: Learning Gap Heatmap + Performance Segmentation + Insights & Recommendations
        Flex(
          direction: isWide ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: isWide ? 4 : 0,
              child: RaSectionCard(
                title: 'Assessment Learning Gap Matrix',
                icon: Icons.grid_on_rounded,
                child: heatmap.isEmpty
                    ? Text('Evaluate assessments to build learning gap matrix.', style: RaFonts.inter(color: t.textMuted))
                    : Column(
                        children: heatmap.take(8).map((h) {
                          final band = (h['band'] ?? 'MODERATE').toString();
                          final color = band == 'STRONG' ? RaPalette.emerald : (band == 'MODERATE' ? RaPalette.amber : RaPalette.rose);
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                Container(width: 10, height: 10, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                                const SizedBox(width: 8),
                                Expanded(child: Text('${h['assessment_type']} • ${h['subject_name']}', style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w600))),
                                Text('${h['avg_pct']}%', style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w700, color: color)),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
              ),
            ),
            if (isWide) const SizedBox(width: 12) else const SizedBox(height: 12),
            Expanded(
              flex: isWide ? 4 : 0,
              child: RaSectionCard(
                title: 'Performance Segmentation',
                icon: Icons.stacked_bar_chart_rounded,
                child: Column(
                  children: [
                    _SegRow(label: 'High Performers (>=80%)', count: seg['high_performers'] ?? 0, total: seg['total'] ?? 1, color: RaPalette.emerald),
                    const SizedBox(height: 10),
                    _SegRow(label: 'Developing (50% - 79%)', count: seg['developing'] ?? 0, total: seg['total'] ?? 1, color: RaPalette.amber),
                    const SizedBox(height: 10),
                    _SegRow(label: 'Needs Support (<50%)', count: seg['needs_support'] ?? 0, total: seg['total'] ?? 1, color: RaPalette.rose),
                  ],
                ),
              ),
            ),
            if (isWide) const SizedBox(width: 12) else const SizedBox(height: 12),
            Expanded(
              flex: isWide ? 4 : 0,
              child: RaSectionCard(
                title: 'Insights & Recommendations',
                icon: Icons.lightbulb_outline_rounded,
                iconColor: RaPalette.amber,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: recs.map((r) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.check_circle_rounded, size: 16, color: RaPalette.emerald),
                          const SizedBox(width: 8),
                          Expanded(child: Text(r, style: RaFonts.inter(fontSize: 12, color: t.textSecondary))),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SegRow extends StatelessWidget {
  final String label;
  final dynamic count;
  final dynamic total;
  final Color color;
  const _SegRow({required this.label, required this.count, required this.total, required this.color});

  @override
  Widget build(BuildContext context) {
    final c = int.tryParse(count.toString()) ?? 0;
    final tot = (int.tryParse(total.toString()) ?? 1).clamp(1, 100000);
    final pct = ((c / tot) * 100).toStringAsFixed(1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w600))),
            const SizedBox(width: 8),
            Text('$c Students ($pct%)', style: RaFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w700, color: color)),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(value: (c / tot).clamp(0.0, 1.0), minHeight: 10, color: color, backgroundColor: color.withValues(alpha: 0.14)),
        ),
      ],
    );
  }
}
