import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:edu_shamiit_core/screens/exams/services/exams_api_service.dart';
import 'review_palette.dart';
import 'review_dialogs.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
/// Tab 3 — Topic Wise Performance & Mastery Tracking (matches Screenshot #3)
class TopicPerformanceTab extends StatefulWidget {
  final String examId;
  final Map<String, dynamic> reviewData;
  final String? initialTopic;
  final VoidCallback onRefreshReview;
  final void Function(String topicName, {bool incorrectOnly}) onReviewTopicQuestions;
  final void Function(String topicName) onOpenTopicResources;

  const TopicPerformanceTab({
    super.key,
    required this.examId,
    required this.reviewData,
    this.initialTopic,
    required this.onRefreshReview,
    required this.onReviewTopicQuestions,
    required this.onOpenTopicResources,
  });

  @override
  State<TopicPerformanceTab> createState() => _TopicPerformanceTabState();
}

class _TopicPerformanceTabState extends State<TopicPerformanceTab> {
  String _search = '';
  String _tierFilter = 'all';
  String? _selectedTopicName;

  @override
  void initState() {
    super.initState();
    _selectedTopicName = widget.initialTopic;
  }

  List<Map<String, dynamic>> get _topics {
    final raw = widget.reviewData['topics'] as List? ?? [];
    return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Color _tierColor(ReviewPalette p, String tier) {
    switch (tier) {
      case 'excellent':
        return p.green;
      case 'good':
        return p.blue;
      case 'average':
        return p.amber;
      case 'needs_improvement':
        return p.red;
      default:
        return p.purple;
    }
  }

  Color _tierBg(ReviewPalette p, String tier) {
    switch (tier) {
      case 'excellent':
        return p.greenSoft;
      case 'good':
        return p.blueSoft;
      case 'average':
        return p.amberSoft;
      case 'needs_improvement':
        return p.redSoft;
      default:
        return p.purpleSoft;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ReviewPalette.of(context);
    final allTopics = _topics;
    if (allTopics.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(36),
        decoration: p.cardDecoration(),
        child: Center(
          child: Column(
            children: [
              Icon(Icons.layers_clear_outlined, size: 44, color: p.textSecondary),
              const SizedBox(height: 10),
              Text('Topic-level performance is not available for this examination.',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: p.textPrimary)),
            ],
          ),
        ),
      );
    }

    final filtered = allTopics.where((t) {
      if (_tierFilter != 'all' && t['performance_tier']?.toString() != _tierFilter) return false;
      if (_search.trim().isNotEmpty &&
          !t['topic_name'].toString().toLowerCase().contains(_search.trim().toLowerCase())) {
        return false;
      }
      return true;
    }).toList();

    final selectedTopic = _selectedTopicName != null
        ? allTopics.firstWhere((t) => t['topic_name'] == _selectedTopicName, orElse: () => allTopics.first)
        : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final isWide = w >= 1020;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Row 1: Topic Overview Donut + Topic Performance Details Table
            if (isWide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 360, child: _buildTopicOverviewCard(p, allTopics)),
                  const SizedBox(width: 16),
                  Expanded(child: _buildTopicDetailsTableCard(p, filtered, isWide)),
                ],
              )
            else ...[
              _buildTopicOverviewCard(p, allTopics),
              const SizedBox(height: 16),
              _buildTopicDetailsTableCard(p, filtered, isWide),
            ],

            if (selectedTopic != null) ...[
              const SizedBox(height: 16),
              _buildSelectedTopicDetailPanel(p, selectedTopic),
            ],

            const SizedBox(height: 16),

            // Row 2: Topic Wise Score Chart + Topic Strengths & Gaps + Question Distribution by Topic
            LayoutBuilder(
              builder: (context, c2) {
                final cols = c2.maxWidth >= 1120 ? 3 : (c2.maxWidth >= 720 ? 2 : 1);
                final cw = (c2.maxWidth - 16.0 * (cols - 1)) / cols;
                return Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  children: [
                    SizedBox(width: cw, child: _buildTopicScoreChartCard(p, allTopics)),
                    SizedBox(width: cw, child: _buildTopicStrengthsGapsCard(p, allTopics)),
                    SizedBox(width: cw, child: _buildTopicDistributionCard(p, allTopics)),
                  ],
                );
              },
            ),
          ],
        );
      },
    );
  }

  Widget _buildTopicOverviewCard(ReviewPalette p, List<Map<String, dynamic>> topics) {
    final counts = <String, int>{
      'excellent': topics.where((t) => t['performance_tier'] == 'excellent').length,
      'good': topics.where((t) => t['performance_tier'] == 'good').length,
      'average': topics.where((t) => t['performance_tier'] == 'average').length,
      'needs_improvement': topics.where((t) => t['performance_tier'] == 'needs_improvement').length,
      'high_priority': topics.where((t) => t['performance_tier'] == 'high_priority').length,
    };
    final items = [
      ('excellent', 'Excellent (≥ 80%)', p.green),
      ('good', 'Good (70% – 79%)', p.blue),
      ('average', 'Average (60% – 69%)', p.amber),
      ('needs_improvement', 'Needs Improvement (50% – 59%)', p.red),
      ('high_priority', 'High Priority (< 50%)', p.purple),
    ];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: p.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.layers_rounded, size: 18, color: p.blue),
              const SizedBox(width: 8),
              Expanded(child: Text('Topic Overview', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary))),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              SizedBox(
                width: 122,
                height: 122,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    PieChart(
                      PieChartData(
                        centerSpaceRadius: 34,
                        sectionsSpace: 2,
                        sections: items
                            .where((it) => (counts[it.$1] ?? 0) > 0)
                            .map((it) => PieChartSectionData(
                                  value: (counts[it.$1] ?? 0).toDouble(),
                                  color: it.$3,
                                  radius: 22,
                                  showTitle: false,
                                ))
                            .toList(),
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('${topics.length}', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: p.textPrimary)),
                        Text('Topics', style: TextStyle(fontSize: 10.5, color: p.textSecondary)),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: items.map((it) {
                    final cnt = counts[it.$1] ?? 0;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 7),
                      child: InkWell(
                        onTap: () => setState(() => _tierFilter = _tierFilter == it.$1 ? 'all' : it.$1),
                        child: Row(
                          children: [
                            Container(width: 10, height: 10, decoration: BoxDecoration(color: it.$3, borderRadius: BorderRadius.circular(3))),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text('${it.$2} – $cnt',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: _tierFilter == it.$1 ? FontWeight.w800 : FontWeight.w600,
                                    color: p.textPrimary,
                                  )),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTopicDetailsTableCard(ReviewPalette p, List<Map<String, dynamic>> topics, bool isWide) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: p.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.table_chart_outlined, size: 18, color: p.blue),
                  const SizedBox(width: 8),
                  Text('Topic Performance Details', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: p.textPrimary)),
                ],
              ),
              SizedBox(
                width: isWide ? 220 : double.infinity,
                height: 36,
                child: TextField(
                  onChanged: (v) => setState(() => _search = v),
                  style: TextStyle(fontSize: 12.5, color: p.textPrimary),
                  decoration: InputDecoration(
                    hintText: 'Search topic...',
                    hintStyle: TextStyle(fontSize: 12, color: p.textSecondary),
                    prefixIcon: Icon(Icons.search, size: 16, color: p.textSecondary),
                    filled: true,
                    fillColor: p.subtleBg,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: p.border)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: p.border)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ResizableDataTable(
              showCheckboxColumn: false,
              headingRowHeight: 38,
              dataRowMinHeight: 44,
              dataRowMaxHeight: 54,
              columnSpacing: 18,
              columns: const [
                DataColumn(label: Text('#')),
                DataColumn(label: Text('Topic')),
                DataColumn(label: Text('Total Qs')),
                DataColumn(label: Text('Correct')),
                DataColumn(label: Text('Incorrect')),
                DataColumn(label: Text('Skipped')),
                DataColumn(label: Text('Score')),
                DataColumn(label: Text('Performance')),
              ],
              rows: topics.asMap().entries.map((entry) {
                final t = entry.value;
                final tier = t['performance_tier']?.toString() ?? 'average';
                final tCol = _tierColor(p, tier);
                final tBg = _tierBg(p, tier);
                final isSel = _selectedTopicName == t['topic_name'];
                return DataRow(
                  selected: isSel,
                  onSelectChanged: (_) => setState(() => _selectedTopicName = t['topic_name']?.toString()),
                  cells: [
                    DataCell(Text('${entry.key + 1}', style: TextStyle(color: p.textSecondary, fontWeight: FontWeight.w600))),
                    DataCell(Text(t['topic_name']?.toString() ?? '',
                        style: TextStyle(fontWeight: FontWeight.w700, color: p.textPrimary))),
                    DataCell(Text('${t['total_questions']}', style: TextStyle(color: p.textPrimary))),
                    DataCell(Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(color: p.greenSoft, borderRadius: BorderRadius.circular(6)),
                      child: Text('${t['correct']}', style: TextStyle(color: p.green, fontWeight: FontWeight.w700)),
                    )),
                    DataCell(Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(color: p.redSoft, borderRadius: BorderRadius.circular(6)),
                      child: Text('${t['incorrect']}', style: TextStyle(color: p.red, fontWeight: FontWeight.w700)),
                    )),
                    DataCell(Text('${t['unanswered']}', style: TextStyle(color: p.textSecondary))),
                    DataCell(Text('${t['accuracy_pct']}%', style: TextStyle(fontWeight: FontWeight.w800, color: p.textPrimary))),
                    DataCell(Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(color: tBg, borderRadius: BorderRadius.circular(14)),
                      child: Text(t['performance_level']?.toString() ?? '',
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: tCol)),
                    )),
                  ],
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedTopicDetailPanel(ReviewPalette p, Map<String, dynamic> t) {
    final tName = t['topic_name']?.toString() ?? '';
    final acc = (t['accuracy_pct'] as num?)?.toDouble() ?? 0.0;
    final tier = t['performance_tier']?.toString() ?? 'average';
    final col = _tierColor(p, tier);
    final isBm = t['is_bookmarked'] == true;
    final practiceCnt = (t['practice_attempts_count'] as num?)?.toInt() ?? 0;
    final practiceAcc = t['practice_avg_accuracy_pct'];

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: p.cardDecoration(borderColor: col.withValues(alpha: 0.4)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Topic Focus: $tName', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
                  Text(
                    'Subject: ${t['subject_name']}  •  Marks: ${t['marks_obtained']} / ${t['max_marks']}  •  Accuracy: $acc%',
                    style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                  ),
                ],
              ),
              IconButton(
                onPressed: () => setState(() => _selectedTopicName = null),
                icon: Icon(Icons.close_rounded, color: p.textSecondary),
              ),
            ],
          ),
          if (practiceCnt > 0) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: p.blueSoft, borderRadius: BorderRadius.circular(10)),
              child: Text(
                'Practice Progression: Completed $practiceCnt topic quiz attempt(s) with average accuracy ${practiceAcc ?? '—'}% (${t['practiced_questions']} questions practiced).',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.blue),
              ),
            ),
          ],
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ElevatedButton.icon(
                onPressed: () => widget.onReviewTopicQuestions(tName, incorrectOnly: (t['incorrect'] ?? 0) > 0),
                icon: const Icon(Icons.fact_check_outlined, size: 16),
                label: Text((t['incorrect'] ?? 0) > 0 ? 'Review Incorrect (${t['incorrect']})' : 'Review Questions'),
                style: ElevatedButton.styleFrom(backgroundColor: p.blue, foregroundColor: Colors.white),
              ),
              ElevatedButton.icon(
                onPressed: () => widget.onOpenTopicResources(tName),
                icon: const Icon(Icons.menu_book_rounded, size: 16),
                label: const Text('Open Learning Resources'),
                style: ElevatedButton.styleFrom(backgroundColor: p.green, foregroundColor: Colors.white),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  final updated = await showDialog<bool>(
                    context: context,
                    builder: (_) => TopicPracticeQuizDialog(examId: widget.examId, topicName: tName),
                  );
                  if (updated == true) widget.onRefreshReview();
                },
                icon: const Icon(Icons.quiz_outlined, size: 16),
                label: const Text('Start Topic Practice'),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  final next = await ExamsApiService.instance.toggleLearningBookmark(
                    itemType: 'topic',
                    itemId: tName,
                    examId: widget.examId,
                    title: tName,
                  );
                  setState(() => t['is_bookmarked'] = next);
                },
                icon: Icon(isBm ? Icons.bookmark_rounded : Icons.bookmark_border_rounded, size: 16),
                label: Text(isBm ? 'Bookmarked' : 'Bookmark Topic'),
              ),
              OutlinedButton.icon(
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => StudentNoteDialog(examId: widget.examId, topicName: tName, defaultTitle: 'Revision Note — $tName'),
                ),
                icon: const Icon(Icons.edit_note_rounded, size: 16),
                label: const Text('Add Revision Note'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTopicScoreChartCard(ReviewPalette p, List<Map<String, dynamic>> topics) {
    final slice = topics.take(6).toList();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: p.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.bar_chart_rounded, size: 18, color: p.blue),
              const SizedBox(width: 8),
              Expanded(child: Text('Topic Wise Score (Chart)', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: p.textPrimary))),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 190,
            child: BarChart(
              BarChartData(
                maxY: 100,
                gridData: FlGridData(show: true, drawVerticalLine: false, horizontalInterval: 20, getDrawingHorizontalLine: (_) => FlLine(color: p.border, strokeWidth: 1)),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(showTitles: true, reservedSize: 34, interval: 20, getTitlesWidget: (v, _) => Text('${v.toInt()}%', style: TextStyle(fontSize: 10, color: p.textSecondary))),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 34,
                      getTitlesWidget: (v, _) {
                        final idx = v.toInt();
                        if (idx < 0 || idx >= slice.length) return const SizedBox.shrink();
                        final nm = slice[idx]['topic_name'].toString();
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(nm.length > 9 ? '${nm.substring(0, 8)}…' : nm,
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: p.textSecondary)),
                        );
                      },
                    ),
                  ),
                ),
                barGroups: slice.asMap().entries.map((e) {
                  final acc = (e.value['accuracy_pct'] as num?)?.toDouble() ?? 0.0;
                  final col = _tierColor(p, e.value['performance_tier']?.toString() ?? 'average');
                  return BarChartGroupData(
                    x: e.key,
                    barRods: [
                      BarChartRodData(
                        toY: acc,
                        width: 24,
                        color: col,
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                      ),
                    ],
                  );
                }).toList(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopicStrengthsGapsCard(ReviewPalette p, List<Map<String, dynamic>> topics) {
    final strong = topics.where((t) => (t['accuracy_pct'] as num? ?? 0) >= 75).toList();
    final weak = topics.where((t) => (t['accuracy_pct'] as num? ?? 0) < 75).toList();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: p.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.track_changes_rounded, size: 18, color: p.blue),
              const SizedBox(width: 8),
              Expanded(child: Text('Topic Strengths & Gaps', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: p.textPrimary))),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: p.greenSoft, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.greenBorder)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Your Strengths', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.green)),
                const SizedBox(height: 6),
                if (strong.isEmpty)
                  Text('Score ≥ 75% in a topic to mark it as a strength.', style: TextStyle(fontSize: 12, color: p.textSecondary))
                else
                  ...strong.take(3).map((t) => Text('• ${t['topic_name']} (${t['accuracy_pct']}%)', style: TextStyle(fontSize: 12, color: p.textPrimary, height: 1.4))),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: p.redSoft, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.redBorder)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Focus Areas', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.red)),
                const SizedBox(height: 6),
                if (weak.isEmpty)
                  Text('All topics are currently performing well!', style: TextStyle(fontSize: 12, color: p.textSecondary))
                else
                  ...weak.take(3).map((t) => Text('• ${t['topic_name']} (${t['accuracy_pct']}%) — Needs revision & practice',
                      style: TextStyle(fontSize: 12, color: p.textPrimary, height: 1.4))),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopicDistributionCard(ReviewPalette p, List<Map<String, dynamic>> topics) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: p.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.stacked_bar_chart_rounded, size: 18, color: p.blue),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Question Distribution by Topic',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ...topics.take(6).map((t) {
            final tot = math.max(1, (t['total_questions'] as num?)?.toInt() ?? 1);
            final cor = (t['correct'] as num?)?.toInt() ?? 0;
            final inc = (t['incorrect'] as num?)?.toInt() ?? 0;
            final skip = math.max(0, tot - cor - inc);

            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(
                    flex: 4,
                    child: Text(t['topic_name']?.toString() ?? '',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textPrimary)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 5,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: SizedBox(
                        height: 20,
                        child: Row(
                          children: [
                            if (cor > 0)
                              Expanded(
                                flex: cor,
                                child: Container(
                                  color: p.green,
                                  alignment: Alignment.center,
                                  child: Text('$cor', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Colors.white)),
                                ),
                              ),
                            if (inc > 0)
                              Expanded(
                                flex: inc,
                                child: Container(
                                  color: p.red,
                                  alignment: Alignment.center,
                                  child: Text('$inc', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Colors.white)),
                                ),
                              ),
                            if (skip > 0)
                              Expanded(
                                flex: skip,
                                child: Container(
                                  color: p.textSecondary.withValues(alpha: 0.45),
                                  alignment: Alignment.center,
                                  child: Text('$skip', style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Colors.white)),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 22,
                    child: Text('$tot', textAlign: TextAlign.right, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: p.textPrimary)),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 8),
          Wrap(
            spacing: 14,
            children: [
              _miniLegend(p.green, 'Correct', p),
              _miniLegend(p.red, 'Incorrect', p),
              _miniLegend(p.textSecondary.withValues(alpha: 0.6), 'Not Attempted', p),
            ],
          ),
        ],
      ),
    );
  }

  Widget _miniLegend(Color col, String label, ReviewPalette p) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: col, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(fontSize: 11, color: p.textSecondary, fontWeight: FontWeight.w600)),
      ],
    );
  }
}
