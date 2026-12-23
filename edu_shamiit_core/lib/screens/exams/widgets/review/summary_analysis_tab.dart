import 'dart:math' as math;
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'review_palette.dart';

import 'package:edu_shamiit_core/widgets/resizable_table.dart';
/// Tab 2 — Summary & Analysis Dashboard (matches Screenshot #2, 100% real data & theme-aware)
class SummaryAnalysisTab extends StatelessWidget {
  final Map<String, dynamic> reviewData;
  final void Function(int tabIndex, {String? filter, String? topicName, bool openPractice}) onNavigateAction;

  const SummaryAnalysisTab({
    super.key,
    required this.reviewData,
    required this.onNavigateAction,
  });

  @override
  Widget build(BuildContext context) {
    final p = ReviewPalette.of(context);
    final summary = Map<String, dynamic>.from(reviewData['summary'] as Map? ?? {});
    final analytics = Map<String, dynamic>.from(reviewData['analytics'] as Map? ?? {});
    final topics = (reviewData['topics'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final cols = w >= 1120 ? 3 : (w >= 720 ? 2 : 1);
        const spacing = 16.0;
        final cardWidth = (w - (spacing * (cols - 1))) / cols;

        final cards = <Widget>[
          _buildOverallPerformanceCard(p, summary),
          _buildPerformanceTrendCard(p, analytics),
          _buildTimeAnalysisCard(p, summary),
          _buildQuestionLevelDonutCard(p, summary),
          _buildTopicBarsCard(p, topics),
          _buildKeyInsightsCard(p, analytics),
          _buildAnswerDistributionCard(p, analytics, summary),
          _buildDifficultyPerformanceCard(p, analytics),
          _buildNextStepsCard(p, analytics),
        ];

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: cards.map((c) => SizedBox(width: cardWidth, child: c)).toList(),
        );
      },
    );
  }

  Widget _cardShell(ReviewPalette p, IconData icon, Color iconCol, String title, Widget child) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: p.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 17, color: iconCol),
              const SizedBox(width: 8),
              Expanded(
                child: Text(title,
                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
              ),
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }

  Widget _buildOverallPerformanceCard(ReviewPalette p, Map<String, dynamic> s) {
    final pct = (s['percentage'] as num?)?.toDouble() ?? 0.0;
    final hasPct = s['percentage'] != null;
    final score = s['marks_obtained'];
    final totalMarks = s['total_marks'] ?? 100;
    final totalQ = (s['total_questions'] as num?)?.toInt() ?? 0;
    final cor = (s['correct_count'] as num?)?.toInt() ?? 0;
    final inc = (s['incorrect_count'] as num?)?.toInt() ?? 0;
    final skip = (s['unanswered_count'] as num?)?.toInt() ?? 0;
    final isPass = s['is_pass'];

    String pctOf(int c) => totalQ > 0 ? '${((c / totalQ) * 100).round()}%' : '0%';

    return _cardShell(
      p,
      Icons.verified_user_outlined,
      p.blue,
      'Overall Performance',
      Row(
        children: [
          SizedBox(
            width: 126,
            height: 120,
            child: CustomPaint(
              painter: _SemiArcGaugePainter(
                fraction: (pct / 100).clamp(0.0, 1.0),
                activeColor: isPass == false ? p.red : p.green,
                trackColor: p.mutedBg,
              ),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(hasPct ? '${pct.round()}%' : 'N/A',
                          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: p.textPrimary)),
                      Text('Score: ${score ?? 'Pending'} / $totalMarks',
                          style: TextStyle(fontSize: 10.5, color: p.textSecondary, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                        decoration: BoxDecoration(
                          color: isPass == true ? p.greenSoft : (isPass == false ? p.redSoft : p.amberSoft),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          s['result_status']?.toString() ?? 'Pending',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: isPass == true ? p.green : (isPass == false ? p.red : p.amber),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _statLine(p, Icons.check_circle_rounded, p.green, '$cor Correct (${pctOf(cor)})'),
                const SizedBox(height: 10),
                _statLine(p, Icons.cancel_rounded, p.red, '$inc Incorrect (${pctOf(inc)})'),
                const SizedBox(height: 10),
                _statLine(p, Icons.remove_circle_rounded, p.textSecondary, '$skip Not Attempted (${pctOf(skip)})'),
                if (s['attempt_accuracy_pct'] != null) ...[
                  const SizedBox(height: 10),
                  Text('Attempt Accuracy: ${s['attempt_accuracy_pct']}%',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.blue)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statLine(ReviewPalette p, IconData icon, Color col, String text) {
    return Row(
      children: [
        Icon(icon, size: 16, color: col),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.textPrimary))),
      ],
    );
  }

  Widget _buildPerformanceTrendCard(ReviewPalette p, Map<String, dynamic> analytics) {
    final trend = (analytics['performance_trend'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

    return _cardShell(
      p,
      Icons.trending_up_rounded,
      p.blue,
      'Performance Trend',
      trend.isEmpty
          ? SizedBox(
              height: 150,
              child: Center(
                child: Text('No historical examination scores available yet for comparison.',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: p.textSecondary)),
              ),
            )
          : SizedBox(
              height: 155,
              child: LineChart(
                LineChartData(
                  minY: 0,
                  maxY: 100,
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: 25,
                    getDrawingHorizontalLine: (_) => FlLine(color: p.border, strokeWidth: 1),
                  ),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 34,
                        interval: 25,
                        getTitlesWidget: (val, _) => Text('${val.toInt()}%',
                            style: TextStyle(fontSize: 10, color: p.textSecondary)),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        interval: 1,
                        getTitlesWidget: (val, _) {
                          final idx = val.toInt();
                          if (idx < 0 || idx >= trend.length) return const SizedBox.shrink();
                          final lbl = trend[idx]['title'].toString();
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              lbl.length > 10 ? '${lbl.substring(0, 9)}…' : lbl,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: trend[idx]['is_current'] == true ? FontWeight.w800 : FontWeight.w500,
                                color: trend[idx]['is_current'] == true ? p.green : p.textSecondary,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  lineBarsData: [
                    LineChartBarData(
                      spots: trend.asMap().entries.map((e) {
                        return FlSpot(e.key.toDouble(), (e.value['percentage'] as num?)?.toDouble() ?? 0.0);
                      }).toList(),
                      isCurved: true,
                      color: p.green,
                      barWidth: 3,
                      dotData: FlDotData(
                        show: true,
                        getDotPainter: (spot, _, __, idx) => FlDotCirclePainter(
                          radius: trend[idx]['is_current'] == true ? 5.5 : 4,
                          color: trend[idx]['is_current'] == true ? p.green : p.blue,
                          strokeWidth: 2,
                          strokeColor: p.cardBg,
                        ),
                      ),
                      belowBarData: BarAreaData(
                        show: true,
                        color: p.green.withValues(alpha: 0.14),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildTimeAnalysisCard(ReviewPalette p, Map<String, dynamic> s) {
    final timeStr = s['time_taken_display']?.toString() ?? 'N/A';
    final timeSec = (s['time_taken_seconds'] as num?)?.toInt();
    final hasTimings = s['has_question_timings'] == true;
    final avgSec = s['avg_time_per_question_sec'];
    final fast = s['fastest_answer'] as Map?;
    final slow = s['slowest_answer'] as Map?;

    final examDurSec = ((reviewData['exam']?['duration_minutes'] as num?)?.toInt() ?? 30) * 60;
    final ringFrac = (timeSec != null && examDurSec > 0) ? (timeSec / examDurSec).clamp(0.05, 1.0) : 0.0;

    return _cardShell(
      p,
      Icons.access_time_rounded,
      p.blue,
      'Time Analysis',
      Row(
        children: [
          SizedBox(
            width: 108,
            height: 108,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: 98,
                  height: 98,
                  child: CircularProgressIndicator(
                    value: ringFrac,
                    strokeWidth: 9,
                    backgroundColor: p.mutedBg,
                    color: p.blue,
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(timeStr, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: p.textPrimary)),
                    Text('Time Taken', style: TextStyle(fontSize: 10, color: p.textSecondary)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: hasTimings
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _statLine(p, Icons.timer_outlined, p.green, 'Avg / Question: ${avgSec}s'),
                      const SizedBox(height: 8),
                      if (fast != null)
                        _statLine(p, Icons.bolt_rounded, p.amber, 'Fastest: ${fast['seconds']}s (Q${fast['question_number']})'),
                      const SizedBox(height: 8),
                      if (slow != null)
                        _statLine(p, Icons.hourglass_bottom_rounded, p.red, 'Slowest: ${slow['seconds']}s (Q${slow['question_number']})'),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Per-question timing: N/A',
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
                      const SizedBox(height: 4),
                      Text('Total duration is tracked from session start to submission.',
                          style: TextStyle(fontSize: 11.5, color: p.textSecondary, height: 1.4)),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuestionLevelDonutCard(ReviewPalette p, Map<String, dynamic> s) {
    final totalQ = (s['total_questions'] as num?)?.toInt() ?? 0;
    final cor = (s['correct_count'] as num?)?.toInt() ?? 0;
    final inc = (s['incorrect_count'] as num?)?.toInt() ?? 0;
    final skip = (s['unanswered_count'] as num?)?.toInt() ?? 0;
    final part = (s['partial_count'] as num?)?.toInt() ?? 0;

    return _cardShell(
      p,
      Icons.pie_chart_outline_rounded,
      p.blue,
      'Question Level Analysis',
      Row(
        children: [
          SizedBox(
            width: 120,
            height: 120,
            child: Stack(
              alignment: Alignment.center,
              children: [
                PieChart(
                  PieChartData(
                    centerSpaceRadius: 34,
                    sectionsSpace: 2,
                    sections: [
                      if (cor > 0) PieChartSectionData(value: cor.toDouble(), color: p.green, radius: 22, showTitle: false),
                      if (inc > 0) PieChartSectionData(value: inc.toDouble(), color: p.red, radius: 22, showTitle: false),
                      if (part > 0) PieChartSectionData(value: part.toDouble(), color: p.amber, radius: 22, showTitle: false),
                      if (skip > 0 || (cor + inc + part == 0))
                        PieChartSectionData(value: math.max(1, skip).toDouble(), color: p.textSecondary.withValues(alpha: 0.4), radius: 22, showTitle: false),
                    ],
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('$totalQ', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: p.textPrimary)),
                    Text('Questions', style: TextStyle(fontSize: 10, color: p.textSecondary)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _dotLegend(p, p.green, 'Correct ($cor)'),
                const SizedBox(height: 8),
                _dotLegend(p, p.red, 'Incorrect ($inc)'),
                const SizedBox(height: 8),
                _dotLegend(p, p.textSecondary, 'Not Attempted ($skip)'),
                if (part > 0) ...[
                  const SizedBox(height: 8),
                  _dotLegend(p, p.amber, 'Partial ($part)'),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _dotLegend(ReviewPalette p, Color c, String text) {
    return Row(
      children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: p.textPrimary))),
      ],
    );
  }

  Widget _buildTopicBarsCard(ReviewPalette p, List<Map<String, dynamic>> topics) {
    return _cardShell(
      p,
      Icons.layers_outlined,
      p.blue,
      'Topic Wise Performance',
      topics.isEmpty
          ? Text('Topic breakdown is unavailable for this examination.', style: TextStyle(fontSize: 12.5, color: p.textSecondary))
          : Column(
              children: topics.take(5).map((t) {
                final acc = (t['accuracy_pct'] as num?)?.toDouble() ?? 0.0;
                final col = acc >= 75 ? p.green : (acc >= 60 ? p.amber : p.red);
                return InkWell(
                  onTap: () => onNavigateAction(2, topicName: t['topic_name']?.toString()),
                  child: Padding(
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
                          flex: 3,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: LinearProgressIndicator(
                              value: (acc / 100).clamp(0.0, 1.0),
                              minHeight: 8,
                              backgroundColor: p.mutedBg,
                              color: col,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text('${t['correct']}/${t['total_questions']}',
                            style: TextStyle(fontSize: 11.5, color: p.textSecondary, fontWeight: FontWeight.w600)),
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 38,
                          child: Text('${acc.round()}%',
                              textAlign: TextAlign.right,
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: col)),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
    );
  }

  Widget _buildKeyInsightsCard(ReviewPalette p, Map<String, dynamic> analytics) {
    final strengths = (analytics['strengths'] as List? ?? []).map((e) => e.toString()).toList();
    final imps = (analytics['areas_for_improvement'] as List? ?? []).map((e) => e.toString()).toList();

    return _cardShell(
      p,
      Icons.insights_rounded,
      p.blue,
      'Key Insights',
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(color: p.greenSoft, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.greenBorder)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.check_circle_rounded, size: 15, color: p.green),
                    const SizedBox(width: 6),
                    Text('Strengths', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.green)),
                  ],
                ),
                const SizedBox(height: 5),
                if (strengths.isEmpty)
                  Text('Complete more questions to surface strengths.', style: TextStyle(fontSize: 12, color: p.textSecondary))
                else
                  ...strengths.map((s) => Text('• $s', style: TextStyle(fontSize: 12, color: p.textBody, height: 1.4))),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(color: p.redSoft, borderRadius: BorderRadius.circular(10), border: Border.all(color: p.redBorder)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.track_changes_rounded, size: 15, color: p.red),
                    const SizedBox(width: 6),
                    Text('Areas for Improvement', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: p.red)),
                  ],
                ),
                const SizedBox(height: 5),
                if (imps.isEmpty)
                  Text('No critical gaps detected in this attempt.', style: TextStyle(fontSize: 12, color: p.textSecondary))
                else
                  ...imps.map((s) => Text('• $s', style: TextStyle(fontSize: 12, color: p.textBody, height: 1.4))),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAnswerDistributionCard(ReviewPalette p, Map<String, dynamic> analytics, Map<String, dynamic> s) {
    final optCounts = Map<String, dynamic>.from(analytics['option_choice_counts'] as Map? ?? {});
    final entries = optCounts.entries.toList()..sort((a, b) => a.key.compareTo(b.key));
    final bars = entries.isNotEmpty
        ? entries.map((e) => MapEntry(e.key, (e.value as num).toDouble())).toList()
        : [
            MapEntry('Correct', ((s['correct_count'] as num?) ?? 0).toDouble()),
            MapEntry('Wrong', ((s['incorrect_count'] as num?) ?? 0).toDouble()),
            MapEntry('Skip', ((s['unanswered_count'] as num?) ?? 0).toDouble()),
          ];
    final maxY = bars.fold<double>(5.0, (m, e) => math.max(m, e.value + 2));

    return _cardShell(
      p,
      Icons.bar_chart_rounded,
      p.blue,
      entries.isNotEmpty ? 'Answer Distribution (Options Chosen)' : 'Answer Status Distribution',
      SizedBox(
        height: 155,
        child: BarChart(
          BarChartData(
            maxY: maxY,
            gridData: FlGridData(show: true, drawVerticalLine: false, getDrawingHorizontalLine: (_) => FlLine(color: p.border, strokeWidth: 1)),
            borderData: FlBorderData(show: false),
            titlesData: FlTitlesData(
              topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              leftTitles: AxisTitles(
                sideTitles: SideTitles(showTitles: true, reservedSize: 28, getTitlesWidget: (v, _) => Text('${v.toInt()}', style: TextStyle(fontSize: 10, color: p.textSecondary))),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  getTitlesWidget: (v, _) {
                    final idx = v.toInt();
                    if (idx < 0 || idx >= bars.length) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(bars[idx].key, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: p.textPrimary)),
                    );
                  },
                ),
              ),
            ),
            barGroups: bars.asMap().entries.map((e) {
              return BarChartGroupData(
                x: e.key,
                barRods: [
                  BarChartRodData(
                    toY: e.value.value,
                    width: 24,
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                    gradient: LinearGradient(colors: [p.blue, p.blueDark], begin: Alignment.topCenter, end: Alignment.bottomCenter),
                  ),
                ],
              );
            }).toList(),
          ),
        ),
      ),
    );
  }

  Widget _buildDifficultyPerformanceCard(ReviewPalette p, Map<String, dynamic> analytics) {
    final diffs = (analytics['difficulty_analysis'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();

    return _cardShell(
      p,
      Icons.signal_cellular_alt_rounded,
      p.blue,
      'Difficulty Wise Performance',
      diffs.isEmpty
          ? Text('No difficulty metadata available.', style: TextStyle(fontSize: 12.5, color: p.textSecondary))
          : ResizableTable(
              columnWidths: const {
                0: FlexColumnWidth(2.2),
                1: FlexColumnWidth(1.3),
                2: FlexColumnWidth(1.2),
                3: FlexColumnWidth(1.4),
              },
              children: [
                TableRow(
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.border))),
                  children: ['Level', 'Qs', 'Correct', 'Score']
                      .map((h) => Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(h, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: p.textSecondary)),
                          ))
                      .toList(),
                ),
                ...diffs.map((d) {
                  final acc = (d['accuracy_pct'] as num?)?.toDouble() ?? 0.0;
                  final col = acc >= 75 ? p.green : (acc >= 55 ? p.amber : p.red);
                  final bg = acc >= 75 ? p.greenSoft : (acc >= 55 ? p.amberSoft : p.redSoft);
                  return TableRow(
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        child: Row(
                          children: [
                            Container(width: 8, height: 8, decoration: BoxDecoration(color: col, shape: BoxShape.circle)),
                            const SizedBox(width: 6),
                            Text(d['difficulty']?.toString() ?? '', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: p.textPrimary)),
                          ],
                        ),
                      ),
                      Padding(padding: const EdgeInsets.symmetric(vertical: 9), child: Text('${d['total']}', style: TextStyle(fontSize: 12.5, color: p.textPrimary))),
                      Padding(padding: const EdgeInsets.symmetric(vertical: 9), child: Text('${d['correct']}', style: TextStyle(fontSize: 12.5, color: p.textPrimary))),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
                          child: Text('${acc.round()}%', textAlign: TextAlign.center, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: col)),
                        ),
                      ),
                    ],
                  );
                }),
              ],
            ),
    );
  }

  Widget _buildNextStepsCard(ReviewPalette p, Map<String, dynamic> analytics) {
    final steps = (analytics['next_steps'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final styles = [
      (p.purpleSoft, p.purple, Icons.play_circle_outline_rounded),
      (p.blueSoft, p.blue, Icons.menu_book_rounded),
      (p.greenSoft, p.green, Icons.quiz_outlined),
      (p.amberSoft, p.amber, Icons.auto_awesome_rounded),
    ];

    return _cardShell(
      p,
      Icons.lightbulb_outline_rounded,
      p.blue,
      'Next Steps & Recommendations',
      GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 1.65,
        ),
        itemCount: steps.length.clamp(0, 4),
        itemBuilder: (context, idx) {
          final st = steps[idx];
          final stStyle = styles[idx % styles.length];
          return InkWell(
            onTap: () => onNavigateAction(
              (st['target_tab'] as num?)?.toInt() ?? 0,
              filter: st['filter']?.toString(),
              topicName: st['topic_name']?.toString(),
              openPractice: st['action'] == 'open_practice',
            ),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: stStyle.$1,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: stStyle.$2.withValues(alpha: 0.28)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Icon(stStyle.$3, size: 18, color: stStyle.$2),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(st['title']?.toString() ?? '',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: p.textPrimary)),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(st['subtitle']?.toString() ?? '', style: TextStyle(fontSize: 10.5, color: p.textSecondary)),
                          Icon(Icons.arrow_forward_rounded, size: 14, color: stStyle.$2),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SemiArcGaugePainter extends CustomPainter {
  final double fraction;
  final Color activeColor;
  final Color trackColor;
  _SemiArcGaugePainter({required this.fraction, required this.activeColor, required this.trackColor});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(8, 12, size.width - 16, size.width - 16);
    final track = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 11
      ..strokeCap = StrokeCap.round;
    final active = Paint()
      ..color = activeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 11
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(rect, math.pi, math.pi, false, track);
    canvas.drawArc(rect, math.pi, math.pi * fraction, false, active);
  }

  @override
  bool shouldRepaint(covariant _SemiArcGaugePainter oldDelegate) =>
      oldDelegate.fraction != fraction || oldDelegate.activeColor != activeColor;
}
