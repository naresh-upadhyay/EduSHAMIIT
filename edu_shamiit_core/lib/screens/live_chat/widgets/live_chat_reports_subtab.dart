import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/live_chat_api_service.dart';
import 'live_chat_enterprise_grid.dart';

/// Executive Analytics & Reports dashboard for Live Chat & EduAI Support.
class LiveChatReportsSubtab extends StatefulWidget {
  const LiveChatReportsSubtab({super.key});

  @override
  State<LiveChatReportsSubtab> createState() => _LiveChatReportsSubtabState();
}

class _LiveChatReportsSubtabState extends State<LiveChatReportsSubtab> {
  Map<String, dynamic> _data = {};
  bool _loading = true;
  String? _error;
  int _selectedDays = 14; // 7, 14, 30, 90, 0 (All Time)
  int _touchedPieIndex = -1;

  bool _showTotalLine = true;
  bool _showAiLine = true;
  bool _showAgentLine = true;
  bool _showResolvedLine = true;

  static final List<Color> _palette = [
    const Color(0xFF4F46E5),
    const Color(0xFF06B6D4),
    const Color(0xFF10B981),
    const Color(0xFFF59E0B),
    const Color(0xFFEC4899),
    const Color(0xFF8B5CF6),
    const Color(0xFF3B82F6),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res =
          await LiveChatApiService.instance.fetchReports(days: _selectedDays);
      if (!mounted) return;
      setState(() {
        _data = res;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  String _formatDuration(num seconds) {
    final s = seconds.round();
    if (s <= 0) return '0s';
    if (s < 60) return '${seconds.toStringAsFixed(1)}s';
    final mins = s ~/ 60;
    final rem = s % 60;
    if (mins < 60) return '${mins}m ${rem}s';
    final hrs = mins ~/ 60;
    return '${hrs}h ${mins % 60}m';
  }

  int _asInt(dynamic v) =>
      int.tryParse('${v ?? 0}') ?? (v is num ? v.toInt() : 0);
  double _asDouble(dynamic v) =>
      double.tryParse('${v ?? 0}') ?? (v is num ? v.toDouble() : 0.0);

  void _copyCsvReport() {
    final s = (_data['summary'] as Map?) ?? {};
    final trend =
        (_data['daily_trend'] as List? ?? []).whereType<Map>().toList();
    final cats =
        (_data['by_category'] as List? ?? []).whereType<Map>().toList();
    final buf = StringBuffer()
      ..writeln(
          'Live Chat & AI Support Report (Window: ${_selectedDays == 0 ? "All Time" : "Last $_selectedDays Days"})')
      ..writeln('Metric,Value')
      ..writeln('Total Conversations,${s['total_conversations'] ?? 0}')
      ..writeln('AI Handled,${s['ai_handled_count'] ?? 0}')
      ..writeln('Agent Handled,${s['agent_handled_count'] ?? 0}')
      ..writeln('Handover Rate %,${s['handover_rate_pct'] ?? 0}')
      ..writeln('Resolved,${s['resolved_count'] ?? 0}')
      ..writeln(
          'Avg First Response (s),${s['avg_first_response_seconds'] ?? 0}')
      ..writeln('Avg CSAT,${s['avg_csat'] ?? 0}')
      ..writeln('Enquiry Conversions,${s['enquiry_conversions'] ?? 0}')
      ..writeln()
      ..writeln('Date,Total,AI Handled,Agent Handled,Resolved');
    for (final row in trend) {
      buf.writeln(
          '${row['date']},${row['total'] ?? 0},${row['ai_handled'] ?? 0},${row['agent_handled'] ?? 0},${row['resolved'] ?? 0}');
    }
    if (cats.isNotEmpty) {
      buf.writeln('\nCategory,Total,Agent Handled,Resolved');
      for (final c in cats) {
        buf.writeln(
            '"${c['category_label'] ?? c['category_code']}",${c['count'] ?? 0},${c['agent_count'] ?? 0},${c['resolved_count'] ?? 0}');
      }
    }
    Clipboard.setData(ClipboardData(text: buf.toString()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Analytics report CSV copied to clipboard.'),
        backgroundColor: Color(0xFF10B981),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (_loading) {
      return lcSurfaceCard(
        context,
        padding: const EdgeInsets.all(42),
        child: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_error != null) {
      return lcSurfaceCard(
        context,
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.analytics_outlined,
                size: 38, color: Colors.orange),
            const SizedBox(height: 10),
            Text('Unable to load analytics report',
                style: GoogleFonts.outfit(
                    fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text(_error!,
                style: const TextStyle(color: Colors.grey, fontSize: 12.5)),
            const SizedBox(height: 14),
            ElevatedButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Retry')),
          ],
        ),
      );
    }

    final summary = Map<String, dynamic>.from((_data['summary'] as Map?) ?? {});
    final feedback =
        Map<String, dynamic>.from((_data['ai_feedback'] as Map?) ?? {});
    final aiPerf =
        Map<String, dynamic>.from((_data['ai_performance'] as Map?) ?? {});
    final trend = (_data['daily_trend'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final byCategory = (_data['by_category'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final byStatus = (_data['by_status'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final byAgent = (_data['by_agent'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final hourly = (_data['hourly_distribution'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    final totalConvs = _asInt(summary['total_conversations']);
    final aiHandled = _asInt(summary['ai_handled_count']);
    final agentHandled = _asInt(summary['agent_handled_count']);
    final resolvedCount = _asInt(summary['resolved_count']);
    final handoverPct = _asDouble(summary['handover_rate_pct']);
    final avgRespSec = _asDouble(summary['avg_first_response_seconds']);
    final avgCsat = _asDouble(summary['avg_csat']);
    final conversions = _asInt(summary['enquiry_conversions']);

    final helpfulVotes =
        _asInt(aiPerf['helpful_count'] ?? feedback['helpful_count']);
    final notHelpfulVotes =
        _asInt(aiPerf['not_helpful_count'] ?? feedback['not_helpful_count']);
    final deflectionPct = aiPerf.containsKey('deflection_rate_pct')
        ? _asDouble(aiPerf['deflection_rate_pct'])
        : (totalConvs > 0
            ? ((totalConvs - agentHandled).clamp(0, totalConvs) *
                100.0 /
                totalConvs)
            : 0.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header + Timeframe Controls
        lcSurfaceCard(
          context,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          child: Wrap(
            spacing: 12,
            runSpacing: 10,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [
                        Theme.of(context).colorScheme.primary,
                        Theme.of(context).colorScheme.primary
                      ]),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.insights_rounded,
                        color: Colors.white, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Live Chat & AI Support Analytics',
                          style: GoogleFonts.outfit(
                              fontSize: 17, fontWeight: FontWeight.bold)),
                      Text(
                        'Interactive volume trends, AI deflection efficiency, topic demand, and peak traffic windows.',
                        style: GoogleFonts.dmSans(
                            fontSize: 12, color: Colors.grey),
                      ),
                    ],
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ...[
                    const MapEntry(7, '7D'),
                    const MapEntry(14, '14D'),
                    const MapEntry(30, '30D'),
                    const MapEntry(90, '90D'),
                    const MapEntry(0, 'All Time'),
                  ].map((entry) {
                    final selected = _selectedDays == entry.key;
                    return ChoiceChip(
                      label: Text(entry.value,
                          style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: selected
                                  ? FontWeight.bold
                                  : FontWeight.w500)),
                      selected: selected,
                      selectedColor: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: isDark ? 0.3 : 0.14),
                      onSelected: (_) {
                        if (_selectedDays != entry.key) {
                          setState(() => _selectedDays = entry.key);
                          _load();
                        }
                      },
                    );
                  }),
                  OutlinedButton.icon(
                    onPressed: _copyCsvReport,
                    icon: const Icon(Icons.download_rounded, size: 15),
                    label: const Text('Export CSV'),
                  ),
                  IconButton(
                    tooltip: 'Refresh Analytics',
                    onPressed: _load,
                    icon: const Icon(Icons.refresh_rounded, size: 19),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // KPI Row
        LcKpiRow(
          cards: [
            LcKpiStatCard(
              label: 'Total Conversations',
              value: '$totalConvs',
              subtitle: '$resolvedCount resolved • $conversions enquiries',
              icon: Icons.forum_outlined,
              accent: Theme.of(context).colorScheme.primary,
            ),
            LcKpiStatCard(
              label: 'AI Deflection Rate',
              value: '${deflectionPct.toStringAsFixed(1)}%',
              subtitle: '$aiHandled AI-assisted sessions',
              icon: Icons.auto_awesome_rounded,
              accent: const Color(0xFF06B6D4),
            ),
            LcKpiStatCard(
              label: 'Agent Handovers',
              value: '$agentHandled',
              subtitle: '${handoverPct.toStringAsFixed(1)}% handover rate',
              icon: Icons.headset_mic_outlined,
              accent: const Color(0xFF10B981),
            ),
            LcKpiStatCard(
              label: 'Avg First Response',
              value: _formatDuration(avgRespSec),
              subtitle:
                  'Resolution Avg: ${_asDouble(summary['avg_resolution_minutes']).toStringAsFixed(1)}m',
              icon: Icons.timer_outlined,
              accent: Colors.amber.shade700,
            ),
            LcKpiStatCard(
              label: 'CSAT & AI Quality',
              value: avgCsat > 0 ? '${avgCsat.toStringAsFixed(1)}/5' : 'N/A',
              subtitle: '$helpfulVotes helpful • $notHelpfulVotes flagged',
              icon: Icons.star_rate_rounded,
              accent: const Color(0xFF8B5CF6),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // Row 1: Volume & Resolution Trend LineChart + AI vs Human Donut
        LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 960;
            final trendCard = _buildVolumeTrendCard(context, trend, isDark);
            final deflectionCard = _buildDeflectionDonutCard(context,
                totalConvs, agentHandled, resolvedCount, byStatus, isDark);
            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 7, child: trendCard),
                  const SizedBox(width: 16),
                  Expanded(flex: 4, child: deflectionCard),
                ],
              );
            }
            return Column(
              children: [
                trendCard,
                const SizedBox(height: 16),
                deflectionCard,
              ],
            );
          },
        ),
        const SizedBox(height: 16),

        // Row 2: Category Demand BarChart + Peak Traffic Hours BarChart
        LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 960;
            final categoryCard =
                _buildCategoryBarCard(context, byCategory, totalConvs, isDark);
            final hourlyCard = _buildHourlyTrafficCard(context, hourly, isDark);
            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: categoryCard),
                  const SizedBox(width: 16),
                  Expanded(child: hourlyCard),
                ],
              );
            }
            return Column(
              children: [
                categoryCard,
                const SizedBox(height: 16),
                hourlyCard,
              ],
            );
          },
        ),
        const SizedBox(height: 16),

        // Row 3: Agent Leaderboard + AI Quality & Grounding Telemetry
        LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 960;
            final agentCard =
                _buildAgentLeaderboardCard(context, byAgent, isDark);
            final aiCard = _buildAiQualityCard(
                context, aiPerf, feedback, conversions, isDark);
            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 6, child: agentCard),
                  const SizedBox(width: 16),
                  Expanded(flex: 5, child: aiCard),
                ],
              );
            }
            return Column(
              children: [
                agentCard,
                const SizedBox(height: 16),
                aiCard,
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildVolumeTrendCard(
      BuildContext context, List<Map<String, dynamic>> trend, bool isDark) {
    final seriesData = trend.isNotEmpty
        ? trend
        : [
            {
              'label': 'Today',
              'total':
                  _asInt((_data['summary'] as Map?)?['total_conversations']),
              'ai_handled':
                  _asInt((_data['summary'] as Map?)?['ai_handled_count']),
              'agent_handled':
                  _asInt((_data['summary'] as Map?)?['agent_handled_count']),
              'resolved': _asInt((_data['summary'] as Map?)?['resolved_count'])
            },
          ];

    double maxY = 4;
    for (final row in seriesData) {
      for (final k in ['total', 'ai_handled', 'agent_handled', 'resolved']) {
        final v = _asDouble(row[k]);
        if (v > maxY) maxY = v;
      }
    }
    maxY = (maxY * 1.25).ceilToDouble();
    if (maxY < 4) maxY = 4;

    List<FlSpot> spotsFor(String key) => [
          for (int i = 0; i < seriesData.length; i++)
            FlSpot(i.toDouble(), _asDouble(seriesData[i][key])),
        ];

    final lines = <LineChartBarData>[];
    if (_showTotalLine) {
      lines.add(LineChartBarData(
        spots: spotsFor('total'),
        isCurved: true,
        preventCurveOverShooting: true,
        color: Theme.of(context).colorScheme.primary,
        barWidth: 3,
        dotData: FlDotData(show: seriesData.length <= 15),
        belowBarData: BarAreaData(
          show: true,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Theme.of(context).colorScheme.primary.withValues(alpha: 0.25),
              Theme.of(context).colorScheme.primary.withValues(alpha: 0.0)
            ],
          ),
        ),
      ));
    }
    if (_showAiLine) {
      lines.add(LineChartBarData(
        spots: spotsFor('ai_handled'),
        isCurved: true,
        preventCurveOverShooting: true,
        color: const Color(0xFF06B6D4),
        barWidth: 2.5,
        dotData: FlDotData(show: seriesData.length <= 15),
      ));
    }
    if (_showAgentLine) {
      lines.add(LineChartBarData(
        spots: spotsFor('agent_handled'),
        isCurved: true,
        preventCurveOverShooting: true,
        color: const Color(0xFF10B981),
        barWidth: 2.5,
        dotData: FlDotData(show: seriesData.length <= 15),
      ));
    }
    if (_showResolvedLine) {
      lines.add(LineChartBarData(
        spots: spotsFor('resolved'),
        isCurved: true,
        preventCurveOverShooting: true,
        color: const Color(0xFFF59E0B),
        barWidth: 2.2,
        dashArray: const [5, 4],
        dotData: const FlDotData(show: false),
      ));
    }

    final xStep =
        seriesData.length <= 8 ? 1.0 : (seriesData.length / 6).ceilToDouble();

    return lcSurfaceCard(
      context,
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
                  Text('Conversation Velocity & Handover Trend',
                      style: GoogleFonts.outfit(
                          fontSize: 16, fontWeight: FontWeight.bold)),
                  Text(
                      'Daily public conversations across EduAI and live human agents.',
                      style:
                          GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
                ],
              ),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _seriesChip(
                      'Total',
                      Theme.of(context).colorScheme.primary,
                      _showTotalLine,
                      () => setState(() => _showTotalLine = !_showTotalLine)),
                  _seriesChip('EduAI', const Color(0xFF06B6D4), _showAiLine,
                      () => setState(() => _showAiLine = !_showAiLine)),
                  _seriesChip('Agent', const Color(0xFF10B981), _showAgentLine,
                      () => setState(() => _showAgentLine = !_showAgentLine)),
                  _seriesChip(
                      'Resolved',
                      const Color(0xFFF59E0B),
                      _showResolvedLine,
                      () => setState(
                          () => _showResolvedLine = !_showResolvedLine)),
                ],
              ),
            ],
          ),
          const SizedBox(height: 18),
          SizedBox(
            height: 245,
            child: lines.isEmpty
                ? const Center(
                    child: Text(
                        'Enable at least one series chip above to view the chart.',
                        style: TextStyle(color: Colors.grey)))
                : LineChart(
                    LineChartData(
                      minX: 0,
                      maxX: (seriesData.length - 1).toDouble().clamp(1, 365),
                      minY: 0,
                      maxY: maxY,
                      gridData: FlGridData(
                        show: true,
                        drawVerticalLine: false,
                        horizontalInterval: (maxY / 4).clamp(1, 1000),
                        getDrawingHorizontalLine: (_) => FlLine(
                            color: isDark
                                ? Colors.white10
                                : const Color(0xFFE2E8F0),
                            strokeWidth: 1),
                      ),
                      borderData: FlBorderData(show: false),
                      titlesData: FlTitlesData(
                        topTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false)),
                        rightTitles: const AxisTitles(
                            sideTitles: SideTitles(showTitles: false)),
                        leftTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: 34,
                            interval: (maxY / 4).clamp(1, 1000),
                            getTitlesWidget: (val, meta) => Text(
                              val.toInt().toString(),
                              style: const TextStyle(
                                  fontSize: 10.5, color: Colors.grey),
                            ),
                          ),
                        ),
                        bottomTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: 28,
                            interval: xStep,
                            getTitlesWidget: (val, meta) {
                              final idx = val.round();
                              if (idx < 0 || idx >= seriesData.length)
                                return const SizedBox.shrink();
                              return SideTitleWidget(
                                axisSide: meta.axisSide,
                                space: 6,
                                child: Text(
                                  seriesData[idx]['label']?.toString() ?? '',
                                  style: const TextStyle(
                                      fontSize: 10, color: Colors.grey),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      lineTouchData: LineTouchData(
                        touchTooltipData: LineTouchTooltipData(
                          tooltipBgColor: isDark
                              ? const Color(0xFF0F172A)
                              : const Color(0xFF1E293B),
                          tooltipRoundedRadius: 8,
                          getTooltipItems: (spots) => spots.map((s) {
                            final idx =
                                s.x.round().clamp(0, seriesData.length - 1);
                            final dayLabel =
                                seriesData[idx]['label']?.toString() ?? '';
                            return LineTooltipItem(
                              '$dayLabel: ${s.y.toInt()}',
                              TextStyle(
                                  color: s.bar.color ?? Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 11.5),
                            );
                          }).toList(),
                        ),
                      ),
                      lineBarsData: lines,
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _seriesChip(
      String label, Color color, bool active, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: active ? color.withValues(alpha: 0.14) : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
              color: active ? color : Colors.grey.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                    color: active ? color : Colors.grey,
                    shape: BoxShape.circle)),
            const SizedBox(width: 5),
            Text(label,
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: active ? color : Colors.grey)),
          ],
        ),
      ),
    );
  }

  Widget _buildDeflectionDonutCard(
    BuildContext context,
    int totalConvs,
    int agentHandled,
    int resolvedCount,
    List<Map<String, dynamic>> byStatus,
    bool isDark,
  ) {
    final aiOnly = (totalConvs - agentHandled).clamp(0, totalConvs);
    final hasData = totalConvs > 0;
    final deflectionPct = hasData ? (aiOnly * 100.0 / totalConvs) : 0.0;

    final slices = hasData
        ? [
            {
              'label': 'AI-Only Automated',
              'value': aiOnly,
              'color': const Color(0xFF06B6D4)
            },
            {
              'label': 'Agent Handled',
              'value': agentHandled,
              'color': Theme.of(context).colorScheme.primary
            },
          ]
        : [
            {
              'label': 'No Traffic Yet',
              'value': 1,
              'color': Colors.grey.withValues(alpha: 0.25)
            },
          ];

    return lcSurfaceCard(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('AI Deflection vs Escalation',
              style: GoogleFonts.outfit(
                  fontSize: 16, fontWeight: FontWeight.bold)),
          Text(
              'Share of enquiries handled completely by EduAI without human escalation.',
              style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 14),
          SizedBox(
            height: 195,
            child: Stack(
              alignment: Alignment.center,
              children: [
                PieChart(
                  PieChartData(
                    centerSpaceRadius: 52,
                    sectionsSpace: 3,
                    pieTouchData: PieTouchData(
                      touchCallback: (ev, res) {
                        setState(() {
                          _touchedPieIndex = (ev.isInterestedForInteractions &&
                                  res?.touchedSection != null)
                              ? res!.touchedSection!.touchedSectionIndex
                              : -1;
                        });
                      },
                    ),
                    sections: [
                      for (int i = 0; i < slices.length; i++)
                        PieChartSectionData(
                          value: (slices[i]['value'] as int)
                              .toDouble()
                              .clamp(0.1, 100000),
                          color: slices[i]['color'] as Color,
                          radius: _touchedPieIndex == i ? 34 : 28,
                          showTitle: hasData && (slices[i]['value'] as int) > 0,
                          title: hasData
                              ? '${((slices[i]['value'] as int) * 100 / totalConvs).round()}%'
                              : '',
                          titleStyle: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.bold),
                        ),
                    ],
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      hasData ? '${deflectionPct.toStringAsFixed(0)}%' : '—',
                      style: GoogleFonts.outfit(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: const Color(0xFF06B6D4)),
                    ),
                    const Text('AI Deflected',
                        style: TextStyle(fontSize: 10.5, color: Colors.grey)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              LcStatusPill(
                  label: 'AI Only: $aiOnly',
                  color: const Color(0xFF06B6D4),
                  showDot: true),
              LcStatusPill(
                  label: 'Human: $agentHandled',
                  color: Theme.of(context).colorScheme.primary,
                  showDot: true),
              ...byStatus.take(3).map((st) {
                final sName = st['status']?.toString() ?? 'Open';
                final sCnt = _asInt(st['count']);
                final c = sName == 'Resolved' || sName == 'Closed'
                    ? const Color(0xFF10B981)
                    : (sName == 'Waiting'
                        ? Colors.orange
                        : const Color(0xFF3B82F6));
                return LcStatusPill(label: '$sName: $sCnt', color: c);
              }),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCategoryBarCard(
    BuildContext context,
    List<Map<String, dynamic>> byCategory,
    int totalConvs,
    bool isDark,
  ) {
    final cats = byCategory.take(6).toList();
    double maxY = 4;
    for (final c in cats) {
      final v = _asDouble(c['count']);
      if (v > maxY) maxY = v;
    }
    maxY = (maxY * 1.25).ceilToDouble();
    if (maxY < 4) maxY = 4;

    return lcSurfaceCard(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Topic & Category Breakdown',
                        style: GoogleFonts.outfit(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                    Text(
                        'Most frequent visitor topics and human escalation split.',
                        style: GoogleFonts.dmSans(
                            fontSize: 12, color: Colors.grey)),
                  ],
                ),
              ),
              LcStatusPill(
                  label: '${cats.length} categories',
                  color: Theme.of(context).colorScheme.primary),
            ],
          ),
          const SizedBox(height: 16),
          if (cats.isEmpty)
            const SizedBox(
              height: 210,
              child: Center(
                  child: Text('No categorized chats in this time window.',
                      style: TextStyle(color: Colors.grey))),
            )
          else
            SizedBox(
              height: 220,
              child: BarChart(
                BarChartData(
                  maxY: maxY,
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: (maxY / 4).clamp(1, 1000),
                    getDrawingHorizontalLine: (_) => FlLine(
                        color:
                            isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
                  ),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(
                        sideTitles: SideTitles(showTitles: false)),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 32,
                        interval: (maxY / 4).clamp(1, 1000),
                        getTitlesWidget: (v, _) => Text(v.toInt().toString(),
                            style: const TextStyle(
                                fontSize: 10.5, color: Colors.grey)),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 32,
                        getTitlesWidget: (v, meta) {
                          final idx = v.toInt();
                          if (idx < 0 || idx >= cats.length)
                            return const SizedBox.shrink();
                          final lbl = (cats[idx]['category_label'] ??
                                  cats[idx]['category_code'] ??
                                  '')
                              .toString();
                          final shortLbl = lbl.length > 12
                              ? '${lbl.substring(0, 11)}…'
                              : lbl;
                          return SideTitleWidget(
                            axisSide: meta.axisSide,
                            space: 6,
                            child: Text(shortLbl,
                                style: const TextStyle(
                                    fontSize: 10, color: Colors.grey)),
                          );
                        },
                      ),
                    ),
                  ),
                  barTouchData: BarTouchData(
                    touchTooltipData: BarTouchTooltipData(
                      tooltipBgColor: isDark
                          ? const Color(0xFF0F172A)
                          : const Color(0xFF1E293B),
                      tooltipRoundedRadius: 8,
                      getTooltipItem: (group, groupIndex, rod, rodIndex) {
                        final item = cats[group.x];
                        final name = (item['category_label'] ??
                                item['category_code'] ??
                                '')
                            .toString();
                        final cnt = _asInt(item['count']);
                        final ag = _asInt(item['agent_count']);
                        final pct = totalConvs > 0
                            ? (cnt * 100 / totalConvs).toStringAsFixed(0)
                            : '0';
                        return BarTooltipItem(
                          '$name\nTotal: $cnt ($pct%) • Agent: $ag',
                          const TextStyle(
                              color: Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600),
                        );
                      },
                    ),
                  ),
                  barGroups: [
                    for (int i = 0; i < cats.length; i++)
                      BarChartGroupData(
                        x: i,
                        barRods: [
                          BarChartRodData(
                            toY: _asDouble(cats[i]['count']),
                            width: 24,
                            color: _palette[i % _palette.length],
                            borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(6)),
                            backDrawRodData: BackgroundBarChartRodData(
                              show: true,
                              toY: maxY,
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.04)
                                  : const Color(0xFFF1F5F9),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildHourlyTrafficCard(
      BuildContext context, List<Map<String, dynamic>> hourly, bool isDark) {
    final hrs = hourly.isNotEmpty
        ? hourly
        : List.generate(
            24,
            (i) => {
                  'hour': i,
                  'label': '${i.toString().padLeft(2, '0')}:00',
                  'count': 0
                });

    double maxY = 4;
    int peakHour = 9;
    int peakCount = -1;
    for (final h in hrs) {
      final cnt = _asInt(h['count']);
      if (cnt > peakCount) {
        peakCount = cnt;
        peakHour = _asInt(h['hour']);
      }
      if (cnt > maxY) maxY = cnt.toDouble();
    }
    maxY = (maxY * 1.25).ceilToDouble();
    if (maxY < 4) maxY = 4;

    return lcSurfaceCard(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Peak Traffic Hours (24h Distribution)',
                        style: GoogleFonts.outfit(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                    Text(
                        'Hourly visitor load to schedule live agent shift coverage effectively.',
                        style: GoogleFonts.dmSans(
                            fontSize: 12, color: Colors.grey)),
                  ],
                ),
              ),
              if (peakCount > 0)
                LcStatusPill(
                  label:
                      'Peak: ${peakHour.toString().padLeft(2, '0')}:00 ($peakCount)',
                  color: const Color(0xFF06B6D4),
                  showDot: true,
                ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 220,
            child: BarChart(
              BarChartData(
                maxY: maxY,
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  horizontalInterval: (maxY / 4).clamp(1, 1000),
                  getDrawingHorizontalLine: (_) => FlLine(
                      color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
                ),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false)),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 30,
                      interval: (maxY / 4).clamp(1, 1000),
                      getTitlesWidget: (v, _) => Text(v.toInt().toString(),
                          style: const TextStyle(
                              fontSize: 10.5, color: Colors.grey)),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 28,
                      getTitlesWidget: (v, meta) {
                        final hr = v.toInt();
                        if (hr % 4 != 0) return const SizedBox.shrink();
                        return SideTitleWidget(
                          axisSide: meta.axisSide,
                          space: 6,
                          child: Text('${hr.toString().padLeft(2, '0')}h',
                              style: const TextStyle(
                                  fontSize: 10, color: Colors.grey)),
                        );
                      },
                    ),
                  ),
                ),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    tooltipBgColor: isDark
                        ? const Color(0xFF0F172A)
                        : const Color(0xFF1E293B),
                    tooltipRoundedRadius: 8,
                    getTooltipItem: (group, _, rod, __) {
                      final hr = group.x.toString().padLeft(2, '0');
                      return BarTooltipItem(
                        '$hr:00 – $hr:59\nChats: ${rod.toY.toInt()}',
                        const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600),
                      );
                    },
                  ),
                ),
                barGroups: [
                  for (int i = 0; i < hrs.length; i++)
                    BarChartGroupData(
                      x: _asInt(hrs[i]['hour']),
                      barRods: [
                        BarChartRodData(
                          toY: _asDouble(hrs[i]['count']),
                          width: 8,
                          color: _asInt(hrs[i]['hour']) == peakHour &&
                                  peakCount > 0
                              ? const Color(0xFF06B6D4)
                              : Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: 0.78),
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(4)),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAgentLeaderboardCard(
      BuildContext context, List<Map<String, dynamic>> byAgent, bool isDark) {
    return lcSurfaceCard(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Responder SLA & Resolution Leaderboard',
                        style: GoogleFonts.outfit(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                    Text(
                        'Conversation volume, resolution completion %, and response speed per responder.',
                        style: GoogleFonts.dmSans(
                            fontSize: 12, color: Colors.grey)),
                  ],
                ),
              ),
              LcStatusPill(
                  label: '${byAgent.length} active buckets',
                  color: const Color(0xFF10B981)),
            ],
          ),
          const SizedBox(height: 14),
          if (byAgent.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(
                  child: Text('No agent assignments recorded yet.',
                      style: TextStyle(color: Colors.grey))),
            )
          else
            ...byAgent.take(8).map((row) {
              final rawName = row['agent_name']?.toString() ?? 'Support Agent';
              final name = rawName.contains('@') ? 'Support Agent' : rawName;
              final handled = _asInt(row['handled']);
              final resolved = _asInt(row['resolved']);
              final pct =
                  handled > 0 ? (resolved / handled).clamp(0.0, 1.0) : 0.0;
              final avgResp = _asDouble(row['avg_first_response_seconds']);
              final csat = _asDouble(row['avg_csat']);
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF0F172A)
                      : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          radius: 14,
                          backgroundColor: Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: 0.16),
                          child: Text(
                              name.isNotEmpty ? name[0].toUpperCase() : 'A',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color:
                                      Theme.of(context).colorScheme.primary)),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(name,
                              style: GoogleFonts.outfit(
                                  fontWeight: FontWeight.bold, fontSize: 13.5),
                              overflow: TextOverflow.ellipsis),
                        ),
                        LcStatusPill(
                            label: '$handled chats',
                            color: Theme.of(context).colorScheme.primary),
                        const SizedBox(width: 6),
                        LcStatusPill(
                            label: '${(pct * 100).round()}% resolved',
                            color: const Color(0xFF10B981)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: pct > 0 ? pct : 0.04,
                        minHeight: 6,
                        backgroundColor:
                            isDark ? Colors.white12 : const Color(0xFFE2E8F0),
                        valueColor: AlwaysStoppedAnimation<Color>(pct >= 0.7
                            ? const Color(0xFF10B981)
                            : Theme.of(context).colorScheme.primary),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 12,
                      children: [
                        Text('Avg First Resp: ${_formatDuration(avgResp)}',
                            style: const TextStyle(
                                fontSize: 11, color: Colors.grey)),
                        Text(
                            'CSAT: ${csat > 0 ? "${csat.toStringAsFixed(1)}/5" : "Unrated"}',
                            style: const TextStyle(
                                fontSize: 11, color: Colors.grey)),
                      ],
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildAiQualityCard(
    BuildContext context,
    Map<String, dynamic> aiPerf,
    Map<String, dynamic> feedback,
    int conversions,
    bool isDark,
  ) {
    final totalMsgs = _asInt(aiPerf['total_ai_messages']);
    final helpful =
        _asInt(aiPerf['helpful_count'] ?? feedback['helpful_count']);
    final notHelpful =
        _asInt(aiPerf['not_helpful_count'] ?? feedback['not_helpful_count']);
    final totalVotes = helpful + notHelpful;
    final helpfulPct = totalVotes > 0 ? (helpful / totalVotes) : 1.0;
    final avgLatency = _asInt(aiPerf['avg_latency_ms']);
    final kbGrounded = _asInt(aiPerf['kb_grounded_count']);
    final kbPct = totalMsgs > 0 ? (kbGrounded * 100.0 / totalMsgs) : 0.0;

    return lcSurfaceCard(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('EduAI Grounding & Satisfaction Telemetry',
              style: GoogleFonts.outfit(
                  fontSize: 16, fontWeight: FontWeight.bold)),
          Text(
              'Public Knowledge Base citation coverage, latency, and visitor ratings.',
              style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 14),
          _telemetryRow(
            context,
            label: 'Visitor Helpfulness Ratio',
            value: totalVotes > 0
                ? '${(helpfulPct * 100).round()}% Positive ($helpful / $totalVotes)'
                : 'No feedback votes yet',
            progress: totalVotes > 0 ? helpfulPct : 0.0,
            color: const Color(0xFF10B981),
            isDark: isDark,
          ),
          const SizedBox(height: 12),
          _telemetryRow(
            context,
            label: 'Public KB Grounded Answers',
            value: totalMsgs > 0
                ? '$kbGrounded of $totalMsgs replies (${kbPct.toStringAsFixed(0)}%)'
                : '0 AI replies yet',
            progress:
                totalMsgs > 0 ? (kbGrounded / totalMsgs).clamp(0.0, 1.0) : 0.0,
            color: Theme.of(context).colorScheme.primary,
            isDark: isDark,
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _miniMetricTile(context, 'Total AI Replies', '$totalMsgs',
                  Icons.smart_toy_outlined, const Color(0xFF06B6D4), isDark),
              _miniMetricTile(
                  context,
                  'Avg AI Latency',
                  avgLatency > 0 ? '${avgLatency}ms' : '—',
                  Icons.speed_rounded,
                  Colors.amber.shade700,
                  isDark),
              _miniMetricTile(
                  context,
                  'Enquiry Conversions',
                  '$conversions',
                  Icons.assignment_turned_in_outlined,
                  const Color(0xFF8B5CF6),
                  isDark),
            ],
          ),
        ],
      ),
    );
  }

  Widget _telemetryRow(
    BuildContext context, {
    required String label,
    required String value,
    required double progress,
    required Color color,
    required bool isDark,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(
                    fontSize: 11.5, color: color, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: progress.clamp(0.0, 1.0),
            minHeight: 8,
            backgroundColor: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }

  Widget _miniMetricTile(BuildContext context, String label, String value,
      IconData icon, Color color, bool isDark) {
    return Container(
      width: 155,
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(value,
                    style: GoogleFonts.outfit(
                        fontSize: 15, fontWeight: FontWeight.bold)),
                Text(label,
                    style: const TextStyle(fontSize: 10.5, color: Colors.grey),
                    overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
